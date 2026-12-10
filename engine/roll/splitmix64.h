// The Roll number's generator (E49, spec-v2 §8.6): SplitMix64, written here so a Roll number draws the same values on
// every library and machine (std:: distributions differ between libraries). Never call the Roll number a Seed.
#pragma once

#include <cstdint>

namespace deluge::engine::roll {

class SplitMix64 {
public:
	explicit SplitMix64(uint64_t state) : state_(state) {}

	uint64_t next() {
		uint64_t z = (state_ += 0x9E3779B97F4A7C15ull);
		z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
		z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
		return z ^ (z >> 31);
	}

	// A whole number in [0, n), n > 0. A plain modulo: its bias is below 2^-40 for the small n a draw uses, and it is
	// the same everywhere.
	uint64_t below(uint64_t n) { return next() % n; }

private:
	uint64_t state_;
};

} // namespace deluge::engine::roll
