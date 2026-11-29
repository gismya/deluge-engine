// 44.1 kHz stereo 24-bit PCM WAV writer (E4, spec §3.9 & §6.2).
// Pure C++ header: includes no firmware or protobuf headers.
#pragma once

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <string>

namespace deluge::engine::core {

// Converts signed 32-bit interleaved stereo PCM (from the Deluge's SSI TX ring) to a 24-bit signed little-endian
// stereo WAV file. Takes the top 24 bits of each 32-bit sample (matching the Deluge DAC word).
bool writeWav24(const std::string& path, const int32_t* interleavedStereo, size_t numFrames,
                uint32_t sampleRate = 44100, std::string* errorOut = nullptr);

// The same format written as it comes (E14: a Piece of up to 20 minutes): open(), append() any number of times, then
// finish(), which writes the sizes into the header. Bytes are identical to writeWav24() of the same frames.
class WavWriter24 {
public:
	WavWriter24() = default;
	~WavWriter24();
	WavWriter24(const WavWriter24&) = delete;
	WavWriter24& operator=(const WavWriter24&) = delete;

	bool open(const std::string& path, uint32_t sampleRate = 44100, std::string* errorOut = nullptr);
	bool append(const int32_t* interleavedStereo, size_t numFrames, std::string* errorOut = nullptr);
	bool finish(std::string* errorOut = nullptr);
	uint64_t frames() const { return frames_; }

private:
	FILE* file_ = nullptr;
	std::string path_;
	uint32_t sampleRate_ = 44100;
	uint64_t frames_ = 0;
};

} // namespace deluge::engine::core
