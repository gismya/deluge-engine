// Setups through the Engine API (E11, spec §5): the command queue runs Setup changes one after another, nothing
// re-enters a running change, the audition's channel, and memory after a Setup is emptied.
//
//   test_setup --unit-pure
//   test_setup --engine CARD TMP     CARD: a copy of firmware/pack/ with tests/core's CC0 Kit (KITS/TEST CC0 KIT.XML)
#include "core/engine.h"
#include "pump/pump.h"

#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace core = deluge::engine::core;
namespace pump = deluge::engine::pump;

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
constexpr const char* kKit = "KITS/TEST CC0 KIT.XML";

std::string describe(const std::vector<core::SetupBinding>& bindings) {
	std::string s;
	for (const auto& b : bindings) {
		s += (s.empty() ? "" : ",") + std::to_string(b.channel) + "=" + b.path;
	}
	return s;
}

void testParseSetupSpec() {
	std::vector<core::SetupBinding> b;
	std::string err;
	CHECK(core::parseSetupSpec("1=SYNTHS/A.XML,10=KITS/B.XML", &b, &err));
	CHECK(b.size() == 2 && b[0].channel == 1 && b[0].path == "SYNTHS/A.XML" && b[1].channel == 10
	      && b[1].path == "KITS/B.XML");
	// A comma starts a new item only before CHANNEL=, so paths may hold commas; spaces around items are dropped.
	CHECK(core::parseSetupSpec(" 2 = SYNTHS/Pad, warm.XML , 16=SYNTHS/C.XML", &b, &err));
	CHECK_MSG(b.size() == 2 && b[0].channel == 2 && b[0].path == "SYNTHS/Pad, warm.XML" && b[1].channel == 16,
	          describe(b));
	CHECK(!core::parseSetupSpec("", &b, &err) && b.empty());
	CHECK(!core::parseSetupSpec("0=SYNTHS/A.XML", &b, &err) && err.find("outside 1-16") != std::string::npos);
	CHECK(!core::parseSetupSpec("17=SYNTHS/A.XML", &b, &err));
	CHECK(!core::parseSetupSpec("1=A.XML,1=B.XML", &b, &err) && err.find("twice") != std::string::npos);
	CHECK(!core::parseSetupSpec("1=", &b, &err) && err.find("no preset path") != std::string::npos);
	CHECK(!core::parseSetupSpec("SYNTHS/A.XML", &b, &err));
	CHECK(!core::parseSetupSpec("123=SYNTHS/A.XML", &b, &err));
}

// Renders until `done()` or `seconds` of audio have played.
template <typename Done>
void renderUntil(core::Engine& engine, double seconds, Done done) {
	const size_t step = core::kSampleRate / 100;
	for (size_t f = 0; f < static_cast<size_t>(seconds * core::kSampleRate) && !done(); f += step) {
		engine.render(nullptr, step);
	}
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
	CHECK(!engine.setupState().active);
	const size_t liveAtBoot = engine.allocatorLiveBytes();
	const uint64_t overrunsAtBoot = engine.dmaOverruns();

	// 1. Two Setups posted back to back through the pump's command queue, from the firmware's host task as the live
	// Engine runs them: the second starts only once the first has finished, though the first's loads yield to the
	// scheduler (which runs the host task again) many times.
	pump::CommandQueue queue;
	bool hostTaskSawBusy = false;
	int hostTaskTurns = 0;
	engine.setHostTask([&] {
		++hostTaskTurns;
		hostTaskSawBusy |= engine.setupBusy();
		queue.runOne();
	});
	// While a change runs, audio keeps playing (the frame sink is called from inside the load): a call back into the
	// Engine from there must be refused, not nested.
	// And the spike's trap (docs/setup-findings.md): a host task run again from inside a load. The scheduler doesn't
	// start ours during a card read (RESOURCE_SD), so call the queue from inside the load as a re-entered task would:
	// it must start nothing while a command runs.
	int sinkCallsWhileBusy = 0;
	int nestedQueueStarts = 0;
	core::SetupResult nested;
	core::AuditionResult nestedAudition;
	engine.setFrameSink([&](const int32_t*) {
		if (!engine.setupBusy()) {
			return;
		}
		if (sinkCallsWhileBusy++ == 0) {
			nested = engine.setSetup({{3, kSine}});
			nestedAudition = engine.audition(kSine, 60, 100, 100);
		}
		nestedQueueStarts += queue.runOne() ? 1 : 0;
	});
	std::vector<std::string> log;
	const std::vector<core::SetupBinding> first = {{1, kSine}, {10, kKit}};
	const std::vector<core::SetupBinding> second = {{1, kDub}, {2, kMelodica}, {10, kKit}};
	core::SetupResult r1;
	core::SetupResult r2;
	queue.post([&] {
		log.push_back("first start");
		r1 = engine.setSetup(first);
		log.push_back("first end");
	});
	queue.post([&] {
		log.push_back("second start");
		r2 = engine.setSetup(second);
		log.push_back("second end");
	});
	renderUntil(engine, 10.0, [&] { return log.size() == 4; });
	CHECK_MSG(log == (std::vector<std::string>{"first start", "first end", "second start", "second end"}),
	          std::to_string(log.size()) + " entries");
	CHECK_MSG(r1.ok && r1.bindings.size() == 2, r1.error);
	CHECK_MSG(r2.ok && r2.bindings.size() == 3, r2.error);
	if (r2.bindings.size() == 3) {
		CHECK(r2.bindings[0].status == core::BindingStatus::Loaded); // ch 1 changed
		CHECK(r2.bindings[1].status == core::BindingStatus::Loaded); // ch 2 new
		CHECK(r2.bindings[2].status == core::BindingStatus::Unchanged);
		CHECK(r2.bindings[2].kind == core::PresetKind::Kit);
	}
	CHECK_MSG(describe(engine.setupState().bindings) == describe(second), describe(engine.setupState().bindings));
	CHECK(engine.setupState().active);
	CHECK(!engine.loadPreset(kSine).ok); // single-preset mode is over
	CHECK_MSG(sinkCallsWhileBusy > 0, "no audio played during a Setup change's load");
	CHECK_MSG(nestedQueueStarts == 0, "the queue started a command inside another");
	CHECK_MSG(!nested.ok && nested.error.find("busy") != std::string::npos, nested.error);
	CHECK_MSG(!nestedAudition.ok && nestedAudition.error.find("busy") != std::string::npos, nestedAudition.error);
	CHECK(hostTaskTurns > 0);
	engine.setFrameSink(nullptr);

	// 2. The same Setup again changes nothing and loads nothing.
	const core::SetupResult same = engine.setSetup(second);
	CHECK(same.ok && same.removed.empty());
	for (const auto& b : same.bindings) {
		CHECK(b.status == core::BindingStatus::Unchanged && b.loadVirtualSeconds == 0.0);
	}

	// 3. Refused as a whole, nothing changed.
	CHECK(!engine.setSetup({{0, kSine}}).ok);
	CHECK(!engine.setSetup({{1, kSine}, {1, kDub}}).ok);
	CHECK(!engine.setSetup({{1, ""}}).ok);
	CHECK(describe(engine.setupState().bindings) == describe(second));

	// 4. The audition: the highest channel the Setup leaves free; the same preset again reuses its instrument; it is
	// removed once its note has ended and its tail is silent.
	core::AuditionResult a = engine.audition(kSine, 48, 100, 200);
	CHECK_MSG(a.ok && a.loaded && a.channel == 16, a.error);
	CHECK(engine.setupState().auditionChannel == 16);
	engine.render(nullptr, core::kSampleRate / 10);
	a = engine.audition(kSine, 55, 100, 200);
	CHECK_MSG(a.ok && !a.loaded && a.channel == 16, a.error);
	renderUntil(engine, 10.0, [&] { return engine.setupState().auditionChannel == 0; });
	CHECK(engine.setupState().auditionChannel == 0);
	// A Setup binding 16 moves it to 15; one binding its channel takes the channel from it.
	CHECK(engine.setSetup({{1, kDub}, {16, kSine}}).ok);
	a = engine.audition(kDub, 50, 100, 2000);
	CHECK_MSG(a.ok && a.channel == 15, a.error);
	// E12 (E11 review): the audition's channel isn't bound, so MIDI from outside on it plays nothing (spec §5: a
	// channel with no binding is ignored), running status included. The same note on a bound channel plays.
	engine.render(nullptr, core::kSampleRate / 10);
	const int32_t auditionVoices = engine.voiceCount();
	CHECK_MSG(auditionVoices > 0, std::to_string(auditionVoices));
	CHECK(engine.midi({0x9E, 62, 100, 65, 100})); // channel 15, a second note by running status
	engine.render(nullptr, core::kSampleRate / 10);
	CHECK_MSG(engine.voiceCount() == auditionVoices,
	          std::to_string(engine.voiceCount()) + " voices, the audition alone had " + std::to_string(auditionVoices));
	CHECK(engine.midi({0x90, 62, 100}));
	engine.render(nullptr, core::kSampleRate / 10);
	CHECK_MSG(engine.voiceCount() > auditionVoices, std::to_string(engine.voiceCount()));
	CHECK(engine.midi({0x8E, 62, 64, 65, 64, 0x80, 62, 64}));
	const core::SetupResult takes = engine.setSetup({{1, kDub}, {15, kSine}, {16, kSine}});
	CHECK(takes.ok);
	CHECK(engine.setupState().auditionChannel == 0);
	CHECK(engine.audition("SYNTHS/NO SUCH.XML", 60, 100, 100).error.find("not found") != std::string::npos);

	// 5. With every channel bound there is no channel for an audition.
	std::vector<core::SetupBinding> all;
	for (int32_t c = 1; c <= core::kMidiChannels; ++c) {
		all.push_back({c, kSine});
	}
	const core::SetupResult full = engine.setSetup(all);
	CHECK_MSG(full.ok && full.bindings.size() == 16, full.error);
	a = engine.audition(kDub, 60, 100, 100);
	CHECK_MSG(!a.ok && a.error.find("all 16 channels") != std::string::npos, a.error);

	// 6. An empty Setup releases everything; once the tails are silent it is all freed, and the memory goes back to
	// what the boot used (the blank song's clip and synth are gone too, so allow for its few kilobytes either way).
	const core::SetupResult empty = engine.setSetup({});
	CHECK(empty.ok && empty.removed.size() == 16 && empty.bindings.empty());
	CHECK(engine.setupState().bindings.empty());
	renderUntil(engine, 35.0, [&] { return engine.setupState().retiring == 0; });
	CHECK_MSG(engine.setupState().retiring == 0, std::to_string(engine.setupState().retiring));
	const size_t liveAfter = engine.allocatorLiveBytes();
	std::fprintf(stderr, "allocator live bytes: boot %zu, after an emptied Setup %zu\n", liveAtBoot, liveAfter);
	CHECK_MSG(liveAfter <= liveAtBoot + 256 * 1024, std::to_string(liveAfter) + " vs " + std::to_string(liveAtBoot));
	CHECK(engine.dmaOverruns() == overrunsAtBoot);
	// Over the whole test: Setup changes from the queue and from here, audition loads, frees of released presets.
	CHECK_MSG(!hostTaskSawBusy, "the host task was started while a Setup change, an audition load or a free ran");

	std::fprintf(stderr, "setup engine tests: %d failure(s)\n", gFailures);
	return gFailures == 0 ? 0 : 1;
}

} // namespace

int main(int argc, char** argv) {
	int status = 2;
	if (argc == 2 && std::strcmp(argv[1], "--unit-pure") == 0) {
		testParseSetupSpec();
		std::fprintf(stderr, "setup unit tests: %d failure(s)\n", gFailures);
		status = gFailures == 0 ? 0 : 1;
	}
	else if (argc == 4 && std::strcmp(argv[1], "--engine") == 0) {
		status = runEngineTests(argv[2], argv[3]);
	}
	else {
		std::fprintf(stderr, "usage: test_setup --unit-pure | --engine CARD TMP\n");
	}
	std::fflush(nullptr);
	std::_Exit(status);
}
