// `--setup` specs (E11): "1=SYNTHS/A.XML,10=KITS/B.XML". Pure C++, no firmware.
#include "core/engine.h"

#include <cctype>
#include <string>

namespace deluge::engine::core {

namespace {

std::string_view trim(std::string_view s) {
	while (!s.empty() && std::isspace(static_cast<unsigned char>(s.front())) != 0) {
		s.remove_prefix(1);
	}
	while (!s.empty() && std::isspace(static_cast<unsigned char>(s.back())) != 0) {
		s.remove_suffix(1);
	}
	return s;
}

// Whether `s` starts with optional spaces, 1 or 2 digits, optional spaces and '='.
bool startsWithChannel(std::string_view s) {
	size_t i = 0;
	while (i < s.size() && s[i] == ' ') {
		++i;
	}
	const size_t digits = i;
	while (i < s.size() && i - digits < 3 && std::isdigit(static_cast<unsigned char>(s[i])) != 0) {
		++i;
	}
	if (i == digits || i - digits > 2) {
		return false;
	}
	while (i < s.size() && s[i] == ' ') {
		++i;
	}
	return i < s.size() && s[i] == '=';
}

} // namespace

bool parseSetupSpec(std::string_view spec, std::vector<SetupBinding>* out, std::string* error) {
	out->clear();
	auto fail = [&](const std::string& why) {
		if (error != nullptr) {
			*error = why;
		}
		out->clear();
		return false;
	};
	if (trim(spec).empty()) {
		return fail("the setup is empty (expected CHANNEL=PATH[,CHANNEL=PATH...])");
	}
	// Split at the commas that a channel number and '=' follow.
	std::vector<std::string_view> items;
	size_t start = 0;
	for (size_t i = 0; i <= spec.size(); ++i) {
		if (i == spec.size() || (spec[i] == ',' && startsWithChannel(spec.substr(i + 1)))) {
			items.push_back(spec.substr(start, i - start));
			start = i + 1;
		}
	}
	bool seen[kMidiChannels] = {};
	for (std::string_view raw : items) {
		const std::string_view item = trim(raw);
		const size_t eq = item.find('=');
		if (eq == std::string_view::npos || !startsWithChannel(item)) {
			return fail("bad setup item '" + std::string(item) + "' (expected CHANNEL=PATH)");
		}
		const std::string channelText(trim(item.substr(0, eq)));
		const int channel = std::stoi(channelText);
		if (channel < 1 || channel > kMidiChannels) {
			return fail("setup channel " + channelText + " is outside 1-16");
		}
		if (seen[channel - 1]) {
			return fail("setup channel " + channelText + " is given twice");
		}
		seen[channel - 1] = true;
		const std::string_view path = trim(item.substr(eq + 1));
		if (path.empty()) {
			return fail("setup channel " + channelText + " has no preset path");
		}
		SetupBinding b;
		b.channel = channel;
		b.path = std::string(path);
		out->push_back(std::move(b));
	}
	return true;
}

} // namespace deluge::engine::core
