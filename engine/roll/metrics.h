// The playability script and rules (E49, spec-v2 §8.4, drafts) and the measurements they use. Pure C++, so
// `render --metrics` (E59) can share them.
//
// The rules are drafts (#148): they are revised with the user (H2), never by an implementer. A template whose rolls
// keep failing gets narrower ranges instead.
#pragma once

#include "core/engine.h"
#include "roll/templates.h"

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace deluge::engine::roll {

inline constexpr double kPeakMaxDbfs = -1.0;     // peak at or below
inline constexpr double kRmsToleranceDb = 3.0;   // RMS over the held notes within this of the template's rms_db
inline constexpr double kSoundMinDbfs = -40.0;   // every held note's RMS above
inline constexpr double kSilenceMaxDbfs = -60.0; // the silence window's RMS below
inline constexpr double kSilenceWindowS = 0.1;   // the silence window: the last 100 ms of ...
inline constexpr double kSilenceAfterReleaseS = 1.0; // ... a window ending release_s + 1 s after the last note-off
inline constexpr double kMinTailS = 1.5;         // the script's last tail: the longer of this and release_s + 1 s
inline constexpr double kFloorDbfs = -200.0;     // what silence measures as (a digital zero has no dB)
inline constexpr uint8_t kScriptVelocity = 100;

struct NoteEvent {
	size_t frame;
	bool on;
	uint8_t note;
};

struct HeldNote {
	size_t from; // the note-on's frame
	size_t to;   // the note-off's frame
};

// The v1 §9.1 note script (tools/parity/script.py's synth_lines): 500 ms of lead-in, C2 for 1 s, C4 for 1 s, then C3,
// E3 and G3 together for 2 s (C3 is MIDI 60), each followed by 1.5 s of release; the last release lasts the longer of
// 1.5 s and release_s + 1 s. Velocity 100. Frames at 44.1 kHz, each wait rounded as the test port's sample clock does.
struct PlayScript {
	std::vector<NoteEvent> events; // in frame order
	std::vector<HeldNote> held;    // one per step (the chord is one)
	size_t frames = 0;             // the render's length
	size_t silenceEnd = 0;         // the silence window ends here: release_s + 1 s after the last note-off
};

PlayScript playabilityScript(double releaseS);
// The Kit's (E56): v1's Kit script (tools/parity/script.py's kit_lines) with the same tail. 500 ms of lead-in, then
// each drum's note (36 + i) held 250 ms, 500 ms apart; the last note-off is followed by the tail.
PlayScript kitPlayabilityScript(size_t drums, double releaseS);

struct Metrics {
	double peakDbfs = kFloorDbfs;       // the render's peak, either channel
	double rmsDbfs = kFloorDbfs;        // RMS over every held step's frames together, both channels
	double minNoteRmsDbfs = kFloorDbfs; // the quietest held step's RMS
	double tailRmsDbfs = kFloorDbfs;    // RMS over the silence window
};

// `audio`: interleaved stereo int32 frames at full scale 2^31, as Engine::render writes them, `frames` long (at least
// script.frames).
Metrics measure(const PlayScript& script, const int32_t* audio, size_t frames);

// The rules a render fails, by name: "peak", "rms", "sound", "silence".
std::vector<std::string> failedRules(const Metrics& m, const Template& t);
// The caps a sound's values break, as "cap NAME" (checked on the values, not the render).
std::vector<std::string> failedCaps(const Template& t, const std::vector<core::SettingValue>& values);

} // namespace deluge::engine::roll
