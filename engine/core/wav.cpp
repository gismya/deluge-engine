#include "core/wav.h"

#include <cerrno>
#include <cstdio>
#include <algorithm>
#include <cstring>
#include <limits>
#include <vector>

namespace deluge::engine::core {

namespace {

void writeU16LE(uint8_t* dst, uint16_t v) {
	dst[0] = static_cast<uint8_t>(v & 0xFFu);
	dst[1] = static_cast<uint8_t>((v >> 8) & 0xFFu);
}

void writeU32LE(uint8_t* dst, uint32_t v) {
	dst[0] = static_cast<uint8_t>(v & 0xFFu);
	dst[1] = static_cast<uint8_t>((v >> 8) & 0xFFu);
	dst[2] = static_cast<uint8_t>((v >> 16) & 0xFFu);
	dst[3] = static_cast<uint8_t>((v >> 24) & 0xFFu);
}

bool setError(std::string* errorOut, const std::string& msg) {
	if (errorOut != nullptr) {
		*errorOut = msg;
	}
	return false;
}

void wavHeader24(uint8_t (&header)[44], uint32_t sampleRate, uint32_t dataBytes) {
	constexpr uint16_t kChannels = 2;
	constexpr uint16_t kBlockAlign = kChannels * 3;
	std::memcpy(header + 0, "RIFF", 4);
	writeU32LE(header + 4, 36u + dataBytes);
	std::memcpy(header + 8, "WAVEfmt ", 8);
	writeU32LE(header + 16, 16u);
	writeU16LE(header + 20, 1u);
	writeU16LE(header + 22, kChannels);
	writeU32LE(header + 24, sampleRate);
	writeU32LE(header + 28, sampleRate * kBlockAlign);
	writeU16LE(header + 32, kBlockAlign);
	writeU16LE(header + 34, 24u);
	std::memcpy(header + 36, "data", 4);
	writeU32LE(header + 40, dataBytes);
}

} // namespace

WavWriter24::~WavWriter24() {
	if (file_ != nullptr) {
		std::fclose(file_);
	}
}

bool WavWriter24::open(const std::string& path, uint32_t sampleRate, std::string* errorOut) {
	if (file_ != nullptr) {
		return setError(errorOut, "WAV writer already open");
	}
	if (sampleRate == 0) {
		return setError(errorOut, "sampleRate must be non-zero");
	}
	file_ = std::fopen(path.c_str(), "wb");
	if (file_ == nullptr) {
		return setError(errorOut, "failed to open " + path + ": " + std::strerror(errno));
	}
	path_ = path;
	sampleRate_ = sampleRate;
	frames_ = 0;
	uint8_t header[44];
	wavHeader24(header, sampleRate_, 0);
	if (std::fwrite(header, 1, sizeof(header), file_) != sizeof(header)) {
		return setError(errorOut, "failed to write WAV header to " + path + ": " + std::strerror(errno));
	}
	return true;
}

bool WavWriter24::append(const int32_t* interleavedStereo, size_t numFrames, std::string* errorOut) {
	if (file_ == nullptr) {
		return setError(errorOut, "WAV writer not open");
	}
	if ((frames_ + numFrames) * 6u > std::numeric_limits<uint32_t>::max() - 36u) {
		return setError(errorOut, "WAV payload exceeds 4 GiB RIFF limit");
	}
	constexpr size_t kChunkFrames = 4096;
	uint8_t chunk[kChunkFrames * 6];
	size_t done = 0;
	while (done < numFrames) {
		const size_t batch = std::min(kChunkFrames, numFrames - done);
		uint8_t* dst = chunk;
		const int32_t* src = interleavedStereo + done * 2;
		for (size_t i = 0; i < batch * 2; ++i) {
			const uint32_t u = static_cast<uint32_t>(src[i]) >> 8; // the top 24 bits, as writeWav24()
			dst[0] = static_cast<uint8_t>(u & 0xFFu);
			dst[1] = static_cast<uint8_t>((u >> 8) & 0xFFu);
			dst[2] = static_cast<uint8_t>((u >> 16) & 0xFFu);
			dst += 3;
		}
		if (std::fwrite(chunk, 1, batch * 6, file_) != batch * 6) {
			return setError(errorOut, "failed to write WAV samples to " + path_ + ": " + std::strerror(errno));
		}
		done += batch;
	}
	frames_ += numFrames;
	return true;
}

bool WavWriter24::finish(std::string* errorOut) {
	if (file_ == nullptr) {
		return setError(errorOut, "WAV writer not open");
	}
	uint8_t header[44];
	wavHeader24(header, sampleRate_, static_cast<uint32_t>(frames_ * 6u));
	const bool ok = std::fseek(file_, 0, SEEK_SET) == 0 && std::fwrite(header, 1, sizeof(header), file_) == sizeof(header);
	const int err = errno;
	const bool closed = std::fclose(file_) == 0;
	file_ = nullptr;
	if (!ok || !closed) {
		return setError(errorOut, "failed to finish " + path_ + ": " + std::strerror(err));
	}
	return true;
}

bool writeWav24(const std::string& path, const int32_t* interleavedStereo, size_t numFrames, uint32_t sampleRate,
                std::string* errorOut) {
	if (sampleRate == 0) {
		return setError(errorOut, "sampleRate must be non-zero");
	}
	if (numFrames > 0 && interleavedStereo == nullptr) {
		return setError(errorOut, "null audio buffer for non-zero frame count");
	}
	constexpr uint16_t kChannels = 2;
	constexpr uint16_t kBitsPerSample = 24;
	constexpr uint16_t kBytesPerSample = kBitsPerSample / 8;
	constexpr uint16_t kBlockAlign = kChannels * kBytesPerSample; // 6 bytes per stereo frame

	const uint64_t dataBytes64 = static_cast<uint64_t>(numFrames) * kBlockAlign;
	if (dataBytes64 > std::numeric_limits<uint32_t>::max() - 36u) {
		return setError(errorOut, "WAV payload exceeds 4 GiB RIFF limit");
	}
	const uint32_t dataBytes = static_cast<uint32_t>(dataBytes64);
	const uint32_t byteRate = sampleRate * kBlockAlign;

	uint8_t header[44];
	std::memcpy(header + 0, "RIFF", 4);
	writeU32LE(header + 4, 36u + dataBytes);
	std::memcpy(header + 8, "WAVEfmt ", 8);
	writeU32LE(header + 16, 16u); // PCM fmt chunk size
	writeU16LE(header + 20, 1u);  // AudioFormat = PCM
	writeU16LE(header + 22, kChannels);
	writeU32LE(header + 24, sampleRate);
	writeU32LE(header + 28, byteRate);
	writeU16LE(header + 32, kBlockAlign);
	writeU16LE(header + 34, kBitsPerSample);
	std::memcpy(header + 36, "data", 4);
	writeU32LE(header + 40, dataBytes);

	FILE* f = std::fopen(path.c_str(), "wb");
	if (f == nullptr) {
		return setError(errorOut, "failed to open " + path + ": " + std::strerror(errno));
	}

	if (std::fwrite(header, 1, sizeof(header), f) != sizeof(header)) {
		const int err = errno;
		std::fclose(f);
		return setError(errorOut, "failed to write WAV header to " + path + ": " + std::strerror(err));
	}

	// Stream out in 4096-frame (24 KiB) chunks to keep memory overhead minimal for long renders.
	constexpr size_t kChunkFrames = 4096;
	std::vector<uint8_t> chunk(kChunkFrames * kBlockAlign);
	size_t writtenFrames = 0;
	while (writtenFrames < numFrames) {
		const size_t batch = std::min(kChunkFrames, numFrames - writtenFrames);
		uint8_t* dst = chunk.data();
		const int32_t* src = interleavedStereo + writtenFrames * kChannels;
		for (size_t i = 0; i < batch * kChannels; ++i) {
			// Deluge's SSI TX ring holds full-scale signed 32-bit PCM (already dithered in AudioEngine).
			// The top 24 bits match the 24-bit DAC sample word.
			const uint32_t u = static_cast<uint32_t>(src[i]) >> 8;
			dst[0] = static_cast<uint8_t>(u & 0xFFu);
			dst[1] = static_cast<uint8_t>((u >> 8) & 0xFFu);
			dst[2] = static_cast<uint8_t>((u >> 16) & 0xFFu);
			dst += 3;
		}
		const size_t bytesToWrite = batch * kBlockAlign;
		if (std::fwrite(chunk.data(), 1, bytesToWrite, f) != bytesToWrite) {
			const int err = errno;
			std::fclose(f);
			return setError(errorOut, "failed to write WAV samples to " + path + ": " + std::strerror(err));
		}
		writtenFrames += batch;
	}

	if (std::fclose(f) != 0) {
		return setError(errorOut, "failed to close " + path + ": " + std::strerror(errno));
	}
	return true;
}

} // namespace deluge::engine::core
