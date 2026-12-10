// Test-script `edit` lines (E42). The grammar is in core/test_script.h.
#include "edit/edit_line.h"

#include <charconv>
#include <utility>
#include <vector>

namespace deluge::engine::edit {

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

// Words split at spaces; a "..." stretch keeps its spaces and is marked quoted (the quotes dropped).
struct Word {
	std::string text;
	bool quoted = false; // some of it was in quotes: a value made of it is text
};

bool splitWords(std::string_view s, std::vector<Word>* out, std::string* error) {
	out->clear();
	size_t i = 0;
	while (i < s.size()) {
		while (i < s.size() && (s[i] == ' ' || s[i] == '\t')) {
			++i;
		}
		if (i >= s.size()) {
			break;
		}
		Word w;
		while (i < s.size() && s[i] != ' ' && s[i] != '\t') {
			if (s[i] == '"') {
				const size_t end = s.find('"', i + 1);
				if (end == std::string_view::npos) {
					*error = "an unclosed quote";
					return false;
				}
				w.text.append(s.substr(i + 1, end - i - 1));
				w.quoted = true;
				i = end + 1;
				continue;
			}
			w.text.push_back(s[i++]);
		}
		out->push_back(std::move(w));
	}
	return true;
}

// An integer as a script writes one: decimal with an optional '-', or 0x hex. Hex is the file's 32-bit form, so
// 0x80000000 is INT32_MIN, as the preset file means it; longer hex is a plain 64-bit number.
bool parseInteger(std::string_view s, int64_t* out) {
	if (s.empty()) {
		return false;
	}
	if (s.size() > 2 && s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) {
		uint64_t v = 0;
		const auto [end, ec] = std::from_chars(s.data() + 2, s.data() + s.size(), v, 16);
		if (ec != std::errc{} || end != s.data() + s.size()) {
			return false;
		}
		*out = v <= 0xFFFFFFFFu ? static_cast<int64_t>(static_cast<int32_t>(static_cast<uint32_t>(v)))
		                        : static_cast<int64_t>(v);
		return true;
	}
	int64_t v = 0;
	const auto [end, ec] = std::from_chars(s.data(), s.data() + s.size(), v, 10);
	if (ec != std::errc{} || end != s.data() + s.size()) {
		return false;
	}
	*out = v;
	return true;
}

bool parseByte(std::string_view s, uint8_t* out) {
	int64_t v = 0;
	if (!parseInteger(s, &v) || v < 0 || v > 127) {
		return false;
	}
	*out = static_cast<uint8_t>(v);
	return true;
}

std::vector<std::string> splitAt(std::string_view s, char c) {
	std::vector<std::string> parts;
	size_t start = 0;
	for (size_t i = 0; i <= s.size(); ++i) {
		if (i == s.size() || s[i] == c) {
			parts.emplace_back(s.substr(start, i - start));
			start = i + 1;
		}
	}
	return parts;
}

// cable:SOURCE:DESTINATION[:DEPTH_OF]=AMOUNT[/POLARITY]
bool parseCableItem(const std::string& item, core::CableValue* out, std::string* error) {
	const size_t eq = item.find('=');
	if (eq == std::string::npos) {
		*error = "a cable item is cable:SOURCE:DESTINATION[:DEPTH_OF]=AMOUNT[/POLARITY]: " + item;
		return false;
	}
	const std::vector<std::string> name = splitAt(std::string_view(item).substr(6, eq - 6), ':');
	if (name.size() < 2 || name.size() > 3 || name[0].empty() || name[1].empty()
	    || (name.size() == 3 && name[2].empty())) {
		*error = "a cable is cable:SOURCE:DESTINATION[:DEPTH_OF]: " + item;
		return false;
	}
	out->cable.source = name[0];
	out->cable.destination = name[1];
	out->cable.depthOf = name.size() == 3 ? name[2] : std::string{};
	std::string_view value = std::string_view(item).substr(eq + 1);
	const size_t slash = value.find('/');
	out->polarity = slash == std::string_view::npos ? std::string{} : std::string(value.substr(slash + 1));
	if (slash != std::string_view::npos) {
		value = value.substr(0, slash);
	}
	if (!parseInteger(value, &out->amount)) {
		*error = "a cable's amount is an integer: " + item;
		return false;
	}
	return true;
}

} // namespace

bool parseEditLine(std::string_view lineIn, EditLine* out, std::string* error) {
	std::string_view line = trim(lineIn);
	if (line.substr(0, 5) != "edit ") {
		*error = "an edit line starts with \"edit \"";
		return false;
	}
	line = trim(line.substr(5));
	EditLine result;
	for (const auto& [verb, kind] : {std::pair{std::string_view("open"), EditLineKind::Open},
	                                 std::pair{std::string_view("save"), EditLineKind::Save}}) {
		if (line == verb || line.substr(0, verb.size() + 1) == std::string(verb) + " ") {
			result.kind = kind;
			result.path = std::string(trim(line.substr(verb.size()))); // the rest of the line: paths have spaces
			if (result.path.empty()) {
				*error = "edit " + std::string(verb) + " PATH";
				return false;
			}
			*out = std::move(result);
			return true;
		}
	}
	std::vector<Word> words;
	if (!splitWords(line, &words, error)) {
		return false;
	}
	if (words.empty()) {
		*error = "an empty edit line";
		return false;
	}
	const std::string& verb = words[0].text;
	if (verb == "close" && words.size() == 1) {
		result.kind = EditLineKind::Close;
	}
	else if (verb == "get" && words.size() == 2) {
		result.kind = EditLineKind::Get;
		result.name = words[1].text;
	}
	else if (verb == "note" && (words.size() == 3 || words.size() == 4)
	         && (words[1].text == "on" || words[1].text == "off")) {
		result.kind = EditLineKind::Note;
		result.noteOn = words[1].text == "on";
		if (!parseByte(words[2].text, &result.note) || (words.size() == 4 && !parseByte(words[3].text, &result.velocity))) {
			*error = "edit note on|off NOTE [VELOCITY], each 0-127";
			return false;
		}
	}
	else {
		result.kind = EditLineKind::Edit;
		for (const Word& w : words) {
			if (w.text == "drag" && !w.quoted) {
				result.request.drag = true;
				continue;
			}
			if (w.text.rfind("seq=", 0) == 0 && !w.quoted) {
				int64_t seq = 0;
				if (!parseInteger(std::string_view(w.text).substr(4), &seq) || seq < 0) {
					*error = "seq=N takes a number: " + w.text;
					return false;
				}
				result.request.seq = static_cast<uint64_t>(seq);
				continue;
			}
			if (w.text.rfind("cable:", 0) == 0) {
				core::CableValue cable;
				if (!parseCableItem(w.text, &cable, error)) {
					return false;
				}
				result.request.cables.push_back(std::move(cable));
				continue;
			}
			const size_t eq = w.text.find('=');
			if (eq == std::string::npos || eq == 0) {
				*error = "an edit item is NAME=VALUE or cable:SOURCE:DESTINATION[:DEPTH_OF]=AMOUNT[/POLARITY]: " + w.text;
				return false;
			}
			core::SettingValue setting;
			setting.name = w.text.substr(0, eq);
			const std::string value = w.text.substr(eq + 1);
			int64_t number = 0;
			// A quoted value is text even when it reads as a number.
			setting.value = !w.quoted && parseInteger(value, &number) ? core::EditValue::ofNumber(number)
			                                                          : core::EditValue::ofText(value);
			result.request.settings.push_back(std::move(setting));
		}
		if (result.request.settings.empty() && result.request.cables.empty()) {
			*error = "an edit line with nothing to edit";
			return false;
		}
	}
	*out = std::move(result);
	return true;
}

std::string formatValue(const core::EditValue& value) {
	return value.isText ? "\"" + value.text + "\"" : std::to_string(value.number);
}

std::string formatCable(const core::CableId& cable) {
	return cable.source + "->" + cable.destination + (cable.depthOf.empty() ? "" : "[" + cable.depthOf + "]");
}

} // namespace deluge::engine::edit
