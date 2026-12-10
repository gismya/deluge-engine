// The Deluge's MIDI port for Send to a Deluge (E61, spec-v2 §7.1): which CoreMIDI destination is the Deluge, SysEx
// as UMP SysEx7 words and back, and the CoreMIDI link the sender talks through. Portable header: no firmware,
// protobuf or Apple headers. The Apple code is in coremidi_deluge.cpp (spec §3.5).
//
//   std::string port;
//   auto link = openDelugeMidiLink("", {"Deluge Engine"}, &port, &err);   // found by name (§7.1)
//   send::sendCardFile(*link, folder, path, options);   // the sender's thread
//   link.reset();                                       // the Deluge's SysEx goes to the firmware again
//
// While a link is open, SysEx from the Deluge's source goes to the link, not to the MIDI input (the firmware): the
// MIDI input drops SysEx7 from that source (MidiReceiver::receive's dropSysex). Its other messages still go through.
#pragma once

#include "send/link.h"

#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::pump {

// Devices.deluge_ports (spec-v2 §7.1): the destinations whose name contains "Deluge", in list order, without
// duplicates and without `own` (this process's virtual input, "Deluge Engine": it contains "Deluge" too).
std::vector<std::string> delugePortCandidates(const std::vector<std::string>& destinations,
                                              const std::vector<std::string>& own);

// The port a send uses (spec-v2 §7.1). `wanted` (SetDevices.deluge_port, `--port`) when set: it must be one of
// `destinations`, by its exact name. Empty: the first candidate whose name ends in "Port 1", else the only candidate.
// Empty with `err` when there is none, or several and none ends in "Port 1".
std::string pickDelugePort(const std::vector<std::string>& destinations, const std::string& wanted,
                           const std::vector<std::string>& own, std::string* err);

// One complete SysEx message (F0 ... F7) as UMP SysEx7 messages (two words each, group 0, up to 6 data bytes each:
// status complete, or start, continue ..., end), as CoreMIDI takes them on a port opened for MIDI 1.0. Empty when
// `data` isn't a SysEx message or holds a byte of 0x80 or more between F0 and F7.
std::vector<uint32_t> sysexToUmp(const uint8_t* data, size_t len);

// Collects SysEx messages from UMP words (one packet's worth per feed). SysEx7 pieces are joined into F0 ... F7
// messages; every other UMP message is skipped. A message longer than `maxBytes` is dropped, and so is one cut short
// by a new start. One thread.
class SysexAssembler {
public:
	explicit SysexAssembler(size_t maxBytes = 64 * 1024) : maxBytes_(maxBytes) {}
	void feed(const uint32_t* words, size_t count, const std::function<void(std::vector<uint8_t>&&)>& onMessage);

private:
	size_t maxBytes_;
	std::vector<uint8_t> buf_;
	bool inMessage_ = false;
	bool overflow_ = false;
};

// What the link's CoreMIDI input port hands the sender: UMP words in from CoreMIDI's receive thread, whole SysEx
// messages out to the sender's thread. Keeps at most `maxMessages` (the oldest go first).
class SysexInbox {
public:
	explicit SysexInbox(size_t maxMessages = 256) : maxMessages_(maxMessages) {}
	// CoreMIDI's receive thread.
	void feed(const uint32_t* words, size_t count);
	// The sender's thread: the next message, waiting up to `timeout`. False on a timeout or after close().
	bool pop(std::vector<uint8_t>& out, std::chrono::milliseconds timeout);
	// pop() returns false from now on, at once.
	void close();

private:
	size_t maxMessages_;
	std::mutex mutex_;
	std::condition_variable cv_;
	SysexAssembler assembler_;
	std::deque<std::vector<uint8_t>> messages_;
	bool closed_ = false;
};

// The MIDI destinations there are now (online ones), by display name. Empty with `err` when CoreMIDI can't be reached.
std::vector<std::string> listMidiDestinations(std::string* err = nullptr);

// Calls `onChange` whenever a MIDI endpoint comes, goes or is renamed, from CoreMIDI's notification thread with its
// locks held: hand the work on to another thread and return. Destroying the handle stops the calls: once it is gone,
// `onChange` isn't running and won't run again.
std::shared_ptr<void> watchMidiDestinations(std::function<void()> onChange);

// Opens the link to the Deluge: picks the port (pickDelugePort over listMidiDestinations), sends to that destination
// and listens to the source on the same device (the same entity, else the source with the same name), whatever the
// MIDI input has selected. `portOut`: the port it took. Null with `err` when there is no port or CoreMIDI refuses.
std::unique_ptr<send::SysexLink> openDelugeMidiLink(const std::string& wanted, const std::vector<std::string>& own,
                                                    std::string* portOut, std::string* err);

} // namespace deluge::engine::pump
