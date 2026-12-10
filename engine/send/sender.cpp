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

ExistsStatus probeExists(SmSysexClient& client, std::string_view delugePath, const SendOptions& opts,
                         std::string& errorOut) {
	OpenReply openRep;
	for (int attempt = 0; attempt < 2; ++attempt) {
		openRep = client.openFile(delugePath, /*forWrite=*/false, opts.timeout);
		if (openRep.transportOk
		    && (openRep.err == kFrOk || openRep.err == kFrNoFile || openRep.err == kFrNoPath)) {
			break;
		}
		if (cancelled(opts)) {
			errorOut = "cancelled";
			return ExistsStatus::Error;
		}
	}
	if (!openRep.transportOk) {
		errorOut = "clash check open failed: " + openRep.error;
		return ExistsStatus::Error;
	}
	if (openRep.err == kFrNoFile || openRep.err == kFrNoPath) {
		return ExistsStatus::Missing;
	}
	if (openRep.err != kFrOk) {
		errorOut = "clash check open failed: " + formatFresult(openRep.err);
		return ExistsStatus::Error;
	}

	// File exists: close the read handle (retry once, ignore close error since probe already succeeded).
	if (openRep.fid != 0) {
		for (int attempt = 0; attempt < 2; ++attempt) {
			const SimpleReply closeRep = client.closeFile(openRep.fid, opts.timeout);
			if (closeRep.transportOk) {
				break;
			}
		}
	}
	return ExistsStatus::Exists;
}

std::string cleanupPartialFile(SmSysexClient& client, uint32_t fid, bool closeFirst, std::string_view delugePath,
                               std::chrono::milliseconds timeout, const std::string& reason) {
	if (closeFirst && fid != 0) {
		for (int attempt = 0; attempt < 2; ++attempt) {
			const SimpleReply cr = client.closeFile(fid, timeout);
			if (cr.transportOk) {
				break;
			}
		}
	}

	SimpleReply delRep;
	for (int attempt = 0; attempt < 2; ++attempt) {
		delRep = client.deleteFile(delugePath, timeout);
		if (delRep.transportOk && (delRep.err == kFrOk || delRep.err == kFrNoFile)) {
			return reason + "; partial file removed";
		}
	}
	const std::string delDetail = !delRep.transportOk ? delRep.error : formatFresult(delRep.err);
	return reason + "; failed to remove partial file (" + delDetail + ")";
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

	// 4. Open for writing (write: 1 creates missing directories and truncates existing files).
	const std::string wirePath = "/" + targetPath;
	OpenReply openRep;
	for (int attempt = 0; attempt < 2; ++attempt) {
		openRep = client.openFile(wirePath, /*forWrite=*/true, options.timeout);
		if (openRep.transportOk && openRep.err == kFrOk && openRep.fid != 0) {
			break;
		}
		if (cancelled(options)) {
			res.status = SendStatus::Cancelled;
			res.error = "cancelled";
			return res;
		}
	}
	if (!openRep.transportOk) {
		res.status = SendStatus::Error;
		res.error = "open for write failed: " + openRep.error;
		// An unanswered write `open` may still have created the file. The clash check found nothing at this path,
		// so remove it. With Replace the file may be the user's own: leave it.
		if (options.onClash != ClashPolicy::Replace) {
			res.error = cleanupPartialFile(client, 0, /*closeFirst=*/false, wirePath, options.timeout, res.error);
		}
		return res;
	}
	if (openRep.err != kFrOk || openRep.fid == 0) {
		res.status = SendStatus::Error;
		res.error = "open for write failed: "
		            + (openRep.err != kFrOk ? formatFresult(openRep.err) : std::string("invalid fid 0"));
		return res;
	}

	const uint32_t fid = openRep.fid;
	uint64_t offset = 0;

	// 5. Write blocks (512 bytes default), one request at a time, verifying reply size and retrying once on failure.
	while (offset < size) {
		if (cancelled(options)) {
			res.status = SendStatus::Cancelled;
			res.bytesSent = offset;
			res.error = cleanupPartialFile(client, fid, /*closeFirst=*/true, wirePath, options.timeout, "cancelled");
			return res;
		}
		const size_t chunk = std::min<size_t>(options.blockSize, size - offset);
		WriteReply wrep;
		std::string failReason;
		bool blockOk = false;
		for (int attempt = 0; attempt < 2; ++attempt) {
			wrep = client.writeBlock(fid, static_cast<uint32_t>(offset), data + offset, chunk, options.timeout);
			if (wrep.transportOk && wrep.err == kFrOk && wrep.size == chunk) {
				blockOk = true;
				break;
			}
			if (!wrep.transportOk) {
				failReason = "write failed at offset " + std::to_string(offset) + ": " + wrep.error;
			}
			else if (wrep.err != kFrOk) {
				failReason = "write failed at offset " + std::to_string(offset) + ": " + formatFresult(wrep.err);
			}
			else {
				failReason = "short write at offset " + std::to_string(offset) + ": wrote " + std::to_string(wrep.size)
				             + " of " + std::to_string(chunk) + " bytes";
			}
			if (cancelled(options)) {
				res.status = SendStatus::Cancelled;
				res.bytesSent = offset;
				res.error =
				    cleanupPartialFile(client, fid, /*closeFirst=*/true, wirePath, options.timeout, "cancelled");
				return res;
			}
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

	// 6. Close the file (retry once on failure; delete partial file if close fails twice).
	SimpleReply closeRep;
	for (int attempt = 0; attempt < 2; ++attempt) {
		closeRep = client.closeFile(fid, options.timeout);
		if (closeRep.transportOk && closeRep.err == kFrOk) {
			res.status = SendStatus::Ok;
			res.bytesSent = size;
			return res;
		}
	}
	const std::string closeReason =
	    !closeRep.transportOk ? ("close failed: " + closeRep.error) : ("close failed: " + formatFresult(closeRep.err));
	res.status = SendStatus::Error;
	res.error = cleanupPartialFile(client, fid, /*closeFirst=*/false, wirePath, options.timeout, closeReason);
	return res;
}

SendResult sendCardFile(SysexLink& link, std::string_view cardFolder, std::string_view cardPath,
                        const SendOptions& options) {
	SendResult res;
	std::string normPath;
	if (!normalizeCardPath(cardPath, &normPath, &res.error)) {
		res.status = SendStatus::Error;
		return res;
	}
	res.delugePath = normPath;

	std::error_code ec;
	const std::filesystem::path root = std::filesystem::weakly_canonical(std::filesystem::path(cardFolder), ec);
	if (ec || !std::filesystem::is_directory(root, ec)) {
		res.status = SendStatus::Error;
		res.error = "card folder not found: " + std::string(cardFolder);
		return res;
	}
	const std::filesystem::path fullPath = std::filesystem::weakly_canonical(root / normPath, ec);
	if (ec || !std::filesystem::is_regular_file(fullPath, ec)) {
		res.status = SendStatus::Error;
		res.error = "file not found in card folder: " + normPath;
		return res;
	}
	// Ensure resolved path does not escape cardFolder (e.g., via symlink).
	const auto rel = fullPath.lexically_relative(root);
	if (rel.empty() || *rel.begin() == "..") {
		res.status = SendStatus::Error;
		res.error = "path escapes card folder: " + normPath;
		return res;
	}

	std::ifstream in(fullPath, std::ios::binary | std::ios::ate);
	if (!in) {
		res.status = SendStatus::Error;
		res.error = "failed to open file: " + fullPath.string();
		return res;
	}
	const std::streamsize fileSize = in.tellg();
	if (fileSize < 0) {
		res.status = SendStatus::Error;
		res.error = "failed to stat file: " + fullPath.string();
		return res;
	}
	in.seekg(0, std::ios::beg);
	std::vector<uint8_t> bytes(static_cast<size_t>(fileSize));
	if (fileSize > 0 && !in.read(reinterpret_cast<char*>(bytes.data()), fileSize)) {
		res.status = SendStatus::Error;
		res.error = "failed to read file: " + fullPath.string();
		return res;
	}

	return sendBytes(link, normPath, bytes.data(), bytes.size(), options);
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
