// Drawing a Starting sound from a template's ranges (E49, spec-v2 §8.2, §8.3 step 2). Pure C++: the Engine applies the
// result as an Edit, through the editor's own code (spec-v2 §5.4).
#pragma once

#include "core/engine.h"
#include "roll/splitmix64.h"
#include "roll/templates.h"

#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::roll {

struct DrawnSetting {
	std::string name;
	std::string area;
	std::string shown; // as the Deluge shows it
	core::EditValue value;
	bool applied = true; // false: the drawn sound hides it, so it kept the base's value
};

struct DrawnCable {
	core::CableId cable;
	std::string shown; // the menu's -50..50
	int64_t amount = 0;
};

struct Draw {
	std::vector<DrawnSetting> settings; // every range, in the table's order
	std::vector<DrawnCable> cables;     // the cables picked, in the table's order
	std::vector<core::CableId> notPicked;
};

// One draw: each range in the table's order (a weighted choice), then the cable count, then which cables (each set of
// that many equally likely), then each picked cable's amount in the table's order. Every value comes from `rng`.
Draw drawSound(const Template& t, SplitMix64& rng);

// The draw with only `area`'s part (spec-v2 §8.5): its Settings, and its cables when the area is `modulation` (every
// cable is). The values are the whole draw's, so an area roll draws the same stream as a whole roll.
Draw onlyArea(const Draw& draw, std::string_view area);

// An area roll's result as the GUI applies it (RollDone.area_edit, spec-v2 §8.5): every drawn Setting that applied
// (one the sound hides kept its value, so it isn't in the edit), and editFor's cables. Not a drag: it ramps.
core::EditRequest areaEdit(const Draw& draw, const std::vector<core::CableValue>& current);

// The ranged Settings whose value in `values` the template couldn't draw, as "NAME" (a choice not among its choices,
// a number outside its stored values' span), and "arpeggiator.arpMode" unless it is off. A base file is checked by
// tools/templates.py; this checks a base without one (the firmware's new synth), on the Engine's values.
std::vector<std::string> baseOutOfRange(const Template& t, const std::vector<core::SettingValue>& values);

// The Edit that makes `draw` from a sound whose cables are `current`: every drawn Setting, every picked cable, and
// amount 0 for each cable the table lists that wasn't picked but the sound has. A drag: it applies at once.
core::EditRequest editFor(const Draw& draw, const std::vector<core::CableValue>& current);

} // namespace deluge::engine::roll
