// Samples in the editor (E53, spec-v2 §13.2) through the Engine API: an oscillator's file (`osc<n>.fileName`, the
// sample browser's load) and its four markers (`osc<n>.zone.*`, the LoopPoint route), in a Synth and in a Kit drum;
// a multisample read-only.
//
//   test_sample --engine CARD TMP      the behaviour checks (exit 1 on a failure)
//
// CARD: a CC0 card (tools/cc0_card.py with --extra tests/fixtures/cc0-kit). No audio leaves the process.
#include "core/engine.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <climits>
#include <cstring>
#include <string>
#include <vector>

namespace core = deluge::engine::core;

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

constexpr const char* kKit = "KITS/E52 CC0 KIT.XML";
constexpr const char* kSine = "SYNTHS/GENERATIVE/GEN Sine Sub.XML";
constexpr const char* kRide = "SAMPLES/DRUMS/Ride/GEN Ride 1.wav";
// test_sample.py copies a CC0 drum here: the sample browser sends a "kick" to the sidechain.
constexpr const char* kKick = "SAMPLES/TEST/GEN Kick 1.wav";
constexpr const char* kRiser = "SAMPLES/FX/Riser/GEN Riser 1.wav";

template <typename Done>
void renderUntil(core::Engine& engine, double seconds, Done done) {
	const size_t step = core::kSampleRate / 1000; // 1 ms
	for (size_t f = 0; f < static_cast<size_t>(seconds * core::kSampleRate) && !done(); f += step) {
		engine.render(nullptr, step);
	}
}

// The loudest sample the Engine renders over `seconds`.
int64_t peakOver(core::Engine& engine, double seconds) {
	const size_t step = core::kSampleRate / 1000;
	std::vector<int32_t> buffer(step * 2);
	int64_t peak = 0;
	for (size_t f = 0; f < static_cast<size_t>(seconds * core::kSampleRate); f += step) {
		engine.render(buffer.data(), step);
		for (int32_t v : buffer) {
			peak = std::max<int64_t>(peak, std::llabs(v));
		}
	}
	return peak;
}

const core::SettingValue* valueOf(const core::SoundState& s, const std::string& name) {
	for (const auto& v : s.values) {
		if (v.name == name) {
			return &v;
		}
	}
	return nullptr;
}

int64_t numberOf(const core::SoundState& s, const std::string& name) {
	const core::SettingValue* v = valueOf(s, name);
	return v != nullptr && !v->value.isText ? v->value.number : -1;
}

std::string textOf(const core::SoundState& s, const std::string& name) {
	const core::SettingValue* v = valueOf(s, name);
	return v != nullptr && v->value.isText ? v->value.text : "<none>";
}

bool hidden(const core::SoundState& s, const std::string& name) {
	return std::any_of(s.hidden.begin(), s.hidden.end(), [&](const auto& h) { return h.name == name; });
}

const core::SettingChange* changeOf(const core::EditResult& r, const std::string& name) {
	for (const auto& c : r.changes) {
		if (c.name == name) {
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
		s += " " + c.name;
	}
	for (const auto& e : r.errors) {
		s += " ERR " + e.name + ": " + e.message;
	}
	return s;
}

core::SettingValue num(const std::string& name, int64_t v) {
	return {name, core::EditValue::ofNumber(v)};
}

core::SettingValue txt(const std::string& name, const std::string& v) {
	return {name, core::EditValue::ofText(v)};
}

core::EditResult edit(core::Engine& engine, std::vector<core::SettingValue> settings) {
	core::EditRequest r;
	r.settings = std::move(settings);
	r.drag = true;
	return engine.edit(r);
}

// The edit that puts back what `r` changed: each change's old value, in the reply's (catalogue) order.
core::EditResult undo(core::Engine& engine, const core::EditResult& r) {
	std::vector<core::SettingValue> back;
	for (const auto& c : r.changes) {
		back.push_back({c.name, c.oldValue});
	}
	return edit(engine, back);
}

core::SoundState open(core::Engine& engine, const char* path, const char* name) {
	core::OpenSoundRequest r;
	r.path = path;
	r.name = name;
	r.sourcePath = path;
	return engine.openSound(r);
}

core::SoundState openXml(core::Engine& engine, const std::string& xml) {
	core::OpenSoundRequest r;
	r.xml = xml;
	r.name = "again";
	return engine.openSound(r);
}

std::string written(core::Engine& engine) {
	std::string xml;
	std::string error;
	CHECK_MSG(engine.writeSound("_ENGINE/TEST SAMPLE.XML", &xml, &error), error);
	return xml;
}

bool sameValues(const core::SoundState& a, const core::SoundState& b, std::string* diff) {
	for (const auto& v : a.values) {
		const core::SettingValue* w = valueOf(b, v.name);
		if (w == nullptr || !(w->value == v.value)) {
			*diff += " " + v.name;
		}
	}
	return diff->empty() && a.values.size() == b.values.size();
}

// A Synth's sine oscillator takes a sample: it becomes a Sample oscillator with the whole file between its markers,
// the sample Settings show, it plays, and the reply's old values undo it.
void testSynthAssign(core::Engine& engine) {
	const core::SoundState before = open(engine, kSine, "GEN Sine Sub");
	CHECK_MSG(before.ok, before.error);
	CHECK(textOf(before, "osc1.fileName").empty());
	CHECK(numberOf(before, "osc1.sampleRanges") == 0);
	CHECK(numberOf(before, "osc1.zone.startSamplePos") == 0);
	CHECK(hidden(before, "osc1.zone.startSamplePos"));
	CHECK(!hidden(before, "osc1.fileName"));

	const core::EditResult r = edit(engine, {txt("osc1.fileName", kRide)});
	CHECK_MSG(r.ok && r.errors.empty(), describe(r));
	const core::SettingChange* file = changeOf(r, "osc1.fileName");
	CHECK(file != nullptr && file->newValue.text == kRide);
	const core::SettingChange* type = changeOf(r, "osc1.type");
	CHECK(type != nullptr && type->newValue.text == "sample");
	CHECK(r.hiddenChanged);
	const core::SoundState s = engine.soundState();
	CHECK(numberOf(s, "osc1.sampleRanges") == 1);
	CHECK(numberOf(s, "osc1.zone.startSamplePos") == 0);
	const int64_t length = numberOf(s, "osc1.zone.endSamplePos");
	CHECK_MSG(length > 1000, std::to_string(length));
	CHECK(!hidden(s, "osc1.zone.startSamplePos") && !hidden(s, "osc1.zone.endLoopPos"));
	CHECK(numberOf(s, "osc1.loopMode") >= 0);

	// It plays.
	CHECK(engine.editorNote(true, 60, 100));
	const int64_t peak = peakOver(engine, 0.2);
	engine.editorNote(false, 60, 0);
	CHECK_MSG(peak > 1000, std::to_string(peak));
	renderUntil(engine, 10.0, [&] { return engine.soundVoiceCount() == 0; });

	// Undo: every value as it was.
	const core::EditResult u = undo(engine, r);
	CHECK_MSG(u.ok && u.errors.empty(), describe(u));
	std::string diff;
	CHECK_MSG(sameValues(before, engine.soundState(), &diff), diff);
	CHECK(textOf(engine.soundState(), "osc1.type") == textOf(before, "osc1.type"));
}

// Start and end through the LoopPoint route: set, clamped into the file, kept in order, saved, and re-saved byte for
// byte; the loop points with them.
void testMarkers(core::Engine& engine) {
	open(engine, kSine, "GEN Sine Sub");
	CHECK_MSG(edit(engine, {txt("osc1.fileName", kRiser)}).errors.empty(), "assign");
	const int64_t length = numberOf(engine.soundState(), "osc1.zone.endSamplePos");
	CHECK(length > 10000);

	core::EditResult r = edit(engine, {num("osc1.zone.startSamplePos", 100), num("osc1.zone.endSamplePos", length - 200)});
	CHECK_MSG(r.ok && r.errors.empty(), describe(r));
	CHECK(changeOf(r, "osc1.zone.startSamplePos") != nullptr && changeOf(r, "osc1.zone.endSamplePos") != nullptr);
	core::SoundState s = engine.soundState();
	CHECK(numberOf(s, "osc1.zone.startSamplePos") == 100 && numberOf(s, "osc1.zone.endSamplePos") == length - 200);

	// The loop points.
	r = edit(engine, {num("osc1.loopMode", 2), num("osc1.zone.startLoopPos", 1000),
	                  num("osc1.zone.endLoopPos", 5000)});
	CHECK_MSG(r.errors.empty(), describe(r));
	s = engine.soundState();
	CHECK(numberOf(s, "osc1.zone.startLoopPos") == 1000 && numberOf(s, "osc1.zone.endLoopPos") == 5000);

	// Past the end: clamped to the file's end (not time-stretched), as the marker editor's encoder clamps.
	r = edit(engine, {num("osc1.zone.endSamplePos", int64_t{1} << 40)});
	CHECK_MSG(r.errors.empty(), describe(r));
	CHECK(numberOf(engine.soundState(), "osc1.zone.endSamplePos") == length);

	// Out of order: refused, nothing changes.
	const std::string xmlBefore = written(engine);
	r = edit(engine, {num("osc1.zone.startSamplePos", 6000)}); // past the loop end
	CHECK(errorOf(r, "osc1.zone.startSamplePos") != nullptr && r.changes.empty());
	r = edit(engine, {num("osc1.zone.startLoopPos", 5000)}); // on the loop end
	CHECK(errorOf(r, "osc1.zone.startLoopPos") != nullptr && r.changes.empty());
	// No two markers in one place, as in the marker editor: a loop point on the start or the end is refused.
	r = edit(engine, {num("osc1.zone.startLoopPos", 100)});
	CHECK_MSG(errorOf(r, "osc1.zone.startLoopPos") != nullptr && r.changes.empty(), describe(r));
	r = edit(engine, {num("osc1.zone.endLoopPos", length)});
	CHECK_MSG(errorOf(r, "osc1.zone.endLoopPos") != nullptr && r.changes.empty(), describe(r));
	CHECK(written(engine) == xmlBefore);

	// Several markers in one edit keep their order as a whole: start past the old end, with the end moved too.
	r = edit(engine, {num("osc1.zone.startLoopPos", 0), num("osc1.zone.endLoopPos", 0),
	                  num("osc1.zone.endSamplePos", length), num("osc1.zone.startSamplePos", length - 50)});
	CHECK_MSG(r.errors.empty(), describe(r));
	const core::EditResult back = undo(engine, r);
	CHECK_MSG(back.errors.empty(), describe(back));
	CHECK(written(engine) == xmlBefore);

	// A wrong type.
	r = edit(engine, {txt("osc1.zone.startSamplePos", "x")});
	CHECK(errorOf(r, "osc1.zone.startSamplePos") != nullptr);

	// The writer writes them; that file re-writes byte for byte.
	const std::string first = written(engine);
	CHECK_MSG(first.find("startSamplePos=\"100\"") != std::string::npos, first);
	CHECK(first.find("startLoopPos=\"1000\"") != std::string::npos);
	CHECK(first.find("endLoopPos=\"5000\"") != std::string::npos);
	CHECK(first.find(std::string("fileName=\"") + kRiser + "\"") != std::string::npos);
	const core::SoundState again = openXml(engine, first);
	CHECK_MSG(again.ok, again.error);
	CHECK(numberOf(again, "osc1.zone.startSamplePos") == 100);
	CHECK_MSG(written(engine) == first, "a written Synth with markers re-writes byte for byte");
}

// A time-stretched end may pass the file's end; a loop point may not (padAction refuses one at or past the length).
void testStretchedEnd(core::Engine& engine) {
	open(engine, kSine, "GEN Sine Sub");
	CHECK_MSG(edit(engine, {txt("osc1.fileName", kRiser)}).errors.empty(), "assign");
	const int64_t length = numberOf(engine.soundState(), "osc1.zone.endSamplePos");
	core::EditResult r = edit(engine, {num("osc1.loopMode", 3), num("osc1.zone.endSamplePos", length + 1000)});
	CHECK_MSG(r.errors.empty(), describe(r));
	CHECK(numberOf(engine.soundState(), "osc1.zone.endSamplePos") == length + 1000);
	r = edit(engine, {num("osc1.zone.startLoopPos", length)});
	CHECK_MSG(errorOf(r, "osc1.zone.startLoopPos") != nullptr && r.changes.empty(), describe(r));
	r = edit(engine, {num("osc1.zone.startLoopPos", length - 1)});
	CHECK_MSG(r.errors.empty(), describe(r));
}

// The undo of an edit sent the other way round: the reply's old values with the file last, so that the Engine's
// first pass, not the order, puts the file before the rest (spec-v2 §5.4).
core::EditResult undoFileLast(core::Engine& engine, const core::EditResult& r) {
	std::vector<core::SettingValue> back;
	std::vector<core::SettingValue> files;
	for (const auto& c : r.changes) {
		(c.name.ends_with(".fileName") ? files : back).push_back({c.name, c.oldValue});
	}
	back.insert(back.end(), files.begin(), files.end());
	return edit(engine, back);
}

// Replacing a sample resets what the browser sets; the reply carries those Settings, changed or not, and its undo puts
// the sound back byte for byte: a Synth oscillator's repeat mode, markers and pitch.
void testSynthReplaceUndo(core::Engine& engine) {
	open(engine, kSine, "GEN Sine Sub");
	CHECK_MSG(edit(engine, {txt("osc1.fileName", kRiser)}).errors.empty(), "assign");
	CHECK(numberOf(engine.soundState(), "osc1.loopMode") == 0); // 8 s: Cut
	core::EditResult r = edit(engine, {num("osc1.loopMode", 1), num("osc1.zone.startSamplePos", 300),
	                                   num("osc1.transpose", 5), num("osc1.cents", 7)});
	CHECK_MSG(r.errors.empty(), describe(r));
	const std::string before = written(engine);

	r = edit(engine, {txt("osc1.fileName", kRide)}); // 1.6 s: Once stays Once
	CHECK_MSG(r.errors.empty(), describe(r));
	const core::SettingChange* loop = changeOf(r, "osc1.loopMode");
	CHECK_MSG(loop != nullptr && loop->oldValue == loop->newValue, describe(r)); // carried unchanged
	for (const char* name : {"osc1.transpose", "osc1.cents", "osc1.zone.startSamplePos", "osc1.zone.endSamplePos",
	                         "osc1.zone.startLoopPos", "osc1.zone.endLoopPos", "defaultParams.oscAVolume"}) {
		CHECK_MSG(changeOf(r, name) != nullptr, name);
	}
	CHECK(changeOf(r, "osc2.loopMode") == nullptr);

	const core::EditResult u = undoFileLast(engine, r);
	CHECK_MSG(u.errors.empty(), describe(u));
	CHECK_MSG(written(engine) == before, "the undo of a replacement puts the Synth back byte for byte");
	// An edit that loads no file carries nothing unchanged.
	r = edit(engine, {num("osc1.loopMode", 2)});
	CHECK_MSG(changeOf(r, "osc1.loopMode") != nullptr && changeOf(r, "osc1.transpose") == nullptr, describe(r));

	// The other way: an edit that takes the file away (emptied, or another type) carries them too, since its undo
	// loads the file again.
	r = edit(engine, {num("osc1.loopMode", 0), num("defaultParams.oscAVolume", INT32_MIN)});
	CHECK_MSG(r.errors.empty(), describe(r));
	const std::string loaded = written(engine);
	for (const core::SettingValue& away : {txt("osc1.fileName", ""), txt("osc1.type", "saw")}) {
		r = edit(engine, {away});
		CHECK_MSG(r.errors.empty() && changeOf(r, "osc1.loopMode") != nullptr
		              && changeOf(r, "defaultParams.oscAVolume") != nullptr,
		          describe(r));
		const core::EditResult back = undoFileLast(engine, r);
		CHECK_MSG(back.errors.empty(), describe(back));
		CHECK_MSG(written(engine) == loaded, "the undo of taking the file away puts the Synth back: " + away.name);
	}
}

// The same for a drum: its name and sidechain send too.
void testDrumReplaceUndo(core::Engine& engine) {
	open(engine, kKit, "E52 CC0 KIT");
	CHECK_MSG(edit(engine, {txt("soundSources.0.osc1.fileName", kKick)}).errors.empty(), "assign");
	core::EditResult r = edit(engine, {txt("soundSources.0.name", "My Drum"), num("soundSources.0.sideChainSend", 0),
	                                   num("soundSources.0.osc1.loopMode", 0)});
	CHECK_MSG(r.errors.empty(), describe(r));
	const std::string before = written(engine);

	r = edit(engine, {txt("soundSources.0.osc1.fileName", kRide)});
	CHECK_MSG(r.errors.empty(), describe(r));
	CHECK(changeOf(r, "soundSources.0.sideChainSend") != nullptr && changeOf(r, "soundSources.0.name") != nullptr);
	const core::EditResult u = undoFileLast(engine, r);
	CHECK_MSG(u.errors.empty(), describe(u));
	CHECK_MSG(written(engine) == before, "the undo of a replacement puts the drum back byte for byte");

	// Emptied: the undo loads the file again, and the name, repeat mode and send go back after it.
	r = edit(engine, {txt("soundSources.0.osc1.fileName", "")});
	CHECK_MSG(r.errors.empty() && changeOf(r, "soundSources.0.name") != nullptr, describe(r));
	core::EditResult back = undoFileLast(engine, r);
	CHECK_MSG(back.errors.empty(), describe(back));
	CHECK_MSG(written(engine) == before, "the undo of an emptied drum puts it back byte for byte");

	// Another drum takes the kick, its send off and a name of its own, then loses the file.
	CHECK_MSG(edit(engine, {txt("soundSources.3.osc1.fileName", kKick)}).errors.empty(), "assign drum 3");
	r = edit(engine, {num("soundSources.3.sideChainSend", 0), txt("soundSources.3.name", "Woody")});
	CHECK_MSG(r.errors.empty(), describe(r));
	const std::string woody = written(engine);
	r = edit(engine, {txt("soundSources.3.osc1.fileName", "")});
	CHECK_MSG(r.errors.empty(), describe(r));
	back = undoFileLast(engine, r);
	CHECK_MSG(back.errors.empty(), describe(back));
	CHECK_MSG(written(engine) == woody, "the undo of an emptied kick drum keeps its send and name");
}

// Refusals: a file the card hasn't got, a Wavetable oscillator (E54), a hidden Setting, the read-only range count.
void testRefusals(core::Engine& engine) {
	open(engine, kSine, "GEN Sine Sub");
	const std::string before = written(engine);
	core::EditResult r = edit(engine, {txt("osc1.fileName", "SAMPLES/NOT THERE.wav")});
	CHECK_MSG(errorOf(r, "osc1.fileName") != nullptr && r.changes.empty(), describe(r));
	r = edit(engine, {num("osc1.fileName", 3)});
	CHECK(errorOf(r, "osc1.fileName") != nullptr);
	r = edit(engine, {num("osc1.sampleRanges", 2)});
	CHECK(errorOf(r, "osc1.sampleRanges") != nullptr && r.changes.empty());
	r = edit(engine, {num("osc1.zone.startSamplePos", 10)}); // hidden: no sample
	CHECK(errorOf(r, "osc1.zone.startSamplePos") != nullptr);
	CHECK(written(engine) == before);
	// A file that is there but isn't a sample: refused before anything changes, a sample in place kept too.
	r = edit(engine, {txt("osc1.fileName", kSine)});
	CHECK_MSG(errorOf(r, "osc1.fileName") != nullptr && r.changes.empty(), describe(r));
	CHECK(written(engine) == before);
	CHECK_MSG(edit(engine, {txt("osc1.fileName", kRide)}).errors.empty(), "assign");
	const std::string withRide = written(engine);
	r = edit(engine, {txt("osc1.fileName", kSine)});
	CHECK_MSG(errorOf(r, "osc1.fileName") != nullptr && r.changes.empty(), describe(r));
	CHECK(written(engine) == withRide);
	CHECK(textOf(engine.soundState(), "osc1.fileName") == kRide);
	open(engine, kSine, "GEN Sine Sub");

	r = edit(engine, {txt("osc1.type", "wavetable")});
	CHECK_MSG(r.errors.empty(), describe(r));
	r = edit(engine, {txt("osc1.fileName", kRide)});
	const core::EditError* wt = errorOf(r, "osc1.fileName");
	CHECK_MSG(wt != nullptr && wt->message.find("isn't a wavetable") != std::string::npos, describe(r)); // E54: refused, not loaded as a sample

	// FM loads no file: hidden.
	r = edit(engine, {txt("mode", "fm")});
	CHECK_MSG(r.errors.empty(), describe(r));
	CHECK(hidden(engine.soundState(), "osc1.fileName"));
}

// Two sample ranges: read-only here, with their count.
void testMultisample(core::Engine& engine) {
	open(engine, kSine, "GEN Sine Sub");
	edit(engine, {txt("osc1.fileName", kRide)});
	std::string xml = written(engine);
	// The writer's osc1, replaced by a two-range one (the firmware's own multisample form).
	const size_t osc = xml.find("<osc1");
	const size_t end = xml.find("</osc1>");
	CHECK(osc != std::string::npos && end != std::string::npos);
	if (osc == std::string::npos || end == std::string::npos) {
		return;
	}
	const std::string zone = "<zone startSamplePos=\"0\" endSamplePos=\"1000\" />";
	xml.replace(osc, end - osc, std::string("<osc1 type=\"sample\" loopMode=\"1\" reversed=\"0\" timeStretchEnable=\"0\" "
	                                         "timeStretchAmount=\"0\">\n<sampleRanges>\n<sampleRange rangeTopNote=\"60\" "
	                                         "fileName=\"")
	                                 + kRide + "\">" + zone + "</sampleRange>\n<sampleRange fileName=\"" + kKick + "\">"
	                                 + zone + "</sampleRange>\n</sampleRanges>\n");
	const core::SoundState s = openXml(engine, xml);
	CHECK_MSG(s.ok, s.error + "\n" + xml.substr(osc, 600));
	CHECK_MSG(numberOf(s, "osc1.sampleRanges") == 2, std::to_string(numberOf(s, "osc1.sampleRanges")));
	CHECK(textOf(s, "osc1.fileName").empty());
	CHECK(numberOf(s, "osc1.zone.endSamplePos") == 0);
	core::EditResult r = edit(engine, {txt("osc1.fileName", kRide)});
	const core::EditError* e = errorOf(r, "osc1.fileName");
	CHECK_MSG(e != nullptr && e->message.find("Multisample, 2 zones") != std::string::npos, describe(r));
	const std::string kept = written(engine);
	CHECK(kept.find("<sampleRanges>") != std::string::npos);
	r = edit(engine, {num("osc1.zone.startSamplePos", 10)});
	CHECK(errorOf(r, "osc1.zone.startSamplePos") != nullptr);
	CHECK(written(engine) == kept);
}

// A Kit drum takes a sample as the browser loads one into a drum: named after the file, a kick sending to the
// sidechain; it plays on its note; its markers save; an empty file unloads it (no range, as a new sample drum).
void testDrum(core::Engine& engine) {
	const core::SoundState kit = open(engine, kKit, "E52 CC0 KIT");
	CHECK_MSG(kit.ok, kit.error);
	CHECK(textOf(kit, "soundSources.0.osc1.fileName") == "SAMPLES/DRUMS/Clap/GEN Clap 1.wav");
	CHECK(numberOf(kit, "soundSources.0.osc1.sampleRanges") == 1);
	const core::EditResult r = edit(engine, {txt("soundSources.0.osc1.fileName", kKick)});
	CHECK_MSG(r.ok && r.errors.empty(), describe(r));
	const core::SoundState s = engine.soundState();
	CHECK_MSG(textOf(s, "soundSources.0.name") == "GEN Kick 1", textOf(s, "soundSources.0.name"));
	CHECK(numberOf(s, "soundSources.0.sideChainSend") == 2147483647);
	CHECK(textOf(s, "soundSources.0.osc1.fileName") == kKick);
	CHECK(changeOf(r, "soundSources.0.name") != nullptr);
	CHECK(engine.editorNote(true, 36, 100));
	renderUntil(engine, 0.05, [] { return false; });
	CHECK(engine.kitDrumVoiceCount(0) > 0);
	engine.editorNote(false, 36, 0);
	renderUntil(engine, 10.0, [&] { return engine.soundVoiceCount() == 0; });

	const int64_t length = numberOf(s, "soundSources.0.osc1.zone.endSamplePos");
	CHECK(edit(engine, {num("soundSources.0.osc1.zone.endSamplePos", length - 10)}).errors.empty());
	const std::string first = written(engine);
	CHECK(first.find("endSamplePos=\"" + std::to_string(length - 10) + "\"") != std::string::npos);
	CHECK_MSG(openXml(engine, first).ok, "reopen");
	CHECK_MSG(written(engine) == first, "a written Kit with markers re-writes byte for byte");

	// Unloading.
	const core::EditResult off = edit(engine, {txt("soundSources.0.osc1.fileName", "")});
	CHECK_MSG(off.errors.empty(), describe(off));
	const core::SoundState none = engine.soundState();
	CHECK(textOf(none, "soundSources.0.osc1.fileName").empty());
	CHECK(numberOf(none, "soundSources.0.osc1.sampleRanges") == 0);
	CHECK(numberOf(none, "soundSources.0.osc1.zone.endSamplePos") == 0);
	CHECK(hidden(none, "soundSources.0.osc1.zone.startSamplePos"));
	const core::EditResult on = undo(engine, off);
	CHECK_MSG(on.errors.empty(), describe(on));
	CHECK_MSG(written(engine) == first, "undoing the unload puts the drum back byte for byte");

	// A new drum (no sample) takes one, and the undo leaves it as it was.
	core::EditKitRequest add;
	add.op = core::EditKitRequest::Op::AddDrum;
	add.after = 0;
	const core::KitChangeResult added = engine.editKit(add);
	CHECK_MSG(added.ok, added.error);
	const core::SoundState fresh = engine.soundState();
	CHECK(textOf(fresh, "soundSources.1.osc1.fileName").empty());
	const core::EditResult a = edit(engine, {txt("soundSources.1.osc1.fileName", kRide)});
	CHECK_MSG(a.errors.empty(), describe(a));
	CHECK(textOf(engine.soundState(), "soundSources.1.name") == "GEN Ride 1");
	const core::EditResult u = undo(engine, a);
	CHECK_MSG(u.errors.empty(), describe(u));
	std::string diff;
	CHECK_MSG(sameValues(fresh, engine.soundState(), &diff), diff);
}

// OpenSound{kit_from_sample} (spec-v2 §13.3): an unsaved Kit with the firmware's new drum, selected, playing the
// sample and named after it; when it can't be made, the sound open before stays.
void testKitFromSample(core::Engine& engine) {
	const core::SoundState sine = open(engine, kSine, "GEN Sine Sub");
	CHECK_MSG(sine.ok, sine.error);
	core::OpenSoundRequest r;
	r.kitFromSample = kRide;
	r.name = "GEN Ride 1 Kit";
	const core::SoundState kit = engine.openSound(r);
	CHECK_MSG(kit.ok, kit.error);
	CHECK(kit.kind == "kit" && kit.name == "GEN Ride 1 Kit" && kit.sourcePath.empty());
	CHECK(kit.drums.size() == 1);
	if (kit.drums.size() == 1) {
		CHECK_MSG(kit.drums[0].name == "GEN Ride 1", kit.drums[0].name);
		CHECK(kit.drums[0].kind == "sound" && kit.drums[0].samplePath == kRide);
	}
	CHECK(textOf(kit, "soundSources.0.osc1.fileName") == kRide);
	CHECK(numberOf(kit, "soundSources.0.osc1.zone.endSamplePos") > 1000);
	const std::string xml = written(engine);
	CHECK_MSG(xml.find("<selectedDrumIndex>0</selectedDrumIndex>") != std::string::npos, xml.substr(0, 400));
	CHECK(engine.editorNote(true, 36, 100));
	renderUntil(engine, 0.05, [] { return false; });
	CHECK(engine.kitDrumVoiceCount(0) > 0);
	engine.editorNote(false, 36, 0);
	renderUntil(engine, 10.0, [&] { return engine.soundVoiceCount() == 0; });
	CHECK_MSG(openXml(engine, xml).ok, "the new Kit reopens");
	CHECK_MSG(written(engine) == xml, "and re-writes byte for byte");

	// Refused: the sound open before stays.
	open(engine, kSine, "GEN Sine Sub");
	const std::string before = written(engine);
	r.kitFromSample = "SAMPLES/NOT THERE.wav";
	core::SoundState no = engine.openSound(r);
	CHECK(!no.ok && no.error.find("no such sample") != std::string::npos);
	r.kitFromSample = kKit; // not a sample: the firmware won't load it
	no = engine.openSound(r);
	CHECK_MSG(!no.ok, no.error);
	CHECK(engine.soundState().kind == "synth");
	CHECK_MSG(written(engine) == before, "the Synth open before comes back");
}

bool boot(core::Engine& engine, const std::string& card, const std::string& tmp) {
	core::Config cfg;
	cfg.cardFolder = card;
	cfg.cardCacheDir = tmp + "/cache";
	std::string err;
	if (!engine.boot(cfg, &err)) {
		std::fprintf(stderr, "boot failed: %s\n", err.c_str());
		return false;
	}
	return true;
}

int runEngineTests(const std::string& card, const std::string& tmp) {
	core::Engine engine;
	if (!boot(engine, card, tmp)) {
		return 2;
	}
	const uint64_t overrunsAtBoot = engine.dmaOverruns();
	testSynthAssign(engine);
	testMarkers(engine);
	testStretchedEnd(engine);
	testSynthReplaceUndo(engine);
	testDrumReplaceUndo(engine);
	testRefusals(engine);
	testMultisample(engine);
	testDrum(engine);
	testKitFromSample(engine);
	renderUntil(engine, 10.0, [&] { return engine.voiceCount() == 0; });
	CHECK(engine.voiceCount() == 0);
	CHECK(engine.dmaOverruns() == overrunsAtBoot);
	std::fprintf(stderr, "sample tests: %d failure(s)\n", gFailures);
	return gFailures == 0 ? 0 : 1;
}

} // namespace

int main(int argc, char** argv) {
	int status = 2;
	if (argc == 4 && std::strcmp(argv[1], "--engine") == 0) {
		status = runEngineTests(argv[2], argv[3]);
	}
	else {
		std::fprintf(stderr, "usage: test_sample --engine CARD TMP\n");
	}
	std::fflush(nullptr);
	std::_Exit(status);
}
