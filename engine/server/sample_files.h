// The card folder's samples for the editor (E53, spec-v2 §13.2, §13.3): a folder's listing (ListFolder), a WAV's
// waveform over a range of frames (GetWaveform), and a file from elsewhere copied in (ImportSample). They read and
// write the card folder on the computer, never a card image (v1 §7.3: the Backend's), with card_folder's rules: names
// found without case, nothing through a symlink, a new file written through a temporary file and an exclusive rename,
// never over another.
//
// Portable (POSIX): no firmware, protobuf or Apple headers.
#pragma once

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace deluge::engine::server::sample_files {

// ---- ListFolder

struct FolderInfo {
	std::string name;
	uint32_t fileCount = 0; // the files a listing of it would show
};

struct FileInfo {
	std::string name;
	uint64_t size = 0;
};

struct Listing {
	bool ok = false;
	std::string error;
	std::vector<FolderInfo> folders; // by name, without case
	std::vector<FileInfo> files;     // by name, without case
};

// `path` is `SAMPLES` or `DX7` (in any case) or a folder under one. Its files are the samples (.WAV, .AIF, .AIFF)
// under SAMPLES and the banks (.SYX) under DX7; names starting with a dot (and the Engine's own temporary files) and
// symlinks are left out.
Listing listFolder(const std::string& cardFolder, std::string_view path);

// ---- GetWaveform

inline constexpr size_t kWaveformPairs = 2000;

struct Waveform {
	bool ok = false;
	std::string error;
	uint64_t frames = 0; // the file's
	uint32_t sampleRate = 0;
	uint16_t channels = 0;
	uint64_t startFrame = 0; // the range read
	uint64_t endFrame = 0;
	std::vector<std::pair<float, float>> peaks; // min and max of every channel, -1..1
	uint32_t cycleFrames = 0; // E54: a wavetable's cycle, as the Deluge would take the file into a Wavetable; 0
};

// The waveform of the WAV at `path` over [start, end) (the whole file when neither is given; one alone takes the
// file's start or end for the other): `pairs` min/max pairs, or one per frame when the range is shorter. A range
// outside the file, or start >= end, is refused, never clamped. Reads PCM (8, 16, 24, 32 bits), float (32, 64 bits)
// and WAVE_FORMAT_EXTENSIBLE, and (E54) plain AIFF (PCM 8 to 32 bits; not AIFF-C), as the Deluge does.
// `cycleFrames` is a mono WAV's clm chunk cycle (2048 when it gives none readable), else 2048 when its length is whole
// 2048-frame cycles, else 0: when the firmware takes the file into a Wavetable oscillator without being forced.
Waveform waveform(const std::string& cardFolder, std::string_view path, std::optional<uint64_t> start,
                  std::optional<uint64_t> end, size_t pairs = kWaveformPairs);

// ---- ListDx7Bank, LoadDx7Patch (E54)

inline constexpr size_t kDx7ReadLimit = 8192; // the Deluge's cartridge menu reads no more of a .syx file

struct Dx7File {
	bool ok = false;
	std::string error;
	std::string bytes; // the file's first kDx7ReadLimit bytes
};

// The .syx file at `path`, a file under DX7 (in any case), with card_folder's rules. Only its first kDx7ReadLimit
// bytes are read; the firmware's DX7Cartridge judges them.
Dx7File readDx7Bank(const std::string& cardFolder, std::string_view path);

// ---- ImportSample

inline constexpr const char* kImportFolder = "SAMPLES/IMPORTED";
inline constexpr size_t kImportLimit = 128u << 20; // the overlay holds a sample in memory

inline constexpr size_t kMaxNameBytes = 255; // APFS's limit on a name's UTF-8 bytes

// The name a file from the computer takes on the card: its own, with the characters FAT refuses (`\ : * ? " < > |`,
// control characters, bytes that aren't UTF-8) as `_`, no leading dot, no trailing dot or space, and `headerExt`
// (".wav" or ".aif", from the file's header) added when it has no sample extension. At most 100 characters (code
// points, card_folder::kMaxNameChars) and kMaxNameBytes bytes with its extension and room for " 9999", cut between
// characters, never inside one or between a character and its combining marks.
std::string importName(std::string_view hostFileName, std::string_view headerExt);

struct Imported {
	bool ok = false;
	std::string error;
	std::string cardPath; // SAMPLES/IMPORTED/<name>, or "<stem> 2<ext>" ... when the name was taken
	std::string bytes;    // the file's bytes, for the overlay
	uint64_t size = 0;
	int64_t mtimeNs = 0; // the written file's stamp
};

// Copies the WAV or AIFF at `hostPath` into the card folder under kImportFolder (made when missing), never
// overwriting: a taken name, compared without case, gets " 2", " 3" ... before its extension.
Imported importSample(const std::string& cardFolder, const std::string& hostPath);

// ---- OpenSound{kit_from_sample}

// The name of the Kit made from the sample at `cardPath` (spec-v2 §13.3): the file's name without its extension,
// then " Kit" ("GEN Ride 1 Kit"), the name cut between characters so that `KITS/<name>.XML` keeps to
// card_folder::kMaxNameChars.
std::string kitNameFromSample(std::string_view cardPath);

} // namespace deluge::engine::server::sample_files
