#include "pump/pump.h"

#include "pump/audio_output.h"

#include <algorithm>
#include <bit>
#include <cstring>

namespace deluge::engine::pump {

// ---- MidiQueue

MidiQueue::MidiQueue(size_t capacityBytes)
    : capacity_(std::bit_ceil(std::max<size_t>(capacityBytes, 1))), mask_(capacity_ - 1), buf_(capacity_, 0) {
}

bool MidiQueue::push(const uint8_t* bytes, size_t len) {
	const uint64_t head = head_.load(std::memory_order_relaxed);
	const uint64_t tail = tail_.load(std::memory_order_acquire);
	if (len > capacity_ - static_cast<size_t>(head - tail)) {
		return false;
	}
	for (size_t i = 0; i < len; ++i) {
		buf_[static_cast<size_t>(head + i) & mask_] = bytes[i];
	}
	head_.store(head + len, std::memory_order_release);
	return true;
}

size_t MidiQueue::pop(uint8_t* out, size_t max) {
	const uint64_t tail = tail_.load(std::memory_order_relaxed);
	const uint64_t head = head_.load(std::memory_order_acquire);
	const size_t n = std::min(max, static_cast<size_t>(head - tail));
	for (size_t i = 0; i < n; ++i) {
		out[i] = buf_[static_cast<size_t>(tail + i) & mask_];
	}
	tail_.store(tail + n, std::memory_order_release);
	return n;
}

// ---- CommandQueue

void CommandQueue::post(std::function<void()> command) {
	std::lock_guard<std::mutex> lock(mutex_);
	queue_.push_back(std::move(command));
}

bool CommandQueue::runOne() {
	if (running_) {
		return false;
	}
	std::function<void()> command;
	{
		std::lock_guard<std::mutex> lock(mutex_);
		if (queue_.empty()) {
			return false;
		}
		command = std::move(queue_.front());
		queue_.pop_front();
	}
	running_ = true;
	command();
	running_ = false;
	return true;
}

size_t CommandQueue::pending() const {
	std::lock_guard<std::mutex> lock(mutex_);
	return queue_.size();
}

// ---- Watchdog

Watchdog::Watchdog(std::function<uint64_t()> produced, std::function<uint64_t()> wanted,
                   std::function<void()> onHang, Options options)
    : produced_(std::move(produced)), wanted_(std::move(wanted)), onHang_(std::move(onHang)), options_(options) {
}

Watchdog::~Watchdog() {
	stop();
}

void Watchdog::start() {
	if (thread_.joinable()) {
		return;
	}
	{
		std::lock_guard<std::mutex> lock(mutex_);
		stopping_ = false;
	}
	thread_ = std::thread([this] { run(); });
}

void Watchdog::stop() {
	{
		std::lock_guard<std::mutex> lock(mutex_);
		stopping_ = true;
	}
	wake_.notify_all();
	if (thread_.joinable()) {
		thread_.join();
	}
}

void Watchdog::run() {
	using Clock = std::chrono::steady_clock;
	uint64_t lastProduced = produced_();
	uint64_t wantedAtProgress = wanted_();
	Clock::time_point progressAt = Clock::now();
	std::unique_lock<std::mutex> lock(mutex_);
	while (!stopping_) {
		wake_.wait_for(lock, options_.checkEvery, [this] { return stopping_; });
		if (stopping_) {
			break;
		}
		const uint64_t produced = produced_();
		const uint64_t wanted = wanted_();
		const Clock::time_point now = Clock::now();
		if (produced != lastProduced) {
			lastProduced = produced;
			wantedAtProgress = wanted;
			progressAt = now;
			continue;
		}
		// No frame since progressAt. A backend that also stopped asking (a device gone, the output stopped) isn't
		// the engine's fault: only a consumer still taking frames makes it a hang.
		if (wanted == wantedAtProgress) {
			progressAt = now;
			continue;
		}
		if (now - progressAt >= options_.hangAfter) {
			fired_ = true;
			lock.unlock();
			if (onHang_) {
				onHang_();
			}
			return;
		}
	}
}

// ---- Pump

Pump::Pump(PumpEngine& engine, Mixer& mixer, PumpOptions options)
    : engine_(engine), mixer_(mixer), options_(std::move(options)),
      fifo_(std::max(options_.fifoCapacityFrames, options_.fifoTargetFrames * 2)), source_(fifo_),
      watchdog_([this] { return framesProduced(); }, [this] { return mixer_.framesPulled(); },
                [this] { reportHang(); }, options_.watchdog) {
	if (options_.runChunkFrames == 0) {
		options_.runChunkFrames = 128;
	}
	if (options_.fifoTargetFrames == 0) {
		options_.fifoTargetFrames = 1;
	}
}

Pump::~Pump() {
	stop();
}

bool Pump::start(std::string* err) {
	if (thread_.joinable()) {
		return true;
	}
	stopping_ = false;
	bootState_ = BootState::Pending;
	{
		std::lock_guard<std::mutex> lock(doneMutex_);
		engineDone_ = false;
	}
	thread_ = std::thread([this] { engineThread(); });
	{
		std::unique_lock<std::mutex> lock(bootMutex_);
		bootDone_.wait(lock, [this] { return bootState_ != BootState::Pending; });
		if (bootState_ == BootState::Failed) {
			lock.unlock();
			thread_.join();
			if (err != nullptr) {
				*err = bootError_;
			}
			return false;
		}
	}
	// The engine thread fills the FIFO to its target and waits there: the backend starts on a full FIFO. An engine
	// that plays nothing for the watchdog's time is hung before it started.
	using Clock = std::chrono::steady_clock;
	uint64_t lastProduced = framesProduced();
	Clock::time_point progressAt = Clock::now();
	while (fifo_.fill() < options_.fifoTargetFrames) {
		std::this_thread::sleep_for(std::chrono::milliseconds(1));
		if (framesProduced() != lastProduced) {
			lastProduced = framesProduced();
			progressAt = Clock::now();
		}
		else if (Clock::now() - progressAt >= options_.watchdog.hangAfter) {
			if (err != nullptr) {
				*err = "the engine played no frame for " + std::to_string(options_.watchdog.hangAfter.count())
				       + " ms while filling the FIFO";
			}
			stopping_ = true;
			reportHang(); // the thread stays joinable: stop() (or ~Pump) waits for it, bounded, and reports once
			return false;
		}
	}
	mixer_.addSource(&mixSource_);
	inMix_ = true;
	watchdog_.start();
	return true;
}

void Pump::stop() {
	stopping_ = true;
	room_.release(); // a deliver() waiting for room returns now
	if (thread_.joinable()) {
		bool done;
		{
			std::unique_lock<std::mutex> lock(doneMutex_);
			done = doneCv_.wait_for(lock, options_.watchdog.hangAfter, [this] { return engineDone_; });
		}
		if (!done) {
			reportHang(); // the live Engine exits here; without an onHang the join below waits as long as it takes
		}
		thread_.join();
	}
	watchdog_.stop();
	if (inMix_) {
		mixer_.removeSource(&mixSource_);
		inMix_ = false;
	}
}

bool Pump::pushMidi(const uint8_t* bytes, size_t len) {
	// After a dropped push the stream is cut here, at the drop, not at the next drain: a message queued before the
	// drop would end a drain-side cut with its status byte, and the rest of the dropped message (data bytes) would
	// follow it as running status. So data bytes go until the input's next status byte (real-time bytes still pass).
	bool refused = false; // a real-time byte the cut let through didn't fit
	if (pushCut_) {
		size_t i = 0;
		for (; i < len && (bytes[i] < 0x80 || bytes[i] >= 0xF8); ++i) {
			if (bytes[i] >= 0xF8 && midi_.push(&bytes[i], 1)) {
				room_.release();
			}
			else {
				refused = refused || bytes[i] >= 0xF8;
				midiDropped_.fetch_add(1);
			}
		}
		if (i == len) {
			return !refused;
		}
		pushCut_ = false;
		bytes += i;
		len -= i;
	}
	if (midi_.push(bytes, len)) {
		room_.release(); // wakes a waiting engine thread: the bytes go in now, not at its next timeout
		return !refused;
	}
	pushCut_ = true;
	midiLost_.store(true, std::memory_order_release); // an F7 may be among them: drainMidi stops holding posted_
	midiDropped_.fetch_add(len);
	return false;
}

bool Pump::postMidi(const uint8_t* bytes, size_t len) {
	bool pushed = false;
	{
		std::lock_guard<std::mutex> lock(postedMutex_);
		pushed = posted_.push(bytes, len);
	}
	if (pushed) {
		room_.release();
		return true;
	}
	midiDropped_.fetch_add(len);
	return false;
}

void Pump::post(std::function<void()> command) {
	commands_.post(std::move(command));
}

void Pump::deliver(const int32_t* frame) {
	while (fifo_.fill() >= options_.fifoTargetFrames) {
		if (stopping_.load(std::memory_order_relaxed)) {
			return;
		}
		drainMidi();
		const auto t0 = std::chrono::steady_clock::now();
		// Untimed: Apple's libc++ implements try_acquire_for as a poll with sleeps, a timer by another name. Every
		// pull releases (as do pushMidi and stop()), so the wait always ends.
		room_.acquire();
		const uint64_t slept = static_cast<uint64_t>(
		    std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - t0).count());
		waitNs_.fetch_add(slept, std::memory_order_relaxed);
		if (slept > maxWaitNs_.load(std::memory_order_relaxed)) {
			maxWaitNs_.store(slept, std::memory_order_relaxed);
		}
	}
	fifo_.write(frame, 1);
	produced_.fetch_add(1, std::memory_order_acq_rel);
}

void Pump::reportHang() {
	if (!hangReported_.exchange(true) && options_.onHang) {
		options_.onHang();
	}
}

void Pump::runCommand() {
	commands_.runOne();
}

void Pump::drainMidi() {
	// Each queue is drained to empty before the other is read. A push is a whole message, so a pop that empties a queue
	// ends on a message boundary (except inside a SysEx): the firmware's parser never sees one queue's bytes inside the
	// other's message. Running status needs nothing: CoreMIDI's messages (UMP made into bytes) and posted ones always
	// carry their status byte.
	//
	// A SysEx from the MIDI input comes in pieces (one push each), so posted_ waits while one is open, but only for
	// sysexHoldLimit of silence from the input: its F7 may never come. When the input's stream is cut (the hold ended
	// without the F7, or pushMidi dropped bytes, maybe the F7 or the start of a message), its data bytes are dropped
	// until its next status byte. Otherwise the rest of a cut SysEx would follow a posted Note's status byte, and the
	// firmware's parser would read it as Note Ons by running status. Real-time bytes always go through.
	if (midiLost_.exchange(false, std::memory_order_acq_rel)) {
		inputCut_ = true;
		sysexOpen_ = false;
	}
	uint8_t bytes[256];
	size_t n;
	while ((n = midi_.pop(bytes, sizeof bytes)) > 0) {
		midiLastAt_ = std::chrono::steady_clock::now();
		size_t kept = 0;
		for (size_t i = 0; i < n; ++i) {
			const uint8_t b = bytes[i];
			if (b < 0x80 && inputCut_) {
				continue;
			}
			if (b >= 0x80 && b < 0xF8) {
				inputCut_ = false;
				sysexOpen_ = b == 0xF0; // F7, or any status but real time, ends a SysEx
			}
			bytes[kept++] = b;
		}
		if (kept < n) {
			midiDropped_.fetch_add(n - kept);
		}
		if (kept > 0 && !engine_.midi(bytes, kept, true)) {
			midiDropped_.fetch_add(kept);
		}
		if (n < sizeof bytes) {
			break; // emptied: a boundary
		}
	}
	if (sysexOpen_) {
		if (std::chrono::steady_clock::now() - midiLastAt_ < options_.sysexHoldLimit) {
			return; // posted_ waits for the SysEx's end
		}
		sysexOpen_ = false; // given up on its F7: the rest of it is cut
		inputCut_ = true;
	}
	while ((n = posted_.pop(bytes, sizeof bytes)) > 0) {
		if (!engine_.midi(bytes, n, false)) { // the Engine's own: never rewritten (spec-v2 §5.2)
			midiDropped_.fetch_add(n);
		}
		if (n < sizeof bytes) {
			break;
		}
	}
}

void Pump::engineThread() {
	struct Done {
		Pump& pump;
		~Done() {
			{
				std::lock_guard<std::mutex> lock(pump.doneMutex_);
				pump.engineDone_ = true;
			}
			pump.doneCv_.notify_all();
		}
	} done{*this};
	std::string err;
	const bool ok = engine_.boot(*this, &err);
	{
		std::lock_guard<std::mutex> lock(bootMutex_);
		bootState_ = ok ? BootState::Ok : BootState::Failed;
		bootError_ = err;
	}
	bootDone_.notify_all();
	if (!ok) {
		return;
	}
	// After the boot (minutes of card image and firmware init would only get the thread demoted): from here on it
	// wakes on each backend pull and renders a little, the pattern the real-time class is for.
	if (options_.realtimeEngineThread) {
		std::string rtErr;
		realtime_ = makeThreadRealtime(options_.runChunkFrames * 2, &rtErr);
	}
	while (!stopping_.load(std::memory_order_relaxed)) {
		drainMidi();
		engine_.run(options_.runChunkFrames);
	}
}

} // namespace deluge::engine::pump
