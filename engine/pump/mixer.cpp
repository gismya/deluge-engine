#include "pump/mixer.h"

#include <algorithm>
#include <cassert>
#include <chrono>
#include <cstring>
#include <limits>
#include <thread>

namespace deluge::engine::pump {

Mixer::Mixer() {
	for (auto& slot : slots_) {
		slot.store(nullptr, std::memory_order_relaxed);
	}
}

bool Mixer::addSource(Source* source) {
	if (source == nullptr) {
		return false;
	}
	for (auto& slot : slots_) {
		if (slot.load() == source) {
			return false;
		}
	}
	for (auto& slot : slots_) {
		Source* expected = nullptr;
		if (slot.compare_exchange_strong(expected, source)) {
			return true;
		}
	}
	return false;
}

void Mixer::removeSource(Source* source) {
	bool found = false;
	for (auto& slot : slots_) {
		Source* expected = source;
		if (slot.compare_exchange_strong(expected, nullptr)) {
			found = true;
		}
	}
	if (!found) {
		return;
	}
	// A pull that started before the slot was cleared may still be inside source->render(). Every pull that starts
	// after this point sees the empty slot (seq_cst on both sides), so waiting for the epoch to move is enough.
	waitForPull();
}

void Mixer::waitForPull() const {
	const uint64_t epoch = pullEpoch_.load();
	if ((epoch & 1u) == 0) {
		return;
	}
	while (pullEpoch_.load() == epoch) {
		std::this_thread::sleep_for(std::chrono::microseconds(200));
	}
}

void Mixer::pull(int32_t* out, size_t frames) {
	[[maybe_unused]] const uint64_t before = pullEpoch_.fetch_add(1); // odd: in a pull
	assert((before & 1u) == 0 && "two backends pull one Mixer at once; stop the old output first");
	size_t done = 0;
	while (done < frames) {
		const size_t n = std::min(frames - done, kBlockFrames);
		const size_t samples = n * kChannels;
		int32_t* dst = out + done * kChannels;
		Source* active[kMaxSources];
		size_t count = 0;
		for (auto& slot : slots_) {
			if (Source* s = slot.load()) {
				active[count++] = s;
			}
		}
		if (count == 0) {
			std::memset(dst, 0, samples * sizeof(int32_t));
		}
		else if (count == 1) {
			active[0]->render(dst, n); // one source: its frames, untouched
		}
		else {
			std::fill(sum_, sum_ + samples, 0);
			for (size_t i = 0; i < count; ++i) {
				active[i]->render(scratch_, n);
				for (size_t k = 0; k < samples; ++k) {
					sum_[k] += scratch_[k];
				}
			}
			for (size_t k = 0; k < samples; ++k) {
				dst[k] = static_cast<int32_t>(std::clamp<int64_t>(sum_[k], std::numeric_limits<int32_t>::min(),
				                                                  std::numeric_limits<int32_t>::max()));
			}
		}
		done += n;
	}
	framesPulled_.fetch_add(frames, std::memory_order_acq_rel);
	pullEpoch_.fetch_add(1); // even: out of the pull
	if (std::counting_semaphore<>* signal = pullSignal_.load(std::memory_order_acquire)) {
		signal->release();
	}
}

} // namespace deluge::engine::pump
