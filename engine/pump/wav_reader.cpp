#include "pump/wav_reader.h"

#include "pump/mixer.h"

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <limits>

namespace deluge::engine::pump {

namespace {

constexpr uint16_t kFormatPcm = 1;
constexpr uint16_t kFormatFloat = 3;
constexpr uint16_t kFormatExtensible = 0xFFFE;
// Two hours at 44.1 kHz: past this a file is surely not a Render or a sample (8 bytes a frame in memory).
constexpr uint64_t kMaxFrames = uint64_t{44100} * 60 * 120;

uint16_t le16(const uint8_t* p) {
	return static_cast<uint16_t>(p[0] | (p[1] << 8));
}
uint32_t le32(const uint8_t* p) {
	return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) | (static_cast<uint32_t>(p[2]) << 16)
	       | (static_cast<uint32_t>(p[3]) << 24);
}

int32_t floatToInt32(double x) {
	const double v = x * 2147483648.0;
	if (!(v > -2147483648.0)) { // also NaN
		return std::numeric_limits<int32_t>::min();
	}
	if (v >= 2147483647.0) {
		return std::numeric_limits<int32_t>::max();
	}
	return static_cast<int32_t>(v);
}

// One sample at `p` in the file's format, as the mixer's int32 (the DAC word in the top bits).
int32_t sampleAt(const uint8_t* p, uint16_t format, uint16_t bits) {
	if (format == kFormatFloat) {
		if (bits == 32) {
			float f;
			std::memcpy(&f, p, 4);
			return floatToInt32(f);
		}
		double d;
		std::memcpy(&d, p, 8);
		return floatToInt32(d);
	}
	switch (bits) {
	case 8:
		return static_cast<int32_t>(static_cast<uint32_t>(p[0] ^ 0x80u) << 24); // 8-bit WAV is unsigned
	case 16:
		return static_cast<int32_t>(static_cast<uint32_t>(le16(p)) << 16);
	case 24:
		return static_cast<int32_t>((static_cast<uint32_t>(p[0]) << 8) | (static_cast<uint32_t>(p[1]) << 16)
		                            | (static_cast<uint32_t>(p[2]) << 24));
	default: // 32
		return static_cast<int32_t>(le32(p));
	}
}

} // namespace

bool decodeWav(const uint8_t* bytes, size_t size, WavAudio* out, std::string* err) {
	auto fail = [&](const std::string& why) {
		if (err != nullptr) {
			*err = why;
		}
		return false;
	};
	if (size < 12 || std::memcmp(bytes, "RIFF", 4) != 0 || std::memcmp(bytes + 8, "WAVE", 4) != 0) {
		return fail("not a WAV file (no RIFF/WAVE header)");
	}
	bool haveFmt = false;
	uint16_t format = 0;
	uint16_t channels = 0;
	uint32_t rate = 0;
	uint16_t bits = 0;
	const uint8_t* data = nullptr;
	size_t dataSize = 0;
	size_t at = 12;
	while (at + 8 <= size) {
		const uint8_t* chunk = bytes + at;
		const uint32_t chunkSize = le32(chunk + 4);
		const size_t body = at + 8;
		const size_t avail = size - body;
		if (std::memcmp(chunk, "fmt ", 4) == 0) {
			if (chunkSize < 16 || avail < 16) {
				return fail("the WAV's fmt chunk is too short");
			}
			format = le16(bytes + body);
			channels = le16(bytes + body + 2);
			rate = le32(bytes + body + 4);
			bits = le16(bytes + body + 14);
			if (format == kFormatExtensible) {
				if (chunkSize < 40 || avail < 40) {
					return fail("the WAV's extensible fmt chunk is too short");
				}
				format = le16(bytes + body + 24); // the subformat GUID starts with the plain format code
			}
			haveFmt = true;
		}
		else if (std::memcmp(chunk, "data", 4) == 0) {
			data = bytes + body;
			dataSize = std::min<size_t>(chunkSize, avail); // cut short, or a streaming writer's 0xFFFFFFFF
			break;
		}
		at = body + chunkSize + (chunkSize & 1u); // chunks are padded to even sizes
	}
	if (!haveFmt) {
		return fail("the WAV has no fmt chunk");
	}
	if (data == nullptr) {
		return fail("the WAV has no data chunk");
	}
	const bool pcm = format == kFormatPcm && (bits == 8 || bits == 16 || bits == 24 || bits == 32);
	const bool flt = format == kFormatFloat && (bits == 32 || bits == 64);
	if (!pcm && !flt) {
		return fail("unsupported WAV format " + std::to_string(format) + " with " + std::to_string(bits)
		            + "-bit samples (PCM 8/16/24/32 or float 32/64 play)");
	}
	if (channels == 0 || rate == 0) {
		return fail("the WAV has no channels or no sample rate");
	}
	const size_t sampleBytes = bits / 8u;
	const size_t frameBytes = sampleBytes * channels;
	const uint64_t srcFrames = dataSize / frameBytes;
	const uint64_t outFrames
	    = rate == kSampleRate ? srcFrames : (srcFrames * kSampleRate + rate - 1) / rate; // ceil: covers the last frame
	if (outFrames > kMaxFrames) {
		return fail("the WAV is longer than two hours");
	}

	out->sourceRate = rate;
	out->sourceFrames = srcFrames;
	out->sourceChannels = channels;
	out->sourceBits = bits;
	out->samples.assign(static_cast<size_t>(outFrames) * kChannels, 0);
	auto frameAt = [&](uint64_t n, int32_t* l, int32_t* r) {
		const uint8_t* p = data + n * frameBytes;
		*l = sampleAt(p, format, bits);
		*r = channels > 1 ? sampleAt(p + sampleBytes, format, bits) : *l;
	};
	if (rate == kSampleRate) {
		for (uint64_t n = 0; n < srcFrames; ++n) {
			frameAt(n, &out->samples[n * 2], &out->samples[n * 2 + 1]);
		}
		return true;
	}
	// Linear interpolation: enough for an audition (a Render is always 44.1 kHz).
	for (uint64_t n = 0; n < outFrames; ++n) {
		const uint64_t num = n * rate; // the source position is num / kSampleRate
		const uint64_t i = num / kSampleRate;
		const int64_t frac = static_cast<int64_t>(num % kSampleRate);
		int32_t l0, r0, l1, r1;
		frameAt(std::min(i, srcFrames - 1), &l0, &r0);
		frameAt(std::min(i + 1, srcFrames - 1), &l1, &r1);
		out->samples[n * 2] = static_cast<int32_t>(l0 + (static_cast<int64_t>(l1) - l0) * frac / kSampleRate);
		out->samples[n * 2 + 1] = static_cast<int32_t>(r0 + (static_cast<int64_t>(r1) - r0) * frac / kSampleRate);
	}
	return true;
}

bool readWavFile(const std::string& path, WavAudio* out, std::string* err, const std::atomic<bool>* cancel) {
	std::FILE* f = std::fopen(path.c_str(), "rb");
	if (f == nullptr) {
		if (err != nullptr) {
			*err = "cannot open " + path + ": " + std::strerror(errno);
		}
		return false;
	}
	std::vector<uint8_t> bytes;
	if (std::fseek(f, 0, SEEK_END) == 0) {
		const long size = std::ftell(f);
		if (size > 0) {
			bytes.reserve(static_cast<size_t>(size));
		}
		std::rewind(f);
	}
	uint8_t chunk[1 << 16];
	size_t n;
	const auto cancelled = [cancel] { return cancel != nullptr && cancel->load(std::memory_order_relaxed); };
	while (!cancelled() && (n = std::fread(chunk, 1, sizeof chunk, f)) > 0) {
		bytes.insert(bytes.end(), chunk, chunk + n);
	}
	const bool readError = std::ferror(f) != 0;
	std::fclose(f);
	if (cancelled()) {
		if (err != nullptr) {
			*err = "cancelled";
		}
		return false;
	}
	if (readError) {
		if (err != nullptr) {
			*err = "cannot read " + path;
		}
		return false;
	}
	if (!decodeWav(bytes.data(), bytes.size(), out, err)) {
		if (err != nullptr) {
			*err = path + ": " + *err;
		}
		return false;
	}
	return true;
}

} // namespace deluge::engine::pump
