#include "pump/wav_capture.h"

#include <cerrno>
#include <cstring>
#include <limits>
#include <vector>

namespace deluge::engine::pump {

namespace {

constexpr uint16_t kWavChannels = 2;
constexpr uint16_t kBytesPerSample = 3;
constexpr uint16_t kBlockAlign = kWavChannels * kBytesPerSample;
constexpr uint64_t kMaxDataBytes = std::numeric_limits<uint32_t>::max() - 36u;

void putU16(uint8_t* p, uint16_t v) {
	p[0] = static_cast<uint8_t>(v);
	p[1] = static_cast<uint8_t>(v >> 8);
}

void putU32(uint8_t* p, uint32_t v) {
	for (int i = 0; i < 4; ++i) {
		p[i] = static_cast<uint8_t>(v >> (8 * i));
	}
}

void header(uint8_t* h, uint32_t sampleRate, uint32_t dataBytes) {
	std::memcpy(h, "RIFF", 4);
	putU32(h + 4, 36u + dataBytes);
	std::memcpy(h + 8, "WAVEfmt ", 8);
	putU32(h + 16, 16u);
	putU16(h + 20, 1u); // PCM
	putU16(h + 22, kWavChannels);
	putU32(h + 24, sampleRate);
	putU32(h + 28, sampleRate * kBlockAlign);
	putU16(h + 32, kBlockAlign);
	putU16(h + 34, kBytesPerSample * 8);
	std::memcpy(h + 36, "data", 4);
	putU32(h + 40, dataBytes);
}

bool fail(std::string* err, const std::string& msg) {
	if (err != nullptr) {
		*err = msg;
	}
	return false;
}

} // namespace

WavCapture::~WavCapture() {
	close(nullptr);
}

bool WavCapture::open(const std::string& path, uint32_t sampleRate, std::string* err) {
	close(nullptr);
	path_ = path;
	frames_ = 0;
	file_ = std::fopen(path.c_str(), "wb");
	if (file_ == nullptr) {
		return fail(err, "can't write " + path + ": " + std::strerror(errno));
	}
	uint8_t h[44];
	header(h, sampleRate, 0);
	if (std::fwrite(h, 1, sizeof h, file_) != sizeof h) {
		return fail(err, "can't write " + path + ": " + std::strerror(errno));
	}
	return true;
}

bool WavCapture::append(const int32_t* interleavedStereo, size_t frames, std::string* err) {
	if (file_ == nullptr) {
		return fail(err, "capture is not open");
	}
	if ((frames_ + frames) * kBlockAlign > kMaxDataBytes) {
		return fail(err, path_ + ": capture passed the WAV's 4 GiB limit");
	}
	if (bytes_.size() < frames * kBlockAlign) {
		bytes_.resize(frames * kBlockAlign);
	}
	uint8_t* bytes = bytes_.data();
	for (size_t i = 0; i < frames * kWavChannels; ++i) {
		const uint32_t word = static_cast<uint32_t>(interleavedStereo[i]) >> 8;
		bytes[i * 3 + 0] = static_cast<uint8_t>(word);
		bytes[i * 3 + 1] = static_cast<uint8_t>(word >> 8);
		bytes[i * 3 + 2] = static_cast<uint8_t>(word >> 16);
	}
	if (std::fwrite(bytes, 1, frames * kBlockAlign, file_) != frames * kBlockAlign) {
		return fail(err, "can't write " + path_ + ": " + std::strerror(errno));
	}
	frames_ += frames;
	return true;
}

bool WavCapture::close(std::string* err) {
	if (file_ == nullptr) {
		return true;
	}
	bool ok = true;
	uint8_t sizes[4];
	const uint32_t dataBytes = static_cast<uint32_t>(frames_ * kBlockAlign);
	putU32(sizes, 36u + dataBytes);
	ok = ok && std::fseek(file_, 4, SEEK_SET) == 0 && std::fwrite(sizes, 1, 4, file_) == 4;
	putU32(sizes, dataBytes);
	ok = ok && std::fseek(file_, 40, SEEK_SET) == 0 && std::fwrite(sizes, 1, 4, file_) == 4;
	ok = (std::fclose(file_) == 0) && ok;
	file_ = nullptr;
	return ok ? true : fail(err, "can't finish " + path_ + ": " + std::strerror(errno));
}

} // namespace deluge::engine::pump
