// The Starting-sound templates (E49, spec-v2 §8.1, §8.2), built into the binary. Pure C++: no firmware, no protobuf.
//
// templates/<id>.xml and templates/<id>.ranges.json are the source; tools/templates.py checks them against the
// catalogue and writes templates.g.inc, which holds each base file verbatim and each range as the stored values it can
// draw (the display units are converted there, so the Engine converts nothing). Its docstring has the table's form.
#pragma once

#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::roll {

// A value as the preset file stores it: the Engine's EditValue, in a form a constexpr table can hold.
struct StoredValue {
	bool isText = false;
	int64_t number = 0;
	const char* text = "";
};

// One value a draw can take: as the Deluge shows it, as the file stores it, and its weight.
struct Choice {
	const char* shown;
	StoredValue value;
	uint32_t weight;
};

// A random Setting: its catalogue name, its roll area (spec-v2 §8.5) and the values it draws from.
struct RangeEntry {
	const char* name;
	const char* area;
	std::span<const Choice> choices;
	bool span; // a display range (every value between its ends), not a list of choices
};

// A cable a draw may make: source as the file writes it, destination by its protocol name (spec-v2 §5.3), and the
// amounts it draws from (0 left out: it would delete the cable). Every cable is in the `modulation` area.
struct CableEntry {
	const char* source;
	const char* destination;
	std::span<const Choice> amounts;
};

// The highest stored value a Setting may have in a rolled sound (spec-v2 §8.4: resonance, FM feedback).
struct Cap {
	const char* name;
	int64_t max;
	const char* shown;
};

// A file a roll picks from the card (E56, spec-v2 §13.7): its fileName Setting (a Kit's drum's, or a Wavetable
// oscillator's), the word a folder's name must hold for its files to count, and the Setting's roll area.
struct SamplePick {
	const char* name;
	const char* word;
	const char* area;
};

struct Template {
	const char* id;
	const char* name;
	std::string_view baseXml; // empty: the firmware's own new synth (Sound::setupAsBlankSynth; Blank, spec-v2 §8.2)
	std::span<const RangeEntry> ranges; // drawn in this order
	std::span<const CableEntry> cables;
	uint32_t cableMin;
	uint32_t cableMax;
	double rmsDb;    // the playability rules' RMS target over the held notes
	double releaseS; // how long its release lasts: the script's tail and the silence window follow it
	std::span<const Cap> caps;
	const char* kind;                    // "synth" or "kit" (E56): a Kit's Settings are its drums', soundSources.<i>.
	std::span<const SamplePick> samples; // picked before the ranges, in this order (E56)

	bool isKit() const { return std::string_view(kind) == "kit"; }
};

inline constexpr const char* kCableArea = "modulation";
inline constexpr std::string_view kAreas[] = {"oscillators", "filter", "envelopes", "modulation", "fx"};

// Every template, in spec-v2 §8.1's order.
std::span<const Template> templates();
const Template* findTemplate(std::string_view id);
// The areas the template draws in, in kAreas' order. None for a Kit (E56): a Kit roll is always whole.
std::vector<std::string> templateAreas(const Template& t);
// Why an area roll of `area` can't run with `t` (spec-v2 §8.5): an unknown area, or one the template draws nothing in.
// Empty when it can.
std::string areaProblem(const Template& t, std::string_view area);

} // namespace deluge::engine::roll
