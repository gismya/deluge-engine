// UTF-8 text for names and errors that go into a proto string field (E53). protobuf refuses a message whose string
// field isn't valid UTF-8, so a name the Engine cuts must be cut between characters, and text that may hold another
// system's bytes must be made valid first. A character is a code point, as card_folder counts them (spec-v2 §6.1).
//
// Portable, header only.
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>

namespace deluge::engine::server::utf8_text {

// The length of the valid UTF-8 sequence at `text[i]` and its code point in `*cp`; 0 when it isn't one (a stray
// continuation byte, a sequence cut short, an overlong form, a surrogate or past U+10FFFF).
inline size_t decode(std::string_view text, size_t i, uint32_t* cp) {
	const auto byte = [&](size_t k) { return static_cast<unsigned char>(text[k]); };
	const unsigned char b = byte(i);
	size_t len = 0;
	uint32_t v = 0;
	uint32_t min = 0;
	if (b < 0x80) {
		*cp = b;
		return 1;
	}
	if ((b & 0xE0) == 0xC0) {
		len = 2, v = b & 0x1F, min = 0x80;
	}
	else if ((b & 0xF0) == 0xE0) {
		len = 3, v = b & 0x0F, min = 0x800;
	}
	else if ((b & 0xF8) == 0xF0) {
		len = 4, v = b & 0x07, min = 0x10000;
	}
	else {
		return 0;
	}
	if (i + len > text.size()) {
		return 0;
	}
	for (size_t k = 1; k < len; ++k) {
		if ((byte(i + k) & 0xC0) != 0x80) {
			return 0;
		}
		v = (v << 6) | (byte(i + k) & 0x3F);
	}
	if (v < min || v > 0x10FFFF || (v >= 0xD800 && v <= 0xDFFF)) {
		return 0;
	}
	*cp = v;
	return len;
}

inline bool isValid(std::string_view text) {
	uint32_t cp = 0;
	for (size_t i = 0; i < text.size();) {
		const size_t len = decode(text, i, &cp);
		if (len == 0) {
			return false;
		}
		i += len;
	}
	return true;
}

// `text` with each byte that isn't part of a valid sequence replaced by `replacement` (U+FFFD by default).
inline std::string valid(std::string_view text, std::string_view replacement = "\xEF\xBF\xBD") {
	std::string out;
	out.reserve(text.size());
	uint32_t cp = 0;
	for (size_t i = 0; i < text.size();) {
		const size_t len = decode(text, i, &cp);
		if (len == 0) {
			out += replacement;
			++i;
		}
		else {
			out.append(text.substr(i, len));
			i += len;
		}
	}
	return out;
}

// The code points of valid UTF-8 `text`.
inline size_t characters(std::string_view text) {
	size_t n = 0;
	for (unsigned char c : text) {
		n += (c & 0xC0) != 0x80 ? 1 : 0;
	}
	return n;
}

// A code point that belongs to the character before it: the common combining marks (an NFD "é" is "e" and U+0301,
// an NFD "が" is "か" and U+3099), Hangul's medial and final jamo, variation selectors and the zero-width joiner.
inline bool joinsThePrevious(uint32_t cp) {
	return (cp >= 0x0300 && cp <= 0x036F) || (cp >= 0x1160 && cp <= 0x11FF) || (cp >= 0x1AB0 && cp <= 0x1AFF)
	       || (cp >= 0x1DC0 && cp <= 0x1DFF) || cp == 0x200D || (cp >= 0x20D0 && cp <= 0x20FF)
	       || (cp >= 0x3099 && cp <= 0x309A) || (cp >= 0xD7B0 && cp <= 0xD7FF) || (cp >= 0xFE00 && cp <= 0xFE0F)
	       || (cp >= 0xFE20 && cp <= 0xFE2F) || (cp >= 0xE0100 && cp <= 0xE01EF);
}

// The longest start of valid UTF-8 `text` with at most `maxChars` code points and `maxBytes` bytes, cut neither inside
// a character's bytes nor between a character and a mark that joins it (all of a character goes, or none of it).
inline std::string_view cut(std::string_view text, size_t maxChars, size_t maxBytes = SIZE_MAX) {
	size_t end = 0; // the last place a cut may go
	size_t chars = 0;
	uint32_t cp = 0;
	for (size_t i = 0; i < text.size();) {
		size_t len = decode(text, i, &cp);
		if (len == 0) {
			len = 1; // not valid UTF-8: a byte is a character
			cp = 0;
		}
		if (!joinsThePrevious(cp)) {
			end = i;
		}
		if (chars + 1 > maxChars || i + len > maxBytes) {
			return text.substr(0, end);
		}
		++chars;
		i += len;
	}
	return text;
}

} // namespace deluge::engine::server::utf8_text
