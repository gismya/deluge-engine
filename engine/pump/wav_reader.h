// Reads a WAV file into the mixer's format (E16, spec §6.5): interleaved stereo int32 at 44.1 kHz. Portable C++.
//
// A Render (24-bit stereo 44.1 kHz, core::WavWriter24) converts exactly: each sample << 8, so a null-backend capture
// of it is bit for bit the file. Card samples come in any of the shapes the Deluge reads: 8/16/24/32-bit PCM,
// 32/64-bit float, WAVE_FORMAT_EXTENSIBLE, mono (both sides get it) or more channels (the first two), any rate
// (resampled linearly to 44.1 kHz, which is enough for an audition).
#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace deluge::engine::pump {

struct WavAudio {
	std::vector<int32_t> samples; // interleaved stereo, 44.1 kHz
	uint32_t sourceRate = 0;      // the file's own rate
	uint16_t sourceChannels = 0;
	uint16_t sourceBits = 0;
	uint64_t sourceFrames = 0;    // the file's own frames

	size_t frames() const { return samples.size() / 2; }
};

// False with `err` set when the file can't be read or isn't a WAV this reads. A data chunk cut short (a file still
// being written) gives the whole frames there are. `cancel`, when given and set, ends the read early (false, "cancelled"):
// a shutdown doesn't wait for a 20-minute Render to load.
bool readWavFile(const std::string& path, WavAudio* out, std::string* err, const std::atomic<bool>* cancel = nullptr);

// The same from bytes in memory (tests).
bool decodeWav(const uint8_t* bytes, size_t size, WavAudio* out, std::string* err);

} // namespace deluge::engine::pump
