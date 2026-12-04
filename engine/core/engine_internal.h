// Shared between the Engine's firmware-side files (engine.cpp, setup.cpp). Not part of the API: front ends include
// only engine.h.
#pragma once

#include "core/engine.h"

#include <string>
#include <string_view>

namespace deluge::engine::core::detail {

PresetKind resolvePresetKind(std::string_view cardPath, PresetKind kind);

// Frees AudioFiles no loaded preset refers to (as perform_song.cpp's deleteUnusedAudioFiles does).
void deleteUnusedAudioFiles();

// setup.cpp: whether a Setup change, an audition load or a free is running. The host task isn't started meanwhile.
bool setupBusy();

// setup.cpp: the audition instrument's channel, 0-based; -1 when there is none.
int32_t auditionChannel();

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
// What the song's Song FX are now, as key=value lines (Engine::songFxSummary).
std::string songFxSummary();

} // namespace deluge::engine::core::detail
