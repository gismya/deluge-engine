// Test-script `edit` lines (E42, spec-v2 §5): the Editor sound driven from `deluge-engine render --script`, so tests
// can measure edits in an offline render. Pure C++: no firmware or protobuf headers. The grammar is in
// core/test_script.h, with the rest of the script's.
#pragma once

#include "core/engine.h"

#include <string>
#include <string_view>

namespace deluge::engine::edit {

enum class EditLineKind {
	Open,  // edit open PATH
	Close, // edit close
	Edit,  // edit [drag] [seq=N] ITEM...
	Note,  // edit note on|off NOTE [VELOCITY]
	Get,   // edit get NAME
	Save,  // edit save PATH (E44: the overlay writer)
};

struct EditLine {
	EditLineKind kind = EditLineKind::Edit;
	std::string path;          // Open, Save
	core::EditRequest request; // Edit
	bool noteOn = false;       // Note
	uint8_t note = 60;
	uint8_t velocity = 100;
	std::string name; // Get
};

// Parses one line that starts with "edit ". False with why.
bool parseEditLine(std::string_view line, EditLine* out, std::string* error);

// One line per value, as the script's output prints them: "NAME OLD -> NEW", text values quoted.
std::string formatValue(const core::EditValue& value);
std::string formatCable(const core::CableId& cable);

} // namespace deluge::engine::edit
