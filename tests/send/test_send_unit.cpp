// C++ unit tests for smSysex packing, framing, UDP link, and the Deluge file sender (E48, spec-v2 §7.1-§7.3), with
// samples (E55, §13.5).

#include "send/link.h"
#include "send/sender.h"
#include "send/smsysex.h"
#include "send/udp_link.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <filesystem>
#include <fstream>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <unistd.h>
#include <vector>

namespace snd = deluge::engine::send;

namespace {

int gFailures = 0;

#define CHECK(cond)                                                                                                    \
	do {                                                                                                               \
		if (!(cond)) {                                                                                                 \
			std::fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);                                       \
			++gFailures;                                                                                               \
		}                                                                                                              \
	} while (0)

// Minimal in-memory fake Deluge smSysex responder with fault injection for deterministic unit tests.
class MockDelugeLink final : public snd::SysexLink {
public:
	struct Faults {
		bool ignoreSession = false;
		int dropWriteAttempt = -1;     // 0-based write call index to drop (no reply)
		int shortWriteAttempt = -1;    // 0-based write call index to return short size
		uint32_t shortWriteSize = 100; // size returned on short write
		bool alwaysShortWrite = false;
		bool alwaysDropWrite = false;
		int failWriteWithErr = 0; // non-zero FRESULT returned on write
		bool failDelete = false;
		bool dropClose = false;
		bool dropWriteOpenReply = false; // `open` with write: 1 creates the file but never replies
		// The verb ("open_w", "open_r", "close", "write", "delete") runs, but its reply is held until the next request
		// arrives and then sent before that request's (late: the firmware answers in order), or never sent (lost).
		std::string lateReplyVerb;
		int lateReplies = 0;
		std::string lostReplyVerb;
		int lostReplies = 0;
		// A reply with the request's msgId but another verb, sent before the real reply.
		bool wrongVerbSameMsgId = false;
		// Write opens from this 0-based try on fail with FR_DENIED and create nothing (-1: never).
		int failWriteOpenFromTry = -1;
		bool useJsonReplyForSession = false; // firmware uses 0x04/msgId 0; test both
		// `close` of this fid answers FR_DISK_ERR and leaves the handle open (0: never).
		uint32_t failCloseFid = 0;
		int dropDirReplies = 0;     // this many `dir` requests get no reply
		size_t maxDirReplyBytes = 0; // a longer `dir` reply is dropped whole, as over DIN (0: no limit)
		std::vector<std::string> hideFromDir; // names `dir` leaves out, though the files are there
		bool unparsableDirEntry = false;      // each `dir` list starts with an entry that has no name
		// After an `open` for reading of this path answers "no file", the file appears (the Deluge recorded it).
		std::string appearsAfterProbe;
	};

	Faults faults;
	std::map<std::string, std::vector<uint8_t>> files;
	std::vector<uint8_t> seenRequestMsgIds; // msgIds used after session open
	std::vector<std::string> log;           // verbs handled in order
	int writeCalls = 0;
	int deleteCalls = 0;
	int closeCalls = 0;
	int sessionCalls = 0;
	int writeOpenCalls = 0;
	int dirCalls = 0;
	bool injectNoiseBeforeReply = false;

	struct OpenFile {
		std::string path;
		bool forWrite = false;
		std::vector<uint8_t> buf;
		bool open = true;
	};
	uint32_t nextFid = 1;
	std::map<uint32_t, OpenFile> openFiles;
	std::deque<std::vector<uint8_t>> replies;
	std::deque<std::vector<uint8_t>> heldReplies;

	// Queues a verb's reply, holding or dropping it as the faults say.
	void reply(const std::string& kind, std::vector<uint8_t> frame) {
		if (kind == faults.lateReplyVerb && faults.lateReplies > 0) {
			--faults.lateReplies;
			heldReplies.push_back(std::move(frame));
			return;
		}
		if (kind == faults.lostReplyVerb && faults.lostReplies > 0) {
			--faults.lostReplies;
			return;
		}
		replies.push_back(std::move(frame));
	}

	int openWriteHandles() const {
		int n = 0;
		for (const auto& [fid, f] : openFiles) {
			n += (f.open && f.forWrite) ? 1 : 0;
		}
		return n;
	}

	static std::string extractStr(const std::string& json, const std::string& key) {
		const std::string pat = "\"" + key + "\":\"";
		const size_t pos = json.find(pat);
		if (pos == std::string::npos) {
			return {};
		}
		std::string out;
		for (size_t i = pos + pat.size(); i < json.size(); ++i) {
			if (json[i] == '\\' && i + 1 < json.size()) {
				out.push_back(json[++i]);
			}
			else if (json[i] == '"') {
				break;
			}
			else {
				out.push_back(json[i]);
			}
		}
		return out;
	}

	static int extractInt(const std::string& json, const std::string& key, int def = 0) {
		const std::string pat = "\"" + key + "\":";
		const size_t pos = json.find(pat);
		if (pos == std::string::npos) {
			return def;
		}
		return std::atoi(json.c_str() + pos + pat.size());
	}

	std::vector<uint8_t> makeReply(uint8_t cmd, uint8_t msgId, const std::string& json,
	                               const std::vector<uint8_t>* binary = nullptr) {
		std::vector<uint8_t> frame = {snd::kSysexStart, snd::kDelugeId0, snd::kDelugeId1, snd::kDelugeId2,
		                              snd::kDelugeId3,  cmd,             msgId};
		frame.insert(frame.end(), json.begin(), json.end());
		if (binary != nullptr) {
			frame.push_back(0x00);
			auto packed = snd::pack8to7(binary->data(), binary->size());
			frame.insert(frame.end(), packed.begin(), packed.end());
		}
		frame.push_back(snd::kSysexEnd);
		return frame;
	}

	bool send(const uint8_t* data, size_t len, std::string* /*errorOut*/) override {
		// Enforce firmware's 1024-byte inbound sysex buffer limit.
		CHECK(len <= snd::kMaxInboundSysexBytes);
		CHECK(len >= 9);
		CHECK(data[0] == snd::kSysexStart && data[len - 1] == snd::kSysexEnd);
		CHECK(data[5] == snd::kCmdJson);
		// Every interior byte must be 7-bit clean.
		for (size_t i = 1; i + 1 < len; ++i) {
			CHECK((data[i] & 0x80u) == 0);
		}
		const uint8_t msgId = data[6];

		// Split JSON and optional 0x00 + packed payload.
		size_t sep = len - 1;
		for (size_t i = 7; i + 1 < len; ++i) {
			if (data[i] == 0x00) {
				sep = i;
				break;
			}
		}
		const std::string json(reinterpret_cast<const char*>(data + 7), sep - 7);
		std::vector<uint8_t> bin;
		if (sep < len - 1) {
			bin = snd::unpack7to8(data + sep + 1, (len - 1) - (sep + 1));
		}

		// A held (late) reply goes out before anything this request causes.
		while (!heldReplies.empty()) {
			replies.push_back(std::move(heldReplies.front()));
			heldReplies.pop_front();
		}
		if (faults.wrongVerbSameMsgId) {
			replies.push_back(makeReply(snd::kCmdJsonReply, msgId, "{\"^ping\":{}}"));
		}

		if (injectNoiseBeforeReply) {
			// Unrelated sysex (different msgId + non-Deluge sysex) that the client must ignore.
			replies.push_back({0xF0, 0x7E, 0x7F, 0x06, 0x02, 0xF7});
			replies.push_back(makeReply(snd::kCmdJsonReply, 0x7F, "{\"^ping\":{}}"));
		}

		if (json.find("{\"session\":") == 0) {
			++sessionCalls;
			log.push_back("session");
			if (faults.ignoreSession) {
				return true;
			}
			const std::string tag = extractStr(json, "tag");
			const std::string body = "{\"^session\": {\n\"sid\": 2,\n\"tag\": \"" + tag
			                         + "\",\n\"midBase\": 16,\n\"midMin\": 17,\n\"midMax\": 23}}";
			const uint8_t cmd = faults.useJsonReplyForSession ? snd::kCmdJsonReply : snd::kCmdJson;
			const uint8_t replyMid = faults.useJsonReplyForSession ? msgId : 0;
			replies.push_back(makeReply(cmd, replyMid, body));
			return true;
		}

		seenRequestMsgIds.push_back(msgId);

		if (json.find("{\"open\":") == 0) {
			const std::string path = extractStr(json, "path");
			const int forWrite = extractInt(json, "write", 0);
			log.push_back(std::string(forWrite ? "open_w:" : "open_r:") + path);
			if (forWrite) {
				const int tryIndex = writeOpenCalls++;
				if (faults.failWriteOpenFromTry >= 0 && tryIndex >= faults.failWriteOpenFromTry) {
					reply("open_w", makeReply(snd::kCmdJsonReply, msgId,
					                          "{\"^open\": {\n\"fid\": 0,\n\"size\": 0,\n\"err\": 7}}"));
					return true;
				}
				const uint32_t fid = nextFid++;
				files[path].clear();
				openFiles[fid] = OpenFile{path, true, {}, true};
				if (faults.dropWriteOpenReply) {
					return true;
				}
				const std::string body =
				    "{\"^open\": {\n\"fid\": " + std::to_string(fid) + ",\n\"size\": 0,\n\"err\": 0}}";
				reply("open_w", makeReply(snd::kCmdJsonReply, msgId, body));
			}
			else {
				auto it = files.find(path);
				if (it == files.end()) {
					const std::string body = "{\"^open\": {\n\"fid\": 0,\n\"size\": 0,\n\"err\": 4}}";
					reply("open_r", makeReply(snd::kCmdJsonReply, msgId, body));
					if (!faults.appearsAfterProbe.empty() && path == faults.appearsAfterProbe) {
						files[path] = std::vector<uint8_t>(321, 0x5A);
						faults.appearsAfterProbe.clear();
					}
				}
				else {
					const uint32_t fid = nextFid++;
					openFiles[fid] = OpenFile{path, false, it->second, true};
					const std::string body = "{\"^open\": {\n\"fid\": " + std::to_string(fid) + ",\n\"size\": "
					                         + std::to_string(it->second.size()) + ",\n\"err\": 0}}";
					reply("open_r", makeReply(snd::kCmdJsonReply, msgId, body));
				}
			}
			return true;
		}

		if (json.find("{\"close\":") == 0) {
			++closeCalls;
			const uint32_t fid = static_cast<uint32_t>(extractInt(json, "fid", 0));
			log.push_back("close:" + std::to_string(fid));
			if (faults.dropClose) {
				return true;
			}
			int err = snd::kFrOk;
			auto it = openFiles.find(fid);
			if (faults.failCloseFid != 0 && fid == faults.failCloseFid) {
				err = 1; // FR_DISK_ERR
			}
			else if (it == openFiles.end() || !it->second.open) {
				err = snd::kFrInvalidObject;
			}
			else {
				if (it->second.forWrite) {
					files[it->second.path] = it->second.buf;
				}
				it->second.open = false;
			}
			const std::string body =
			    "{\"^close\": {\n\"fid\": " + std::to_string(fid) + ",\n\"err\": " + std::to_string(err) + "}}";
			reply("close", makeReply(snd::kCmdJsonReply, msgId, body));
			return true;
		}

		if (json.find("{\"write\":") == 0) {
			const int attempt = writeCalls++;
			const uint32_t fid = static_cast<uint32_t>(extractInt(json, "fid", 0));
			const uint32_t addr = static_cast<uint32_t>(extractInt(json, "addr", 0));
			log.push_back("write:" + std::to_string(addr) + ":" + std::to_string(bin.size()));

			if (faults.alwaysDropWrite || attempt == faults.dropWriteAttempt) {
				return true; // silent timeout
			}
			if (faults.failWriteWithErr != 0) {
				const std::string body = "{\"^write\": {\n\"fid\": " + std::to_string(fid)
				                         + ",\n\"addr\": " + std::to_string(addr) + ",\n\"size\": 0,\n\"err\": "
				                         + std::to_string(faults.failWriteWithErr) + "}}";
				replies.push_back(makeReply(snd::kCmdJsonReply, msgId, body));
				return true;
			}

			size_t written = bin.size();
			if (faults.alwaysShortWrite || attempt == faults.shortWriteAttempt) {
				written = std::min<size_t>(written, faults.shortWriteSize);
			}
			auto it = openFiles.find(fid);
			if (it == openFiles.end() || !it->second.open) {
				const std::string body = "{\"^write\": {\n\"fid\": " + std::to_string(fid)
				                         + ",\n\"addr\": " + std::to_string(addr) + ",\n\"size\": 0,\n\"err\": 12}}";
				replies.push_back(makeReply(snd::kCmdJsonReply, msgId, body));
				return true;
			}
			if (addr + written > it->second.buf.size()) {
				it->second.buf.resize(addr + written);
			}
			std::memcpy(it->second.buf.data() + addr, bin.data(), written);
			files[it->second.path] = it->second.buf;
			const std::string body = "{\"^write\": {\n\"fid\": " + std::to_string(fid)
			                         + ",\n\"addr\": " + std::to_string(addr)
			                         + ",\n\"size\": " + std::to_string(written) + ",\n\"err\": 0}}";
			reply("write", makeReply(snd::kCmdJsonReply, msgId, body));
			return true;
		}

		if (json.find("{\"read\":") == 0) {
			const uint32_t fid = static_cast<uint32_t>(extractInt(json, "fid", 0));
			const uint32_t addr = static_cast<uint32_t>(extractInt(json, "addr", 0));
			const uint32_t reqSize = static_cast<uint32_t>(extractInt(json, "size", 512));
			log.push_back("read:" + std::to_string(addr));
			auto it = openFiles.find(fid);
			if (it == openFiles.end() || !it->second.open) {
				std::vector<uint8_t> empty;
				const std::string body = "{\"^read\": {\n\"fid\": " + std::to_string(fid)
				                         + ",\n\"addr\": " + std::to_string(addr) + ",\n\"size\": 0,\n\"err\": 12}}";
				replies.push_back(makeReply(snd::kCmdJsonReply, msgId, body, &empty));
				return true;
			}
			std::vector<uint8_t> chunk;
			if (addr < it->second.buf.size()) {
				const size_t avail = it->second.buf.size() - addr;
				const size_t n = std::min<size_t>(avail, reqSize);
				chunk.assign(it->second.buf.begin() + addr, it->second.buf.begin() + addr + n);
			}
			const std::string body = "{\"^read\": {\n\"fid\": " + std::to_string(fid)
			                         + ",\n\"addr\": " + std::to_string(addr)
			                         + ",\n\"size\": " + std::to_string(chunk.size()) + ",\n\"err\": 0}}";
			replies.push_back(makeReply(snd::kCmdJsonReply, msgId, body, &chunk));
			return true;
		}

		if (json.find("{\"dir\":") == 0) {
			// As smSysex::getDirEntries answers: a folder's entries (files, then subfolders, as FAT holds them in no
			// set order) from `offset`, at most 25.
			++dirCalls;
			const std::string path = extractStr(json, "path");
			const int offset = extractInt(json, "offset", 0);
			const int lines = std::min(extractInt(json, "lines", 20), 25);
			log.push_back("dir:" + path + ":" + std::to_string(offset));
			if (faults.dropDirReplies > 0) {
				--faults.dropDirReplies;
				return true;
			}
			// FAT finds a folder whatever the case.
			const auto upper = [](std::string t) {
				for (char& c : t) {
					c = static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
				}
				return t;
			};
			const std::string prefix = path == "/" ? "/" : path + "/";
			std::vector<std::pair<std::string, std::pair<size_t, int>>> entries;
			for (const auto& [filePath, bytes] : files) {
				if (upper(filePath).rfind(upper(prefix), 0) != 0) {
					continue;
				}
				const std::string rest = filePath.substr(prefix.size());
				const size_t slash = rest.find('/');
				if (slash == std::string::npos) {
					if (std::find(faults.hideFromDir.begin(), faults.hideFromDir.end(), rest)
					    == faults.hideFromDir.end()) {
						entries.push_back({rest, {bytes.size(), 0x20}});
					}
				}
				else if (std::none_of(entries.begin(), entries.end(),
				                      [&](const auto& e) { return e.first == rest.substr(0, slash); })) {
					entries.push_back({rest.substr(0, slash), {0, 0x10}});
				}
			}
			const int err = entries.empty() && path != "/" ? snd::kFrNoPath : snd::kFrOk;
			std::string body = "{\"^dir\": {\n\"list\": [";
			if (faults.unparsableDirEntry && err == snd::kFrOk) {
				body += "\n{\"size\": 7, \"attr\": 32},";
			}
			for (int i = offset; err == snd::kFrOk && i < static_cast<int>(entries.size()) && i < offset + lines; ++i) {
				body += std::string(i == offset ? "" : ",") + "\n{\"name\": \"" + entries[i].first
				        + "\", \"size\": " + std::to_string(entries[i].second.first)
				        + ", \"date\": 23140, \"time\": 0, \"attr\": " + std::to_string(entries[i].second.second)
				        + "}";
			}
			body += "],\n\"err\": " + std::to_string(err) + "}}";
			std::vector<uint8_t> frame = makeReply(snd::kCmdJsonReply, msgId, body);
			if (faults.maxDirReplyBytes != 0 && frame.size() > faults.maxDirReplyBytes) {
				return true;
			}
			reply("dir", std::move(frame));
			return true;
		}

		if (json.find("{\"ping\":") == 0) {
			log.push_back("ping");
			reply("ping", makeReply(snd::kCmdJsonReply, msgId, "{\"^ping\": {}}"));
			return true;
		}

		if (json.find("{\"delete\":") == 0) {
			++deleteCalls;
			const std::string path = extractStr(json, "path");
			log.push_back("delete:" + path);
			int err = snd::kFrOk;
			if (faults.failDelete) {
				err = snd::kFrDiskErr;
			}
			else {
				auto it = files.find(path);
				if (it == files.end()) {
					err = snd::kFrNoFile;
				}
				else {
					files.erase(it);
				}
			}
			const std::string body = "{\"^delete\": {\n\"err\": " + std::to_string(err) + "}}";
			reply("delete", makeReply(snd::kCmdJsonReply, msgId, body));
			return true;
		}

		return true;
	}

	bool receive(std::vector<uint8_t>& out, std::chrono::milliseconds /*timeout*/,
	             std::string* /*errorOut*/) override {
		if (replies.empty()) {
			return false; // immediate simulated timeout
		}
		out = std::move(replies.front());
		replies.pop_front();
		return true;
	}
};

void testPackUnpack7in8() {
	// Empty
	CHECK(snd::pack8to7(nullptr, 0).empty());
	CHECK(snd::unpack7to8(nullptr, 0).empty());

	// Known bit-order vector matching firmware/src/deluge/util/pack.c and smsysex.cpp:
	// bit j of hiBits is MSB of input byte j (j=0..6).
	const uint8_t vec7[7] = {0x80, 0x01, 0x82, 0x03, 0x84, 0x05, 0xFF};
	const auto packed7 = snd::pack8to7(vec7, 7);
	CHECK(packed7.size() == 8);
	// hiBits = (1<<0) | (1<<2) | (1<<4) | (1<<6) = 0x01 | 0x04 | 0x10 | 0x40 = 0x55
	CHECK(packed7[0] == 0x55);
	CHECK(packed7[1] == 0x00 && packed7[2] == 0x01 && packed7[3] == 0x02 && packed7[4] == 0x03 && packed7[5] == 0x04
	      && packed7[6] == 0x05 && packed7[7] == 0x7F);
	const auto unpacked7 = snd::unpack7to8(packed7.data(), packed7.size());
	CHECK(unpacked7.size() == 7);
	CHECK(std::memcmp(unpacked7.data(), vec7, 7) == 0);

	// Exhaustive lengths 1..520 covering all byte values 0x00..0xFF and all mod-7 remainders.
	for (size_t len : {size_t{1}, size_t{2}, size_t{3}, size_t{6}, size_t{7}, size_t{8}, size_t{13}, size_t{14},
	                   size_t{15}, size_t{256}, size_t{511}, size_t{512}, size_t{513}}) {
		std::vector<uint8_t> src(len);
		for (size_t i = 0; i < len; ++i) {
			src[i] = static_cast<uint8_t>((i * 37u + 13u) & 0xFFu);
		}
		const auto packed = snd::pack8to7(src.data(), src.size());
		const size_t expectedPacked = (len / 7) * 8 + ((len % 7) ? (len % 7 + 1) : 0);
		CHECK(packed.size() == expectedPacked);
		for (uint8_t b : packed) {
			CHECK((b & 0x80u) == 0);
		}
		const auto back = snd::unpack7to8(packed.data(), packed.size());
		CHECK(back == src);
	}

	// Lone high-bits byte (weird trailing 1 byte) unpacks cleanly without crash.
	const uint8_t lone[1] = {0x7F};
	CHECK(snd::unpack7to8(lone, 1).empty());
}

void testKeepBothNamesAndPathNormalization() {
	CHECK(snd::keepBothCandidate("SYNTHS/Bass.XML", 2) == "SYNTHS/Bass 2.XML");
	CHECK(snd::keepBothCandidate("SYNTHS/Bass.XML", 3) == "SYNTHS/Bass 3.XML");
	CHECK(snd::keepBothCandidate("SYNTHS/GENERATIVE/GEN Sine Sub.XML", 2) == "SYNTHS/GENERATIVE/GEN Sine Sub 2.XML");
	CHECK(snd::keepBothCandidate("SYNTHS/My.Patch.xml", 4) == "SYNTHS/My.Patch 4.xml");
	CHECK(snd::keepBothCandidate("SYNTHS/NOEXT", 2) == "SYNTHS/NOEXT 2");
	CHECK(snd::keepBothCandidate("SYNTHS/dir.with.dot/NOEXT", 2) == "SYNTHS/dir.with.dot/NOEXT 2");

	std::string norm;
	std::string err;
	CHECK(snd::normalizeCardPath("/SYNTHS/Foo.XML", &norm, &err) && norm == "SYNTHS/Foo.XML");
	CHECK(snd::normalizeCardPath("SYNTHS/Foo.XML", &norm, &err) && norm == "SYNTHS/Foo.XML");
	CHECK(!snd::normalizeCardPath("", &norm, &err));
	CHECK(!snd::normalizeCardPath("SYNTHS/../SECRET.XML", &norm, &err));
	CHECK(!snd::normalizeCardPath("SYNTHS\\Foo.XML", &norm, &err));
	CHECK(!snd::normalizeCardPath("SYNTHS/Caf\xC3\xA9.XML", &norm, &err));
}

void testSuccessfulSendAndSessionMessageIds() {
	MockDelugeLink mock;
	mock.injectNoiseBeforeReply = true;

	// 1200 bytes -> 3 write blocks (512 + 512 + 176), including high-bit binary bytes.
	std::vector<uint8_t> payload(1200);
	for (size_t i = 0; i < payload.size(); ++i) {
		payload[i] = static_cast<uint8_t>(i & 0xFFu);
	}

	std::vector<uint64_t> progress;
	snd::SendOptions opts;
	opts.onClash = snd::ClashPolicy::Fail;
	opts.timeout = std::chrono::milliseconds(50);
	opts.onProgress = [&](const snd::SendProgress& p) {
		CHECK(p.totalBytes == payload.size());
		progress.push_back(p.doneBytes);
	};

	const auto res = snd::sendBytes(mock, "SYNTHS/Test.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(res.delugePath == "SYNTHS/Test.XML");
	CHECK(res.bytesSent == payload.size());
	CHECK(mock.files["/SYNTHS/Test.XML"] == payload);
	CHECK(progress.size() == 3);
	CHECK(progress[0] == 512 && progress[1] == 1024 && progress[2] == 1200);

	// Every request after session open must use an ID in the session's [midMin=17, midMax=23] range.
	CHECK(!mock.seenRequestMsgIds.empty());
	for (uint8_t mid : mock.seenRequestMsgIds) {
		CHECK(mid >= 17 && mid <= 23);
	}

	// Verify readFile round-trips the uploaded bytes through smSysex read.
	std::vector<uint8_t> readBack;
	std::string err;
	CHECK(snd::readFile(mock, "SYNTHS/Test.XML", &readBack, std::chrono::milliseconds(50), &err));
	CHECK(readBack == payload);
}

void testNoReplyToSessionGivesNoFileApiError() {
	MockDelugeLink mock;
	mock.faults.ignoreSession = true;

	const std::string data = "<sound/>";
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/A.XML", reinterpret_cast<const uint8_t*>(data.data()), data.size(),
	                                opts);
	CHECK(res.status == snd::SendStatus::Error);
	CHECK(res.error == snd::kNoFileApiError);
	CHECK(mock.sessionCalls == 1);
}

void testShortWriteRetriesOnceAndSucceeds() {
	MockDelugeLink mock;
	mock.faults.shortWriteAttempt = 1; // second block returns short size on first try
	mock.faults.shortWriteSize = 100;

	std::vector<uint8_t> payload(1100);
	for (size_t i = 0; i < payload.size(); ++i) {
		payload[i] = static_cast<uint8_t>((i * 17u) & 0xFFu);
	}

	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/RetryShort.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(mock.writeCalls == 4); // 3 blocks + 1 retry of block 2
	CHECK(mock.deleteCalls == 0);
	CHECK(mock.files["/SYNTHS/RetryShort.XML"] == payload);
}

void testTimeoutRetriesOnceAndSucceeds() {
	MockDelugeLink mock;
	mock.faults.dropWriteAttempt = 0; // first write times out once, retry succeeds

	const std::string data = "<sound>hello</sound>";
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/RetryTimeout.XML", reinterpret_cast<const uint8_t*>(data.data()),
	                                data.size(), opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(mock.writeCalls == 2);
	CHECK(mock.deleteCalls == 0);
	CHECK(mock.files["/SYNTHS/RetryTimeout.XML"].size() == data.size());
}

void testDoubleShortWriteClosesAndDeletesPartialFile() {
	MockDelugeLink mock;
	mock.faults.alwaysShortWrite = true;
	mock.faults.shortWriteSize = 128;

	std::vector<uint8_t> payload(600, 0x41);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/PartialShort.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Error);
	CHECK(mock.writeCalls == 2); // initial + 1 retry
	CHECK(mock.closeCalls == 1);
	CHECK(mock.deleteCalls == 1);
	CHECK(mock.files.find("/SYNTHS/PartialShort.XML") == mock.files.end());
	CHECK(res.error.find("partial file removed") != std::string::npos);
}

void testDoubleTimeoutClosesAndDeletesPartialFile() {
	MockDelugeLink mock;
	mock.faults.alwaysDropWrite = true;

	std::vector<uint8_t> payload(600, 0x42);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/PartialTimeout.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Error);
	CHECK(mock.writeCalls == 2);
	CHECK(mock.closeCalls == 1);
	CHECK(mock.deleteCalls == 1);
	CHECK(mock.files.find("/SYNTHS/PartialTimeout.XML") == mock.files.end());
	CHECK(res.error.find("partial file removed") != std::string::npos);
}

void testDeleteFailureIsReportedWithNamedFresult() {
	MockDelugeLink mock;
	mock.faults.failWriteWithErr = snd::kFrWriteProtected;
	mock.faults.failDelete = true;

	std::vector<uint8_t> payload(100, 0x55);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/DeleteFail.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Error);
	CHECK(res.error.find("FR_WRITE_PROTECTED") != std::string::npos);
	CHECK(res.error.find("FR_DISK_ERR") != std::string::npos);
	CHECK(res.error.find("failed to remove partial file") != std::string::npos);
}

// A write `open` whose replies never come may still have created the file on the Deluge: remove it, since the clash
// check found nothing there.
void testUnansweredWriteOpenDeletesCreatedFile() {
	MockDelugeLink mock;
	mock.faults.dropWriteOpenReply = true;

	std::vector<uint8_t> payload(100, 0x66);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/OpenTimeout.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Error);
	CHECK(mock.deleteCalls == 1);
	CHECK(mock.files.find("/SYNTHS/OpenTimeout.XML") == mock.files.end());
	CHECK(res.error.find("open for write failed") != std::string::npos);
	CHECK(res.error.find("partial file removed") != std::string::npos);
}

// With Replace the file may have been the user's own before the send: an unanswered write `open` leaves it alone.
void testUnansweredWriteOpenWithReplaceDeletesNothing() {
	MockDelugeLink mock;
	mock.files["/SYNTHS/Kept.XML"] = {1, 2, 3};
	mock.faults.dropWriteOpenReply = true;

	std::vector<uint8_t> payload(100, 0x67);
	snd::SendOptions opts;
	opts.onClash = snd::ClashPolicy::Replace;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/Kept.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Error);
	CHECK(mock.deleteCalls == 0);
	CHECK(res.error.find("may have emptied the file") != std::string::npos);
}

// The first close runs but its reply comes after the timeout. The retry's wait takes that late reply, so the send
// succeeds and the file stays (the retry itself finds the handle closed: FR_INVALID_OBJECT).
void testLateCloseReplyKeepsCompleteSend() {
	MockDelugeLink mock;
	mock.faults.lateReplyVerb = "close";
	mock.faults.lateReplies = 1;

	std::vector<uint8_t> payload(700, 0x31);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/LateClose.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(mock.closeCalls == 2);
	CHECK(mock.deleteCalls == 0);
	CHECK(mock.files["/SYNTHS/LateClose.XML"] == payload);
}

// The first close runs and its reply is lost for good: FR_INVALID_OBJECT on the retry means it is closed.
void testLostCloseReplyCountsAsClosed() {
	MockDelugeLink mock;
	mock.faults.lostReplyVerb = "close";
	mock.faults.lostReplies = 1;

	std::vector<uint8_t> payload(300, 0x32);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/LostClose.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(mock.deleteCalls == 0);
	CHECK(mock.files["/SYNTHS/LostClose.XML"] == payload);
}

// The first write `open` runs but its reply is late, so the retry opens a second handle. The sender closes the first
// handle before writing a block. (The mock, like the firmware, writes a write handle's view of the file on close:
// closing the stale handle after the blocks would empty the file.)
void testLateWriteOpenReplyClosesExtraHandleFirst() {
	MockDelugeLink mock;
	mock.faults.lateReplyVerb = "open_w";
	mock.faults.lateReplies = 1;

	std::vector<uint8_t> payload(1100, 0x33);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/LateOpen.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(mock.files["/SYNTHS/LateOpen.XML"] == payload);
	CHECK(mock.openWriteHandles() == 0);
	const auto firstWrite = std::find_if(mock.log.begin(), mock.log.end(),
	                                     [](const std::string& l) { return l.rfind("write:", 0) == 0; });
	const auto closeFirstFid = std::find(mock.log.begin(), mock.log.end(), std::string("close:1"));
	CHECK(closeFirstFid != mock.log.end() && closeFirstFid < firstWrite);
}

// The first write of a block runs but its reply is late: the retry takes it, and the rewrite is harmless.
void testLateWriteReplyIsTaken() {
	MockDelugeLink mock;
	mock.faults.lateReplyVerb = "write";
	mock.faults.lateReplies = 1;

	std::vector<uint8_t> payload(900, 0x34);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/LateWrite.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(mock.files["/SYNTHS/LateWrite.XML"] == payload);
}

// A late reply to the clash check's read `open` leaves no read handle open.
void testLateReadOpenReplyClosesBothHandles() {
	MockDelugeLink mock;
	mock.files["/SYNTHS/Probe.XML"] = {9, 9, 9};
	mock.faults.lateReplyVerb = "open_r";
	mock.faults.lateReplies = 1;

	std::vector<uint8_t> payload(10, 0x35);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/Probe.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Clash);
	for (const auto& [fid, f] : mock.openFiles) {
		CHECK(!f.open);
	}
}

// A reply with this request's msgId but another verb is skipped like other stale traffic.
void testWrongVerbWithSameMsgIdIsSkipped() {
	MockDelugeLink mock;
	mock.faults.wrongVerbSameMsgId = true;

	std::vector<uint8_t> payload(600, 0x36);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/WrongVerb.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(mock.files["/SYNTHS/WrongVerb.XML"] == payload);
}

// A cancel doesn't split a write `open` from its retry. Both tries go unanswered here, so the file the first may
// have created is removed.
void testCancelDuringUnansweredWriteOpenStillRetriesAndDeletes() {
	MockDelugeLink mock;
	mock.faults.dropWriteOpenReply = true;

	std::vector<uint8_t> payload(100, 0x37);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	opts.isCancelled = [&mock]() { return mock.writeOpenCalls > 0; };
	const auto res = snd::sendBytes(mock, "SYNTHS/CancelOpen.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Cancelled); // CancelSend reads as cancelled (spec-v2 §7.2)
	CHECK(res.error.find("cancelled") != std::string::npos);
	CHECK(res.error.find("partial file removed") != std::string::npos);
	CHECK(mock.writeOpenCalls == 2);
	CHECK(mock.deleteCalls == 1);
	CHECK(mock.files.find("/SYNTHS/CancelOpen.XML") == mock.files.end());
}

// Both write `open` replies come late: the retry takes the first's fid, the second's reply comes during the ping that
// follows, and that handle is closed before any block is written.
void testBothWriteOpenRepliesLateLeaveNoHandle() {
	MockDelugeLink mock;
	mock.faults.lateReplyVerb = "open_w";
	mock.faults.lateReplies = 2;

	std::vector<uint8_t> payload(1300, 0x39);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/BothLate.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(mock.openWriteHandles() == 0);
	CHECK(mock.files["/SYNTHS/BothLate.XML"] == payload);
	const auto firstWrite = std::find_if(mock.log.begin(), mock.log.end(),
	                                     [](const std::string& l) { return l.rfind("write:", 0) == 0; });
	const auto closeSecondFid = std::find(mock.log.begin(), mock.log.end(), std::string("close:2"));
	CHECK(closeSecondFid != mock.log.end() && closeSecondFid < firstWrite);
}

// A stray write handle that won't close stops the send before any block: left open, it would write its stale
// directory entry over the sent file. The error says so.
void testStrayWriteHandleThatWontCloseFailsTheSend() {
	MockDelugeLink mock;
	mock.faults.lateReplyVerb = "open_w";
	mock.faults.lateReplies = 2;
	mock.faults.failCloseFid = 2; // the second try's handle, the stray one

	std::vector<uint8_t> payload(1300, 0x3B);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/StrayStuck.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Error);
	CHECK(res.error.find("stray write handle 2") != std::string::npos);
	CHECK(res.error.find("FR_DISK_ERR") != std::string::npos);
	CHECK(res.error.find("still open on the Deluge") != std::string::npos);
	CHECK(std::none_of(mock.log.begin(), mock.log.end(), [](const std::string& l) { return l.rfind("write:", 0) == 0; }));
}

// Cancelled while a write `open` reply is late: every handle either try opened is closed, under Fail and Replace.
void testCancelAfterLateWriteOpenLeavesNoHandle(snd::ClashPolicy policy) {
	MockDelugeLink mock;
	if (policy == snd::ClashPolicy::Replace) {
		mock.files["/SYNTHS/CancelLate.XML"] = {1, 2, 3};
	}
	mock.faults.lateReplyVerb = "open_w";
	mock.faults.lateReplies = 1;

	std::vector<uint8_t> payload(800, 0x3A);
	snd::SendOptions opts;
	opts.onClash = policy;
	opts.timeout = std::chrono::milliseconds(20);
	opts.isCancelled = [&mock]() { return mock.writeOpenCalls > 0; };
	const auto res = snd::sendBytes(mock, "SYNTHS/CancelLate.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Cancelled);
	CHECK(mock.writeOpenCalls == 2);
	CHECK(mock.openWriteHandles() == 0);
	CHECK(mock.files.find("/SYNTHS/CancelLate.XML") == mock.files.end());
	CHECK(res.error.find("partial file removed") != std::string::npos);
}

// The first write `open` ran with its reply lost, then the retry is answered with an error: still remove the file
// the first try created.
void testTimedOutThenFailedWriteOpenDeletesFile() {
	MockDelugeLink mock;
	mock.faults.lostReplyVerb = "open_w";
	mock.faults.lostReplies = 1;
	mock.faults.failWriteOpenFromTry = 1;

	std::vector<uint8_t> payload(100, 0x38);
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/OpenThenDenied.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Error);
	CHECK(res.error.find("FR_DENIED") != std::string::npos);
	CHECK(mock.deleteCalls == 1);
	CHECK(mock.files.find("/SYNTHS/OpenThenDenied.XML") == mock.files.end());
	CHECK(res.error.find("partial file removed") != std::string::npos);
}

void testClashPoliciesFailAskReplaceKeepBoth() {
	MockDelugeLink mock;
	const std::vector<uint8_t> orig = {'O', 'L', 'D'};
	const std::vector<uint8_t> next = {'N', 'E', 'W'};
	mock.files["/SYNTHS/Pad.XML"] = orig;

	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);

	// Fail refuses and preserves existing file.
	opts.onClash = snd::ClashPolicy::Fail;
	auto rFail = snd::sendBytes(mock, "SYNTHS/Pad.XML", next.data(), next.size(), opts);
	CHECK(rFail.status == snd::SendStatus::Clash);
	CHECK(rFail.delugePath == "SYNTHS/Pad.XML");
	CHECK(mock.files["/SYNTHS/Pad.XML"] == orig);

	// Ask reports Clash and preserves existing file.
	opts.onClash = snd::ClashPolicy::Ask;
	auto rAsk = snd::sendBytes(mock, "SYNTHS/Pad.XML", next.data(), next.size(), opts);
	CHECK(rAsk.status == snd::SendStatus::Clash);
	CHECK(rAsk.delugePath == "SYNTHS/Pad.XML");
	CHECK(mock.files["/SYNTHS/Pad.XML"] == orig);

	// KeepBoth picks "Pad 2.XML", then "Pad 3.XML" when "Pad 2.XML" also exists.
	opts.onClash = snd::ClashPolicy::KeepBoth;
	auto rKb2 = snd::sendBytes(mock, "SYNTHS/Pad.XML", next.data(), next.size(), opts);
	CHECK(rKb2.status == snd::SendStatus::Ok);
	CHECK(rKb2.delugePath == "SYNTHS/Pad 2.XML");
	CHECK(mock.files["/SYNTHS/Pad.XML"] == orig);
	CHECK(mock.files["/SYNTHS/Pad 2.XML"] == next);

	auto rKb3 = snd::sendBytes(mock, "SYNTHS/Pad.XML", next.data(), next.size(), opts);
	CHECK(rKb3.status == snd::SendStatus::Ok);
	CHECK(rKb3.delugePath == "SYNTHS/Pad 3.XML");
	CHECK(mock.files["/SYNTHS/Pad 3.XML"] == next);

	// Replace overwrites original path.
	opts.onClash = snd::ClashPolicy::Replace;
	auto rRep = snd::sendBytes(mock, "SYNTHS/Pad.XML", next.data(), next.size(), opts);
	CHECK(rRep.status == snd::SendStatus::Ok);
	CHECK(rRep.delugePath == "SYNTHS/Pad.XML");
	CHECK(mock.files["/SYNTHS/Pad.XML"] == next);
}

// The file loads before the link opens (E61): a bad card folder or path fails without calling the link factory, so
// `deluge-engine send` and serve's SendToDeluge never touch CoreMIDI for it. A good one opens the link once and sends.
void testLoadsBeforeTheLinkOpens() {
	const std::filesystem::path dir =
	    std::filesystem::temp_directory_path() / ("e61-load-" + std::to_string(static_cast<long>(::getpid())));
	std::filesystem::create_directories(dir / "SYNTHS");
	const std::vector<uint8_t> payload(700, 0x42);
	{
		std::ofstream out(dir / "SYNTHS" / "Load.XML", std::ios::binary);
		out.write(reinterpret_cast<const char*>(payload.data()), static_cast<std::streamsize>(payload.size()));
	}
	MockDelugeLink mock;
	int opened = 0;
	const snd::LinkFactory factory = [&](std::string*) -> std::unique_ptr<snd::SysexLink> {
		++opened;
		// A link that forwards to the mock, which outlives it.
		struct Forward final : snd::SysexLink {
			explicit Forward(snd::SysexLink& to) : to_(to) {}
			bool send(const uint8_t* d, size_t n, std::string* e) override { return to_.send(d, n, e); }
			bool receive(std::vector<uint8_t>& o, std::chrono::milliseconds t, std::string* e) override {
				return to_.receive(o, t, e);
			}
			snd::SysexLink& to_;
		};
		return std::make_unique<Forward>(mock);
	};
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);

	const auto noCard = snd::sendCardFileVia(factory, (dir / "no-such-card").string(), "SYNTHS/Load.XML", opts);
	CHECK(noCard.status == snd::SendStatus::Error && noCard.error.find("card folder not found") != std::string::npos);
	const auto noFile = snd::sendCardFileVia(factory, dir.string(), "SYNTHS/Missing.XML", opts);
	CHECK(noFile.status == snd::SendStatus::Error && noFile.error.find("file not found") != std::string::npos);
	const auto badPath = snd::sendCardFileVia(factory, dir.string(), "SYNTHS/../../x.XML", opts);
	CHECK(badPath.status == snd::SendStatus::Error);
	CHECK(opened == 0);
	CHECK(mock.sessionCalls == 0);

	// The factory's own failure is the send's error.
	const snd::LinkFactory failing = [&](std::string* err) -> std::unique_ptr<snd::SysexLink> {
		++opened;
		*err = "no Deluge found (test)";
		return nullptr;
	};
	const auto noLink = snd::sendCardFileVia(failing, dir.string(), "SYNTHS/Load.XML", opts);
	CHECK(noLink.status == snd::SendStatus::Error && noLink.error == "no Deluge found (test)");
	CHECK(opened == 1);

	const auto ok = snd::sendCardFileVia(factory, dir.string(), "/SYNTHS/Load.XML", opts);
	CHECK(ok.status == snd::SendStatus::Ok && ok.delugePath == "SYNTHS/Load.XML");
	CHECK(opened == 2);
	CHECK(mock.files["/SYNTHS/Load.XML"] == payload);
	std::filesystem::remove_all(dir);
}

void testCancelStopsAndDeletesPartialFile() {
	MockDelugeLink mock;
	std::vector<uint8_t> payload(1600, 0x33); // 4 blocks
	bool cancelled = false;
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	opts.onProgress = [&](const snd::SendProgress& p) {
		if (p.doneBytes >= 512) {
			cancelled = true;
		}
	};
	opts.isCancelled = [&] { return cancelled; };

	const auto res = snd::sendBytes(mock, "SYNTHS/CancelMe.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Cancelled);
	CHECK(mock.writeCalls == 1); // stopped after block 1
	CHECK(mock.closeCalls == 1);
	CHECK(mock.deleteCalls == 1);
	CHECK(mock.files.find("/SYNTHS/CancelMe.XML") == mock.files.end());
}

void testUdpLinkLoopbackAndRealtimeStrip() {
	int listenPort = 0;
	int sendPort = 0;
	std::string err;
	CHECK(snd::parseUdpSpec("41001:41002", &listenPort, &sendPort, &err));
	CHECK(listenPort == 41001 && sendPort == 41002);
	CHECK(!snd::parseUdpSpec("bad", &listenPort, &sendPort, &err));
	CHECK(!snd::parseUdpSpec("0:1234", &listenPort, &sendPort, &err));
	CHECK(!snd::parseUdpSpec("1234:70000", &listenPort, &sendPort, &err));

	// Two ephemeral UDP links: a sends to b's bound port.
	snd::UdpLink b;
	CHECK(b.open(0, 1, &err));
	const int bPort = b.boundListenPort();
	CHECK(bPort > 0);
	snd::UdpLink a;
	CHECK(a.open(0, bPort, &err));

	// Send a sysex message split across two datagrams with a MIDI clock byte (0xF8) embedded inside.
	const uint8_t part1[] = {0x90, 0x3C, 0x40, 0xF0, 0x00, 0x21, 0xF8, 0x7B};
	const uint8_t part2[] = {0x01, 0x05, 0x11, 0xF8, '{', '}', 0xF7};
	CHECK(a.send(part1, sizeof(part1), &err));
	CHECK(a.send(part2, sizeof(part2), &err));

	std::vector<uint8_t> got;
	CHECK(b.receive(got, std::chrono::milliseconds(500), &err));
	const std::vector<uint8_t> expected = {0xF0, 0x00, 0x21, 0x7B, 0x01, 0x05, 0x11, '{', '}', 0xF7};
	CHECK(got == expected);

	// Next receive times out cleanly with empty error.
	err.clear();
	CHECK(!b.receive(got, std::chrono::milliseconds(30), &err));
	CHECK(err.empty());
}

void testEmptyFileAndSessionMsgIdWraparound() {
	MockDelugeLink mock;
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);

	// Empty (0-byte) file still opens, closes, and reports completion.
	bool sawZeroProgress = false;
	opts.onProgress = [&](const snd::SendProgress& p) {
		if (p.doneBytes == 0 && p.totalBytes == 0) {
			sawZeroProgress = true;
		}
	};
	const auto r0 = snd::sendBytes(mock, "SYNTHS/Empty.XML", nullptr, 0, opts);
	CHECK(r0.status == snd::SendStatus::Ok);
	CHECK(r0.bytesSent == 0);
	CHECK(sawZeroProgress);
	CHECK(mock.files.count("/SYNTHS/Empty.XML") == 1 && mock.files["/SYNTHS/Empty.XML"].empty());

	// 4608 bytes = 9 blocks of 512 bytes -> wraps 7-ID session range [17..23].
	mock.seenRequestMsgIds.clear();
	std::vector<uint8_t> big(4608);
	for (size_t i = 0; i < big.size(); ++i) {
		big[i] = static_cast<uint8_t>((i * 29u + 7u) & 0xFFu);
	}
	opts.onProgress = nullptr;
	const auto rBig = snd::sendBytes(mock, "SYNTHS/Big.XML", big.data(), big.size(), opts);
	CHECK(rBig.status == snd::SendStatus::Ok);
	CHECK(mock.files["/SYNTHS/Big.XML"] == big);
	CHECK(mock.seenRequestMsgIds.size() >= 11);
	for (uint8_t mid : mock.seenRequestMsgIds) {
		CHECK(mid >= 17 && mid <= 23);
	}
}

void testDoubleCloseFailureDeletesPartialFile() {
	MockDelugeLink mock;
	mock.faults.dropClose = true;

	const std::string data = "<sound>close-fail</sound>";
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(mock, "SYNTHS/CloseFail.XML", reinterpret_cast<const uint8_t*>(data.data()),
	                                data.size(), opts);
	CHECK(res.status == snd::SendStatus::Error);
	CHECK(mock.closeCalls == 2); // initial + 1 retry
	CHECK(mock.deleteCalls == 1);
	CHECK(mock.files.find("/SYNTHS/CloseFail.XML") == mock.files.end());
	CHECK(res.error.find("partial file removed") != std::string::npos);
}

void testStaleReplyFromTimedOutAttemptIsIgnored() {
	// Simulate attempt 1 timing out, then its late reply (with attempt 1's msgId) arriving right before attempt 2's
	// real reply (with attempt 2's fresh msgId).
	class StaleReplyLink final : public snd::SysexLink {
	public:
		std::deque<std::vector<uint8_t>> rx;
		int writeCount = 0;
		uint8_t staleMsgId = 0;
		std::vector<uint8_t> written;

		static std::vector<uint8_t> reply(uint8_t cmd, uint8_t mid, const std::string& js) {
			std::vector<uint8_t> f = {snd::kSysexStart, snd::kDelugeId0, snd::kDelugeId1, snd::kDelugeId2,
			                          snd::kDelugeId3,  cmd,             mid};
			f.insert(f.end(), js.begin(), js.end());
			f.push_back(snd::kSysexEnd);
			return f;
		}

		bool send(const uint8_t* data, size_t len, std::string* /*err*/) override {
			const uint8_t mid = data[6];
			size_t sep = len - 1;
			for (size_t i = 7; i + 1 < len; ++i) {
				if (data[i] == 0x00) {
					sep = i;
					break;
				}
			}
			const std::string js(reinterpret_cast<const char*>(data + 7), sep - 7);
			if (js.find("{\"session\":") == 0) {
				rx.push_back(reply(snd::kCmdJson, 0,
				                   "{\"^session\":{\"sid\":1,\"tag\":\"deluge-engine\",\"midBase\":8,\"midMin\":9,"
				                   "\"midMax\":15}}"));
			}
			else if (js.find("{\"open\":") == 0 && js.find("\"write\":1") == std::string::npos) {
				rx.push_back(reply(snd::kCmdJsonReply, mid, "{\"^open\":{\"fid\":0,\"size\":0,\"err\":4}}"));
			}
			else if (js.find("{\"open\":") == 0) {
				rx.push_back(reply(snd::kCmdJsonReply, mid, "{\"^open\":{\"fid\":1,\"size\":0,\"err\":0}}"));
			}
			else if (js.find("{\"write\":") == 0) {
				++writeCount;
				if (writeCount == 1) {
					staleMsgId = mid; // drop reply on attempt 1
				}
				else {
					// Queue a stale error reply for attempt 1's msgId, then the good reply for attempt 2's msgId.
					CHECK(mid != staleMsgId);
					written = snd::unpack7to8(data + sep + 1, (len - 1) - (sep + 1));
					rx.push_back(reply(snd::kCmdJsonReply, staleMsgId,
					                   "{\"^write\":{\"fid\":1,\"addr\":0,\"size\":0,\"err\":1}}"));
					rx.push_back(reply(snd::kCmdJsonReply, mid,
					                   "{\"^write\":{\"fid\":1,\"addr\":0,\"size\":" + std::to_string(written.size())
					                       + ",\"err\":0}}"));
				}
			}
			else if (js.find("{\"close\":") == 0) {
				rx.push_back(reply(snd::kCmdJsonReply, mid, "{\"^close\":{\"fid\":1,\"err\":0}}"));
			}
			return true;
		}

		bool receive(std::vector<uint8_t>& out, std::chrono::milliseconds /*t*/, std::string* /*err*/) override {
			if (rx.empty()) {
				return false;
			}
			out = std::move(rx.front());
			rx.pop_front();
			return true;
		}
	};

	StaleReplyLink link;
	const std::vector<uint8_t> payload = {'O', 'K', '!'};
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendBytes(link, "SYNTHS/Stale.XML", payload.data(), payload.size(), opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(link.writeCount == 2);
	CHECK(link.written == payload);
}

} // namespace

// ---- Sending with samples (E55, spec-v2 §13.5) ----

void testSamplePathsIn() {
	const std::string xml = "<sound>\n<osc1 type=\"sample\" fileName=\"SAMPLES/A/One.wav\">\n</osc1>\n"
	                        "<osc2>\n<fileName>SAMPLES/B/Two.WAV</fileName>\n</osc2>\n"
	                        "<sampleRanges><sampleRange rangeTopNote=\"60\" fileName = 'SAMPLES/C/Three.aif'/>"
	                        "<sampleRange fileName=\"samples/a/one.WAV\"/></sampleRanges>\n"
	                        "<audioClip audioFileName=\"SAMPLES/Not/This.wav\" />\n"
	                        "<osc3 fileName=\"\"/>\n</sound>\n";
	const std::vector<std::string> got = snd::samplePathsIn(xml);
	const std::vector<std::string> want = {"SAMPLES/A/One.wav", "SAMPLES/B/Two.WAV", "SAMPLES/C/Three.aif"};
	CHECK(got == want);
	CHECK(snd::samplePathsIn("<sound><osc1 type=\"saw\"/></sound>").empty());
}

// A card folder of its own for each test, with `files` (card path -> bytes), removed at the end.
struct TempCard {
	std::filesystem::path dir;
	explicit TempCard(const std::string& name, const std::map<std::string, std::vector<uint8_t>>& files) {
		dir = std::filesystem::temp_directory_path()
		      / ("e55-" + name + "-" + std::to_string(static_cast<long>(::getpid())));
		std::filesystem::remove_all(dir);
		for (const auto& [path, bytes] : files) {
			put(path, bytes);
		}
	}
	void put(const std::string& path, const std::vector<uint8_t>& bytes) const {
		std::filesystem::create_directories((dir / path).parent_path());
		std::ofstream out(dir / path, std::ios::binary);
		out.write(reinterpret_cast<const char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
	}
	~TempCard() { std::filesystem::remove_all(dir); }
};

std::vector<uint8_t> textBytes(const std::string& s) {
	return {s.begin(), s.end()};
}

std::vector<uint8_t> pattern(size_t n, uint8_t seed) {
	std::vector<uint8_t> out(n);
	for (size_t i = 0; i < n; ++i) {
		out[i] = static_cast<uint8_t>((i * 131 + seed) & 0xFF);
	}
	return out;
}

snd::LinkFactory forwardTo(MockDelugeLink& mock) {
	return [&mock](std::string*) -> std::unique_ptr<snd::SysexLink> {
		struct Forward final : snd::SysexLink {
			explicit Forward(snd::SysexLink& to) : to_(to) {}
			bool send(const uint8_t* d, size_t n, std::string* e) override { return to_.send(d, n, e); }
			bool receive(std::vector<uint8_t>& o, std::chrono::milliseconds t, std::string* e) override {
				return to_.receive(o, t, e);
			}
			snd::SysexLink& to_;
		};
		return std::make_unique<Forward>(mock);
	};
}

const std::string kTwoSamplePreset = "<sound>\n<osc1 type=\"sample\">\n<fileName>SAMPLES/E55/Kick.wav</fileName>\n"
                                     "</osc1>\n<osc2 type=\"sample\" fileName=\"SAMPLES/E55/Snare.wav\">\n</osc2>\n"
                                     "</sound>\n";

// Index of the first log line starting with `prefix`, or -1.
int logIndex(const MockDelugeLink& mock, const std::string& prefix) {
	for (size_t i = 0; i < mock.log.size(); ++i) {
		if (mock.log[i].rfind(prefix, 0) == 0) {
			return static_cast<int>(i);
		}
	}
	return -1;
}

void testSendsOnlyTheMissingSampleThenThePresetLast() {
	const auto kick = pattern(1300, 1);
	const auto snare = pattern(1100, 2);
	const auto preset = textBytes(kTwoSamplePreset);
	TempCard card("missing", {{"SAMPLES/E55/Kick.wav", kick}, {"SAMPLES/E55/Snare.wav", snare},
	                          {"SYNTHS/E55 Two.XML", preset}});
	MockDelugeLink mock;
	// The Deluge's kick has the same size and other bytes: judged by path and size, it isn't sent.
	const auto delugeKick = pattern(1300, 9);
	mock.files["/SAMPLES/E55/Kick.wav"] = delugeKick;
	std::vector<snd::SendProgress> progress;
	std::vector<std::vector<snd::PlannedFile>> plans;
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	opts.onProgress = [&](const snd::SendProgress& p) {
		progress.push_back(p);
		CHECK(p.plan != nullptr);
		if (p.plan != nullptr && !p.plan->files.empty()) {
			plans.push_back(p.plan->files);
			CHECK(p.plan->present == std::vector<std::string>{"SAMPLES/E55/Kick.wav"});
		}
	};

	const auto res = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(res.delugePath == "SYNTHS/E55 Two.XML");
	CHECK(res.sent == (std::vector<std::string>{"SAMPLES/E55/Snare.wav", "SYNTHS/E55 Two.XML"}));
	CHECK(res.present == std::vector<std::string>{"SAMPLES/E55/Kick.wav"});
	CHECK(res.bytesSent == snare.size() + preset.size());
	CHECK(mock.files["/SAMPLES/E55/Kick.wav"] == delugeKick);
	CHECK(mock.files["/SAMPLES/E55/Snare.wav"] == snare);
	CHECK(mock.files["/SYNTHS/E55 Two.XML"] == preset);
	CHECK(mock.sessionCalls == 1);
	CHECK(mock.dirCalls == 1); // one folder
	CHECK(logIndex(mock, "open_w:/SAMPLES/E55/Kick.wav") == -1);
	CHECK(logIndex(mock, "dir:/SAMPLES/E55:0") < logIndex(mock, "open_r:/SYNTHS/E55 Two.XML"));
	CHECK(logIndex(mock, "open_r:/SYNTHS/E55 Two.XML") < logIndex(mock, "open_w:/SAMPLES/E55/Snare.wav"));
	CHECK(logIndex(mock, "open_w:/SAMPLES/E55/Snare.wav") < logIndex(mock, "open_w:/SYNTHS/E55 Two.XML"));

	// Progress counts every byte sent, over both files, file by file.
	const uint64_t total = snare.size() + preset.size();
	CHECK(!progress.empty());
	// The first, while the Deluge is checked, has no files yet.
	CHECK(!progress.empty() && progress.front().plan != nullptr && progress.front().plan == progress.back().plan);
	CHECK(progress.front().totalBytes == 0 && plans.size() + 1 == progress.size());
	progress.erase(progress.begin());
	CHECK(std::all_of(progress.begin(), progress.end(), [&](const auto& p) { return p.totalBytes == total; }));
	CHECK(progress.back().doneBytes == total);
	CHECK(progress.front().doneBytes == 0 && progress.front().current == 0);
	for (size_t i = 1; i < progress.size(); ++i) {
		CHECK(progress[i].doneBytes >= progress[i - 1].doneBytes);
		CHECK(progress[i].current >= progress[i - 1].current);
	}
	const auto presetStart =
	    std::find_if(progress.begin(), progress.end(), [](const auto& p) { return p.current == 1; });
	CHECK(presetStart != progress.end() && presetStart->doneBytes == snare.size() && presetStart->fileDoneBytes == 0);
	CHECK(!plans.empty() && plans.front().size() == 2 && plans.front()[0].cardPath == "SAMPLES/E55/Snare.wav"
	      && plans.front()[0].size == snare.size() && plans.front()[1].cardPath == "SYNTHS/E55 Two.XML");
}

void testSampleOfAnotherSizeStopsBeforeWritingAnything() {
	const auto kick = pattern(1300, 1);
	const auto snare = pattern(1100, 2);
	TempCard card("clash", {{"SAMPLES/E55/Kick.wav", kick}, {"SAMPLES/E55/Snare.wav", snare},
	                        {"SYNTHS/E55 Two.XML", textBytes(kTwoSamplePreset)}});
	for (const auto policy : {snd::ClashPolicy::Ask, snd::ClashPolicy::Replace}) {
		MockDelugeLink mock;
		mock.files["/SAMPLES/E55/Snare.wav"] = pattern(999, 3);
		mock.files["/SYNTHS/E55 Two.XML"] = textBytes("old"); // the preset's own clash comes after
		snd::SendOptions opts;
		opts.timeout = std::chrono::milliseconds(20);
		opts.onClash = policy;
		const auto res = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
		CHECK(res.status == snd::SendStatus::Error);
		CHECK(res.error.find("nothing was sent") != std::string::npos);
		CHECK(res.error.find("SAMPLES/E55/Snare.wav (1100 bytes here, 999 on the Deluge)") != std::string::npos);
		CHECK(res.sizeClashes.size() == 1);
		if (res.sizeClashes.size() == 1) {
			CHECK(res.sizeClashes[0].cardPath == "SAMPLES/E55/Snare.wav");
			CHECK(res.sizeClashes[0].size == 1100 && res.sizeClashes[0].delugeSize == 999);
		}
		CHECK(res.sent.empty());
		CHECK(mock.writeOpenCalls == 0 && mock.writeCalls == 0 && mock.deleteCalls == 0);
		CHECK(mock.files["/SAMPLES/E55/Snare.wav"] == pattern(999, 3));
		CHECK(mock.files.find("/SAMPLES/E55/Kick.wav") == mock.files.end());
		CHECK(mock.files["/SYNTHS/E55 Two.XML"] == textBytes("old"));
	}
}

void testCancelDuringASampleLeavesNoPartialFileAndNoPreset() {
	const auto kick = pattern(1300, 1);
	const auto snare = pattern(2000, 2); // 4 blocks
	TempCard card("cancel", {{"SAMPLES/E55/Kick.wav", kick}, {"SAMPLES/E55/Snare.wav", snare},
	                         {"SYNTHS/E55 Two.XML", textBytes(kTwoSamplePreset)}});
	MockDelugeLink mock;
	bool cancel = false;
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	opts.isCancelled = [&] { return cancel; };
	opts.onProgress = [&](const snd::SendProgress& p) {
		if (p.plan != nullptr && p.current < p.plan->files.size()
		    && p.plan->files[p.current].cardPath == "SAMPLES/E55/Snare.wav" && p.fileDoneBytes >= 512) {
			cancel = true;
		}
	};
	const auto res = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(res.status == snd::SendStatus::Cancelled);
	CHECK(res.error.rfind("cancelled; partial file removed", 0) == 0);
	CHECK(res.error.find("the preset wasn't sent") != std::string::npos);
	CHECK(res.error.find("; 1 sample sent before it stays on the Deluge") != std::string::npos);
	CHECK(res.sent == std::vector<std::string>{"SAMPLES/E55/Kick.wav"});
	CHECK(mock.files["/SAMPLES/E55/Kick.wav"] == kick); // a whole sample stays
	CHECK(mock.files.find("/SAMPLES/E55/Snare.wav") == mock.files.end());
	CHECK(mock.files.find("/SYNTHS/E55 Two.XML") == mock.files.end());
	CHECK(mock.openWriteHandles() == 0);

	// A cancel that comes as a file starts stops before its open: nothing is partial.
	MockDelugeLink between;
	bool stopNow = false;
	opts.isCancelled = [&] { return stopNow; };
	opts.onProgress = [&](const snd::SendProgress& p) {
		if (p.current == 1 && p.fileDoneBytes == 0) {
			stopNow = true;
		}
	};
	const auto res2 = snd::sendCardFileVia(forwardTo(between), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(res2.status == snd::SendStatus::Cancelled);
	CHECK(res2.error.find("cancelled") != std::string::npos);
	CHECK(res2.error.find("the preset wasn't sent") != std::string::npos);
	CHECK(res2.sent == std::vector<std::string>{"SAMPLES/E55/Kick.wav"});
	CHECK(between.files.find("/SYNTHS/E55 Two.XML") == between.files.end());
	CHECK(between.files.find("/SAMPLES/E55/Snare.wav") == between.files.end());
	CHECK(between.writeOpenCalls == 1 && between.deleteCalls == 0);
}

void testSampleNeitherSideHasStopsAndOneOnlyTheDelugeHasIsKept() {
	TempCard card("absent", {{"SYNTHS/E55 Two.XML", textBytes(kTwoSamplePreset)},
	                         {"SAMPLES/E55/Snare.wav", pattern(700, 2)}});
	MockDelugeLink mock;
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(res.status == snd::SendStatus::Error);
	CHECK(res.missing == std::vector<std::string>{"SAMPLES/E55/Kick.wav"});
	CHECK(res.error.find("neither the card folder nor the Deluge has SAMPLES/E55/Kick.wav") != std::string::npos);
	CHECK(mock.writeOpenCalls == 0);

	// The Deluge has the kick (any size): the preset plays the Deluge's, so it counts as there.
	mock.files["/SAMPLES/E55/Kick.wav"] = pattern(10, 4);
	const auto res2 = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(res2.status == snd::SendStatus::Ok);
	CHECK(res2.present == std::vector<std::string>{"SAMPLES/E55/Kick.wav"});
	CHECK(res2.sent == (std::vector<std::string>{"SAMPLES/E55/Snare.wav", "SYNTHS/E55 Two.XML"}));
}

void testDirPagesAndFoldsCase() {
	// 30 files in the Deluge's folder (8 pages of 4); the preset names one in other case.
	const std::string presetText = "<sound><osc1 fileName=\"samples/e55/big/file 29.WAV\"/></sound>";
	TempCard card("dir", {{"SYNTHS/E55 Dir.XML", textBytes(presetText)},
	                      {"samples/e55/big/file 29.WAV", pattern(60, 5)}});
	MockDelugeLink mock;
	for (int i = 0; i < 30; ++i) {
		mock.files["/SAMPLES/E55/BIG/FILE " + std::to_string(i) + ".wav"] =
		    pattern(static_cast<size_t>(i == 29 ? 60 : 3), 6);
	}
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Dir.XML", opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(res.present == std::vector<std::string>{"samples/e55/big/file 29.WAV"});
	CHECK(res.sent == std::vector<std::string>{"SYNTHS/E55 Dir.XML"});
	CHECK(mock.dirCalls == 8);
	CHECK(logIndex(mock, "dir:/samples/e55/big:28") >= 0);
	CHECK(logIndex(mock, "open_r:/samples/e55/big") == -1);
}

void testDirReplyTooBigForTheLinkGoesOneEntryAtATime() {
	// Long names: 4 entries don't fit the link's 1 KiB, 1 does (as over DIN).
	const std::string longName(200, 'n');
	const std::string sample = "SAMPLES/E55/LONG/" + longName + " 5.wav";
	TempCard card("long", {{"SYNTHS/E55 Long.XML", textBytes("<sound><osc1 fileName=\"" + sample + "\"/></sound>")},
	                       {sample, pattern(80, 5)}});
	MockDelugeLink mock;
	for (int i = 0; i < 6; ++i) {
		mock.files["/SAMPLES/E55/LONG/" + longName + " " + std::to_string(i) + ".wav"] = pattern(i == 5 ? 80 : 3, 6);
	}
	mock.faults.maxDirReplyBytes = 1000;
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Long.XML", opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(res.present == std::vector<std::string>{sample});
	CHECK(mock.dirCalls == 8); // 4 dropped, then offsets 0 to 6 one at a time
	CHECK(logIndex(mock, "open_r:/SAMPLES/E55/LONG/") == -1);
}

void testFolderTheDelugeWontListIsCheckedFileByFile() {
	const auto kick = pattern(1300, 1);
	const auto snare = pattern(1100, 2);
	TempCard card("probe", {{"SAMPLES/E55/Kick.wav", kick}, {"SAMPLES/E55/Snare.wav", snare},
	                        {"SYNTHS/E55 Two.XML", textBytes(kTwoSamplePreset)}});
	MockDelugeLink mock;
	mock.files["/SAMPLES/E55/Kick.wav"] = pattern(1300, 9);
	mock.files["/SAMPLES/E55/Snare.wav"] = pattern(1101, 9);
	mock.faults.dropDirReplies = 2; // 4 entries, then 1: no answer
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(mock.dirCalls == 2);
	CHECK(logIndex(mock, "open_r:/SAMPLES/E55/Kick.wav") >= 0 && logIndex(mock, "open_r:/SAMPLES/E55/Snare.wav") >= 0);
	CHECK(res.status == snd::SendStatus::Error);
	CHECK(res.sizeClashes.size() == 1 && res.sizeClashes[0].cardPath == "SAMPLES/E55/Snare.wav"
	      && res.sizeClashes[0].delugeSize == 1101);
	CHECK(res.present == std::vector<std::string>{"SAMPLES/E55/Kick.wav"});
	CHECK(mock.writeOpenCalls == 0 && mock.openWriteHandles() == 0);
	for (const auto& [fid, f] : mock.openFiles) {
		CHECK(!f.open);
	}

	// No answer to the open either: the send stops, writing nothing.
	MockDelugeLink silent;
	silent.faults.dropDirReplies = 2;
	silent.faults.lostReplyVerb = "open_r";
	silent.faults.lostReplies = 2;
	const auto res2 = snd::sendCardFileVia(forwardTo(silent), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(res2.status == snd::SendStatus::Error);
	CHECK(res2.error.find("checking sample SAMPLES/E55/Kick.wav on the Deluge") != std::string::npos);
	CHECK(silent.writeOpenCalls == 0);
}

void testPresetWithoutSamplesSendsAsBefore() {
	TempCard card("plain", {{"SYNTHS/E55 Plain.XML", textBytes("<sound><osc1 type=\"saw\"/></sound>")}});
	MockDelugeLink mock;
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	opts.onClash = snd::ClashPolicy::Ask;
	mock.files["/SYNTHS/E55 Plain.XML"] = textBytes("x");
	const auto clash = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Plain.XML", opts);
	CHECK(clash.status == snd::SendStatus::Clash && clash.delugePath == "SYNTHS/E55 Plain.XML");
	CHECK(mock.dirCalls == 0 && mock.writeOpenCalls == 0);
	opts.onClash = snd::ClashPolicy::KeepBoth;
	const auto kept = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Plain.XML", opts);
	CHECK(kept.status == snd::SendStatus::Ok && kept.delugePath == "SYNTHS/E55 Plain 2.XML");
	CHECK(kept.sent == std::vector<std::string>{"SYNTHS/E55 Plain 2.XML"});
}

void testSampleWithAPathThatCantBeSentFailsBeforeTheLink() {
	TempCard card("badpath",
	              {{"SYNTHS/E55 Bad.XML", textBytes("<sound><osc1 fileName=\"SAMPLES/../../x.wav\"/></sound>")}});
	MockDelugeLink mock;
	int opened = 0;
	const snd::LinkFactory factory = [&](std::string* e) {
		++opened;
		return forwardTo(mock)(e);
	};
	const auto res = snd::sendCardFileVia(factory, card.dir.string(), "SYNTHS/E55 Bad.XML", {});
	CHECK(res.status == snd::SendStatus::Error);
	CHECK(res.error.find("the preset names a sample that can't be sent: SAMPLES/../../x.wav") != std::string::npos);
	CHECK(opened == 0);
}

void testListingThatCantBeReadIsCheckedFileByFile() {
	const auto kick = pattern(1300, 1);
	const auto snare = pattern(1100, 2);
	TempCard card("unparsed", {{"SAMPLES/E55/Kick.wav", kick}, {"SAMPLES/E55/Snare.wav", snare},
	                           {"SYNTHS/E55 Two.XML", textBytes(kTwoSamplePreset)}});
	MockDelugeLink mock;
	mock.files["/SAMPLES/E55/Kick.wav"] = pattern(1300, 9);
	mock.files["/SAMPLES/E55/Snare.wav"] = pattern(1100, 9);
	mock.faults.unparsableDirEntry = true; // the listing names both, after an entry with no name
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(mock.dirCalls == 1);
	CHECK(logIndex(mock, "open_r:/SAMPLES/E55/Kick.wav") >= 0 && logIndex(mock, "open_r:/SAMPLES/E55/Snare.wav") >= 0);
	CHECK(res.present == (std::vector<std::string>{"SAMPLES/E55/Kick.wav", "SAMPLES/E55/Snare.wav"}));
	CHECK(res.sent == std::vector<std::string>{"SYNTHS/E55 Two.XML"});
	CHECK(logIndex(mock, "open_w:/SAMPLES") == -1);
}

void testSampleTheListingMissedIsNeverTruncated() {
	const auto kick = pattern(1300, 1);
	const auto snare = pattern(1100, 2);
	TempCard card("hidden", {{"SAMPLES/E55/Kick.wav", kick}, {"SAMPLES/E55/Snare.wav", snare},
	                         {"SYNTHS/E55 Two.XML", textBytes(kTwoSamplePreset)}});
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	// Same size: there already.
	MockDelugeLink same;
	same.files["/SAMPLES/E55/Kick.wav"] = pattern(1300, 9);
	same.files["/SAMPLES/E55/Snare.wav"] = pattern(1100, 9);
	same.faults.hideFromDir = {"Snare.wav"};
	const auto res = snd::sendCardFileVia(forwardTo(same), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(res.status == snd::SendStatus::Ok);
	CHECK(res.present == (std::vector<std::string>{"SAMPLES/E55/Kick.wav", "SAMPLES/E55/Snare.wav"}));
	CHECK(logIndex(same, "open_w:/SAMPLES/E55/Snare.wav") == -1);
	CHECK(same.files["/SAMPLES/E55/Snare.wav"] == pattern(1100, 9));
	// Another size: a clash, nothing written.
	MockDelugeLink other;
	other.files["/SAMPLES/E55/Snare.wav"] = pattern(1000, 9);
	other.faults.hideFromDir = {"Snare.wav"};
	const auto res2 = snd::sendCardFileVia(forwardTo(other), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(res2.status == snd::SendStatus::Error);
	CHECK(res2.sizeClashes.size() == 1 && res2.sizeClashes[0].delugeSize == 1000);
	CHECK(other.writeOpenCalls == 0);
	CHECK(other.files["/SAMPLES/E55/Snare.wav"] == pattern(1000, 9));
	// One that appears on the Deluge after the check is still not written over.
	MockDelugeLink late;
	late.files["/SAMPLES/E55/Kick.wav"] = pattern(1300, 9);
	late.faults.appearsAfterProbe = "/SAMPLES/E55/Snare.wav";
	const auto res3 = snd::sendCardFileVia(forwardTo(late), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(res3.status == snd::SendStatus::Error);
	CHECK(res3.error.find("SAMPLES/E55/Snare.wav is on the Deluge now (321 bytes)") != std::string::npos);
	CHECK(res3.error.find("the preset wasn't sent") != std::string::npos);
	CHECK(late.writeOpenCalls == 0);
	CHECK(late.files["/SAMPLES/E55/Snare.wav"] == std::vector<uint8_t>(321, 0x5A));
	CHECK(late.files.find("/SYNTHS/E55 Two.XML") == late.files.end());
}

void testOneSampleNamedTwoWaysIsSentOnce() {
	const auto kick = pattern(1300, 1);
	const std::string text = "<sound><osc1 fileName=\"/SAMPLES/E55/Kick.wav\"/>"
	                         "<osc2><fileName>SAMPLES//E55/Kick.wav</fileName></osc2>"
	                         "<osc3 fileName=\"SAMPLES/E55/Kick.wav\"/></sound>";
	TempCard card("twice", {{"SAMPLES/E55/Kick.wav", kick}, {"SYNTHS/E55 Twice.XML", textBytes(text)}});
	MockDelugeLink mock;
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	const auto res = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Twice.XML", opts);
	// "SAMPLES//E55" isn't a card path the sender takes: the send refuses it before the link.
	CHECK(res.status == snd::SendStatus::Error && mock.sessionCalls == 0);
	const std::string text2 = "<sound><osc1 fileName=\"/SAMPLES/E55/Kick.wav\"/>"
	                          "<osc2 fileName=\"samples/e55/KICK.WAV\"/>"
	                          "<osc3 fileName=\"SAMPLES/E55/Kick.wav\"/></sound>";
	card.put("SYNTHS/E55 Twice.XML", textBytes(text2));
	const auto res2 = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Twice.XML", opts);
	CHECK(res2.status == snd::SendStatus::Ok);
	CHECK(res2.sent == (std::vector<std::string>{"SAMPLES/E55/Kick.wav", "SYNTHS/E55 Twice.XML"}));
	CHECK(res2.bytesSent == kick.size() + text2.size());
	CHECK(mock.writeOpenCalls == 2);
}

void testPresetThatAppearsDuringTheSamplesIsNeverWrittenOver() {
	const auto kick = pattern(1300, 1);
	const auto snare = pattern(1100, 2);
	const auto preset = textBytes(kTwoSamplePreset);
	TempCard card("presetlate", {{"SAMPLES/E55/Kick.wav", kick}, {"SAMPLES/E55/Snare.wav", snare},
	                             {"SYNTHS/E55 Two.XML", preset}});
	const std::vector<uint8_t> theirs(321, 0x5A); // what the mock's late file holds
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);

	// Ask: the path was free at the clash check, and a file came there while the samples went.
	for (const auto policy : {snd::ClashPolicy::Ask, snd::ClashPolicy::Fail}) {
		MockDelugeLink ask;
		ask.faults.appearsAfterProbe = "/SYNTHS/E55 Two.XML";
		opts.onClash = policy;
		const auto res = snd::sendCardFileVia(forwardTo(ask), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
		CHECK(res.status == snd::SendStatus::Clash);
		CHECK(res.delugePath == "SYNTHS/E55 Two.XML");
		CHECK(res.sent == (std::vector<std::string>{"SAMPLES/E55/Kick.wav", "SAMPLES/E55/Snare.wav"}));
		CHECK(res.error.find("the preset wasn't sent; 2 samples sent before it stay on the Deluge")
		      != std::string::npos);
		CHECK(logIndex(ask, "open_w:/SYNTHS") == -1);
		CHECK(ask.files["/SYNTHS/E55 Two.XML"] == theirs);
		// The resend finds the samples there and asks about the preset only.
		const auto again = snd::sendCardFileVia(forwardTo(ask), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
		CHECK(again.status == snd::SendStatus::Clash && again.sent.empty() && again.present.size() == 2);
	}

	// Keep both: the free name it chose was taken meanwhile; the next free one is taken instead.
	MockDelugeLink keep;
	keep.files["/SYNTHS/E55 Two.XML"] = textBytes("old");
	keep.faults.appearsAfterProbe = "/SYNTHS/E55 Two 2.XML";
	opts.onClash = snd::ClashPolicy::KeepBoth;
	std::vector<std::string> lastPaths;
	opts.onProgress = [&](const snd::SendProgress& p) {
		if (p.plan != nullptr && !p.plan->files.empty()) {
			lastPaths.push_back(p.plan->files.back().cardPath);
		}
	};
	const auto kept = snd::sendCardFileVia(forwardTo(keep), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(kept.status == snd::SendStatus::Ok);
	CHECK(kept.delugePath == "SYNTHS/E55 Two 3.XML");
	CHECK(kept.sent.size() == 3 && kept.sent.back() == "SYNTHS/E55 Two 3.XML");
	CHECK(keep.files["/SYNTHS/E55 Two 2.XML"] == theirs);
	CHECK(keep.files["/SYNTHS/E55 Two 3.XML"] == preset);
	CHECK(keep.files["/SYNTHS/E55 Two.XML"] == textBytes("old"));
	CHECK(!lastPaths.empty() && lastPaths.front() == "SYNTHS/E55 Two 2.XML"
	      && lastPaths.back() == "SYNTHS/E55 Two 3.XML");

	// The check fails (no answer): the preset isn't written, and the samples stay.
	MockDelugeLink silent;
	opts.onClash = snd::ClashPolicy::Ask;
	opts.onProgress = [&](const snd::SendProgress& p) {
		if (p.plan != nullptr && p.current == 1 && p.fileDoneBytes == p.plan->files[1].size) {
			silent.faults.lostReplyVerb = "open_r";
			silent.faults.lostReplies = 2;
		}
	};
	const auto lost = snd::sendCardFileVia(forwardTo(silent), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(lost.status == snd::SendStatus::Error);
	CHECK(lost.error.find("the preset wasn't sent; 2 samples sent before it stay on the Deluge") != std::string::npos);
	CHECK(lost.sent.size() == 2);
	CHECK(logIndex(silent, "open_w:/SYNTHS") == -1);
}

void testCancelWhileCheckingASampleSaysCancelled() {
	const auto kick = pattern(1300, 1);
	TempCard card("cancelprobe", {{"SAMPLES/E55/Kick.wav", kick}, {"SAMPLES/E55/Snare.wav", pattern(900, 2)},
	                              {"SYNTHS/E55 Two.XML", textBytes(kTwoSamplePreset)}});
	MockDelugeLink mock;
	mock.faults.dropDirReplies = 2;    // the folder won't list: each sample is checked by `open`
	mock.faults.lostReplyVerb = "open_r";
	mock.faults.lostReplies = 1;       // the first check's open gets no reply ...
	snd::SendOptions opts;
	opts.timeout = std::chrono::milliseconds(20);
	opts.isCancelled = [&] { return logIndex(mock, "open_r:") >= 0; }; // ... and a cancel comes meanwhile
	const auto res = snd::sendCardFileVia(forwardTo(mock), card.dir.string(), "SYNTHS/E55 Two.XML", opts);
	CHECK(res.status == snd::SendStatus::Cancelled);
	CHECK(res.error == "cancelled");
	CHECK(mock.writeOpenCalls == 0);
}

int main() {
	testPackUnpack7in8();
	testKeepBothNamesAndPathNormalization();
	testSuccessfulSendAndSessionMessageIds();
	testNoReplyToSessionGivesNoFileApiError();
	testShortWriteRetriesOnceAndSucceeds();
	testTimeoutRetriesOnceAndSucceeds();
	testDoubleShortWriteClosesAndDeletesPartialFile();
	testDoubleTimeoutClosesAndDeletesPartialFile();
	testDeleteFailureIsReportedWithNamedFresult();
	testClashPoliciesFailAskReplaceKeepBoth();
	testUnansweredWriteOpenDeletesCreatedFile();
	testUnansweredWriteOpenWithReplaceDeletesNothing();
	testLateCloseReplyKeepsCompleteSend();
	testLostCloseReplyCountsAsClosed();
	testLateWriteOpenReplyClosesExtraHandleFirst();
	testLateWriteReplyIsTaken();
	testLateReadOpenReplyClosesBothHandles();
	testWrongVerbWithSameMsgIdIsSkipped();
	testCancelDuringUnansweredWriteOpenStillRetriesAndDeletes();
	testBothWriteOpenRepliesLateLeaveNoHandle();
	testStrayWriteHandleThatWontCloseFailsTheSend();
	testCancelAfterLateWriteOpenLeavesNoHandle(snd::ClashPolicy::Fail);
	testCancelAfterLateWriteOpenLeavesNoHandle(snd::ClashPolicy::Replace);
	testTimedOutThenFailedWriteOpenDeletesFile();
	testCancelStopsAndDeletesPartialFile();
	testLoadsBeforeTheLinkOpens();
	testUdpLinkLoopbackAndRealtimeStrip();
	testEmptyFileAndSessionMsgIdWraparound();
	testDoubleCloseFailureDeletesPartialFile();
	testStaleReplyFromTimedOutAttemptIsIgnored();
	testSamplePathsIn();
	testSendsOnlyTheMissingSampleThenThePresetLast();
	testSampleOfAnotherSizeStopsBeforeWritingAnything();
	testCancelDuringASampleLeavesNoPartialFileAndNoPreset();
	testSampleNeitherSideHasStopsAndOneOnlyTheDelugeHasIsKept();
	testDirPagesAndFoldsCase();
	testDirReplyTooBigForTheLinkGoesOneEntryAtATime();
	testFolderTheDelugeWontListIsCheckedFileByFile();
	testPresetWithoutSamplesSendsAsBefore();
	testSampleWithAPathThatCantBeSentFailsBeforeTheLink();
	testListingThatCantBeReadIsCheckedFileByFile();
	testSampleTheListingMissedIsNeverTruncated();
	testOneSampleNamedTwoWaysIsSentOnce();
	testCancelWhileCheckingASampleSaysCancelled();
	testPresetThatAppearsDuringTheSamplesIsNeverWrittenOver();

	if (gFailures != 0) {
		std::fprintf(stderr, "test_send_unit: %d failure(s)\n", gFailures);
		return 1;
	}
	std::printf("test_send_unit: all tests passed\n");
	return 0;
}
