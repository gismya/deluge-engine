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

// `render --metrics` (E59, spec-v2 §14.1): what an agent reads instead of listening, per held step of the script.
// Level and spectrum follow tools/parity/metrics.py's definitions (spec §9.1), so the numbers mean what Parity's do.

inline constexpr size_t kBandCount = 30;          // third octaves, 1000 Hz * 2^(k/3) for k = -16 .. 13 (25 Hz .. 20 kHz)
inline constexpr size_t kSpectrumFft = 16384;     // Hann frames of this, half overlapping
inline constexpr size_t kEnvelopeWindow = 441;    // 10 ms
inline constexpr double kAttackWithinDb = 3.0;    // the attack ends at the first window this close to the loudest
inline constexpr double kReleaseDropDb = 20.0;    // the release ends this far below the level before the note-off
inline constexpr size_t kReleaseLevelFrames = 2205; // the level at the note-off: the 50 ms before it
inline constexpr double kDecayedBelowDb = 40.0;   // a note this far under its loudest by its note-off has no release

// One third-octave band: its centre, and its level in dB of full scale (summed power of both channels), or not
// judged (`judged` false) where the band is narrower than two of the frame's frequency steps (parity's band_levels).
struct Band {
	double hz = 0.0;
	bool judged = false;
	double db = 0.0;
};

struct NoteMetrics {
	std::vector<uint8_t> pitches; // the step's notes (a chord is one step)
	size_t on = 0;                // the note-on's frame
	size_t off = 0;               // the note-off's
	size_t end = 0;               // the segment's end: the next step's note-on, or the render's end
	double levelDbfs = kFloorDbfs;         // RMS over the segment [on, end), both channels
	double peakDbfs = kFloorDbfs;          // the segment's peak, either channel
	std::vector<double> envelopeDbfs;      // RMS of each whole 10 ms window from the note-on to the segment's end
	double attackS = 0.0;  // from the note-on to the end of the first window within kAttackWithinDb of the loudest
	                       // window of the held part
	bool hasRelease = false; // false: already decayed by the note-off, or not kReleaseDropDb down by the segment's end
	double releaseS = 0.0;   // from the note-off to the end of the first window kReleaseDropDb below the level of the
	                         // 50 ms before the note-off
	std::vector<Band> bands; // the held part [on, off)'s third-octave spectrum
};

// Every held step's metrics, in script order.
std::vector<NoteMetrics> measureNotes(const PlayScript& script, const int32_t* audio, size_t frames);
// The third-octave spectrum of frames [from, to) (parity's spectrum + band_levels).
std::vector<Band> thirdOctaveBands(const int32_t* audio, size_t frames, size_t from, size_t to);

// The rules a render fails, by name: "peak", "rms", "sound", "silence".
std::vector<std::string> failedRules(const Metrics& m, const Template& t);
// The caps a sound's values break, as "cap NAME" (checked on the values, not the render).
std::vector<std::string> failedCaps(const Template& t, const std::vector<core::SettingValue>& values);

} // namespace deluge::engine::roll
