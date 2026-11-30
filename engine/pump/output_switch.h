// Which output the mixer plays to, and changing it (E16: the audio half of SetDevices, spec §7.4). Portable C++.
//
// One backend pulls a Mixer at a time (audio_output.h), so a change stops the old output before it starts the new.
// The GUI chooses an output by name; when that output goes away (unplugged), the switch plays to the system default
// and goes back to the chosen one when it returns. A chosen output that isn't there yet (the GUI sends its saved
// choice at every start, spec §7.7) stays chosen the same way. One that comes back under a new device ID (unplugged
// and plugged in between two lists) is opened again (#83).
//
// `--audio null` pins the null backend: the Engine never opens a device then, whatever SetDevices asks, so a test or
// an agent that runs the GUI against the Engine can't reach the speakers (AGENTS.md).
#pragma once

#include "pump/audio_output.h"

#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace deluge::engine::pump {

class OutputSwitch {
public:
	// Makes the backend for a spec, not started yet (production: openOutput with the Mixer and options).
	using Opener = std::function<std::unique_ptr<AudioOutput>(const AudioSpec&, std::string* err)>;

	OutputSwitch(AudioSpec initial, Opener open);
	~OutputSwitch(); // stops the output
	OutputSwitch(const OutputSwitch&) = delete;
	OutputSwitch& operator=(const OutputSwitch&) = delete;

	// Opens and starts the initial output. False with `err`: nothing plays.
	bool start(std::string* err);

	// Chooses `spec` (from SetDevices: an empty name is the default output). Stops what plays and starts the new
	// output; when that one already plays, changes nothing (no dropout: the GUI sends SetDevices on every connect).
	// When the new one fails, it stays chosen (it plays once outputsChanged lists it), the default plays meanwhile,
	// and it returns false with `err`. Pinned to null: remembers nothing, changes nothing, returns true.
	bool select(const AudioSpec& spec, std::string* err);

	// A new list of outputs (from watchOutputs). The chosen output gone while it plays: plays to the default and
	// returns a message saying so. The chosen output back, or listed under another device ID than the one playing:
	// plays to it (again). Otherwise returns "".
	std::string outputsChanged(const std::vector<OutputDevice>& list);

	bool pinnedToNull() const { return pinned_; }
	bool running() const;
	// The playing backend's late timer wakes (AudioOutput::lateWakes; the null backend's), for logs.
	uint64_t lateWakes() const;
	AudioSpec chosen() const;
	AudioSpec active() const;
	std::string description() const;

private:
	// Stops the current output and starts one for `spec`. Holds mutex_.
	bool openLocked(const AudioSpec& spec, std::string* err);

	const bool pinned_;
	Opener open_;
	mutable std::mutex mutex_;
	AudioSpec chosen_;
	AudioSpec active_;
	std::unique_ptr<AudioOutput> out_;
};

// Whether `spec` names an output in `list` (by name, then UID, as openOutput matches). Null and Default always do.
bool outputPresent(const AudioSpec& spec, const std::vector<OutputDevice>& list);

} // namespace deluge::engine::pump
