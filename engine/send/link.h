#pragma once

#include <chrono>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace deluge::engine::send {

// Transport under the smSysex sender (spec-v2 §7.1): carries complete MIDI SysEx messages (0xF0 ... 0xF7).
// Implemented by UdpLink (tests/CI, --deluge-udp) here and by CoreMidiLink in E61.
class SysexLink {
public:
	virtual ~SysexLink() = default;

	// Sends one complete SysEx message (starting with 0xF0 and ending with 0xF7).
	virtual bool send(const uint8_t* data, size_t len, std::string* errorOut = nullptr) = 0;

	// Waits up to `timeout` for the next complete SysEx message (0xF0 ... 0xF7).
	// Returns true and populates `out` on a message. Returns false on timeout (leaving `errorOut` empty) or
	// on transport error (setting `errorOut` when non-null).
	virtual bool receive(std::vector<uint8_t>& out, std::chrono::milliseconds timeout,
	                     std::string* errorOut = nullptr) = 0;
};

} // namespace deluge::engine::send
