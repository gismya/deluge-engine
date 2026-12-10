// Audio output and pump unit tests (E21, E8, spec §3.8): the Mixer, the FrameFifo and FifoSource, `--audio` parsing,
// the output list tracker, the CoreAudio output watch (installed and removed; no device is opened), and the pump
// (MIDI and command queues, watchdog, engine thread) driven by a fake engine.
//
//   test_pump --unit            the portable unit tests
//   test_pump --pump-hang       the pump's watchdog at its real 2 s: a stalled engine thread is a HANG within 3 s
//   test_pump --watch-outputs   install and remove the CoreAudio output-list watch
#include "pump/audio_output.h"
#include "pump/frame_fifo.h"
#include "pump/mixer.h"
#include "pump/pump.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <limits>
#include <mutex>
#include <semaphore>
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

// A thread that feeds MIDI by the backend's clock waits on the pull signal: one release per pull, after the frames
// are counted, so the woken thread reads the new framesPulled().
void testMixerPullSignal() {
	Mixer mixer;
	std::counting_semaphore<> pulled{0};
	std::vector<int32_t> buf(300 * kChannels);
	mixer.pull(buf.data(), 100); // no signal yet: nothing released
	CHECK(!pulled.try_acquire());
	mixer.setPullSignal(&pulled);
	std::atomic<uint64_t> seen{0};
	std::thread feeder([&] {
		pulled.acquire();
		seen.store(mixer.framesPulled());
	});
	mixer.pull(buf.data(), 300);
	feeder.join();
	CHECK(seen.load() == 400);
	mixer.pull(buf.data(), 10);
	mixer.pull(buf.data(), 10);
	CHECK(pulled.try_acquire() && pulled.try_acquire() && !pulled.try_acquire());
	mixer.setPullSignal(nullptr);
	mixer.pull(buf.data(), 10);
	CHECK(!pulled.try_acquire());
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

	// Started again, it pulls again, and the source's frames carry on where they stopped.
	class Recorder : public Source {
	public:
		void render(int32_t* o, size_t frames) override {
			inner.render(o, frames);
			if (first < 0) {
				first = o[0];
			}
		}
		CounterSource& inner;
		int64_t first = -1;
		explicit Recorder(CounterSource& c) : inner(c) {}
	};
	mixer.removeSource(&counter);
	Recorder recorder(counter);
	mixer.addSource(&recorder);
	CHECK(out->start(&err));
	while (mixer.framesPulled() < pulled + 64 * 4) {
		std::this_thread::sleep_for(std::chrono::milliseconds(1));
	}
	out->stop();
	CHECK(recorder.first == static_cast<int64_t>(pulled)); // in order: the next frame after the last one before stop
	CHECK(static_cast<uint64_t>(counter.n) == mixer.framesPulled());
	mixer.removeSource(&recorder);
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

// ---- The pump (E8)

void testMidiQueue() {
	MidiQueue q(8);
	const uint8_t on[3] = {0x90, 60, 100};
	const uint8_t off[3] = {0x80, 60, 0};
	CHECK(q.push(on, 3));
	CHECK(q.push(off, 3));
	CHECK(!q.push(on, 3)); // 6 of 8 used: a 3-byte message doesn't fit, and none of it goes in
	uint8_t out[16];
	CHECK(q.pop(out, sizeof out) == 6);
	CHECK(std::memcmp(out, on, 3) == 0 && std::memcmp(out + 3, off, 3) == 0);
	CHECK(q.pop(out, sizeof out) == 0);
	for (int i = 0; i < 10; ++i) { // across the wrap
		CHECK(q.push(on, 3));
		CHECK(q.pop(out, 2) == 2 && q.pop(out + 2, 4) == 1);
		CHECK(std::memcmp(out, on, 3) == 0);
	}
}

void testCommandQueue() {
	CommandQueue q;
	std::vector<int> ran;
	bool nestedRan = true;
	q.post([&] { ran.push_back(1); nestedRan = q.runOne(); }); // re-entered from inside, as a yielding load is
	q.post([&] { ran.push_back(2); });
	CHECK(q.pending() == 2);
	CHECK(q.runOne());
	CHECK(!nestedRan);                    // the nested call ran nothing
	CHECK(ran == std::vector<int>({1}));  // one command per turn
	CHECK(q.runOne());
	CHECK(ran == std::vector<int>({1, 2}));
	CHECK(!q.runOne());
}

void testWatchdog() {
	std::atomic<uint64_t> produced{0};
	std::atomic<uint64_t> wanted{0};
	std::atomic<int> hangs{0};
	Watchdog::Options options;
	options.hangAfter = std::chrono::milliseconds(200);
	options.checkEvery = std::chrono::milliseconds(5);
	{
		// Nothing produced, but nothing wanted either (the backend stopped): not a hang.
		Watchdog dog([&] { return produced.load(); }, [&] { return wanted.load(); }, [&] { hangs++; }, options);
		dog.start();
		std::this_thread::sleep_for(std::chrono::milliseconds(400));
		dog.stop();
		CHECK(hangs.load() == 0 && !dog.fired());
	}
	{
		// Both moving: not a hang.
		Watchdog dog([&] { return produced.load(); }, [&] { return wanted.load(); }, [&] { hangs++; }, options);
		dog.start();
		for (int i = 0; i < 80; ++i) {
			produced += 64;
			wanted += 64;
			std::this_thread::sleep_for(std::chrono::milliseconds(5));
		}
		dog.stop();
		CHECK(hangs.load() == 0);
	}
	{
		// The backend keeps asking, nothing comes: a hang, reported once, after hangAfter.
		Watchdog dog([&] { return produced.load(); }, [&] { return wanted.load(); }, [&] { hangs++; }, options);
		dog.start();
		const auto t0 = std::chrono::steady_clock::now();
		while (!dog.fired() && std::chrono::steady_clock::now() - t0 < std::chrono::seconds(3)) {
			wanted += 64;
			std::this_thread::sleep_for(std::chrono::milliseconds(5));
		}
		const auto took = std::chrono::steady_clock::now() - t0;
		std::this_thread::sleep_for(std::chrono::milliseconds(50));
		dog.stop();
		CHECK(hangs.load() == 1);
		CHECK(took >= std::chrono::milliseconds(190) && took < std::chrono::milliseconds(1000));
	}
}

// The firmware's stand-in: frame n is (n, -n); it runs the host task between frames, as the scheduler does.
class FakeEngine : public PumpEngine {
public:
	bool boot(Pump& pump, std::string* err) override {
		pump_ = &pump;
		engineThread = std::this_thread::get_id();
		if (failBoot) {
			*err = "no card";
			return false;
		}
		return true;
	}
	void run(size_t frames) override {
		for (size_t i = 0; i < frames; ++i) {
			while (stall.load()) {
				std::this_thread::sleep_for(std::chrono::milliseconds(1));
			}
			pump_->runCommand();
			const uint64_t ahead = pump_->framesProduced() - pump_->framesTaken();
			maxAhead = std::max<uint64_t>(maxAhead.load(), ahead);
			const int32_t frame[2] = {static_cast<int32_t>(n), -static_cast<int32_t>(n)};
			++n;
			pump_->deliver(frame);
		}
	}
	bool midi(const uint8_t* bytes, size_t len, bool external) override {
		std::lock_guard<std::mutex> lock(mutex);
		midiOnEngineThread = midiOnEngineThread && std::this_thread::get_id() == engineThread;
		if (refuseMidi) {
			return false;
		}
		midiBytes.insert(midiBytes.end(), bytes, bytes + len);
		if (!external) {
			ownBytes.insert(ownBytes.end(), bytes, bytes + len);
		}
		return true;
	}
	size_t midiCount() {
		std::lock_guard<std::mutex> lock(mutex);
		return midiBytes.size();
	}

	bool failBoot = false;
	bool refuseMidi = false; // the DIN input ring is full
	std::atomic<bool> stall{false};
	std::atomic<uint64_t> maxAhead{0};
	std::thread::id engineThread;
	std::mutex mutex;
	std::vector<uint8_t> midiBytes;
	std::vector<uint8_t> ownBytes; // the ones the pump marked as the Engine's own (postMidi's, E44)
	bool midiOnEngineThread = true;

private:
	Pump* pump_ = nullptr;
	int64_t n = 0;
};

// Pulls like a backend (256 frames per period, at twice real time) until `done` holds or 3 s pass; checks every frame
// continues the fake's count.
template <typename Done>
bool pullUntil(Mixer& mixer, int64_t* expect, bool* inOrder, Done done) {
	int32_t buf[256 * 2];
	const auto t0 = std::chrono::steady_clock::now();
	while (!done()) {
		if (std::chrono::steady_clock::now() - t0 > std::chrono::seconds(10)) { // a limit, not a speed: CI's VM is slow
			return false;
		}
		mixer.pull(buf, 256);
		for (size_t i = 0; i < 256; ++i, ++*expect) {
			*inOrder = *inOrder && buf[i * 2] == *expect && buf[i * 2 + 1] == -*expect;
		}
		std::this_thread::sleep_for(std::chrono::microseconds(2900));
	}
	return true;
}

void testPumpBootFailure() {
	Mixer mixer;
	FakeEngine engine;
	engine.failBoot = true;
	Pump pump(engine, mixer);
	std::string err;
	CHECK(!pump.start(&err));
	CHECK(err == "no card");
	int32_t buf[16 * 2];
	mixer.pull(buf, 16); // nothing joined the mix
	CHECK(buf[0] == 0 && pump.framesProduced() == 0);
}

void testPump() {
	Mixer mixer;
	FakeEngine engine;
	PumpOptions options;
	// 2048, not the default 512: CI's runner wakes threads tens of ms late (tests/pump/test_play.py), and this test's
	// "backend" is a plain sleeping thread.
	constexpr size_t kTarget = 2048;
	options.fifoTargetFrames = kTarget;
	Pump pump(engine, mixer, options);
	std::string err;
	CHECK(pump.start(&err));
	// Started on a full FIFO, and waiting there: the firmware runs no further ahead than the target.
	CHECK(pump.fifoFill() == kTarget);
	std::this_thread::sleep_for(std::chrono::milliseconds(20));
	CHECK(pump.framesProduced() == kTarget);

	int64_t expect = 0;
	bool inOrder = true;
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return mixer.framesPulled() >= 22050; }));
	CHECK(inOrder);                          // every frame once, in order, no gap
	CHECK(pump.underruns() == 0);
	CHECK(engine.maxAhead.load() <= kTarget); // paced on the frames taken (spec §3.5)

	// MIDI from the control side reaches the engine, on the engine thread.
	const uint8_t on[3] = {0x90, 60, 100};
	CHECK(pump.pushMidi(on, 3));
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return engine.midiCount() == 3; }));
	{
		std::lock_guard<std::mutex> lock(engine.mutex);
		CHECK(std::memcmp(engine.midiBytes.data(), on, 3) == 0);
		CHECK(engine.midiOnEngineThread);
	}

	// A command runs once, on the engine thread, from the host task.
	std::atomic<int> runs{0};
	std::atomic<bool> onEngineThread{false};
	pump.post([&] {
		onEngineThread = std::this_thread::get_id() == engine.engineThread;
		runs++;
	});
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return runs.load() == 1; }));
	CHECK(onEngineThread.load());
	CHECK(inOrder && pump.underruns() == 0 && !pump.hung());

	pump.stop();
	pump.stop(); // idempotent
	int32_t buf[16 * 2];
	mixer.pull(buf, 16); // out of the mix
	CHECK(buf[0] == 0 && buf[31] == 0);
}

// Review round 1: a stuck engine thread can't hold stop() (or ~Pump) forever: after hangAfter it's a HANG, reported
// once. Here onHang lets the thread go, so the join can finish; the live Engine exits in onHang instead.
void testPumpStopGivesUpOnAStuckEngine() {
	Mixer mixer;
	FakeEngine engine;
	std::atomic<int> hangs{0};
	PumpOptions options;
	options.watchdog.hangAfter = std::chrono::milliseconds(200);
	options.watchdog.checkEvery = std::chrono::milliseconds(5);
	options.onHang = [&] {
		hangs++;
		engine.stall = false;
	};
	{
		Pump pump(engine, mixer, options);
		std::string err;
		CHECK(pump.start(&err));
		engine.stall = true; // stuck, and nothing pulls: the watchdog sees no demand
		std::this_thread::sleep_for(std::chrono::milliseconds(20));
		const auto t0 = std::chrono::steady_clock::now();
		pump.stop();
		const auto took = std::chrono::steady_clock::now() - t0;
		CHECK(hangs.load() == 1 && pump.hung());
		CHECK(took >= std::chrono::milliseconds(190) && took < std::chrono::seconds(2));
	}
	{
		// Stuck before the FIFO fills: start() fails with a HANG, and the destructor's stop() doesn't report again.
		hangs = 0;
		FakeEngine stuck;
		stuck.stall = true;
		PumpOptions o = options;
		o.onHang = [&] {
			hangs++;
			stuck.stall = false;
		};
		Mixer m;
		Pump pump(stuck, m, o);
		std::string err;
		CHECK(!pump.start(&err));
		CHECK(err.find("no frame") != std::string::npos);
		CHECK(hangs.load() == 1);
	}
	CHECK(hangs.load() == 1);
}

void testPumpCountsMidiTheEngineDrops() {
	Mixer mixer;
	FakeEngine engine;
	engine.refuseMidi = true;
	Pump pump(engine, mixer);
	std::string err;
	CHECK(pump.start(&err));
	const uint8_t on[3] = {0x90, 60, 100};
	CHECK(pump.pushMidi(on, 3)); // the queue took it; the firmware's input ring didn't
	int64_t expect = 0;
	bool inOrder = true;
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return pump.midiBytesDropped() == 3; }));
	pump.stop();
}

// E12: a second producer (serve's Note messages, posted from the protocol thread) beside the MIDI input's
// single-producer queue. Its messages arrive whole and in order, between whole messages of the other queue, and on
// the engine thread.
void testPumpPostMidiFromASecondProducer() {
	Mixer mixer;
	FakeEngine engine;
	PumpOptions options;
	options.fifoTargetFrames = 2048;
	Pump pump(engine, mixer, options);
	std::string err;
	CHECK(pump.start(&err));
	constexpr int kEach = 300; // 900 bytes a side: more than one drain's chunk, so the two queues interleave
	std::thread input([&] {
		for (int i = 0; i < kEach; ++i) {
			const uint8_t msg[3] = {0x90, static_cast<uint8_t>(i & 0x7F), 1};
			while (!pump.pushMidi(msg, 3)) {
				std::this_thread::yield();
			}
		}
	});
	std::thread notes([&] {
		for (int i = 0; i < kEach; ++i) {
			const uint8_t msg[3] = {0x81, static_cast<uint8_t>(i & 0x7F), 2};
			while (!pump.postMidi(msg, 3)) {
				std::this_thread::yield();
			}
		}
	});
	int64_t expect = 0;
	bool inOrder = true;
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return engine.midiCount() == 6 * kEach; }));
	input.join();
	notes.join();
	{
		std::lock_guard<std::mutex> lock(engine.mutex);
		CHECK(engine.midiOnEngineThread);
		int nextOn = 0;
		int nextOff = 0;
		bool whole = engine.midiBytes.size() == 6 * kEach;
		for (size_t i = 0; whole && i + 2 < engine.midiBytes.size(); i += 3) {
			const uint8_t* m = &engine.midiBytes[i];
			if (m[0] == 0x90 && m[2] == 1) {
				whole = m[1] == (nextOn++ & 0x7F);
			}
			else if (m[0] == 0x81 && m[2] == 2) {
				whole = m[1] == (nextOff++ & 0x7F);
			}
			else {
				whole = false;
			}
		}
		CHECK(whole && nextOn == kEach && nextOff == kEach);
	}
	pump.stop();
}

// Review round 1: a SysEx the MIDI input delivers in pieces isn't cut by a posted Note: the Note waits for its F7.
void testPumpPostMidiWaitsForAnOpenSysEx() {
	Mixer mixer;
	FakeEngine engine;
	PumpOptions options;
	options.fifoTargetFrames = 2048;
	// This tests the hold, not its limit (testPumpPostMidiHoldEnds): a limit far past the check, so a thread the VM
	// wakes late can't end the hold before the check looks.
	options.sysexHoldLimit = std::chrono::seconds(10);
	Pump pump(engine, mixer, options);
	std::string err;
	CHECK(pump.start(&err));
	const uint8_t first[3] = {0xF0, 0x7D, 0x01};
	const uint8_t note[3] = {0x91, 60, 100};
	const uint8_t last[2] = {0x02, 0xF7};
	CHECK(pump.pushMidi(first, 3));
	int64_t expect = 0;
	bool inOrder = true;
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return engine.midiCount() == 3; }));
	CHECK(pump.postMidi(note, 3));
	const uint64_t until = mixer.framesPulled() + 1024; // ~12 ms of pulls: well inside the hold's limit
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return mixer.framesPulled() >= until; }));
	CHECK(engine.midiCount() == 3); // held while the SysEx is open
	CHECK(pump.pushMidi(last, 2));
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return engine.midiCount() == 8; }));
	{
		std::lock_guard<std::mutex> lock(engine.mutex);
		const std::vector<uint8_t> want = {0xF0, 0x7D, 0x01, 0x02, 0xF7, 0x91, 60, 100};
		CHECK(engine.midiBytes == want);
		// E44: postMidi's bytes are the Engine's own (never rewritten to the editor's channel); the input's aren't.
		const std::vector<uint8_t> own = {0x91, 60, 100};
		CHECK(engine.ownBytes == own);
	}
	pump.stop();
}

// Review rounds 2-3: a SysEx whose end never comes (a lost F7 piece, an input unplugged mid-dump) holds Notes only for
// PumpOptions::sysexHoldLimit of input silence. Once the hold has ended without its F7, the rest of that SysEx (data
// bytes) never reaches the firmware: after the Note's status byte the parser would read them as Note Ons by running
// status. The next status byte from the input (its F7, or any message) ends the cut.
void testPumpPostMidiHoldEnds() {
	Mixer mixer;
	FakeEngine engine;
	PumpOptions options;
	options.fifoTargetFrames = 2048;
	Pump pump(engine, mixer, options);
	std::string err;
	CHECK(pump.start(&err));
	const uint8_t open[3] = {0xF0, 0x7D, 0x01};
	const uint8_t note[3] = {0x91, 60, 100};
	const uint8_t rest[4] = {0x02, 0x03, 0x04, 0x05};
	const uint8_t end[1] = {0xF7};
	const auto t0 = std::chrono::steady_clock::now();
	CHECK(pump.pushMidi(open, 3));
	int64_t expect = 0;
	bool inOrder = true;
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return engine.midiCount() == 3; }));
	CHECK(pump.postMidi(note, 3));
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return engine.midiCount() == 6; }));
	const auto held = std::chrono::steady_clock::now() - t0;
	// At least the limit (t0 is before the push, so this holds however late threads wake); well under the 10 s
	// pullUntil allows, so a hold that never ended fails.
	CHECK(held >= options.sysexHoldLimit && held < std::chrono::seconds(5));
	const uint64_t droppedBefore = pump.midiBytesDropped();
	CHECK(pump.pushMidi(rest, 4));
	CHECK(pump.pushMidi(end, 1));
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return engine.midiCount() == 7; }));
	const uint8_t on[3] = {0x92, 64, 90}; // the next message plays as usual
	CHECK(pump.pushMidi(on, 3));
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return engine.midiCount() == 10; }));
	{
		std::lock_guard<std::mutex> lock(engine.mutex);
		const std::vector<uint8_t> want = {0xF0, 0x7D, 0x01, 0x91, 60, 100, 0xF7, 0x92, 64, 90};
		CHECK(engine.midiBytes == want);
	}
	CHECK(pump.midiBytesDropped() == droppedBefore + 4);
	pump.stop();
}

// Review rounds 2-3: a push the input's queue dropped (maybe the F7) ends the hold at once, however long the limit,
// and cuts the input's stream the same way.
void testPumpDroppedPushEndsTheHold() {
	Mixer mixer;
	FakeEngine engine;
	PumpOptions options;
	options.fifoTargetFrames = 2048;
	options.sysexHoldLimit = std::chrono::seconds(10);
	Pump pump(engine, mixer, options);
	std::string err;
	CHECK(pump.start(&err));
	const uint8_t open[3] = {0xF0, 0x7D, 0x01};
	const uint8_t note[3] = {0x91, 60, 100};
	CHECK(pump.pushMidi(open, 3));
	int64_t expect = 0;
	bool inOrder = true;
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return engine.midiCount() == 3; }));
	std::vector<uint8_t> big(8192, 0x01);
	CHECK(!pump.pushMidi(big.data(), big.size())); // more than the queue holds: dropped
	const auto t1 = std::chrono::steady_clock::now();
	CHECK(pump.postMidi(note, 3));
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return engine.midiCount() == 6; }));
	CHECK(std::chrono::steady_clock::now() - t1 < std::chrono::seconds(5)); // the 10 s limit didn't end it
	const uint8_t tail[3] = {0x05, 0x06, 0xF7};
	CHECK(pump.pushMidi(tail, 3));
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return engine.midiCount() == 7; }));
	{
		std::lock_guard<std::mutex> lock(engine.mutex);
		const std::vector<uint8_t> want = {0xF0, 0x7D, 0x01, 0x91, 60, 100, 0xF7};
		CHECK(engine.midiBytes == want);
	}
	pump.stop();
}

// E12 review (pre-existing): the cut has to start at the drop's place in the stream, not at the next drain. Here a
// Note On is still queued when a push is dropped (the start of a SysEx, say), and the bytes after it are the rest of
// that SysEx. At the drain the Note On's status byte came first and ended the cut, so the data bytes played as Note
// Ons by running status. Pushed before start(), so all three are in the queue for the first drain.
void testPumpCutStartsAtTheDrop() {
	Mixer mixer;
	FakeEngine engine;
	PumpOptions options;
	options.fifoTargetFrames = 2048;
	Pump pump(engine, mixer, options);
	const uint8_t on[3] = {0x90, 60, 100};
	CHECK(pump.pushMidi(on, 3));
	std::vector<uint8_t> big(8192, 0x01);
	big[0] = 0xF0;
	CHECK(!pump.pushMidi(big.data(), big.size())); // more than the queue holds: dropped
	const uint8_t rest[3] = {0x05, 0x06, 0xF7};    // its continuation: data bytes, then its F7
	CHECK(pump.pushMidi(rest, 3));
	const uint8_t next[3] = {0x92, 64, 90};
	CHECK(pump.pushMidi(next, 3));
	std::string err;
	CHECK(pump.start(&err));
	int64_t expect = 0;
	bool inOrder = true;
	CHECK(pullUntil(mixer, &expect, &inOrder, [&] { return engine.midiCount() >= 7; }));
	{
		std::lock_guard<std::mutex> lock(engine.mutex);
		const std::vector<uint8_t> want = {0x90, 60, 100, 0xF7, 0x92, 64, 90};
		CHECK(engine.midiBytes == want);
	}
	CHECK(pump.midiBytesDropped() == big.size() + 2);
	pump.stop();
}

// E33: during a cut, a real-time byte the full queue refuses is dropped, and pushMidi says so (false). Data bytes the
// cut strips are dropped on purpose, not refused: their push still returns true.
void testPumpCutRefusedRealtimeByteReturnsFalse() {
	Mixer mixer;
	FakeEngine engine;
	Pump pump(engine, mixer, PumpOptions{});
	const uint8_t sense = 0xFE; // active sensing: a real-time byte
	size_t pushed = 0;
	while (pump.pushMidi(&sense, 1)) { // not started: nothing drains, so the queue fills up and the last push fails
		++pushed;
		if (pushed > (1u << 20)) {
			break;
		}
	}
	CHECK(pushed > 0 && pushed <= (1u << 20));
	const uint64_t dropped = pump.midiBytesDropped(); // the refused 0xFE; the stream is cut now
	const uint8_t data = 0x05;
	CHECK(pump.pushMidi(&data, 1)); // stripped by the cut: dropped, not refused
	const uint8_t clock = 0xF8;
	CHECK(!pump.pushMidi(&clock, 1)); // passes the cut, but the queue is full
	CHECK(pump.midiBytesDropped() == dropped + 2);
}

// The ticket's watchdog test at the spec's numbers: the engine thread stalls under a pulling backend, and the HANG
// comes within 3 s.
int pumpHangTest() {
	Mixer mixer;
	FakeEngine engine;
	std::atomic<bool> hang{false};
	PumpOptions options; // hangAfter 2 s
	options.onHang = [&] { hang = true; };
	Pump pump(engine, mixer, options);
	std::string err;
	if (!pump.start(&err)) {
		std::printf("FAIL start: %s\n", err.c_str());
		return 1;
	}
	OutputOptions outOptions;
	auto out = makeNullOutput(mixer, outOptions);
	if (!out->start(&err)) {
		std::printf("FAIL null output: %s\n", err.c_str());
		return 1;
	}
	std::this_thread::sleep_for(std::chrono::milliseconds(300));
	const bool hungBefore = hang.load();
	engine.stall = true;
	const auto t0 = std::chrono::steady_clock::now();
	while (!hang.load() && std::chrono::steady_clock::now() - t0 < std::chrono::seconds(5)) {
		std::this_thread::sleep_for(std::chrono::milliseconds(5));
	}
	const double took = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
	out->stop();
	engine.stall = false;
	pump.stop();
	if (hungBefore || !hang.load() || took >= 3.0 || took < 1.9) {
		std::printf("FAIL hang before=%d reported=%d after %.3f s (want 2 s, under 3 s)\n", hungBefore,
		            hang.load(), took);
		return 1;
	}
	std::printf("hang ok: HANG %.3f s after the stall\n", took);
	return 0;
}

} // namespace

int main(int argc, char** argv) {
	if (argc == 2 && std::strcmp(argv[1], "--unit") == 0) {
		testMixer();
		testMixerPullSignal();
		testRemoveWaitsForThePull();
		testFifo();
		testFifoSource();
		testAudioSpec();
		testOutputListTracker();
		testNullOutputStopsAndRestarts();
		testMidiQueue();
		testCommandQueue();
		testWatchdog();
		testPumpBootFailure();
		testPump();
		testPumpStopGivesUpOnAStuckEngine();
		testPumpCountsMidiTheEngineDrops();
		testPumpPostMidiFromASecondProducer();
		testPumpPostMidiWaitsForAnOpenSysEx();
		testPumpPostMidiHoldEnds();
		testPumpDroppedPushEndsTheHold();
		testPumpCutStartsAtTheDrop();
		testPumpCutRefusedRealtimeByteReturnsFalse();
		if (failures == 0) {
			std::printf("all passed\n");
		}
		return failures == 0 ? 0 : 1;
	}
	if (argc == 2 && std::strcmp(argv[1], "--watch-outputs") == 0) {
		return watchOutputsTest();
	}
	if (argc == 2 && std::strcmp(argv[1], "--pump-hang") == 0) {
		return pumpHangTest();
	}
	std::fprintf(stderr, "usage: test_pump --unit | --watch-outputs | --pump-hang\n");
	return 2;
}
