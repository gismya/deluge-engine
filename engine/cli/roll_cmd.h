// `deluge-engine roll` (E49, spec-v2 §8.3): the worker form.
#pragma once

namespace deluge::engine::cli {

int cmdRoll(int argc, char** argv);
void printRollUsage();

} // namespace deluge::engine::cli
