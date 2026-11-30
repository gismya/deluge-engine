// Shared between the Engine's firmware-side files (engine.cpp, setup.cpp). Not part of the API: front ends include
// only engine.h.
#pragma once

#include "core/engine.h"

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

} // namespace deluge::engine::core::detail
