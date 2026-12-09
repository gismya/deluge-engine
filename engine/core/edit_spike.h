// Spike #143 (branch spike/edit-preset only): host edits of the current preset, and saving it with the firmware's
// own writer. Pure C++ header: includes no firmware headers.
#pragma once

#include <string>
#include <string_view>

namespace deluge::engine::core {

// One "edit ..." line (without the leading "edit "), run on the engine thread between renders. Returns false with
// *out saying why; on success *out says what changed. See edit_spike.cpp for the commands.
bool runEditLine(std::string_view line, std::string* out);

} // namespace deluge::engine::core
