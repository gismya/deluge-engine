// The steps of one file's send (spec-v2 §7.2), for sendBytes and the send with samples (E55, with_samples.cpp): both
// run them on one session. Internal to engine_send.
#pragma once

#include "send/sender.h"
#include "send/smsysex.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <string_view>

namespace deluge::engine::send::detail {

inline bool cancelled(const SendOptions& opts) {
	return opts.isCancelled && opts.isCancelled();
}

enum class ExistsStatus {
	Missing,
	Exists,
	Error,
};

// Whether the Deluge has `delugePath` (with a leading '/'): `open` for reading (retried once) and `close`. Exists sets
// `sizeOut` (when given) to the file's size from the open's reply. Error says why in `errorOut`, after `failPrefix`.
ExistsStatus probeExists(SmSysexClient& client, std::string_view delugePath, const SendOptions& opts,
                         std::string& errorOut, uint64_t* sizeOut = nullptr,
                         std::string_view failPrefix = "clash check open failed: ");

// Steps 2 and 3: the path the file goes to. Replace takes `normPath` as it is; Ask and Fail stop with Clash when the
// Deluge has it; Keep both takes the first free `<name> 2.XML` .... Ok with `path`, or Clash, Cancelled or Error with
// `error`.
struct Target {
	SendStatus status = SendStatus::Error;
	std::string path; // normalized, no leading '/'
	std::string error;
};
Target resolveTarget(SmSysexClient& client, const std::string& normPath, const SendOptions& options);

// Steps 4 and 5: open `targetPath` for writing, write `data` in blocks, close. `replacing`: the path may hold the
// user's own file (Replace), so an open that timed out deletes nothing. `onBlock` gets the file's bytes written so far
// after each block (an empty file: once, with 0). On a failure or a cancel the partial file is closed and deleted
// (the error says how that went).
struct Written {
	SendStatus status = SendStatus::Error;
	uint64_t bytes = 0;
	std::string error;
};
Written writeFile(SmSysexClient& client, const std::string& targetPath, const uint8_t* data, size_t size,
                  bool replacing, const SendOptions& options, const std::function<void(uint64_t)>& onBlock);

} // namespace deluge::engine::send::detail
