// `deluge-engine play` (E8, spec §3.9): a preset in real time from MIDI, through the pump and an audio output.
#pragma once

namespace deluge::engine::cli {

int cmdPlay(int argc, char** argv);
void printPlayUsage();

} // namespace deluge::engine::cli
