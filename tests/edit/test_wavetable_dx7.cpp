// Wavetable and DX7 oscillators in the editor (E54, spec-v2 §13.4) through the Engine API: a Wavetable oscillator's
// file (`osc<n>.fileName`, loaded as the browser loads one into a Wavetable) and its wave index; the DX7 voice's
// Settings (`osc1.dx7patch.<param>`, `osc1.dx7patch.op<k>.<param>`), a voice from a `.syx` bank (loadDx7Patch), undo
// from the replies and the re-save byte for byte.
//
//   test_wavetable_dx7 --engine CARD TMP      the behaviour checks (exit 1 on a failure)
//
// CARD: a CC0 card (test_wavetable_dx7.py: tools/cc0_card.py with the CC0 Kit and DX7 cards, a CC0 bank from
// tools/dx7_card.py and CC0 wavetables from cc0_card.wavetable_wav). No audio leaves the process.
#include "core/engine.h"

#include <algorithm>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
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
constexpr const char* kKit = "KITS/E52 CC0 KIT.XML";
constexpr const char* kTine = "SYNTHS/DX7/DX7 Tine Keys.XML";
constexpr const char* kBank = "DX7/E54 CC0.SYX";
constexpr const char* kTable = "SAMPLES/WAVETABLES/E54 Table.wav";   // 8 cycles of 2048, with a clm chunk
constexpr const char* kPlain = "SAMPLES/WAVETABLES/E54 Plain.wav";   // 4 cycles of 2048, no clm chunk
constexpr const char* kStereo = "SAMPLES/WAVETABLES/E54 Stereo.wav"; // a stereo table: never a wavetable
constexpr const char* kRide = "SAMPLES/DRUMS/Ride/GEN Ride 1.wav";   // no wavetable's length, no clm chunk

std::string gCard;

template <typename Done>
void renderUntil(core::Engine& engine, double seconds, Done done) {
	const size_t step = core::kSampleRate / 1000; // 1 ms
	for (size_t f = 0; f < static_cast<size_t>(seconds * core::kSampleRate) && !done(); f += step) {
		engine.render(nullptr, step);
	}
}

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

// The edit that puts back what `r` changed: each change's old value, the file last (the first pass applies it first
// whatever its place).
core::EditResult undo(core::Engine& engine, const core::EditResult& r) {
	std::vector<core::SettingValue> back;
	std::vector<core::SettingValue> files;
	for (const auto& c : r.changes) {
		(c.name.ends_with(".fileName") ? files : back).push_back({c.name, c.oldValue});
	}
	back.insert(back.end(), files.begin(), files.end());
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
	CHECK_MSG(engine.writeSound("_ENGINE/TEST E54.XML", &xml, &error), error);
	return xml;
}

// Where two writes differ, for a failure's message.
std::string firstDiff(const std::string& a, const std::string& b) {
	size_t i = 0;
	while (i < a.size() && i < b.size() && a[i] == b[i]) {
		++i;
	}
	const size_t from = i < 60 ? 0 : i - 60;
	return "at " + std::to_string(i) + ": [" + a.substr(from, 160) + "] vs [" + b.substr(from, 160) + "]";
}

// The sound written, opened again from those bytes and written again: the same bytes (spec-v2 §12).
void checkResave(core::Engine& engine, const std::string& what) {
	const std::string xml = written(engine);
	CHECK_MSG(openXml(engine, xml).ok, what + ": reopens");
	CHECK_MSG(written(engine) == xml, what + ": re-writes byte for byte");
}

std::string cardFile(const char* path) {
	std::ifstream in(gCard + "/" + path, std::ios::binary);
	return {std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>()};
}

core::EditResult loadVoice(core::Engine& engine, int32_t index, int32_t drum = -1, const std::string& bank = {}) {
	core::Dx7LoadRequest r;
	r.bank = bank.empty() ? cardFile(kBank) : bank;
	r.index = index;
	r.drum = drum;
	return engine.loadDx7Patch(r);
}

// ---- Wavetables

// A Wavetable oscillator takes a file as a wavetable: its type stays, the wave index shows, it plays, it saves and
// re-saves byte for byte, and the undo of the assignment puts the oscillator back as choosing Wavetable left it.
void testWavetableAssign(core::Engine& engine) {
	CHECK_MSG(open(engine, kSine, "GEN Sine Sub").ok, "open");
	core::EditResult r = edit(engine, {txt("osc1.type", "wavetable")});
	CHECK_MSG(r.errors.empty(), describe(r));
	core::SoundState s = engine.soundState();
	CHECK(textOf(s, "osc1.fileName").empty());
	CHECK(hidden(s, "defaultParams.oscAWavetablePosition"));

	r = edit(engine, {txt("osc1.fileName", kTable)});
	CHECK_MSG(r.ok && r.errors.empty(), describe(r));
	CHECK(changeOf(r, "osc1.type") == nullptr); // still a Wavetable
	CHECK(changeOf(r, "defaultParams.oscAVolume") != nullptr); // a load's resets are carried (E53)
	s = engine.soundState();
	CHECK(textOf(s, "osc1.type") == "wavetable");
	CHECK(textOf(s, "osc1.fileName") == kTable);
	CHECK(numberOf(s, "osc1.sampleRanges") == 1); // a Wavetable's one range
	CHECK(!hidden(s, "defaultParams.oscAWavetablePosition"));
	const std::string xml = written(engine);
	CHECK_MSG(xml.find("fileName=\"SAMPLES/WAVETABLES/E54 Table.wav\"") != std::string::npos, xml.substr(0, 400));

	CHECK(engine.editorNote(true, 60, 100));
	CHECK_MSG(peakOver(engine, 0.2) > 0, "the wavetable plays");
	engine.editorNote(false, 60, 0);
	renderUntil(engine, 5.0, [&] { return engine.soundVoiceCount() == 0; });

	// The wave index, then the re-save.
	r = edit(engine, {num("defaultParams.oscAWavetablePosition", 0x20000000)});
	CHECK_MSG(r.errors.empty() && changeOf(r, "defaultParams.oscAWavetablePosition") != nullptr, describe(r));
	checkResave(engine, "a wavetable and its wave index");

	// The undo of the assignment (from a fresh open of the assigned bytes).
	CHECK(openXml(engine, xml).ok);
	CHECK(edit(engine, {txt("osc1.fileName", kPlain)}).errors.empty());
	const std::string plain = written(engine);
	r = edit(engine, {txt("osc1.fileName", "")});
	CHECK_MSG(r.errors.empty(), describe(r));
	CHECK(textOf(engine.soundState(), "osc1.type") == "wavetable");
	CHECK(textOf(engine.soundState(), "osc1.fileName").empty());
	core::EditResult back = undo(engine, r);
	CHECK_MSG(back.errors.empty(), describe(back));
	CHECK_MSG(written(engine) == plain, "the undo of emptying a Wavetable's file loads it back byte for byte");
	r = edit(engine, {txt("osc1.fileName", "")});
	CHECK_MSG(written(engine).find("fileName=\"\"") != std::string::npos, "an empty Wavetable keeps its range");
}

// Replacing a wavetable, or taking it away (another type), and the undo: the reply carries the load's resets (the
// oscillator's volume, which audioFileIsNowSet raises from 0), so the undo puts the sound back byte for byte.
void testWavetableReplaceUndo(core::Engine& engine) {
	open(engine, kSine, "GEN Sine Sub");
	CHECK(edit(engine, {txt("osc1.type", "wavetable")}).errors.empty());
	CHECK(edit(engine, {txt("osc1.fileName", kTable)}).errors.empty());
	core::EditResult r = edit(engine, {num("defaultParams.oscAVolume", INT32_MIN), num("osc1.transpose", 3),
	                                   num("defaultParams.oscAWavetablePosition", 0x10000000)});
	CHECK_MSG(r.errors.empty(), describe(r));
	const std::string before = written(engine);

	r = edit(engine, {txt("osc1.fileName", kPlain)});
	CHECK_MSG(r.errors.empty(), describe(r));
	const core::SettingChange* volume = changeOf(r, "defaultParams.oscAVolume");
	CHECK_MSG(volume != nullptr && volume->oldValue.number == INT32_MIN && volume->newValue.number == INT32_MAX,
	          describe(r)); // audioFileIsNowSet: the volume back up from 0
	CHECK(changeOf(r, "osc1.transpose") != nullptr); // carried unchanged
	core::EditResult u = undo(engine, r);
	CHECK_MSG(u.errors.empty(), describe(u));
	CHECK_MSG(written(engine) == before, "the undo of a wavetable's replacement puts the Synth back byte for byte");

	// Taken away by another type: its undo loads the wavetable again, then the volume.
	r = edit(engine, {txt("osc1.type", "saw")});
	CHECK_MSG(r.errors.empty() && changeOf(r, "osc1.fileName") != nullptr
	              && changeOf(r, "defaultParams.oscAVolume") != nullptr,
	          describe(r));
	u = undo(engine, r);
	CHECK_MSG(u.errors.empty(), describe(u));
	CHECK_MSG(written(engine) == before, "the undo of taking the wavetable away puts the Synth back byte for byte");

	// The assignment into an oscillator that held none, undone from a type change and file in one edit.
	open(engine, kSine, "GEN Sine Sub");
	const std::string sine = written(engine);
	r = edit(engine, {txt("osc1.type", "wavetable"), txt("osc1.fileName", kTable)});
	CHECK_MSG(r.errors.empty() && textOf(engine.soundState(), "osc1.fileName") == kTable, describe(r));
	u = undo(engine, r);
	CHECK_MSG(u.errors.empty(), describe(u));
	CHECK_MSG(written(engine) == sine, "the undo of a type and a wavetable puts the sine back byte for byte");
}

// A file that isn't a wavetable is refused before anything changes; a Sample oscillator still loads a wavetable file
// as a sample (E53's rule: an edit never turns an oscillator into a Wavetable).
void testWavetableRefusals(core::Engine& engine) {
	open(engine, kSine, "GEN Sine Sub");
	CHECK(edit(engine, {txt("osc1.type", "wavetable")}).errors.empty());
	CHECK(edit(engine, {txt("osc1.fileName", kTable)}).errors.empty());
	const std::string before = written(engine);
	for (const char* path : {kStereo, kRide}) {
		const core::EditResult r = edit(engine, {txt("osc1.fileName", path)});
		const core::EditError* e = errorOf(r, "osc1.fileName");
		CHECK_MSG(e != nullptr && e->message.find("wrong value") == 0, describe(r));
		CHECK_MSG(written(engine) == before, std::string("a refused file changes nothing: ") + path);
	}

	open(engine, kSine, "GEN Sine Sub");
	const core::EditResult r = edit(engine, {txt("osc1.fileName", kTable)});
	CHECK_MSG(r.errors.empty(), describe(r));
	CHECK(textOf(engine.soundState(), "osc1.type") == "sample");

	// A multi-wavetable (the firmware's wavetableRanges): sampleRanges counts its ranges, so the app can tell its
	// file is read-only, and a new file is refused. Both ranges name a top note: reading type="wavetable" makes a
	// first range (top note 32767, Source::setOscType), so a last range with none, as the firmware writes it, is a
	// duplicate (FILE_CORRUPTED), and two named ones give three ranges.
	open(engine, kSine, "GEN Sine Sub");
	CHECK(edit(engine, {txt("osc1.type", "wavetable"), txt("osc1.fileName", kTable)}).errors.empty());
	std::string xml = written(engine);
	// The writer's one-file osc1 (`<osc1 ... fileName="..." />`), rebuilt with two ranges, as the firmware writes them.
	const size_t osc = xml.find("<osc1");
	const size_t end = xml.find("/>", osc);
	const std::string one = std::string("fileName=\"") + kTable + "\"";
	const size_t file = xml.find(one, osc);
	CHECK(osc != std::string::npos && end != std::string::npos && file < end);
	if (osc == std::string::npos || end == std::string::npos || file >= end) {
		return;
	}
	std::string head = xml.substr(osc, end - osc);
	head.erase(file - osc, one.size());
	head.erase(head.find_last_not_of(" \t\n") + 1);
	xml.replace(osc, end + 2 - osc,
	            head + ">\n<wavetableRanges>\n<wavetableRange rangeTopNote=\"60\" fileName=\"" + kTable
	                + "\"></wavetableRange>\n<wavetableRange rangeTopNote=\"72\" fileName=\"" + kPlain
	                + "\"></wavetableRange>\n</wavetableRanges>\n</osc1>");
	const core::SoundState multi = openXml(engine, xml);
	CHECK_MSG(multi.ok, multi.error + "\n" + xml.substr(xml.find("<osc1"), 600));
	CHECK_MSG(numberOf(multi, "osc1.sampleRanges") == 3, std::to_string(numberOf(multi, "osc1.sampleRanges")));
	CHECK(textOf(multi, "osc1.fileName").empty());
	const std::string kept = written(engine);
	CHECK(kept.find("<wavetableRanges>") != std::string::npos);
	const core::EditResult refused = edit(engine, {txt("osc1.fileName", kPlain)});
	const core::EditError* e = errorOf(refused, "osc1.fileName");
	CHECK_MSG(e != nullptr && e->message.find("Multi-wavetable, 3 zones") != std::string::npos, describe(refused));
	CHECK(written(engine) == kept);
}

// ---- DX7

// A DX7 preset's voice as Settings: read by name, edited and saved, re-saved byte for byte; held to the editor's
// limits; undone from the reply.
void testDx7Settings(core::Engine& engine) {
	const core::SoundState s = open(engine, kTine, "DX7 Tine Keys");
	CHECK_MSG(s.ok, s.error);
	CHECK(numberOf(s, "osc1.dx7patch.algorithm") == 4); // algorithm 5, stored from 0
	CHECK(numberOf(s, "osc1.dx7patch.feedback") == 4);
	CHECK(numberOf(s, "osc1.dx7patch.op1.outputLevel") == 99);
	CHECK(numberOf(s, "osc1.dx7patch.op2.outputLevel") == 62);
	CHECK(numberOf(s, "osc1.dx7patch.op2.freqCoarse") == 9);
	CHECK(numberOf(s, "osc1.dx7patch.op3.detune") == 5);
	CHECK(numberOf(s, "osc1.dx7patch.op5.rightDepth") == 30);
	CHECK(numberOf(s, "osc1.dx7patch.op5.rightCurve") == 1);
	CHECK(numberOf(s, "osc1.dx7patch.lfoWaveform") == 4);
	CHECK(numberOf(s, "osc1.dx7patch.transpose") == 24);
	CHECK(textOf(s, "osc1.dx7patch.name") == "TINE KEYS ");
	CHECK(numberOf(s, "osc1.dx7enginemode") == 0);
	CHECK(numberOf(s, "osc1.dx7randomdetune") == 0);
	CHECK(!hidden(s, "osc1.dx7patch.op3.outputLevel") && !hidden(s, "osc1.dx7enginemode"));
	const std::string before = written(engine);

	core::EditResult r = edit(engine, {num("osc1.dx7patch.op3.outputLevel", 50)});
	CHECK_MSG(r.errors.empty() && r.changes.size() == 1, describe(r));
	std::string xml = written(engine);
	// op3 is byte (6 - 3) * 21 + 16 = 79 of the 156: hex digits 158 and 159 of dx7patch.
	const size_t at = xml.find("dx7patch=\"");
	CHECK_MSG(at != std::string::npos && xml.substr(at + 10 + 158, 2) == "32", xml.substr(at, 330));
	checkResave(engine, "a DX7 byte edited");
	CHECK(numberOf(engine.soundState(), "osc1.dx7patch.op3.outputLevel") == 50);
	core::EditResult u = undo(engine, r);
	CHECK_MSG(u.errors.empty(), describe(u));
	CHECK_MSG(written(engine) == before, "the undo of a DX7 edit puts the bytes back");

	// The editor's limits (the LFO wave also takes the DX7's sixth, s-hold), the engine mode, the detune and name.
	r = edit(engine, {num("osc1.dx7patch.op1.freqCoarse", 40), num("osc1.dx7patch.algorithm", 99),
	                  num("osc1.dx7patch.lfoWaveform", 5), num("osc1.dx7patch.op2.rate1", -4),
	                  num("osc1.dx7enginemode", 2), num("osc1.dx7randomdetune", 20), txt("osc1.dx7patch.name", "MY VOICE"),
	                  num("osc1.dx7patch.transpose", 30)});
	CHECK_MSG(r.errors.empty(), describe(r));
	core::SoundState now = engine.soundState();
	CHECK(numberOf(now, "osc1.dx7patch.op1.freqCoarse") == 31);
	CHECK(numberOf(now, "osc1.dx7patch.algorithm") == 31);
	CHECK(numberOf(now, "osc1.dx7patch.lfoWaveform") == 5);
	CHECK(numberOf(now, "osc1.dx7patch.op2.rate1") == 0);
	CHECK(numberOf(now, "osc1.dx7enginemode") == 2);
	CHECK(textOf(now, "osc1.dx7patch.name") == "MY VOICE  ");
	xml = written(engine);
	CHECK(xml.find("dx7enginemode=\"2\"") != std::string::npos && xml.find("dx7randomdetune=\"20\"") != std::string::npos);
	checkResave(engine, "the DX7 voice's other Settings");
	u = undo(engine, r);
	CHECK_MSG(u.errors.empty(), describe(u));
	CHECK_MSG(written(engine) == before, "and their undo");

	r = edit(engine, {num("osc1.dx7patch.lfoWaveform", 99)}); // up to what the bank reader gives (15)
	CHECK_MSG(r.errors.empty() && numberOf(engine.soundState(), "osc1.dx7patch.lfoWaveform") == 15, describe(r));
	u = undo(engine, r);
	CHECK_MSG(u.errors.empty() && written(engine) == before, describe(u));

	r = edit(engine, {txt("osc1.dx7patch.name", "MUCH TOO LONG"), num("osc1.dx7enginemode", 3),
	                  txt("osc1.dx7patch.name", "\xE2\x82\xAC")});
	CHECK_MSG(r.errors.size() == 3 && r.changes.empty(), describe(r));
	CHECK(written(engine) == before);
}

// A Synth that isn't DX7: its DX7 Settings hide and read the init voice, which a change to DX7 gives it, so the type
// change changes none of them and its undo puts the bytes back.
void testDx7FromAnotherType(core::Engine& engine) {
	const core::SoundState s = open(engine, kSine, "GEN Sine Sub");
	CHECK(hidden(s, "osc1.dx7patch.algorithm"));
	CHECK(textOf(s, "osc1.dx7patch.name") == "INIT VOICE");
	CHECK(numberOf(s, "osc1.dx7patch.op1.outputLevel") == 99);
	CHECK(valueOf(s, "osc2.dx7patch.algorithm") == nullptr); // only oscillator 1 can be DX7
	const std::string before = written(engine);
	core::EditResult r = edit(engine, {num("osc1.dx7patch.op1.outputLevel", 10)});
	CHECK_MSG(errorOf(r, "osc1.dx7patch.op1.outputLevel") != nullptr, describe(r));

	r = edit(engine, {txt("osc1.type", "dx7")});
	CHECK_MSG(r.errors.empty() && changeOf(r, "osc1.type") != nullptr, describe(r));
	for (const auto& c : r.changes) {
		CHECK_MSG(c.name.find("dx7") == std::string::npos, c.name);
	}
	CHECK(!hidden(engine.soundState(), "osc1.dx7patch.algorithm"));
	CHECK_MSG(written(engine).find("dx7patch=\"") != std::string::npos, "a DX7 oscillator writes its voice");
	checkResave(engine, "a new DX7 oscillator");
	// (Each open of a preset without an arpeggiator note pattern draws a new one: `before` comes from the same open.)
	open(engine, kSine, "GEN Sine Sub");
	const std::string sine = written(engine);
	r = edit(engine, {txt("osc1.type", "dx7")});
	const core::EditResult u = undo(engine, r);
	CHECK_MSG(u.errors.empty(), describe(u));
	CHECK_MSG(written(engine) == sine, "the undo of the type change puts the sine back " + firstDiff(written(engine), sine));
}

// A voice from a CC0 bank: its names, a load (one undo step: the reply's old values put the voice back), the
// re-save, and the refusals, which change nothing.
void testDx7Bank(core::Engine& engine) {
	std::vector<std::string> names;
	std::string error;
	CHECK_MSG(core::Engine::dx7BankNames(cardFile(kBank), &names, &error), error);
	CHECK(names.size() == 32);
	CHECK(!names.empty() && names[0] == "STACK BASS" && names[1] == "TINE KEYS" && names[31] == "CC0 V32");
	CHECK(!core::Engine::dx7BankNames("not a bank", &names, &error) && !error.empty());

	open(engine, kTine, "DX7 Tine Keys");
	const std::string before = written(engine);
	core::EditResult r = loadVoice(engine, 0); // STACK BASS: algorithm 1, feedback 5
	CHECK_MSG(r.ok, r.error);
	const core::SettingChange* algorithm = changeOf(r, "osc1.dx7patch.algorithm");
	CHECK_MSG(algorithm != nullptr && algorithm->oldValue.number == 4 && algorithm->newValue.number == 0, describe(r));
	CHECK(changeOf(r, "osc1.dx7patch.feedback") != nullptr);
	const core::SettingChange* name = changeOf(r, "osc1.dx7patch.name");
	CHECK_MSG(name != nullptr && name->newValue.text == "STACK BASS", describe(r));
	CHECK(changeOf(r, "osc1.dx7enginemode") == nullptr && changeOf(r, "osc1.type") == nullptr);
	CHECK(engine.editorNote(true, 48, 100));
	CHECK_MSG(peakOver(engine, 0.2) > 0, "the loaded voice plays");
	engine.editorNote(false, 48, 0);
	renderUntil(engine, 5.0, [&] { return engine.soundVoiceCount() == 0; });
	checkResave(engine, "a loaded voice");
	CHECK(openXml(engine, before).ok);
	r = loadVoice(engine, 0);
	core::EditResult u = undo(engine, r);
	CHECK_MSG(u.errors.empty(), describe(u));
	CHECK_MSG(written(engine) == before, "the undo of a load puts the voice back byte for byte " + firstDiff(written(engine), before) + describe(u));

	// The last voice, then refusals: an index outside the bank, a file the reader refuses, a type that isn't DX7.
	r = loadVoice(engine, 31);
	CHECK_MSG(r.ok && textOf(engine.soundState(), "osc1.dx7patch.name") == "CC0 V32   ", r.error);
	const std::string last = written(engine);
	for (int32_t index : {32, -1}) {
		r = loadVoice(engine, index);
		CHECK_MSG(!r.ok && r.error.find("32 voice") != std::string::npos, r.error);
	}
	r = loadVoice(engine, 0, -1, std::string(4104, 'x'));
	CHECK_MSG(!r.ok && r.error.find("not a DX7 bank") == 0, r.error);
	CHECK_MSG(written(engine) == last, "a refused load changes nothing");
	open(engine, kSine, "GEN Sine Sub");
	r = loadVoice(engine, 0);
	CHECK_MSG(!r.ok && r.error.find("isn't DX7") != std::string::npos, r.error);
}

// A Kit drum's DX7 oscillator: its Settings under the drum's name, and a voice loaded into it.
void testDx7Drum(core::Engine& engine) {
	CHECK(open(engine, kKit, "E52 CC0 KIT").ok);
	core::EditResult r = edit(engine, {txt("soundSources.0.osc1.type", "dx7")});
	CHECK_MSG(r.errors.empty(), describe(r));
	const std::string before = written(engine);
	r = loadVoice(engine, 2, 0); // DRAWBAR: algorithm 32
	CHECK_MSG(r.ok, r.error);
	const core::SettingChange* algorithm = changeOf(r, "soundSources.0.osc1.dx7patch.algorithm");
	CHECK_MSG(algorithm != nullptr && algorithm->newValue.number == 31, describe(r));
	checkResave(engine, "a drum's loaded voice");
	CHECK(openXml(engine, before).ok);
	r = loadVoice(engine, 2, 0);
	const core::EditResult u = undo(engine, r);
	CHECK_MSG(u.errors.empty(), describe(u));
	CHECK_MSG(written(engine) == before, "the undo of a drum's load");
	r = loadVoice(engine, 2, -1);
	CHECK_MSG(!r.ok && r.error.find("drum") != std::string::npos, r.error);
	r = edit(engine, {num("soundSources.0.osc1.dx7patch.op1.outputLevel", 40)});
	CHECK_MSG(r.errors.empty() && changeOf(r, "soundSources.0.osc1.dx7patch.op1.outputLevel") != nullptr,
	          describe(r));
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
	gCard = card;
	core::Engine engine;
	if (!boot(engine, card, tmp)) {
		return 2;
	}
	const uint64_t overrunsAtBoot = engine.dmaOverruns();
	testWavetableAssign(engine);
	testWavetableReplaceUndo(engine);
	testWavetableRefusals(engine);
	testDx7Settings(engine);
	testDx7FromAnotherType(engine);
	testDx7Bank(engine);
	testDx7Drum(engine);
	renderUntil(engine, 10.0, [&] { return engine.voiceCount() == 0; });
	CHECK(engine.voiceCount() == 0);
	CHECK(engine.dmaOverruns() == overrunsAtBoot);
	std::fprintf(stderr, "wavetable and DX7 tests: %d failure(s)\n", gFailures);
	return gFailures == 0 ? 0 : 1;
}

} // namespace

int main(int argc, char** argv) {
	int status = 2;
	if (argc == 4 && std::strcmp(argv[1], "--engine") == 0) {
		status = runEngineTests(argv[2], argv[3]);
	}
	else {
		std::fprintf(stderr, "usage: test_wavetable_dx7 --engine CARD TMP\n");
	}
	std::fflush(stderr);
	std::_Exit(status);
}
