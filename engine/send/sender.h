#pragma once

#include "send/link.h"
#include "send/smsysex.h"

#include <chrono>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::send {

enum class ClashPolicy {
	Ask,      // `serve` SendToDeluge: report SendStatus::Clash so GUI can ask Replace / Keep both
	Replace,  // overwrite existing file (open write: 1)
	KeepBoth, // send to first free `<name> 2.XML`, `<name> 3.XML`, ...
	Fail,     // CLI default: refuse with SendStatus::Clash and error message
};

enum class SendStatus {
	Ok,
	Clash,
	Cancelled,
	Error,
};

// A file a send writes: its path on the Deluge and its size.
struct PlannedFile {
	std::string cardPath;
	uint64_t size = 0;
};

// What a send with samples writes (sendCardFileVia, spec-v2 §13.5): the samples the Deluge lacks, then the preset,
// last, at the path it goes to (after Keep both). `present`: samples the Deluge has at the same path and size, not
// sent.
struct SendPlan {
	std::vector<PlannedFile> files;
	std::vector<std::string> present;
};

struct SendProgress {
	uint64_t doneBytes = 0;  // over every file the send writes
	uint64_t totalBytes = 0; // the sum of their sizes
	// sendCardFileVia's plan (valid during the call), with plan->files[current] being sent and fileDoneBytes of it
	// written. Its first call has no files yet: the Deluge is being checked. Null from sendBytes alone.
	const SendPlan* plan = nullptr;
	size_t current = 0;
	uint64_t fileDoneBytes = 0;
};

// A sample the Deluge has at the same path with another size: a different file, never replaced (spec-v2 §13.5).
struct SampleSizeClash {
	std::string cardPath;
	uint64_t size = 0;       // the card folder's
	uint64_t delugeSize = 0; // the Deluge's
};

struct SendOptions {
	ClashPolicy onClash = ClashPolicy::Fail;
	std::chrono::milliseconds timeout = kDefaultTimeout;
	size_t blockSize = kDefaultBlockSize;
	std::string sessionTag = std::string(kDefaultSessionTag);
	std::function<void(const SendProgress&)> onProgress;
	std::function<bool()> isCancelled;
};

struct SendResult {
	SendStatus status = SendStatus::Error;
	std::string delugePath; // card path without leading slash (e.g. "SYNTHS/FOO 2.XML")
	uint64_t bytesSent = 0; // every byte written (a removed partial file's included)
	std::string error;
	// A send with samples (sendCardFileVia):
	std::vector<std::string> sent;              // the files now whole on the Deluge, in the order sent; the preset last
	std::vector<std::string> present;           // samples the Deluge had already (same path and size), not sent
	std::vector<SampleSizeClash> sizeClashes;   // non-empty: nothing was sent
	std::vector<std::string> missing;           // samples neither the card folder nor the Deluge has: nothing was sent
};

// Normalizes a card path (strips leading '/', rejects empty, backslashes, control chars, or '..' segments).
bool normalizeCardPath(std::string_view raw, std::string* normalizedOut, std::string* errorOut = nullptr);

// Formats the n-th Keep-both candidate (n >= 2), e.g. ("SYNTHS/Foo.XML", 2) -> "SYNTHS/Foo 2.XML".
std::string keepBothCandidate(std::string_view cardPath, int number);

// Sends in-memory bytes to `cardPath` on the Deluge over `link` (spec-v2 §7.2).
// Reused by `deluge-engine send`, E61 (`SendToDeluge` in `serve`), and E55 (samples).
SendResult sendBytes(SysexLink& link, std::string_view cardPath, const uint8_t* data, size_t size,
                     const SendOptions& options = {});

// A file of the card folder, read whole: `cardPath` normalized (no leading '/').
struct CardFile {
	std::string cardPath;
	std::vector<uint8_t> bytes;
};

// Normalizes `cardPath`, checks it names a regular file inside `cardFolder` (no escape through ".." or a symlink), and
// reads it. False with `errorOut` otherwise. Touches no link.
bool loadCardFile(std::string_view cardFolder, std::string_view cardPath, CardFile* out, std::string* errorOut);

enum class CardFileState {
	Found,
	Missing, // no regular file at that path
	Refused, // a bad path or card folder, or one that escapes it
};

// Normalizes `cardPath` into `normPathOut` and finds it in `cardFolder` as loadCardFile does, with its size, without
// reading it. `errorOut` says why when it isn't Found.
CardFileState findCardFile(std::string_view cardFolder, std::string_view cardPath, std::string* normPathOut,
                           uint64_t* sizeOut, std::string* errorOut);

// A failed send of `cardPath` with `error`, before anything was sent.
SendResult loadFailed(std::string_view cardPath, std::string error);

// Reads `cardPath` from `cardFolder` on disk and sends it to the same path on the Deluge.
SendResult sendCardFile(SysexLink& link, std::string_view cardFolder, std::string_view cardPath,
                        const SendOptions& options = {});

// The sample files a preset names, in file order, each once (ASCII case folded, as FAT matches names): every
// `fileName`, as an attribute or an element (oscillators, a Kit's drums, multisample ranges, wavetables, the early-2016
// <fileName>). The text as the file has it: the firmware's writer doesn't escape, and its reader doesn't unescape.
std::vector<std::string> samplePathsIn(std::string_view xml);

// Opens the link for one send. Null with `err` when it can't (no Deluge, CoreMIDI refuses).
using LinkFactory = std::function<std::unique_ptr<SysexLink>(std::string* err)>;

// Sends a card file with the samples it names (E61, E55; spec-v2 §7.2, §13.5). `deluge-engine send` and serve's
// SendToDeluge both send through this.
// - Loads the file and finds its samples in the card folder first: a bad card folder or path fails without opening a
//   link, so it never touches CoreMIDI. A factory failure is the result's error. The link closes before this returns.
// - One session. A `dir` of each sample folder on the Deluge judges each sample by path and size. One there at another
//   size (sizeClashes), or one neither has (missing), stops the send before anything is written.
// - Then the preset's clash check (`onClash`, which never applies to a sample), the samples the Deluge lacks, and the
//   preset last, so a preset never lands without its samples. When samples went first, the preset's path is checked
//   again just before its write (but with Replace), by the same rule: a file that came meanwhile is never truncated.
//   A failure or a cancel stops after removing the partial file: the samples already sent stay, and the preset isn't
//   sent.
SendResult sendCardFileVia(const LinkFactory& openLink, std::string_view cardFolder, std::string_view cardPath,
                           const SendOptions& options = {});

// Reads a whole file from the Deluge using smSysex `open`/`read`/`close` (used by tests and diagnostics).
bool readFile(SysexLink& link, std::string_view cardPath, std::vector<uint8_t>* dataOut,
              std::chrono::milliseconds timeout = kDefaultTimeout, std::string* errorOut = nullptr);

} // namespace deluge::engine::send
