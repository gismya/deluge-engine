#include "pump/player.h"

#include <algorithm>
#include <cstring>

namespace deluge::engine::pump {

PlayerSource::~PlayerSource() {
	// The caller removed the player from the mixer first, so no pull reads cue_ now.
	cue_.store(nullptr);
}

void PlayerSource::play(std::shared_ptr<const Track> track, uint64_t frame, uint64_t frames, uint32_t fadeFrames) {
	if (!track) {
		stop();
		return;
	}
	auto cue = std::make_unique<Cue>();
	const uint64_t length = track->frames();
	cue->start = std::min(frame, length);
	cue->end = frames >= length - cue->start ? length : cue->start + frames;
	cue->fadeFrom = cue->end;
	if (cue->end < length && fadeFrames > 0) {
		cue->fadeFrom = cue->end - std::min<uint64_t>(fadeFrames, cue->end - cue->start);
	}
	cue->track = std::move(track);
	if (++nextSerial_ == 0) {
		nextSerial_ = 1; // 0 is "nothing applied yet"
	}
	cue->serial = nextSerial_;
	swap(std::move(cue));
}

bool PlayerSource::seek(uint64_t frame) {
	if (!current_) {
		return false;
	}
	play(current_->track, frame);
	return true;
}

void PlayerSource::stop() {
	swap(nullptr);
}

void PlayerSource::swap(std::unique_ptr<Cue> next) {
	cue_.store(next.get()); // seq_cst: a pull that starts after this sees it (the pull bumps its epoch seq_cst first)
	mixer_.waitForPull();   // ...and one that started before has finished with the old cue
	current_ = std::move(next); // frees the old cue, and its track if nothing else holds it, here on this thread
}

PlayerSource::Status PlayerSource::status() const {
	Status st;
	if (!current_) {
		return st;
	}
	st.track = current_->track;
	const uint64_t p = progress_.load(std::memory_order_acquire);
	st.frame = (p >> kFrameBits) == current_->serial ? (p & kFrameMask) : current_->start;
	st.ended = st.frame >= current_->end;
	return st;
}

void PlayerSource::render(int32_t* out, size_t frames) {
	const Cue* c = cue_.load(); // seq_cst, the other side of swap()'s store
	if (c == nullptr) {
		std::memset(out, 0, frames * kChannels * sizeof(int32_t));
		return;
	}
	if (c->serial != appliedSerial_) {
		appliedSerial_ = c->serial;
		pos_ = c->start;
		sinceTick_ = 0;
		endTicked_ = false;
	}
	const size_t n = pos_ < c->end ? static_cast<size_t>(std::min<uint64_t>(frames, c->end - pos_)) : 0;
	const int32_t* src = n > 0 ? c->track->samples.data() + pos_ * kChannels : nullptr;
	if (n == 0) {
		// nothing left of the cue (or an empty file)
	}
	else if (pos_ + n <= c->fadeFrom) {
		std::memcpy(out, src, n * kChannels * sizeof(int32_t));
	}
	else {
		const int64_t span = static_cast<int64_t>(c->end - c->fadeFrom) + 1;
		for (size_t i = 0; i < n; ++i) {
			const uint64_t at = pos_ + i;
			const int64_t gain = at < c->fadeFrom ? span : static_cast<int64_t>(c->end - at);
			out[i * 2] = static_cast<int32_t>(src[i * 2] * gain / span);
			out[i * 2 + 1] = static_cast<int32_t>(src[i * 2 + 1] * gain / span);
		}
	}
	std::memset(out + n * kChannels, 0, (frames - n) * kChannels * sizeof(int32_t));
	pos_ += n;
	progress_.store((static_cast<uint64_t>(c->serial) << kFrameBits) | (pos_ & kFrameMask), std::memory_order_release);
	if (tick_ != nullptr) {
		bool fire = false;
		sinceTick_ += n;
		if (sinceTick_ >= tickFrames_) {
			sinceTick_ %= tickFrames_;
			fire = true;
		}
		if (pos_ >= c->end && !endTicked_) {
			endTicked_ = true;
			fire = true;
		}
		if (fire) {
			tick_->release(); // after the progress store: the woken thread reads this block's position
		}
	}
}

} // namespace deluge::engine::pump
