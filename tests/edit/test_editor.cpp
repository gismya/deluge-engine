// The Editor sound through the Engine API (E42, spec-v2 §5): opening through XML, edits to params and cables, ramps,
// refusals, the change reports, where it plays beside a Setup, Audition's channel, and the current clip. E44: the
// Engine's own MIDI isn't rewritten to the editor's channel, and the overlay writer (spec-v2 §5.7). E45 (spec-v2 §6):
// the booted image's files, a late file written into the overlay, naming the sound after a save, and a save over a
// Binding's file leaving the Binding as it loaded. E51 (spec-v2 §15): the Song's reverb and the clip's bend ranges,
// tried through the same edits, never written, and the reverb back to the Song's when the sound closes and at an FX
// song change.
//
//   test_editor --unit-pure           the `edit` line grammar and the script's setup (no firmware)
//   test_editor --engine CARD TMP     CARD: a copy of firmware/pack/ (CC0) with tests/fixtures/fx-song/SONGS/
//
// Every check works on what the Engine reports and on voice counts and levels, never on samples: renders don't line
// up sample for sample across loads (docs/edit-findings.md).
#include "core/engine.h"
#include "core/test_script.h"
#include "edit/edit_line.h"
#include "platform/card_image.h"

#include <chrono>
#include <climits>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <string>
#include <sys/stat.h>
#include <vector>

namespace core = deluge::engine::core;
namespace edit = deluge::engine::edit;

namespace {

int gFailures = 0;

void check(bool cond, const char* expr, int line, const std::string& detail = {}) {
	if (!cond) {
		++gFailures;
		std::fprintf(stderr, "FAIL line %d: %s%s%s%s\n", line, expr, detail.empty() ? "" : " (", detail.c_str(),
		             detail.empty() ? "" : ")");
	}
}

#define CHECK(expr) check((expr), #expr, __LINE__)
#define CHECK_MSG(expr, msg) check((expr), #expr, __LINE__, (msg))

constexpr const char* kSine = "SYNTHS/GENERATIVE/GEN Sine Sub.XML";
constexpr const char* kDub = "SYNTHS/GENERATIVE/GEN Dub Sub.XML";
constexpr const char* kMelodica = "SYNTHS/GENERATIVE/GEN Melodica.XML";

constexpr int64_t kLpfOpen = 0x7FFFFFFF;
constexpr int64_t kSineVolume = 0x3851EB64;
constexpr int64_t kVelocityToVolume = 0x26666658;

// GEN Sine Sub (firmware/pack, CC0) with cables a file can hold but an edit can't make, or that have no protocol
// name: an envelope to volume (the firmware refuses envelopes on volume), a destination the reader doesn't know
// (GLOBAL_NONE) and a pre-3.2 `range` no cable resolves. No long XML comment: the reader freezes on one (E365).
constexpr const char* kOddCablesXml = R"(<?xml version="1.0" encoding="UTF-8"?>
<firmwareVersion>c1.3.0</firmwareVersion>
<sound>
	<osc1>
		<type>sine</type>
	</osc1>
	<osc2>
		<type>sine</type>
	</osc2>
	<polyphonic>auto</polyphonic>
	<mode>subtractive</mode>
	<lpfMode>24dB</lpfMode>
	<defaultParams>
		<oscAVolume>0x7FFFFFFF</oscAVolume>
		<oscBVolume>0x80000000</oscBVolume>
		<volume>0x3851EB64</volume>
		<lpfFrequency>0x7FFFFFFF</lpfFrequency>
		<envelope1>
			<attack>0x80000000</attack>
			<decay>0xE6666654</decay>
			<sustain>0x7FFFFFFF</sustain>
			<release>0x80000000</release>
		</envelope1>
		<patchCables>
			<patchCable>
				<source>velocity</source>
				<destination>volume</destination>
				<amount>0x26666658</amount>
			</patchCable>
			<patchCable>
				<source>envelope2</source>
				<destination>volume</destination>
				<amount>0x10000000</amount>
			</patchCable>
			<patchCable>
				<source>lfo1</source>
				<destination>noSuchParam</destination>
				<amount>0x10000000</amount>
			</patchCable>
			<patchCable>
				<source>lfo3</source>
				<destination>range</destination>
				<amount>0x10000000</amount>
			</patchCable>
		</patchCables>
	</defaultParams>
</sound>
)";

template <typename Done>
void renderUntil(core::Engine& engine, double seconds, Done done) {
	const size_t step = core::kSampleRate / 1000; // 1 ms
	for (size_t f = 0; f < static_cast<size_t>(seconds * core::kSampleRate) && !done(); f += step) {
		engine.render(nullptr, step);
	}
}

void renderSeconds(core::Engine& engine, double seconds) {
	renderUntil(engine, seconds, [] { return false; });
}

double rmsDb(core::Engine& engine, double seconds) {
	const size_t frames = static_cast<size_t>(seconds * core::kSampleRate);
	std::vector<int32_t> audio(frames * core::kChannels);
	engine.render(audio.data(), frames);
	double sum = 0.0;
	for (int32_t s : audio) {
		const double v = s / 2147483648.0;
		sum += v * v;
	}
	return 10.0 * std::log10(sum / static_cast<double>(audio.size()) + 1e-30);
}

void midi(core::Engine& engine, uint8_t status, uint8_t d1, uint8_t d2) {
	const uint8_t msg[3] = {status, d1, d2};
	CHECK(engine.midi(msg, 3));
}

const core::SettingValue* valueOf(const std::vector<core::SettingValue>& values, const std::string& name) {
	for (const auto& v : values) {
		if (v.name == name) {
			return &v;
		}
	}
	return nullptr;
}

const core::CableValue* cableOf(const std::vector<core::CableValue>& cables, const std::string& source,
                                const std::string& destination, const std::string& depthOf = {}) {
	for (const auto& c : cables) {
		if (c.cable.source == source && c.cable.destination == destination && c.cable.depthOf == depthOf) {
			return &c;
		}
	}
	return nullptr;
}

const core::SettingChange* changeOf(const core::EditResult& r, const std::string& name) {
	for (const auto& c : r.changes) {
		if (c.name == name) {
			return &c;
		}
	}
	return nullptr;
}

const core::CableChange* cableChangeOf(const core::EditResult& r, const std::string& source,
                                       const std::string& destination, const std::string& depthOf = {}) {
	for (const auto& c : r.cableChanges) {
		if (c.cable.source == source && c.cable.destination == destination && c.cable.depthOf == depthOf) {
			return &c;
		}
	}
	return nullptr;
}

const core::EditError* errorOf(const core::EditResult& r, const std::string& name) {
	for (const auto& e : r.errors) {
		if (e.name == name) {
			return &e;
		}
	}
	return nullptr;
}

std::string describe(const core::EditResult& r) {
	std::string s = r.error;
	for (const auto& c : r.changes) {
		s += " " + c.name + ":" + std::to_string(c.oldValue.number) + "->" + std::to_string(c.newValue.number);
	}
	for (const auto& c : r.cableChanges) {
		s += " " + c.cable.source + "->" + c.cable.destination + "[" + c.cable.depthOf + "]:"
		     + std::to_string(c.oldAmount) + c.oldPolarity + "->" + std::to_string(c.newAmount) + c.newPolarity;
	}
	for (const auto& e : r.errors) {
		s += " ERR " + e.name + ": " + e.message;
	}
	return s;
}

core::EditRequest settings(std::vector<core::SettingValue> values, bool drag = false) {
	core::EditRequest r;
	r.settings = std::move(values);
	r.drag = drag;
	return r;
}

core::EditRequest cables(std::vector<core::CableValue> values, bool drag = false) {
	core::EditRequest r;
	r.cables = std::move(values);
	r.drag = drag;
	return r;
}

core::SettingValue num(const char* name, int64_t value) {
	return {name, core::EditValue::ofNumber(value)};
}

core::CableValue cable(const char* source, const char* destination, int64_t amount, const char* depthOf = "",
                       const char* polarity = "") {
	return {{source, destination, depthOf}, amount, polarity};
}

int64_t live(core::Engine& engine, const char* name) {
	core::EditValue v;
	CHECK_MSG(engine.liveSettingValue(name, &v), name);
	return v.number;
}

// Notes off on every channel, then render until every voice has ended.
void allQuiet(core::Engine& engine) {
	for (uint8_t ch = 0; ch < 16; ++ch) {
		for (uint8_t note : {48, 60, 64}) {
			const uint8_t msg[3] = {static_cast<uint8_t>(0x80 | ch), note, 64};
			engine.midi(msg, 3);
		}
	}
	engine.editorNote(false, 60, 0);
	renderUntil(engine, 10.0, [&] { return engine.voiceCount() == 0; });
}

// The value of `key` in Engine::songFxSummary()'s key=value lines.
std::string fxValue(const std::string& summary, const std::string& key) {
	const std::string k = key + "=";
	for (size_t at = 0; at < summary.size();) {
		const size_t end = summary.find('\n', at);
		const std::string line = summary.substr(at, end == std::string::npos ? std::string::npos : end - at);
		if (line.starts_with(k)) {
			return line.substr(k.size());
		}
		at = end == std::string::npos ? summary.size() : end + 1;
	}
	return "(missing)";
}

// The keys whose values differ between two summaries, as "key: a -> b" lines. With the reverb's ducking at Auto
// (a volume below 0), the AudioEngine takes the sidechain's attack, release and sync from the sound sending the most
// reverb whenever it updates the reverb (AudioEngine::updateReverbParams), so those follow the sounds, not the Song:
// left out then.
std::string fxDiff(const std::string& a, const std::string& b) {
	std::string out;
	for (size_t at = 0; at < a.size();) {
		const size_t end = a.find('\n', at);
		const std::string line = a.substr(at, end == std::string::npos ? std::string::npos : end - at);
		const std::string key = line.substr(0, line.find('='));
		const bool followsSounds = key == "reverb_sidechain_attack" || key == "reverb_sidechain_release"
		                           || key == "reverb_sidechain_sync_file";
		if (followsSounds && fxValue(a, "reverb_sidechain_volume").starts_with("-")
		    && fxValue(b, "reverb_sidechain_volume").starts_with("-")) {
			at = end == std::string::npos ? a.size() : end + 1;
			continue;
		}
		if (fxValue(a, key) != fxValue(b, key)) {
			out += key + ": " + fxValue(a, key) + " -> " + fxValue(b, key) + "; ";
		}
		at = end == std::string::npos ? a.size() : end + 1;
	}
	return out;
}

const core::HiddenSetting* hiddenOf(const std::vector<core::HiddenSetting>& hidden, const std::string& name) {
	for (const auto& h : hidden) {
		if (h.name == name) {
			return &h;
		}
	}
	return nullptr;
}

const core::SettingOptions* optionsOf(const std::vector<core::SettingOptions>& options, const std::string& name) {
	for (const auto& o : options) {
		if (o.name == name) {
			return &o;
		}
	}
	return nullptr;
}

// The XML with the arp's random notePattern masked (docs/implementation-notes/editor.md).
std::string maskNotePattern(std::string xml) {
	const std::string tag = "notePattern=\"";
	for (size_t at = xml.find(tag); at != std::string::npos; at = xml.find(tag, at + 1)) {
		const size_t end = xml.find('"', at + tag.size());
		if (end != std::string::npos) {
			xml.replace(at + tag.size(), end - at - tag.size(), "*");
		}
	}
	return xml;
}

// Zero crossings a second of the left channel, over `seconds`: a held note's pitch, whatever its waveform.
double crossingsPerSecond(core::Engine& engine, double seconds) {
	const size_t frames = static_cast<size_t>(seconds * core::kSampleRate);
	std::vector<int32_t> audio(frames * core::kChannels);
	engine.render(audio.data(), frames);
	int crossings = 0;
	for (size_t f = 1; f < frames; ++f) {
		const int32_t a = audio[(f - 1) * core::kChannels];
		const int32_t b = audio[f * core::kChannels];
		crossings += (a < 0) != (b < 0) ? 1 : 0;
	}
	return crossings / seconds;
}

// 1. Opening, and edits to params and cables with their reports and ramps.
void testOpenAndEdit(core::Engine& engine) {
	core::OpenSoundRequest open;
	open.path = kSine;
	open.name = "Sine Sub";
	open.sourcePath = kSine;
	const core::SoundState s = engine.openSound(open);
	CHECK_MSG(s.ok, s.error);
	CHECK(s.name == "Sine Sub" && s.sourcePath == kSine && s.kind == "synth");
	CHECK(s.warnings.empty());
	const core::SettingValue* lpf = valueOf(s.values, "defaultParams.lpfFrequency");
	CHECK(lpf != nullptr && lpf->value.number == kLpfOpen);
	const core::SettingValue* vol = valueOf(s.values, "defaultParams.volume");
	CHECK(vol != nullptr && vol->value.number == kSineVolume);
	const core::CableValue* vel = cableOf(s.cables, "velocity", "defaultParams.volume");
	CHECK(vel != nullptr && vel->amount == kVelocityToVolume && vel->polarity == "bipolar");
	CHECK(engine.soundOpen());
	CHECK(engine.soundClipIsCurrent());
	// No Setup yet: Auto with an empty Setup is channel 16 and takes every channel.
	core::SetupState st = engine.setupState();
	CHECK(st.active && st.editorChannel == 16 && st.editorAllChannels);

	// It plays from any external channel (rewritten to 16), and a note-off on another channel ends it.
	midi(engine, 0x93, 60, 100);
	renderSeconds(engine, 0.05);
	CHECK_MSG(engine.soundVoiceCount() == 1, std::to_string(engine.soundVoiceCount()));

	// A patched param, typed (not a drag): the report gives the target at once, the param steps there over ~64 ms.
	const int64_t lpfA = 0x40000000;
	core::EditRequest e = settings({num("defaultParams.lpfFrequency", lpfA)});
	e.seq = 7;
	core::EditResult r = engine.edit(e);
	CHECK_MSG(r.ok && r.errors.empty() && r.seq == 7, describe(r));
	const core::SettingChange* c = changeOf(r, "defaultParams.lpfFrequency");
	CHECK_MSG(c != nullptr && c->oldValue.number == kLpfOpen && c->newValue.number == lpfA, describe(r));
	CHECK_MSG(r.changes.size() == 1 && r.cableChanges.empty(), describe(r));
	CHECK(engine.rampsRunning());
	const int64_t firstStep = live(engine, "defaultParams.lpfFrequency");
	CHECK_MSG(firstStep != lpfA && firstStep != kLpfOpen, std::to_string(firstStep)); // step 1 of 32
	CHECK(valueOf(engine.soundState().values, "defaultParams.lpfFrequency")->value.number == lpfA); // the target
	renderSeconds(engine, 0.03);
	const int64_t mid = live(engine, "defaultParams.lpfFrequency");
	CHECK_MSG(mid < firstStep && mid > lpfA, std::to_string(mid)); // still on its way down after 30 ms
	// A second edit to the same param replaces the ramp: old is the first edit's target.
	const int64_t lpfB = 0x70000000; // not where the first ramp is at 30 ms (halfway: 0x60000000)
	r = engine.edit(settings({num("defaultParams.lpfFrequency", lpfB)}));
	c = changeOf(r, "defaultParams.lpfFrequency");
	CHECK_MSG(c != nullptr && c->oldValue.number == lpfA && c->newValue.number == lpfB, describe(r));
	renderSeconds(engine, 0.04);
	CHECK(engine.rampsRunning()); // the new ramp started 40 ms ago: still running
	renderSeconds(engine, 0.04);
	CHECK(!engine.rampsRunning());
	CHECK(live(engine, "defaultParams.lpfFrequency") == lpfB);

	// A drag applies at once.
	r = engine.edit(settings({num("defaultParams.lpfFrequency", 0x50000000)}, true));
	CHECK(!engine.rampsRunning() && live(engine, "defaultParams.lpfFrequency") == 0x50000000);
	CHECK(changeOf(r, "defaultParams.lpfFrequency") != nullptr);

	// Spec-v2 §5.6: reading every Setting and cable after an edit is meant to stay well under a millisecond. Printed
	// for the record (wall time depends on the machine and the sanitizers), not checked.
	{
		const auto t0 = std::chrono::steady_clock::now();
		constexpr int kReads = 100;
		for (int i = 0; i < kReads; ++i) {
			(void)engine.soundState();
		}
		const double us = std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - t0).count();
		std::fprintf(stderr, "a full read of the sound: %.1f us\n", us / kReads);
	}

	// An unpatched param (dragged): the report and the value.
	r = engine.edit(settings({num("defaultParams.equalizer.bass", 0x20000000)}, true));
	c = changeOf(r, "defaultParams.equalizer.bass");
	CHECK_MSG(c != nullptr && c->oldValue.number == 0 && c->newValue.number == 0x20000000, describe(r));
	CHECK(live(engine, "defaultParams.equalizer.bass") == 0x20000000);
	// The same value again changes nothing.
	r = engine.edit(settings({num("defaultParams.equalizer.bass", 0x20000000)}));
	CHECK_MSG(r.changes.empty() && r.errors.empty() && !engine.rampsRunning(), describe(r));

	// A cable made: at once (no ramp), with the firmware's default polarity for its source.
	r = engine.edit(cables({cable("lfo1", "defaultParams.lpfFrequency", 0x10000000)}));
	const core::CableChange* cc = cableChangeOf(r, "lfo1", "defaultParams.lpfFrequency");
	CHECK_MSG(cc != nullptr && cc->oldAmount == 0 && cc->newAmount == 0x10000000 && cc->oldPolarity.empty()
	              && !cc->newPolarity.empty(),
	          describe(r));
	CHECK(!engine.rampsRunning());
	// Its amount changed between two non-zero values: a ramp, reported as its target.
	r = engine.edit(cables({cable("lfo1", "defaultParams.lpfFrequency", 0x20000000)}));
	cc = cableChangeOf(r, "lfo1", "defaultParams.lpfFrequency");
	CHECK_MSG(cc != nullptr && cc->oldAmount == 0x10000000 && cc->newAmount == 0x20000000, describe(r));
	CHECK(engine.rampsRunning());
	CHECK(cableOf(engine.soundState().cables, "lfo1", "defaultParams.lpfFrequency")->amount == 0x20000000);
	renderSeconds(engine, 0.08);
	CHECK(!engine.rampsRunning());
	// A ramp from a negative amount to a positive one passes 0 without deleting the cable.
	r = engine.edit(cables({cable("lfo1", "defaultParams.lpfFrequency", -0x20000000)}, true));
	CHECK_MSG(cableChangeOf(r, "lfo1", "defaultParams.lpfFrequency") != nullptr, describe(r));
	r = engine.edit(cables({cable("lfo1", "defaultParams.lpfFrequency", 0x20000000)}));
	CHECK_MSG(cableChangeOf(r, "lfo1", "defaultParams.lpfFrequency") != nullptr && engine.rampsRunning(), describe(r));
	renderSeconds(engine, 0.08);
	CHECK(!engine.rampsRunning());
	const core::SoundState afterRamp = engine.soundState();
	const core::CableValue* lfoCable = cableOf(afterRamp.cables, "lfo1", "defaultParams.lpfFrequency");
	CHECK_MSG(lfoCable != nullptr && lfoCable->amount == 0x20000000,
	          lfoCable == nullptr ? "gone" : std::to_string(lfoCable->amount));
	// A depth cable: velocity controls the depth of lfo1's cable to the cutoff.
	r = engine.edit(cables({cable("velocity", "defaultParams.lpfFrequency", 0x08000000, "lfo1")}));
	cc = cableChangeOf(r, "velocity", "defaultParams.lpfFrequency", "lfo1");
	CHECK_MSG(cc != nullptr && cc->oldAmount == 0 && cc->newAmount == 0x08000000, describe(r));
	CHECK(cableOf(engine.soundState().cables, "velocity", "defaultParams.lpfFrequency", "lfo1") != nullptr);
	// Its polarity is a value: changed alone, the amount stays.
	r = engine.edit(cables({cable("velocity", "defaultParams.lpfFrequency", 0x08000000, "lfo1", "unipolar")}));
	cc = cableChangeOf(r, "velocity", "defaultParams.lpfFrequency", "lfo1");
	CHECK_MSG(cc != nullptr && cc->oldPolarity == "bipolar" && cc->newPolarity == "unipolar"
	              && cc->oldAmount == cc->newAmount,
	          describe(r));
	// Deleted at 0, at once: the depth cable, then the cable.
	r = engine.edit(cables({cable("velocity", "defaultParams.lpfFrequency", 0, "lfo1")}));
	cc = cableChangeOf(r, "velocity", "defaultParams.lpfFrequency", "lfo1");
	CHECK_MSG(cc != nullptr && cc->newAmount == 0 && cc->newPolarity.empty(), describe(r));
	r = engine.edit(cables({cable("lfo1", "defaultParams.lpfFrequency", 0)}));
	cc = cableChangeOf(r, "lfo1", "defaultParams.lpfFrequency");
	CHECK_MSG(cc != nullptr && cc->oldAmount == 0x20000000 && cc->newAmount == 0, describe(r));
	CHECK(!engine.rampsRunning());
	CHECK(cableOf(engine.soundState().cables, "lfo1", "defaultParams.lpfFrequency") == nullptr);
	// A cable row is a Setting: Vibrato is lfo1 -> pitch.
	r = engine.edit(settings({num("lfo1->cable.pitch", 0x01000000)}));
	c = changeOf(r, "lfo1->cable.pitch");
	CHECK_MSG(c != nullptr && c->oldValue.number == 0 && c->newValue.number == 0x01000000, describe(r));
	cc = cableChangeOf(r, "lfo1", "cable.pitch");
	CHECK_MSG(cc != nullptr && cc->newAmount == 0x01000000, describe(r));

	// Refusals, item by item; the rest of the edit applies. Clamped values come back clamped.
	core::EditRequest bad;
	bad.drag = true;
	CHECK(engine.edit(settings({num("defaultParams.oscAPulseWidth", 0x10000000)}, true)).errors.empty());
	bad.settings = {num("no.such.setting", 1), {"defaultParams.lpfResonance", core::EditValue::ofText("loud")},
	                num("osc1.dx7patch", 1), num("mode", 1), num("defaultParams.hpfFrequency", 0x10000000),
	                num("defaultParams.oscAPulseWidth", -5), num("defaultParams.pan", int64_t{1} << 40)};
	bad.cables = {cable("envelope1", "defaultParams.volume", 0x10000000),   // envelopes on volume: refused
	              cable("velocity", "cable.localVolume", 0x10000000),       // the wrong source for that name
	              cable("nosource", "defaultParams.pan", 0x10000000),       // no such source
	              cable("lfo3", "defaultParams.pan", int64_t{1} << 40),     // clamped to the cable maximum
	              cable("lfo1", "defaultParams.pan", 0x10000000, "", "sideways")};
	r = engine.edit(bad);
	CHECK_MSG(r.ok, describe(r));
	CHECK(errorOf(r, "no.such.setting") != nullptr);
	CHECK(errorOf(r, "defaultParams.lpfResonance") != nullptr);
	CHECK(errorOf(r, "osc1.dx7patch") != nullptr);
	CHECK(errorOf(r, "mode") != nullptr);
	CHECK(errorOf(r, "envelope1->defaultParams.volume") != nullptr);
	CHECK(errorOf(r, "velocity->cable.localVolume") != nullptr);
	CHECK(errorOf(r, "nosource->defaultParams.pan") != nullptr);
	CHECK(errorOf(r, "lfo1->defaultParams.pan") != nullptr);
	CHECK_MSG(r.errors.size() == 8, describe(r));
	c = changeOf(r, "defaultParams.hpfFrequency");
	CHECK_MSG(c != nullptr && c->newValue.number == 0x10000000, describe(r));
	c = changeOf(r, "defaultParams.oscAPulseWidth");
	CHECK_MSG(c != nullptr && c->newValue.number == 0, describe(r)); // its range is 0 to INT32_MAX
	c = changeOf(r, "defaultParams.pan");
	CHECK_MSG(c != nullptr && c->newValue.number == 0x7FFFFFFF, describe(r));
	cc = cableChangeOf(r, "lfo3", "defaultParams.pan");
	CHECK_MSG(cc != nullptr && cc->newAmount == 1073741823, describe(r));
	CHECK(cableOf(engine.soundState().cables, "envelope1", "defaultParams.volume") == nullptr);

	// Note off on another channel (the rewrite), then every voice ends.
	midi(engine, 0x85, 60, 64);
	renderUntil(engine, 5.0, [&] { return engine.soundVoiceCount() == 0; });
	CHECK_MSG(engine.soundVoiceCount() == 0, std::to_string(engine.soundVoiceCount()));
	allQuiet(engine);
	CHECK(engine.voiceCount() == 0);
}

// 2. A file's cables an edit can't make, and cables with no protocol name.
void testKeptCables(core::Engine& engine) {
	core::OpenSoundRequest open;
	open.xml = kOddCablesXml;
	open.name = "Odd cables";
	const core::SoundState s = engine.openSound(open);
	CHECK_MSG(s.ok, s.error);
	CHECK(s.sourcePath.empty());
	std::string warnings;
	for (const auto& w : s.warnings) {
		warnings += w + "; ";
	}
	// lfo1 -> GLOBAL_NONE and lfo3 -> an unresolved range: kept, left out of cables[], one warning each.
	CHECK_MSG(s.warnings.size() == 2 && warnings.find("none") != std::string::npos
	              && warnings.find("range") != std::string::npos,
	          warnings);
	CHECK(cableOf(s.cables, "lfo1", "none") == nullptr);
	CHECK_MSG(s.cables.size() == 2, std::to_string(s.cables.size()));
	const core::CableValue* env = cableOf(s.cables, "envelope2", "defaultParams.volume");
	CHECK(env != nullptr && env->amount == 0x10000000);
	CHECK(engine.soundClipIsCurrent());
	// The refused cable kept from the file: its amount and polarity can't change, but it can be deleted.
	core::EditResult r = engine.edit(cables({cable("envelope2", "defaultParams.volume", 0x20000000)}, true));
	CHECK_MSG(errorOf(r, "envelope2->defaultParams.volume") != nullptr && r.cableChanges.empty(), describe(r));
	r = engine.edit(cables({cable("envelope2", "defaultParams.volume", 0x10000000, "", "unipolar")}, true));
	CHECK_MSG(errorOf(r, "envelope2->defaultParams.volume") != nullptr && r.cableChanges.empty(), describe(r));
	// The same amount and no polarity: nothing to change, no error.
	r = engine.edit(cables({cable("envelope2", "defaultParams.volume", 0x10000000)}));
	CHECK_MSG(r.errors.empty() && r.cableChanges.empty(), describe(r));
	// A depth cable on it follows the menu's rule for a range (SourceSelection::sourceIsAllowed): a global source may
	// control any cable's amount, whatever the controlled cable's own source (E43, the firmware wins over E42's
	// stricter check). A local source may control only a cable to a local param, which volume's LOCAL_VOLUME is.
	r = engine.edit(cables({cable("lfo1", "defaultParams.volume", 0x08000000, "envelope2")}, true));
	CHECK_MSG(r.errors.empty() && cableChangeOf(r, "lfo1", "defaultParams.volume", "envelope2") != nullptr,
	          describe(r));
	r = engine.edit(cables({cable("lfo1", "defaultParams.volume", 0, "envelope2")}));
	CHECK_MSG(r.errors.empty() && cableChangeOf(r, "lfo1", "defaultParams.volume", "envelope2") != nullptr,
	          describe(r));
	r = engine.edit(cables({cable("envelope2", "defaultParams.volume", 0)}));
	const core::CableChange* cc = cableChangeOf(r, "envelope2", "defaultParams.volume");
	CHECK_MSG(r.errors.empty() && cc != nullptr && cc->newAmount == 0, describe(r));
	// The nameless ones are still there: another open's warnings would list them; this sound keeps them.
	CHECK(engine.soundState().warnings.empty()); // warned once, at the open
	engine.editorNote(true, 60, 100);
	renderSeconds(engine, 0.1);
	CHECK(engine.soundVoiceCount() == 1);
	engine.editorNote(false, 60, 0);
	renderUntil(engine, 5.0, [&] { return engine.voiceCount() == 0; });
	CHECK(engine.voiceCount() == 0);
}

// 3. Beside a Setup: its own channel, Auto, refusals, all 16 bound; Audition's channel; the current clip; a copy.
void testBesideSetup(core::Engine& engine) {
	core::OpenSoundRequest open;
	open.path = kSine;
	open.name = "Sine";
	open.sourcePath = kSine;
	CHECK(engine.openSound(open).ok);

	// A Setup with a binding: Auto is the highest free channel (16), and no longer takes every channel.
	core::SetupResult sr = engine.setSetup({{1, kDub}});
	CHECK_MSG(sr.ok, sr.error);
	CHECK(sr.editorChannel == 16 && !sr.editorAllChannels);
	CHECK(engine.soundClipIsCurrent());
	midi(engine, 0x91, 60, 100); // channel 2: nobody's
	renderSeconds(engine, 0.05);
	CHECK(engine.voiceCount() == 0);
	midi(engine, 0x9F, 60, 100); // channel 16: the editor's
	renderSeconds(engine, 0.05);
	CHECK(engine.soundVoiceCount() == 1 && engine.voiceCount() == 1);
	midi(engine, 0x90, 64, 100); // channel 1: the binding's
	renderSeconds(engine, 0.05);
	CHECK(engine.soundVoiceCount() == 1 && engine.voiceCount() == 2);
	allQuiet(engine);

	// A given editor channel; a Setup that binds it is refused as a whole.
	sr = engine.setSetup({{1, kDub}}, "", 5);
	CHECK(sr.ok && sr.editorChannel == 5 && !sr.editorAllChannels);
	sr = engine.setSetup({{1, kDub}, {5, kMelodica}}, "", 5);
	CHECK_MSG(!sr.ok && sr.error.find("editor") != std::string::npos, sr.error);
	CHECK(engine.setupState().bindings.size() == 1 && engine.setupState().editorChannel == 5);
	midi(engine, 0x94, 60, 100);
	renderSeconds(engine, 0.05);
	CHECK(engine.soundVoiceCount() == 1);
	// Moving the editor's channel releases its held note.
	sr = engine.setSetup({{1, kDub}}, "", 0);
	CHECK(sr.ok && sr.editorChannel == 16);
	renderUntil(engine, 5.0, [&] { return engine.soundVoiceCount() == 0; });
	CHECK(engine.soundVoiceCount() == 0);

	// An Audition takes the highest channel with neither a binding nor the editor, and never sounds the editor.
	core::AuditionResult ar = engine.audition(kMelodica, 60, 100, 300);
	CHECK_MSG(ar.ok && ar.channel == 15, ar.error + " ch " + std::to_string(ar.channel));
	renderSeconds(engine, 0.1);
	CHECK(engine.soundVoiceCount() == 0 && engine.voiceCount() == 1);
	CHECK(engine.soundClipIsCurrent());
	allQuiet(engine);

	// An empty Setup: Auto plays from every channel; an Audition goes below it, and external MIDI on the Audition's
	// channel is rewritten to the editor's, so it still plays the Editor sound while the Audition plays.
	sr = engine.setSetup({});
	CHECK(sr.ok && sr.editorChannel == 16 && sr.editorAllChannels);
	ar = engine.audition(kMelodica, 48, 100, 500);
	CHECK_MSG(ar.ok && ar.channel == 15, ar.error);
	renderSeconds(engine, 0.05);
	CHECK(engine.soundVoiceCount() == 0);
	midi(engine, 0x9E, 64, 100); // channel 15
	renderSeconds(engine, 0.05);
	CHECK_MSG(engine.soundVoiceCount() == 1 && engine.voiceCount() == 2, std::to_string(engine.voiceCount()));
	midi(engine, 0x8E, 64, 64);
	CHECK(engine.soundClipIsCurrent());
	allQuiet(engine);
	// The Engine's own MIDI (serve's `Note`, E44) isn't rewritten (spec-v2 §5.2): channel 3 has nobody, so it plays
	// nothing, while the same message from outside plays the Editor sound.
	{
		const uint8_t on[3] = {0x92, 60, 100};
		const uint8_t off[3] = {0x82, 60, 64};
		CHECK(engine.midi(on, 3, false));
		renderSeconds(engine, 0.05);
		CHECK_MSG(engine.voiceCount() == 0, std::to_string(engine.voiceCount()));
		CHECK(engine.midi(off, 3, false));
		CHECK(engine.midi(on, 3));
		renderSeconds(engine, 0.05);
		CHECK(engine.soundVoiceCount() == 1);
		CHECK(engine.midi(off, 3));
		allQuiet(engine);
	}

	// All 16 bound: no channel; only the Engine's own editor notes play it.
	std::vector<core::SetupBinding> all;
	for (int32_t ch = 1; ch <= 16; ++ch) {
		all.push_back({ch, ch % 2 == 0 ? kDub : kMelodica});
	}
	sr = engine.setSetup(all);
	CHECK_MSG(sr.ok && sr.editorChannel == 0 && !sr.editorAllChannels, sr.error);
	CHECK(engine.soundClipIsCurrent());
	CHECK(!engine.audition(kSine, 60, 100, 100).ok);
	midi(engine, 0x9F, 60, 100);
	renderSeconds(engine, 0.05);
	CHECK(engine.soundVoiceCount() == 0);
	CHECK(engine.editorNote(true, 64, 100));
	renderSeconds(engine, 0.05);
	CHECK(engine.soundVoiceCount() == 1);
	CHECK(engine.editorNote(false, 64, 0));
	allQuiet(engine);
	CHECK(engine.voiceCount() == 0);

	// A binding's preset opened in the editor is a copy: silencing the editor leaves the binding's level alone.
	sr = engine.setSetup({{1, kSine}});
	CHECK(sr.ok && sr.editorChannel == 16);
	CHECK(engine.openSound(open).ok);
	renderUntil(engine, 10.0, [&] { return engine.setupState().retiring == 0; });
	midi(engine, 0x90, 60, 100);
	renderSeconds(engine, 0.3);
	const double bindingBefore = rmsDb(engine, 0.3);
	midi(engine, 0x80, 60, 64);
	allQuiet(engine);
	core::EditResult r = engine.edit(settings({num("defaultParams.volume", INT32_MIN)}, true));
	CHECK_MSG(changeOf(r, "defaultParams.volume") != nullptr, describe(r));
	midi(engine, 0x90, 60, 100);
	renderSeconds(engine, 0.3);
	const double bindingAfter = rmsDb(engine, 0.3);
	CHECK_MSG(std::fabs(bindingAfter - bindingBefore) < 0.5,
	          std::to_string(bindingBefore) + " vs " + std::to_string(bindingAfter));
	midi(engine, 0x80, 60, 64);
	allQuiet(engine);
	midi(engine, 0x9F, 60, 100);
	renderSeconds(engine, 0.3);
	CHECK(engine.soundVoiceCount() == 1);
	const double editorLevel = rmsDb(engine, 0.3);
	CHECK_MSG(editorLevel < bindingBefore - 30.0, std::to_string(editorLevel));
	midi(engine, 0x8F, 60, 64);
	allQuiet(engine);

	// Closing releases it; it is freed once silent. Unloading the Setup takes an open sound with it (E44 brings it
	// back after a Piece).
	std::string error;
	CHECK(engine.closeSound(&error));
	CHECK(!engine.soundOpen());
	CHECK(!engine.closeSound(&error));
	CHECK(!engine.edit(settings({num("defaultParams.volume", 0)})).ok);
	renderUntil(engine, 10.0, [&] { return engine.setupState().retiring == 0; });
	CHECK(engine.setupState().retiring == 0);
	CHECK(engine.openSound(open).ok);
	CHECK(engine.unloadSetup("piece", &error));
	CHECK(!engine.soundOpen());
}

// 4. The overlay writer (E44, spec-v2 §5.7): the firmware's writer into the overlay, read back through FatFS.
void testOverlayWriter(core::Engine& engine) {
	std::string xml;
	std::string error;
	CHECK(!engine.soundOpen()); // testBesideSetup's unloadSetup took it
	CHECK(!engine.writeSound("_ENGINE/EDITOR.XML", &xml, &error) && error == "no sound is open");

	core::OpenSoundRequest open;
	open.path = kSine;
	open.name = "Sine";
	open.sourcePath = kSine;
	CHECK(engine.openSound(open).ok);
	// A typed edit ramps; the writer finishes the ramp first, so the file holds the target the reply gave.
	core::EditResult r = engine.edit(settings({num("defaultParams.lpfFrequency", 0x30000000)}));
	CHECK_MSG(changeOf(r, "defaultParams.lpfFrequency") != nullptr, describe(r));
	r = engine.edit(cables({cable("lfo1", "defaultParams.pan", 0x10000000)}));
	CHECK_MSG(cableChangeOf(r, "lfo1", "defaultParams.pan") != nullptr, describe(r));
	r = engine.edit(settings({{"osc1.type", core::EditValue::ofText("saw")}}));
	CHECK_MSG(changeOf(r, "osc1.type") != nullptr, describe(r));
	r = engine.edit(settings({num("defaultParams.volume", 0x20000000)}));
	CHECK(engine.rampsRunning());
	const core::SoundState before = engine.soundState();
	CHECK_MSG(engine.writeSound("_ENGINE/EDITOR.XML", &xml, &error), error);
	CHECK(!engine.rampsRunning());
	CHECK(live(engine, "defaultParams.volume") == 0x20000000);
	CHECK(xml.rfind("<?xml", 0) == 0 && xml.find("<sound") != std::string::npos
	      && xml.find("</sound>") != std::string::npos);
	CHECK(xml.find("0x20000000") != std::string::npos);

	// Opening what it wrote gives the same values and cables.
	core::OpenSoundRequest again;
	again.xml = xml;
	again.name = "Sine";
	const core::SoundState reopened = engine.openSound(again);
	CHECK_MSG(reopened.ok, reopened.error);
	CHECK(reopened.values.size() == before.values.size());
	for (const core::SettingValue& v : before.values) {
		const core::SettingValue* w = valueOf(reopened.values, v.name);
		CHECK_MSG(w != nullptr && w->value == v.value, v.name);
	}
	CHECK(reopened.cables.size() == before.cables.size());
	for (const core::CableValue& c : before.cables) {
		const core::CableValue* d = cableOf(reopened.cables, c.cable.source, c.cable.destination);
		CHECK_MSG(d != nullptr && d->amount == c.amount && d->polarity == c.polarity,
		          c.cable.source + "->" + c.cable.destination);
	}

	// Writing the same overlay file again and again doesn't grow the overlay (about 1000 recovery copies).
	size_t sectorsAfterFew = 0;
	for (int i = 0; i < 1000; ++i) {
		engine.edit(settings({num("defaultParams.pan", (i % 2) == 0 ? 0x10000000 : -0x10000000)}, true));
		if (!engine.writeSound("_ENGINE/EDITOR.XML", &xml, &error)) {
			CHECK_MSG(false, error);
			break;
		}
		if (i == 4) {
			sectorsAfterFew = deluge::engine::platform::writeOverlaySectorCount();
		}
	}
	const size_t sectorsAfterAll = deluge::engine::platform::writeOverlaySectorCount();
	CHECK_MSG(sectorsAfterAll == sectorsAfterFew,
	          std::to_string(sectorsAfterFew) + " sectors after 5 writes, " + std::to_string(sectorsAfterAll)
	              + " after 1000");
	CHECK(engine.closeSound(&error));
}

// 5. Saving and late files (E45, spec-v2 §6.1, §6.3).
void testSaveAndLateFiles(core::Engine& engine, const std::string& card) {
	// The booted image's files, as the card folder has them.
	const core::CardFile* sine = nullptr;
	for (const core::CardFile& f : engine.bootedCardFiles()) {
		sine = f.path == kSine ? &f : sine;
	}
	struct stat st {};
	CHECK(::stat((card + "/" + kSine).c_str(), &st) == 0);
	CHECK(sine != nullptr && sine->size == static_cast<uint64_t>(st.st_size)
	      && sine->mtimeNs == static_cast<int64_t>(st.st_mtimespec.tv_sec) * 1'000'000'000LL + st.st_mtimespec.tv_nsec);

	// A save over a Binding's file: the Binding plays as it loaded, the overlay has the new file, and the sound takes
	// the file's name and path.
	core::SetupResult sr = engine.setSetup({{1, kSine}});
	CHECK(sr.ok && sr.editorChannel == 16);
	core::OpenSoundRequest open;
	open.path = kSine;
	open.name = "Sine";
	CHECK(engine.openSound(open).ok);
	renderUntil(engine, 10.0, [&] { return engine.setupState().retiring == 0; });
	midi(engine, 0x90, 60, 100);
	renderSeconds(engine, 0.3);
	const double bindingBefore = rmsDb(engine, 0.3);
	midi(engine, 0x80, 60, 64);
	allQuiet(engine);
	core::EditResult r = engine.edit(settings({num("defaultParams.volume", INT32_MIN)}, true));
	CHECK_MSG(changeOf(r, "defaultParams.volume") != nullptr, describe(r));
	std::string xml;
	std::string error;
	CHECK_MSG(engine.writeSound(kSine, &xml, &error), error);
	CHECK(engine.nameSound("GEN Sine Sub", kSine, &error));
	const core::SoundState named = engine.soundState();
	CHECK(named.name == "GEN Sine Sub" && named.sourcePath == kSine);
	midi(engine, 0x90, 60, 100);
	renderSeconds(engine, 0.3);
	const double bindingAfter = rmsDb(engine, 0.3);
	CHECK_MSG(std::fabs(bindingAfter - bindingBefore) < 0.5,
	          std::to_string(bindingBefore) + " vs " + std::to_string(bindingAfter));
	midi(engine, 0x80, 60, 64);
	allQuiet(engine);
	open.name = "again";
	const core::SoundState reopened = engine.openSound(open);
	CHECK_MSG(reopened.ok, reopened.error);
	const core::SettingValue* volume = valueOf(reopened.values, "defaultParams.volume");
	CHECK(volume != nullptr && volume->value.number == INT32_MIN);

	// A late file: its bytes go into the overlay, in a folder the image lacks, and open from there.
	r = engine.edit(settings({num("defaultParams.lpfFrequency", 0x30000000)}));
	CHECK_MSG(engine.writeSound("_ENGINE/LATE-SOURCE.XML", &xml, &error), error);
	CHECK_MSG(engine.writeCardFile("SYNTHS/LATE/Late Sine.XML", xml, &error), error);
	core::OpenSoundRequest late;
	late.path = "SYNTHS/LATE/Late Sine.XML";
	late.name = "Late Sine";
	const core::SoundState lateOpened = engine.openSound(late);
	CHECK_MSG(lateOpened.ok, lateOpened.error);
	const core::SettingValue* lpf = valueOf(lateOpened.values, "defaultParams.lpfFrequency");
	CHECK(lpf != nullptr && lpf->value.number == 0x30000000);
	// Written again with other bytes, it holds only those.
	CHECK_MSG(engine.writeCardFile("SYNTHS/LATE/Late Sine.XML", "short", &error), error);
	CHECK(!engine.openSound(late).ok); // not a preset any more
	CHECK(engine.closeSound(&error));
	CHECK(!engine.nameSound("x", "SYNTHS/X.XML", &error) && error == "no sound is open");
	CHECK(engine.unloadSetup("done", &error));
}

void testEditLines() {
	edit::EditLine e;
	std::string err;
	CHECK(edit::parseEditLine("edit open SYNTHS/GENERATIVE/GEN Sine Sub.XML", &e, &err));
	CHECK(e.kind == edit::EditLineKind::Open && e.path == "SYNTHS/GENERATIVE/GEN Sine Sub.XML");
	CHECK(edit::parseEditLine("edit close", &e, &err) && e.kind == edit::EditLineKind::Close);
	CHECK(edit::parseEditLine("edit save SYNTHS/MY SOUND.XML", &e, &err) && e.kind == edit::EditLineKind::Save
	      && e.path == "SYNTHS/MY SOUND.XML");
	CHECK(!edit::parseEditLine("edit save", &e, &err));
	CHECK(edit::parseEditLine("edit get defaultParams.volume", &e, &err) && e.kind == edit::EditLineKind::Get
	      && e.name == "defaultParams.volume");
	CHECK(edit::parseEditLine("edit note on 60 90", &e, &err) && e.kind == edit::EditLineKind::Note && e.noteOn
	      && e.note == 60 && e.velocity == 90);
	CHECK(edit::parseEditLine("edit note off 60", &e, &err) && !e.noteOn);
	CHECK(!edit::parseEditLine("edit note on 200", &e, &err));
	CHECK_MSG(edit::parseEditLine("edit drag seq=9 defaultParams.volume=0x80000000 defaultParams.pan=-5 "
	                              "osc1.type=saw name=\"12 3\" cable:lfo1:defaultParams.pan=100 "
	                              "cable:velocity:defaultParams.lpfFrequency:lfo1=0x10000000/unipolar",
	                              &e, &err),
	          err);
	CHECK(e.kind == edit::EditLineKind::Edit && e.request.drag && e.request.seq == 9);
	CHECK(e.request.settings.size() == 4 && e.request.cables.size() == 2);
	if (e.request.settings.size() == 4 && e.request.cables.size() == 2) {
		CHECK(!e.request.settings[0].value.isText && e.request.settings[0].value.number == INT32_MIN);
		CHECK(e.request.settings[1].value.number == -5);
		CHECK(e.request.settings[2].value.isText && e.request.settings[2].value.text == "saw");
		CHECK(e.request.settings[3].value.isText && e.request.settings[3].value.text == "12 3");
		CHECK(e.request.cables[0].cable == (core::CableId{"lfo1", "defaultParams.pan", ""})
		      && e.request.cables[0].amount == 100 && e.request.cables[0].polarity.empty());
		CHECK(e.request.cables[1].cable == (core::CableId{"velocity", "defaultParams.lpfFrequency", "lfo1"})
		      && e.request.cables[1].amount == 0x10000000 && e.request.cables[1].polarity == "unipolar");
	}
	CHECK(!edit::parseEditLine("edit", &e, &err));
	CHECK(!edit::parseEditLine("edit drag", &e, &err));
	CHECK(!edit::parseEditLine("edit cable:lfo1=5", &e, &err));
	CHECK(!edit::parseEditLine("edit cable:lfo1:defaultParams.pan=x", &e, &err));
	CHECK(!edit::parseEditLine("edit =5", &e, &err));
	CHECK(!edit::parseEditLine("edit name=\"open", &e, &err));
	CHECK(!edit::parseEditLine("edit seq=x a=1", &e, &err));
	// A script's setup runs to its last load or `edit open`; edit lines after it are play lines.
	core::TestScript script;
	CHECK_MSG(core::parseTestScript("edit open SYNTHS/A.XML\nmidi 9f 3c 64\nwait 100\nedit a=1\nwait 50\n", &script,
	                                &err),
	          err);
	CHECK(script.setupLines.size() == 1 && script.playLines.size() == 4 && script.playMilliseconds == 150);
	CHECK(!core::parseTestScript("midi 9f 3c 64\nwait 100\n", &script, &err)
	      && err.find("edit open") != std::string::npos);
}

// 6. The values the user may try (E51, spec-v2 §15): the Song's reverb with its sidechain and the clip's two bend
// ranges, through the same edits, hidden as the firmware's isRelevant() says, never written, and the reverb back to
// the Song's own when the sound closes and at an FX song change (compared on the whole Song FX summary, as
// test_setup --fx-song compares them).
void testTryUnsaved(core::Engine& engine) {
	constexpr const char* kFxSong = "SONGS/FX SONG.XML";
	std::string err;
	allQuiet(engine);
	CHECK_MSG(engine.setSetup({}, "").ok, "an empty Setup, no FX song");
	const std::string blank = engine.songFxSummary();
	CHECK(fxValue(blank, "audio_engine_reverb_model") == "1");

	// A plain sine (testSaveAndLateFiles left GEN Sine Sub silent in the overlay).
	std::string sine = kOddCablesXml;
	sine.erase(sine.find("\t\t<patchCables>"), sine.find("</patchCables>") + 15 - sine.find("\t\t<patchCables>"));
	core::OpenSoundRequest open;
	open.xml = sine;
	open.name = "Sine";
	core::SoundState s = engine.openSound(open);
	CHECK_MSG(s.ok, s.error);
	// Every value §15 brings back, with the blank song's reverb and a new clip's bend ranges, as the menu shows them;
	// not the play direction.
	const std::vector<std::pair<const char*, int64_t>> expected = {
	    {"song.reverb.roomSize", 30}, {"song.reverb.dampening", 36}, {"song.reverb.width", 50},
	    {"song.reverb.model", 1},     {"song.reverb.pan", 0},        {"song.reverb.hpf", 0},
	    {"song.reverb.lpf", 50},      {"song.reverb.compressor.volume", -1},
	    {"song.reverb.compressor.shape", 18},
	    {"song.reverb.compressor.attack", 7}, {"song.reverb.compressor.release", 28},
	    {"clip.bendRange", 2},        {"clip.bendRangeMPE", 48}};
	for (const auto& [name, value] : expected) {
		const core::SettingValue* v = valueOf(s.values, name);
		CHECK_MSG(v != nullptr && !v->value.isText && v->value.number == value,
		          std::string(name) + " = " + (v == nullptr ? "(none)" : std::to_string(v->value.number)));
	}
	const core::SettingValue* sync = valueOf(s.values, "song.reverb.compressor.sync");
	CHECK_MSG(sync != nullptr && sync->value.isText && sync->value.text == "0:" + fxValue(blank, "reverb_sidechain_sync_file"),
	          sync == nullptr ? "(none)" : sync->value.text);
	CHECK(valueOf(s.values, "clip.sequenceDirection") == nullptr);
	// The Mutable reverb shows its filters; an Auto ducking hides the sidechain's other items.
	CHECK(hiddenOf(s.hidden, "song.reverb.hpf") == nullptr && hiddenOf(s.hidden, "song.reverb.lpf") == nullptr);
	for (const char* name : {"song.reverb.compressor.shape", "song.reverb.compressor.attack",
	                         "song.reverb.compressor.release", "song.reverb.compressor.sync"}) {
		const core::HiddenSetting* h = hiddenOf(s.hidden, name);
		CHECK_MSG(h != nullptr && h->reason == "The reverb's sidechain volume is Auto", name);
	}
	CHECK(hiddenOf(s.hidden, "clip.bendRange") == nullptr && hiddenOf(s.hidden, "clip.bendRangeMPE") == nullptr);
	CHECK(hiddenOf(s.hidden, "song.reverb.compressor.volume") == nullptr);
	const core::SettingOptions* models = optionsOf(s.options, "song.reverb.model");
	CHECK(models != nullptr && models->choices.size() == 3 && models->choices[0].value == core::EditValue::ofNumber(0)
	      && models->choices[0].label == "Freeverb" && models->choices[2].label == "Digital");
	const core::SettingOptions* syncs = optionsOf(s.options, "song.reverb.compressor.sync");
	CHECK(syncs != nullptr && syncs->choices.size() == 10 && syncs->choices[0].value == core::EditValue::ofText("0:0"));

	std::string before;
	CHECK_MSG(engine.writeSound("_ENGINE/E51A.XML", &before, &err), err);

	// The Song's reverb: the AudioEngine's live one changes, not the Song's own.
	core::EditResult r = engine.edit(settings({num("song.reverb.roomSize", 40)}));
	const core::SettingChange* room = changeOf(r, "song.reverb.roomSize");
	CHECK_MSG(r.ok && r.errors.empty() && room != nullptr && room->oldValue.number == 30 && room->newValue.number == 40,
	          describe(r));
	CHECK(r.changes.size() == 1 && !r.hiddenChanged);
	std::string now = engine.songFxSummary();
	CHECK_MSG(fxValue(now, "audio_engine_reverb_room_size") == "0.800", now);
	CHECK(fxValue(now, "reverb_room_size") == fxValue(blank, "reverb_room_size"));
	// Out of range: the item's own clamp.
	r = engine.edit(settings({num("song.reverb.width", 99)}));
	CHECK_MSG(changeOf(r, "song.reverb.width") == nullptr && r.errors.empty(), describe(r)); // 50 already
	CHECK(engine.edit(settings({{"song.reverb.width", core::EditValue::ofText("x")}})).errors.size() == 1);
	CHECK(errorOf(engine.edit(settings({num("clip.sequenceDirection", 1)})), "clip.sequenceDirection") != nullptr);

	// Another model; the filters show for it too.
	r = engine.edit(settings({num("song.reverb.hpf", 10), num("song.reverb.model", 2)}));
	CHECK_MSG(r.errors.empty() && changeOf(r, "song.reverb.hpf") != nullptr && changeOf(r, "song.reverb.model") != nullptr,
	          describe(r));
	now = engine.songFxSummary();
	CHECK_MSG(fxValue(now, "audio_engine_reverb_model") == "2" && fxValue(now, "audio_engine_reverb_hpf") == "0.200", now);
	// The Freeverb hides the filters (reverb/hpf.h, lpf.h), and an edit to one is refused. Under ASan+UBSan this
	// switch is F11's test: before it, Freeverb() read roomsize, damp and width before it set them.
	r = engine.edit(settings({num("song.reverb.model", 0)}));
	CHECK_MSG(r.errors.empty() && changeOf(r, "song.reverb.model") != nullptr && r.hiddenChanged, describe(r));
	for (const char* name : {"song.reverb.hpf", "song.reverb.lpf"}) {
		const core::HiddenSetting* h = hiddenOf(r.hidden, name);
		CHECK_MSG(h != nullptr && h->reason == "Only the Mutable and Digital reverbs", name);
	}
	CHECK(fxValue(engine.songFxSummary(), "audio_engine_reverb_model") == "0");
	r = engine.edit(settings({num("song.reverb.lpf", 20)}));
	CHECK_MSG(errorOf(r, "song.reverb.lpf") != nullptr && r.changes.empty(), describe(r));
	// And back to the Mutable: the filters show again.
	r = engine.edit(settings({num("song.reverb.model", 1)}));
	CHECK_MSG(r.errors.empty() && changeOf(r, "song.reverb.model") != nullptr && r.hiddenChanged, describe(r));
	CHECK(hiddenOf(r.hidden, "song.reverb.hpf") == nullptr && hiddenOf(r.hidden, "song.reverb.lpf") == nullptr);
	CHECK(fxValue(engine.songFxSummary(), "audio_engine_reverb_model") == "1");
	// A hidden item (the ducking's attack while its volume is Auto, sidechain/attack.h's isRelevant()) is refused.
	r = engine.edit(settings({num("song.reverb.compressor.attack", 20)}));
	CHECK_MSG(errorOf(r, "song.reverb.compressor.attack") != nullptr && r.changes.empty(), describe(r));
	// The volume goes first (changes_shown), so the items it shows apply in the same edit, listed before it.
	r = engine.edit(settings({num("song.reverb.compressor.attack", 20), num("song.reverb.compressor.volume", 10),
	                          {"song.reverb.compressor.sync", core::EditValue::ofText("0:8")}}));
	CHECK_MSG(r.errors.empty() && r.hiddenChanged && changeOf(r, "song.reverb.compressor.attack") != nullptr
	              && changeOf(r, "song.reverb.compressor.sync") != nullptr,
	          describe(r));
	CHECK(hiddenOf(r.hidden, "song.reverb.compressor.shape") == nullptr);
	now = engine.songFxSummary();
	CHECK_MSG(fxValue(now, "reverb_sidechain_volume") == std::to_string(10 * 21474836)
	              && fxValue(now, "reverb_sidechain_sync_file") == "8",
	          now);
	CHECK(fxValue(now, "reverb_sidechain_volume") != fxValue(blank, "reverb_sidechain_volume"));

	// The bend ranges: the clip's, and they take effect. A held note bent all the way up plays 10 semitones higher
	// with a range of 12 than with 2.
	r = engine.edit(settings({num("clip.bendRange", 12)}));
	CHECK_MSG(r.errors.empty() && changeOf(r, "clip.bendRange") != nullptr, describe(r));
	r = engine.edit(settings({num("clip.bendRangeMPE", 24)}));
	CHECK_MSG(r.errors.empty() && changeOf(r, "clip.bendRangeMPE") != nullptr, describe(r));
	auto bentPitch = [&](int64_t range) {
		CHECK(engine.edit(settings({num("clip.bendRange", range)})).ok);
		midi(engine, 0x9F, 48, 100);
		renderSeconds(engine, 0.1);
		midi(engine, 0xEF, 0x7F, 0x7F);
		renderSeconds(engine, 0.3);
		const double rate = crossingsPerSecond(engine, 0.5);
		midi(engine, 0xEF, 0x00, 0x40);
		midi(engine, 0x8F, 48, 64);
		allQuiet(engine);
		return rate;
	};
	const double two = bentPitch(2);
	const double twelve = bentPitch(12);
	const double want = std::pow(2.0, 10.0 / 12.0);
	CHECK_MSG(two > 0 && std::fabs(twelve / two - want) < 0.03 * want,
	          std::to_string(two) + " -> " + std::to_string(twelve) + " crossings/s");

	// Never written: the sound's XML is what it was (the arp's random note pattern aside), and holds no bend range.
	std::string after;
	CHECK_MSG(engine.writeSound("_ENGINE/E51B.XML", &after, &err), err);
	CHECK(maskNotePattern(after) == maskNotePattern(before));
	CHECK(after.find("bendRange") == std::string::npos && after.find("roomSize") == std::string::npos);

	// Closing the sound: the Song's own reverb again, every Song FX value as before; the bend ranges went with it.
	CHECK(engine.closeSound(&err));
	CHECK_MSG(fxDiff(blank, engine.songFxSummary()).empty(), fxDiff(blank, engine.songFxSummary()));
	s = engine.openSound(open);
	CHECK(s.ok && valueOf(s.values, "clip.bendRange")->value.number == 2
	      && valueOf(s.values, "song.reverb.roomSize")->value.number == 30);

	// Opening another sound closes this one.
	CHECK(engine.edit(settings({num("song.reverb.roomSize", 45)})).changes.size() == 1);
	core::OpenSoundRequest dub;
	dub.path = kDub;
	dub.name = "GEN Dub Sub";
	s = engine.openSound(dub);
	CHECK(s.ok && valueOf(s.values, "song.reverb.roomSize")->value.number == 30);
	CHECK_MSG(fxDiff(blank, engine.songFxSummary()).empty(), fxDiff(blank, engine.songFxSummary()));

	// An FX song: its reverb is the one tried against, and the one that comes back.
	CHECK(engine.setSetup({}, kFxSong).fxSong.status == core::FxSongStatus::Applied);
	const std::string fx = engine.songFxSummary();
	CHECK(fx != blank && fxValue(fx, "audio_engine_reverb_room_size") == "0.900");
	s = engine.soundState();
	CHECK(valueOf(s.values, "song.reverb.roomSize")->value.number == 45);
	CHECK(engine.edit(settings({num("song.reverb.roomSize", 20)})).changes.size() == 1);
	// The same FX song again changes nothing: the tried reverb stays.
	CHECK(engine.setSetup({}, kFxSong).fxSong.status == core::FxSongStatus::Unchanged);
	CHECK(fxValue(engine.songFxSummary(), "audio_engine_reverb_room_size") == "0.400");
	CHECK(engine.closeSound(&err));
	CHECK_MSG(fxDiff(fx, engine.songFxSummary()).empty(), fxDiff(fx, engine.songFxSummary()));
	// The next FX song change (here to None) puts its reverb in, the tried one gone.
	s = engine.openSound(open);
	CHECK(s.ok && engine.edit(settings({num("song.reverb.roomSize", 20)})).changes.size() == 1);
	CHECK(engine.setSetup({}, "").fxSong.status == core::FxSongStatus::Applied);
	CHECK_MSG(fxDiff(blank, engine.songFxSummary()).empty(), fxDiff(blank, engine.songFxSummary()));
	CHECK(valueOf(engine.soundState().values, "song.reverb.roomSize")->value.number == 30);
	// Unloading the Setup for a Piece frees the sound: its reverb goes back too.
	CHECK(engine.edit(settings({num("song.reverb.roomSize", 20)})).changes.size() == 1);
	CHECK_MSG(engine.unloadSetup("test", &err), err);
	CHECK_MSG(fxDiff(blank, engine.songFxSummary()).empty(), fxDiff(blank, engine.songFxSummary()));
	CHECK(!engine.soundOpen());
}

int runEngineTests(const std::string& card, const std::string& tmp) {
	core::Engine engine;
	core::Config cfg;
	cfg.cardFolder = card;
	cfg.cardCacheDir = tmp + "/cache";
	std::string err;
	if (!engine.boot(cfg, &err)) {
		std::fprintf(stderr, "boot failed: %s\n", err.c_str());
		return 2;
	}
	const uint64_t overrunsAtBoot = engine.dmaOverruns();
	testOpenAndEdit(engine);
	testKeptCables(engine);
	testBesideSetup(engine);
	testOverlayWriter(engine);
	testSaveAndLateFiles(engine, card);
	testTryUnsaved(engine);
	CHECK(engine.voiceCount() == 0);
	CHECK(engine.dmaOverruns() == overrunsAtBoot);
	std::fprintf(stderr, "editor tests: %d failure(s)\n", gFailures);
	return gFailures == 0 ? 0 : 1;
}

} // namespace

int main(int argc, char** argv) {
	int status = 2;
	if (argc == 2 && std::strcmp(argv[1], "--unit-pure") == 0) {
		testEditLines();
		std::fprintf(stderr, "edit line unit tests: %d failure(s)\n", gFailures);
		status = gFailures == 0 ? 0 : 1;
	}
	else if (argc == 4 && std::strcmp(argv[1], "--engine") == 0) {
		status = runEngineTests(argv[2], argv[3]);
	}
	else {
		std::fprintf(stderr, "usage: test_editor --unit-pure | --engine CARD TMP\n");
	}
	std::fflush(nullptr);
	std::_Exit(status);
}
