// Internal to engine/pump: the CoreAudio backend's entry point. Portable header; the Apple code is in
// coreaudio_output.cpp, the only file in the Engine that includes CoreAudio (spec §3.5).
#pragma once

#include "pump/audio_output.h"

namespace deluge::engine::pump {

// For a Default or Named spec. A Named spec that matches no output fails here, before anything is opened.
std::unique_ptr<AudioOutput> makeCoreAudioOutput(const AudioSpec& spec, Mixer& mixer, const OutputOptions& options,
                                                 std::string* err);

} // namespace deluge::engine::pump
