// The lock-free frame FIFO between the engine thread and the audio backend (E21, spec §3.8). Portable C++.
//
// E8's engine thread copies the firmware's finished frames into a FrameFifo and sleeps while fill() is at its target
// (default 512 frames). A FifoSource in the Mixer drains it on the audio thread.
#pragma once

#include "pump/mixer.h"

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace deluge::engine::pump {

// Single producer, single consumer ring of interleaved stereo int32 frames.
class FrameFifo {
public:
	// Capacity is rounded up to a power of two frames.
	explicit FrameFifo(size_t capacityFrames);
	FrameFifo(const FrameFifo&) = delete;
	FrameFifo& operator=(const FrameFifo&) = delete;

	size_t capacity() const { return capacity_; }
	// Frames waiting to be read. Exact on either side for its own end, a lower (producer) or upper (consumer) bound
	// for the other. Safe from a third thread too (never more than the capacity).
	size_t fill() const;

	// Producer: writes up to `frames`, returns how many fit.
	size_t write(const int32_t* frames, size_t count);
	// Consumer: reads up to `frames`, returns how many there were.
	size_t read(int32_t* frames, size_t count);

private:
	size_t capacity_;
	size_t mask_;
	std::vector<int32_t> buf_;
	alignas(64) std::atomic<uint64_t> head_{0}; // frames written
	alignas(64) std::atomic<uint64_t> tail_{0}; // frames read
};

// The FIFO as a mixer source. A short FIFO plays silence for what is missing and counts an underrun, but only after
// the pull that brought the first frame: until then the engine is still starting and silence is expected.
class FifoSource : public Source {
public:
	explicit FifoSource(FrameFifo& fifo) : fifo_(fifo) {}
	void render(int32_t* out, size_t frames) override;

	// Frames the backend has taken from the FIFO (spec §3.5: the engine thread paces on this).
	uint64_t framesTaken() const { return taken_.load(std::memory_order_acquire); }
	// Pulls that found the FIFO short after the first frame arrived.
	uint64_t underruns() const { return underruns_.load(std::memory_order_acquire); }
	// Frames of silence those underruns played.
	uint64_t underrunFrames() const { return underrunFrames_.load(std::memory_order_acquire); }

private:
	FrameFifo& fifo_;
	bool primed_ = false;
	std::atomic<uint64_t> taken_{0};
	std::atomic<uint64_t> underruns_{0};
	std::atomic<uint64_t> underrunFrames_{0};
};

} // namespace deluge::engine::pump
