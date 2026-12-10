// Devices{audio_outputs, midi_inputs, deluge_ports} (spec §7.4, spec-v2 §10.4): sent at start and whenever a list
// changes. Every message carries every list (the GUI replaces them all on each one), so the audio side (PlayerHandler,
// E16), the MIDI side (LiveHandler, E12) and the Deluge ports (SendHandler, E61) report through one DevicesReporter.
#pragma once

#include "server/handler.h"

#include <mutex>
#include <string>
#include <vector>

namespace deluge::engine::server {

class DevicesReporter {
public:
	// Any thread. Once started, a list that differs from the last one sends Devices; before start() it is only kept.
	void setAudioOutputs(std::vector<std::string> names);
	void setMidiInputs(std::vector<std::string> names);
	void setDelugePorts(std::vector<std::string> names);
	// Sends Devices with both lists now, and from then on whenever one changes. `sender` stays valid until stop().
	void start(MessageSender& sender);
	void stop();

	std::vector<std::string> audioOutputs() const;
	std::vector<std::string> midiInputs() const;
	std::vector<std::string> delugePorts() const;

private:
	void sendLocked();

	mutable std::mutex mutex_;
	MessageSender* sender_ = nullptr;
	std::vector<std::string> audio_;
	std::vector<std::string> midi_;
	std::vector<std::string> deluge_;
};

} // namespace deluge::engine::server
