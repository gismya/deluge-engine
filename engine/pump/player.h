// The Render player's audio side (E16, spec §3.8, §6.5): a Source in the Mixer that plays a WAV decoded into memory.
// Portable C++: no firmware, protobuf or Apple headers.
//
// The control thread (one at a time: the caller serialises) cues a track and a frame; the audio thread moves to the
// new cue between two blocks, so switching from Render A to Render B, or seeking, leaves no gap. render() never
// locks, allocates, frees or touches the disk: a cue is swapped in with one atomic store, and the old cue (and its
// track, if nothing else holds it) is freed on the control thread only after Mixer::waitForPull() says no pull is
// still reading it.
//
//   PlayerSource player(mixer);  mixer.addSource(&player);
//   player.play(track, frame);   ...  player.status();  ...  player.stop();
//   mixer.removeSource(&player); // before the player is destroyed
#pragma once

#include "pump/mixer.h"

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <semaphore>
#include <string>
#include <vector>

namespace deluge::engine::pump {

// A decoded file: interleaved stereo int32 at 44.1 kHz. Immutable once shared.
struct Track {
	std::string path;
	std::vector<int32_t> samples; // interleaved stereo at kSampleRate
	uint32_t sourceRate = 0;      // the file's own rate and frames (an Audition's range is in them)
	uint64_t sourceFrames = 0;
	size_t frames() const { return samples.size() / 2; }
};

class PlayerSource : public Source {
public:
	static constexpr uint64_t kToEnd = UINT64_MAX;

	explicit PlayerSource(Mixer& mixer) : mixer_(mixer) {}
	~PlayerSource() override;
	PlayerSource(const PlayerSource&) = delete;
	PlayerSource& operator=(const PlayerSource&) = delete;

	// Control thread. Plays `track` from `frame` (past the end: it has ended at once) for at most `frames` frames,
	// replacing whatever plays. When `frames` cuts the track short, the last `fadeFrames` of it fade out (an
	// audition's end, without a click).
	void play(std::shared_ptr<const Track> track, uint64_t frame, uint64_t frames = kToEnd, uint32_t fadeFrames = 0);
	// Control thread. The playing track from `frame`; false when nothing is cued.
	bool seek(uint64_t frame);
	// Control thread. Silence from the next block; the track is released.
	void stop();

	// Before the player is added to the mixer: the audio thread releases `tick` every `everyFrames` frames it plays
	// of a cue, and once when a cue reaches its end. A thread that reports the position waits on it rather than on a
	// timer, so it follows the audio clock (a low-priority thread's timer wakes late; a release wakes it at once).
	// release() is an atomic and a wake, no lock: safe on the audio thread. Null: no ticks.
	void setTick(std::counting_semaphore<>* tick, uint32_t everyFrames) {
		tick_ = tick;
		tickFrames_ = everyFrames > 0 ? everyFrames : 1;
	}

	struct Status {
		std::shared_ptr<const Track> track; // null: nothing cued
		uint64_t frame = 0;                 // the next frame the audio thread plays (the cue's start until it has run)
		bool ended = false;                 // it has played to its end (or to `frames`)
	};
	// Control thread.
	Status status() const;

	// Audio thread.
	void render(int32_t* out, size_t frames) override;

private:
	struct Cue {
		std::shared_ptr<const Track> track;
		uint64_t start = 0;
		uint64_t end = 0;      // one past the last frame it plays, at most track->frames()
		uint64_t fadeFrom = 0; // fade-out from here to `end`; == end: none
		uint16_t serial = 0;
	};
	// Swaps the cue the audio thread reads, then frees the old one once no pull can still be reading it.
	void swap(std::unique_ptr<Cue> next);

	static constexpr unsigned kFrameBits = 48;
	static constexpr uint64_t kFrameMask = (uint64_t{1} << kFrameBits) - 1;

	Mixer& mixer_;
	std::unique_ptr<Cue> current_; // control thread's own copy of what cue_ points at
	std::atomic<Cue*> cue_{nullptr};
	uint16_t nextSerial_ = 1;
	// Audio thread only.
	uint16_t appliedSerial_ = 0;
	uint64_t pos_ = 0;
	uint64_t sinceTick_ = 0;
	bool endTicked_ = false;
	std::counting_semaphore<>* tick_ = nullptr;
	uint32_t tickFrames_ = 4410;
	// The audio thread's position for the control thread: the cue's serial in the top 16 bits, the frame below, one
	// atomic word so the two never tear.
	std::atomic<uint64_t> progress_{0};
};

} // namespace deluge::engine::pump
