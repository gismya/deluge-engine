// MIDI input (E9): the portable half. The CoreMIDI half is coremidi_input.cpp.
#include "pump/midi_in.h"

#include "pump/pump.h"

#include <algorithm>
#include <thread>

namespace deluge::engine::pump {

bool PumpMidiSink::push(const uint8_t* bytes, size_t len) {
	return pump_.pushMidi(bytes, len);
}

bool parseMidiInSpec(std::string_view text, std::optional<MidiInputSelection>* sel, std::string* err) {
	if (text.empty()) {
		*err = "--midi-in needs `all` or an input's name (see `deluge-engine midi-inputs`)";
		return false;
	}
	if (sel->has_value() && (text == "all" || (*sel)->all)) {
		*err = "--midi-in all can't go with another --midi-in";
		return false;
	}
	if (text == "all") {
		*sel = MidiInputSelection{};
		return true;
	}
	if (!sel->has_value()) {
		*sel = MidiInputSelection{false, {}};
	}
	(*sel)->names.emplace_back(text);
	return true;
}

MidiInputSelection selectionFromNames(std::vector<std::string> names) {
	MidiInputSelection sel;
	sel.all = names.empty();
	sel.names = std::move(names);
	return sel;
}

std::string describe(const MidiInputSelection& sel) {
	if (sel.all) {
		return "every input";
	}
	std::string out;
	for (const std::string& n : sel.names) {
		out += (out.empty() ? "'" : ", '") + n + "'";
	}
	return out;
}

SelectionMatch matchSelection(const MidiInputSelection& sel, const std::vector<MidiInputDevice>& inputs) {
	SelectionMatch m;
	if (sel.all) {
		m.take = inputs;
		return m;
	}
	std::vector<bool> taken(inputs.size(), false);
	for (const std::string& name : sel.names) {
		bool found = false;
		for (size_t i = 0; i < inputs.size(); ++i) {
			if (inputs[i].name == name) {
				taken[i] = true;
				found = true;
			}
		}
		if (!found) {
			for (size_t i = 0; i < inputs.size(); ++i) {
				if (std::to_string(inputs[i].uniqueId) == name) {
					taken[i] = true;
					found = true;
				}
			}
		}
		if (!found && std::find(m.missing.begin(), m.missing.end(), name) == m.missing.end()) {
			m.missing.push_back(name);
		}
	}
	for (size_t i = 0; i < inputs.size(); ++i) {
		if (taken[i]) {
			m.take.push_back(inputs[i]);
		}
	}
	return m;
}

bool MidiInputListTracker::update(const std::vector<MidiInputDevice>& list) {
	if (seen_ && list == last_) {
		return false;
	}
	seen_ = true;
	last_ = list;
	return true;
}

namespace {

// Bytes in a MIDI 1.0 message, from its status byte (system common and real time; channel voice).
size_t systemLength(uint8_t status) {
	switch (status) {
	case 0xF1:
	case 0xF3:
		return 2;
	case 0xF2:
		return 3;
	default:
		return 1; // F6, F8-FF; F0/F7/F4/F5/F9/FD never come as type 1 messages with data
	}
}

size_t voiceLength(uint8_t status) {
	const uint8_t kind = status & 0xF0;
	return kind == 0xC0 || kind == 0xD0 ? 2 : 3;
}

} // namespace

size_t umpToMidi1(const uint32_t* words, size_t available, uint8_t out[8], size_t* used) {
	*used = 0;
	if (available == 0) {
		return 0;
	}
	const uint32_t w0 = words[0];
	const uint32_t type = w0 >> 28;
	// Message sizes in words by type (UMP 1.1, table 4): 0-2 and 6-7 one, 3-4 and 8-A two, B-C three, 5 and D-F four.
	static constexpr size_t kWords[16] = {1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4};
	const size_t size = kWords[type];
	if (available < size) {
		return 0;
	}
	*used = size;
	const auto byte = [&](uint32_t w, int shift) { return static_cast<uint8_t>((w >> shift) & 0xFF); };
	switch (type) {
	case 0x1: { // system common / real time
		const uint8_t status = byte(w0, 16);
		const size_t n = systemLength(status);
		out[0] = status;
		if (n > 1) {
			out[1] = byte(w0, 8) & 0x7F;
		}
		if (n > 2) {
			out[2] = byte(w0, 0) & 0x7F;
		}
		return n;
	}
	case 0x2: { // MIDI 1.0 channel voice
		const uint8_t status = byte(w0, 16);
		if ((status & 0x80) == 0 || status >= 0xF0) {
			return 0;
		}
		const size_t n = voiceLength(status);
		out[0] = status;
		out[1] = byte(w0, 8) & 0x7F;
		if (n > 2) {
			out[2] = byte(w0, 0) & 0x7F;
		}
		return n;
	}
	case 0x3: { // SysEx7: status 0 complete, 1 start, 2 continue, 3 end
		const uint32_t w1 = words[1];
		const uint32_t status = (w0 >> 20) & 0xF;
		if (status > 3) {
			return 0;
		}
		const size_t count = std::min<size_t>((w0 >> 16) & 0xF, 6);
		const uint8_t data[6] = {byte(w0, 8), byte(w0, 0), byte(w1, 24), byte(w1, 16), byte(w1, 8), byte(w1, 0)};
		size_t n = 0;
		if (status == 0 || status == 1) {
			out[n++] = 0xF0;
		}
		for (size_t i = 0; i < count; ++i) {
			out[n++] = data[i] & 0x7F;
		}
		if (status == 0 || status == 3) {
			out[n++] = 0xF7;
		}
		return n;
	}
	default:
		return 0;
	}
}

void MidiReceiver::receive(const uint32_t* words, size_t count, bool dropSysex) {
	// Entering: count in, then check closing (both seq_cst, so close() either sees us inside or we see it closing).
	if (inside_.fetch_add(1) != 0) {
		// Another thread is inside: the sink has one producer, so this one drops its words.
		inside_.fetch_sub(1);
		uint64_t bytes = 0;
		size_t pos = 0;
		uint8_t out[8];
		while (pos < count) {
			size_t used = 0;
			bytes += umpToMidi1(words + pos, count - pos, out, &used);
			if (used == 0) {
				break;
			}
			pos += used;
		}
		dropped_.fetch_add(bytes, std::memory_order_relaxed);
		return;
	}
	if (closing_.load()) {
		inside_.fetch_sub(1);
		return;
	}
	size_t pos = 0;
	uint8_t out[8];
	while (pos < count) {
		size_t used = 0;
		const size_t n = umpToMidi1(words + pos, count - pos, out, &used);
		if (used == 0) {
			break;
		}
		pos += used;
		if (n == 0 || (dropSysex && (words[pos - used] >> 28) == 0x3)) {
			continue;
		}
		if (sink_.push(out, n)) {
			received_.fetch_add(n, std::memory_order_relaxed);
		}
		else {
			dropped_.fetch_add(n, std::memory_order_relaxed);
		}
	}
	inside_.fetch_sub(1);
}

void MidiReceiver::close() {
	closing_.store(true);
	while (inside_.load() != 0) {
		std::this_thread::yield();
	}
}

} // namespace deluge::engine::pump
