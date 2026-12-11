// The menu route (E43, spec-v2 §5.4, §5.5): the Settings that aren't params or cables are set through the firmware's
// own menu items, and the items say which Settings the menu hides and which options a choice offers now.
//
// Its own translation unit, because it includes the catalogue's declarations (menus.cpp's whole header list). It
// works on the catalogue's Settings by index: the same order as every other catalogue.g.inc table (editor.cpp's).
// Engine thread only; the Editor sound's clip must be the song's current clip (spec-v2 §5.1).
#pragma once

#include "core/engine.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

class Sound;
class InstrumentClip;
class ModControllableAudio;
class ArpeggiatorSettings;
class Kit;
class Drum;

namespace deluge::engine::edit {

// What an item runs on (E52): a Synth; a Kit's drum (the firmware's Kit::selectedDrum while it runs); or the Kit's
// own effects (Kit FX: SoundEditor::setupKitGlobalFXMenu while it runs).
struct MenuTarget {
	Sound* sound = nullptr;              // the Synth or the drum; nullptr for Kit FX
	InstrumentClip* clip = nullptr;      // the song's current clip
	ModControllableAudio* mca = nullptr; // whose effects: the sound's, or the Kit's for Kit FX
	ArpeggiatorSettings* arp = nullptr;  // the clip's (a Synth, Kit FX) or the drum's
	Kit* kit = nullptr;                  // a Kit; nullptr for a Synth
	Drum* drum = nullptr;                // the drum; nullptr for Kit FX
};

// Which list a Setting comes from (catalogue.g.inc): the Sound menu (a Synth, and every Kit drum), the drum-only
// items, or the Kit's own (Kit FX).
enum class MenuScope : uint8_t { Sound, KitRow, KitFx };

// What the catalogue says of Setting `i` (catalogue.g.inc's CATALOGUE_ITEM rows).
struct MenuSettingInfo {
	const char* name;
	int32_t source;           // the oscillator or modulator the item belongs to (0 or 1): isRelevant()'s whichThing
	bool changesShown;        // spec-v2 §5.4's first pass
	bool cutsVoices;          // the menu kills the Sound's voices when it changes
	bool notInPreset;         // the Song's and clip's items
	const char* hiddenReason; // nullptr for a Setting that always shows
	bool menuRoute;           // a CATALOGUE_MENU row the Engine has a codec for (settable and readable here)
	// A not_in_preset item the user may try (spec-v2 §15, E51): the Song's reverb and the clip's two bend ranges. Its
	// value is the menu's own; the preset never holds it.
	bool tryUnsaved;
	MenuScope scope;     // E52
	bool replaces;       // a KitRow Setting that takes the place of the Sound Setting of its name in a drum
	bool notInKitDrum;   // a Sound Setting only a Synth shows (a drum hides it: "Not in a Kit drum")
	bool replacedInDrum; // a Sound Setting a KitRow one replaces in a drum
};

size_t menuSettingCount();
const MenuSettingInfo& menuSetting(size_t i);

// Setting i's stored value (spec-v2 §5.3) read from the firmware's fields, as the writer writes it; for a tryUnsaved
// item, the menu's value. False for a Setting this route doesn't read (params, cables, read-only items and the
// not-in-preset items §15 doesn't bring back).
bool menuRead(const MenuTarget& target, size_t i, core::EditValue* out);

// Sets Setting i to `want` through its menu item: SoundEditor::setup on it, setValue, selectEncoderAction, so the
// item's own writeCurrentValue runs. The error (a wrong value, an option not offered now, a hidden item), or empty.
// Doesn't kill or release voices itself beyond what the item does.
std::string menuApply(const MenuTarget& target, size_t i, const core::EditValue& want);

// Whether each Setting's menu item is relevant now (isRelevant(), as the Deluge's menu asks it): one entry per
// Setting. Params and cables too. Only the target's own Settings are asked (a drum's: Sound and KitRow; Kit FX's:
// KitFx; a Synth's: Sound); the rest read true.
std::vector<bool> menuRelevance(const MenuTarget& target);

// The options Setting i's item offers now (getOptions(), or a sync's levels), as stored values with the firmware's
// labels. False for a Setting that isn't a choice.
bool menuOptions(const MenuTarget& target, size_t i, std::vector<core::OptionChoice>* out);
// Runs `fn` in a soundEditor session on Setting i's item (E53's sample routes): the clip view as the root UI, the Kit's
// selection (KitSelection), then SoundEditor::setup(clip, item, source), so `fn` sees soundEditor.currentSound,
// currentSource, currentSourceIndex and currentMultiRange as the item's own code does. False, with `fn` not run,
// when the menu won't open the item now.
bool withItemSession(const MenuTarget& target, size_t i, const std::function<void()>& fn);

} // namespace deluge::engine::edit
