// MIDI input (E9, spec §3.8): the CoreMIDI backend that feeds the pump's MIDI queue, the list of inputs and its
// changes, and `--midi-in all|NAME`. Portable header: no firmware, protobuf or Apple headers. The Apple code is all in
// coremidi_input.cpp (spec §3.5).
//
//   std::optional<MidiInputSelection> sel;  parseMidiInSpec("all", &sel, &err);
//   PumpMidiSink sink(pump);                                   // the CoreMIDI callback pushes onto the pump's queue
//   auto in = openMidiInput(sink, options, &err);              // the virtual input "Deluge Engine" is there now
//   std::vector<std::string> missing = in->select(*sel);        // and the chosen inputs are connected
//   ...  in.reset();                                            // before the pump (the sink) goes
//
// Threads: select(), connected() and the destructor from one control thread at a time. The backend calls the sink
// from CoreMIDI's receive thread, and onInputsChanged from its own notification thread.
//
// E12 (serve) plugs in here: SetDevices.midi_inputs[] -> select(selectionFromNames(...)); missing names -> an
// ErrorReply (they connect by themselves if they appear later); Devices.midi_inputs[] -> names from listMidiInputs()
// at connect, then from onInputsChanged.
#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::pump {

class Pump;

// The virtual input other apps on this Mac send to (a CoreMIDI destination they see as "Deluge Engine").
inline constexpr std::string_view kVirtualInputName = "Deluge Engine";

// Where the backend puts the bytes it receives, one whole MIDI message (or one piece of a SysEx) per call. Called on
// CoreMIDI's receive thread: no locks, no allocation, no waiting. False: the bytes were dropped (a full queue).
class MidiSink {
public:
	virtual ~MidiSink() = default;
	virtual bool push(const uint8_t* bytes, size_t len) = 0;
};

// The pump's MIDI queue as a sink (Pump::pushMidi: lock-free, all or nothing).
class PumpMidiSink : public MidiSink {
public:
	explicit PumpMidiSink(Pump& pump) : pump_(pump) {}
	bool push(const uint8_t* bytes, size_t len) override;

private:
	Pump& pump_;
};

// Which inputs to listen to: every one there is (and every one that comes later), or the named ones. An input is
// named by its display name (as `midi-inputs` and Devices list it) or by its CoreMIDI unique ID in decimal.
struct MidiInputSelection {
	bool all = true;
	std::vector<std::string> names; // when !all

	bool operator==(const MidiInputSelection&) const = default;
};

// `--midi-in all|NAME`: `all` selects every input; anything else adds one name (the option repeats). `sel` starts
// empty (no --midi-in yet). `all` with any other --midi-in, or an empty value, is an error.
bool parseMidiInSpec(std::string_view text, std::optional<MidiInputSelection>* sel, std::string* err);
// SetDevices.midi_inputs[] (spec §7.4): empty means every input.
MidiInputSelection selectionFromNames(std::vector<std::string> names);
std::string describe(const MidiInputSelection& sel);

struct MidiInputDevice {
	std::string name;     // display name, e.g. "IAC Driver Bus 1"
	int32_t uniqueId = 0; // CoreMIDI's kMIDIPropertyUniqueID: stable across reconnects
	bool operator==(const MidiInputDevice&) const = default;
};

// The inputs (CoreMIDI sources) there are now, online ones only. Not this process's own virtual input (that is a
// destination). Empty with `err` set when CoreMIDI can't be reached.
std::vector<MidiInputDevice> listMidiInputs(std::string* err = nullptr);

// Which of `inputs` a selection takes, and the names it gives that match none of them. A name matches a display
// name first, then a unique ID; when several inputs share a display name, all of them are taken.
struct SelectionMatch {
	std::vector<MidiInputDevice> take;
	std::vector<std::string> missing;
};
SelectionMatch matchSelection(const MidiInputSelection& sel, const std::vector<MidiInputDevice>& inputs);

// Remembers the last list and says whether a new one differs: CoreMIDI sends several notifications for one change.
class MidiInputListTracker {
public:
	bool update(const std::vector<MidiInputDevice>& list);

private:
	bool seen_ = false;
	std::vector<MidiInputDevice> last_;
};

// One Universal MIDI Packet message (MIDI 1.0 protocol, as CoreMIDI delivers to a port opened for it) as MIDI 1.0
// bytes. `words` holds `available` words starting at a message. Writes at most 8 bytes to `out` and returns how many:
// 0 for messages with no MIDI 1.0 bytes (utility, MIDI 2.0 voice, data messages). `*used` is the message's size in
// words (0 when `available` is too short for it). SysEx7 pieces come out with F0 on the first and F7 on the last.
// Real-time safe.
size_t umpToMidi1(const uint32_t* words, size_t available, uint8_t out[8], size_t* used);

// The backend's receiving end, portable so it can be tested without CoreMIDI: decodes UMP words, hands each message
// to the sink, counts. receive() is real-time safe (atomics only). It is meant for one thread at a time; a second
// thread that comes in while one is inside drops its words (counted) rather than break the single-producer sink.
class MidiReceiver {
public:
	explicit MidiReceiver(MidiSink& sink) : sink_(sink) {}
	// One packet's words (one or more whole UMP messages). `dropSysex`: skip the SysEx7 messages (they came from the
	// Deluge while a send runs, and go to the sender's link instead, spec-v2 §7.1); they count as neither.
	void receive(const uint32_t* words, size_t count, bool dropSysex = false);
	// After close() returns, receive() no longer calls the sink, and no call is still inside it. Idempotent.
	void close();
	uint64_t bytesReceived() const { return received_.load(std::memory_order_relaxed); }
	uint64_t bytesDropped() const { return dropped_.load(std::memory_order_relaxed); }

private:
	MidiSink& sink_;
	std::atomic<bool> closing_{false};
	std::atomic<int> inside_{0};
	std::atomic<uint64_t> received_{0};
	std::atomic<uint64_t> dropped_{0};
};

struct MidiInputOptions {
	// The virtual input's name. Empty: no virtual input. Tests give a name of their own, so runs on one Mac don't
	// hear each other.
	std::string virtualName = std::string(kVirtualInputName);
	// The new list, whenever an input comes or goes or is renamed, from the backend's notification thread. An input
	// the selection takes is connected before this runs. It runs with the backend's locks held (the hub's listener
	// lock, or the lock its first catch-up look takes): hand the list on to another thread and return. Never block on
	// or call this MidiInput (select, connected, destroying it) from inside it, nor open or destroy another one.
	std::function<void(const std::vector<MidiInputDevice>&)> onInputsChanged;
};

class MidiInput {
public:
	// Disconnects everything and removes the virtual input; when it returns the sink is no longer called.
	virtual ~MidiInput() = default;
	// Connects the inputs `sel` takes and disconnects the others; the virtual input stays. Inputs the selection takes
	// that appear later are connected when they appear. Returns the names that match no input now.
	virtual std::vector<std::string> select(const MidiInputSelection& sel) = 0;
	// The inputs connected now (not the virtual one), in list order.
	virtual std::vector<MidiInputDevice> connected() const = 0;
	virtual std::string virtualName() const = 0;
	// Bytes handed to the sink, and bytes dropped: the sink refused them, or two CoreMIDI threads called at once.
	virtual uint64_t bytesReceived() const = 0;
	virtual uint64_t bytesDropped() const = 0;
};

// Opens CoreMIDI and makes the virtual input (if named). No other input is connected until select(). Null with `err`
// when CoreMIDI can't be reached or the virtual input can't be made.
std::unique_ptr<MidiInput> openMidiInput(MidiSink& sink, const MidiInputOptions& options, std::string* err);

} // namespace deluge::engine::pump
