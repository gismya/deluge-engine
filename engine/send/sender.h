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

struct SendProgress {
	uint64_t doneBytes = 0;
	uint64_t totalBytes = 0;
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
	uint64_t bytesSent = 0;
	std::string error;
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

// Reads `cardPath` from `cardFolder` on disk and sends it to the same path on the Deluge.
SendResult sendCardFile(SysexLink& link, std::string_view cardFolder, std::string_view cardPath,
                        const SendOptions& options = {});

// Opens the link for one send. Null with `err` when it can't (no Deluge, CoreMIDI refuses).
using LinkFactory = std::function<std::unique_ptr<SysexLink>(std::string* err)>;

// Loads the file first, then opens the link and sends (E61): a bad card folder or path fails without opening a link,
// so it never touches CoreMIDI. A factory failure is the result's error. The link closes before this returns.
// `deluge-engine send` and serve's SendToDeluge both send through this.
SendResult sendCardFileVia(const LinkFactory& openLink, std::string_view cardFolder, std::string_view cardPath,
                           const SendOptions& options = {});

// Reads a whole file from the Deluge using smSysex `open`/`read`/`close` (used by tests and diagnostics).
bool readFile(SysexLink& link, std::string_view cardPath, std::vector<uint8_t>* dataOut,
              std::chrono::milliseconds timeout = kDefaultTimeout, std::string* errorOut = nullptr);

} // namespace deluge::engine::send
