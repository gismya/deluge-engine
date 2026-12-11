// The DX7 route (E54, spec-v2 §5.4, §13.4): a DX7 oscillator's voice as Settings named by the DX7's own parameter
// names (`osc1.dx7patch.<param>`, `osc1.dx7patch.op<k>.<param>`, the catalogue's `dx7` rows), its random detune
// (`osc1.dx7randomdetune`) and engine mode (`osc1.dx7enginemode`); and a voice loaded from a `.syx` bank.
//
// The parameters are set by the DX7 parameter editor itself (DxParam: its param, readValueAgain for the patch and
// its limit, setValue), the engine mode by its menu item (DxEngineSelect), each in a session on the Setting's item
// (withItemSession). The bank is read by the firmware's own reader (DX7Cartridge); the cartridge menu's file read
// and loadPatch are host copies under the small-copy rule (spec-v2 §2), as is the init voice a DX7 oscillator gets:
// tools/startup_guard.py's `dx7` row hashes what they follow.
//
// A voice's Settings read the same whatever the oscillator's type: its DxPatch's bytes, or the init voice while it
// has none (the voice Source::ensureDxPatch would give it), so a type change never changes them and an undo of one
// needs nothing put back. Only oscillator 1 can be DX7 (osc/type.h's mayUseDx()).
//
// Engine thread only, like menu_route.h.
#pragma once

#include "core/engine.h"
#include "edit/menu_route.h"

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <vector>

namespace deluge::engine::edit {

// Setting i's value. False for a target with no Sound (Kit FX), or a name the route doesn't know.
bool dx7Read(const MenuTarget& target, size_t i, core::EditValue* out);

// Sets Setting i as the DX7 parameter editor sets it: a number held to the parameter's range (the editor's limit;
// the LFO wave also takes what a bank load can give it, up to 15), the engine mode 0 to 2, the transpose 0 to 48,
// the voice name as ten Latin-1 characters (a shorter one padded with spaces). The error, or empty.
std::string dx7Apply(const MenuTarget& target, size_t i, const core::EditValue& want);

// A `.syx` file's voice names (the cartridge menu's list): 32 for a bank, 1 for a single voice, each as
// DX7Cartridge::getProgramName gives it. False with why when the firmware's reader refuses the file (any error but
// a checksum's, which the Deluge loads anyway).
bool dx7BankNames(std::span<const std::byte> file, std::vector<std::string>* names, std::string* error);

// Loads voice `index` of the `.syx` file `file` into oscillator 1, as the cartridge menu does (DxCartridge::loadPatch:
// unpackProgram into the oscillator's patch, then the voices killed). Setting i is any of the target's DX7 Settings
// (its session's item). The error, or empty: refused when the reader refuses the file, the index is outside it, or
// oscillator 1 isn't DX7.
std::string dx7LoadPatch(const MenuTarget& target, size_t i, std::span<const std::byte> file, int32_t index);

} // namespace deluge::engine::edit
