#include "send/smsysex.h"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <map>
#include <variant>
#include <vector>

namespace deluge::engine::send {

namespace {

using JsonValue = std::variant<int64_t, std::string>;
using JsonObject = std::map<std::string, JsonValue>;

// Minimal strict parser for smSysex JSON replies: `{"^verb": { "k": v, ... }}`.
class MiniJsonParser {
public:
	explicit MiniJsonParser(std::string_view src) : s_(src) {}
	// Also keeps a "list" array of objects (a `dir` reply's entries; each object's own arrays are skipped).
	MiniJsonParser(std::string_view src, std::vector<JsonObject>* listOut) : s_(src), listOut_(listOut) {}

	bool parseTopLevel(std::string& verbOut, JsonObject& fieldsOut) {
		skipWs();
		if (!consume('{')) {
			return false;
		}
		skipWs();
		if (!parseString(verbOut)) {
			return false;
		}
		skipWs();
		if (!consume(':')) {
			return false;
		}
		skipWs();
		if (!parseObject(fieldsOut)) {
			return false;
		}
		skipWs();
		if (!consume('}')) {
			return false;
		}
		skipWs();
		return pos_ == s_.size();
	}

private:
	void skipWs() {
		while (pos_ < s_.size()) {
			const unsigned char c = static_cast<unsigned char>(s_[pos_]);
			if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
				++pos_;
			}
			else {
				break;
			}
		}
	}

	bool consume(char ch) {
		if (pos_ < s_.size() && s_[pos_] == ch) {
			++pos_;
			return true;
		}
		return false;
	}

	bool parseString(std::string& out) {
		if (!consume('"')) {
			return false;
		}
		out.clear();
		while (pos_ < s_.size()) {
			const char c = s_[pos_++];
			if (c == '"') {
				return true;
			}
			if (c == '\\') {
				if (pos_ >= s_.size()) {
					return false;
				}
				const char esc = s_[pos_++];
				switch (esc) {
				case '"':
				case '\\':
				case '/':
					out.push_back(esc);
					break;
				case 'b':
					out.push_back('\b');
					break;
				case 'f':
					out.push_back('\f');
					break;
				case 'n':
					out.push_back('\n');
					break;
				case 'r':
					out.push_back('\r');
					break;
				case 't':
					out.push_back('\t');
					break;
				case 'u': {
					if (pos_ + 4 > s_.size()) {
						return false;
					}
					unsigned code = 0;
					for (int i = 0; i < 4; ++i) {
						const char h = s_[pos_++];
						code <<= 4;
						if (h >= '0' && h <= '9') {
							code |= static_cast<unsigned>(h - '0');
						}
						else if (h >= 'a' && h <= 'f') {
							code |= static_cast<unsigned>(10 + h - 'a');
						}
						else if (h >= 'A' && h <= 'F') {
							code |= static_cast<unsigned>(10 + h - 'A');
						}
						else {
							return false;
						}
					}
					out.push_back(code < 0x80 ? static_cast<char>(code) : '?');
					break;
				}
				default:
					return false;
				}
			}
			else {
				out.push_back(c);
			}
		}
		return false;
	}

	bool parseInt(int64_t& out) {
		const size_t start = pos_;
		bool neg = false;
		if (pos_ < s_.size() && s_[pos_] == '-') {
			neg = true;
			++pos_;
		}
		if (pos_ >= s_.size() || !std::isdigit(static_cast<unsigned char>(s_[pos_]))) {
			pos_ = start;
			return false;
		}
		uint64_t acc = 0;
		while (pos_ < s_.size() && std::isdigit(static_cast<unsigned char>(s_[pos_]))) {
			const uint64_t digit = static_cast<uint64_t>(s_[pos_] - '0');
			if (acc > (static_cast<uint64_t>(std::numeric_limits<int64_t>::max()) - digit) / 10) {
				return false;
			}
			acc = acc * 10 + digit;
			++pos_;
		}
		out = neg ? -static_cast<int64_t>(acc) : static_cast<int64_t>(acc);
		return true;
	}

	bool skipComposite() {
		if (pos_ >= s_.size()) {
			return false;
		}
		const char open = s_[pos_];
		if (open == '{' || open == '[') {
			const char close = (open == '{') ? '}' : ']';
			++pos_;
			while (true) {
				skipWs();
				if (consume(close)) {
					return true;
				}
				if (open == '{') {
					std::string k;
					if (!parseString(k)) {
						return false;
					}
					skipWs();
					if (!consume(':')) {
						return false;
					}
					skipWs();
				}
				if (!skipAnyValue()) {
					return false;
				}
				skipWs();
				if (consume(',')) {
					continue;
				}
				return consume(close);
			}
		}
		return false;
	}

	bool skipAnyValue() {
		skipWs();
		if (pos_ >= s_.size()) {
			return false;
		}
		const char c = s_[pos_];
		if (c == '"') {
			std::string ignored;
			return parseString(ignored);
		}
		if (c == '{' || c == '[') {
			return skipComposite();
		}
		if (c == '-' || std::isdigit(static_cast<unsigned char>(c))) {
			int64_t ignored = 0;
			return parseInt(ignored);
		}
		if (s_.substr(pos_, 4) == "true") {
			pos_ += 4;
			return true;
		}
		if (s_.substr(pos_, 5) == "false") {
			pos_ += 5;
			return true;
		}
		if (s_.substr(pos_, 4) == "null") {
			pos_ += 4;
			return true;
		}
		return false;
	}

	bool parseObject(JsonObject& out) {
		if (!consume('{')) {
			return false;
		}
		out.clear();
		skipWs();
		if (consume('}')) {
			return true;
		}
		while (true) {
			skipWs();
			std::string key;
			if (!parseString(key)) {
				return false;
			}
			skipWs();
			if (!consume(':')) {
				return false;
			}
			skipWs();
			if (pos_ >= s_.size()) {
				return false;
			}
			const char c = s_[pos_];
			if (c == '"') {
				std::string val;
				if (!parseString(val)) {
					return false;
				}
				out[key] = std::move(val);
			}
			else if (c == '-' || std::isdigit(static_cast<unsigned char>(c))) {
				int64_t val = 0;
				if (!parseInt(val)) {
					return false;
				}
				out[key] = val;
			}
			else if (c == '[' && key == "list" && listOut_ != nullptr) {
				if (!parseObjectList(*listOut_)) {
					return false;
				}
			}
			else if (!skipAnyValue()) {
				return false;
			}
			skipWs();
			if (consume(',')) {
				continue;
			}
			return consume('}');
		}
	}

	bool parseObjectList(std::vector<JsonObject>& out) {
		if (!consume('[')) {
			return false;
		}
		out.clear();
		std::vector<JsonObject>* const keep = listOut_;
		listOut_ = nullptr; // an entry's own "list" is skipped
		bool ok = true;
		skipWs();
		if (!consume(']')) {
			while (true) {
				skipWs();
				JsonObject obj;
				if (!parseObject(obj)) {
					ok = false;
					break;
				}
				out.push_back(std::move(obj));
				skipWs();
				if (consume(',')) {
					continue;
				}
				ok = consume(']');
				break;
			}
		}
		listOut_ = keep;
		return ok;
	}

	std::string_view s_;
	size_t pos_ = 0;
	std::vector<JsonObject>* listOut_ = nullptr;
};

bool getIntField(const JsonObject& obj, const std::string& key, int64_t* out) {
	const auto it = obj.find(key);
	if (it == obj.end()) {
		return false;
	}
	if (const auto* p = std::get_if<int64_t>(&it->second)) {
		*out = *p;
		return true;
	}
	return false;
}

bool getStringField(const JsonObject& obj, const std::string& key, std::string* out) {
	const auto it = obj.find(key);
	if (it == obj.end()) {
		return false;
	}
	if (const auto* p = std::get_if<std::string>(&it->second)) {
		*out = *p;
		return true;
	}
	return false;
}

EarlierReply earlierFrom(const JsonObject& fields) {
	EarlierReply out;
	int64_t v = 0;
	out.answered = true;
	if (getIntField(fields, "err", &v)) {
		out.err = static_cast<int>(v);
	}
	if (getIntField(fields, "fid", &v) && v >= 0) {
		out.fid = static_cast<uint32_t>(v);
	}
	if (getIntField(fields, "size", &v) && v >= 0) {
		out.size = static_cast<uint32_t>(v);
	}
	return out;
}

// Sends one request and waits for the reply with its msgId. When `earlierMsgId` is non-zero (a retry), a reply to
// that earlier try, which the firmware sends first, goes into `earlierOut` and the wait goes on for this try's own.
// Anything else (other SysEx, stale replies, a matching msgId with another verb) is skipped.
//
// `pendingWriteOpens` holds the msgIds of write opens still waiting for a reply. A reply to one of them, whichever
// request is waiting, goes into `strayFids` when it opened a file. When this request's own reply comes, every
// earlier reply has come (the firmware answers in order), so nothing is pending any more.
bool sendAndAwaitReply(SysexLink& link, uint8_t msgId, std::string_view reqJson, std::string_view expectedVerb,
                       const uint8_t* binary, size_t binaryLen, std::chrono::milliseconds timeout,
                       ParsedReply& parsedOut, JsonObject& fieldsOut, bool& timedOutOut, std::string& errorOut,
                       uint8_t earlierMsgId, EarlierReply& earlierOut, std::vector<uint8_t>& pendingWriteOpens,
                       std::vector<uint32_t>& strayFids) {
	timedOutOut = false;
	errorOut.clear();
	// This msgId is being reused: an older request that had it can no longer be told apart.
	std::erase(pendingWriteOpens, msgId);

	const auto frame = buildRequestFrame(msgId, reqJson, binary, binaryLen);
	if (frame.size() > kMaxInboundSysexBytes) {
		errorOut = "smSysex request exceeds 1024-byte firmware limit (" + std::to_string(frame.size()) + " bytes)";
		return false;
	}
	if (!link.send(frame.data(), frame.size(), &errorOut)) {
		if (errorOut.empty()) {
			errorOut = "failed to send smSysex request";
		}
		return false;
	}

	const auto deadline = std::chrono::steady_clock::now() + timeout;
	while (true) {
		const auto now = std::chrono::steady_clock::now();
		const auto remaining = (now < deadline)
		                           ? std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now)
		                           : std::chrono::milliseconds(0);
		std::vector<uint8_t> raw;
		std::string recvErr;
		if (!link.receive(raw, remaining, &recvErr)) {
			if (!recvErr.empty()) {
				errorOut = recvErr;
				return false;
			}
			timedOutOut = true;
			errorOut = "timed out waiting for " + std::string(expectedVerb) + " reply";
			return false;
		}
		ParsedReply reply = parseReplyFrame(raw.data(), raw.size());
		if (reply.ok && reply.command == kCmdJsonReply
		    && std::find(pendingWriteOpens.begin(), pendingWriteOpens.end(), reply.msgId) != pendingWriteOpens.end()) {
			MiniJsonParser strayParser(reply.json);
			std::string strayVerb;
			JsonObject strayFields;
			if (strayParser.parseTopLevel(strayVerb, strayFields) && strayVerb == "^open") {
				std::erase(pendingWriteOpens, reply.msgId);
				int64_t err = -1;
				int64_t fid = 0;
				if (getIntField(strayFields, "err", &err) && err == kFrOk && getIntField(strayFields, "fid", &fid)
				    && fid > 0) {
					strayFids.push_back(static_cast<uint32_t>(fid));
				}
			}
		}
		const bool ours = reply.ok && reply.command == kCmdJsonReply && reply.msgId == msgId;
		const bool earlier = reply.ok && reply.command == kCmdJsonReply && earlierMsgId != 0
		                     && reply.msgId == earlierMsgId && !earlierOut.answered;
		std::string verb;
		JsonObject fields;
		bool parsedOk = false;
		if (ours || earlier) {
			MiniJsonParser parser(reply.json);
			parsedOk = parser.parseTopLevel(verb, fields);
			if (ours && !parsedOk) {
				errorOut = "malformed JSON in " + std::string(expectedVerb) + " reply";
				return false;
			}
		}
		if (earlier && parsedOk && verb == expectedVerb) {
			earlierOut = earlierFrom(fields);
		}
		if (!ours || verb != expectedVerb) {
			// Unrelated SysEx, a stale reply, or an earlier try's answer: keep waiting until the deadline.
			if (std::chrono::steady_clock::now() >= deadline) {
				timedOutOut = true;
				errorOut = "timed out waiting for " + std::string(expectedVerb) + " reply";
				return false;
			}
			continue;
		}
		pendingWriteOpens.clear();
		parsedOut = std::move(reply);
		fieldsOut = std::move(fields);
		return true;
	}
}

} // namespace

std::string formatFresult(int err) {
	const char* name = nullptr;
	switch (err) {
	case kFrOk:
		name = "FR_OK";
		break;
	case kFrDiskErr:
		name = "FR_DISK_ERR";
		break;
	case kFrIntErr:
		name = "FR_INT_ERR";
		break;
	case kFrNotReady:
		name = "FR_NOT_READY";
		break;
	case kFrNoFile:
		name = "FR_NO_FILE";
		break;
	case kFrNoPath:
		name = "FR_NO_PATH";
		break;
	case kFrInvalidName:
		name = "FR_INVALID_NAME";
		break;
	case kFrDenied:
		name = "FR_DENIED";
		break;
	case kFrExist:
		name = "FR_EXIST";
		break;
	case kFrInvalidObject:
		name = "FR_INVALID_OBJECT";
		break;
	case kFrWriteProtected:
		name = "FR_WRITE_PROTECTED";
		break;
	case kFrInvalidDrive:
		name = "FR_INVALID_DRIVE";
		break;
	case kFrNotEnabled:
		name = "FR_NOT_ENABLED";
		break;
	case kFrNoFilesystem:
		name = "FR_NO_FILESYSTEM";
		break;
	case kFrMkfsAborted:
		name = "FR_MKFS_ABORTED";
		break;
	case kFrTimeout:
		name = "FR_TIMEOUT";
		break;
	case kFrLocked:
		name = "FR_LOCKED";
		break;
	case kFrNotEnoughCore:
		name = "FR_NOT_ENOUGH_CORE";
		break;
	case kFrTooManyOpenFiles:
		name = "FR_TOO_MANY_OPEN_FILES";
		break;
	case kFrInvalidParameter:
		name = "FR_INVALID_PARAMETER";
		break;
	default:
		name = "FR_UNKNOWN";
		break;
	}
	return std::string(name) + " (" + std::to_string(err) + ")";
}

std::vector<uint8_t> pack8to7(const uint8_t* data, size_t len) {
	std::vector<uint8_t> out;
	if (data == nullptr || len == 0) {
		return out;
	}
	const size_t fullGroups = len / 7;
	const size_t rem = len % 7;
	out.reserve(fullGroups * 8 + (rem > 0 ? rem + 1 : 0));

	for (size_t i = 0; i < len; i += 7) {
		const size_t n = std::min<size_t>(7, len - i);
		uint8_t hiBits = 0;
		for (size_t j = 0; j < n; ++j) {
			if ((data[i + j] & 0x80u) != 0) {
				hiBits |= static_cast<uint8_t>(1u << j);
			}
		}
		out.push_back(hiBits);
		for (size_t j = 0; j < n; ++j) {
			out.push_back(static_cast<uint8_t>(data[i + j] & 0x7Fu));
		}
	}
	return out;
}

std::vector<uint8_t> unpack7to8(const uint8_t* data, size_t len) {
	std::vector<uint8_t> out;
	if (data == nullptr || len < 2) {
		return out;
	}
	const size_t fullGroups = len / 8;
	const size_t rem = len % 8;
	out.reserve(fullGroups * 7 + (rem > 1 ? rem - 1 : 0));

	for (size_t i = 0; i < len; i += 8) {
		const size_t avail = len - i;
		if (avail < 2) {
			break;
		}
		const size_t n = std::min<size_t>(7, avail - 1);
		const uint8_t hiBits = data[i];
		for (size_t j = 0; j < n; ++j) {
			uint8_t b = static_cast<uint8_t>(data[i + 1 + j] & 0x7Fu);
			if ((hiBits & static_cast<uint8_t>(1u << j)) != 0) {
				b |= 0x80u;
			}
			out.push_back(b);
		}
	}
	return out;
}

std::string escapeJsonString(std::string_view s) {
	std::string out;
	out.reserve(s.size() + 4);
	for (unsigned char c : s) {
		switch (c) {
		case '"':
			out += "\\\"";
			break;
		case '\\':
			out += "\\\\";
			break;
		case '\b':
			out += "\\b";
			break;
		case '\f':
			out += "\\f";
			break;
		case '\n':
			out += "\\n";
			break;
		case '\r':
			out += "\\r";
			break;
		case '\t':
			out += "\\t";
			break;
		default:
			if (c < 0x20u) {
				char buf[8];
				std::snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned>(c));
				out += buf;
			}
			else {
				out.push_back(static_cast<char>(c));
			}
			break;
		}
	}
	return out;
}

std::vector<uint8_t> buildRequestFrame(uint8_t msgId, std::string_view json, const uint8_t* binary, size_t binaryLen) {
	std::vector<uint8_t> packed;
	if (binary != nullptr && binaryLen > 0) {
		packed = pack8to7(binary, binaryLen);
	}
	std::vector<uint8_t> frame;
	frame.reserve(7 + json.size() + (binary != nullptr ? 1 + packed.size() : 0) + 1);
	frame.push_back(kSysexStart);
	frame.push_back(kDelugeId0);
	frame.push_back(kDelugeId1);
	frame.push_back(kDelugeId2);
	frame.push_back(kDelugeId3);
	frame.push_back(kCmdJson);
	frame.push_back(static_cast<uint8_t>(msgId & 0x7Fu));
	frame.insert(frame.end(), json.begin(), json.end());
	if (binary != nullptr) {
		frame.push_back(0x00);
		frame.insert(frame.end(), packed.begin(), packed.end());
	}
	frame.push_back(kSysexEnd);
	return frame;
}

ParsedReply parseReplyFrame(const uint8_t* data, size_t len) {
	ParsedReply out;
	if (data == nullptr || len < 9) {
		return out;
	}
	if (data[0] != kSysexStart || data[len - 1] != kSysexEnd) {
		return out;
	}
	if (data[1] != kDelugeId0 || data[2] != kDelugeId1 || data[3] != kDelugeId2 || data[4] != kDelugeId3) {
		return out;
	}
	const uint8_t cmd = data[5];
	if (cmd != kCmdJsonReply && cmd != kCmdJson) {
		return out;
	}
	out.command = cmd;
	out.msgId = data[6];

	size_t sep = len - 1;
	for (size_t i = 7; i + 1 < len; ++i) {
		if (data[i] == 0x00) {
			sep = i;
			break;
		}
	}
	out.json.assign(reinterpret_cast<const char*>(data + 7), sep - 7);
	if (sep < len - 1) {
		out.hasBinary = true;
		out.binary = unpack7to8(data + sep + 1, (len - 1) - (sep + 1));
	}
	out.ok = true;
	return out;
}

SmSysexClient::SmSysexClient(SysexLink& link) : link_(link) {}

bool SmSysexClient::openSession(std::string_view tag, SessionInfo* out, std::chrono::milliseconds timeout,
                                std::string* errorOut) {
	hasSession_ = false;
	const std::string reqJson = "{\"session\":{\"tag\":\"" + escapeJsonString(tag) + "\"}}";
	const auto frame = buildRequestFrame(0, reqJson);
	std::string sendErr;
	if (!link_.send(frame.data(), frame.size(), &sendErr)) {
		if (errorOut != nullptr) {
			*errorOut = sendErr.empty() ? "failed to send session request" : sendErr;
		}
		return false;
	}

	const auto deadline = std::chrono::steady_clock::now() + timeout;
	while (true) {
		const auto now = std::chrono::steady_clock::now();
		const auto remaining = (now < deadline)
		                           ? std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now)
		                           : std::chrono::milliseconds(0);
		std::vector<uint8_t> raw;
		std::string recvErr;
		if (!link_.receive(raw, remaining, &recvErr)) {
			if (errorOut != nullptr) {
				*errorOut = recvErr.empty() ? std::string(kNoFileApiError) : recvErr;
			}
			return false;
		}

		// Firmware's assignSession() uses startDirect() (command 0x04, msgId 0); accept 0x05 too for tolerance.
		const ParsedReply reply = parseReplyFrame(raw.data(), raw.size());
		if (!reply.ok) {
			if (std::chrono::steady_clock::now() >= deadline) {
				if (errorOut != nullptr) {
					*errorOut = std::string(kNoFileApiError);
				}
				return false;
			}
			continue;
		}
		MiniJsonParser parser(reply.json);
		std::string verb;
		JsonObject fields;
		if (!parser.parseTopLevel(verb, fields) || verb != "^session") {
			if (std::chrono::steady_clock::now() >= deadline) {
				if (errorOut != nullptr) {
					*errorOut = std::string(kNoFileApiError);
				}
				return false;
			}
			continue;
		}
		std::string replyTag;
		if (getStringField(fields, "tag", &replyTag) && replyTag != tag) {
			if (std::chrono::steady_clock::now() >= deadline) {
				if (errorOut != nullptr) {
					*errorOut = std::string(kNoFileApiError);
				}
				return false;
			}
			continue;
		}
		int64_t sid = 0;
		int64_t midMin = 0;
		int64_t midMax = 0;
		if (!getIntField(fields, "sid", &sid) || !getIntField(fields, "midMin", &midMin)
		    || !getIntField(fields, "midMax", &midMax) || midMin < 1 || midMax < midMin || midMax > 127) {
			if (errorOut != nullptr) {
				*errorOut = "invalid ^session reply from Deluge";
			}
			return false;
		}

		session_.sid = static_cast<int>(sid);
		session_.midMin = static_cast<uint8_t>(midMin);
		session_.midMax = static_cast<uint8_t>(midMax);
		session_.tag = replyTag.empty() ? std::string(tag) : replyTag;
		nextMid_ = session_.midMin;
		hasSession_ = true;
		if (out != nullptr) {
			*out = session_;
		}
		return true;
	}
}

uint8_t SmSysexClient::nextMsgId() {
	if (!hasSession_) {
		return 1;
	}
	const uint8_t id = nextMid_;
	nextMid_ = (nextMid_ >= session_.midMax) ? session_.midMin : static_cast<uint8_t>(nextMid_ + 1);
	return id;
}

OpenReply SmSysexClient::openFile(std::string_view delugePath, bool forWrite, std::chrono::milliseconds timeout,
                                   uint8_t retryOf) {
	OpenReply out;
	std::string reqJson = "{\"open\":{\"path\":\"" + escapeJsonString(delugePath) + "\"";
	if (forWrite) {
		reqJson += ",\"write\":1";
	}
	reqJson += "}}";

	ParsedReply parsed;
	JsonObject fields;
	out.msgId = nextMsgId();
	if (!sendAndAwaitReply(link_, out.msgId, reqJson, "^open", nullptr, 0, timeout, parsed, fields, out.timedOut,
	                       out.error, retryOf, out.earlier, pendingWriteOpens_, strayWriteFids_)) {
		if (forWrite && out.timedOut) {
			pendingWriteOpens_.push_back(out.msgId);
		}
		return out;
	}
	int64_t fid = 0;
	int64_t size = 0;
	int64_t err = -1;
	if (!getIntField(fields, "err", &err)) {
		out.error = "^open reply missing 'err'";
		return out;
	}
	getIntField(fields, "fid", &fid);
	getIntField(fields, "size", &size);
	out.transportOk = true;
	out.fid = fid >= 0 ? static_cast<uint32_t>(fid) : 0;
	out.size = size >= 0 ? static_cast<uint32_t>(size) : 0;
	out.err = static_cast<int>(err);
	return out;
}

SimpleReply SmSysexClient::closeFile(uint32_t fid, std::chrono::milliseconds timeout, uint8_t retryOf) {
	SimpleReply out;
	const std::string reqJson = "{\"close\":{\"fid\":" + std::to_string(fid) + "}}";

	ParsedReply parsed;
	JsonObject fields;
	out.msgId = nextMsgId();
	if (!sendAndAwaitReply(link_, out.msgId, reqJson, "^close", nullptr, 0, timeout, parsed, fields, out.timedOut,
	                       out.error, retryOf, out.earlier, pendingWriteOpens_, strayWriteFids_)) {
		return out;
	}
	int64_t err = -1;
	if (!getIntField(fields, "err", &err)) {
		out.error = "^close reply missing 'err'";
		return out;
	}
	out.transportOk = true;
	out.err = static_cast<int>(err);
	return out;
}

WriteReply SmSysexClient::writeBlock(uint32_t fid, uint32_t addr, const uint8_t* data, size_t len,
                                     std::chrono::milliseconds timeout, uint8_t retryOf) {
	WriteReply out;
	const std::string reqJson = "{\"write\":{\"fid\":" + std::to_string(fid) + ",\"addr\":" + std::to_string(addr)
	                            + ",\"size\":" + std::to_string(len) + "}}";

	static const uint8_t kEmpty = 0;
	const uint8_t* ptr = (data != nullptr) ? data : &kEmpty;

	ParsedReply parsed;
	JsonObject fields;
	out.msgId = nextMsgId();
	if (!sendAndAwaitReply(link_, out.msgId, reqJson, "^write", ptr, len, timeout, parsed, fields, out.timedOut,
	                       out.error, retryOf, out.earlier, pendingWriteOpens_, strayWriteFids_)) {
		return out;
	}
	int64_t replyFid = 0;
	int64_t replyAddr = 0;
	int64_t replySize = 0;
	int64_t err = -1;
	if (!getIntField(fields, "err", &err) || !getIntField(fields, "size", &replySize)) {
		out.error = "^write reply missing 'err' or 'size'";
		return out;
	}
	getIntField(fields, "fid", &replyFid);
	getIntField(fields, "addr", &replyAddr);
	out.transportOk = true;
	out.fid = replyFid >= 0 ? static_cast<uint32_t>(replyFid) : 0;
	out.addr = replyAddr >= 0 ? static_cast<uint32_t>(replyAddr) : 0;
	out.size = replySize >= 0 ? static_cast<uint32_t>(replySize) : 0;
	out.err = static_cast<int>(err);
	return out;
}

ReadReply SmSysexClient::readBlock(uint32_t fid, uint32_t addr, uint32_t maxLen, std::chrono::milliseconds timeout) {
	ReadReply out;
	const std::string reqJson = "{\"read\":{\"fid\":" + std::to_string(fid) + ",\"addr\":" + std::to_string(addr)
	                            + ",\"size\":" + std::to_string(maxLen) + "}}";

	ParsedReply parsed;
	JsonObject fields;
	out.msgId = nextMsgId();
	if (!sendAndAwaitReply(link_, out.msgId, reqJson, "^read", nullptr, 0, timeout, parsed, fields, out.timedOut,
	                       out.error, 0, out.earlier, pendingWriteOpens_, strayWriteFids_)) {
		return out;
	}
	int64_t replyFid = 0;
	int64_t replyAddr = 0;
	int64_t replySize = 0;
	int64_t err = -1;
	if (!getIntField(fields, "err", &err) || !getIntField(fields, "size", &replySize)) {
		out.error = "^read reply missing 'err' or 'size'";
		return out;
	}
	getIntField(fields, "fid", &replyFid);
	getIntField(fields, "addr", &replyAddr);
	out.transportOk = true;
	out.fid = replyFid >= 0 ? static_cast<uint32_t>(replyFid) : 0;
	out.addr = replyAddr >= 0 ? static_cast<uint32_t>(replyAddr) : 0;
	out.size = replySize >= 0 ? static_cast<uint32_t>(replySize) : 0;
	out.err = static_cast<int>(err);
	out.data = std::move(parsed.binary);
	if (out.data.size() > out.size) {
		out.data.resize(out.size);
	}
	return out;
}

SimpleReply SmSysexClient::deleteFile(std::string_view delugePath, std::chrono::milliseconds timeout,
                                      uint8_t retryOf) {
	SimpleReply out;
	const std::string reqJson = "{\"delete\":{\"path\":\"" + escapeJsonString(delugePath) + "\"}}";

	ParsedReply parsed;
	JsonObject fields;
	out.msgId = nextMsgId();
	if (!sendAndAwaitReply(link_, out.msgId, reqJson, "^delete", nullptr, 0, timeout, parsed, fields, out.timedOut,
	                       out.error, retryOf, out.earlier, pendingWriteOpens_, strayWriteFids_)) {
		return out;
	}
	int64_t err = -1;
	if (!getIntField(fields, "err", &err)) {
		out.error = "^delete reply missing 'err'";
		return out;
	}
	out.transportOk = true;
	out.err = static_cast<int>(err);
	return out;
}

DirReply SmSysexClient::listDir(std::string_view delugePath, uint32_t offset, uint32_t lines,
                                 std::chrono::milliseconds timeout) {
	DirReply out;
	const std::string reqJson = "{\"dir\":{\"path\":\"" + escapeJsonString(delugePath) + "\",\"offset\":"
	                            + std::to_string(offset) + ",\"lines\":" + std::to_string(lines) + "}}";
	ParsedReply parsed;
	JsonObject fields;
	EarlierReply unused;
	out.msgId = nextMsgId();
	if (!sendAndAwaitReply(link_, out.msgId, reqJson, "^dir", nullptr, 0, timeout, parsed, fields, out.timedOut,
	                       out.error, 0, unused, pendingWriteOpens_, strayWriteFids_)) {
		return out;
	}
	int64_t err = -1;
	if (!getIntField(fields, "err", &err)) {
		out.error = "^dir reply missing 'err'";
		return out;
	}
	std::vector<JsonObject> list;
	std::string verb;
	JsonObject again;
	if (MiniJsonParser listParser(parsed.json, &list); !listParser.parseTopLevel(verb, again)) {
		out.error = "malformed ^dir list";
		return out;
	}
	out.listed = list.size();
	for (const JsonObject& obj : list) {
		DirEntry entry;
		int64_t v = 0;
		if (!getStringField(obj, "name", &entry.name)) {
			++out.unparsed;
			continue;
		}
		if (getIntField(obj, "size", &v)) {
			// The firmware writes FILINFO.fsize through an int32 attribute: a file of 2 GiB or more reads negative.
			entry.size = static_cast<uint64_t>(static_cast<uint32_t>(static_cast<int32_t>(v)));
		}
		if (getIntField(obj, "attr", &v)) {
			entry.attr = static_cast<int>(v);
		}
		out.entries.push_back(std::move(entry));
	}
	out.transportOk = true;
	out.err = static_cast<int>(err);
	return out;
}

SimpleReply SmSysexClient::ping(std::chrono::milliseconds timeout, uint8_t retryOf) {
	SimpleReply out;
	ParsedReply parsed;
	JsonObject fields;
	out.msgId = nextMsgId();
	if (!sendAndAwaitReply(link_, out.msgId, "{\"ping\":{}}", "^ping", nullptr, 0, timeout, parsed, fields,
	                       out.timedOut, out.error, retryOf, out.earlier, pendingWriteOpens_, strayWriteFids_)) {
		return out;
	}
	out.transportOk = true;
	out.err = kFrOk;
	return out;
}

std::vector<uint32_t> SmSysexClient::takeStrayWriteFids() {
	std::vector<uint32_t> out;
	out.swap(strayWriteFids_);
	return out;
}

} // namespace deluge::engine::send
