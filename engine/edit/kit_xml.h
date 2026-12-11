// A Kit file's drum list as text (E52, spec-v2 §13.1). EditKit changes the list of the Kit the firmware's writer
// wrote, and the firmware's reader loads the result: the drums are the elements in <soundSources>, in file order
// (Kit::readFromFile reads <sound>, the older <sample> and <synth>, <midiOutput> and <gateOutput> in one list), and a
// removed drum's XML is its element exactly as the writer wrote it. Pure: no firmware.
#pragma once

#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::edit {

struct KitXml {
	std::string head;               // the file up to and including the <soundSources> tag
	std::vector<std::string> drums; // each drum's element, as the file has it
	std::string tail;               // the file from the </soundSources> tag on
};

// Splits a Kit file at its drums. False with why when it has no <soundSources> list or a drum element doesn't end.
bool splitKitXml(std::string_view xml, KitXml* out, std::string* error);

// The file again, each drum on a line of its own, indented as the writer indents them.
std::string joinKitXml(const KitXml& kit);

// The drum an add_drum XML holds: one <sound>, <sample>, <synth>, <midiOutput> or <gateOutput> element, after an
// optional XML declaration, comments and whitespace, and nothing after it but those. False with why otherwise.
bool drumElement(std::string_view xml, std::string* element, std::string* error);

// "sound", "midi" or "gate": the kind of a drum element (as drumElement gives it), empty for no drum.
std::string drumKind(std::string_view element);

} // namespace deluge::engine::edit
