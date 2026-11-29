// A 24-bit stereo WAV written as frames arrive (E21): the null backend's file capture. Portable C++.
#pragma once

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

namespace deluge::engine::pump {

class WavCapture {
public:
	WavCapture() = default;
	WavCapture(const WavCapture&) = delete;
	WavCapture& operator=(const WavCapture&) = delete;
	~WavCapture();

	bool open(const std::string& path, uint32_t sampleRate, std::string* err);
	// Writes the top 24 bits of each sample, as core::writeWav24 does for a render.
	bool append(const int32_t* interleavedStereo, size_t frames, std::string* err);
	// Writes the header's sizes and closes. Called by the destructor too.
	bool close(std::string* err);

	uint64_t frames() const { return frames_; }

private:
	std::FILE* file_ = nullptr;
	std::string path_;
	uint64_t frames_ = 0;
	std::vector<uint8_t> bytes_; // append()'s conversion buffer, grown once to the period size
};

} // namespace deluge::engine::pump
