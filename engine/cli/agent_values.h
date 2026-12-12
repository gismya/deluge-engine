// Values as the Deluge shows them, for the agent CLI (E59, spec-v2 §5.3, §14.1): `get` prints a Setting's raw and
// display value, `set` takes display values (raw ones as `raw:N`). The scaling is the GUI's
// (gui/lib/catalogue/values.dart), from the catalogue's display table (engine/cli/display.g.inc, which
// tools/sound_catalogue.py generates). Pure C++: no firmware headers.
#pragma once

#include "core/engine.h"

#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::cli::agent {

// Whether the catalogue knows `name` as a Setting of a Synth (`kit` false) or a Kit (drum Settings named
// `soundSources.<i>.<name>`, the Kit's own unprefixed).
bool knownSetting(std::string_view name, bool kit);

// `value` as the Deluge shows it: a number with its sign where the menu shows one ("+3"), "Off", a choice's label
// (from `choices`, the options the firmware offers now, else the catalogue's), or the text. An unknown name: the raw
// value as text.
std::string shownText(std::string_view name, bool kit, const core::EditValue& value,
                      const std::vector<core::OptionChoice>* choices);

// `text` as the value to store: a display value (as shownText writes it; a choice by its label or stored value, any
// case), or `raw:N` / `raw:TEXT` for the stored value itself. False with why: an unknown name, a value outside the
// menu's range, an option the Setting doesn't offer.
bool parseShown(std::string_view name, bool kit, std::string_view text, const std::vector<core::OptionChoice>* choices,
                core::EditValue* out, std::string* error);

// A cable amount as the Deluge shows it, -50.00 to +50.00 ("+12.50").
std::string cableShown(int64_t amount);
// A cable amount from its display value (-50 to 50, up to two decimals) as the menu stores it
// (PatchCableStrength::writeCurrentValue), or `raw:N`. False with why.
bool parseCableAmount(std::string_view text, int64_t* out, std::string* error);

} // namespace deluge::engine::cli::agent
