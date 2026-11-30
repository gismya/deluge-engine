// `deluge-engine tone` and `deluge-engine outputs` (E21), `deluge-engine midi-inputs` (E9) (spec §3.8, §3.9).
#pragma once

namespace deluge::engine::cli {

// Plays a test tone (a sine left, a cosine right) through `--audio`: the audio output's own test, without firmware.
int cmdTone(int argc, char** argv);
// Lists the audio outputs, one per line: NAME<TAB>UID[<TAB>default]. Opens no device.
int cmdOutputs(int argc, char** argv);
// Lists the MIDI inputs, one per line: NAME<TAB>UNIQUE_ID (E9). Connects to none.
int cmdMidiInputs(int argc, char** argv);
void printAudioUsage();

} // namespace deluge::engine::cli
