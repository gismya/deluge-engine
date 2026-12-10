// The roll's pure parts (E49, spec-v2 §8): SplitMix64, the built-in templates, drawing, the playability script, the
// measurements and the rules. No firmware: run by tests/roll/test_roll.py.
#include "roll/draw.h"
#include "roll/metrics.h"
#include "roll/splitmix64.h"
#include "roll/templates.h"

#include <cmath>
#include <cstdio>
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
	// spec-v2 §8.1's nine, in its order.
	const char* const order[] = {"bass", "lead", "pad", "pluck", "keys", "bell", "texture", "fx", "blank"};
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

int main() {
	testSplitMix64();
	testTemplates();
	testDraw();
	testScript();
	testMeasureAndRules();
	testAreas();
	std::fprintf(stderr, "roll unit tests: %d failure(s)\n", gFailures);
	return gFailures == 0 ? 0 : 1;
}
