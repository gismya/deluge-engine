// A Kit file's drum list as text (E52). See kit_xml.h.
#include "edit/kit_xml.h"

#include <cctype>
#include <charconv>
#include <cstddef>
#include <system_error>
#include <utility>

namespace deluge::engine::edit {

namespace {

enum class TagKind { Open, Close, SelfClose, Other, Bad };

struct Tag {
	TagKind kind = TagKind::Bad;
	std::string_view name;
	size_t end = 0; // just past the '>'
};

bool space(char c) {
	return std::isspace(static_cast<unsigned char>(c)) != 0;
}

// The markup at s[at] == '<': a comment, a declaration, or a tag (attribute values may hold '>').
Tag readTag(std::string_view s, size_t at) {
	Tag t;
	auto after = [&](std::string_view close) {
		const size_t e = s.find(close, at);
		if (e != std::string_view::npos) {
			t.kind = TagKind::Other;
			t.end = e + close.size();
		}
		return t;
	};
	if (s.substr(at, 4) == "<!--") {
		return after("-->");
	}
	if (s.substr(at, 2) == "<?" || s.substr(at, 2) == "<!") {
		return after(">");
	}
	size_t i = at + 1;
	const bool closing = i < s.size() && s[i] == '/';
	if (closing) {
		++i;
	}
	const size_t nameStart = i;
	while (i < s.size() && !space(s[i]) && s[i] != '>' && s[i] != '/') {
		++i;
	}
	t.name = s.substr(nameStart, i - nameStart);
	char quote = 0;
	for (; i < s.size(); ++i) {
		const char c = s[i];
		if (quote != 0) {
			quote = c == quote ? 0 : quote;
		}
		else if (c == '"' || c == '\'') {
			quote = c;
		}
		else if (c == '>') {
			t.end = i + 1;
			t.kind = closing ? TagKind::Close : s[i - 1] == '/' ? TagKind::SelfClose : TagKind::Open;
			break;
		}
	}
	if (t.name.empty()) {
		t.kind = TagKind::Bad;
	}
	return t;
}

// Just past the end of the element whose tag starts at s[at], or npos.
size_t elementEnd(std::string_view s, size_t at) {
	int32_t depth = 0;
	size_t pos = at;
	while (pos < s.size()) {
		pos = s.find('<', pos);
		if (pos == std::string_view::npos) {
			return std::string_view::npos;
		}
		const Tag t = readTag(s, pos);
		switch (t.kind) {
		case TagKind::Bad:
			return std::string_view::npos;
		case TagKind::Open:
			++depth;
			break;
		case TagKind::Close:
			--depth;
			break;
		case TagKind::SelfClose:
		case TagKind::Other:
			break;
		}
		pos = t.end;
		if (depth <= 0 && t.kind != TagKind::Other) {
			return depth == 0 ? pos : std::string_view::npos;
		}
	}
	return std::string_view::npos;
}

// The first position from `at` that isn't whitespace or a comment.
size_t skipBlank(std::string_view s, size_t at) {
	for (;;) {
		while (at < s.size() && space(s[at])) {
			++at;
		}
		if (s.substr(at, 4) != "<!--") {
			return at;
		}
		const size_t e = s.find("-->", at);
		if (e == std::string_view::npos) {
			return s.size();
		}
		at = e + 3;
	}
}

bool isDrumTag(std::string_view name) {
	return name == "sound" || name == "sample" || name == "synth" || name == "midiOutput" || name == "gateOutput";
}

} // namespace

bool splitKitXml(std::string_view xml, KitXml* out, std::string* error) {
	size_t at = 0;
	for (;;) {
		at = xml.find("<soundSources", at);
		if (at == std::string_view::npos) {
			*error = "the Kit has no <soundSources> list";
			return false;
		}
		const Tag t = readTag(xml, at);
		if (t.name == "soundSources" && t.kind == TagKind::Open) {
			out->head = std::string(xml.substr(0, t.end));
			at = t.end;
			break;
		}
		at += 1;
	}
	out->drums.clear();
	for (;;) {
		at = skipBlank(xml, at);
		if (at >= xml.size() || xml[at] != '<') {
			*error = "the Kit's <soundSources> list doesn't end";
			return false;
		}
		const Tag t = readTag(xml, at);
		if (t.kind == TagKind::Close && t.name == "soundSources") {
			out->tail = std::string(xml.substr(at));
			return true;
		}
		const size_t end = elementEnd(xml, at);
		if (t.kind == TagKind::Bad || t.kind == TagKind::Close || end == std::string_view::npos) {
			*error = "a drum in the Kit's <soundSources> list doesn't end";
			return false;
		}
		out->drums.emplace_back(xml.substr(at, end - at));
		at = end;
	}
}

std::string joinKitXml(const KitXml& kit) {
	std::string out = kit.head;
	for (const std::string& d : kit.drums) {
		out += "\n\t\t";
		out += d;
	}
	out += "\n\t";
	out += kit.tail;
	return out;
}

bool drumElement(std::string_view xml, std::string* element, std::string* error) {
	size_t at = skipBlank(xml, 0);
	while (xml.substr(at, 2) == "<?") {
		const Tag t = readTag(xml, at);
		if (t.kind != TagKind::Other) {
			*error = "not a drum: a declaration that doesn't end";
			return false;
		}
		at = skipBlank(xml, t.end);
	}
	if (at >= xml.size() || xml[at] != '<') {
		*error = "not a drum: no element";
		return false;
	}
	const Tag t = readTag(xml, at);
	if ((t.kind != TagKind::Open && t.kind != TagKind::SelfClose) || !isDrumTag(t.name)) {
		*error = "not a drum: a drum is one <sound>, <midiOutput> or <gateOutput> element";
		return false;
	}
	const size_t end = elementEnd(xml, at);
	if (end == std::string_view::npos) {
		*error = "not a drum: its element doesn't end";
		return false;
	}
	if (skipBlank(xml, end) != xml.size()) {
		*error = "not a drum: more than one element";
		return false;
	}
	*element = std::string(xml.substr(at, end - at));
	return true;
}

std::string drumKind(std::string_view element) {
	if (element.empty() || element[0] != '<') {
		return {};
	}
	const Tag t = readTag(element, 0);
	if (t.name == "midiOutput") {
		return "midi";
	}
	if (t.name == "gateOutput") {
		return "gate";
	}
	return isDrumTag(t.name) ? "sound" : std::string{};
}

namespace {

constexpr std::string_view kSelectedOpen = "<selectedDrumIndex>";
constexpr std::string_view kSelectedClose = "</selectedDrumIndex>";

// Where the tail's <selectedDrumIndex> element starts and ends (past its closing tag); npos when it has none.
std::pair<size_t, size_t> selectedElement(std::string_view tail) {
	const size_t at = tail.find(kSelectedOpen);
	if (at == std::string_view::npos) {
		return {std::string_view::npos, std::string_view::npos};
	}
	const size_t close = tail.find(kSelectedClose, at);
	return {at, close == std::string_view::npos ? std::string_view::npos : close + kSelectedClose.size()};
}

} // namespace

int32_t selectedDrumIndex(std::string_view tail) {
	const auto [at, end] = selectedElement(tail);
	if (at == std::string_view::npos || end == std::string_view::npos) {
		return -1;
	}
	const size_t from = at + kSelectedOpen.size();
	const std::string_view text = tail.substr(from, end - kSelectedClose.size() - from);
	int32_t value = 0;
	const auto r = std::from_chars(text.data(), text.data() + text.size(), value);
	return r.ec == std::errc{} && r.ptr == text.data() + text.size() && value >= 0 ? value : -1;
}

std::string withSelectedDrumIndex(std::string_view tail, int32_t index) {
	const auto [at, end] = selectedElement(tail);
	std::string out(tail);
	if (at != std::string_view::npos && end != std::string_view::npos) {
		// The whole line the writer gave it: its indent and the line break before it.
		size_t from = at;
		while (from > 0 && (tail[from - 1] == '\t' || tail[from - 1] == ' ')) {
			--from;
		}
		if (from > 0 && tail[from - 1] == '\n') {
			--from;
		}
		out.erase(from, end - from);
	}
	if (index < 0) {
		return out;
	}
	const size_t after = out.find('>');
	const std::string element =
	    "\n\t" + std::string(kSelectedOpen) + std::to_string(index) + std::string(kSelectedClose);
	out.insert(after == std::string::npos ? out.size() : after + 1, element);
	return out;
}

int32_t selectionAfterAdd(int32_t selected, int32_t at) {
	return selected >= at ? selected + 1 : selected;
}

int32_t selectionAfterRemove(int32_t selected, int32_t at) {
	return selected == at ? -1 : selected > at ? selected - 1 : selected;
}

int32_t selectionAfterMove(int32_t selected, int32_t from, int32_t to) {
	if (selected < 0) {
		return selected;
	}
	if (selected == from) {
		return to;
	}
	if (from < selected && selected <= to) {
		return selected - 1;
	}
	if (to <= selected && selected < from) {
		return selected + 1;
	}
	return selected;
}

} // namespace deluge::engine::edit
