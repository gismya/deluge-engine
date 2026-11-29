// Parity test-port scripts for `deluge-engine render --script` (E5, spec §9.1).
// Pure C++ header: includes no firmware or protobuf headers.
#pragma once

#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::core {

// A script is test-port lines (seam S6), one per line; blank lines and lines starting with '#' are skipped.
// The setup is every line up to and including the last "load synth|kit PATH" line: the renderer injects them one by
// one and waits for each load's preset_loaded event. The play lines are the rest: they go in at once, the firmware
// times them by its own "wait" lines, and the capture lasts as long as those waits (playMilliseconds).
struct TestScript {
	std::vector<std::string> setupLines;
	std::vector<std::string> playLines;
	long long playMilliseconds = 0;
	size_t loadCount = 0;
};

bool parseTestScript(std::string_view text, TestScript* out, std::string* errorOut = nullptr);

} // namespace deluge::engine::core
