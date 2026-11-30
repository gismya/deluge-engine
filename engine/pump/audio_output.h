// Audio output backends (E21, spec §3.8): `--audio null|default|NAME`.
// Portable header: no firmware, protobuf or Apple headers. The Apple code is all in coreaudio_output.cpp (spec §3.5).
//
// A backend pulls the Mixer (mixer.h) on its own thread: the null backend from a timer, CoreAudio from its render
// callback. One backend pulls a Mixer at a time: to change outputs (E16's SetDevices), stop() the old one before
// start() on the new. Two backends pulling one Mixer at once share its scratch buffers and break removeSource().
//
//   AudioSpec spec;  parseAudioSpec(arg, &spec, &err);
//   Mixer mixer;     mixer.addSource(&fifoSource);           // E8;  E16 adds its player the same way
//   auto out = openOutput(spec, mixer, options, &err);  out->start(&err);  ...  out->stop();
#pragma once

#include "pump/mixer.h"

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::pump {

struct AudioSpec {
	enum class Kind { Null, Default, Named };
	Kind kind = Kind::Null;
	std::string name; // Named only: an output's name, or its UID
};

// `null` and `default` are keywords: a device named either is reached by its UID. Empty is an error.
bool parseAudioSpec(std::string_view text, AudioSpec* out, std::string* err);
std::string describe(const AudioSpec& spec);

struct OutputOptions {
	// Null backend: write every pulled frame to this 24-bit WAV (tests). Empty: drop them.
	std::string capturePath;
	// Null backend: frames per timer tick (a device's buffer size).
	size_t periodFrames = 256;
	// Errors after start(), from the backend's thread (a capture write failing, a device vanishing).
	std::function<void(const std::string&)> onError;
};

class AudioOutput {
public:
	virtual ~AudioOutput() = default;
	// Starts pulling the mixer. False with `err` set when the output can't start; nothing is pulled then.
	virtual bool start(std::string* err) = 0;
	// Stops pulling; when it returns the backend no longer calls the mixer. Idempotent. The destructor stops too.
	virtual void stop() = 0;
	// What is playing, for logs: "null", "null (capture PATH)", or the device's name.
	virtual std::string description() const = 0;
	// The null backend: how often its timer woke more than a period late, so it started its schedule again from then
	// rather than pull the missed periods in a burst. Devices: 0.
	virtual uint64_t lateWakes() const { return 0; }
	// The device it plays to (CoreAudio's AudioObjectID, as OutputDevice::id has it), or 0: the null backend, or one
	// that follows the system default.
	virtual uint32_t deviceId() const { return 0; }
};

// Makes the backend for `spec`. A Named spec that matches no output fails here, before any device is opened, with
// the outputs there are in `err`. A capture path with anything but the null backend fails too.
std::unique_ptr<AudioOutput> openOutput(const AudioSpec& spec, Mixer& mixer, const OutputOptions& options,
                                        std::string* err);

// ---- The list of outputs (CoreAudio). Reading it opens no device.

struct OutputDevice {
	std::string name;
	std::string uid; // stable across reconnects; unique
	bool isDefault = false;
	// CoreAudio's AudioObjectID: a device unplugged and plugged back in comes back under the same name and UID with a
	// new one, and an output bound to the old one plays nowhere (#83).
	uint32_t id = 0;

	bool operator==(const OutputDevice&) const = default;
};

std::vector<OutputDevice> listOutputs(std::string* err = nullptr);

// Calls `onChange` with the new list, on a backend thread, whenever an output comes or goes or the system default
// changes, including a change between the first list and the watch starting. Stops when the handle is destroyed;
// when the destructor returns, `onChange` is no longer running. Never destroy the handle from inside `onChange`:
// the destructor waits for the watch's own queue, so it aborts with a message rather than deadlock.
class OutputWatch {
public:
	virtual ~OutputWatch() = default;
};
std::unique_ptr<OutputWatch> watchOutputs(std::function<void(const std::vector<OutputDevice>&)> onChange,
                                          std::string* err = nullptr);

// Remembers the last list and says whether a new one differs. CoreAudio sends several notifications for one
// change (the device list, then the default), so the watch reports only real changes.
class OutputListTracker {
public:
	bool update(const std::vector<OutputDevice>& list);

private:
	bool seen_ = false;
	std::vector<OutputDevice> last_;
};

// Puts the calling thread in the OS's real-time class, as an audio device's own IO thread is: woken every
// `periodFrames` (at 44.1 kHz) with up to half of that to compute. For the threads that feed a backend (the pump's
// engine thread, the null backend's timer): at the default priority a busy machine can wake them tens of ms late,
// longer than the FIFO lasts. False with `err` when the OS refuses; the thread runs on at its old priority.
// (Apple code: implemented in coreaudio_output.cpp, spec §3.5.)
bool makeThreadRealtime(size_t periodFrames, std::string* err = nullptr);

// The null backend directly, for tests and for front ends that never want a device.
std::unique_ptr<AudioOutput> makeNullOutput(Mixer& mixer, const OutputOptions& options);

} // namespace deluge::engine::pump
