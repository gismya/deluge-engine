// The slicer (E58, spec-v2 §13.6) through the Engine API: SliceSample cuts a WAV into the drums of a one-drum Kit as
// the firmware's slicer does (region and manual mode), EditKit{set_drums} puts the one drum back byte for byte (the
// slice's undo), and the refusals change nothing.
//
//   test_slice --engine CARD TMP    the behaviour checks (exit 1 on a failure)
//
// CARD: a CC0 card (tools/cc0_card.py from pack/'s generated files). No audio leaves the process.
#include "core/engine.h"
#include "edit/kit_xml.h"

#include <cctype>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <string>
#include <string_view>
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

constexpr const char* kRiser3 = "SAMPLES/FX/Riser/GEN Riser 3.wav"; // 176400 frames, 4 s
constexpr const char* kRiser1 = "SAMPLES/FX/Riser/GEN Riser 1.wav"; // 352800 frames, 8 s
constexpr const char* kRide = "SAMPLES/DRUMS/Ride/GEN Ride 1.wav";  // 70560 frames, 1.6 s
constexpr int64_t kRiser3Frames = 176400;
constexpr const char* kSine = "SYNTHS/GENERATIVE/GEN Sine Sub.XML";
constexpr int32_t kOnce = 1; // SampleRepeatMode::ONCE as the writer writes it
constexpr int32_t kCut = 0;  // SampleRepeatMode::CUT, FlashStorage::defaultSliceMode's default

template <typename Done>
void renderUntil(core::Engine& engine, double seconds, Done done) {
	const size_t step = core::kSampleRate / 1000; // 1 ms
	for (size_t f = 0; f < static_cast<size_t>(seconds * core::kSampleRate) && !done(); f += step) {
		engine.render(nullptr, step);
	}
}

std::string written(core::Engine& engine) {
	std::string xml;
	std::string error;
	CHECK_MSG(engine.writeSound("_ENGINE/TEST SLICE.XML", &xml, &error), error);
	return xml;
}

core::SoundState openKitFromSample(core::Engine& engine, const char* path) {
	core::OpenSoundRequest r;
	r.kitFromSample = path;
	r.name = "Slice Kit";
	return engine.openSound(r);
}

core::SoundState openXml(core::Engine& engine, const std::string& xml) {
	core::OpenSoundRequest r;
	r.xml = xml;
	r.name = "reopened";
	return engine.openSound(r);
}

core::KitChangeResult sliceRegion(core::Engine& engine, const char* path, int32_t count) {
	core::SliceRequest r;
	r.path = path;
	r.count = count;
	return engine.sliceSample(r);
}

core::KitChangeResult sliceManual(core::Engine& engine, const char* path, std::vector<core::SlicePoint> points) {
	core::SliceRequest r;
	r.path = path;
	r.points = std::move(points);
	return engine.sliceSample(r);
}

core::KitChangeResult setDrums(core::Engine& engine, std::vector<std::string> drums, int32_t selected) {
	core::EditKitRequest r;
	r.op = core::EditKitRequest::Op::SetDrums;
	r.drums = std::move(drums);
	r.drumsSelected = selected;
	return engine.editKit(r);
}

// The undo of a slice (spec-v2 §13.6): set_drums with the removed drum, selected when it was.
core::KitChangeResult undo(core::Engine& engine, const core::KitChangeResult& slice) {
	int32_t selected = -1;
	for (size_t i = 0; i < slice.removedSelected.size(); ++i) {
		if (slice.removedSelected[i]) {
			selected = static_cast<int32_t>(i);
		}
	}
	return setDrums(engine, slice.removedXml, selected);
}

int32_t selectedIn(const std::string& xml) {
	edit::KitXml k;
	std::string error;
	return edit::splitKitXml(xml, &k, &error) ? edit::selectedDrumIndex(k.tail) : -2;
}

std::vector<std::string> drumsIn(const std::string& xml) {
	edit::KitXml k;
	std::string error;
	CHECK_MSG(edit::splitKitXml(xml, &k, &error), error);
	return k.drums;
}

// An attribute's value in an element's text (within the first `scope` element, when given: "<osc1" to "</osc1>"), or
// "" when it has none. The writer writes each attribute on a line of its own.
std::string attr(const std::string& element, const std::string& name, const std::string& scope = {}) {
	std::string_view text = element;
	if (!scope.empty()) {
		const size_t from = text.find(scope);
		if (from == std::string::npos) {
			return {};
		}
		text = text.substr(from);
		const size_t to = text.find("</" + scope.substr(1) + ">");
		text = text.substr(0, to);
	}
	const std::string key = name + "=\"";
	for (size_t at = text.find(key); at != std::string::npos; at = text.find(key, at + 1)) {
		if (at > 0 && std::isspace(static_cast<unsigned char>(text[at - 1]))) {
			const size_t start = at + key.size();
			return std::string(text.substr(start, text.find('"', start) - start));
		}
	}
	return {};
}

int64_t number(const std::string& element, const std::string& name, const std::string& scope = {}) {
	const std::string v = attr(element, name, scope);
	return v.empty() ? -1 : std::stoll(v);
}

// The Kit without its <selectedDrumIndex>: no drum selected.
std::string withoutSelection(const std::string& xml) {
	edit::KitXml k;
	std::string error;
	CHECK_MSG(edit::splitKitXml(xml, &k, &error), error);
	k.tail = edit::withSelectedDrumIndex(k.tail, -1);
	return edit::joinKitXml(k);
}

// What the drums of a sliced Kit hold: each the same file, its own zone, the repeat mode and transpose given.
void checkSlices(const std::string& xml, const char* path, const std::vector<int64_t>& starts, int64_t length,
                 int32_t repeatMode, const std::vector<int32_t>& transposes = {}) {
	const std::vector<std::string> drums = drumsIn(xml);
	CHECK_MSG(drums.size() == starts.size(), std::to_string(drums.size()));
	for (size_t i = 0; i < drums.size() && i < starts.size(); ++i) {
		const std::string& d = drums[i];
		const std::string at = " (drum " + std::to_string(i) + ")";
		CHECK_MSG(attr(d, "fileName") == path, attr(d, "fileName") + at);
		CHECK_MSG(number(d, "startSamplePos") == starts[i], std::to_string(number(d, "startSamplePos")) + at);
		const int64_t end = i + 1 < starts.size() ? starts[i + 1] : length;
		CHECK_MSG(number(d, "endSamplePos") == end, std::to_string(number(d, "endSamplePos")) + at);
		CHECK_MSG(number(d, "loopMode") == repeatMode, attr(d, "loopMode") + at);
		const int32_t transpose = i < transposes.size() ? transposes[i] : 0;
		const std::string written = attr(d, "transpose", "<osc1");
		CHECK_MSG((written.empty() ? 0 : std::stoll(written)) == transpose, written + at); // 0 isn't written
		if (i > 0) {
			CHECK_MSG(attr(d, "name") == std::to_string(i + 1), attr(d, "name") + at);
		}
	}
}

// The RMS of what drum i plays for `seconds`, alone.
double drumLevel(core::Engine& engine, int32_t i, double seconds) {
	CHECK(engine.editorNote(true, static_cast<uint8_t>(36 + i), 100));
	const size_t frames = static_cast<size_t>(seconds * core::kSampleRate);
	std::vector<int32_t> out(frames * 2);
	size_t done = 0;
	while (done < frames) {
		done += engine.render(out.data() + done * 2, std::min<size_t>(256, frames - done));
	}
	engine.editorNote(false, static_cast<uint8_t>(36 + i), 0);
	renderUntil(engine, 10.0, [&] { return engine.soundVoiceCount() == 0; });
	double sum = 0;
	for (const int32_t s : out) {
		sum += static_cast<double>(s) * s;
	}
	return std::sqrt(sum / static_cast<double>(out.size()));
}

// Region mode: 8 equal slices of a 4 s riser give 8 drums, each on its own slice of the one file, ONCE (500 ms is under
// 2002 ms), with the fades (500 ms is at least 90 ms). Each drum plays its own slice: the riser's level rises drum by
// drum. The sliced Kit re-writes byte for byte, and set_drums with the removed drum puts the Kit back byte for byte.
void testRegion(core::Engine& engine) {
	CHECK(openKitFromSample(engine, kRiser3).ok);
	const std::string before = written(engine);
	CHECK(selectedIn(before) == 0); // kit_from_sample selects its drum
	const core::KitChangeResult r = sliceRegion(engine, kRiser3, 8);
	CHECK_MSG(r.ok, r.error);
	CHECK(r.state.drums.size() == 8);
	for (const auto& d : r.state.drums) {
		CHECK_MSG(d.kind == "sound" && d.samplePath == kRiser3, d.samplePath);
	}
	CHECK(r.removedXml.size() == 1 && r.removedSelected.size() == 1 && r.removedSelected[0]);
	if (r.removedXml.size() == 1) {
		CHECK(r.removedXml[0] == drumsIn(before).at(0));
	}
	CHECK(r.state.values.size() > 8 * 50); // the whole Kit, under the new names
	const std::string sliced = written(engine);
	std::vector<int64_t> starts;
	for (int64_t i = 0; i < 8; ++i) {
		starts.push_back(kRiser3Frames * i / 8);
	}
	checkSlices(sliced, kRiser3, starts, kRiser3Frames, kOnce);
	CHECK_MSG(selectedIn(sliced) == 0, std::to_string(selectedIn(sliced)));
	// The fades: attack on every drum but the first, release on every drum but the last.
	const std::vector<std::string> d = drumsIn(sliced);
	if (d.size() == 8) {
		const std::string attack = attr(d[1], "attack", "<envelope1");
		const std::string release = attr(d[0], "release", "<envelope1");
		CHECK_MSG(attr(d[0], "attack", "<envelope1") != attack, attack);
		CHECK_MSG(attr(d[7], "release", "<envelope1") != release, release);
		for (size_t i = 1; i < 8; ++i) {
			CHECK_MSG(attr(d[i], "attack", "<envelope1") == attack, std::to_string(i));
		}
		for (size_t i = 0; i < 7; ++i) {
			CHECK_MSG(attr(d[i], "release", "<envelope1") == release, std::to_string(i));
		}
	}
	// Each drum plays its own slice: a measurement of the riser's rise, not a listening verdict.
	double last = 0;
	for (int32_t i = 1; i < 8; ++i) {
		const double level = drumLevel(engine, i, 0.4);
		CHECK_MSG(level > last, "drum " + std::to_string(i) + ": " + std::to_string(level) + " after "
		                            + std::to_string(last));
		last = level;
	}
	CHECK_MSG(openXml(engine, sliced).ok, "the sliced Kit reopens");
	CHECK_MSG(written(engine) == sliced, "and re-writes byte for byte");

	const core::KitChangeResult back = undo(engine, r);
	CHECK_MSG(back.ok, back.error);
	CHECK(back.state.drums.size() == 1 && back.removedXml.size() == 8 && back.removedSelected.size() == 8);
	CHECK_MSG(written(engine) == before, "the slice's undo gives the Kit it was, its drum selected");
	// The undo of the undo (set_drums with what it removed) gives the sliced Kit again, as a redo of the slice does.
	CHECK(undo(engine, back).ok);
	CHECK_MSG(written(engine) == sliced, "set_drums with the 8 slices gives the sliced Kit");
	CHECK(undo(engine, r).ok);
	// Re-slicing is undo, then slice (spec-v2 §13.6).
	const core::KitChangeResult again = sliceRegion(engine, kRiser3, 16);
	CHECK_MSG(again.ok && again.state.drums.size() == 16, again.error);
	CHECK(undo(engine, again).ok);
	CHECK_MSG(written(engine) == before, "after a re-slice, undo still gives the one-drum Kit");

	// With no drum selected, its undo leaves none selected.
	CHECK(openXml(engine, withoutSelection(before)).ok);
	const std::string unselected = written(engine);
	CHECK(selectedIn(unselected) == -1);
	const core::KitChangeResult r2 = sliceRegion(engine, kRiser3, 4);
	CHECK(r2.ok && r2.removedSelected.size() == 1 && !r2.removedSelected[0]);
	CHECK(selectedIn(written(engine)) == -1);
	CHECK(undo(engine, r2).ok);
	CHECK_MSG(written(engine) == unselected, "the undo of a Kit with no drum selected");
}

// Region mode's repeat mode: slices of 2002 ms or more take the default slice mode (CUT); short slices take no fades.
void testRepeatModeAndFades(core::Engine& engine) {
	CHECK(openKitFromSample(engine, kRiser1).ok);
	CHECK(sliceRegion(engine, kRiser1, 2).ok); // 4000 ms a slice
	checkSlices(written(engine), kRiser1, {0, 176400}, 352800, kCut);
	CHECK(openKitFromSample(engine, kRide).ok);
	const std::string fresh = drumsIn(written(engine)).at(0);
	CHECK(sliceRegion(engine, kRide, 256).ok); // 275 frames, 6 ms a slice: no fades
	const std::vector<std::string> d = drumsIn(written(engine));
	CHECK(d.size() == 256);
	if (d.size() == 256) {
		CHECK_MSG(attr(d[0], "release", "<envelope1") == attr(fresh, "release", "<envelope1"), "drum 0, no fade");
		CHECK(attr(d[1], "attack", "<envelope1") == attr(d[255], "attack", "<envelope1"));
		CHECK(number(d[255], "endSamplePos") == 70560 && number(d[255], "startSamplePos") == 70560 * 255 / 256);
	}
}

// Manual mode: each drum's start, end and transpose from the points, the last end at the file's end; the transposes
// clamped to ±24; the fades and repeat mode from the equal division into as many parts (the firmware's quirk).
void testManual(core::Engine& engine) {
	CHECK(openKitFromSample(engine, kRiser3).ok);
	const std::string before = written(engine);
	const core::KitChangeResult r = sliceManual(engine, kRiser3, {{1000, 0}, {30000, 3}, {100000, -30}});
	CHECK_MSG(r.ok, r.error);
	CHECK(r.state.drums.size() == 3);
	checkSlices(written(engine), kRiser3, {1000, 30000, 100000}, kRiser3Frames, kOnce, {0, 3, -24});
	CHECK(undo(engine, r).ok);
	CHECK_MSG(written(engine) == before, "a manual slice's undo");
	// One point: one drum, the file from the point on. One equal part of 4 s takes the default slice mode.
	CHECK(sliceManual(engine, kRiser3, {{500, 25}}).ok);
	checkSlices(written(engine), kRiser3, {500}, kRiser3Frames, kCut, {24});
	// Long equal parts take the default slice mode, whatever each point's length: 2 parts of 8 s are 4 s each.
	CHECK(openKitFromSample(engine, kRiser1).ok);
	CHECK(sliceManual(engine, kRiser1, {{0, 0}, {1000, 0}}).ok);
	checkSlices(written(engine), kRiser1, {0, 1000}, 352800, kCut);
}

// A drum whose oscillator 1 isn't a Sample (a waveform, a wavetable) is sliced too: it becomes a Sample.
void testOtherOscTypes(core::Engine& engine) {
	for (const char* type : {"saw", "wavetable"}) {
		CHECK(openKitFromSample(engine, kRiser3).ok);
		core::EditRequest e;
		e.settings.push_back({"soundSources.0.osc1.type", core::EditValue::ofText(type)});
		const core::EditResult er = engine.edit(e);
		CHECK_MSG(er.ok && er.errors.empty(), type);
		const core::KitChangeResult r = sliceRegion(engine, kRiser3, 4);
		CHECK_MSG(r.ok, std::string(type) + ": " + r.error);
		checkSlices(written(engine), kRiser3, {0, 44100, 88200, 132300}, kRiser3Frames, kOnce);
	}
}

// Refused as a whole, changing nothing (spec-v2 §13.1).
void testRefusals(core::Engine& engine, const std::string& kitPath) {
	CHECK(openKitFromSample(engine, kRiser3).ok);
	const std::string before = written(engine);
	auto refused = [&](const core::KitChangeResult& r, const std::string& why, int line) {
		check(!r.ok && r.error.find(why) != std::string::npos, "refused", line, r.error);
		check(written(engine) == before, "unchanged", line, why);
	};
	refused(sliceRegion(engine, kRiser3, 1), "2 to 256", __LINE__);
	refused(sliceRegion(engine, kRiser3, 257), "2 to 256", __LINE__);
	refused(sliceManual(engine, kRiser3, {}), "count or points", __LINE__);
	core::SliceRequest both;
	both.path = kRiser3;
	both.count = 4;
	both.points = {{0, 0}};
	refused(engine.sliceSample(both), "count or points", __LINE__);
	refused(sliceManual(engine, kRiser3, {{0, 0}, {5000, 0}, {2000, 0}}), "in order", __LINE__);
	refused(sliceManual(engine, kRiser3, {{0, 0}, {5000, 0}, {5000, 0}}), "the same", __LINE__);
	refused(sliceManual(engine, kRiser3, {{0, 0}, {kRiser3Frames, 0}}), "past the file's end", __LINE__);
	refused(sliceManual(engine, kRiser3, {{-1, 0}}), "before the file", __LINE__);
	std::vector<core::SlicePoint> many;
	for (int64_t i = 0; i < 65; ++i) {
		many.push_back({i * 100, 0});
	}
	refused(sliceManual(engine, kRiser3, many), "at most 64", __LINE__);
	many.pop_back();
	const core::KitChangeResult max = sliceManual(engine, kRiser3, many);
	CHECK_MSG(max.ok && max.state.drums.size() == 64, max.error);
	CHECK(undo(engine, max).ok);
	CHECK(written(engine) == before);
	refused(sliceRegion(engine, "SAMPLES/NOT THERE.wav", 4), "no such sample", __LINE__);
	// FM: oscillator 1 takes no sample (the file selector isn't shown); refused, and the mode set back changes nothing.
	core::EditRequest fm;
	fm.settings.push_back({"soundSources.0.osc1.type", core::EditValue::ofText("saw")});
	fm.settings.push_back({"soundSources.0.osc2.type", core::EditValue::ofText("saw")});
	fm.settings.push_back({"soundSources.0.mode", core::EditValue::ofText("fm")}); // a Sample oscillator hides it
	const core::EditResult toFm = engine.edit(fm);
	CHECK_MSG(toFm.ok && toFm.errors.empty(), toFm.error + (toFm.errors.empty() ? "" : toFm.errors[0].message));
	const std::string inFm = written(engine);
	const core::KitChangeResult fmSlice = sliceRegion(engine, kRiser3, 4);
	CHECK_MSG(!fmSlice.ok && fmSlice.error.find("FM or ring mod") != std::string::npos, fmSlice.error);
	CHECK(written(engine) == inFm);
	CHECK(openXml(engine, before).ok);
	refused(sliceRegion(engine, kSine, 4), "didn't load", __LINE__);
	// A Kit with more than one drum.
	CHECK(sliceRegion(engine, kRiser3, 2).ok);
	const std::string two = written(engine);
	const core::KitChangeResult more = sliceRegion(engine, kRiser3, 4);
	CHECK(!more.ok && more.error.find("one drum") != std::string::npos);
	CHECK(written(engine) == two);
	// set_drums: at least one drum, each a drum element, the selection within them.
	const core::KitChangeResult none = setDrums(engine, {}, -1);
	CHECK(!none.ok && none.error.find("at least one") != std::string::npos);
	const std::vector<std::string> d = drumsIn(two);
	CHECK(!setDrums(engine, {d[0], "<kit></kit>"}, -1).ok);
	CHECK(!setDrums(engine, d, 2).ok);
	CHECK(!setDrums(engine, d, -2).ok);
	CHECK(written(engine) == two);
	// set_drums selects the drum it's told to.
	CHECK(setDrums(engine, d, 1).ok);
	CHECK(selectedIn(written(engine)) == 1);
	// A MIDI drum alone isn't sliced.
	CHECK(openXml(engine, before).ok);
	core::OpenSoundRequest fixture;
	fixture.path = kitPath;
	fixture.name = "fixture";
	CHECK(engine.openSound(fixture).ok);
	const std::vector<std::string> fd = drumsIn(written(engine));
	for (const std::string& el : fd) {
		if (el.starts_with("<midiOutput")) {
			CHECK(setDrums(engine, {el}, -1).ok);
			const core::KitChangeResult midi = sliceRegion(engine, kRiser3, 4);
			CHECK_MSG(!midi.ok && midi.error.find("sound drum") != std::string::npos, midi.error);
		}
	}
	// A Synth, or nothing open.
	core::OpenSoundRequest synth;
	synth.path = kSine;
	synth.name = "Sine";
	CHECK(engine.openSound(synth).ok);
	const core::KitChangeResult s = sliceRegion(engine, kRiser3, 4);
	CHECK(!s.ok && s.error == "the open sound isn't a Kit");
	CHECK(!setDrums(engine, {before}, -1).ok);
	CHECK(engine.closeSound());
	const core::KitChangeResult n = sliceRegion(engine, kRiser3, 4);
	CHECK(!n.ok && n.error == core::kNoSoundOpen);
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
	testRegion(engine);
	testRepeatModeAndFades(engine);
	testManual(engine);
	testOtherOscTypes(engine);
	testRefusals(engine, "KITS/E52 CC0 KIT.XML");
	renderUntil(engine, 10.0, [&] { return engine.voiceCount() == 0; });
	CHECK(engine.voiceCount() == 0);
	CHECK(engine.dmaOverruns() == overrunsAtBoot);
	std::fprintf(stderr, "slice tests: %d failure(s)\n", gFailures);
	return gFailures == 0 ? 0 : 1;
}

} // namespace

int main(int argc, char** argv) {
	int status = 2;
	if (argc == 4 && std::strcmp(argv[1], "--engine") == 0) {
		status = runEngineTests(argv[2], argv[3]);
	}
	else {
		std::fprintf(stderr, "usage: test_slice --engine CARD TMP\n");
	}
	std::fflush(nullptr);
	std::_Exit(status);
}
