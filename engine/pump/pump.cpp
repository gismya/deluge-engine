#include "pump/pump.h"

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
                [this] {
	                if (options_.onHang) {
		                options_.onHang();
	                }
                },
                options_.watchdog) {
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
			if (options_.onHang) {
				options_.onHang();
			}
			stopping_ = true;
			return false;
		}
	}
	mixer_.addSource(&source_);
	inMix_ = true;
	watchdog_.start();
	return true;
}

void Pump::stop() {
	watchdog_.stop();
	stopping_ = true;
	if (thread_.joinable()) {
		thread_.join();
	}
	if (inMix_) {
		mixer_.removeSource(&source_);
		inMix_ = false;
	}
}

bool Pump::pushMidi(const uint8_t* bytes, size_t len) {
	if (midi_.push(bytes, len)) {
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
		std::this_thread::sleep_for(options_.waitPoll);
	}
	fifo_.write(frame, 1);
	produced_.fetch_add(1, std::memory_order_acq_rel);
}

void Pump::runCommand() {
	commands_.runOne();
}

void Pump::drainMidi() {
	uint8_t bytes[256];
	size_t n;
	while ((n = midi_.pop(bytes, sizeof bytes)) > 0) {
		engine_.midi(bytes, n);
	}
}

void Pump::engineThread() {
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
	while (!stopping_.load(std::memory_order_relaxed)) {
		drainMidi();
		engine_.run(options_.runChunkFrames);
	}
}

} // namespace deluge::engine::pump
