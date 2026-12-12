// The agent verbs (E59, spec-v2 §14): `templates`, `get`, `set`, `save-as` and `render --metrics`; `roll --name` is in
// roll_cmd.cpp and uses the save helpers here. Each is a standalone Engine process that boots on the card image (the
// image refreshed from the folder first), plays to no device, and writes only new files under SYNTHS/AGENT/ and
// KITS/AGENT/ (§14.2). With --json each prints one JSON object on stdout, `"ok": true` or `"ok": false` with `"error"`.
// Exit status: 0 done, 1 failed (a refused edit, a name that exists, the Engine failed), 2 a usage error.
#pragma once

#include <string>
#include <string_view>

namespace deluge::engine::cli {

int cmdTemplates(int argc, char** argv);
int cmdGet(int argc, char** argv);
int cmdSet(int argc, char** argv);
int cmdSaveAs(int argc, char** argv);
// `render --metrics`: render_cmd hands its arguments over when it sees --metrics.
int cmdRenderMetrics(int argc, char** argv);
void printAgentUsage();

namespace agent {

inline constexpr const char* kSynthFolder = "SYNTHS/AGENT/";
inline constexpr const char* kKitFolder = "KITS/AGENT/";
inline constexpr const char* kOverlayPath = "_ENGINE/AGENT.XML"; // where the writer writes before the copy out

// The card path `--name` NAME saves to: SYNTHS/AGENT/NAME.XML (KITS/AGENT/ for a Kit), a trailing .XML in NAME
// dropped. Empty with `error` set when NAME breaks spec-v2 §6.1's rules, or a file of that name exists in the card
// folder, compared without case (§14.2: never an overwrite).
std::string savePath(const std::string& cardFolder, std::string_view name, bool kit, std::string* error);
// Copies `bytes` out to the card folder at `path` as spec-v2 §6.1 step 3 does (a temporary file and an exclusive
// rename), never replacing a file. False with why.
bool saveNew(const std::string& cardFolder, const std::string& path, const std::string& bytes, std::string* error);

} // namespace agent

} // namespace deluge::engine::cli
