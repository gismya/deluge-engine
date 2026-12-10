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
#include <semaphore>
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
	// Raw MIDI bytes for the DIN UART stand-in. False when they were dropped (its input ring is full). `external`:
	// from the MIDI input (pushMidi); false for the Engine's own (postMidi: serve's Note), which the editor's channel
	// rewrite leaves alone (spec-v2 §5.2).
	virtual bool midi(const uint8_t* bytes, size_t len, bool external) = 0;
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
	// postMidi's bytes wait while the MIDI input's stream is inside a SysEx, but no longer than this with nothing new
	// from the input: an F7 can be lost (a dropped push, an input gone mid-dump). Then the rest of that SysEx (its data
	// bytes, until the input's next status byte) is dropped, so it never follows a posted Note as running status.
	std::chrono::milliseconds sysexHoldLimit{50};
	Watchdog::Options watchdog;
	// The engine thread runs in the OS's real-time class once booted (makeThreadRealtime), as a device's IO thread
	// does, so a busy machine doesn't wake it later than the FIFO lasts.
	bool realtimeEngineThread = true;
	// Called once when the engine thread hangs: from the watchdog thread (no frame for watchdog.hangAfter while the
	// backend asks), from start() (no frame while the FIFO fills), or from stop() (the engine thread doesn't finish
	// within watchdog.hangAfter). The live Engine reports a freeze with code HANG and exits (core::Engine::freeze).
	// Empty: the hang is only recorded (hung()), and stop() then waits for the engine thread for as long as it takes.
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
	// Waits up to watchdog.hangAfter for the engine thread to finish; one that doesn't (a command that never returns)
	// is a hang: onHang runs (the live Engine exits there), and only then does stop() join. The watchdog stays on
	// until the join.
	void stop();

	// ---- Control side
	// One producer thread (the CoreMIDI callback). False when the queue is full: the bytes are dropped. After a
	// dropped push the stream is cut: data bytes are stripped (dropped, counted) until the next status byte, and
	// stripped bytes alone still return true (the queue took all it was offered). A real-time byte the cut lets
	// through but the queue refuses returns false, like any refused byte.
	bool pushMidi(const uint8_t* bytes, size_t len);
	// Any thread, from a second source (serve's Note messages): its own queue, its producers serialised by a mutex,
	// so it never breaks pushMidi's single producer. One whole message (or more) per call. The engine thread takes
	// these between whole messages of pushMidi's stream. False when the queue is full: the bytes are dropped.
	bool postMidi(const uint8_t* bytes, size_t len);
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
	// MIDI bytes lost: the queue was full (pushMidi), the firmware's DIN input ring was (PumpEngine::midi), or they
	// were the rest of an input message cut by a drop or an abandoned SysEx (drainMidi).
	uint64_t midiBytesDropped() const { return midiDropped_.load(); }
	size_t fifoFill() const { return fifo_.fill(); }
	// The engine thread's wall time asleep waiting for room in the FIFO, and its longest single wait (a backend pull
	// should end it within a period, unless the OS wakes the thread late). The rest of its time it
	// runs the firmware.
	uint64_t waitNanoseconds() const { return waitNs_.load(std::memory_order_relaxed); }
	uint64_t maxWaitNanoseconds() const { return maxWaitNs_.load(std::memory_order_relaxed); }
	bool hung() const { return hangReported_.load(); }
	// Whether the engine thread got the real-time class (set once it has booted).
	bool realtime() const { return realtime_.load(); }
	const PumpOptions& options() const { return options_; }

private:
	void engineThread();
	void drainMidi();
	void reportHang(); // onHang, once

	PumpEngine& engine_;
	Mixer& mixer_;
	PumpOptions options_;
	FrameFifo fifo_;
	FifoSource source_;
	// What the mixer pulls: the FIFO's source, then a signal to the engine thread that there is room (no timer to
	// wake late on a loaded machine). release() is a lock-free atomic and a wake: safe on the audio thread.
	std::counting_semaphore<> room_{0};
	class SignallingSource : public Source {
	public:
		SignallingSource(FifoSource& inner, std::counting_semaphore<>& room) : inner_(inner), room_(room) {}
		void render(int32_t* out, size_t frames) override {
			inner_.render(out, frames);
			room_.release();
		}

	private:
		FifoSource& inner_;
		std::counting_semaphore<>& room_;
	} mixSource_{source_, room_};
	MidiQueue midi_;
	MidiQueue posted_;        // postMidi's queue
	std::mutex postedMutex_;  // its producers, one at a time
	bool sysexOpen_ = false;  // engine thread: midi_'s stream is inside a SysEx (posted_ waits until it ends)
	std::chrono::steady_clock::time_point midiLastAt_; // engine thread: when midi_ last gave bytes
	std::atomic<bool> midiLost_{false}; // pushMidi dropped bytes: the stream's SysEx state is unknown
	bool pushCut_ = false; // pushMidi's thread: a push was dropped, so data bytes go until the next status byte
	bool inputCut_ = false; // engine thread: midi_'s data bytes are dropped until its next status byte
	CommandQueue commands_;
	Watchdog watchdog_;
	std::thread thread_;
	std::atomic<bool> stopping_{false};
	std::atomic<uint64_t> produced_{0};
	std::atomic<uint64_t> midiDropped_{0};
	std::atomic<bool> hangReported_{false};
	std::atomic<bool> realtime_{false};
	std::atomic<uint64_t> waitNs_{0};
	std::atomic<uint64_t> maxWaitNs_{0};
	bool inMix_ = false;

	// the engine thread has returned (stop()'s bounded wait)
	std::mutex doneMutex_;
	std::condition_variable doneCv_;
	bool engineDone_ = false;

	// boot handshake
	std::mutex bootMutex_;
	std::condition_variable bootDone_;
	enum class BootState { Pending, Ok, Failed } bootState_ = BootState::Pending;
	std::string bootError_;
};

} // namespace deluge::engine::pump
