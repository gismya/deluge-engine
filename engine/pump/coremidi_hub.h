// The process's one CoreMIDI client (E9, E61): shared by the MIDI input (coremidi_input.cpp) and the Deluge link
// (coremidi_deluge.cpp). Only those files use this header. It holds no Apple header (spec §3.5): CoreMIDI's object
// refs are 32-bit integers (MIDIObjectRef), and coremidi_hub.cpp checks that they fit `Ref`.
//
// CoreMIDI delivers a client's notifications on the run loop that was current when the process first called
// MIDIClientCreate, so the hub makes its client on a thread of its own that runs a CFRunLoop. Anything that calls
// MIDIClientCreate before the hub steals the notifications.
#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <string>

namespace deluge::engine::pump::coremidi {

using Ref = uint32_t; // MIDIObjectRef: MIDIClientRef, MIDIEndpointRef, MIDIPortRef

// The client, made on first use (and never destroyed), or 0 with `err` when CoreMIDI couldn't be reached.
Ref client(std::string* err);

// `fn` runs on the hub's thread after every change notification, with the hub's listener lock held; `removed` is the
// source a removal notification names (0 otherwise). Remove before `fn`'s captures go: when removeListener returns,
// `fn` isn't running and won't run again. Never call these from inside `fn`.
int addListener(std::function<void(Ref removed)> fn);
void removeListener(int id);
// Runs `fn` once on the hub's thread, soon.
void post(std::function<void()> fn);

// An endpoint's display name, else its name; empty when it has neither.
std::string endpointName(Ref endpoint);
std::string osError(const char* what, int32_t status);

// The source whose SysEx the MIDI input drops, so it goes only to the Deluge link: the Deluge's source while a link is
// open, else 0 (spec-v2 §7.1). One link at a time.
std::atomic<Ref>& divertedSysexSource();

} // namespace deluge::engine::pump::coremidi
