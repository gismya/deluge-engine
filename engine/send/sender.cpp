#include "send/sender.h"

#include "send/sender_steps.h"

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <limits>
#include <string>
#include <vector>

namespace deluge::engine::send {

namespace {

constexpr int kMaxKeepBothAttempts = 1000;

using detail::cancelled;

// What sendBytes refuses before it opens a session.
bool checkSendable(size_t size, const uint8_t* data, const SendOptions& options, std::string* errorOut) {
	if (options.blockSize == 0 || options.blockSize > 768) {
		*errorOut = "invalid block size";
		return false;
	}
	if (size > 0 && data == nullptr) {
		*errorOut = "null data pointer with non-zero size";
		return false;
	}
	if (size > std::numeric_limits<uint32_t>::max()) {
		*errorOut = "file exceeds 4 GiB smSysex offset limit";
		return false;
	}
	return true;
}

using detail::ExistsStatus;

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

} // namespace

ExistsStatus detail::probeExists(SmSysexClient& client, std::string_view delugePath, const SendOptions& opts,
                                 std::string& errorOut, uint64_t* sizeOut, std::string_view failPrefix) {
	const auto decisive = [](int err) { return err == kFrOk || err == kFrNoFile || err == kFrNoPath; };
	// The answer that decides, and every read handle the Deluge opened, so none is left open.
	bool answered = false;
	int err = -1;
	uint64_t size = 0;
	std::string transportError;
	std::vector<uint32_t> fids;

	const OpenReply first = client.openFile(delugePath, /*forWrite=*/false, opts.timeout);
	if (first.transportOk) {
		answered = true;
		err = first.err;
		size = first.size;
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
			size = retry.earlier.size;
			if (retry.earlier.err == kFrOk && retry.earlier.fid != 0) {
				fids.push_back(retry.earlier.fid);
			}
		}
		if (retry.transportOk) {
			answered = true;
			err = retry.err;
			size = retry.size;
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
		errorOut = std::string(failPrefix) + transportError;
		return ExistsStatus::Error;
	}
	if (err == kFrNoFile || err == kFrNoPath) {
		return ExistsStatus::Missing;
	}
	if (err != kFrOk) {
		errorOut = std::string(failPrefix) + formatFresult(err);
		return ExistsStatus::Error;
	}
	if (sizeOut != nullptr) {
		*sizeOut = size;
	}
	return ExistsStatus::Exists;
}

namespace {

using detail::probeExists;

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

namespace detail {

Target resolveTarget(SmSysexClient& client, const std::string& normPath, const SendOptions& options) {
	Target out;
	out.path = normPath;
	if (options.onClash == ClashPolicy::Replace) {
		out.status = SendStatus::Ok;
		return out;
	}
	const auto stopped = [&](std::string error) {
		out.status = cancelled(options) ? SendStatus::Cancelled : SendStatus::Error;
		out.error = std::move(error);
		return out;
	};
	if (cancelled(options)) {
		return stopped("cancelled");
	}
	std::string probeErr;
	const ExistsStatus exists = probeExists(client, "/" + normPath, options, probeErr);
	if (exists == ExistsStatus::Error) {
		return stopped(probeErr);
	}
	if (exists == ExistsStatus::Missing) {
		out.status = SendStatus::Ok;
		return out;
	}
	if (options.onClash == ClashPolicy::Ask || options.onClash == ClashPolicy::Fail) {
		out.status = SendStatus::Clash;
		out.error = "file already exists on Deluge: " + normPath;
		return out;
	}
	// KeepBoth: find first free "<name> 2.XML", "<name> 3.XML", ...
	for (int n = 2; n <= kMaxKeepBothAttempts + 1; ++n) {
		if (cancelled(options)) {
			return stopped("cancelled");
		}
		const std::string cand = keepBothCandidate(normPath, n);
		const ExistsStatus st = probeExists(client, "/" + cand, options, probeErr);
		if (st == ExistsStatus::Error) {
			return stopped(probeErr);
		}
		if (st == ExistsStatus::Missing) {
			out.status = SendStatus::Ok;
			out.path = cand;
			return out;
		}
	}
	out.status = SendStatus::Error;
	out.error = "no free Keep-both name available on Deluge for: " + normPath;
	return out;
}

Written writeFile(SmSysexClient& client, const std::string& targetPath, const uint8_t* data, size_t size,
                  bool replacing, const SendOptions& options, const std::function<void(uint64_t)>& onBlock) {
	Written res;
	if (cancelled(options)) {
		res.status = SendStatus::Cancelled;
		res.error = "cancelled";
		return res;
	}

	// 4. Open for writing (write: 1 creates missing directories and truncates existing files). A try that timed out
	// may have run: it then created (or, with Replace, emptied) the file and holds a write handle on the Deluge. The
	// retry is part of the same request, so a cancel waits until both tries are done.
	const std::string wirePath = "/" + targetPath;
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
			res.bytes = offset;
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
				res.bytes = offset;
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
			res.bytes = offset;
			res.error = cleanupPartialFile(client, fid, /*closeFirst=*/true, wirePath, options.timeout, failReason);
			return res;
		}
		offset += chunk;
		res.bytes = offset;
		if (onBlock) {
			onBlock(offset);
		}
	}
	if (size == 0 && onBlock) {
		onBlock(0);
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
		res.bytes = size;
		return res;
	}
	res.status = SendStatus::Error;
	res.error = cleanupPartialFile(client, fid, /*closeFirst=*/false, wirePath, options.timeout,
	                               "close failed: " + closeDetail);
	return res;
}

} // namespace detail

SendResult sendBytes(SysexLink& link, std::string_view cardPath, const uint8_t* data, size_t size,
                     const SendOptions& options) {
	SendResult res;
	std::string normPath;
	if (!normalizeCardPath(cardPath, &normPath, &res.error)) {
		res.status = SendStatus::Error;
		return res;
	}
	res.delugePath = normPath;
	if (std::string err; !checkSendable(size, data, options, &err)) {
		res.status = SendStatus::Error;
		res.error = std::move(err);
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
	if (!client.openSession(options.sessionTag, &sess, options.timeout, &res.error)) {
		res.status = SendStatus::Error;
		return res;
	}

	// 2 & 3. Clash check and Keep-both free-name search.
	const detail::Target target = detail::resolveTarget(client, normPath, options);
	res.delugePath = target.path;
	if (target.status != SendStatus::Ok) {
		res.status = target.status;
		res.error = target.error;
		return res;
	}

	// 4-6. Open, write, close.
	const auto onBlock = [&](uint64_t done) {
		if (options.onProgress) {
			options.onProgress(SendProgress{done, size});
		}
	};
	const detail::Written written = detail::writeFile(client, target.path, data, size,
	                                                  options.onClash == ClashPolicy::Replace, options, onBlock);
	res.status = written.status;
	res.bytesSent = written.bytes;
	res.error = written.error;
	return res;
}

CardFileState findCardFile(std::string_view cardFolder, std::string_view cardPath, std::string* normPathOut,
                           uint64_t* sizeOut, std::string* errorOut) {
	std::string normPath;
	if (!normalizeCardPath(cardPath, &normPath, errorOut)) {
		return CardFileState::Refused;
	}
	std::error_code ec;
	const std::filesystem::path root = std::filesystem::weakly_canonical(std::filesystem::path(cardFolder), ec);
	if (ec || !std::filesystem::is_directory(root, ec)) {
		*errorOut = "card folder not found: " + std::string(cardFolder);
		return CardFileState::Refused;
	}
	*normPathOut = normPath;
	const std::filesystem::path fullPath = std::filesystem::weakly_canonical(root / normPath, ec);
	if (ec || !std::filesystem::is_regular_file(fullPath, ec)) {
		*errorOut = "file not found in card folder: " + normPath;
		return CardFileState::Missing;
	}
	// Ensure resolved path does not escape cardFolder (e.g., via symlink).
	const auto rel = fullPath.lexically_relative(root);
	if (rel.empty() || *rel.begin() == "..") {
		*errorOut = "path escapes card folder: " + normPath;
		return CardFileState::Refused;
	}
	const uintmax_t size = std::filesystem::file_size(fullPath, ec);
	if (ec) {
		*errorOut = "failed to stat file: " + fullPath.string();
		return CardFileState::Refused;
	}
	*sizeOut = static_cast<uint64_t>(size);
	return CardFileState::Found;
}

bool loadCardFile(std::string_view cardFolder, std::string_view cardPath, CardFile* out, std::string* errorOut) {
	std::string normPath;
	uint64_t ignored = 0;
	if (findCardFile(cardFolder, cardPath, &normPath, &ignored, errorOut) != CardFileState::Found) {
		return false;
	}
	std::error_code ec;
	const std::filesystem::path fullPath =
	    std::filesystem::weakly_canonical(std::filesystem::path(cardFolder) / normPath, ec);
	std::ifstream in(fullPath, std::ios::binary | std::ios::ate);
	if (ec || !in) {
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

SendResult sendCardFile(SysexLink& link, std::string_view cardFolder, std::string_view cardPath,
                        const SendOptions& options) {
	CardFile file;
	std::string err;
	if (!loadCardFile(cardFolder, cardPath, &file, &err)) {
		return loadFailed(cardPath, std::move(err));
	}
	return sendBytes(link, file.cardPath, file.bytes.data(), file.bytes.size(), options);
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
