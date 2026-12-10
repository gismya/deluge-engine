#include "send/sender.h"

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <limits>
#include <string>
#include <vector>

namespace deluge::engine::send {

namespace {

constexpr int kMaxKeepBothAttempts = 1000;

bool cancelled(const SendOptions& opts) {
	return opts.isCancelled && opts.isCancelled();
}

enum class ExistsStatus {
	Missing,
	Exists,
	Error,
};

// A retry passes the msgId of a try that timed out: that try may have run on the Deluge, and the retry's wait then
// also takes its late reply (smsysex.h, EarlierReply).
template <typename Reply>
uint8_t retryOf(const Reply& first) {
	return first.timedOut ? first.msgId : 0;
}

// Closes `fid`, retrying once. True when a try closed it: the first, the retry, or the first try's late reply. After
// a timeout, FR_INVALID_OBJECT on the retry also counts: the first try ran and its reply was lost, so the handle is
// already closed (the firmware keeps a closed handle's fid until the slot is reused).
bool closeWithRetry(SmSysexClient& client, uint32_t fid, std::chrono::milliseconds timeout, std::string* detailOut) {
	const SimpleReply first = client.closeFile(fid, timeout);
	if (first.transportOk && first.err == kFrOk) {
		return true;
	}
	const SimpleReply retry = client.closeFile(fid, timeout, retryOf(first));
	if (retry.earlier.answered) {
		// The first try ran: its answer is the one that counts, since the retry found the handle closed.
		if (retry.earlier.err == kFrOk) {
			return true;
		}
		*detailOut = formatFresult(retry.earlier.err);
		return false;
	}
	if (retry.transportOk && (retry.err == kFrOk || (first.timedOut && retry.err == kFrInvalidObject))) {
		return true;
	}
	*detailOut = !retry.transportOk ? retry.error : formatFresult(retry.err);
	return false;
}

ExistsStatus probeExists(SmSysexClient& client, std::string_view delugePath, const SendOptions& opts,
                         std::string& errorOut) {
	const auto decisive = [](int err) { return err == kFrOk || err == kFrNoFile || err == kFrNoPath; };
	// The answer that decides, and every read handle the Deluge opened, so none is left open.
	bool answered = false;
	int err = -1;
	std::string transportError;
	std::vector<uint32_t> fids;

	const OpenReply first = client.openFile(delugePath, /*forWrite=*/false, opts.timeout);
	if (first.transportOk) {
		answered = true;
		err = first.err;
		if (first.err == kFrOk && first.fid != 0) {
			fids.push_back(first.fid);
		}
	}
	else {
		transportError = first.error;
	}
	if (!answered || !decisive(err)) {
		if (cancelled(opts)) {
			errorOut = "cancelled";
			return ExistsStatus::Error;
		}
		const OpenReply retry = client.openFile(delugePath, /*forWrite=*/false, opts.timeout, retryOf(first));
		if (retry.earlier.answered) {
			answered = true;
			err = retry.earlier.err;
			if (retry.earlier.err == kFrOk && retry.earlier.fid != 0) {
				fids.push_back(retry.earlier.fid);
			}
		}
		if (retry.transportOk) {
			answered = true;
			err = retry.err;
			if (retry.err == kFrOk && retry.fid != 0) {
				fids.push_back(retry.fid);
			}
		}
		else if (!retry.earlier.answered) {
			answered = false;
			transportError = retry.error;
		}
	}
	// Close the read handles. A failed close is no reason to stop: a read handle writes nothing when it closes.
	for (const uint32_t fid : fids) {
		std::string ignored;
		(void)closeWithRetry(client, fid, opts.timeout, &ignored);
	}
	if (!answered) {
		errorOut = "clash check open failed: " + transportError;
		return ExistsStatus::Error;
	}
	if (err == kFrNoFile || err == kFrNoPath) {
		return ExistsStatus::Missing;
	}
	if (err != kFrOk) {
		errorOut = "clash check open failed: " + formatFresult(err);
		return ExistsStatus::Error;
	}
	return ExistsStatus::Exists;
}

// A write open that timed out may have left a handle open on the Deluge, and a handle left open writes its stale
// directory entry (an empty file, or into a deleted slot) when the firmware recycles its slot. Its late reply names
// it (SmSysexClient::takeStrayWriteFids). Pings first if some write open is still waiting, so every such reply has
// come, then closes every stray handle but `keepFid`. False, with what went wrong in `errorOut` ("; "-joined), when
// the Deluge didn't answer the ping or a stray handle didn't close.
bool settleStrayWriteOpens(SmSysexClient& client, uint32_t keepFid, std::chrono::milliseconds timeout,
                           std::string* errorOut) {
	std::vector<std::string> problems;
	if (client.hasPendingWriteOpens()) {
		const SimpleReply first = client.ping(timeout);
		if (!first.transportOk) {
			const SimpleReply retry = client.ping(timeout, retryOf(first));
			if (!retry.transportOk && !retry.earlier.answered) {
				problems.push_back("the Deluge did not answer a ping: " + retry.error);
			}
		}
	}
	for (const uint32_t stray : client.takeStrayWriteFids()) {
		if (stray == keepFid) {
			continue;
		}
		if (std::string detail; !closeWithRetry(client, stray, timeout, &detail)) {
			// closeWithRetry tried twice: the handle stays open on the Deluge, and can later write its stale directory
			// entry (an empty file) when the firmware recycles its slot.
			problems.push_back("failed to close stray write handle " + std::to_string(stray) + " (" + detail
			                   + "); it is still open on the Deluge and may empty the file later");
		}
	}
	for (const std::string& problem : problems) {
		*errorOut += (errorOut->empty() ? "" : "; ") + problem;
	}
	return problems.empty();
}

std::string cleanupPartialFile(SmSysexClient& client, uint32_t fid, bool closeFirst, std::string_view delugePath,
                               std::chrono::milliseconds timeout, const std::string& reason) {
	// Close stray write handles before the delete, so none later writes into the deleted directory slot. When one
	// won't close, the message says so (`reason` may already say it: then once).
	std::string settleErr;
	(void)settleStrayWriteOpens(client, fid, timeout, &settleErr);
	const std::string stray = settleErr.empty() || reason.find(settleErr) != std::string::npos ? "" : "; " + settleErr;
	if (closeFirst && fid != 0) {
		std::string ignored;
		(void)closeWithRetry(client, fid, timeout, &ignored);
	}

	const auto removed = [](int err) { return err == kFrOk || err == kFrNoFile; };
	const SimpleReply first = client.deleteFile(delugePath, timeout);
	if (first.transportOk && removed(first.err)) {
		return reason + stray + "; partial file removed";
	}
	const SimpleReply retry = client.deleteFile(delugePath, timeout, retryOf(first));
	if ((retry.earlier.answered && removed(retry.earlier.err)) || (retry.transportOk && removed(retry.err))) {
		return reason + stray + "; partial file removed";
	}
	const std::string delDetail = !retry.transportOk ? retry.error : formatFresult(retry.err);
	return reason + stray + "; failed to remove partial file (" + delDetail + ")";
}

} // namespace

bool normalizeCardPath(std::string_view raw, std::string* normalizedOut, std::string* errorOut) {
	while (!raw.empty() && raw.front() == '/') {
		raw.remove_prefix(1);
	}
	if (raw.empty()) {
		if (errorOut != nullptr) {
			*errorOut = "card path must not be empty";
		}
		return false;
	}
	if (raw.back() == '/') {
		if (errorOut != nullptr) {
			*errorOut = "card path must name a file, not a folder";
		}
		return false;
	}

	size_t segStart = 0;
	for (size_t i = 0; i <= raw.size(); ++i) {
		const bool atEnd = (i == raw.size());
		if (!atEnd) {
			const unsigned char c = static_cast<unsigned char>(raw[i]);
			if (c < 0x20u || c >= 0x7Fu || c == '\\') {
				if (errorOut != nullptr) {
					*errorOut = (c >= 0x80u) ? "card path must be ASCII (MIDI SysEx is 7-bit)"
					                         : "card path contains invalid character";
				}
				return false;
			}
		}
		if (atEnd || raw[i] == '/') {
			const std::string_view seg = raw.substr(segStart, i - segStart);
			if (seg.empty() || seg == "." || seg == "..") {
				if (errorOut != nullptr) {
					*errorOut = "card path contains invalid segment";
				}
				return false;
			}
			segStart = i + 1;
		}
	}
	if (normalizedOut != nullptr) {
		*normalizedOut = std::string(raw);
	}
	return true;
}

std::string keepBothCandidate(std::string_view cardPath, int number) {
	const size_t slash = cardPath.rfind('/');
	const size_t nameStart = (slash == std::string_view::npos) ? 0 : slash + 1;
	const size_t dot = cardPath.rfind('.');
	const bool hasExt = (dot != std::string_view::npos && dot > nameStart);
	if (hasExt) {
		return std::string(cardPath.substr(0, dot)) + " " + std::to_string(number) + std::string(cardPath.substr(dot));
	}
	return std::string(cardPath) + " " + std::to_string(number);
}

SendResult sendBytes(SysexLink& link, std::string_view cardPath, const uint8_t* data, size_t size,
                     const SendOptions& options) {
	SendResult res;
	std::string normPath;
	if (!normalizeCardPath(cardPath, &normPath, &res.error)) {
		res.status = SendStatus::Error;
		return res;
	}
	res.delugePath = normPath;

	if (options.blockSize == 0 || options.blockSize > 768) {
		res.status = SendStatus::Error;
		res.error = "invalid block size";
		return res;
	}
	if (size > 0 && data == nullptr) {
		res.status = SendStatus::Error;
		res.error = "null data pointer with non-zero size";
		return res;
	}
	if (size > std::numeric_limits<uint32_t>::max()) {
		res.status = SendStatus::Error;
		res.error = "file exceeds 4 GiB smSysex offset limit";
		return res;
	}

	if (cancelled(options)) {
		res.status = SendStatus::Cancelled;
		res.error = "cancelled";
		return res;
	}

	// 1. Open a session and use only its message IDs.
	SmSysexClient client(link);
	SessionInfo sess;
	std::string sessErr;
	if (!client.openSession(options.sessionTag, &sess, options.timeout, &sessErr)) {
		res.status = SendStatus::Error;
		res.error = sessErr;
		return res;
	}

	// 2 & 3. Clash check and Keep-both free-name search.
	std::string targetPath = normPath;
	if (options.onClash != ClashPolicy::Replace) {
		if (cancelled(options)) {
			res.status = SendStatus::Cancelled;
			res.error = "cancelled";
			return res;
		}
		std::string probeErr;
		const ExistsStatus exists = probeExists(client, "/" + targetPath, options, probeErr);
		if (exists == ExistsStatus::Error) {
			res.status = cancelled(options) ? SendStatus::Cancelled : SendStatus::Error;
			res.error = probeErr;
			return res;
		}
		if (exists == ExistsStatus::Exists) {
			if (options.onClash == ClashPolicy::Ask || options.onClash == ClashPolicy::Fail) {
				res.status = SendStatus::Clash;
				res.delugePath = targetPath;
				res.error = "file already exists on Deluge: " + targetPath;
				return res;
			}
			// KeepBoth: find first free "<name> 2.XML", "<name> 3.XML", ...
			bool foundFree = false;
			for (int n = 2; n <= kMaxKeepBothAttempts + 1; ++n) {
				if (cancelled(options)) {
					res.status = SendStatus::Cancelled;
					res.error = "cancelled";
					return res;
				}
				const std::string cand = keepBothCandidate(normPath, n);
				const ExistsStatus st = probeExists(client, "/" + cand, options, probeErr);
				if (st == ExistsStatus::Error) {
					res.status = cancelled(options) ? SendStatus::Cancelled : SendStatus::Error;
					res.error = probeErr;
					return res;
				}
				if (st == ExistsStatus::Missing) {
					targetPath = cand;
					foundFree = true;
					break;
				}
			}
			if (!foundFree) {
				res.status = SendStatus::Error;
				res.error = "no free Keep-both name available on Deluge for: " + normPath;
				return res;
			}
		}
	}
	res.delugePath = targetPath;

	if (cancelled(options)) {
		res.status = SendStatus::Cancelled;
		res.error = "cancelled";
		return res;
	}

	// 4. Open for writing (write: 1 creates missing directories and truncates existing files). A try that timed out
	// may have run: it then created (or, with Replace, emptied) the file and holds a write handle on the Deluge. The
	// retry is part of the same request, so a cancel waits until both tries are done.
	const std::string wirePath = "/" + targetPath;
	const bool replacing = (options.onClash == ClashPolicy::Replace);
	uint32_t fid = 0;
	bool openTimedOut = false;
	std::string openReason;
	const OpenReply first = client.openFile(wirePath, /*forWrite=*/true, options.timeout);
	openTimedOut = first.timedOut;
	if (first.transportOk && first.err == kFrOk && first.fid != 0) {
		fid = first.fid;
	}
	else {
		const OpenReply retry = client.openFile(wirePath, /*forWrite=*/true, options.timeout, retryOf(first));
		openTimedOut = openTimedOut || retry.timedOut;
		if (retry.transportOk && retry.err == kFrOk && retry.fid != 0) {
			fid = retry.fid;
		}
		else if (retry.earlier.answered && retry.earlier.err == kFrOk && retry.earlier.fid != 0) {
			fid = retry.earlier.fid;
		}
		else if (!retry.transportOk) {
			openReason = "open for write failed: " + retry.error;
		}
		else {
			openReason = "open for write failed: "
			             + (retry.err != kFrOk ? formatFresult(retry.err) : std::string("invalid fid 0"));
		}
	}
	if (fid == 0) {
		// A cancel that came while the open's tries ran reads as cancelled (CancelSend, spec-v2 §7.2); the cleanup is
		// the same.
		const bool wasCancelled = cancelled(options);
		res.status = wasCancelled ? SendStatus::Cancelled : SendStatus::Error;
		const std::string reason = wasCancelled ? "cancelled (" + openReason + ")" : openReason;
		res.error = reason;
		if (!openTimedOut) {
			return res;
		}
		// An open that timed out may have created the file: remove it, unless it may be the user's own (Replace).
		if (!replacing) {
			res.error = cleanupPartialFile(client, 0, /*closeFirst=*/false, wirePath, options.timeout, reason);
		}
		else {
			if (std::string settleErr; !settleStrayWriteOpens(client, 0, options.timeout, &settleErr)) {
				res.error += "; " + settleErr;
			}
			res.error += "; the open may have emptied the file on the Deluge";
		}
		return res;
	}

	// Close any other handle the tries opened before a block goes through `fid`: left open, it would later write its
	// stale directory entry (an empty file) over the sent one.
	if (std::string settleErr; !settleStrayWriteOpens(client, fid, options.timeout, &settleErr)) {
		res.status = SendStatus::Error;
		res.error = cleanupPartialFile(client, fid, /*closeFirst=*/true, wirePath, options.timeout, settleErr);
		return res;
	}

	uint64_t offset = 0;

	// 5. Write blocks (512 bytes default), one request at a time, checking each reply's size and retrying once.
	while (offset < size) {
		if (cancelled(options)) {
			res.status = SendStatus::Cancelled;
			res.bytesSent = offset;
			res.error = cleanupPartialFile(client, fid, /*closeFirst=*/true, wirePath, options.timeout, "cancelled");
			return res;
		}
		const size_t chunk = std::min<size_t>(options.blockSize, size - offset);
		const auto describe = [&](const WriteReply& w) {
			const std::string at = "write failed at offset " + std::to_string(offset) + ": ";
			if (!w.transportOk) {
				return at + w.error;
			}
			if (w.err != kFrOk) {
				return at + formatFresult(w.err);
			}
			return "short write at offset " + std::to_string(offset) + ": wrote " + std::to_string(w.size) + " of "
			       + std::to_string(chunk) + " bytes";
		};
		const WriteReply firstWrite =
		    client.writeBlock(fid, static_cast<uint32_t>(offset), data + offset, chunk, options.timeout);
		bool blockOk = firstWrite.transportOk && firstWrite.err == kFrOk && firstWrite.size == chunk;
		std::string failReason;
		if (!blockOk) {
			if (cancelled(options)) {
				res.status = SendStatus::Cancelled;
				res.bytesSent = offset;
				res.error =
				    cleanupPartialFile(client, fid, /*closeFirst=*/true, wirePath, options.timeout, "cancelled");
				return res;
			}
			// Writing the same bytes at the same offset again is harmless, so either try's success will do.
			const WriteReply retry = client.writeBlock(fid, static_cast<uint32_t>(offset), data + offset, chunk,
			                                           options.timeout, retryOf(firstWrite));
			blockOk = (retry.transportOk && retry.err == kFrOk && retry.size == chunk)
			          || (retry.earlier.answered && retry.earlier.err == kFrOk && retry.earlier.size == chunk);
			failReason = describe(retry);
		}
		if (!blockOk) {
			res.status = SendStatus::Error;
			res.bytesSent = offset;
			res.error = cleanupPartialFile(client, fid, /*closeFirst=*/true, wirePath, options.timeout, failReason);
			return res;
		}
		offset += chunk;
		res.bytesSent = offset;
		if (options.onProgress) {
			options.onProgress(SendProgress{offset, size});
		}
	}

	if (size == 0 && options.onProgress) {
		options.onProgress(SendProgress{0, 0});
	}

	if (cancelled(options)) {
		res.status = SendStatus::Cancelled;
		res.error = cleanupPartialFile(client, fid, /*closeFirst=*/true, wirePath, options.timeout, "cancelled");
		return res;
	}

	// 6. Close the file (retry once; delete the partial file if neither try closed it).
	std::string closeDetail;
	if (closeWithRetry(client, fid, options.timeout, &closeDetail)) {
		res.status = SendStatus::Ok;
		res.bytesSent = size;
		return res;
	}
	res.status = SendStatus::Error;
	res.error = cleanupPartialFile(client, fid, /*closeFirst=*/false, wirePath, options.timeout,
	                               "close failed: " + closeDetail);
	return res;
}
bool loadCardFile(std::string_view cardFolder, std::string_view cardPath, CardFile* out, std::string* errorOut) {
	std::string normPath;
	if (!normalizeCardPath(cardPath, &normPath, errorOut)) {
		return false;
	}
	std::error_code ec;
	const std::filesystem::path root = std::filesystem::weakly_canonical(std::filesystem::path(cardFolder), ec);
	if (ec || !std::filesystem::is_directory(root, ec)) {
		*errorOut = "card folder not found: " + std::string(cardFolder);
		return false;
	}
	const std::filesystem::path fullPath = std::filesystem::weakly_canonical(root / normPath, ec);
	if (ec || !std::filesystem::is_regular_file(fullPath, ec)) {
		*errorOut = "file not found in card folder: " + normPath;
		return false;
	}
	// Ensure resolved path does not escape cardFolder (e.g., via symlink).
	const auto rel = fullPath.lexically_relative(root);
	if (rel.empty() || *rel.begin() == "..") {
		*errorOut = "path escapes card folder: " + normPath;
		return false;
	}

	std::ifstream in(fullPath, std::ios::binary | std::ios::ate);
	if (!in) {
		*errorOut = "failed to open file: " + fullPath.string();
		return false;
	}
	const std::streamsize fileSize = in.tellg();
	if (fileSize < 0) {
		*errorOut = "failed to stat file: " + fullPath.string();
		return false;
	}
	in.seekg(0, std::ios::beg);
	std::vector<uint8_t> bytes(static_cast<size_t>(fileSize));
	if (fileSize > 0 && !in.read(reinterpret_cast<char*>(bytes.data()), fileSize)) {
		*errorOut = "failed to read file: " + fullPath.string();
		return false;
	}
	out->cardPath = std::move(normPath);
	out->bytes = std::move(bytes);
	return true;
}

namespace {

SendResult loadFailed(std::string_view cardPath, std::string error) {
	SendResult res;
	res.status = SendStatus::Error;
	std::string norm;
	if (normalizeCardPath(cardPath, &norm, nullptr)) {
		res.delugePath = norm;
	}
	res.error = std::move(error);
	return res;
}

} // namespace

SendResult sendCardFile(SysexLink& link, std::string_view cardFolder, std::string_view cardPath,
                        const SendOptions& options) {
	CardFile file;
	std::string err;
	if (!loadCardFile(cardFolder, cardPath, &file, &err)) {
		return loadFailed(cardPath, std::move(err));
	}
	return sendBytes(link, file.cardPath, file.bytes.data(), file.bytes.size(), options);
}

SendResult sendCardFileVia(const LinkFactory& openLink, std::string_view cardFolder, std::string_view cardPath,
                           const SendOptions& options) {
	CardFile file;
	std::string err;
	if (!loadCardFile(cardFolder, cardPath, &file, &err)) {
		return loadFailed(cardPath, std::move(err));
	}
	std::unique_ptr<SysexLink> link = openLink(&err);
	if (!link) {
		SendResult res;
		res.status = SendStatus::Error;
		res.error = std::move(err);
		return res;
	}
	return sendBytes(*link, file.cardPath, file.bytes.data(), file.bytes.size(), options);
}

bool readFile(SysexLink& link, std::string_view cardPath, std::vector<uint8_t>* dataOut,
              std::chrono::milliseconds timeout, std::string* errorOut) {
	std::string normPath;
	if (!normalizeCardPath(cardPath, &normPath, errorOut)) {
		return false;
	}
	SmSysexClient client(link);
	SessionInfo sess;
	if (!client.openSession(kDefaultSessionTag, &sess, timeout, errorOut)) {
		return false;
	}
	const std::string wirePath = "/" + normPath;
	const OpenReply openRep = client.openFile(wirePath, /*forWrite=*/false, timeout);
	if (!openRep.transportOk) {
		if (errorOut != nullptr) {
			*errorOut = "open for read failed: " + openRep.error;
		}
		return false;
	}
	if (openRep.err != kFrOk || openRep.fid == 0) {
		if (errorOut != nullptr) {
			*errorOut = "open for read failed: " + formatFresult(openRep.err);
		}
		return false;
	}

	std::vector<uint8_t> buf;
	buf.reserve(openRep.size);
	uint32_t addr = 0;
	bool ok = true;
	while (addr < openRep.size) {
		const uint32_t want = std::min<uint32_t>(static_cast<uint32_t>(kDefaultBlockSize), openRep.size - addr);
		const ReadReply rrep = client.readBlock(openRep.fid, addr, want, timeout);
		if (!rrep.transportOk) {
			if (errorOut != nullptr) {
				*errorOut = "read failed: " + rrep.error;
			}
			ok = false;
			break;
		}
		if (rrep.err != kFrOk) {
			if (errorOut != nullptr) {
				*errorOut = "read failed: " + formatFresult(rrep.err);
			}
			ok = false;
			break;
		}
		if (rrep.data.empty()) {
			break;
		}
		buf.insert(buf.end(), rrep.data.begin(), rrep.data.end());
		addr += static_cast<uint32_t>(rrep.data.size());
	}
	(void)client.closeFile(openRep.fid, timeout);
	if (ok && dataOut != nullptr) {
		*dataOut = std::move(buf);
	}
	return ok;
}

} // namespace deluge::engine::send
