#pragma once

#include "send/link.h"

#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::send {

// Parses "LISTEN:SEND" (ports 1..65535). Returns false and sets errorOut on bad syntax or out-of-range port.
bool parseUdpSpec(std::string_view spec, int* listenPortOut, int* sendPortOut, std::string* errorOut = nullptr);

// DIN-over-UDP SysexLink matching v1 §3.7 (`deluge-engine probe --din-udp LISTEN:SEND` / deluge_probe.py UdpLink).
// Binds 127.0.0.1:listenPort and sends raw MIDI bytes to 127.0.0.1:sendPort.
// Strips MIDI real-time bytes (>= 0xF8) that may appear inside SysEx on DIN and reassembles 0xF0..0xF7 frames.
class UdpLink final : public SysexLink {
public:
	UdpLink() = default;
	~UdpLink() override;

	UdpLink(const UdpLink&) = delete;
	UdpLink& operator=(const UdpLink&) = delete;

	// Opens and binds 127.0.0.1:listenPort (0 picks an ephemeral port) and sends to 127.0.0.1:sendPort.
	bool open(int listenPort, int sendPort, std::string* errorOut = nullptr);
	void close();

	bool isOpen() const { return sock_ >= 0; }
	int boundListenPort() const { return boundListenPort_; }

	bool send(const uint8_t* data, size_t len, std::string* errorOut = nullptr) override;
	bool receive(std::vector<uint8_t>& out, std::chrono::milliseconds timeout,
	             std::string* errorOut = nullptr) override;

private:
	bool extractMessage(std::vector<uint8_t>& out);

	int sock_ = -1;
	int boundListenPort_ = 0;
	int sendPort_ = 0;
	std::vector<uint8_t> rxBuf_;
};

} // namespace deluge::engine::send
