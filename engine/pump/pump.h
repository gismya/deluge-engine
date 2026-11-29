// The real-time pump (E8, spec §3.5, §3.8): the engine thread, the FIFO it fills, the MIDI and command queues it
// drains, and the watchdog that watches it. Portable C++: no firmware, protobuf or Apple headers. The firmware is
// behind PumpEngine; live_engine.h adapts core::Engine to it.
//
//   Mixer mixer;                       // the backend pulls this (audio_output.h)
//   Pump pump(engine, mixer, options);
//   pump.start(&err);                  // boots on the engine thread, fills the FIFO to its target, joins the mix
//   output->start(&err);               // the backend's pulls now pace the firmware
//   pump.pushMidi(bytes, n);  pump.post([] { ... });
//   output->stop();  pump.stop();
//
// Pacing: every frame the firmware plays goes through deliver(), which waits while the FIFO holds its target. The
// virtual clock moves only as the firmware reads it, so while deliver() waits virtual time stands still: it can
// never run more than the target (plus the firmware's 128-frame ring) ahead of the frames the backend has taken.
#pragma once

#include "pump/frame_fifo.h"
#include "pump/mixer.h"

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace deluge::engine::pump {

class Pump;

// What the engine thread drives. Every call comes from the engine thread.
class PumpEngine {
public:
	virtual ~PumpEngine() = default;
	// Once, before the loop: boot the firmware and load what it plays, then send every frame it plays to
	// pump.deliver() and run pump.runCommand() from a firmware scheduler task. Nothing here may wait on deliver():
	// the backend isn't pulling yet.
	virtual bool boot(Pump& pump, std::string* err) = 0;
	// Runs the firmware until it has played `frames` more frames (each one through deliver()).
	virtual void run(size_t frames) = 0;
	// Raw MIDI bytes for the DIN UART stand-in.
	virtual void midi(const uint8_t* bytes, size_t len) = 0;
};

// Single-producer, single-consumer queue of MIDI bytes: the CoreMIDI callback (or a test's feeder) pushes, the engine
// thread drains. A push is all or nothing, so a message is never split.
class MidiQueue {
public:
	explicit MidiQueue(size_t capacityBytes = 4096);
	// Producer. False (nothing written) when the bytes don't fit.
	bool push(const uint8_t* bytes, size_t len);
	// Consumer: up to `max` bytes into `out`; returns how many.
	size_t pop(uint8_t* out, size_t max);

private:
	size_t capacity_;
	size_t mask_;
	std::vector<uint8_t> buf_;
	alignas(64) std::atomic<uint64_t> head_{0};
	alignas(64) std::atomic<uint64_t> tail_{0};
};

// Commands from any thread, run one at a time on the engine thread by the firmware host task.
class CommandQueue {
public:
	void post(std::function<void()> command);
	// Engine thread: runs the oldest command, if any. Not re-entrant: a call from inside a running command (a preset
	// load yields to the scheduler, which runs the host task again) returns without running anything.
	bool runOne();
	size_t pending() const;

private:
	mutable std::mutex mutex_;
	std::deque<std::function<void()>> queue_;
	bool running_ = false; // engine thread only
};

// Watches a producer for progress while a consumer wants its output (spec §3.8): when `produced` hasn't moved for
// `hangAfter` of wall time while `wanted` has, calls onHang once, from the watchdog's thread.
class Watchdog {
public:
	struct Options {
		std::chrono::milliseconds hangAfter{2000};
		std::chrono::milliseconds checkEvery{50};
	};
	Watchdog(std::function<uint64_t()> produced, std::function<uint64_t()> wanted, std::function<void()> onHang,
	         Options options);
	Watchdog(std::function<uint64_t()> produced, std::function<uint64_t()> wanted, std::function<void()> onHang)
	    : Watchdog(std::move(produced), std::move(wanted), std::move(onHang), Options{}) {}
	~Watchdog();
	Watchdog(const Watchdog&) = delete;
	Watchdog& operator=(const Watchdog&) = delete;

	void start();
	void stop();
	bool fired() const { return fired_.load(); }

private:
	void run();

	std::function<uint64_t()> produced_;
	std::function<uint64_t()> wanted_;
	std::function<void()> onHang_;
	Options options_;
	std::thread thread_;
	std::mutex mutex_;
	std::condition_variable wake_;
	bool stopping_ = false;
	std::atomic<bool> fired_{false};
};

struct PumpOptions {
	size_t fifoTargetFrames = 512;    // spec §3.8: the engine thread sleeps while the FIFO holds this many
	size_t fifoCapacityFrames = 4096; // room past the target, for a backend that takes big buffers
	size_t runChunkFrames = 128;      // frames per PumpEngine::run() call (one SSI ring)
	std::chrono::microseconds waitPoll{500}; // how often deliver() looks at the FIFO (and the MIDI queue) while full
	Watchdog::Options watchdog;
	// Called once from the watchdog thread when the engine thread hangs. The live Engine reports a freeze with code
	// HANG and exits (core::Engine::freeze). Empty: the hang is only counted (hung()).
	std::function<void()> onHang;
};

class Pump {
public:
	Pump(PumpEngine& engine, Mixer& mixer, PumpOptions options = {});
	~Pump();
	Pump(const Pump&) = delete;
	Pump& operator=(const Pump&) = delete;

	// Starts the engine thread, which boots (PumpEngine::boot) and then runs the firmware. Returns once the FIFO holds
	// its target and the FIFO's source is in the mixer, with the watchdog armed: start the audio output then. False
	// with `err` when boot fails (the thread has ended).
	bool start(std::string* err);
	// Stops the engine thread and the watchdog and takes the FIFO out of the mixer. Stop the output first. Idempotent.
	// Waits for the engine thread: a command that never returns holds it (the watchdog's HANG is the way out).
	void stop();

	// ---- Control side
	// One producer thread (the CoreMIDI callback). False when the queue is full: the bytes are dropped.
	bool pushMidi(const uint8_t* bytes, size_t len);
	// Any thread. The command runs on the engine thread, inside the firmware's host task (runCommand()).
	void post(std::function<void()> command);

	// ---- Engine thread (from PumpEngine)
	// One frame the firmware played: into the FIFO, after waiting while the FIFO holds its target. MIDI that arrives
	// during the wait goes to the firmware at once. While stopping, frames are dropped and nothing waits.
	void deliver(const int32_t* frame);
	// The firmware host task: runs one queued command.
	void runCommand();

	// ---- Any thread
	uint64_t framesProduced() const { return produced_.load(std::memory_order_acquire); }
	uint64_t framesTaken() const { return source_.framesTaken(); }
	uint64_t underruns() const { return source_.underruns(); }
	uint64_t underrunFrames() const { return source_.underrunFrames(); }
	uint64_t midiBytesDropped() const { return midiDropped_.load(); }
	size_t fifoFill() const { return fifo_.fill(); }
	bool hung() const { return watchdog_.fired(); }
	const PumpOptions& options() const { return options_; }

private:
	void engineThread();
	void drainMidi();

	PumpEngine& engine_;
	Mixer& mixer_;
	PumpOptions options_;
	FrameFifo fifo_;
	FifoSource source_;
	MidiQueue midi_;
	CommandQueue commands_;
	Watchdog watchdog_;
	std::thread thread_;
	std::atomic<bool> stopping_{false};
	std::atomic<uint64_t> produced_{0};
	std::atomic<uint64_t> midiDropped_{0};
	bool inMix_ = false;

	// boot handshake
	std::mutex bootMutex_;
	std::condition_variable bootDone_;
	enum class BootState { Pending, Ok, Failed } bootState_ = BootState::Pending;
	std::string bootError_;
};

} // namespace deluge::engine::pump
