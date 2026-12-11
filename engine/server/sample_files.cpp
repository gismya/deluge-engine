// The card folder's samples for the editor (E53). See sample_files.h.
#include "server/sample_files.h"

#include "server/card_folder.h"
#include "server/utf8_text.h"

#include <algorithm>
#include <array>
#include <cctype>
#include <cerrno>
#include <climits>
#include <cstdint>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <memory>
#include <sys/stat.h>
#include <unistd.h>

namespace deluge::engine::server::sample_files {

namespace {

bool endsWithFolded(const std::string& folded, std::string_view ext) {
	return folded.size() > ext.size() && folded.compare(folded.size() - ext.size(), ext.size(), ext) == 0;
}

// Whether a file of this name shows in a listing of a folder under `top` (SAMPLES or DX7, folded).
bool listed(const std::string& top, const std::string& name) {
	const std::string folded = card_folder::foldCase(name);
	if (top == "DX7") {
		return endsWithFolded(folded, ".SYX");
	}
	return endsWithFolded(folded, ".WAV") || endsWithFolded(folded, ".AIF") || endsWithFolded(folded, ".AIFF");
}

// Whether `ext` (".wav" ...) is one a listing of SAMPLES shows.
bool isSampleName(std::string_view ext) {
	return listed("SAMPLES", "x" + std::string(ext));
}

struct DirCloser {
	void operator()(DIR* d) const { closedir(d); }
};

// The regular files and folders right inside `dir` (no symlinks, nothing starting with a dot, names in UTF-8).
template <typename OnEntry>
bool eachEntry(const std::string& dir, OnEntry onEntry) {
	std::unique_ptr<DIR, DirCloser> d(opendir(dir.c_str()));
	if (!d) {
		return false;
	}
	while (const dirent* e = readdir(d.get())) {
		const std::string name = e->d_name;
		if (name.empty() || name[0] == '.' || !utf8_text::isValid(name)) {
			continue; // a name that isn't UTF-8 can't go into a proto string, nor come back in a path
		}
		struct stat st {};
		if (lstat((dir + "/" + name).c_str(), &st) != 0) {
			continue;
		}
		if (S_ISDIR(st.st_mode) || S_ISREG(st.st_mode)) {
			onEntry(name, st);
		}
	}
	return true;
}

template <typename T>
void sortByFoldedName(std::vector<T>& items) {
	std::sort(items.begin(), items.end(), [](const T& a, const T& b) {
		const std::string fa = card_folder::foldCase(a.name);
		const std::string fb = card_folder::foldCase(b.name);
		return fa != fb ? fa < fb : a.name < b.name;
	});
}

// ---- WAV

uint16_t le16(const uint8_t* p) {
	return static_cast<uint16_t>(p[0] | (p[1] << 8));
}

uint32_t le32(const uint8_t* p) {
	return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) | (static_cast<uint32_t>(p[2]) << 16)
	       | (static_cast<uint32_t>(p[3]) << 24);
}

uint16_t be16(const uint8_t* p) {
	return static_cast<uint16_t>((p[0] << 8) | p[1]);
}

uint32_t be32(const uint8_t* p) {
	return (static_cast<uint32_t>(p[0]) << 24) | (static_cast<uint32_t>(p[1]) << 16) | (static_cast<uint32_t>(p[2]) << 8)
	       | static_cast<uint32_t>(p[3]);
}

// An AIFF COMM chunk's 80-bit IEEE extended sample rate in whole hertz, a fraction dropped (0 for a negative rate or
// one under 1 Hz or of 2^32 Hz and over).
uint32_t extendedRate(const uint8_t* p) {
	const int exponent = ((p[0] & 0x7F) << 8 | p[1]) - 16383;
	uint64_t mantissa = 0;
	for (int k = 0; k < 8; ++k) {
		mantissa = (mantissa << 8) | p[2 + k];
	}
	if ((p[0] & 0x80) != 0 || exponent < 0 || exponent > 31) {
		return 0;
	}
	return static_cast<uint32_t>(mantissa >> (63 - exponent));
}

// The firmware's default wavetable cycle (AudioFile::loadFile's waveTableCycleSize) and its length rule: a mono file
// with no clm chunk is a wavetable when its length is whole cycles of it.
constexpr uint32_t kWaveTableCycle = 2048;

struct WavFormat {
	bool isFloat = false;
	bool bigEndian = false; // AIFF
	bool clm = false;       // a Serum `clm ` chunk claims the file is a wavetable (`<!>`)
	uint32_t clmCycle = 0;  // the cycle length it gives (0: none readable, so the firmware's default)
	uint16_t channels = 0;
	uint32_t sampleRate = 0;
	uint16_t blockAlign = 0;
	uint16_t bits = 0;
	uint64_t dataOffset = 0;
	uint64_t frames = 0;
};

struct FileCloser {
	void operator()(FILE* f) const { std::fclose(f); }
};
using File = std::unique_ptr<FILE, FileCloser>;

// An AIFF's COMM and SSND chunks, as the Deluge reads them (AudioFile::loadFile): a COMM of 18 bytes (plain AIFF, not
// AIFF-C), PCM of 8 to 32 bits, big-endian, its 8 bits signed.
bool readAiffFormat(FILE* f, WavFormat* out, std::string* error) {
	bool haveComm = false;
	for (;;) {
		uint8_t chunk[8];
		if (std::fread(chunk, 1, 8, f) != 8) {
			*error = "an AIFF file with no data";
			return false;
		}
		const uint32_t size = be32(chunk + 4);
		if (std::memcmp(chunk, "COMM", 4) == 0) {
			uint8_t comm[18];
			if (size != 18 || std::fread(comm, 1, 18, f) != 18) {
				*error = "an AIFF format this doesn't read (AIFF-C, or a broken COMM chunk)";
				return false;
			}
			out->channels = be16(comm);
			out->bits = be16(comm + 6);
			out->sampleRate = extendedRate(comm + 8);
			out->bigEndian = true;
			// As AudioFile::loadFile: 1 or 2 channels, so the frame size (at most 8 bytes) fits blockAlign.
			if (out->channels != 1 && out->channels != 2) {
				*error = "an AIFF this doesn't read (the Deluge loads 1 or 2 channels)";
				return false;
			}
			if (!(out->bits == 8 || out->bits == 16 || out->bits == 24 || out->bits == 32)) {
				*error = "an AIFF format this doesn't read (PCM 8 to 32 bits)";
				return false;
			}
			const uint32_t frameBytes = uint32_t{out->channels} * (out->bits / 8u);
			out->blockAlign = static_cast<uint16_t>(frameBytes);
			haveComm = true;
		}
		else if (std::memcmp(chunk, "SSND", 4) == 0) {
			uint8_t head[8];
			if (!haveComm || size < 8 || std::fread(head, 1, 8, f) != 8) {
				*error = haveComm ? "an AIFF file with a broken SSND chunk" : "an AIFF file with its data before its format";
				return false;
			}
			const uint32_t offset = be32(head);
			if (offset > size - 8 || std::fseek(f, static_cast<long>(offset), SEEK_CUR) != 0) {
				*error = "an AIFF file with a broken SSND chunk";
				return false;
			}
			out->dataOffset = static_cast<uint64_t>(std::ftell(f));
			std::fseek(f, 0, SEEK_END);
			const uint64_t fileSize = static_cast<uint64_t>(std::ftell(f));
			if (out->dataOffset > fileSize) { // fseek goes past the end without complaint
				*error = "an AIFF file with a broken SSND chunk";
				return false;
			}
			const uint64_t available = fileSize - out->dataOffset;
			out->frames = std::min<uint64_t>(uint64_t{size} - 8 - offset, available) / out->blockAlign;
			return true;
		}
		else if (std::fseek(f, static_cast<long>(uint64_t{size} + (size & 1)), SEEK_CUR) != 0) {
			*error = "an AIFF file cut short";
			return false;
		}
	}
}

// A WAV's or an AIFF's format and where its frames start (E54 added AIFF and the clm chunk).
bool readWavFormat(FILE* f, WavFormat* out, std::string* error) {
	uint8_t head[12];
	if (std::fread(head, 1, 12, f) == 12 && std::memcmp(head, "FORM", 4) == 0) {
		if (std::memcmp(head + 8, "AIFF", 4) == 0) {
			return readAiffFormat(f, out, error);
		}
		*error = std::memcmp(head + 8, "AIFC", 4) == 0 ? "an AIFF-C file, which the Deluge doesn't load"
		                                               : "not a WAV or AIFF file";
		return false;
	}
	if (std::memcmp(head, "RIFF", 4) != 0 || std::memcmp(head + 8, "WAVE", 4) != 0) {
		*error = "not a WAV or AIFF file";
		return false;
	}
	bool haveFmt = false;
	for (;;) {
		uint8_t chunk[8];
		if (std::fread(chunk, 1, 8, f) != 8) {
			*error = "a WAV file with no data";
			return false;
		}
		const uint32_t size = le32(chunk + 4);
		if (std::memcmp(chunk, "fmt ", 4) == 0) {
			uint8_t fmt[40] = {};
			const size_t want = std::min<uint32_t>(size, sizeof fmt);
			if (size < 16 || std::fread(fmt, 1, want, f) != want) {
				*error = "a WAV file with a broken fmt chunk";
				return false;
			}
			uint16_t tag = le16(fmt);
			if (tag == 0xFFFE && size >= 26) {
				tag = le16(fmt + 24); // WAVE_FORMAT_EXTENSIBLE: the sub-format GUID's first two bytes
			}
			out->channels = le16(fmt + 2);
			out->sampleRate = le32(fmt + 4);
			out->blockAlign = le16(fmt + 12);
			out->bits = le16(fmt + 14);
			out->isFloat = tag == 3;
			const bool known = (tag == 1 && (out->bits == 8 || out->bits == 16 || out->bits == 24 || out->bits == 32))
			                   || (tag == 3 && (out->bits == 32 || out->bits == 64));
			if (!known || out->channels == 0 || out->blockAlign != out->channels * (out->bits / 8)) {
				*error = "a WAV format this doesn't read (PCM 8 to 32 bits or float 32 or 64 bits)";
				return false;
			}
			haveFmt = true;
			// uint64_t: a size of 0xFFFFFFFF plus its pad byte wraps to 0 in uint32_t.
			if (std::fseek(f, static_cast<long>(uint64_t{size} - want + (size & 1)), SEEK_CUR) != 0) {
				*error = "a WAV file cut short";
				return false;
			}
		}
		else if (std::memcmp(chunk, "clm ", 4) == 0) {
			// Serum's wavetable chunk, as AudioFile::loadFile reads it: `<!>` then four digits, the cycle length.
			uint8_t data[7] = {};
			const size_t want = std::min<uint32_t>(size, sizeof data);
			if (std::fread(data, 1, want, f) != want) {
				*error = "a WAV file cut short";
				return false;
			}
			if (want == sizeof data && std::memcmp(data, "<!>", 3) == 0) {
				out->clm = true;
				uint32_t number = 0; // memToUIntOrError: any other character than a digit gives none
				for (size_t k = 3; k < sizeof data && number != UINT32_MAX; ++k) {
					number = data[k] >= '0' && data[k] <= '9' ? number * 10 + (data[k] - '0') : UINT32_MAX;
				}
				out->clmCycle = number != UINT32_MAX && number >= 1 ? number : 0;
			}
			if (std::fseek(f, static_cast<long>(uint64_t{size} - want + (size & 1)), SEEK_CUR) != 0) {
				*error = "a WAV file cut short";
				return false;
			}
		}
		else if (std::memcmp(chunk, "data", 4) == 0) {
			if (!haveFmt) {
				*error = "a WAV file with its data before its format";
				return false;
			}
			out->dataOffset = static_cast<uint64_t>(std::ftell(f));
			// A data chunk cut short (or a streaming writer's 0xFFFFFFFF) holds the whole frames the file has.
			std::fseek(f, 0, SEEK_END);
			const uint64_t available = static_cast<uint64_t>(std::ftell(f)) - out->dataOffset;
			out->frames = std::min<uint64_t>(size, available) / out->blockAlign;
			return true;
		}
		else if (std::fseek(f, static_cast<long>(uint64_t{size} + (size & 1)), SEEK_CUR) != 0) {
			*error = "a WAV file cut short";
			return false;
		}
	}
}

float sampleAt(const uint8_t* p, const WavFormat& w) {
	if (w.isFloat) {
		float v;
		if (w.bits == 32) {
			std::memcpy(&v, p, 4);
		}
		else {
			double d;
			std::memcpy(&d, p, 8);
			v = static_cast<float>(d);
		}
		// A peak is -1 to 1 (spec-v2 §10.8): an over is full scale, a NaN silence.
		return std::isnan(v) ? 0.0f : std::clamp(v, -1.0f, 1.0f);
	}
	if (w.bigEndian) { // AIFF: big-endian, and its 8 bits signed
		switch (w.bits) {
		case 8:
			return static_cast<int8_t>(p[0]) / 128.0f;
		case 16:
			return static_cast<int16_t>(be16(p)) / 32768.0f;
		case 24: {
			const int32_t v = static_cast<int32_t>((static_cast<uint32_t>(p[0]) << 24)
			                                       | (static_cast<uint32_t>(p[1]) << 16) | (static_cast<uint32_t>(p[2]) << 8));
			return static_cast<float>(v) / 2147483648.0f;
		}
		default:
			return static_cast<float>(static_cast<int32_t>(be32(p))) / 2147483648.0f;
		}
	}
	switch (w.bits) {
	case 8:
		return (static_cast<int32_t>(p[0]) - 128) / 128.0f;
	case 16:
		return static_cast<int16_t>(le16(p)) / 32768.0f;
	case 24: {
		const int32_t v = static_cast<int32_t>((static_cast<uint32_t>(p[0]) << 8) | (static_cast<uint32_t>(p[1]) << 16)
		                                       | (static_cast<uint32_t>(p[2]) << 24));
		return static_cast<float>(v) / 2147483648.0f;
	}
	default:
		return static_cast<float>(static_cast<int32_t>(le32(p))) / 2147483648.0f;
	}
}

// A file's wavetable cycle as the Deluge would take it into a Wavetable oscillator (AudioFile::loadFile): mono WAVs
// only (an AIFF is a wavetable only when the user insists, a stereo file never); a clm chunk's length (the firmware's
// 2048 when it gives none readable), else 2048 for a length of whole 2048-frame cycles; 0 for a sample.
uint32_t cycleFramesOf(const WavFormat& w) {
	if (w.bigEndian || w.channels != 1) {
		return 0;
	}
	if (w.clm) {
		return w.clmCycle != 0 ? w.clmCycle : kWaveTableCycle;
	}
	return w.frames != 0 && w.frames % kWaveTableCycle == 0 ? kWaveTableCycle : 0;
}

bool isAudioFile(const std::string& bytes) {
	return bytes.size() >= 12
	       && ((bytes.compare(0, 4, "RIFF") == 0 && bytes.compare(8, 4, "WAVE") == 0)
	           || (bytes.compare(0, 4, "FORM") == 0
	               && (bytes.compare(8, 4, "AIFF") == 0 || bytes.compare(8, 4, "AIFC") == 0)));
}

} // namespace

Listing listFolder(const std::string& cardFolder, std::string_view path) {
	Listing out;
	const std::string folded = card_folder::foldCase(path);
	const std::string top = folded.substr(0, folded.find('/'));
	if (top != "SAMPLES" && top != "DX7") {
		out.error = "not a sample folder: the browser lists SAMPLES and DX7";
		return out;
	}
	const card_folder::Resolved r = card_folder::resolve(cardFolder, path);
	if (!r.ok) {
		out.error = r.error;
		return out;
	}
	if (!r.exists || r.isFile) {
		out.error = "no such folder on the card: " + std::string(path);
		return out;
	}
	const std::string dir = cardFolder + "/" + r.path;
	const bool read = eachEntry(dir, [&](const std::string& name, const struct stat& st) {
		if (S_ISDIR(st.st_mode)) {
			FolderInfo folder{name, 0};
			eachEntry(dir + "/" + name, [&](const std::string& inner, const struct stat& ist) {
				folder.fileCount += S_ISREG(ist.st_mode) && listed(top, inner) ? 1 : 0;
			});
			out.folders.push_back(std::move(folder));
		}
		else if (listed(top, name)) {
			out.files.push_back({name, static_cast<uint64_t>(st.st_size)});
		}
	});
	if (!read) {
		out.error = "the folder couldn't be read: " + std::string(std::strerror(errno));
		return out;
	}
	sortByFoldedName(out.folders);
	sortByFoldedName(out.files);
	out.ok = true;
	return out;
}

Waveform waveform(const std::string& cardFolder, std::string_view path, std::optional<uint64_t> start,
                  std::optional<uint64_t> end, size_t pairs) {
	Waveform out;
	const card_folder::Resolved r = card_folder::resolve(cardFolder, path);
	if (!r.ok) {
		out.error = r.error;
		return out;
	}
	if (!r.isFile) {
		out.error = "no such file on the card: " + std::string(path);
		return out;
	}
	File f(std::fopen((cardFolder + "/" + r.path).c_str(), "rb"));
	if (!f) {
		out.error = "the file couldn't be opened: " + std::string(std::strerror(errno));
		return out;
	}
	WavFormat w;
	if (!readWavFormat(f.get(), &w, &out.error)) {
		return out;
	}
	out.frames = w.frames;
	out.sampleRate = w.sampleRate;
	out.cycleFrames = cycleFramesOf(w);
	out.channels = w.channels;
	out.startFrame = start.value_or(0);
	out.endFrame = end.value_or(w.frames);
	if ((start || end) && (out.startFrame >= out.endFrame || out.endFrame > w.frames)) {
		out.error = "the range " + std::to_string(out.startFrame) + " to " + std::to_string(out.endFrame)
		            + " isn't inside the file's " + std::to_string(w.frames) + " frames";
		return out;
	}
	const uint64_t n = out.endFrame - out.startFrame;
	const uint64_t buckets = std::min<uint64_t>(n, pairs);
	if (buckets == 0) {
		out.ok = true;
		return out;
	}
	if (std::fseek(f.get(), static_cast<long>(w.dataOffset + out.startFrame * w.blockAlign), SEEK_SET) != 0) {
		out.error = "the file couldn't be read";
		return out;
	}
	out.peaks.reserve(buckets);
	const size_t sampleBytes = w.bits / 8;
	// At most 1 MiB, or one frame: a 65,535-channel header must not ask for hundreds of MB.
	const size_t framesPerRead =
	    std::max<size_t>(1, static_cast<size_t>(std::min<uint64_t>(n, std::max<size_t>(1, (1u << 20) / w.blockAlign))));
	std::vector<uint8_t> buffer(static_cast<size_t>(w.blockAlign) * framesPerRead);
	uint64_t frame = 0; // within the range
	uint64_t bucket = 0;
	uint64_t bucketEnd = n / buckets; // bucket b covers [b n / buckets, (b + 1) n / buckets)
	float lo = 1.0f;
	float hi = -1.0f;
	while (frame < n) {
		const size_t want = static_cast<size_t>(std::min<uint64_t>(n - frame, buffer.size() / w.blockAlign));
		if (std::fread(buffer.data(), w.blockAlign, want, f.get()) != want) {
			out.error = "the file is shorter than its header says";
			return out;
		}
		for (size_t k = 0; k < want; ++k, ++frame) {
			const uint8_t* p = buffer.data() + k * w.blockAlign;
			for (uint16_t c = 0; c < w.channels; ++c) {
				const float v = sampleAt(p + c * sampleBytes, w);
				lo = std::min(lo, v);
				hi = std::max(hi, v);
			}
			if (frame + 1 == bucketEnd) {
				out.peaks.emplace_back(lo, hi);
				lo = 1.0f;
				hi = -1.0f;
				++bucket;
				bucketEnd = (bucket + 1) * n / buckets;
			}
		}
	}
	out.ok = true;
	return out;
}

Dx7File readDx7Bank(const std::string& cardFolder, std::string_view path) {
	Dx7File out;
	const size_t slash = path.find('/');
	std::string top(path.substr(0, slash));
	std::transform(top.begin(), top.end(), top.begin(), [](unsigned char c) { return std::toupper(c); });
	if (top != "DX7" || slash == std::string_view::npos) {
		out.error = "a DX7 bank is a file under DX7/: " + std::string(path);
		return out;
	}
	const card_folder::Resolved r = card_folder::resolve(cardFolder, path);
	if (!r.ok) {
		out.error = r.error;
		return out;
	}
	if (!r.isFile) {
		out.error = "no such file on the card: " + std::string(path);
		return out;
	}
	File f(std::fopen((cardFolder + "/" + r.path).c_str(), "rb"));
	if (!f) {
		out.error = "the file couldn't be opened: " + std::string(std::strerror(errno));
		return out;
	}
	out.bytes.resize(kDx7ReadLimit);
	out.bytes.resize(std::fread(out.bytes.data(), 1, kDx7ReadLimit, f.get()));
	out.ok = true;
	return out;
}

std::string importName(std::string_view hostFileName, std::string_view headerExt) {
	// Bytes that aren't UTF-8 become `_` too: the name goes into SampleImported.card_path.
	std::string name = utf8_text::valid(hostFileName.substr(hostFileName.rfind('/') + 1), "_");
	for (char& c : name) {
		if (static_cast<unsigned char>(c) < 0x20 || c == 0x7F || std::strchr("\\:*?\"<>|", c) != nullptr) {
			c = '_';
		}
	}
	while (!name.empty() && (name.back() == '.' || name.back() == ' ')) {
		name.pop_back();
	}
	if (!name.empty() && name[0] == '.') {
		name[0] = '_';
	}
	const size_t dot = name.rfind('.');
	std::string stem = dot == std::string::npos || dot == 0 ? name : name.substr(0, dot);
	std::string ext = dot == std::string::npos || dot == 0 ? std::string() : name.substr(dot);
	if (stem.empty()) {
		stem = "sample";
	}
	if (ext.size() > 16) {
		stem = name; // not an extension
		ext.clear();
	}
	if (!isSampleName(ext)) {
		// A listing shows a sample by its extension (and the late-file limit goes by it): the header's is added.
		stem = name.empty() ? std::string("sample") : name;
		ext = headerExt;
	}
	// At most kMaxNameChars characters (as card_folder counts them) and kMaxNameBytes bytes, with room for " 9999"
	// on a taken name, cut between characters.
	const size_t suffix = 5;
	const std::string_view kept = utf8_text::cut(stem, card_folder::kMaxNameChars - suffix - utf8_text::characters(ext),
	                                             kMaxNameBytes - suffix - ext.size());
	if (kept.size() < stem.size()) {
		stem.resize(kept.size());
		while (!stem.empty() && (stem.back() == ' ' || stem.back() == '.')) {
			stem.pop_back();
		}
		if (stem.empty()) {
			stem = "sample";
		}
	}
	return stem + ext;
}

Imported importSample(const std::string& cardFolder, const std::string& hostPath) {
	Imported out;
	struct stat st {};
	if (hostPath.empty() || hostPath[0] != '/' || stat(hostPath.c_str(), &st) != 0 || !S_ISREG(st.st_mode)) {
		out.error = "no such file: " + hostPath;
		return out;
	}
	if (static_cast<uint64_t>(st.st_size) > kImportLimit) {
		out.error = "the file is bigger than " + std::to_string(kImportLimit >> 20) + " MB";
		return out;
	}
	File f(std::fopen(hostPath.c_str(), "rb"));
	if (!f) {
		out.error = "the file couldn't be opened: " + std::string(std::strerror(errno));
		return out;
	}
	out.bytes.resize(static_cast<size_t>(st.st_size));
	if (std::fread(out.bytes.data(), 1, out.bytes.size(), f.get()) != out.bytes.size()) {
		out.error = "the file couldn't be read";
		out.bytes.clear();
		return out;
	}
	if (!isAudioFile(out.bytes)) {
		out.error = "not a WAV or AIFF file";
		out.bytes.clear();
		return out;
	}
	const std::string name = importName(hostPath, out.bytes.compare(0, 4, "RIFF") == 0 ? ".wav" : ".aif");
	const size_t dot = name.rfind('.');
	const std::string stem = dot == std::string::npos ? name : name.substr(0, dot);
	const std::string ext = dot == std::string::npos ? std::string() : name.substr(dot);
	for (int k = 1; k < 10000; ++k) {
		const std::string candidate =
		    std::string(kImportFolder) + "/" + (k == 1 ? name : stem + " " + std::to_string(k) + ext);
		const card_folder::Resolved r = card_folder::resolve(cardFolder, candidate);
		if (!r.ok) {
			out.error = r.error;
			out.bytes.clear();
			return out;
		}
		if (r.exists) {
			continue; // taken, in any case
		}
		const card_folder::Saved saved = card_folder::save(cardFolder, candidate, out.bytes, false);
		if (!saved.ok && saved.error == "exists") {
			continue; // taken meanwhile
		}
		if (!saved.ok) {
			out.error = saved.error;
			out.bytes.clear();
			return out;
		}
		out.ok = true;
		out.cardPath = saved.path;
		out.size = saved.stamp.size;
		out.mtimeNs = saved.stamp.mtimeNs;
		return out;
	}
	out.error = "no free name for " + name + " in " + kImportFolder;
	out.bytes.clear();
	return out;
}

std::string kitNameFromSample(std::string_view cardPath) {
	const std::string_view file = cardPath.substr(cardPath.rfind('/') + 1);
	const size_t dot = file.rfind('.');
	const std::string_view stem = dot == std::string_view::npos || dot == 0 ? file : file.substr(0, dot);
	const std::string_view suffix = " Kit";
	// Saved as KITS/<name>.XML, the name has at most kMaxNameChars characters with ".XML" (spec-v2 §6.1).
	std::string name = utf8_text::valid(stem);
	name.resize(utf8_text::cut(name, card_folder::kMaxNameChars - 4 - suffix.size()).size());
	return name + std::string(suffix);
}

} // namespace deluge::engine::server::sample_files
