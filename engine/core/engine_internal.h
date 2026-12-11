// Shared between the Engine's firmware-side files (engine.cpp, setup.cpp). Not part of the API: front ends include
// only engine.h.
#pragma once

#include "core/engine.h"

#include <string>
#include <string_view>

class Instrument;
class InstrumentClip;

namespace deluge::engine::core::detail {

PresetKind resolvePresetKind(std::string_view cardPath, PresetKind kind);

// Frees AudioFiles no loaded preset refers to (as perform_song.cpp's deleteUnusedAudioFiles does).
void deleteUnusedAudioFiles();

// setup.cpp: whether a Setup change, an audition load or a free is running. The host task isn't started meanwhile.
bool setupBusy();

// setup.cpp: the audition instrument's channel, 0-based; -1 when there is none.
int32_t auditionChannel();

// setup.cpp: marks a change running for its scope (as setSetup's own does): the host task isn't started, and Setup
// changes and auditions are refused. Nests.
class SetupBusy {
public:
	SetupBusy();
	~SetupBusy();
	SetupBusy(const SetupBusy&) = delete;
	SetupBusy& operator=(const SetupBusy&) = delete;

private:
	bool wasBusy_;
};

// setup.cpp: the Editor sound's instrument (E42, spec-v2 §5.1, §5.2). Its channel, 0-based: where its MIDI input
// listens (-1: no sound open, or all 16 bound); the channel every external channel message is rewritten to (-1: no
// rewrite: no sound open, or not Auto with an empty Setup).
int32_t editorListenChannel();
int32_t editorRewriteChannel();
Instrument* editorInstrument();
InstrumentClip* editorClip();
// Loads `path` (a card path, the overlay's _ENGINE/OPEN.XML) as the Editor sound beside the Setup, entering Setup
// mode; an open one is released and freed once silent. Its clip becomes the current clip. The caller holds a
// SetupBusy (the load yields to the scheduler). False with why; the old sound stays then.
bool loadEditorInstrument(Engine& engine, const std::string& path, bool kit, std::string* error);
// As loadEditorInstrument, with the firmware's own new synth (Sound::setupAsBlankSynth) instead of a file (E50), or
// its new Kit, which has no drums (E53).
bool loadBlankEditorInstrument(Engine& engine, std::string* error, bool kit = false);
// Releases the Editor sound's notes; it is freed once silent.
void releaseEditorInstrument();
// edit/editor.cpp: unloadSetup() freed the Editor sound: forget its name, path and ramps.
void forgetEditorSound();
// edit/editor.cpp: the editor's timed work (ramp steps), run from render()'s loop as serviceSetup is.
void serviceEditor();

// setup.cpp: the Setup's timed work, run from render()'s loop between scheduler tasks (never inside a command): end
// an audition's note when its time is up, and free released presets once they are silent.
void serviceSetup();

// fx_song.cpp (E36): the Song FX of the current song. Both build the new Song FX in a scratch blank song (a Song as
// setupBlankSong makes one) and copy them onto the current song in one go, tempo and AudioEngine reverb included.
// Puts the blank song's Song FX back, tempo included.
void resetSongFx();
// The blank song's Song FX with `path`'s song-level part read on top. On failure (false, with why) the blank song's
// apply. Yields to the scheduler (card reads, and freeing the scratch song), never with the Song FX half applied.
bool readFxSong(const std::string& path, std::string* error);
// The editor tried another Song reverb (spec-v2 §15, E51): the AudioEngine's reverb differs from the Song's own.
void markSongReverbTried();
// Puts the Song's own reverb back into the AudioEngine after markSongReverbTried(); nothing otherwise. Applying Song
// FX (resetSongFx, readFxSong) puts it back too.
void restoreSongReverb();
// What the song's Song FX are now, as key=value lines (Engine::songFxSummary).
std::string songFxSummary();

} // namespace deluge::engine::core::detail
