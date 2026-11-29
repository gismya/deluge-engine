#include "pump/frame_fifo.h"

#include <algorithm>
#include <bit>
#include <cstring>

namespace deluge::engine::pump {

FrameFifo::FrameFifo(size_t capacityFrames)
    : capacity_(std::bit_ceil(std::max<size_t>(capacityFrames, 1))), mask_(capacity_ - 1),
      buf_(capacity_ * kChannels, 0) {
}

size_t FrameFifo::fill() const {
	// Tail first: head only grows past it. Loading head first lets a third thread (a heartbeat reader) see a tail
	// that moved past that head, and the difference wraps.
	const uint64_t tail = tail_.load(std::memory_order_acquire);
	const uint64_t head = head_.load(std::memory_order_acquire);
	return static_cast<size_t>(head - tail);
}

size_t FrameFifo::write(const int32_t* frames, size_t count) {
	const uint64_t head = head_.load(std::memory_order_relaxed);
	const uint64_t tail = tail_.load(std::memory_order_acquire);
	const size_t n = std::min(count, capacity_ - static_cast<size_t>(head - tail));
	const size_t at = static_cast<size_t>(head) & mask_;
	const size_t first = std::min(n, capacity_ - at);
	std::memcpy(&buf_[at * kChannels], frames, first * kChannels * sizeof(int32_t));
	std::memcpy(&buf_[0], frames + first * kChannels, (n - first) * kChannels * sizeof(int32_t));
	head_.store(head + n, std::memory_order_release);
	return n;
}

size_t FrameFifo::read(int32_t* frames, size_t count) {
	const uint64_t tail = tail_.load(std::memory_order_relaxed);
	const uint64_t head = head_.load(std::memory_order_acquire);
	const size_t n = std::min(count, static_cast<size_t>(head - tail));
	const size_t at = static_cast<size_t>(tail) & mask_;
	const size_t first = std::min(n, capacity_ - at);
	std::memcpy(frames, &buf_[at * kChannels], first * kChannels * sizeof(int32_t));
	std::memcpy(frames + first * kChannels, &buf_[0], (n - first) * kChannels * sizeof(int32_t));
	tail_.store(tail + n, std::memory_order_release);
	return n;
}

void FifoSource::render(int32_t* out, size_t frames) {
	const size_t got = fifo_.read(out, frames);
	if (got < frames) {
		std::memset(out + got * kChannels, 0, (frames - got) * kChannels * sizeof(int32_t));
	}
	if (got > 0 && !primed_) {
		primed_ = true;
		// Frames missing before the first one arrived are boot silence, not an underrun.
	}
	else if (got < frames && primed_) {
		underruns_.fetch_add(1, std::memory_order_acq_rel);
		underrunFrames_.fetch_add(frames - got, std::memory_order_acq_rel);
	}
	taken_.fetch_add(got, std::memory_order_acq_rel);
}

} // namespace deluge::engine::pump
