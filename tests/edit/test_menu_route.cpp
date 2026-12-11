// The menu route (E43, spec-v2 §5.4, §5.5) through the Engine API: Settings that aren't params set through the
// firmware's menu items, the first pass, voice-killing Settings, hidden Settings and options from the firmware.
//
//   test_menu_route --engine CARD TMP        the behaviour checks (exit 1 on a failure)
//   test_menu_route --walk CARD TMP PLAN     sets every Setting of PLAN in each synth mode and back, printing what
//                                            happened; tests/edit/test_menu_route.py judges it against the catalogue
//   test_menu_route --shown CARD TMP         walks synth modes, oscillator types and the other show-changing Settings,
//                                            printing each state and what the menu hides in it, for the "shown when"
//                                            check (spec-v2 §4.3)
//
// CARD: a copy of firmware/pack/ (CC0). No audio leaves the process: renders are discarded.
#include "core/engine.h"

#include <algorithm>

#include <cstdio>
#include <cstring>
#include <fstream>
#include <sstream>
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

constexpr const char* kSine = "SYNTHS/GENERATIVE/GEN Sine Sub.XML";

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

// A value as the walk prints it: one word (a DX7 voice name's spaces print as '_', so the line splits on spaces).
std::string text(const core::EditValue& v) {
	if (!v.isText) {
		return "N:" + std::to_string(v.number);
	}
	std::string t = v.text;
	std::replace(t.begin(), t.end(), ' ', '_');
	return "T:" + t;
}

core::EditValue parseValue(const std::string& s) {
	if (s.rfind("T:", 0) == 0) {
		return core::EditValue::ofText(s.substr(2));
	}
	return core::EditValue::ofNumber(std::stoll(s.substr(s.rfind("N:", 0) == 0 ? 2 : 0)));
}

core::SettingValue txt(const char* name, const char* value) {
	return {name, core::EditValue::ofText(value)};
}

core::SettingValue num(const char* name, int64_t value) {
	return {name, core::EditValue::ofNumber(value)};
}

core::EditRequest settings(std::vector<core::SettingValue> values, bool drag = true) {
	core::EditRequest r;
	r.settings = std::move(values);
	r.drag = drag;
	return r;
}

std::string describe(const core::EditResult& r) {
	std::string s = r.error;
	for (const auto& c : r.changes) {
		s += " " + c.name + ":" + text(c.oldValue) + "->" + text(c.newValue);
	}
	for (const auto& e : r.errors) {
		s += " ERR " + e.name + ": " + e.message;
	}
	if (r.voicesReleased) {
		s += " (voices released)";
	}
	return s;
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

core::EditValue value(core::Engine& engine, const std::string& name) {
	for (const auto& v : engine.soundState().values) {
		if (v.name == name) {
			return v.value;
		}
	}
	CHECK_MSG(false, "no value for " + name);
	return {};
}

bool hidden(const core::SoundState& s, const std::string& name) {
	for (const auto& h : s.hidden) {
		if (h.name == name) {
			return true;
		}
	}
	return false;
}

const core::SettingOptions* optionsOf(const std::vector<core::SettingOptions>& list, const std::string& name) {
	for (const auto& o : list) {
		if (o.name == name) {
			return &o;
		}
	}
	return nullptr;
}

bool offers(const core::SettingOptions* o, const std::string& stored) {
	if (o == nullptr) {
		return false;
	}
	for (const auto& c : o->choices) {
		if (c.value.isText && c.value.text == stored) {
			return true;
		}
	}
	return false;
}

bool openSine(core::Engine& engine) {
	core::OpenSoundRequest open;
	open.path = kSine;
	open.name = "Sine Sub";
	open.sourcePath = kSine;
	const core::SoundState s = engine.openSound(open);
	CHECK_MSG(s.ok, s.error);
	return s.ok;
}

// ---- The behaviour checks.

// Values, hidden Settings and options on open, and how they follow the synth mode and oscillator types.
void testReportsFollowTheFirmware(core::Engine& engine) {
	CHECK(openSine(engine));
	core::SoundState s = engine.soundState();
	// Menu-route Settings read as the file stores them.
	CHECK_MSG(value(engine, "mode").text == "subtractive", text(value(engine, "mode")));
	CHECK_MSG(value(engine, "osc1.type").text == "sine", text(value(engine, "osc1.type")));
	CHECK(value(engine, "arpeggiator.arpMode").isText);
	CHECK(value(engine, "lfo1.sync").isText && value(engine, "lfo1.sync").text.find(':') != std::string::npos);
	// Of the Song's and clip's items, only those §15 lets the user try are read (E51); never the play direction.
	for (const auto& v : s.values) {
		CHECK_MSG((v.name.rfind("song.", 0) != 0 && v.name.rfind("clip.", 0) != 0) || core::isTryUnsavedSetting(v.name),
		          v.name);
	}
	CHECK(!hidden(s, "clip.sequenceDirection"));
	// Subtractive: the FM modulators hide; the oscillator types show; DX7 only for oscillator 1.
	CHECK(hidden(s, "modulator1.transpose") && hidden(s, "defaultParams.modulator1Amount"));
	CHECK(!hidden(s, "osc1.type") && !hidden(s, "mode"));
	for (const auto& h : s.hidden) {
		if (h.name == "modulator1.transpose") {
			CHECK_MSG(!h.reason.empty(), "no hidden_reason");
		}
	}
	const core::SettingOptions* osc1 = optionsOf(s.options, "osc1.type");
	const core::SettingOptions* osc2 = optionsOf(s.options, "osc2.type");
	CHECK(offers(osc1, "saw") && offers(osc1, "sample") && offers(osc1, "dx7"));
	CHECK(offers(osc2, "sample") && !offers(osc2, "dx7"));
	CHECK(offers(optionsOf(s.options, "lpfMode"), "24dB") && offers(optionsOf(s.options, "lpfMode"), "Off"));
	CHECK(!offers(optionsOf(s.options, "lpfMode"), "HPLadder"));
	CHECK(offers(optionsOf(s.options, "hpfMode"), "HPLadder") && !offers(optionsOf(s.options, "hpfMode"), "24dB"));
	CHECK(!offers(optionsOf(s.options, "polyphonic"), "choke"));
	const core::SettingOptions* sync = optionsOf(s.options, "lfo1.sync");
	CHECK_MSG(sync != nullptr && sync->choices.size() == 28 && sync->choices[0].value.text == "0:0",
	          sync == nullptr ? "none" : std::to_string(sync->choices.size()));
	const core::SettingOptions* side = optionsOf(s.options, "sidechain.sync");
	CHECK(side != nullptr && side->choices.size() == 10);
	const core::SettingOptions* stutter = optionsOf(s.options, "stutter.direction");
	CHECK_MSG(stutter != nullptr && stutter->choices.size() == 4 && stutter->choices[0].value.text == "0:0",
	          stutter == nullptr ? "none" : std::to_string(stutter->choices.size())); // Use Song Settings left out

	// Ring mod: fewer oscillator types (no Sample, DX7 or Input).
	core::EditResult r = engine.edit(settings({txt("mode", "ringmod")}));
	CHECK_MSG(r.errors.empty() && changeOf(r, "mode") != nullptr, describe(r));
	const core::SettingOptions* ring = optionsOf(r.options, "osc1.type");
	CHECK_MSG(ring != nullptr && offers(ring, "wavetable") && !offers(ring, "sample") && !offers(ring, "dx7"),
	          describe(r));
	CHECK(r.hiddenChanged); // the oscillator levels hide in ring mod
	CHECK(hidden(engine.soundState(), "defaultParams.oscAVolume"));
	// An oscillator type the menu doesn't offer now is refused, not clamped to another.
	r = engine.edit(settings({txt("osc1.type", "sample")}));
	CHECK_MSG(errorOf(r, "osc1.type") != nullptr && changeOf(r, "osc1.type") == nullptr, describe(r));
	CHECK(value(engine, "osc1.type").text == "sine");

	// FM: the oscillator types hide, the modulators show.
	r = engine.edit(settings({txt("mode", "fm")}));
	CHECK_MSG(r.errors.empty() && r.hiddenChanged, describe(r));
	s = engine.soundState();
	CHECK(hidden(s, "osc1.type") && !hidden(s, "modulator1.transpose") && !hidden(s, "defaultParams.modulator1Amount"));
	// The hidden list is the whole list, each with its reason.
	bool found = false;
	for (const auto& h : r.hidden) {
		found |= h.name == "osc1.type" && !h.reason.empty();
	}
	CHECK_MSG(found, describe(r));
	// Back to subtractive, and to a Sample oscillator: the synth mode hides (a Sample fixes it), the sample's own
	// Settings stay hidden with no file loaded.
	r = engine.edit(settings({txt("mode", "subtractive"), txt("osc1.type", "sample")}));
	CHECK_MSG(r.errors.empty(), describe(r));
	s = engine.soundState();
	CHECK(hidden(s, "mode") && hidden(s, "osc1.reversed") && hidden(s, "osc1.loopMode"));
	r = engine.edit(settings({txt("osc1.type", "sine")}));
	CHECK_MSG(r.errors.empty() && r.hiddenChanged && !hidden(engine.soundState(), "mode"), describe(r));
}

// The first pass doesn't depend on the order an edit lists its Settings (carry-over from G20's review): an undo that
// restores a synth mode and the values it reset applies in one step.
void testFirstPassOrder(core::Engine& engine) {
	CHECK(openSine(engine));
	const core::EditValue lpf = value(engine, "lpfMode");
	const core::EditValue hpf = value(engine, "hpfMode");
	CHECK_MSG(lpf.text != "Off", lpf.text);
	core::EditResult toFm = engine.edit(settings({txt("mode", "fm")}));
	CHECK_MSG(toFm.errors.empty(), describe(toFm));
	// setSynthMode(FM) switches the filters off: the reply lists those side effects.
	CHECK_MSG(changeOf(toFm, "lpfMode") != nullptr && changeOf(toFm, "lpfMode")->newValue.text == "Off",
	          describe(toFm));
	// The undo: the reported changes in reverse, so the filter modes come before the synth mode that resets them.
	core::EditRequest undo;
	undo.drag = true;
	for (auto it = toFm.changes.rbegin(); it != toFm.changes.rend(); ++it) {
		undo.settings.push_back({it->name, it->oldValue});
	}
	core::EditResult back = engine.edit(undo);
	CHECK_MSG(back.errors.empty(), describe(back));
	CHECK_MSG(value(engine, "mode").text == "subtractive", describe(back));
	CHECK_MSG(value(engine, "lpfMode") == lpf && value(engine, "hpfMode") == hpf, describe(back));
	for (const auto& c : toFm.changes) {
		CHECK_MSG(value(engine, c.name) == c.oldValue, c.name + " not restored: " + describe(back));
	}

	// {osc1.type, mode} from FM: osc1.type shows only once the mode is subtractive, listed first or not.
	CHECK(engine.edit(settings({txt("mode", "fm")})).errors.empty());
	core::EditResult r = engine.edit(settings({txt("osc1.type", "saw"), txt("mode", "subtractive")}));
	CHECK_MSG(r.errors.empty() && value(engine, "osc1.type").text == "saw" && value(engine, "mode").text == "subtractive",
	          describe(r));
	CHECK(engine.edit(settings({txt("mode", "fm")})).errors.empty());
	r = engine.edit(settings({txt("mode", "subtractive"), txt("osc1.type", "triangle")}));
	CHECK_MSG(r.errors.empty() && value(engine, "osc1.type").text == "triangle", describe(r));
	// {mode, osc1.type} from a Sample oscillator: the mode shows only once osc1 is no longer a Sample.
	CHECK(engine.edit(settings({txt("osc1.type", "sample")})).errors.empty());
	r = engine.edit(settings({txt("mode", "fm"), txt("osc1.type", "sine")}));
	CHECK_MSG(r.errors.empty() && value(engine, "mode").text == "fm", describe(r));
	// Two Settings that can't both hold: a Sample oscillator hides the synth mode, and ring mod offers no Sample. The
	// one the edit lists first wins; the other is refused, and errors come in the edit's order.
	CHECK(engine.edit(settings({txt("mode", "subtractive"), txt("osc1.type", "sine")})).errors.empty());
	r = engine.edit(settings({txt("osc1.type", "sample"), txt("mode", "ringmod")}));
	CHECK_MSG(value(engine, "osc1.type").text == "sample" && value(engine, "mode").text == "subtractive"
	              && r.errors.size() == 1 && r.errors[0].name == "mode",
	          describe(r));
	CHECK(engine.edit(settings({txt("osc1.type", "sine")})).errors.empty());
	r = engine.edit(settings({txt("mode", "ringmod"), txt("osc1.type", "sample")}));
	CHECK_MSG(value(engine, "osc1.type").text == "sine" && value(engine, "mode").text == "ringmod"
	              && r.errors.size() == 1 && r.errors[0].name == "osc1.type",
	          describe(r));
	r = engine.edit(settings({num("no.such", 1), txt("osc1.type", "sample"), num("unison.num", 99)}));
	CHECK_MSG(r.errors.size() == 2 && r.errors[0].name == "no.such" && r.errors[1].name == "osc1.type", describe(r));
	CHECK(engine.edit(settings({txt("mode", "subtractive")})).errors.empty());
	// Not only synth mode, oscillator types and filter modes change what shows: a Mod-FX depth the type shows applies
	// in the same edit, listed before the type.
	CHECK(value(engine, "modFXType").text == "none");
	r = engine.edit(settings({num("defaultParams.modFXDepth", 0x20000000), txt("modFXType", "chorus")}));
	CHECK_MSG(r.errors.empty() && value(engine, "defaultParams.modFXDepth").number == 0x20000000, describe(r));
	// And a value the first pass can't reach is refused with why: a mode while a Sample oscillator stays.
	CHECK(engine.edit(settings({txt("mode", "subtractive"), txt("osc1.type", "sample")})).errors.empty());
	r = engine.edit(settings({txt("mode", "ringmod")}));
	CHECK_MSG(errorOf(r, "mode") != nullptr && errorOf(r, "mode")->message.rfind("hidden", 0) == 0, describe(r));
}

// Hidden Settings: refused at another value, no change and no error at the value they hold.
void testHiddenRefusal(core::Engine& engine) {
	CHECK(openSine(engine));
	const core::EditValue modT = value(engine, "modulator1.transpose");
	core::EditResult r = engine.edit(settings({{"modulator1.transpose", modT}}));
	CHECK_MSG(r.errors.empty() && r.changes.empty(), describe(r));
	r = engine.edit(settings({num("modulator1.transpose", modT.number + 3), num("unison.detune", 20)}));
	CHECK_MSG(errorOf(r, "modulator1.transpose") != nullptr && changeOf(r, "modulator1.transpose") == nullptr,
	          describe(r));
	CHECK_MSG(changeOf(r, "unison.detune") != nullptr, describe(r)); // the rest of the edit applies
	// A param too: the filter's resonance hides with the filter off. In one edit the first pass turns it off first.
	const core::EditValue res = value(engine, "defaultParams.lpfResonance");
	r = engine.edit(settings({num("defaultParams.lpfResonance", res.number / 2 + 7), txt("lpfMode", "Off")}));
	CHECK_MSG(errorOf(r, "defaultParams.lpfResonance") != nullptr && changeOf(r, "lpfMode") != nullptr, describe(r));
	r = engine.edit(settings({{"defaultParams.lpfResonance", res}}));
	CHECK_MSG(r.errors.empty(), describe(r));
	// Not in the preset and not one §15 lets the user try, read only (a Sample oscillator's ranges), and a wrong value type: refused per item.
	r = engine.edit(settings({num("clip.sequenceDirection", 1), txt("osc1.sampleRanges", "00"), num("lpfMode", 1),
	                          txt("osc1.type", "noSuchType"), txt("lfo1.sync", "7"), txt("lfo1.sync", "10:0")}));
	CHECK_MSG(errorOf(r, "clip.sequenceDirection") != nullptr && errorOf(r, "osc1.sampleRanges") != nullptr
	              && errorOf(r, "lpfMode") != nullptr && errorOf(r, "osc1.type") != nullptr && r.errors.size() == 6,
	          describe(r));
	// Values the menu rounds or clamps come back as stored.
	r = engine.edit(settings({num("arpeggiator.numOctaves", 20), num("maxVoices", 40), txt("polyphonic", "poly"),
	                          num("audioCompressor.attack", (5 << 24) + 1234), num("midiOutput.channel", 255)}));
	CHECK_MSG(value(engine, "arpeggiator.numOctaves").number == 8, describe(r));
	CHECK_MSG(value(engine, "maxVoices").number == 127, describe(r));
	CHECK_MSG(value(engine, "audioCompressor.attack").number == (5 << 24), describe(r));
	CHECK_MSG(value(engine, "midiOutput.channel").number == 255, describe(r));
	r = engine.edit(settings({num("midiOutput.channel", 3), txt("lfo1.sync", "10:3"), txt("stutter.direction", "1:1")}));
	CHECK_MSG(r.errors.empty() && value(engine, "midiOutput.channel").number == 3, describe(r));
	CHECK_MSG(value(engine, "lfo1.sync").text == "10:3" && value(engine, "stutter.direction").text == "1:1",
	          describe(r));
}

// A voice-killing change on a held note: fast release, then the change; the held note stays silent; no stuck voice.
void testVoiceKilling(core::Engine& engine) {
	CHECK(openSine(engine));
	engine.editorNote(true, 60, 100);
	renderSeconds(engine, 0.1);
	CHECK_MSG(engine.soundVoiceCount() == 1, std::to_string(engine.soundVoiceCount()));
	const double t0 = engine.virtualSeconds();
	core::EditResult r = engine.edit(settings({txt("osc1.type", "wavetable")}, false));
	CHECK_MSG(r.errors.empty() && r.voicesReleased && changeOf(r, "osc1.type") != nullptr, describe(r));
	// The change waited 10 ms of virtual time for the release.
	CHECK_MSG(engine.virtualSeconds() - t0 >= 0.0099, std::to_string(engine.virtualSeconds() - t0));
	renderSeconds(engine, 0.2);
	CHECK_MSG(engine.soundVoiceCount() == 0, std::to_string(engine.soundVoiceCount())); // held, but silent
	// A Setting that doesn't kill voices doesn't release them; one that would, with no voice sounding, doesn't either.
	r = engine.edit(settings({txt("osc1.type", "sine")}));
	CHECK_MSG(r.errors.empty() && !r.voicesReleased, describe(r));
	engine.editorNote(false, 60, 0);
	engine.editorNote(true, 62, 100);
	renderSeconds(engine, 0.1);
	CHECK(engine.soundVoiceCount() == 1);
	r = engine.edit(settings({num("unison.num", 3), txt("lpfMode", "12dB")}));
	CHECK_MSG(r.errors.empty() && !r.voicesReleased && engine.soundVoiceCount() == 1, describe(r));
	r = engine.edit(settings({txt("mode", "fm")}));
	CHECK_MSG(r.errors.empty() && r.voicesReleased, describe(r));
	renderSeconds(engine, 0.2);
	CHECK(engine.soundVoiceCount() == 0);
	engine.editorNote(false, 62, 0);
	// The next note-on plays.
	engine.editorNote(true, 64, 100);
	renderSeconds(engine, 0.1);
	CHECK(engine.soundVoiceCount() == 1);
	engine.editorNote(false, 64, 0);
	renderUntil(engine, 10.0, [&] { return engine.voiceCount() == 0; });
	CHECK_MSG(engine.voiceCount() == 0, std::to_string(engine.voiceCount()));
}

// A sound that doesn't load is refused before the open sound is let go of (carry-over from E42's review). Since E52
// the editor opens Kits; this one the firmware's reader refuses (FILE_CORRUPTED).
void testKitKeepsTheOpenSound(core::Engine& engine) {
	CHECK(openSine(engine));
	core::OpenSoundRequest kit;
	kit.xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<kit>\n<soundSources>\n<sound>\n<name>K</name>\n"
	          "<osc1><type>sine</type></osc1>\n</sound>\n</soundSources>\n</kit>\n";
	kit.name = "A kit";
	const core::SoundState s = engine.openSound(kit);
	CHECK_MSG(!s.ok && s.error.starts_with("failed to load preset"), s.error);
	CHECK(engine.soundOpen());
	CHECK(engine.soundState().name == "Sine Sub");
	CHECK(engine.soundClipIsCurrent());
	engine.editorNote(true, 60, 100);
	renderSeconds(engine, 0.1);
	CHECK_MSG(engine.soundVoiceCount() == 1, std::to_string(engine.soundVoiceCount()));
	engine.editorNote(false, 60, 0);
	renderUntil(engine, 10.0, [&] { return engine.voiceCount() == 0; });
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
	testReportsFollowTheFirmware(engine);
	testFirstPassOrder(engine);
	testHiddenRefusal(engine);
	testVoiceKilling(engine);
	testKitKeepsTheOpenSound(engine);
	CHECK(engine.closeSound());
	renderUntil(engine, 10.0, [&] { return engine.voiceCount() == 0; });
	CHECK(engine.voiceCount() == 0);
	CHECK(engine.dmaOverruns() == overrunsAtBoot);
	std::fprintf(stderr, "menu route tests: %d failure(s)\n", gFailures);
	return gFailures == 0 ? 0 : 1;
}

// ---- The walk: every Setting of the plan, in each synth mode where it shows, set and set back.
//
// PLAN: one Setting per line, `name<TAB>value<TAB>value...` (values `N:<number>` or `T:<text>`), or `name<TAB>options`
// for a choice: try the options the Engine reports. The modes are the three synth modes, then `dx7`: subtractive with a
// DX7 oscillator 1 (E54). Prints, per mode:
//   MODE <mode>
//   HIDDEN <name>
//   SET <name> <from> <to> -> <now> [ERR <message>]
//   BACK <name> <to> <from> -> <now> [ERR <message>]
//   SKIP <name> (no value to try that differs)
int runWalk(const std::string& card, const std::string& tmp, const std::string& planPath) {
	core::Engine engine;
	if (!boot(engine, card, tmp)) {
		return 2;
	}
	std::ifstream in(planPath);
	std::vector<std::vector<std::string>> plan;
	for (std::string line; std::getline(in, line);) {
		std::vector<std::string> fields;
		std::stringstream ss(line);
		for (std::string f; std::getline(ss, f, '\t');) {
			fields.push_back(f);
		}
		if (!fields.empty()) {
			plan.push_back(fields);
		}
	}
	if (!openSine(engine)) {
		return 2;
	}
	engine.editorNote(true, 60, 100); // a held note through it all: no edit may leave a voice stuck
	for (const char* mode : {"subtractive", "fm", "ringmod", "dx7"}) {
		// The mode, and the states that show the most: the arp on (the randomizer), a Mod-FX type with depth,
		// feedback, offset and rate (Grain), polyphonic voices (Max Voices), and a stutter direction chosen in the menu
		// (it clears useSongStutter, which hides Quantize). The last pass is subtractive with a DX7 oscillator 1, whose
		// voice's Settings show only then (E54).
		const bool dx7 = std::strcmp(mode, "dx7") == 0;
		core::EditResult m = engine.edit(settings({txt("mode", dx7 ? "subtractive" : mode), txt("arpeggiator.arpMode", "arp"),
		                                           txt("modFXType", "grainFX"), txt("polyphonic", "poly"),
		                                           txt("stutter.direction", "1:0"), txt("osc1.type", dx7 ? "dx7" : "sine")}));
		std::string errors;
		for (const auto& e : m.errors) {
			errors += " ERR " + e.name + ": " + e.message;
		}
		m = engine.edit(settings({txt("stutter.direction", "0:0")}));
		std::printf("MODE %s%s\n", mode, errors.c_str());
		for (const auto& p : plan) {
			const std::string& name = p[0];
			core::SoundState s = engine.soundState();
			if (hidden(s, name)) {
				std::printf("HIDDEN %s\n", name.c_str());
				continue;
			}
			const core::EditValue from = value(engine, name);
			std::vector<core::EditValue> tries;
			if (p.size() == 2 && p[1] == "options") {
				if (const core::SettingOptions* o = optionsOf(s.options, name)) {
					for (const auto& c : o->choices) {
						tries.push_back(c.value);
					}
				}
			}
			else {
				for (size_t k = 1; k < p.size(); ++k) {
					tries.push_back(parseValue(p[k]));
				}
			}
			bool done = false;
			for (const auto& to : tries) {
				if (to == from) {
					continue;
				}
				core::EditResult r = engine.edit(settings({{name, to}}));
				const core::EditValue now = value(engine, name);
				std::printf("SET %s %s %s -> %s%s\n", name.c_str(), text(from).c_str(), text(to).c_str(),
				            text(now).c_str(), r.errors.empty() ? "" : (" ERR " + r.errors[0].message).c_str());
				r = engine.edit(settings({{name, from}}));
				const core::EditValue back = value(engine, name);
				std::printf("BACK %s %s %s -> %s%s\n", name.c_str(), text(to).c_str(), text(from).c_str(),
				            text(back).c_str(), r.errors.empty() ? "" : (" ERR " + r.errors[0].message).c_str());
				done = true;
				break;
			}
			if (!done) {
				std::printf("SKIP %s\n", name.c_str());
			}
			renderSeconds(engine, 0.003);
		}
	}
	engine.editorNote(false, 60, 0);
	(void)engine.closeSound();
	renderUntil(engine, 10.0, [&] { return engine.voiceCount() == 0; });
	std::printf("VOICES %d\n", engine.voiceCount());
	std::fflush(stdout);
	return 0;
}

// ---- The "shown when" states. Prints each state the walk reaches:
//   STATE mode=<..> osc1=<..> osc2=<..> lpfMode=<..> hpfMode=<..> modFXType=<..> arpMode=<..> polyphonic=<..>
//   HIDDEN <name>
//   END
void printState(core::Engine& engine) {
	const core::SoundState s = engine.soundState();
	auto v = [&](const char* n) {
		for (const auto& x : s.values) {
			if (x.name == n) {
				return x.value.isText ? x.value.text : std::to_string(x.value.number);
			}
		}
		return std::string("?");
	};
	std::printf("STATE mode=%s osc1=%s osc2=%s lpfMode=%s hpfMode=%s modFXType=%s arpMode=%s polyphonic=%s\n",
	            v("mode").c_str(), v("osc1.type").c_str(), v("osc2.type").c_str(), v("lpfMode").c_str(),
	            v("hpfMode").c_str(), v("modFXType").c_str(), v("arpeggiator.arpMode").c_str(),
	            v("polyphonic").c_str());
	for (const auto& h : s.hidden) {
		std::printf("HIDDEN %s\n", h.name.c_str());
	}
	std::printf("END\n");
}

int runShown(const std::string& card, const std::string& tmp) {
	core::Engine engine;
	if (!boot(engine, card, tmp)) {
		return 2;
	}
	if (!openSine(engine)) {
		return 2;
	}
	const char* oscTypes[] = {"sine", "triangle", "square", "analogSquare", "saw", "analogSaw",
	                          "wavetable", "sample", "dx7", "inLeft"};
	for (const char* mode : {"subtractive", "fm", "ringmod"}) {
		for (const char* slot : {"osc1.type", "osc2.type"}) {
			for (const char* type : oscTypes) {
				engine.edit(settings({txt("osc1.type", "sine"), txt("osc2.type", "sine"), txt("mode", mode)}));
				engine.edit(settings({txt(slot, type)}));
				printState(engine);
			}
		}
	}
	// The other Settings that change what shows, one at a time from a subtractive sine.
	auto from = [&](std::vector<core::SettingValue> extra) {
		engine.edit(settings({txt("osc1.type", "sine"), txt("osc2.type", "sine"), txt("mode", "subtractive"),
		                      txt("lpfMode", "24dB"), txt("hpfMode", "HPLadder"), txt("modFXType", "none"),
		                      txt("arpeggiator.arpMode", "off"), txt("polyphonic", "poly")}));
		engine.edit(settings(std::move(extra)));
		printState(engine);
	};
	for (const char* m : {"12dB", "24dB", "24dBDrive", "SVF_Band", "SVF_Notch", "Off"}) {
		from({txt("lpfMode", m)});
	}
	for (const char* m : {"SVF_Band", "SVF_Notch", "HPLadder", "Off"}) {
		from({txt("hpfMode", m)});
	}
	for (const char* m : {"none", "flanger", "chorus", "phaser", "StereoChorus", "TapeWarble", "dimension", "grainFX"}) {
		from({txt("modFXType", m)});
	}
	from({txt("arpeggiator.arpMode", "arp")});
	for (const char* m : {"auto", "poly", "mono", "legato"}) {
		from({txt("polyphonic", m)});
	}
	// FM with the filters on, and ring mod with them off.
	from({txt("mode", "fm"), txt("lpfMode", "24dB"), txt("hpfMode", "HPLadder")});
	from({txt("mode", "ringmod"), txt("lpfMode", "Off"), txt("hpfMode", "Off")});
	(void)engine.closeSound();
	std::fflush(stdout);
	return 0;
}

} // namespace

int main(int argc, char** argv) {
	int status = 2;
	if (argc == 4 && std::strcmp(argv[1], "--engine") == 0) {
		status = runEngineTests(argv[2], argv[3]);
	}
	else if (argc == 5 && std::strcmp(argv[1], "--walk") == 0) {
		status = runWalk(argv[2], argv[3], argv[4]);
	}
	else if (argc == 4 && std::strcmp(argv[1], "--shown") == 0) {
		status = runShown(argv[2], argv[3]);
	}
	else {
		std::fprintf(stderr, "usage: test_menu_route --engine CARD TMP | --walk CARD TMP PLAN | --shown CARD TMP\n");
	}
	std::fflush(nullptr);
	std::_Exit(status);
}
