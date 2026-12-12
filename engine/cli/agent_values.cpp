// Values as the Deluge shows them, for the agent CLI (E59). See agent_values.h. The arithmetic follows
// gui/lib/catalogue/values.dart line for line (shownNumber, storedNumber, formatNumber), so the CLI and the GUI show a
// value alike.
#include "cli/agent_values.h"

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <optional>
#include <span>
#include <string>
#include <unordered_map>

namespace deluge::engine::cli::agent {

namespace {

enum class DisplayScope { Sound, KitRow, KitFx };

struct DisplayOption {
	bool isText;
	int64_t number;
	const char* text;
	const char* label;
};

struct DisplayPair {
	int64_t stored;
	int64_t shown;
};

struct DisplaySetting {
	DisplayScope scope;
	const char* name;
	const char* display;
	bool isText;
	bool notInPreset;
	bool hasRange;
	int64_t min;
	int64_t max;
	bool hasDisplayRange;
	int64_t displayMin;
	int64_t displayMax;
	std::span<const DisplayOption> options;
	std::span<const DisplayPair> map;
	std::span<const int64_t> table;
};

#include "cli/display.g.inc"

constexpr int64_t kInt32Min = -2147483648LL;
constexpr int64_t kInt32Max = 2147483647LL;
constexpr int64_t kTwo31 = 2147483648LL;
constexpr int64_t kStd50Step = 85899345;      // 2^32 / 50, the firmware's step for a 0..50 knob
constexpr int64_t kPan25Step = 42949672 * 2;  // computeFinalValueForPan
constexpr int64_t kPhaseStep = 11930464;      // degrees to the stored phase
constexpr int64_t kCableMenu = 5000;          // a cable's menu: ±50.00 as ±5000
constexpr int64_t kCableMagic = 922337203685477; // PatchCableStrength::writeCurrentValue: hundredths -> amount, >> 32

const DisplaySetting* find(DisplayScope scope, std::string_view name) {
	static const auto table = [] {
		std::unordered_map<std::string, const DisplaySetting*> out;
		for (const DisplaySetting& s : kDisplaySettings) {
			out.emplace(std::to_string(static_cast<int>(s.scope)) + ":" + s.name, &s);
		}
		return out;
	}();
	const auto it = table.find(std::to_string(static_cast<int>(scope)) + ":" + std::string(name));
	return it == table.end() ? nullptr : it->second;
}

// The catalogue entry of a name as the Engine reports it (spec-v2 §13.1's Kit names).
const DisplaySetting* lookup(std::string_view name, bool kit) {
	if (!kit) {
		return find(DisplayScope::Sound, name);
	}
	constexpr std::string_view kDrum = "soundSources.";
	if (!name.starts_with(kDrum)) {
		return find(DisplayScope::KitFx, name);
	}
	size_t i = kDrum.size();
	while (i < name.size() && std::isdigit(static_cast<unsigned char>(name[i]))) {
		++i;
	}
	if (i == kDrum.size() || i >= name.size() || name[i] != '.') {
		return nullptr;
	}
	const std::string_view rest = name.substr(i + 1);
	const DisplaySetting* row = find(DisplayScope::KitRow, rest);
	return row != nullptr ? row : find(DisplayScope::Sound, rest);
}

std::string_view kindOf(const DisplaySetting& s) {
	const std::string_view d = s.display;
	return s.notInPreset ? "int" : (d == "std50_named" ? "std50" : d);
}

bool isChoice(const DisplaySetting& s) {
	const std::string_view d = s.display;
	return d == "enum" || d == "toggle" || d == "sync";
}

int64_t shownNumber(const DisplaySetting& s, int64_t stored) {
	for (const DisplayPair& p : s.map) {
		if (p.stored == stored) {
			return p.shown;
		}
	}
	const std::string_view k = kindOf(s);
	if (k == "std50") {
		return ((stored + kTwo31) * 50 + kTwo31) >> 32;
	}
	if (k == "half50") {
		return (stored * 50 + (int64_t{1} << 30)) >> 31;
	}
	if (k == "pan25") {
		return (stored * 50 + kTwo31) >> 32;
	}
	if (k == "cable") {
		return (stored * kCableMenu + (int64_t{1} << 29)) >> 30;
	}
	if (k == "knob128") {
		return stored >> 24;
	}
	if (k == "phase") {
		return (stored & 0xFFFFFFFFLL) / kPhaseStep;
	}
	if (k == "midi_channel") {
		return stored + 1;
	}
	if (k == "rate_table" && !s.table.empty()) {
		size_t best = 0;
		for (size_t i = 1; i < s.table.size(); ++i) {
			if (std::llabs(s.table[i] - stored) < std::llabs(s.table[best] - stored)) {
				best = i;
			}
		}
		return static_cast<int64_t>(best);
	}
	return stored;
}

std::optional<std::pair<int64_t, int64_t>> shownRange(const DisplaySetting& s) {
	if (s.hasDisplayRange) {
		return std::pair{s.displayMin, s.displayMax};
	}
	if (s.hasRange) {
		return std::pair{s.min, s.max};
	}
	return std::nullopt;
}

// `v` is inside shownRange.
int64_t storedNumber(const DisplaySetting& s, int64_t v) {
	for (const DisplayPair& p : s.map) {
		if (p.shown == v) {
			return p.stored;
		}
	}
	const std::string_view k = kindOf(s);
	int64_t stored = v;
	if (k == "std50") {
		stored = v >= 50 ? kInt32Max : v * kStd50Step - kTwo31;
	}
	else if (k == "half50") {
		stored = v >= 50 ? kInt32Max : (v <= 0 ? 0 : (v * kStd50Step) >> 1);
	}
	else if (k == "pan25") {
		stored = v >= 25 ? kInt32Max : (v <= -25 ? kInt32Min : v * kPan25Step);
	}
	else if (k == "cable") {
		// values.dart's (v * cableFull / cableMenu).round(); parseShown reads a cable row through parseCableAmount.
		stored = (v * (int64_t{1} << 30) + (v < 0 ? -kCableMenu / 2 : kCableMenu / 2)) / kCableMenu;
	}
	else if (k == "knob128") {
		stored = v << 24;
	}
	else if (k == "phase") {
		stored = static_cast<int32_t>(static_cast<uint32_t>(v * kPhaseStep));
	}
	else if (k == "midi_channel") {
		stored = v - 1;
	}
	else if (k == "rate_table" && v >= 0 && static_cast<size_t>(v) < s.table.size()) {
		stored = s.table[static_cast<size_t>(v)];
	}
	return s.hasRange ? std::clamp(stored, s.min, s.max) : stored;
}

std::string signedText(int64_t v) {
	return (v > 0 ? "+" : "") + std::to_string(v);
}

std::string valueText(const core::EditValue& v) {
	return v.isText ? v.text : std::to_string(v.number);
}

bool sameText(std::string_view a, std::string_view b) {
	return a.size() == b.size() && std::equal(a.begin(), a.end(), b.begin(), [](char x, char y) {
		       return std::tolower(static_cast<unsigned char>(x)) == std::tolower(static_cast<unsigned char>(y));
	       });
}

// A whole number: decimal with an optional sign, or 0x hex in the file's 32-bit form (0x80000000 is INT32_MIN).
bool parseInteger(std::string_view text, int64_t* out) {
	if (text.starts_with("0x") || text.starts_with("0X")) {
		const std::string digits(text.substr(2));
		if (digits.empty() || digits.size() > 8 || digits.find_first_not_of("0123456789abcdefABCDEF") != std::string::npos) {
			return false;
		}
		*out = static_cast<int32_t>(static_cast<uint32_t>(std::stoull(digits, nullptr, 16)));
		return true;
	}
	size_t i = 0;
	const bool negative = !text.empty() && text[0] == '-';
	if (!text.empty() && (text[0] == '-' || text[0] == '+')) {
		i = 1;
	}
	if (i >= text.size() || text.size() - i > 18) {
		return false;
	}
	int64_t v = 0;
	for (; i < text.size(); ++i) {
		if (!std::isdigit(static_cast<unsigned char>(text[i]))) {
			return false;
		}
		v = v * 10 + (text[i] - '0');
	}
	*out = negative ? -v : v;
	return true;
}

// The options to show or match: the firmware's now, else the catalogue's.
std::vector<core::OptionChoice> optionsOf(const DisplaySetting& s, const std::vector<core::OptionChoice>* choices) {
	if (choices != nullptr && !choices->empty()) {
		return *choices;
	}
	std::vector<core::OptionChoice> out;
	for (const DisplayOption& o : s.options) {
		out.push_back(core::OptionChoice{o.isText ? core::EditValue::ofText(o.text) : core::EditValue::ofNumber(o.number),
		                                 o.label});
	}
	return out;
}

} // namespace

bool knownSetting(std::string_view name, bool kit) {
	return lookup(name, kit) != nullptr;
}

std::string shownText(std::string_view name, bool kit, const core::EditValue& value,
                      const std::vector<core::OptionChoice>* choices) {
	const DisplaySetting* s = lookup(name, kit);
	if (s == nullptr) {
		return valueText(value);
	}
	if (isChoice(*s)) {
		for (const core::OptionChoice& c : optionsOf(*s, choices)) {
			if (valueText(c.value) == valueText(value)) {
				return c.label;
			}
		}
		return valueText(value);
	}
	if (value.isText) {
		return value.text;
	}
	const int64_t v = shownNumber(*s, value.number);
	const std::string_view display = s->display;
	if (display == "cable") {
		return cableShown(value.number);
	}
	if (display == "pan25" || display == "semitones" || display == "cents") {
		return signedText(v);
	}
	if (display == "phase" || display == "midi_channel") {
		return v < 0 || (display == "midi_channel" && v == 0) ? "Off" : std::to_string(v);
	}
	if (display == "std50_named") {
		const int64_t stored = storedNumber(*s, v);
		for (const DisplayOption& o : s->options) {
			if (!o.isText && o.number == stored) {
				return o.label;
			}
		}
	}
	return std::to_string(v);
}

bool parseShown(std::string_view name, bool kit, std::string_view text, const std::vector<core::OptionChoice>* choices,
                core::EditValue* out, std::string* error) {
	const std::string label(name);
	const DisplaySetting* s = lookup(name, kit);
	if (s == nullptr) {
		*error = label + ": not a Setting of a " + (kit ? "Kit" : "Synth") + " (catalogue/sound-menu.json lists them)";
		return false;
	}
	if (s->notInPreset) {
		*error = label + ": not stored in a preset (spec-v2 §15): an agent can't set it";
		return false;
	}
	if (text.starts_with("raw:")) {
		const std::string_view raw = text.substr(4);
		if (s->isText) {
			*out = core::EditValue::ofText(std::string(raw));
			return true;
		}
		int64_t n = 0;
		if (!parseInteger(raw, &n)) {
			*error = label + ": raw:N takes the stored whole number (decimal, or 0x hex as the file writes it)";
			return false;
		}
		*out = core::EditValue::ofNumber(n);
		return true;
	}
	if (isChoice(*s)) {
		const std::vector<core::OptionChoice> options = optionsOf(*s, choices);
		for (const core::OptionChoice& c : options) {
			if (sameText(c.label, text) || sameText(valueText(c.value), text)) {
				*out = c.value;
				return true;
			}
		}
		std::string list;
		for (const core::OptionChoice& c : options) {
			list += (list.empty() ? "" : ", ") + c.label + " (" + valueText(c.value) + ")";
		}
		*error = label + ": '" + std::string(text) + "' isn't an option now; the options: " + list;
		return false;
	}
	if (s->isText) {
		*out = core::EditValue::ofText(std::string(text));
		return true;
	}
	const std::string_view display = s->display;
	if (display == "cable") {
		// A cable shown as a Setting (Vibrato's lfo1->cable.pitch): its amount as --cable reads one, -50.00 to 50.00.
		int64_t amount = 0;
		if (!parseCableAmount(text, &amount, error)) {
			*error = label + ": " + *error;
			return false;
		}
		*out = core::EditValue::ofNumber(amount);
		return true;
	}
	int64_t v = 0;
	bool parsed = false;
	if ((display == "phase" || display == "midi_channel") && sameText(text, "off")) {
		v = display == "phase" ? -1 : 0;
		parsed = true;
	}
	if (display == "std50_named") {
		for (const DisplayOption& o : s->options) {
			if (!o.isText && sameText(o.label, text)) {
				*out = core::EditValue::ofNumber(o.number);
				return true;
			}
		}
	}
	if (!parsed && !parseInteger(text, &v)) {
		*error = label + ": '" + std::string(text) + "' isn't a whole number as the Deluge shows it (or raw:N)";
		return false;
	}
	const auto range = shownRange(*s);
	if (range && (v < range->first || v > range->second)) {
		*error = label + ": " + std::to_string(v) + " is outside " + std::to_string(range->first) + ".."
		         + std::to_string(range->second);
		return false;
	}
	*out = core::EditValue::ofNumber(storedNumber(*s, v));
	return true;
}

std::string cableShown(int64_t amount) {
	const int64_t h = (amount * kCableMenu + (int64_t{1} << 29)) >> 30;
	char buf[32];
	std::snprintf(buf, sizeof buf, "%s%lld.%02lld", h > 0 ? "+" : (h < 0 ? "-" : ""),
	              static_cast<long long>(std::llabs(h) / 100), static_cast<long long>(std::llabs(h) % 100));
	return buf;
}

bool parseCableAmount(std::string_view text, int64_t* out, std::string* error) {
	if (text.starts_with("raw:")) {
		if (!parseInteger(text.substr(4), out)) {
			*error = "raw:N takes the stored amount, a whole number";
			return false;
		}
		return true;
	}
	// -50 to 50 with up to two decimals, as hundredths.
	size_t i = 0;
	const bool negative = !text.empty() && text[0] == '-';
	if (!text.empty() && (text[0] == '-' || text[0] == '+')) {
		i = 1;
	}
	int64_t whole = 0;
	int64_t hundredths = 0;
	size_t digits = 0;
	for (; i < text.size() && std::isdigit(static_cast<unsigned char>(text[i])) && digits < 4; ++i, ++digits) {
		whole = whole * 10 + (text[i] - '0');
	}
	bool ok = digits > 0;
	if (ok && i < text.size() && text[i] == '.') {
		++i;
		int places = 0;
		for (; i < text.size() && std::isdigit(static_cast<unsigned char>(text[i])) && places < 2; ++i, ++places) {
			hundredths = hundredths * 10 + (text[i] - '0');
		}
		hundredths *= places == 1 ? 10 : 1;
		ok = places > 0;
	}
	ok = ok && i == text.size();
	const int64_t h = (whole * 100 + hundredths) * (negative ? -1 : 1);
	if (!ok || h < -kCableMenu || h > kCableMenu) {
		*error = "a cable's amount is -50 to 50 (up to two decimals) as the Deluge shows it, or raw:N";
		return false;
	}
	*out = (kCableMagic * h) >> 32;
	return true;
}

} // namespace deluge::engine::cli::agent
