// Parity test-port scripts for `deluge-engine render --script` (E5, spec §9.1).
#include "core/test_script.h"

#include <charconv>

namespace deluge::engine::core {

namespace {

std::string_view trim(std::string_view s) {
	while (!s.empty() && (s.front() == ' ' || s.front() == '\t' || s.front() == '\r')) {
		s.remove_prefix(1);
	}
	while (!s.empty() && (s.back() == ' ' || s.back() == '\t' || s.back() == '\r')) {
		s.remove_suffix(1);
	}
	return s;
}

bool startsWith(std::string_view s, std::string_view prefix) {
	return s.substr(0, prefix.size()) == prefix;
}

bool fail(std::string* errorOut, size_t lineNo, const std::string& msg) {
	if (errorOut != nullptr) {
		*errorOut = "script line " + std::to_string(lineNo) + ": " + msg;
	}
	return false;
}

} // namespace

bool parseTestScript(std::string_view text, TestScript* out, std::string* errorOut) {
	TestScript script;
	std::vector<std::pair<size_t, std::string>> lines;
	size_t lineNo = 0;
	while (!text.empty()) {
		++lineNo;
		const size_t nl = text.find('\n');
		std::string_view line = trim(text.substr(0, nl));
		text = (nl == std::string_view::npos) ? std::string_view{} : text.substr(nl + 1);
		if (line.empty() || line.front() == '#') {
			continue;
		}
		lines.emplace_back(lineNo, std::string(line));
	}

	size_t lastLoad = 0; // one past the last load line
	for (size_t i = 0; i < lines.size(); ++i) {
		const std::string& line = lines[i].second;
		if (startsWith(line, "load synth ") || startsWith(line, "load kit ") || startsWith(line, "edit open ")) {
			lastLoad = i + 1;
			++script.loadCount;
		}
		else if (startsWith(line, "load ")) {
			return fail(errorOut, lines[i].first, "only \"load synth PATH\" and \"load kit PATH\" are allowed");
		}
	}
	if (script.loadCount == 0) {
		return fail(errorOut, lineNo, "no \"load synth|kit PATH\" or \"edit open PATH\" line");
	}

	for (size_t i = 0; i < lines.size(); ++i) {
		const std::string& line = lines[i].second;
		if (i < lastLoad) {
			script.setupLines.push_back(line);
			continue;
		}
		if (startsWith(line, "wait ")) {
			const std::string_view num = trim(std::string_view(line).substr(5));
			long long ms = -1;
			const auto [end, ec] = std::from_chars(num.data(), num.data() + num.size(), ms);
			if (ec != std::errc{} || end != num.data() + num.size() || ms < 0) {
				return fail(errorOut, lines[i].first, "bad wait: " + line);
			}
			script.playMilliseconds += ms;
		}
		script.playLines.push_back(line);
	}
	if (script.playMilliseconds <= 0) {
		return fail(errorOut, lineNo, "no \"wait MS\" after the last load: nothing to capture");
	}
	*out = std::move(script);
	return true;
}

} // namespace deluge::engine::core
