// The card folder's samples for the editor (E53). See sample_files.h.
#include "server/sample_files.h"

#include "server/card_folder.h"

#include <algorithm>
#include <array>
#include <cerrno>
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

struct DirCloser {
	void operator()(DIR* d) const { closedir(d); }
};

// The regular files and folders right inside `dir` (no symlinks, nothing starting with a dot).
template <typename OnEntry>
bool eachEntry(const std::string& dir, OnEntry onEntry) {
	std::unique_ptr<DIR, DirCloser> d(opendir(dir.c_str()));
	if (!d) {
		return false;
	}
	while (const dirent* e = readdir(d.get())) {
		const std::string name = e->d_name;
		if (name.empty() || name[0] == '.') {
			continue;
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

struct WavFormat {
	bool isFloat = false;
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

bool readWavFormat(FILE* f, WavFormat* out, std::string* error) {
	uint8_t head[12];
	if (std::fread(head, 1, 12, f) != 12 || std::memcmp(head, "RIFF", 4) != 0 || std::memcmp(head + 8, "WAVE", 4) != 0) {
		*error = "not a WAV file";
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
			if (std::fseek(f, static_cast<long>(size - want + (size & 1)), SEEK_CUR) != 0) {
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
		else if (std::fseek(f, static_cast<long>(size + (size & 1)), SEEK_CUR) != 0) {
			*error = "a WAV file cut short";
			return false;
		}
	}
}

float sampleAt(const uint8_t* p, const WavFormat& w) {
	if (w.isFloat) {
		if (w.bits == 32) {
			float v;
			std::memcpy(&v, p, 4);
			return v;
		}
		double v;
		std::memcpy(&v, p, 8);
		return static_cast<float>(v);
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
	std::vector<uint8_t> buffer(static_cast<size_t>(w.blockAlign) * 4096);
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

std::string importName(std::string_view hostFileName) {
	std::string name(hostFileName.substr(hostFileName.rfind('/') + 1));
	for (char& c : name) {
		if (static_cast<unsigned char>(c) < 0x20 || std::strchr("\\:*?\"<>|", c) != nullptr) {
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
	// At most kMaxNameChars with room for " 99" on a taken name.
	const size_t room = card_folder::kMaxNameChars - 3 - ext.size();
	if (stem.size() > room) {
		stem.resize(room);
		while (!stem.empty() && (stem.back() == ' ' || stem.back() == '.')) {
			stem.pop_back();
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
	const std::string name = importName(hostPath);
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

} // namespace deluge::engine::server::sample_files
