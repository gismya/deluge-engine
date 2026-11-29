// Audio output unit tests (E21, spec §3.8): the Mixer, the FrameFifo and FifoSource, `--audio` parsing, the output
// list tracker, and the CoreAudio output watch (installed and removed; no device is opened).
//
//   test_pump --unit            the portable unit tests
//   test_pump --watch-outputs   install and remove the CoreAudio output-list watch
#include "pump/audio_output.h"
#include "pump/frame_fifo.h"
#include "pump/mixer.h"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <limits>
#include <thread>
#include <vector>

using namespace deluge::engine::pump;

namespace {

int failures = 0;

#define CHECK(cond)                                                                                                    \
	do {                                                                                                               \
		if (!(cond)) {                                                                                                 \
			std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);                                               \
			++failures;                                                                                                \
		}                                                                                                              \
	} while (0)

// Frame n is (n, -n): any gap, repeat or reorder shows.
class CounterSource : public Source {
public:
	void render(int32_t* out, size_t frames) override {
		for (size_t i = 0; i < frames; ++i, ++n) {
			out[i * 2] = static_cast<int32_t>(n);
			out[i * 2 + 1] = -static_cast<int32_t>(n);
		}
	}
	int64_t n = 0;
};

class ConstSource : public Source {
public:
	explicit ConstSource(int32_t v) : v_(v) {}
	void render(int32_t* out, size_t frames) override { std::fill(out, out + frames * kChannels, v_); }

private:
	int32_t v_;
};

// Records a call after it was declared dead.
class LifetimeSource : public Source {
public:
	void render(int32_t* out, size_t frames) override {
		if (!alive.load()) {
			usedAfterRemove.store(true);
		}
		std::this_thread::sleep_for(std::chrono::microseconds(50));
		std::memset(out, 0, frames * kChannels * sizeof(int32_t));
	}
	std::atomic<bool> alive{true};
	std::atomic<bool> usedAfterRemove{false};
};

void testMixer() {
	Mixer mixer;
	std::vector<int32_t> buf(3000 * kChannels, 7);
	mixer.pull(buf.data(), 3000);
	bool silent = true;
	for (int32_t s : buf) {
		silent = silent && s == 0;
	}
	CHECK(silent);
	CHECK(mixer.framesPulled() == 3000);

	// One source: its frames exactly, continuous across the mixer's internal blocks (3000 > kBlockFrames).
	CounterSource counter;
	CHECK(mixer.addSource(&counter));
	CHECK(!mixer.addSource(&counter));
	mixer.pull(buf.data(), 3000);
	mixer.pull(buf.data() + 0, 1); // the next frame after 3000
	CHECK(buf[0] == 3000 && buf[1] == -3000);
	mixer.removeSource(&counter);
	counter.n = 0;

	// Two sources sum; the sum saturates.
	ConstSource a(1000), b(-250);
	CHECK(mixer.addSource(&a) && mixer.addSource(&b));
	mixer.pull(buf.data(), 2000);
	CHECK(buf[0] == 750 && buf[2000 * 2 - 1] == 750);
	mixer.removeSource(&a);
	mixer.removeSource(&b);
	ConstSource hi(std::numeric_limits<int32_t>::max() - 5), hi2(100);
	ConstSource lo(std::numeric_limits<int32_t>::min() + 5), lo2(-100);
	mixer.addSource(&hi);
	mixer.addSource(&hi2);
	mixer.pull(buf.data(), 4);
	CHECK(buf[0] == std::numeric_limits<int32_t>::max());
	mixer.removeSource(&hi);
	mixer.removeSource(&hi2);
	mixer.addSource(&lo);
	mixer.addSource(&lo2);
	mixer.pull(buf.data(), 4);
	CHECK(buf[3] == std::numeric_limits<int32_t>::min());
	mixer.removeSource(&lo);
	mixer.removeSource(&lo2);

	// Slots run out at kMaxSources; removing an absent source is harmless.
	std::vector<ConstSource> many(Mixer::kMaxSources + 1, ConstSource(0));
	for (size_t i = 0; i < Mixer::kMaxSources; ++i) {
		CHECK(mixer.addSource(&many[i]));
	}
	CHECK(!mixer.addSource(&many.back()));
	for (auto& s : many) {
		mixer.removeSource(&s);
	}
	CHECK(!mixer.addSource(nullptr));
}

void testRemoveWaitsForThePull() {
	Mixer mixer;
	std::atomic<bool> running{true};
	std::thread audio([&] {
		std::vector<int32_t> buf(64 * kChannels);
		while (running.load()) {
			mixer.pull(buf.data(), 64);
		}
	});
	bool usedAfterRemove = false;
	for (int i = 0; i < 300; ++i) {
		LifetimeSource s;
		CHECK(mixer.addSource(&s));
		std::this_thread::sleep_for(std::chrono::microseconds(30 + (i % 7) * 20));
		mixer.removeSource(&s);
		s.alive.store(false);
		std::this_thread::sleep_for(std::chrono::microseconds(100));
		usedAfterRemove = usedAfterRemove || s.usedAfterRemove.load();
	}
	running.store(false);
	audio.join();
	CHECK(!usedAfterRemove);
}

void testFifo() {
	FrameFifo fifo(100);
	CHECK(fifo.capacity() == 128);
	std::vector<int32_t> in(200 * kChannels), out(200 * kChannels);
	for (size_t i = 0; i < in.size(); ++i) {
		in[i] = static_cast<int32_t>(i);
	}
	CHECK(fifo.write(in.data(), 200) == 128);
	CHECK(fifo.fill() == 128);
	CHECK(fifo.read(out.data(), 100) == 100);
	// Wraps around the end of the ring.
	CHECK(fifo.write(in.data() + 128 * kChannels, 72) == 72);
	CHECK(fifo.read(out.data() + 100 * kChannels, 200) == 100);
	CHECK(fifo.read(out.data(), 1) == 0);
	CHECK(std::memcmp(in.data(), out.data(), in.size() * sizeof(int32_t)) == 0);

	// One producer thread and one consumer thread, odd-sized chunks: every frame once, in order.
	FrameFifo ring(512);
	constexpr int64_t kTotal = 400000;
	std::thread producer([&] {
		int32_t block[97 * 2];
		int64_t n = 0;
		while (n < kTotal) {
			const size_t want = static_cast<size_t>(std::min<int64_t>(97, kTotal - n));
			for (size_t i = 0; i < want; ++i) {
				block[i * 2] = static_cast<int32_t>(n + static_cast<int64_t>(i));
				block[i * 2 + 1] = ~block[i * 2];
			}
			size_t done = 0;
			while (done < want) {
				done += ring.write(block + done * 2, want - done);
			}
			n += static_cast<int64_t>(want);
		}
	});
	int64_t expect = 0;
	bool ordered = true;
	int32_t got[61 * 2];
	while (expect < kTotal) {
		const size_t n = ring.read(got, 61);
		for (size_t i = 0; i < n; ++i, ++expect) {
			ordered = ordered && got[i * 2] == static_cast<int32_t>(expect) && got[i * 2 + 1] == ~got[i * 2];
		}
	}
	producer.join();
	CHECK(ordered);
	CHECK(ring.fill() == 0);
}

void testFifoSource() {
	FrameFifo fifo(64);
	FifoSource source(fifo);
	int32_t out[32 * 2];
	source.render(out, 32); // nothing yet: boot silence, no underrun
	CHECK(out[0] == 0 && source.underruns() == 0);
	const int32_t five[5 * 2] = {1, 1, 2, 2, 3, 3, 4, 4, 5, 5};
	fifo.write(five, 5);
	source.render(out, 8); // the first frames arrive: not counted
	CHECK(out[0] == 1 && out[9] == 5 && out[10] == 0 && out[15] == 0);
	CHECK(source.underruns() == 0 && source.framesTaken() == 5);
	fifo.write(five, 3);
	source.render(out, 8); // short after priming: an underrun of 5 frames
	CHECK(source.underruns() == 1 && source.underrunFrames() == 5 && source.framesTaken() == 8);
	fifo.write(five, 5);
	source.render(out, 5); // exactly enough
	CHECK(source.underruns() == 1);
}

void testAudioSpec() {
	AudioSpec spec;
	std::string err;
	CHECK(!parseAudioSpec("", &spec, &err) && !err.empty());
	CHECK(parseAudioSpec("null", &spec, &err) && spec.kind == AudioSpec::Kind::Null);
	CHECK(parseAudioSpec("default", &spec, &err) && spec.kind == AudioSpec::Kind::Default);
	CHECK(parseAudioSpec("MacBook Pro Speakers", &spec, &err) && spec.kind == AudioSpec::Kind::Named &&
	      spec.name == "MacBook Pro Speakers");
	CHECK(describe(spec) == "MacBook Pro Speakers");

	// Capture belongs to the null backend; the check comes before any device lookup.
	Mixer mixer;
	OutputOptions options;
	options.capturePath = "/tmp/never-written.wav";
	err.clear();
	CHECK(openOutput(spec, mixer, options, &err) == nullptr);
	CHECK(err.find("--capture") != std::string::npos);
}

void testOutputListTracker() {
	OutputListTracker tracker;
	std::vector<OutputDevice> list = {{"A", "uid-a", true}, {"B", "uid-b", false}};
	CHECK(tracker.update({}));   // the first list always counts
	CHECK(!tracker.update({}));  // the same again does not
	CHECK(tracker.update(list));
	CHECK(!tracker.update(list));
	list[0].isDefault = false;
	list[1].isDefault = true;
	CHECK(tracker.update(list)); // a new default is a change
	list.pop_back();
	CHECK(tracker.update(list)); // an output gone is a change
}

void testNullOutputStopsAndRestarts() {
	Mixer mixer;
	CounterSource counter;
	mixer.addSource(&counter);
	OutputOptions options;
	options.periodFrames = 64;
	auto out = makeNullOutput(mixer, options);
	std::string err;
	CHECK(out->start(&err));
	CHECK(out->start(&err)); // already running: no second timer
	while (mixer.framesPulled() < 64 * 4) {
		std::this_thread::sleep_for(std::chrono::milliseconds(1));
	}
	out->stop();
	const uint64_t pulled = mixer.framesPulled();
	std::this_thread::sleep_for(std::chrono::milliseconds(20));
	CHECK(mixer.framesPulled() == pulled); // stopped means stopped
	CHECK(static_cast<uint64_t>(counter.n) == pulled);
	out->stop(); // idempotent
	CHECK(out->description() == "null");
	mixer.removeSource(&counter);
}

int watchOutputsTest() {
	std::string err;
	std::atomic<int> calls{0};
	auto watch = watchOutputs([&](const std::vector<OutputDevice>&) { calls.fetch_add(1); }, &err);
	if (!watch) {
		std::printf("FAIL watchOutputs: %s\n", err.c_str());
		return 1;
	}
	std::this_thread::sleep_for(std::chrono::milliseconds(100));
	watch.reset();
	const int after = calls.load();
	std::this_thread::sleep_for(std::chrono::milliseconds(50));
	if (calls.load() != after) {
		std::printf("FAIL the watch called back after it was destroyed\n");
		return 1;
	}
	std::printf("watch ok (outputs: %zu)\n", listOutputs().size());
	return 0;
}

} // namespace

int main(int argc, char** argv) {
	if (argc == 2 && std::strcmp(argv[1], "--unit") == 0) {
		testMixer();
		testRemoveWaitsForThePull();
		testFifo();
		testFifoSource();
		testAudioSpec();
		testOutputListTracker();
		testNullOutputStopsAndRestarts();
		if (failures == 0) {
			std::printf("all passed\n");
		}
		return failures == 0 ? 0 : 1;
	}
	if (argc == 2 && std::strcmp(argv[1], "--watch-outputs") == 0) {
		return watchOutputsTest();
	}
	std::fprintf(stderr, "usage: test_pump --unit | --watch-outputs\n");
	return 2;
}
