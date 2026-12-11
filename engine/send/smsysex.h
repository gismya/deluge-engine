#pragma once

#include "send/link.h"

#include <chrono>
#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::send {

inline constexpr size_t kMaxInboundSysexBytes = 1024;
inline constexpr size_t kDefaultBlockSize = 512;
inline constexpr std::chrono::milliseconds kDefaultTimeout{2000};
// smsysex.cpp's MAX_DIR_LINES: the most entries one `dir` reply holds.
inline constexpr uint32_t kMaxDirLines = 25;
inline constexpr std::string_view kDefaultSessionTag = "deluge-engine";
inline constexpr std::string_view kNoFileApiError =
    "no file API: the Deluge needs community firmware 1.3.0 or later";

// Deluge smSysex framing constants (firmware/src/deluge/io/midi/sysex.h).
inline constexpr uint8_t kSysexStart = 0xF0;
inline constexpr uint8_t kSysexEnd = 0xF7;
inline constexpr uint8_t kDelugeId0 = 0x00;
inline constexpr uint8_t kDelugeId1 = 0x21;
inline constexpr uint8_t kDelugeId2 = 0x7B;
inline constexpr uint8_t kDelugeId3 = 0x01;
inline constexpr uint8_t kCmdJson = 0x04;
inline constexpr uint8_t kCmdJsonReply = 0x05;

// FatFs FRESULT values returned in smSysex `err` (firmware/src/fatfs/ff.h).
inline constexpr int kFrOk = 0;
inline constexpr int kFrDiskErr = 1;
inline constexpr int kFrIntErr = 2;
inline constexpr int kFrNotReady = 3;
inline constexpr int kFrNoFile = 4;
inline constexpr int kFrNoPath = 5;
inline constexpr int kFrInvalidName = 6;
inline constexpr int kFrDenied = 7;
inline constexpr int kFrExist = 8;
inline constexpr int kFrInvalidObject = 9;
inline constexpr int kFrWriteProtected = 10;
inline constexpr int kFrInvalidDrive = 11;
inline constexpr int kFrNotEnabled = 12;
inline constexpr int kFrNoFilesystem = 13;
inline constexpr int kFrMkfsAborted = 14;
inline constexpr int kFrTimeout = 15;
inline constexpr int kFrLocked = 16;
inline constexpr int kFrNotEnoughCore = 17;
inline constexpr int kFrTooManyOpenFiles = 18;
inline constexpr int kFrInvalidParameter = 19;

// Human-readable FatFs FRESULT name (e.g. "FR_DISK_ERR (1)").
std::string formatFresult(int err);

// 7-in-8 packing matching firmware/src/deluge/util/pack.c and smsysex.cpp.
// Every group of up to 7 input bytes becomes (1 + k) 7-bit bytes: first byte holds bit j for input byte j's MSB,
// followed by the low 7 bits of each input byte.
std::vector<uint8_t> pack8to7(const uint8_t* data, size_t len);
std::vector<uint8_t> unpack7to8(const uint8_t* data, size_t len);

// Escapes a string for JSON string literals (quotes, backslashes, control characters).
std::string escapeJsonString(std::string_view s);

// Builds F0 00 21 7B 01 04 <msgId> <json> [00 <pack8to7(binary)>] F7.
std::vector<uint8_t> buildRequestFrame(uint8_t msgId, std::string_view json, const uint8_t* binary = nullptr,
                                       size_t binaryLen = 0);

struct ParsedReply {
	bool ok = false;
	uint8_t command = 0; // kCmdJsonReply (0x05), or kCmdJson (0x04) for firmware's ^session reply
	uint8_t msgId = 0;
	std::string json;
	bool hasBinary = false;
	std::vector<uint8_t> binary; // unpacked 8-bit bytes after 0x00 separator
};

// Parses a Deluge smSysex reply frame (accepting kCmdJsonReply and kCmdJson).
ParsedReply parseReplyFrame(const uint8_t* data, size_t len);

struct SessionInfo {
	int sid = 0;
	uint8_t midMin = 0;
	uint8_t midMax = 0;
	std::string tag;
};

// The answer to an earlier try of the same request, taken while a retry waited for its own reply. A try that timed
// out may still have run on the Deluge, and the firmware answers in order, so its late reply comes before the
// retry's. `fid` and `size` are the reply's fields where the verb has them.
struct EarlierReply {
	bool answered = false;
	int err = -1;
	uint32_t fid = 0;
	uint32_t size = 0;
};

// Every reply below records the msgId its request went out with (`msgId`, set even on a timeout) and, for a retry,
// the earlier try's late answer (`earlier`).
struct OpenReply {
	bool transportOk = false;
	bool timedOut = false;
	uint8_t msgId = 0;
	EarlierReply earlier;
	uint32_t fid = 0;
	uint32_t size = 0;
	int err = -1;
	std::string error;
};

struct WriteReply {
	bool transportOk = false;
	bool timedOut = false;
	uint8_t msgId = 0;
	EarlierReply earlier;
	uint32_t fid = 0;
	uint32_t addr = 0;
	uint32_t size = 0;
	int err = -1;
	std::string error;
};

struct ReadReply {
	bool transportOk = false;
	bool timedOut = false;
	uint8_t msgId = 0;
	EarlierReply earlier;
	uint32_t fid = 0;
	uint32_t addr = 0;
	uint32_t size = 0;
	int err = -1;
	std::vector<uint8_t> data;
	std::string error;
};

// One entry of a `dir` listing (smSysex::getDirEntries): FatFs's long name, size and attributes (AM_DIR 0x10).
struct DirEntry {
	std::string name;
	uint64_t size = 0;
	int attr = 0;
	bool isFolder() const { return (attr & 0x10) != 0; }
};

struct DirReply {
	bool transportOk = false;
	bool timedOut = false;
	uint8_t msgId = 0;
	int err = -1;
	std::vector<DirEntry> entries;
	size_t listed = 0;   // the reply's list length, parsed or not: page on this
	size_t unparsed = 0; // list items without a string `name` (not in `entries`)
	std::string error;
};

struct SimpleReply {
	bool transportOk = false;
	bool timedOut = false;
	uint8_t msgId = 0;
	EarlierReply earlier;
	int err = -1;
	std::string error;
};

// One-request-at-a-time smSysex JSON file API client over a SysexLink (no firmware dependencies).
class SmSysexClient {
public:
	explicit SmSysexClient(SysexLink& link);

	// Opens a session and records its allocated [midMin, midMax] range.
	// On timeout, sets errorOut to kNoFileApiError.
	bool openSession(std::string_view tag, SessionInfo* out, std::chrono::milliseconds timeout,
	                 std::string* errorOut = nullptr);

	bool hasSession() const { return hasSession_; }
	const SessionInfo& session() const { return session_; }

	// Allocates the next message ID strictly inside [midMin, midMax].
	uint8_t nextMsgId();

	// The verbs. `retryOf` is the msgId of an earlier try of the same request that timed out (0: none): while this
	// try waits for its own reply it also takes that one's, into the reply's `earlier`.
	OpenReply openFile(std::string_view delugePath, bool forWrite, std::chrono::milliseconds timeout,
	                   uint8_t retryOf = 0);
	SimpleReply closeFile(uint32_t fid, std::chrono::milliseconds timeout, uint8_t retryOf = 0);
	WriteReply writeBlock(uint32_t fid, uint32_t addr, const uint8_t* data, size_t len,
	                      std::chrono::milliseconds timeout, uint8_t retryOf = 0);
	ReadReply readBlock(uint32_t fid, uint32_t addr, uint32_t maxLen, std::chrono::milliseconds timeout);
	SimpleReply deleteFile(std::string_view delugePath, std::chrono::milliseconds timeout, uint8_t retryOf = 0);
	// Up to `lines` entries of folder `delugePath` (with a leading '/'), from entry `offset` on. The firmware sends at
	// most kMaxDirLines a time; fewer than asked means the folder has no more. Read-only, so no `retryOf`: a retry's
	// own offset tells the firmware where to start again.
	DirReply listDir(std::string_view delugePath, uint32_t offset, uint32_t lines, std::chrono::milliseconds timeout);
	// `ping` does nothing on the Deluge. Its reply proves every earlier request has been answered (the firmware
	// answers in order), so it settles write opens still waiting for a reply.
	SimpleReply ping(std::chrono::milliseconds timeout, uint8_t retryOf = 0);

	// Write opens that returned without their own reply may still have opened a handle on the Deluge. Their replies
	// come late, during some later request's wait, and their fids are kept here. Once any later request is answered,
	// all of them have come: then `hasPendingWriteOpens()` is false and `takeStrayWriteFids()` has every one.
	bool hasPendingWriteOpens() const { return !pendingWriteOpens_.empty(); }
	std::vector<uint32_t> takeStrayWriteFids();

private:
	SysexLink& link_;
	bool hasSession_ = false;
	SessionInfo session_;
	uint8_t nextMid_ = 0;
	std::vector<uint8_t> pendingWriteOpens_; // msgIds of write opens still waiting for their reply
	std::vector<uint32_t> strayWriteFids_;   // fids those late replies opened
};

} // namespace deluge::engine::send
