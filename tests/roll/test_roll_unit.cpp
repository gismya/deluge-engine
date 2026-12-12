// The roll's pure parts (E49, spec-v2 §8): SplitMix64, the built-in templates, drawing, the playability script, the
// measurements and the rules. No firmware: run by tests/roll/test_roll.py.
#include "roll/draw.h"
#include "roll/metrics.h"
#include "roll/splitmix64.h"
#include "roll/templates.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <set>
#include <string>
#include <vector>

namespace roll = deluge::engine::roll;
namespace core = deluge::engine::core;

namespace {

int gFailures = 0;

#define CHECK(cond)                                                                                                    \
	do {                                                                                                               \
		if (!(cond)) {                                                                                                 \
			std::fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);                                       \
			++gFailures;                                                                                               \
		}                                                                                                              \
	} while (0)

void testSplitMix64() {
	// The reference outputs for state 0 (Vigna's splitmix64.c).
	roll::SplitMix64 r(0);
	CHECK(r.next() == 0xE220A8397B1DCDAFull);
	CHECK(r.next() == 0x6E789E6AA1B965F4ull);
	CHECK(r.next() == 0x06C45D188009454Full);
	roll::SplitMix64 a(7), b(7);
	for (int i = 0; i < 100; ++i) {
		CHECK(a.below(10) == b.below(10));
	}
}

void testTemplates() {
	// spec-v2 §8.1's nine, in its order, then §13.7's (E56).
	const char* const order[] = {"bass", "lead", "pad",   "pluck",     "keys", "bell",
	                             "texture", "fx", "blank", "wavetable", "dx7", "kit"};
	CHECK(roll::templates().size() == std::size(order));
	for (size_t i = 0; i < std::size(order) && i < roll::templates().size(); ++i) {
		CHECK(std::string(roll::templates()[i].id) == order[i]);
	}
	// Blank has no base file: the Engine starts it from the firmware's new synth (spec-v2 §8.2).
	CHECK(roll::findTemplate("blank") != nullptr && roll::findTemplate("blank")->baseXml.empty());
	const roll::Template* pad = roll::findTemplate("pad");
	CHECK(pad != nullptr && std::string(pad->name) == "Pad");
	CHECK(roll::findTemplate("harp") == nullptr);
	CHECK(pad->baseXml.find("<sound") != std::string_view::npos);
	CHECK(pad->cableMax <= 3 && pad->cableMin <= pad->cableMax && pad->cableMax <= pad->cables.size());
	const std::vector<std::string> areas = roll::templateAreas(*pad);
	CHECK(!areas.empty() && areas.front() == "oscillators");
	for (const roll::Template& t : roll::templates()) {
		CHECK(t.releaseS > 0.0 && t.rmsDb < 0.0);
		for (const roll::RangeEntry& r : t.ranges) {
			CHECK(!r.choices.empty());
		}
		for (const roll::CableEntry& c : t.cables) {
			for (const roll::Choice& a : c.amounts) {
				CHECK(!a.value.isText && a.value.number != 0); // 0 would delete the cable
			}
		}
	}
}

void testDraw() {
	for (const roll::Template& t : roll::templates()) {
		std::set<size_t> counts;
		for (uint32_t n = 0; n < 200; ++n) {
			roll::SplitMix64 r1(n), r2(n);
			const roll::Draw a = roll::drawSound(t, r1);
			const roll::Draw b = roll::drawSound(t, r2);
			CHECK(a.settings.size() == t.ranges.size());
			CHECK(a.cables.size() >= t.cableMin && a.cables.size() <= t.cableMax);
			CHECK(a.cables.size() + a.notPicked.size() == t.cables.size());
			counts.insert(a.cables.size());
			for (size_t i = 0; i < a.settings.size(); ++i) {
				CHECK(a.settings[i].name == t.ranges[i].name);
				CHECK(a.settings[i].value == b.settings[i].value); // the same Roll number, the same draw
				bool listed = false;
				for (const roll::Choice& c : t.ranges[i].choices) {
					listed = listed || a.settings[i].shown == c.shown;
				}
				CHECK(listed);
			}
			for (size_t i = 0; i < a.cables.size(); ++i) {
				CHECK(a.cables[i].cable == b.cables[i].cable && a.cables[i].amount == b.cables[i].amount);
			}
		}
		CHECK(counts.size() == t.cableMax - t.cableMin + 1); // every count turns up in 200 draws
	}
	// editFor: a drag; the picked cables; amount 0 only for a listed cable the sound has and the draw didn't pick.
	roll::Draw d;
	d.settings.push_back({"osc1.type", "oscillators", "saw", core::EditValue::ofText("saw")});
	d.cables.push_back({core::CableId{"lfo1", "cable.pitch", ""}, "1", 21474836});
	d.notPicked.push_back(core::CableId{"envelope2", "defaultParams.lpfFrequency", ""});
	d.notPicked.push_back(core::CableId{"lfo2", "defaultParams.lpfFrequency", ""});
	const std::vector<core::CableValue> current = {{core::CableId{"envelope2", "defaultParams.lpfFrequency", ""}, 5, "unipolar"},
	                                               {core::CableId{"velocity", "defaultParams.volume", ""}, 9, "unipolar"}};
	const core::EditRequest e = roll::editFor(d, current);
	CHECK(e.drag);
	CHECK(e.settings.size() == 1 && e.settings[0].name == "osc1.type");
	CHECK(e.cables.size() == 2);
	CHECK(e.cables[0].cable.source == "lfo1" && e.cables[0].amount == 21474836);
	CHECK(e.cables[1].cable.source == "envelope2" && e.cables[1].amount == 0);
}

void testScript() {
	const roll::PlayScript s = roll::playabilityScript(3.0);
	CHECK(s.held.size() == 3);
	CHECK(s.held[0].from == 22050 && s.held[0].to == 66150);    // 500 ms lead-in, C2 for 1 s
	CHECK(s.held[1].from == 132300 && s.held[1].to == 176400);  // 1.5 s release, C4 for 1 s
	CHECK(s.held[2].from == 242550 && s.held[2].to == 330750);  // 1.5 s release, the chord for 2 s
	CHECK(s.silenceEnd == 330750 + 4 * 44100);                  // release_s + 1 s after the last note-off
	CHECK(s.frames == s.silenceEnd);                            // the tail: the longer of 1.5 s and release_s + 1 s
	CHECK(s.events.size() == 10);
	CHECK(s.events[0].on && s.events[0].note == 48 && s.events[2].note == 72);
	const roll::PlayScript shortTail = roll::playabilityScript(0.2);
	CHECK(shortTail.silenceEnd == 330750 + 52920);
	CHECK(shortTail.frames == 330750 + 66150);
}

void testMeasureAndRules() {
	const roll::PlayScript s = roll::playabilityScript(1.0);
	std::vector<int32_t> audio(s.frames * 2, 0);
	const double amp = 0.1 * 2147483648.0; // -20 dBFS peak, a sine's RMS 3 dB lower
	for (const roll::HeldNote& h : s.held) {
		for (size_t i = h.from; i < h.to; ++i) {
			const int32_t v = static_cast<int32_t>(amp * std::sin(2.0 * M_PI * 441.0 * static_cast<double>(i) / 44100.0));
			audio[i * 2] = v;
			audio[i * 2 + 1] = v;
		}
	}
	roll::Metrics m = roll::measure(s, audio.data(), s.frames);
	CHECK(std::fabs(m.peakDbfs + 20.0) < 0.01);
	CHECK(std::fabs(m.rmsDbfs + 23.01) < 0.05);
	CHECK(std::fabs(m.minNoteRmsDbfs + 23.01) < 0.05);
	CHECK(m.tailRmsDbfs == roll::kFloorDbfs);

	roll::Template t = *roll::findTemplate("pad");
	t.rmsDb = -23.0;
	CHECK(roll::failedRules(m, t).empty());
	t.rmsDb = -26.5;
	CHECK(roll::failedRules(m, t) == std::vector<std::string>{"rms"});
	roll::Metrics bad = m;
	bad.peakDbfs = -0.5;
	bad.minNoteRmsDbfs = -40.0;
	bad.tailRmsDbfs = -60.0;
	t.rmsDb = -23.0;
	CHECK((roll::failedRules(bad, t) == std::vector<std::string>{"peak", "sound", "silence"}));

	// Caps: on the values.
	const roll::Template& pad = *roll::findTemplate("pad");
	CHECK(!pad.caps.empty());
	const roll::Cap& cap = pad.caps[0];
	CHECK(roll::failedCaps(pad, {{cap.name, core::EditValue::ofNumber(cap.max)}}).empty());
	CHECK(roll::failedCaps(pad, {{cap.name, core::EditValue::ofNumber(cap.max + 1)}})
	      == std::vector<std::string>{std::string("cap ") + cap.name});
}

void testAreas() {
	const roll::Template& pad = *roll::findTemplate("pad");
	const roll::Template& bell = *roll::findTemplate("bell");
	CHECK(roll::areaProblem(pad, "filter").empty());
	CHECK(roll::areaProblem(pad, "modulation").empty());
	CHECK(roll::areaProblem(pad, "lfo") == "unknown area 'lfo': oscillators, filter, envelopes, modulation or fx");
	CHECK(roll::areaProblem(bell, "filter") == "the template 'bell' draws nothing in the filter area");

	// onlyArea keeps the area's Settings (values from the whole stream) and the cables only for modulation.
	for (const char* area : {"oscillators", "filter", "envelopes", "modulation", "fx"}) {
		roll::SplitMix64 r1(5), r2(5);
		const roll::Draw whole = roll::drawSound(pad, r1);
		const roll::Draw part = roll::onlyArea(roll::drawSound(pad, r2), area);
		size_t n = 0;
		for (const roll::DrawnSetting& s : whole.settings) {
			if (s.area == area) {
				CHECK(n < part.settings.size() && part.settings[n].name == s.name && part.settings[n].value == s.value);
				++n;
			}
		}
		CHECK(n == part.settings.size());
		const bool cables = std::string(area) == "modulation";
		CHECK(part.cables.size() == (cables ? whole.cables.size() : 0));
		CHECK(part.notPicked.size() == (cables ? whole.notPicked.size() : 0));
	}

	// areaEdit: not a drag; the Settings that applied (a hidden one kept the sound's value); editFor's cables.
	roll::Draw d;
	d.settings.push_back({"modFXType", "fx", "none", core::EditValue::ofText("none")});
	d.settings.push_back({"defaultParams.modFXDepth", "fx", "12", core::EditValue::ofNumber(5), false});
	d.notPicked.push_back(core::CableId{"envelope2", "defaultParams.lpfFrequency", ""});
	const std::vector<core::CableValue> current = {{core::CableId{"envelope2", "defaultParams.lpfFrequency", ""}, 5, "unipolar"}};
	const core::EditRequest e = roll::areaEdit(d, current);
	CHECK(!e.drag);
	CHECK(e.settings.size() == 1 && e.settings[0].name == "modFXType");
	CHECK(e.cables.size() == 1 && e.cables[0].amount == 0);

	// baseOutOfRange: a choice not among the choices, a number outside a display range's span, the arp on.
	std::vector<core::SettingValue> values;
	for (const roll::RangeEntry& r : pad.ranges) {
		const roll::Choice& c = r.choices[r.choices.size() / 2];
		values.push_back({r.name, c.value.isText ? core::EditValue::ofText(c.value.text)
		                                          : core::EditValue::ofNumber(c.value.number + (r.span ? 1 : 0))});
	}
	values.push_back({"arpeggiator.arpMode", core::EditValue::ofText("off")});
	CHECK(roll::baseOutOfRange(pad, values).empty());
	std::vector<core::SettingValue> bad = values;
	for (core::SettingValue& v : bad) {
		if (v.name == "osc1.type") {
			v.value = core::EditValue::ofText("sine");
		}
		if (v.name == "defaultParams.lpfFrequency") {
			v.value = core::EditValue::ofNumber(2147483647);
		}
		if (v.name == "osc2.transpose") {
			v.value = core::EditValue::ofNumber(5); // between two choices: not one of them
		}
		if (v.name == "arpeggiator.arpMode") {
			v.value = core::EditValue::ofText("arp");
		}
	}
	CHECK((roll::baseOutOfRange(pad, bad)
	       == std::vector<std::string>{"osc1.type", "osc2.transpose", "defaultParams.lpfFrequency", "arpeggiator.arpMode"}));
}

} // namespace

// E56 (spec-v2 §13.7): which card files a pick takes, the draw with picks, and a Kit's left-out drums.
void testPicks() {
	// The CC0 card's layout (tools/cc0_card.py: WAVs straight in SAMPLES/DRUMS/Snare ...) and a real card's nesting.
	const std::vector<std::string> files = {
	    "SAMPLES/DRUMS/Clap/GEN Clap 1.wav",       "SAMPLES/DRUMS/Kick/909/Deep.WAV",
	    "SAMPLES/DRUMS/Kick/909/notes.txt",        "SAMPLES/DRUMS/Other/GEN Ping 1.wav",
	    "SAMPLES/DRUMS/Snare/GEN Brush 1.wav",     "SAMPLES/DRUMS/Snare/GEN Brush 2.wav",
	    "SAMPLES/hihats/closed.aif",               "SAMPLES/hihats/open.wav",
	    "SAMPLES/Kick.wav",                        "SAMPLES/WAVETABLES/E56 Table.wav",
	    "SAMPLES/my wavetables/Bright/saw.wav",
	};
	CHECK((roll::filesUnder(files, "SNARE")
	       == std::vector<std::string>{"SAMPLES/DRUMS/Snare/GEN Brush 1.wav", "SAMPLES/DRUMS/Snare/GEN Brush 2.wav"}));
	// A subfolder of a matching folder counts; a file named like the word doesn't; only WAVs, any case of .wav.
	CHECK((roll::filesUnder(files, "KICK") == std::vector<std::string>{"SAMPLES/DRUMS/Kick/909/Deep.WAV"}));
	CHECK((roll::filesUnder(files, "HAT") == std::vector<std::string>{"SAMPLES/hihats/open.wav"}));
	CHECK((roll::filesUnder(files, "WAVETABLE")
	       == std::vector<std::string>{"SAMPLES/WAVETABLES/E56 Table.wav", "SAMPLES/my wavetables/Bright/saw.wav"}));
	CHECK(roll::filesUnder(files, "CRASH").empty());
	// Only below SAMPLES/: "SAMPLES" itself is no match (no word is in it), nor is a folder outside it.
	CHECK(roll::filesUnder({"KITS/Kick/a.wav", "SYNTHS/SNARE/a.wav"}, "KICK").empty());

	// cardSampleFiles walks SAMPLES/ (any case), leaves dot files and folders out, and sorts by byte.
	const std::filesystem::path dir = std::filesystem::temp_directory_path() / "deluge-e56-unit-card";
	std::filesystem::remove_all(dir);
	for (const char* f : {"samples/Snare/b.wav", "samples/Snare/a.wav", "samples/Snare/._a.wav", "samples/.Trash/Kick/x.wav",
	                      "samples/Kick/Deep/k.wav", "KITS/Kick/no.wav"}) {
		std::filesystem::create_directories((dir / f).parent_path());
		std::ofstream(dir / f) << "x";
	}
	CHECK((roll::cardSampleFiles(dir.string())
	       == std::vector<std::string>{"samples/Kick/Deep/k.wav", "samples/Snare/a.wav", "samples/Snare/b.wav"}));
	// A folder the walk can't open is skipped; the rest of the card's files still count (#281 review).
	for (const char* locked : {"samples/A locked", "samples/Kick/locked", "samples/Z locked"}) {
		std::filesystem::create_directories(dir / locked);
		std::filesystem::permissions(dir / locked, std::filesystem::perms::none);
	}
	CHECK((roll::cardSampleFiles(dir.string())
	       == std::vector<std::string>{"samples/Kick/Deep/k.wav", "samples/Snare/a.wav", "samples/Snare/b.wav"}));
	for (const char* locked : {"samples/A locked", "samples/Kick/locked", "samples/Z locked"}) {
		std::filesystem::permissions(dir / locked, std::filesystem::perms::owner_all);
	}
	std::filesystem::remove_all(dir);
	CHECK(roll::cardSampleFiles(dir.string()).empty()); // no card folder: nothing to pick

	// The Kit template: one pick per drum word, in the base's order; the drums whose word found nothing go.
	const roll::Template& kit = *roll::findTemplate("kit");
	CHECK(kit.isKit() && kit.samples.size() == 9 && roll::templateAreas(kit).empty());
	CHECK(roll::areaProblem(kit, "filter") == "the template 'kit' draws nothing in the filter area");
	const std::vector<std::vector<std::string>> lists = roll::pickLists(kit, files);
	CHECK(lists.size() == 9 && lists[0].size() == 1 && lists[1].size() == 2 && lists[2].size() == 1 && lists[3].size() == 1);
	CHECK((roll::drumsLeftOut(kit, lists) == std::vector<int32_t>{4, 5, 6, 7, 8})); // TOM .. CRASH found nothing
	CHECK(roll::pickProblem(kit, lists).empty());
	CHECK(roll::pickProblem(kit, roll::pickLists(kit, {"SAMPLES/FX/Riser/a.wav"})) == "no drum samples under SAMPLES/");
	const roll::Template& wt = *roll::findTemplate("wavetable");
	CHECK(roll::pickProblem(wt, roll::pickLists(wt, files)).empty());
	CHECK(roll::pickProblem(wt, roll::pickLists(wt, {"SAMPLES/DRUMS/Kick/a.wav"})) == "no wavetables under SAMPLES/");

	// The picks come first in the draw and from the same stream: the same Roll number picks the same files.
	for (uint32_t n = 0; n < 50; ++n) {
		roll::SplitMix64 r1(n), r2(n);
		const roll::Draw a = roll::drawSound(kit, r1, lists);
		const roll::Draw b = roll::drawSound(kit, r2, lists);
		CHECK(a.settings.size() == 4 + kit.ranges.size());
		for (size_t i = 0; i < 4; ++i) {
			CHECK(a.settings[i].pick && a.settings[i].name == "soundSources." + std::to_string(i) + ".osc1.fileName");
			CHECK(a.settings[i].value.isText && a.settings[i].value == b.settings[i].value);
			CHECK(a.settings[i].shown == a.settings[i].value.text);
			CHECK(std::find(lists[i].begin(), lists[i].end(), a.settings[i].value.text) != lists[i].end());
		}
		CHECK(!a.settings[4].pick);
	}
	std::set<std::string> snares;
	for (uint32_t n = 0; n < 50; ++n) {
		roll::SplitMix64 r(n);
		snares.insert(roll::drawSound(kit, r, lists).settings[1].value.text);
	}
	CHECK(snares.size() == 2); // both Snare files turn up
	// Without lists (a template that picks nothing) the stream is E50's: no draw of a pick.
	roll::SplitMix64 r1(7), r2(7);
	const roll::Draw plain = roll::drawSound(*roll::findTemplate("pad"), r1);
	const roll::Draw same = roll::drawSound(*roll::findTemplate("pad"), r2, {});
	CHECK(plain.settings.size() == same.settings.size() && plain.settings[0].value == same.settings[0].value);

	// drumOf and withoutDrums: the left-out drums' Settings go, the rest take the Kit's new numbers.
	CHECK(roll::drumOf("soundSources.12.osc1.transpose") == 12 && roll::drumOf("osc1.transpose") == -1);
	CHECK(roll::drumOf("soundSources.x.a") == -1 && roll::drumOf("soundSources.3") == -1);
	roll::Draw d;
	for (const char* name : {"soundSources.0.osc1.transpose", "soundSources.1.osc1.transpose", "soundSources.3.a.b",
	                         "soundSources.4.osc1.fileName", "defaultParams.volume"}) {
		d.settings.push_back({name, "oscillators", "0", core::EditValue::ofNumber(0)});
	}
	const roll::Draw kept = roll::withoutDrums(d, {1, 3});
	CHECK(kept.settings.size() == 3);
	CHECK(kept.settings[0].name == "soundSources.0.osc1.transpose");
	CHECK(kept.settings[1].name == "soundSources.2.osc1.fileName");
	CHECK(kept.settings[2].name == "defaultParams.volume");
}

void testKitScript() {
	const roll::PlayScript s = roll::kitPlayabilityScript(3, 2.0);
	CHECK(s.held.size() == 3);
	CHECK(s.held[0].from == 22050 && s.held[0].to == 22050 + 11025);   // 500 ms lead-in, held 250 ms
	CHECK(s.held[1].from == 22050 + 22050 && s.held[2].from == 22050 + 44100); // 500 ms apart
	CHECK(s.events.size() == 6);
	CHECK(s.events[0].on && s.events[0].note == 36 && s.events[2].note == 37 && s.events[4].note == 38);
	CHECK(s.silenceEnd == s.held[2].to + 3 * 44100); // release_s + 1 s after the last note-off
	CHECK(s.frames == s.silenceEnd);
	const roll::PlayScript shortTail = roll::kitPlayabilityScript(1, 0.1);
	CHECK(shortTail.frames == shortTail.held[0].to + 66150); // the tail: at least 1.5 s
}

// render --metrics (E59): per held step, on a 1 kHz sine at -20 dBFS peak that decays with a 0.1 s time constant
// after each note-off.
void testNoteMetrics() {
	const roll::PlayScript s = roll::playabilityScript(0.5);
	std::vector<int32_t> audio(s.frames * 2, 0);
	const double amp = 0.1 * 2147483648.0;
	for (size_t n = 0; n < s.held.size(); ++n) {
		const roll::HeldNote& h = s.held[n];
		const size_t end = n + 1 < s.held.size() ? s.held[n + 1].from : s.frames;
		for (size_t i = h.from; i < end; ++i) {
			const double decay = i < h.to ? 1.0 : std::exp(-static_cast<double>(i - h.to) / 44100.0 / 0.1);
			const int32_t v =
			    static_cast<int32_t>(amp * decay * std::sin(2.0 * M_PI * 1000.0 * static_cast<double>(i) / 44100.0));
			audio[i * 2] = v;
			audio[i * 2 + 1] = v;
		}
	}
	const std::vector<roll::NoteMetrics> notes = roll::measureNotes(s, audio.data(), s.frames);
	CHECK(notes.size() == 3);
	CHECK((notes[2].pitches == std::vector<uint8_t>{60, 64, 67}));
	for (const roll::NoteMetrics& m : notes) {
		CHECK(m.envelopeDbfs.size() == (m.end - m.on) / roll::kEnvelopeWindow);
		CHECK(std::fabs(m.envelopeDbfs[10] + 23.01) < 0.05);
		CHECK(std::fabs(m.peakDbfs + 20.0) < 0.01);
		CHECK(m.attackS > 0.009 && m.attackS < 0.011);
		// 20 dB down at 0.1 s * ln 10 = 0.230 s; the first 10 ms window wholly below ends a little later.
		CHECK(m.hasRelease && m.releaseS > 0.22 && m.releaseS < 0.26);
		CHECK(m.bands.size() == roll::kBandCount);
		size_t loudest = 0;
		for (size_t b = 0; b < m.bands.size(); ++b) {
			// A hold of 1 s or more: every band from 25 Hz up but 20 kHz, whose top edge is past Nyquist.
			CHECK(m.bands[b].judged == (b + 1 < m.bands.size()));
			if (m.bands[b].judged && m.bands[b].db > m.bands[loudest].db) {
				loudest = b;
			}
		}
		CHECK(loudest == 16); // the 1 kHz band
		CHECK(std::fabs(m.bands[16].hz - 1000.0) < 1e-9);
		CHECK(std::fabs(m.bands[16].db + 23.01) < 0.2); // the sine's mean square, both channels
	}
	// A hold shorter than a frame: one zero-padded frame, and the bands narrower than two of its steps aren't judged.
	const std::vector<roll::Band> shortHold = roll::thirdOctaveBands(audio.data(), s.frames, s.held[0].from,
	                                                                 s.held[0].from + 11025);
	CHECK(!shortHold[0].judged && shortHold[16].judged);
	// Silence: no release to judge.
	std::vector<int32_t> silent(s.frames * 2, 0);
	CHECK(!roll::measureNotes(s, silent.data(), s.frames)[0].hasRelease);
}

int main() {
	testSplitMix64();
	testPicks();
	testKitScript();
	testTemplates();
	testDraw();
	testScript();
	testMeasureAndRules();
	testNoteMetrics();
	testAreas();
	std::fprintf(stderr, "roll unit tests: %d failure(s)\n", gFailures);
	return gFailures == 0 ? 0 : 1;
}
