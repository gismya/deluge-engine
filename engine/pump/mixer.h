// The output mixer (E21, spec §3.8): sources add frames, the audio backend pulls the sum.
// Portable C++: no firmware, protobuf or Apple headers.
//
// Frames are interleaved stereo int32 at 44.1 kHz, the format of the Deluge's SSI ring (top 24 bits are the DAC
// word). The Engine's frames and a 24-bit WAV both convert to it exactly, so a capture of the mix is bit for bit what
// the sources gave when only one source sounds.
//
// Who plugs in:
// - E8 (real-time pump): the engine thread writes the firmware's frames into a FrameFifo (frame_fifo.h); a
//   FifoSource added to the mixer drains it. The engine thread paces itself on FifoSource::framesTaken().
// - E16 (Render player, player.h): a Source that copies from a WAV decoded into memory, so render() never touches the
//   disk. Switching A/B swaps the buffer it reads inside the player, not the source (waitForPull before the free).
#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <semaphore>

namespace deluge::engine::pump {

constexpr uint32_t kSampleRate = 44100;
constexpr size_t kChannels = 2;

// A source of frames for the mix. render() runs on the audio thread: it must not lock, allocate, do I/O or wait.
class Source {
public:
	virtual ~Source() = default;
	// Write exactly `frames` interleaved stereo frames to `out`, silence where the source has nothing.
	virtual void render(int32_t* out, size_t frames) = 0;
};

class Mixer {
public:
	static constexpr size_t kMaxSources = 8;
	// The largest block render() is asked for at once; pull() splits bigger requests.
	static constexpr size_t kBlockFrames = 1024;

	Mixer();
	Mixer(const Mixer&) = delete;
	Mixer& operator=(const Mixer&) = delete;

	// Control thread. The caller keeps the source alive until removeSource() returns. False when every slot is
	// taken or the source is already in the mix.
	bool addSource(Source* source);
	// Control thread. When this returns, the audio thread no longer calls the source, so it can be destroyed.
	void removeSource(Source* source);
	// Control thread. Returns once the pull() running when it was called (if any) has finished; at once when none
	// runs. Whatever a source unpublished (with a seq_cst store) before the call, no pull still reads afterwards:
	// removeSource() and the player's buffer swap free memory after it. Never blocks the audio thread.
	void waitForPull() const;

	// Audio thread: the sum of every source, saturated to int32. With no source, silence.
	// One thread pulls at a time: one backend per Mixer, the old one stopped before a new one starts. Two pulls at
	// once would share scratch_/sum_, and their epoch bumps could cancel so removeSource() returns while a pull is
	// still inside the source. Debug builds assert it.
	void pull(int32_t* out, size_t frames);

	// Frames pulled since construction: the backend's clock (spec §3.5 paces the engine thread on it).
	uint64_t framesPulled() const { return framesPulled_.load(std::memory_order_acquire); }

	// Control thread, before the backend starts (or with no pull running): pull() releases `signal` once at its end,
	// after framesPulled() has moved. A thread that acts on the backend's clock (play's MIDI-file feed) waits on it
	// rather than on a timer: macOS coalesces a busy default-priority thread's timers, which then wake hundreds of ms
	// late, while a release wakes the waiter at once. release() is an atomic and a wake, no lock: safe on the audio
	// thread. Null: no signal. Set it back to null after the backend stops and before the semaphore is destroyed:
	// the mixer keeps only the pointer, and a later pull would release a dead semaphore.
	void setPullSignal(std::counting_semaphore<>* signal) { pullSignal_.store(signal, std::memory_order_release); }

private:
	std::atomic<Source*> slots_[kMaxSources];
	// Odd while pull() runs. removeSource() waits for it to move on, so a pull that saw the source has finished.
	std::atomic<uint64_t> pullEpoch_{0};
	std::atomic<uint64_t> framesPulled_{0};
	std::atomic<std::counting_semaphore<>*> pullSignal_{nullptr};
	int32_t scratch_[kBlockFrames * kChannels];
	int64_t sum_[kBlockFrames * kChannels];
};

} // namespace deluge::engine::pump
