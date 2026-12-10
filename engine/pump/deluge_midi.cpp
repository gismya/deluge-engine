// The Deluge's MIDI port (E61, spec-v2 §7.1): the portable half. The CoreMIDI half is coremidi_deluge.cpp.
#include "pump/deluge_midi.h"

#include "pump/midi_in.h"

#include <algorithm>

namespace deluge::engine::pump {

namespace {

constexpr std::string_view kDeluge = "Deluge";
constexpr std::string_view kPortOne = "Port 1";

std::string quoted(const std::vector<std::string>& names) {
	std::string out;
	for (const std::string& n : names) {
		out += (out.empty() ? "'" : ", '") + n + "'";
	}
	return out;
}

} // namespace

std::vector<std::string> delugePortCandidates(const std::vector<std::string>& destinations,
                                              const std::vector<std::string>& own) {
	std::vector<std::string> out;
	for (const std::string& name : destinations) {
		if (name.find(kDeluge) == std::string::npos || std::find(own.begin(), own.end(), name) != own.end()
		    || std::find(out.begin(), out.end(), name) != out.end()) {
			continue;
		}
		out.push_back(name);
	}
	return out;
}

std::string pickDelugePort(const std::vector<std::string>& destinations, const std::string& wanted,
                           const std::vector<std::string>& own, std::string* err) {
	if (!wanted.empty()) {
		if (std::find(destinations.begin(), destinations.end(), wanted) != destinations.end()) {
			return wanted;
		}
		*err = "no MIDI port named '" + wanted + "' is there now";
		return {};
	}
	const std::vector<std::string> candidates = delugePortCandidates(destinations, own);
	for (const std::string& name : candidates) {
		if (name.ends_with(kPortOne)) {
			return name;
		}
	}
	if (candidates.size() == 1) {
		return candidates.front();
	}
	if (candidates.empty()) {
		*err = "no Deluge found: no MIDI port has \"Deluge\" in its name";
	}
	else {
		*err = "no Deluge found: several MIDI ports have \"Deluge\" in their name and none ends in \"Port 1\" ("
		       + quoted(candidates) + "); choose one";
	}
	return {};
}

std::vector<uint32_t> sysexToUmp(const uint8_t* data, size_t len) {
	if (data == nullptr || len < 2 || data[0] != 0xF0 || data[len - 1] != 0xF7) {
		return {};
	}
	const uint8_t* payload = data + 1;
	const size_t n = len - 2;
	if (std::any_of(payload, payload + n, [](uint8_t b) { return b >= 0x80; })) {
		return {};
	}
	std::vector<uint32_t> words;
	words.reserve(2 * std::max<size_t>(1, (n + 5) / 6));
	size_t pos = 0;
	do {
		const size_t take = std::min<size_t>(6, n - pos);
		const bool first = pos == 0;
		const bool last = pos + take == n;
		// Status: 0 complete in one, 1 start, 2 continue, 3 end.
		const uint32_t status = first && last ? 0 : first ? 1 : last ? 3 : 2;
		uint8_t b[6] = {};
		std::copy_n(payload + pos, take, b);
		words.push_back((0x3u << 28) | (status << 20) | (static_cast<uint32_t>(take) << 16) | (uint32_t{b[0]} << 8)
		                | b[1]);
		words.push_back((uint32_t{b[2]} << 24) | (uint32_t{b[3]} << 16) | (uint32_t{b[4]} << 8) | b[5]);
		pos += take;
	} while (pos < n);
	return words;
}

void SysexAssembler::feed(const uint32_t* words, size_t count,
                          const std::function<void(std::vector<uint8_t>&&)>& onMessage) {
	size_t pos = 0;
	uint8_t out[8];
	while (pos < count) {
		size_t used = 0;
		const size_t n = umpToMidi1(words + pos, count - pos, out, &used);
		if (used == 0) {
			return;
		}
		const bool sysex = (words[pos] >> 28) == 0x3;
		pos += used;
		if (!sysex || n == 0) {
			continue;
		}
		if (out[0] == 0xF0) {
			// A start (or a whole message): whatever was being collected was cut short.
			buf_.clear();
			inMessage_ = true;
			overflow_ = false;
		}
		else if (!inMessage_) {
			continue; // a continue or end with no start
		}
		if (!overflow_) {
			if (buf_.size() + n > maxBytes_) {
				overflow_ = true;
				buf_.clear();
			}
			else {
				buf_.insert(buf_.end(), out, out + n);
			}
		}
		if (out[n - 1] == 0xF7) {
			inMessage_ = false;
			if (!overflow_) {
				onMessage(std::move(buf_));
			}
			buf_.clear();
			overflow_ = false;
		}
	}
}

void SysexInbox::feed(const uint32_t* words, size_t count) {
	bool added = false;
	{
		std::lock_guard<std::mutex> lock(mutex_);
		if (closed_) {
			return;
		}
		assembler_.feed(words, count, [&](std::vector<uint8_t>&& m) {
			if (messages_.size() >= maxMessages_) {
				messages_.pop_front();
			}
			messages_.push_back(std::move(m));
			added = true;
		});
	}
	if (added) {
		cv_.notify_all();
	}
}

bool SysexInbox::pop(std::vector<uint8_t>& out, std::chrono::milliseconds timeout) {
	std::unique_lock<std::mutex> lock(mutex_);
	if (!cv_.wait_for(lock, timeout, [this] { return closed_ || !messages_.empty(); }) || closed_) {
		return false;
	}
	out = std::move(messages_.front());
	messages_.pop_front();
	return true;
}

void SysexInbox::close() {
	{
		std::lock_guard<std::mutex> lock(mutex_);
		closed_ = true;
		messages_.clear();
	}
	cv_.notify_all();
}

} // namespace deluge::engine::pump
