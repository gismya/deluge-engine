// Sending a preset with the samples it names (E55, spec-v2 §13.5): sendCardFileVia and samplePathsIn.
#include "send/sender.h"
#include "send/sender_steps.h"

#include <algorithm>
#include <cctype>
#include <map>
#include <string>
#include <vector>

namespace deluge::engine::send {

namespace {

using detail::cancelled;

// FAT matches names without case (ASCII only: card paths are ASCII, normalizeCardPath).
std::string folded(std::string_view s) {
	std::string out(s);
	for (char& c : out) {
		c = static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
	}
	return out;
}

bool endsWithXml(std::string_view path) {
	return path.size() >= 4 && folded(path.substr(path.size() - 4)) == ".XML";
}

// "SAMPLES/DRUMS" and "Kick.wav" for "SAMPLES/DRUMS/Kick.wav"; "" and the name at the root.
std::pair<std::string, std::string> splitFolder(const std::string& cardPath) {
	const size_t slash = cardPath.rfind('/');
	if (slash == std::string::npos) {
		return {"", cardPath};
	}
	return {cardPath.substr(0, slash), cardPath.substr(slash + 1)};
}

// "; 1 sample sent before it stays on the Deluge" (or "; 2 samples ... stay"); empty for none.
std::string samplesStay(size_t n) {
	if (n == 0) {
		return "";
	}
	return "; " + std::to_string(n) + (n == 1 ? " sample sent before it stays" : " samples sent before it stay")
	       + " on the Deluge";
}

struct Sample {
	std::string cardPath; // normalized
	bool local = false;   // the card folder has it
	uint64_t size = 0;    // its size there
};

// Entries per `dir` request. The firmware sends a reply whole or not at all, and over DIN it drops one that doesn't fit
// its 1 KiB TX buffer (MIDICableDINPorts::sendSysex): an entry is about 70 bytes plus its name, so 4 fit names of
// up to ~150 characters, and 1 fits any FAT name (255).
constexpr uint32_t kDirPageLines = 4;

enum class Listing {
	Listed,     // `sizesOut` holds the folder's files (none for a folder the Deluge hasn't got)
	Unanswered, // no reply even one entry at a time (a name the link can't carry?), or an entry without a name:
	            // `sizesOut` is left empty, so each file is asked for instead
	Failed,     // an error, or a cancel: `errorOut` says which
};

// A folder's files on the Deluge, by folded name.
Listing listFolder(SmSysexClient& client, const std::string& folder, const SendOptions& options,
                   std::map<std::string, uint64_t>* sizesOut, std::string* errorOut) {
	const std::string wire = "/" + folder;
	uint32_t offset = 0;
	uint32_t lines = kDirPageLines;
	for (;;) {
		if (cancelled(options)) {
			*errorOut = "cancelled";
			return Listing::Failed;
		}
		const DirReply reply = client.listDir(wire, offset, lines, options.timeout);
		if (!reply.transportOk) {
			if (lines > 1) {
				// Maybe too big for the link: ask again from the same offset, one entry a time from now on (the
				// firmware reopens the folder when the offset isn't where its last listing stopped).
				lines = 1;
				continue;
			}
			sizesOut->clear();
			return Listing::Unanswered;
		}
		if (reply.err == kFrNoPath || reply.err == kFrNoFile) {
			return Listing::Listed; // no such folder: none of its samples is there
		}
		if (reply.err != kFrOk) {
			*errorOut = "listing " + wire + " on the Deluge failed: " + formatFresult(reply.err);
			return Listing::Failed;
		}
		if (reply.unparsed > 0) {
			// An entry this can't read might be one of the samples: don't trust the listing.
			sizesOut->clear();
			return Listing::Unanswered;
		}
		for (const DirEntry& entry : reply.entries) {
			if (!entry.isFolder()) {
				sizesOut->emplace(folded(entry.name), entry.size);
			}
		}
		if (reply.listed < lines) {
			return Listing::Listed;
		}
		offset += static_cast<uint32_t>(reply.listed);
	}
}

enum class ProbeResult {
	Exists,
	Missing,
	Failed, // `errorOut` says why: "cancelled" for a cancel, as every cancel's error starts
};

// Whether the Deluge has the sample at `cardPath`, by `open` for reading; Exists gives its size.
ProbeResult probeSample(SmSysexClient& client, const std::string& cardPath, const SendOptions& options,
                        uint64_t* sizeOut, std::string* errorOut) {
	std::string why;
	const detail::ExistsStatus there =
	    detail::probeExists(client, "/" + cardPath, options, why, sizeOut, "open failed: ");
	if (there == detail::ExistsStatus::Error) {
		*errorOut = cancelled(options) ? "cancelled" : "checking sample " + cardPath + " on the Deluge: " + why;
		return ProbeResult::Failed;
	}
	return there == detail::ExistsStatus::Exists ? ProbeResult::Exists : ProbeResult::Missing;
}

std::string nothingSentReason(const SendResult& res) {
	std::string out = "nothing was sent:";
	if (!res.sizeClashes.empty()) {
		out += " the Deluge has another file at the same path (a sample is never replaced):";
		for (size_t i = 0; i < res.sizeClashes.size(); ++i) {
			const SampleSizeClash& c = res.sizeClashes[i];
			out += (i == 0 ? " " : "; ") + c.cardPath + " (" + std::to_string(c.size) + " bytes here, "
			       + std::to_string(c.delugeSize) + " on the Deluge)";
		}
		if (!res.missing.empty()) {
			out += ";";
		}
	}
	if (!res.missing.empty()) {
		out += " neither the card folder nor the Deluge has";
		for (size_t i = 0; i < res.missing.size(); ++i) {
			out += (i == 0 ? " " : ", ") + res.missing[i];
		}
	}
	return out;
}

} // namespace

std::vector<std::string> samplePathsIn(std::string_view xml) {
	std::vector<std::string> out;
	std::vector<std::string> seen;
	const auto add = [&](std::string_view value) {
		if (value.empty()) {
			return;
		}
		std::string key = folded(value);
		if (std::find(seen.begin(), seen.end(), key) != seen.end()) {
			return;
		}
		seen.push_back(std::move(key));
		out.emplace_back(value);
	};
	constexpr std::string_view kName = "fileName";
	for (size_t at = xml.find(kName); at != std::string_view::npos; at = xml.find(kName, at + kName.size())) {
		const size_t after = at + kName.size();
		if (at > 0 && xml[at - 1] == '<') {
			// <fileName>value</fileName>
			if (after < xml.size() && xml[after] == '>') {
				const size_t end = xml.find('<', after + 1);
				if (end != std::string_view::npos) {
					add(xml.substr(after + 1, end - after - 1));
				}
			}
			continue;
		}
		// fileName="value", as an attribute: whitespace before, '=' after (maybe with whitespace).
		if (at == 0 || !std::isspace(static_cast<unsigned char>(xml[at - 1]))) {
			continue;
		}
		size_t p = after;
		while (p < xml.size() && std::isspace(static_cast<unsigned char>(xml[p]))) {
			++p;
		}
		if (p >= xml.size() || xml[p] != '=') {
			continue;
		}
		++p;
		while (p < xml.size() && std::isspace(static_cast<unsigned char>(xml[p]))) {
			++p;
		}
		if (p >= xml.size() || (xml[p] != '"' && xml[p] != '\'')) {
			continue;
		}
		const char quote = xml[p];
		const size_t end = xml.find(quote, p + 1);
		if (end != std::string_view::npos) {
			add(xml.substr(p + 1, end - p - 1));
		}
	}
	return out;
}

SendResult sendCardFileVia(const LinkFactory& openLink, std::string_view cardFolder, std::string_view cardPath,
                           const SendOptions& options) {
	CardFile preset;
	std::string err;
	if (!loadCardFile(cardFolder, cardPath, &preset, &err)) {
		return loadFailed(cardPath, std::move(err));
	}

	// The samples it names, found in the card folder before any link opens.
	std::vector<Sample> samples;
	std::vector<std::string> seen; // folded card paths: "/SAMPLES/a.wav" and "samples/A.WAV" are one file
	if (endsWithXml(preset.cardPath)) {
		const std::string_view text(reinterpret_cast<const char*>(preset.bytes.data()), preset.bytes.size());
		for (const std::string& named : samplePathsIn(text)) {
			Sample sample;
			std::string why;
			const CardFileState state = findCardFile(cardFolder, named, &sample.cardPath, &sample.size, &why);
			if (state == CardFileState::Refused) {
				return loadFailed(cardPath,
				                  "the preset names a sample that can't be sent: " + named + " (" + why + ")");
			}
			sample.local = (state == CardFileState::Found);
			if (std::find(seen.begin(), seen.end(), folded(sample.cardPath)) != seen.end()) {
				continue;
			}
			seen.push_back(folded(sample.cardPath));
			samples.push_back(std::move(sample));
		}
	}

	std::unique_ptr<SysexLink> link = openLink(&err);
	if (!link) {
		SendResult res;
		res.status = SendStatus::Error;
		res.error = std::move(err);
		return res;
	}

	SendResult res;
	res.delugePath = preset.cardPath;
	const auto stop = [&](SendStatus status, std::string error) {
		res.status = status;
		res.error = std::move(error);
		return res;
	};
	if (options.blockSize == 0 || options.blockSize > 768) {
		return stop(SendStatus::Error, "invalid block size");
	}
	if (cancelled(options)) {
		return stop(SendStatus::Cancelled, "cancelled");
	}

	// 1. One session for every file.
	SmSysexClient client(*link);
	SessionInfo sess;
	if (!client.openSession(options.sessionTag, &sess, options.timeout, &err)) {
		return stop(SendStatus::Error, err);
	}

	// The first SendProgress, with no files yet: the Deluge is being checked.
	SendPlan plan;
	if (options.onProgress) {
		options.onProgress(SendProgress{0, 0, &plan, 0, 0});
	}

	// 2. What the Deluge has: a `dir` of each sample folder, judged by path and size.
	std::map<std::string, std::map<std::string, uint64_t>> folders; // folded folder -> folded name -> size
	for (const Sample& sample : samples) {
		const std::string folder = splitFolder(sample.cardPath).first;
		if (folders.contains(folded(folder))) {
			continue;
		}
		std::map<std::string, uint64_t>& sizes = folders[folded(folder)];
		if (listFolder(client, folder, options, &sizes, &err) == Listing::Failed) {
			return stop(cancelled(options) ? SendStatus::Cancelled : SendStatus::Error, err);
		}
	}
	// A sample the listing hasn't got is asked for with `open` for reading, which gives its size: `write: 1` truncates,
	// so a sample is written only where the Deluge has said twice that there's no file.
	for (const Sample& sample : samples) {
		const auto [folder, name] = splitFolder(sample.cardPath);
		std::map<std::string, uint64_t>& sizes = folders[folded(folder)];
		if (sizes.contains(folded(name))) {
			continue;
		}
		uint64_t size = 0;
		if (const ProbeResult there = probeSample(client, sample.cardPath, options, &size, &err);
		    there == ProbeResult::Failed) {
			return stop(cancelled(options) ? SendStatus::Cancelled : SendStatus::Error, err);
		}
		else if (there == ProbeResult::Exists) {
			sizes.emplace(folded(name), size);
		}
	}
	for (const Sample& sample : samples) {
		const auto [folder, name] = splitFolder(sample.cardPath);
		const std::map<std::string, uint64_t>& sizes = folders[folded(folder)];
		const auto there = sizes.find(folded(name));
		if (there == sizes.end()) {
			if (sample.local) {
				plan.files.push_back({sample.cardPath, sample.size});
			}
			else {
				res.missing.push_back(sample.cardPath);
			}
		}
		else if (!sample.local || there->second == sample.size) {
			plan.present.push_back(sample.cardPath); // the Deluge's is the one the preset plays
		}
		else {
			res.sizeClashes.push_back({sample.cardPath, sample.size, there->second});
		}
	}
	res.present = plan.present;
	if (!res.sizeClashes.empty() || !res.missing.empty()) {
		return stop(SendStatus::Error, nothingSentReason(res));
	}

	// 3. The preset's own clash (Ask, Replace, Keep both, Fail), before any sample goes; checked again before the
	// preset's write when samples went first.
	const detail::Target target = detail::resolveTarget(client, preset.cardPath, options);
	res.delugePath = target.path;
	if (target.status != SendStatus::Ok) {
		return stop(target.status, target.error);
	}
	plan.files.push_back({target.path, preset.bytes.size()});

	// 4. The samples, then the preset, last.
	uint64_t total = 0;
	for (const PlannedFile& file : plan.files) {
		total += file.size;
	}
	uint64_t before = 0; // the bytes of the files already sent
	for (size_t i = 0; i < plan.files.size(); ++i) {
		const PlannedFile& file = plan.files[i];
		const bool isPreset = (i + 1 == plan.files.size());
		const auto progress = [&](uint64_t fileDone) {
			if (options.onProgress) {
				options.onProgress(SendProgress{before + fileDone, total, &plan, i, fileDone});
			}
		};
		CardFile sample;
		const CardFile* bytes = &preset;
		if (!isPreset) {
			if (!loadCardFile(cardFolder, file.cardPath, &sample, &err)) {
				return stop(SendStatus::Error, "sample " + file.cardPath + ": " + err);
			}
			if (sample.bytes.size() != file.size) {
				return stop(SendStatus::Error, "sample " + file.cardPath + " changed in the card folder while sending");
			}
			bytes = &sample;
		}
		if (cancelled(options)) {
			break; // between files: nothing partial to remove
		}
		if (!isPreset) {
			// Checked again just before the write: a file there now (the Deluge recorded one, say) is never truncated.
			uint64_t delugeSize = 0;
			const ProbeResult there = probeSample(client, file.cardPath, options, &delugeSize, &err);
			if (there == ProbeResult::Failed && cancelled(options)) {
				break;
			}
			if (there != ProbeResult::Missing) {
				const std::string why = there == ProbeResult::Failed
				                            ? err
				                            : file.cardPath + " is on the Deluge now (" + std::to_string(delugeSize)
				                                  + " bytes); a sample is never replaced";
				return stop(SendStatus::Error, why + "; the preset wasn't sent" + samplesStay(res.sent.size()));
			}
		}
		if (isPreset && i > 0 && options.onClash != ClashPolicy::Replace) {
			// The samples took a while, and a file may have come to the preset's path meanwhile (the user saved one on
			// the Deluge): `write: 1` would truncate it. Step 3's rule again: Ask and Fail stop with a clash (a resend
			// finds the samples there), Keep both picks the first free name again.
			const detail::Target again = detail::resolveTarget(client, preset.cardPath, options);
			if (again.status == SendStatus::Cancelled) {
				break;
			}
			res.delugePath = again.path;
			if (again.status != SendStatus::Ok) {
				return stop(again.status, again.error + "; the preset wasn't sent" + samplesStay(res.sent.size()));
			}
			plan.files[i].cardPath = again.path;
		}
		progress(0);
		const detail::Written written =
		    detail::writeFile(client, file.cardPath, bytes->bytes.data(), bytes->bytes.size(),
		                      isPreset && options.onClash == ClashPolicy::Replace, options,
		                      file.size == 0 ? std::function<void(uint64_t)>() : progress);
		res.bytesSent += written.bytes;
		if (written.status != SendStatus::Ok) {
			std::string error = written.error;
			if (!isPreset) {
				// "cancelled; partial file removed" stays first: it is what the GUI shows (CancelSend, §7.2).
				error += " (sample " + file.cardPath + "); the preset wasn't sent" + samplesStay(res.sent.size());
			}
			return stop(written.status, error);
		}
		res.sent.push_back(file.cardPath);
		before += file.size;
	}
	if (res.sent.size() < plan.files.size()) {
		return stop(SendStatus::Cancelled, "cancelled before " + plan.files[res.sent.size()].cardPath
		                                       + "; the preset wasn't sent" + samplesStay(res.sent.size()));
	}
	res.status = SendStatus::Ok;
	return res;
}

} // namespace deluge::engine::send
