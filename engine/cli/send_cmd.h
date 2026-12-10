#pragma once

namespace deluge::engine::cli {

// The guard that keeps tests away from a real Deluge (spec-v2 §7.1): with DELUGE_ENGINE_NO_DELUGE_MIDI set to anything
// but empty or "0", `serve` has no CoreMIDI route to a Deluge (no send_to_deluge capability unless --deluge-udp), and
// `send` refuses to run without --deluge-udp. tools/check.py and tools/engine_client.py set it.
inline constexpr const char* kNoDelugeMidiEnv = "DELUGE_ENGINE_NO_DELUGE_MIDI";
bool delugeMidiForbidden();

void printSendUsage();
int cmdSend(int argc, char** argv);

} // namespace deluge::engine::cli
