// The Editor sound (E42, spec-v2 §5): opened through XML beside the Setup, edited by name through the firmware's own
// AutoParam calls, with host ramps and a report of every value that changed.
//
// setup.cpp owns its instrument (load, link, channel, release, free), as it owns the Setup's. This file owns what the
// editor adds: the bytes written to the overlay, the name and source path, the catalogue's names, the edits, ramps and
// reports. Everything runs on the engine thread.
//
// The routes (spec-v2 §5.4), on the Editor clip's model stack:
// - params: getPatchedAutoParamFromId / getUnpatchedAutoParamFromId, then setCurrentValueInResponseToUserInput, as a
//   knob or a menu item does;
// - cables: PatchCableSet::getAutoParamFromId(…, allowCreation), then the same setter. At 0 the firmware deletes the
//   cable inside that call (PatchCableSet::notifyParamModifiedInSomeWay), and with it the AutoParam the model stack
//   points at: nothing touches the stack after it.
// - everything else: the menu route (E43, menu_route.cpp), the firmware's own menu item for the Setting.
//
// An edit applies in three passes (spec-v2 §5.4): first the Settings that change what the menu shows (synth mode,
// oscillator types, filter modes, ...: the catalogue's changes_shown), the refused ones retried until a round applies
// none, so a Setting another one shows applies whichever comes first; then the other Settings in the order given,
// each refused when the menu hides it and the value differs; then cables. When the edit changes a Setting that kills
// voices (cuts_voices), the sounding ones are fast-released and the edit waits 10 ms of virtual time first.
//
// Ramps step from the host (Generative's setLiveRamp doesn't move with the transport stopped): 32 steps 2 ms of
// virtual time apart, run from render()'s loop.
//
// The overlay writer (E44, spec-v2 §5.7): performSave's three writer calls into the overlay, then the file read back
// through FatFS. The recovery copy, GetSoundXml, PlayPiece and SaveSound use it.
#include "core/engine.h"
#include "core/engine_internal.h"
#include "core/sound_diff.h"
#include "edit/dx7_route.h"
#include "edit/kit_xml.h"
#include "edit/menu_route.h"
#include "edit/sample_route.h"
#include "edit/slicer.h"

#include "definitions_cxx.hpp"
#include "fatfs/ff.h"
#include "gui/ui/slicer.h"
#include "memory/general_memory_allocator.h"
#include "model/clip/instrument_clip.h"
#include "model/drum/drum.h"
#include "model/instrument/kit.h"
#include "model/instrument/melodic_instrument.h"
#include "model/note/note_row.h"
#include "model/sample/sample.h"
#include "model/model_stack.h"
#include "model/song/song.h"
#include "modulation/params/param.h"
#include "modulation/params/param_manager.h"
#include "modulation/params/param_set.h"
#include "modulation/patch/patch_cable_set.h"
#include "OSLikeStuff/scheduler_api.h"
#include "platform/host_platform.h"
#include "processing/sound/sound.h"
#include "processing/sound/sound_drum.h"
#include "processing/sound/sound_instrument.h"
#include "storage/audio/audio_file_holder.h"
#include "storage/audio/audio_file_manager.h"
#include "storage/multi_range/multi_range.h"
#include "storage/storage_manager.h"
#include "util/functions.h"

#include <algorithm>
#include <array>
#include <cctype>
#include <charconv>
#include <cstring>
#include <iterator>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

extern bool sdRoutineLock;
extern int16_t zeroMPEValues[];

namespace plat = deluge::engine::platform;

namespace deluge::engine::core {

namespace params = deluge::modulation::params;

namespace {

// ---- The catalogue's names (engine/edit/catalogue.g.inc, E40).

// LoopPoint and SampleFile (E53): sample_route.h. Dx7 (E54): dx7_route.h.
enum class Route : uint8_t { Patched, Unpatched, Cable, Menu, DrumName, LoopPoint, SampleFile, Dx7 };
using edit::MenuScope;

struct SettingEntry {
	const char* name;
	Route route;
	int32_t param;           // params: the ID (unpatched ones from 0, as the unpatched set counts them)
	PatchSource source;      // cable rows
	const char* destination; // cable rows: the destination's protocol name
	bool readOnly;
	int64_t min; // params and cable rows: the stored value's range
	int64_t max;
	MenuScope scope = MenuScope::Sound; // E52: a Sound row, a drum's own (KitRow) or the Kit's (KitFx)
};

struct DestinationEntry {
	const char* name;
	int32_t param;
	uint32_t sources; // the sources whose cable to `param` this name names (CATALOGUE_SOURCE_BIT)
};

#define CATALOGUE_ROUTE_MENU Route::Menu
#define CATALOGUE_ROUTE_LOOP_POINT Route::LoopPoint
#define CATALOGUE_ROUTE_SAMPLE_FILE Route::SampleFile
#define CATALOGUE_ROUTE_DX7 Route::Dx7
#define CATALOGUE_ROUTE_DRUM_NAME Route::DrumName
#define CATALOGUE_SCOPE_KIT_ROW MenuScope::KitRow
#define CATALOGUE_SCOPE_KIT_FX MenuScope::KitFx
#define CATALOGUE_SOURCE_BIT(s) (1u << static_cast<unsigned>(s))

#define CATALOGUE_PATCHED(name, param, item, cls, lo, hi)                                                              \
	{name, Route::Patched, static_cast<int32_t>(param), PatchSource::NONE, nullptr, false, lo, hi},
#define CATALOGUE_UNPATCHED(name, param, item, cls, lo, hi)                                                            \
	{name, Route::Unpatched, static_cast<int32_t>(param), PatchSource::NONE, nullptr, false, lo, hi},
#define CATALOGUE_CABLE(name, source, destination, item, cls, lo, hi)                                                  \
	{name, Route::Cable, -1, source, destination, false, lo, hi},
#define CATALOGUE_MENU(name, route, item, cls, read_only)                                                              \
	{name, route, -1, PatchSource::NONE, nullptr, read_only, 0, 0},
#define CATALOGUE_ITEM(name, item, cls, source, changes_shown, cuts_voices, not_in_preset, hidden_reason, via)
#define CATALOGUE_CABLE_DESTINATION(name, param, patch_cable_name, sources)
// The Kit's rows after the Sound's (E52): one index space, as menu_route.cpp's.
#define CATALOGUE_KIT_UNPATCHED(scope, name, param, item, cls, lo, hi)                                                \
	{name, Route::Unpatched, static_cast<int32_t>(param), PatchSource::NONE, nullptr, false, lo, hi, scope},
#define CATALOGUE_KIT_MENU(scope, name, route, item, cls, read_only)                                                  \
	{name, route, -1, PatchSource::NONE, nullptr, read_only, 0, 0, scope},
constexpr SettingEntry kSettings[] = {
#include "edit/catalogue.g.inc"
};
#undef CATALOGUE_PATCHED
#undef CATALOGUE_UNPATCHED
#undef CATALOGUE_CABLE
#undef CATALOGUE_MENU
#undef CATALOGUE_CABLE_DESTINATION
#undef CATALOGUE_KIT_UNPATCHED
#undef CATALOGUE_KIT_MENU

#define CATALOGUE_PATCHED(name, param, item, cls, lo, hi)
#define CATALOGUE_UNPATCHED(name, param, item, cls, lo, hi)
#define CATALOGUE_CABLE(name, source, destination, item, cls, lo, hi)
#define CATALOGUE_MENU(name, route, item, cls, read_only)
#define CATALOGUE_CABLE_DESTINATION(name, param, patch_cable_name, sources)                                           \
	{name, static_cast<int32_t>(param), sources},
constexpr DestinationEntry kDestinations[] = {
#include "edit/catalogue.g.inc"
};
#undef CATALOGUE_PATCHED
#undef CATALOGUE_UNPATCHED
#undef CATALOGUE_CABLE
#undef CATALOGUE_MENU
#undef CATALOGUE_ITEM
#undef CATALOGUE_CABLE_DESTINATION

// A cable's amount range: the cable rows', which the catalogue takes from the firmware's menu (±5000 shown).
constexpr SettingEntry cableRow() {
	for (const SettingEntry& e : kSettings) {
		if (e.route == Route::Cable) {
			return e;
		}
	}
	return SettingEntry{};
}
constexpr int64_t kCableMin = cableRow().min;
constexpr int64_t kCableMax = cableRow().max;
static_assert(kCableMax > 0 && kCableMin == -kCableMax, "the catalogue has a cable row with the amount's range");

constexpr int32_t kRampSteps = 32;
constexpr double kRampStepSeconds = 0.002;
constexpr double kFastReleaseSeconds = 0.010; // spec-v2 §5.4: a voice-killing Setting applies this long after
constexpr const char* kOpenPath = "_ENGINE/OPEN.XML";
constexpr const char* kKitEditPath = "_ENGINE/KIT.XML";   // the Kit as written before an EditKit (E52)
constexpr const char* kNewDrumPath = "_ENGINE/DRUM.XML";  // the firmware's new drum, as its writer writes it (E52)
constexpr size_t kNumSettings = std::size(kSettings);

size_t indexOf(const SettingEntry& e) {
	return static_cast<size_t>(&e - kSettings);
}

// menu_route.cpp's table comes from the same rows in the same order.
bool menuTableMatches() {
	if (edit::menuSettingCount() != kNumSettings) {
		return false;
	}
	for (size_t i = 0; i < kNumSettings; ++i) {
		if (std::string_view(kSettings[i].name) != edit::menuSetting(i).name) {
			return false;
		}
	}
	return true;
}

bool sourceIn(uint32_t sources, PatchSource s) {
	const auto bit = static_cast<unsigned>(s);
	return bit < 32 && (sources & (1u << bit)) != 0;
}

// The destination named `name` whose sources hold `key` (the cable's own source, or for a depth cable the controlled
// cable's source: spec-v2 §5.3's volume split goes by depth_of).
const DestinationEntry* findDestination(std::string_view name, PatchSource key) {
	for (const DestinationEntry& d : kDestinations) {
		if (name == d.name && sourceIn(d.sources, key)) {
			return &d;
		}
	}
	return nullptr;
}

// The protocol name of the cable to `param` keyed by `key`; nullptr for a cable with none (GLOBAL_NONE, an unresolved
// range, an unpatched param, a source the catalogue never names there).
const DestinationEntry* destinationOf(int32_t param, PatchSource key) {
	for (const DestinationEntry& d : kDestinations) {
		if (d.param == param && sourceIn(d.sources, key)) {
			return &d;
		}
	}
	return nullptr;
}

PatchSource sourceNamed(const std::string& name) {
	return name.empty() ? PatchSource::NONE : stringToSource(name.c_str());
}

std::string cableText(const CableId& id) {
	std::string text = id.source + "->" + id.destination;
	if (!id.depthOf.empty()) {
		text += "[" + id.depthOf + "]";
	}
	return text;
}

// ---- The editor's own state.

// What the helpers below act on (E52): the Synth; or, in a Kit, drum i (its NoteRow's ParamManager, its own arp
// settings) or the Kit's own effects (Kit FX: the clip's ParamManager). Set with TargetScope.
constexpr int32_t kTargetSynth = -2;
constexpr int32_t kTargetKitFx = -1;
int32_t gTarget = kTargetSynth;

class TargetScope {
public:
	explicit TargetScope(int32_t target) : old_(gTarget) { gTarget = target; }
	~TargetScope() { gTarget = old_; }
	TargetScope(const TargetScope&) = delete;
	TargetScope& operator=(const TargetScope&) = delete;

private:
	int32_t old_;
};

struct Ramp {
	int32_t target = gTarget;     // E52: whose param or cable (the target it was made under)
	Route route = Route::Patched;  // Patched, Unpatched, or Cable (an amount)
	int32_t param = 0;            // params
	PatchSource source = PatchSource::NONE;   // cables
	ParamDescriptor destination;              // cables
	int32_t from = 0;
	int32_t to = 0;
	int32_t stepsDone = 0;
	double startedAt = 0.0;

	bool sameTarget(const Ramp& o) const {
		return target == o.target && route == o.route
		       && (route == Route::Cable ? source == o.source && destination == o.destination : param == o.param);
	}
};

struct EditorSound {
	bool open = false;
	std::string name;
	std::string sourcePath;
	std::vector<Ramp> ramps;
	// A Kit's hidden lists by target (Kit FX, then each drum), so an Edit to one reports the whole list (E52).
	std::vector<std::vector<HiddenSetting>> kitHidden;
};

EditorSound gEditor;

InstrumentClip* clip() {
	return detail::editorClip();
}

bool isKit() {
	return detail::editorInstrument() != nullptr && detail::editorInstrument()->type == OutputType::KIT;
}

Kit* kit() {
	return static_cast<Kit*>(detail::editorInstrument());
}

// A Kit's drums are its clip's NoteRows, in file order (link() makes one per drum; the writer writes them in that
// order).
int32_t drumCount() {
	return isKit() ? clip()->noteRows.getNumElements() : 0;
}

NoteRow* drumRow(int32_t i) {
	return clip()->noteRows.getElement(i);
}

bool isSoundDrum(int32_t i) {
	return i >= 0 && i < drumCount() && drumRow(i)->drum != nullptr && drumRow(i)->drum->type == DrumType::SOUND;
}

// The target's Sound: the Synth or the drum; nullptr for Kit FX.
Sound* sound() {
	if (gTarget == kTargetSynth) {
		return static_cast<SoundInstrument*>(detail::editorInstrument());
	}
	return gTarget >= 0 ? static_cast<SoundDrum*>(drumRow(gTarget)->drum) : nullptr;
}

ModControllableAudio* targetMca() {
	return gTarget == kTargetKitFx ? static_cast<ModControllableAudio*>(kit()) : sound();
}

ParamManagerForTimeline& paramManager() {
	return gTarget >= 0 ? drumRow(gTarget)->paramManager : clip()->paramManager;
}

edit::MenuTarget menuTarget() {
	edit::MenuTarget t;
	t.clip = clip();
	t.sound = sound();
	t.mca = targetMca();
	t.arp = &clip()->arpSettings;
	if (gTarget != kTargetSynth) {
		t.kit = kit();
		if (gTarget >= 0) {
			t.drum = drumRow(gTarget)->drum;
			t.arp = &t.drum->arpSettings;
		}
	}
	return t;
}

ModelStackWithThreeMainThings* stackOf(char* memory) {
	ModelStackWithTimelineCounter* ms = setupModelStackWithSong(memory, currentSong)->addTimelineCounter(clip());
	if (gTarget >= 0) {
		return ms->addNoteRow(gTarget, drumRow(gTarget))->addOtherTwoThings(sound(), &drumRow(gTarget)->paramManager);
	}
	if (gTarget == kTargetKitFx) {
		return ms->addOtherTwoThingsButNoNoteRow(kit()->toModControllable(), &clip()->paramManager);
	}
	return ms->addOtherTwoThingsButNoNoteRow(sound(), &clip()->paramManager);
}

PatchCableSet* cableSet() {
	return paramManager().getPatchCableSet();
}

int32_t readParam(Route route, int32_t p) {
	ParamManagerForTimeline& pm = paramManager();
	return route == Route::Patched ? pm.getPatchedParamSet()->getValue(p) : pm.getUnpatchedParamSet()->getValue(p);
}

void writeParam(Route route, int32_t p, int32_t value) {
	char memory[MODEL_STACK_MAX_SIZE];
	ModelStackWithThreeMainThings* ms = stackOf(memory);
	ModelStackWithAutoParam* m =
	    route == Route::Patched ? ms->getPatchedAutoParamFromId(p) : ms->getUnpatchedAutoParamFromId(p);
	if (m != nullptr && m->autoParam != nullptr) {
		m->autoParam->setCurrentValueInResponseToUserInput(value, m);
	}
}

// The cable's AutoParam on the Editor clip's model stack, made when `create` (and the set has room). Might be null.
ModelStackWithAutoParam* cableParam(char* memory, ParamDescriptor destination, PatchSource source, bool create) {
	ModelStackWithThreeMainThings* ms = stackOf(memory);
	ParamCollectionSummary* summary = ms->paramManager->getPatchCableSetSummary();
	ModelStackWithParamId* withId =
	    ms->addParamCollectionSummary(summary)->addParamId(PatchCableSet::getParamId(destination, source));
	return summary->paramCollection->getAutoParamFromId(withId, create);
}

int32_t cableIndex(ParamDescriptor destination, PatchSource source) {
	const uint8_t c = cableSet()->getPatchCableIndex(source, destination);
	return c == 255 ? -1 : c;
}

// Sets a cable's amount; at 0 the firmware deletes it inside the call (don't touch anything of it afterwards).
void writeCableAmount(ParamDescriptor destination, PatchSource source, int32_t amount) {
	char memory[MODEL_STACK_MAX_SIZE];
	ModelStackWithAutoParam* m = cableParam(memory, destination, source, false);
	if (m != nullptr && m->autoParam != nullptr) {
		m->autoParam->setCurrentValueInResponseToUserInput(amount, m);
	}
}

Ramp* rampFor(const Ramp& key) {
	for (Ramp& r : gEditor.ramps) {
		if (r.sameTarget(key)) {
			return &r;
		}
	}
	return nullptr;
}

void dropRamp(const Ramp& key) {
	std::erase_if(gEditor.ramps, [&](const Ramp& r) { return r.sameTarget(key); });
}

// Step k of 32 from `from` to `to`. A cable ramp never steps through 0, which would delete the cable: a step that
// lands on 0 takes the target's sign instead.
int32_t rampValue(const Ramp& r, int32_t k) {
	int64_t v = r.from + (static_cast<int64_t>(r.to) - r.from) * k / kRampSteps;
	if (r.route == Route::Cable && v == 0) {
		v = r.to > 0 ? 1 : -1;
	}
	return static_cast<int32_t>(v);
}

void applyRampStep(Ramp& r, int32_t k) {
	const TargetScope target(r.target);
	const int32_t v = rampValue(r, k);
	if (r.route == Route::Cable) {
		writeCableAmount(r.destination, r.source, v);
	}
	else {
		writeParam(r.route, r.param, v);
	}
	r.stepsDone = k;
}

// A param or cable amount moves to `target`: at once for a drag (or when it's already there), else by a new ramp that
// replaces the one it had.
void moveTo(Ramp key, int32_t current, int32_t target, bool drag) {
	dropRamp(key);
	if (current == target) {
		return;
	}
	if (drag) {
		if (key.route == Route::Cable) {
			writeCableAmount(key.destination, key.source, target);
		}
		else {
			writeParam(key.route, key.param, target);
		}
		return;
	}
	key.from = current;
	key.to = target;
	key.startedAt = plat::virtualSeconds();
	gEditor.ramps.push_back(key);
	applyRampStep(gEditor.ramps.back(), 1);
}

// ---- Reading the sound (spec-v2 §5.5). A ramping param reads as its target.

std::string polarityText(Polarity p) {
	return std::string(polarityToString(p));
}

bool settingValue(const SettingEntry& e, EditValue* out) {
	switch (e.route) {
	case Route::Patched:
	case Route::Unpatched: {
		Ramp key;
		key.route = e.route;
		key.param = e.param;
		const Ramp* r = rampFor(key);
		*out = EditValue::ofNumber(r != nullptr ? r->to : readParam(e.route, e.param));
		return true;
	}
	case Route::Cable: {
		const DestinationEntry* d = findDestination(e.destination, e.source);
		if (d == nullptr) {
			return false;
		}
		ParamDescriptor dest;
		dest.setToHaveParamOnly(d->param);
		Ramp key;
		key.route = Route::Cable;
		key.source = e.source;
		key.destination = dest;
		const Ramp* r = rampFor(key);
		const int32_t c = cableIndex(dest, e.source);
		*out = EditValue::ofNumber(r != nullptr ? r->to : c < 0 ? 0 : cableSet()->patchCables[c].param.getCurrentValue());
		return true;
	}
	case Route::Menu:
		return edit::menuRead(menuTarget(), indexOf(e), out);
	case Route::LoopPoint:
	case Route::SampleFile:
		return edit::sampleRead(menuTarget(), indexOf(e), out);
	case Route::Dx7:
		return edit::dx7Read(menuTarget(), indexOf(e), out);
	case Route::DrumName:
		if (gTarget < 0) {
			return false;
		}
		*out = EditValue::ofText(drumRow(gTarget)->drum->drumName);
		return true;
	}
	return false;
}

struct CableRead {
	std::vector<CableValue> named;
	std::vector<std::string> nameless; // a warning each
};

std::string paramFileName(int32_t p) {
	if (p == params::GLOBAL_NONE) {
		return "none";
	}
	if (p == params::PLACEHOLDER_RANGE) {
		return "range";
	}
	if (p < params::kUnpatchedAndPatchedMaximum) {
		const char* name = params::paramNameForFile(params::Kind::UNPATCHED_SOUND, p);
		if (name != nullptr && *name != '\0') {
			return name;
		}
	}
	return "param " + std::to_string(p);
}

CableRead readCables() {
	CableRead out;
	PatchCableSet* set = cableSet();
	for (int32_t c = 0; c < set->numPatchCables; ++c) {
		PatchCable& cable = set->patchCables[c];
		const ParamDescriptor& desc = cable.destinationParamDescriptor;
		const int32_t p = desc.getJustTheParam();
		const bool depth = !desc.isJustAParam();
		const PatchSource key = depth ? desc.getTopLevelSource() : cable.from;
		const DestinationEntry* d = (depth && desc.hasSecondSource()) ? nullptr : destinationOf(p, key);
		if (d == nullptr) {
			std::string text = std::string("a cable ") + sourceToString(cable.from) + " -> " + paramFileName(p);
			if (depth) {
				text += std::string(" (the depth of ") + sourceToString(key) + "'s cable)";
			}
			out.nameless.push_back(text + " has no protocol name: it is kept and saved back as the firmware does, "
			                              "and left out of the cable list");
			continue;
		}
		CableValue v;
		v.cable.source = sourceToString(cable.from);
		v.cable.destination = d->name;
		if (depth) {
			v.cable.depthOf = sourceToString(key);
		}
		Ramp rk;
		rk.route = Route::Cable;
		rk.source = cable.from;
		rk.destination = desc;
		const Ramp* r = rampFor(rk);
		v.amount = r != nullptr ? r->to : cable.param.getCurrentValue();
		v.polarity = polarityText(cable.polarity);
		out.named.push_back(std::move(v));
	}
	return out;
}

// Whether the editor offers Setting i: every Setting the preset stores, and the values §15 lets the user try.
bool offered(const edit::MenuSettingInfo& info) {
	return !info.notInPreset || info.tryUnsaved;
}

// Whether Setting i is one of the target's (E52): a Synth's are the Sound rows; a drum's the Sound rows a drum row
// doesn't replace, and its own (KitRow); Kit FX's the KitFx rows.
bool inScope(size_t i) {
	const edit::MenuSettingInfo& info = edit::menuSetting(i);
	switch (gTarget) {
	case kTargetSynth:
		return info.scope == MenuScope::Sound;
	case kTargetKitFx:
		return info.scope == MenuScope::KitFx;
	default:
		return info.scope == MenuScope::KitRow || (info.scope == MenuScope::Sound && !info.replacedInDrum);
	}
}

// Whether the editor offers Setting i on the target: a Synth's as `offered`; a Kit's are what its file stores (it
// tries none of §15's values).
bool offeredHere(size_t i) {
	const edit::MenuSettingInfo& info = edit::menuSetting(i);
	return inScope(i) && (gTarget == kTargetSynth ? offered(info) : !info.notInPreset);
}

// The target's names (spec-v2 §13.1): a drum's under `soundSources.<i>.`; the Synth's and Kit FX's as they are.
std::string prefix() {
	return gTarget >= 0 ? "soundSources." + std::to_string(gTarget) + "." : std::string();
}

constexpr const char* kNotInKitDrum = "Not in a Kit drum"; // the catalogue's KIT_DRUM_HIDDEN

// What the menu hides now (spec-v2 §5.5): every Setting the editor offers whose item isn't relevant. A drum hides
// what only a Synth shows with the catalogue's reason for it.
std::vector<HiddenSetting> hiddenNow(const std::vector<bool>& shown) {
	std::vector<HiddenSetting> out;
	const std::string pre = prefix();
	for (size_t i = 0; i < kNumSettings; ++i) {
		const edit::MenuSettingInfo& info = edit::menuSetting(i);
		if (!shown[i] && offeredHere(i)) {
			const char* reason = gTarget >= 0 && info.notInKitDrum ? kNotInKitDrum : info.hiddenReason;
			out.push_back({pre + info.name, reason != nullptr ? reason : ""});
		}
	}
	return out;
}

std::vector<SettingOptions> optionsNow() {
	std::vector<SettingOptions> out;
	const std::string pre = prefix();
	for (size_t i = 0; i < kNumSettings; ++i) {
		SettingOptions o;
		if (offeredHere(i) && edit::menuOptions(menuTarget(), i, &o.choices)) {
			o.name = pre + kSettings[i].name;
			out.push_back(std::move(o));
		}
	}
	return out;
}

struct Snapshot {
	std::vector<SettingValue> values;
	std::vector<CableValue> cables;
	std::vector<HiddenSetting> hidden;
	std::vector<SettingOptions> options;
};

// The target's reading, under its names. Kit FX has no cables (the Kit's params are unpatched).
Snapshot snapshot() {
	Snapshot s;
	const std::string pre = prefix();
	for (size_t i = 0; i < kNumSettings; ++i) {
		EditValue v;
		if (offeredHere(i) && settingValue(kSettings[i], &v)) {
			s.values.push_back({pre + kSettings[i].name, v});
		}
	}
	if (gTarget != kTargetKitFx) {
		s.cables = readCables().named;
		for (CableValue& c : s.cables) {
			c.cable.destination = pre + c.cable.destination;
		}
	}
	s.hidden = hiddenNow(edit::menuRelevance(menuTarget()));
	s.options = optionsNow();
	return s;
}

// The targets of the open sound: the Synth; or Kit FX, then each sound drum in file order (MIDI and gate drums have
// no Settings).
std::vector<int32_t> targets() {
	if (!isKit()) {
		return {kTargetSynth};
	}
	std::vector<int32_t> out{kTargetKitFx};
	for (int32_t i = 0; i < drumCount(); ++i) {
		if (isSoundDrum(i)) {
			out.push_back(i);
		}
	}
	return out;
}

// The whole sound's reading: every target's, Kit FX first.
Snapshot snapshotAll() {
	Snapshot all;
	gEditor.kitHidden.clear();
	for (int32_t t : targets()) {
		const TargetScope scope(t);
		Snapshot s = snapshot();
		std::move(s.values.begin(), s.values.end(), std::back_inserter(all.values));
		std::move(s.cables.begin(), s.cables.end(), std::back_inserter(all.cables));
		all.hidden.insert(all.hidden.end(), s.hidden.begin(), s.hidden.end());
		std::move(s.options.begin(), s.options.end(), std::back_inserter(all.options));
		gEditor.kitHidden.push_back(std::move(s.hidden));
	}
	return all;
}

void diff(const Snapshot& before, const Snapshot& after, EditResult* out) {
	diffSound(before, after, out);
}

// ---- Applying (spec-v2 §5.4).

int32_t clampTo(int64_t v, int64_t lo, int64_t hi) {
	return static_cast<int32_t>(std::clamp(v, lo, hi));
}

// Whether the firmware refuses this cable: Sound::maySourcePatchToParam for a cable to a param; for a depth cable the
// menu's own rule (SourceSelection::sourceIsAllowed for a range): a global source may control any cable's amount, a
// local one only a cable to a local param. The controlled cable's own source isn't checked again, as the menu doesn't.
bool disallowed(PatchSource source, int32_t p, PatchSource depthOf) {
	if (depthOf == PatchSource::NONE) {
		return sound()->maySourcePatchToParam(source, p, &paramManager()) == PatchCableAcceptance::DISALLOWED;
	}
	return source >= kFirstLocalSource && p >= params::FIRST_GLOBAL;
}

// One cable of an edit: the error (empty when it applied or changed nothing).
std::string applyCable(const CableValue& want, bool drag) {
	const PatchSource source = sourceNamed(want.cable.source);
	const PatchSource depthOf = sourceNamed(want.cable.depthOf);
	if (source == PatchSource::NONE || (!want.cable.depthOf.empty() && depthOf == PatchSource::NONE)) {
		return "unknown cable source";
	}
	const DestinationEntry* d = findDestination(want.cable.destination, want.cable.depthOf.empty() ? source : depthOf);
	if (d == nullptr) {
		return "unknown cable: no destination of that name takes this source";
	}
	Polarity polarity = Polarity::BIPOLAR;
	const bool polarityGiven = !want.polarity.empty();
	if (polarityGiven) {
		if (want.polarity != "bipolar" && want.polarity != "unipolar") {
			return "wrong value: polarity is \"bipolar\" or \"unipolar\"";
		}
		polarity = stringToPolarity(want.polarity);
	}
	ParamDescriptor dest;
	if (depthOf == PatchSource::NONE) {
		dest.setToHaveParamOnly(d->param);
	}
	else {
		dest.setToHaveParamAndSource(d->param, depthOf);
	}
	const int32_t amount = clampTo(want.amount, kCableMin, kCableMax);
	const int32_t c = cableIndex(dest, source);
	Ramp key;
	key.route = Route::Cable;
	key.source = source;
	key.destination = dest;
	// A polarity only sources that have one take (the menu ignores it for X and Y: PatchCable::hasPolarity).
	const bool polarityChanges = polarityGiven && PatchCable::hasPolarity(source)
	                             && (c < 0 || cableSet()->patchCables[c].polarity != polarity);

	if (amount == 0) {
		// Deleting is allowed even for a cable the firmware refuses (spec-v2 §5.4); it never ramps.
		dropRamp(key);
		if (c >= 0) {
			writeCableAmount(dest, source, 0);
		}
		return {};
	}
	const bool refused = disallowed(source, d->param, depthOf);
	if (c < 0) {
		if (refused) {
			return "the firmware doesn't allow this cable";
		}
		if (depthOf != PatchSource::NONE) {
			ParamDescriptor controlled;
			controlled.setToHaveParamOnly(d->param);
			if (cableIndex(controlled, depthOf) < 0) {
				return "no cable " + want.cable.depthOf + "->" + want.cable.destination + " to control the depth of";
			}
		}
		// Making a cable applies at once (a ramp from 0 would start by deleting it).
		char memory[MODEL_STACK_MAX_SIZE];
		ModelStackWithAutoParam* m = cableParam(memory, dest, source, true);
		if (m == nullptr || m->autoParam == nullptr) {
			return "no room for another cable";
		}
		const int32_t made = cableIndex(dest, source);
		if (made >= 0 && polarityGiven && PatchCable::hasPolarity(source)) {
			cableSet()->patchCables[made].polarity = polarity;
		}
		m->autoParam->setCurrentValueInResponseToUserInput(amount, m);
		return {};
	}
	const Ramp* running = rampFor(key);
	const int32_t target = running != nullptr ? running->to : cableSet()->patchCables[c].param.getCurrentValue();
	if (refused && (amount != target || polarityChanges)) {
		return "the firmware doesn't allow this cable: only deleting it (amount 0) is allowed";
	}
	if (polarityChanges) {
		cableSet()->patchCables[c].polarity = polarity;
	}
	moveTo(key, cableSet()->patchCables[c].param.getCurrentValue(), amount, drag);
	return {};
}

// One Setting of an edit: the error (empty when it applied or changed nothing).
std::string applySetting(const SettingEntry* e, const SettingValue& want, bool drag) {
	if (e == nullptr) {
		return "unknown Setting";
	}
	if (e->readOnly) {
		EditValue now;
		if (settingValue(*e, &now) && now == want.value) {
			return {}; // no change: an undo may carry a read-only Setting an edit's side effect moved (E53)
		}
		return "read only: no route sets this Setting yet";
	}
	if (gTarget != kTargetSynth && !offeredHere(indexOf(*e))) {
		return "not in the preset: a Kit file doesn't store it (a Kit tries none of the Song's and clip's values)";
	}
	switch (e->route) {
	case Route::Menu: {
		EditValue now;
		if (edit::menuRead(menuTarget(), indexOf(*e), &now) && now == want.value) {
			return {}; // already there: the item isn't run (a Setting that kills voices would kill them for nothing)
		}
		return edit::menuApply(menuTarget(), indexOf(*e), want.value);
	}
	case Route::Patched:
	case Route::Unpatched: {
		if (want.value.isText) {
			return "wrong value type: a number";
		}
		Ramp key;
		key.route = e->route;
		key.param = e->param;
		moveTo(key, readParam(e->route, e->param), clampTo(want.value.number, e->min, e->max), drag);
		return {};
	}
	case Route::Cable: {
		if (want.value.isText) {
			return "wrong value type: a number";
		}
		CableValue cable;
		cable.cable.source = sourceToString(e->source);
		cable.cable.destination = e->destination;
		cable.amount = want.value.number;
		return applyCable(cable, drag);
	}
	case Route::SampleFile: {
		if (!want.value.isText) {
			return "wrong value type: a card path";
		}
		EditValue now;
		if (settingValue(*e, &now) && now == want.value) {
			return {}; // already there: nothing loads (it would kill the voices for nothing)
		}
		return edit::sampleFileApply(menuTarget(), indexOf(*e), want.value.text);
	}
	case Route::Dx7: {
		EditValue now;
		if (settingValue(*e, &now) && now == want.value) {
			return {};
		}
		return edit::dx7Apply(menuTarget(), indexOf(*e), want.value);
	}
	case Route::LoopPoint: {
		if (want.value.isText) {
			return "wrong value type: a number";
		}
		std::array<std::optional<int64_t>, 4> markers;
		markers[static_cast<size_t>(edit::markerOf(e->name))] = want.value.number;
		return edit::markersApply(menuTarget(), indexOf(*e), markers);
	}
	case Route::DrumName: {
		// The drum's own name (Drum::drumName), which its row shows and the writer writes as <name>.
		if (!want.value.isText) {
			return "wrong value type: the name";
		}
		if (want.value.text.empty()) {
			return "wrong value: a drum's name isn't empty";
		}
		// RenameDrumUI::trySetName refuses another drum's name, whatever its case: the Deluge matches NoteRows to
		// drums by name when a clip changes Kit.
		Drum* drum = drumRow(gTarget)->drum;
		const Drum* other = kit()->getDrumFromName(want.value.text);
		if (other != nullptr && other != drum) {
			return "wrong value: another drum has this name (Duplicate names)";
		}
		drum->drumName = want.value.text;
		return {};
	}
	}
	return "unknown Setting";
}

std::string hiddenError(size_t i) {
	const edit::MenuSettingInfo& info = edit::menuSetting(i);
	const char* reason = gTarget >= 0 && info.notInKitDrum ? kNotInKitDrum : info.hiddenReason; // as hiddenNow
	return std::string("hidden: the menu doesn't show this Setting now")
	       + (reason != nullptr ? std::string(" (") + reason + ")" : "");
}

// Settings that kill voices (spec-v2 §5.4): the sounding ones are fast-released and the change waits 10 ms of virtual
// time, so the cut is a short release. Held notes stay silent until their next note-on.
double gReleaseUntil = 0.0;

bool releaseVoicesFirst() {
	if (sound() == nullptr || sound()->numActiveVoices() == 0) {
		return false;
	}
	char memory[MODEL_STACK_MAX_SIZE];
	sound()->fastReleaseAllVoices(stackOf(memory)->addSoundFlags());
	gReleaseUntil = plat::virtualSeconds() + kFastReleaseSeconds;
	detail::SetupBusy busy; // no other command starts while the scheduler runs
	yieldWithTimeout([] { return plat::virtualSeconds() >= gReleaseUntil; }, 1.0);
	return true;
}

// One Setting of the first pass against what shows now: the error, or empty when it applied or was already there. A
// hidden one is refused unless it's already at the value (spec-v2 §5.4).
std::string tryFirst(const SettingEntry& e, const SettingValue& want) {
	EditValue now;
	if (settingValue(e, &now) && now == want.value) {
		return {};
	}
	if (!edit::menuRelevance(menuTarget())[indexOf(e)]) {
		return hiddenError(indexOf(e));
	}
	return applySetting(&e, want, false);
}

// The first pass (spec-v2 §5.4): the Settings that change what shows, in the edit's order; the refused ones are tried
// again once the others have applied, until a round applies none. So a Setting hidden until another applies gets its
// turn whichever comes first in the edit, and where two can't both hold (a Sample oscillator hides the synth mode,
// ring mod offers no Sample) the one the edit lists first wins. G20's fake editor runs the same rule.
void firstPass(const std::vector<std::pair<const SettingEntry*, const SettingValue*>>& items,
               std::vector<std::pair<const SettingValue*, std::string>>* errors) {
	std::vector<size_t> pending(items.size());
	for (size_t k = 0; k < items.size(); ++k) {
		pending[k] = k;
	}
	std::vector<std::string> why(items.size());
	while (!pending.empty()) {
		std::vector<size_t> next;
		for (size_t k : pending) {
			why[k] = tryFirst(*items[k].first, *items[k].second);
			if (!why[k].empty()) {
				next.push_back(k);
			}
		}
		if (next.size() == pending.size()) {
			break;
		}
		pending = std::move(next);
	}
	for (size_t k : pending) {
		errors->emplace_back(items[k].second, why[k]);
	}
}

bool readCardFile(const std::string& path, std::string* bytes, std::string* error) {
	FIL fil;
	if (f_open(&fil, path.c_str(), FA_READ) != FR_OK) {
		*error = "preset not found on card image: " + path;
		return false;
	}
	bytes->clear();
	char buffer[4096];
	for (;;) {
		UINT got = 0;
		if (f_read(&fil, buffer, sizeof buffer, &got) != FR_OK) {
			f_close(&fil);
			*error = "reading " + path + " failed";
			return false;
		}
		if (got == 0) {
			break;
		}
		bytes->append(buffer, got);
	}
	f_close(&fil);
	return true;
}

// Writes the preset's bytes into the overlay at _ENGINE/OPEN.XML, in place (the same clusters each time while the
// file doesn't grow), so loading it never shares an instrument with a binding of the same path (spec-v2 §5.1).
bool writeOpenFile(const std::string& bytes, std::string* error) {
	const FRESULT mk = f_mkdir("_ENGINE");
	if (mk != FR_OK && mk != FR_EXIST) {
		*error = "cannot make _ENGINE/ in the overlay (FatFS " + std::to_string(static_cast<int>(mk)) + ")";
		return false;
	}
	FIL fil;
	FRESULT fr = f_open(&fil, kOpenPath, FA_WRITE | FA_OPEN_ALWAYS);
	if (fr != FR_OK) {
		*error = std::string("cannot open ") + kOpenPath + " for writing (FatFS " + std::to_string(static_cast<int>(fr))
		         + ")";
		return false;
	}
	UINT written = 0;
	fr = f_write(&fil, bytes.data(), static_cast<UINT>(bytes.size()), &written);
	if (fr == FR_OK && written == bytes.size()) {
		fr = f_truncate(&fil);
	}
	const FRESULT closed = f_close(&fil);
	if (fr != FR_OK || written != bytes.size() || closed != FR_OK) {
		*error = std::string("writing ") + kOpenPath + " failed";
		return false;
	}
	return true;
}

// Whether a preset file's root element is <sound> (a Synth) or <kit>: the first of the two tags in the file (a Kit
// holds <sound> rows inside <kit>; <firmwareVersion> and comments may come first). Neither: not a preset.
enum class PresetRoot : uint8_t { None, Synth, Kit };
bool isSynthPreset(std::string_view xml);
PresetRoot presetRoot(std::string_view xml) {
	if (isSynthPreset(xml)) {
		return PresetRoot::Synth;
	}
	const size_t kitAt = xml.find("<kit");
	if (kitAt == std::string_view::npos) {
		return PresetRoot::None;
	}
	const size_t end = kitAt + 4;
	const unsigned char next = end < xml.size() ? static_cast<unsigned char>(xml[end]) : '\0';
	return next == '>' || std::isspace(next) != 0 ? PresetRoot::Kit : PresetRoot::None;
}

bool isSynthPreset(std::string_view xml) {
	auto first = [&](std::string_view tag) {
		for (size_t at = xml.find(tag); at != std::string_view::npos; at = xml.find(tag, at + 1)) {
			const size_t end = at + tag.size();
			const unsigned char next = end < xml.size() ? static_cast<unsigned char>(xml[end]) : '\0';
			if (next == '>' || next == '/' || std::isspace(next) != 0) {
				return at;
			}
		}
		return std::string_view::npos;
	};
	const size_t sound = first("<sound");
	return sound != std::string_view::npos && sound < first("<kit");
}

std::string normalisePath(std::string_view path) {
	while (!path.empty() && path.front() == '/') {
		path.remove_prefix(1);
	}
	return std::string(path);
}

// osc 1's sample file: a SampleHolder's path (empty for none, and for an oscillator that isn't a sample).
std::string samplePathOf(Sound* sound) {
	Source& source = sound->sources[0];
	if (source.oscType != OscType::SAMPLE || source.ranges.getNumElements() == 0) {
		return {};
	}
	AudioFileHolder* holder = source.ranges.getElement(0)->getAudioFileHolder();
	return holder != nullptr ? std::string(holder->filePath.get()) : std::string();
}

// A Kit's drums, in file order (spec-v2 §13.1).
std::vector<DrumInfo> drumsNow() {
	std::vector<DrumInfo> out;
	for (int32_t i = 0; i < drumCount(); ++i) {
		Drum* d = drumRow(i)->drum;
		DrumInfo info;
		if (d == nullptr) {
			out.push_back(info);
			continue;
		}
		info.name = d->drumName;
		info.kind = d->type == DrumType::SOUND ? "sound" : d->type == DrumType::MIDI ? "midi" : "gate";
		if (d->type == DrumType::SOUND) {
			info.samplePath = samplePathOf(static_cast<SoundDrum*>(d));
		}
		out.push_back(std::move(info));
	}
	return out;
}

SoundState stateNow(bool withWarnings) {
	SoundState s;
	s.ok = true;
	s.name = gEditor.name;
	s.sourcePath = gEditor.sourcePath;
	s.kind = isKit() ? "kit" : "synth";
	Snapshot snap = snapshotAll();
	s.values = std::move(snap.values);
	s.cables = std::move(snap.cables);
	s.hidden = std::move(snap.hidden);
	s.options = std::move(snap.options);
	if (withWarnings) {
		for (int32_t t : targets()) {
			if (t == kTargetKitFx) {
				continue;
			}
			const TargetScope scope(t);
			for (std::string& w : readCables().nameless) {
				s.warnings.push_back(t >= 0 ? "drum " + std::to_string(t) + ": " + w : w);
			}
		}
	}
	if (isKit()) {
		s.drums = drumsNow();
	}
	return s;
}

// Whether a ramp's cable is still there (a Setting may unpatch it another way: its ramp goes with it).
bool rampAlive(const Ramp& r) {
	const TargetScope target(r.target);
	return r.route != Route::Cable || cableIndex(r.destination, r.source) >= 0;
}

// Every running ramp jumps to its target (the overlay writer: the file holds what the replies said).
void finishRamps() {
	for (Ramp& r : gEditor.ramps) {
		if (!rampAlive(r)) {
			continue; // gone another way: its ramp goes with it
		}
		applyRampStep(r, kRampSteps);
	}
	gEditor.ramps.clear();
}

// A Setting's name resolved on the open sound (E52): its target and its row (nullptr: no such Setting there). A
// Kit's drum Settings are `soundSources.<i>.<name>` (i the drum's place, written as a plain number), the rest Kit
// FX's.
struct Resolved {
	int32_t target = kTargetSynth;
	const SettingEntry* e = nullptr;
};

const SettingEntry* rowNamed(std::string_view name, int32_t target) {
	const TargetScope scope(target);
	for (size_t i = 0; i < kNumSettings; ++i) {
		if (name == kSettings[i].name && inScope(i)) {
			return &kSettings[i];
		}
	}
	return nullptr;
}

constexpr std::string_view kDrumPrefix = "soundSources.";

// `soundSources.<i>.<rest>` for a sound drum i: i and rest; -1 otherwise.
int32_t drumOf(std::string_view name, std::string_view* rest) {
	if (!name.starts_with(kDrumPrefix)) {
		return -1;
	}
	const std::string_view tail = name.substr(kDrumPrefix.size());
	int32_t i = -1;
	const auto [p, ec] = std::from_chars(tail.data(), tail.data() + tail.size(), i);
	const size_t digits = static_cast<size_t>(p - tail.data());
	if (ec != std::errc{} || digits == 0 || digits >= tail.size() || tail[digits] != '.'
	    || std::to_string(i) != tail.substr(0, digits) || !isSoundDrum(i)) {
		return -2;
	}
	*rest = tail.substr(digits + 1);
	return i;
}

Resolved resolve(std::string_view name) {
	if (!isKit()) {
		return {kTargetSynth, rowNamed(name, kTargetSynth)};
	}
	std::string_view rest;
	const int32_t i = drumOf(name, &rest);
	if (i >= 0) {
		return {i, rowNamed(rest, i)};
	}
	return {kTargetKitFx, i == -1 ? rowNamed(name, kTargetKitFx) : nullptr};
}

// A cable's target, its destination stripped of the drum's prefix. False for a Kit's cable with no drum.
bool resolveCable(CableValue* cable, int32_t* target) {
	if (!isKit()) {
		*target = kTargetSynth;
		return true;
	}
	std::string_view rest;
	const int32_t i = drumOf(cable->cable.destination, &rest);
	if (i < 0) {
		return false;
	}
	*target = i;
	cable->cable.destination = std::string(rest);
	return true;
}

using Item = std::pair<const SettingValue*, const SettingEntry*>;

// Applies `items` in their order, against what the menu shows (`shown`): one the menu hides is refused unless it's
// already at the value. An oscillator's markers (E53) apply together, at the first of them: they keep their order
// only as a whole (an undo may move the start past the old end).
void applyInOrder(const std::vector<Item>& items, const std::vector<bool>& shown, bool drag,
                  std::vector<std::pair<const SettingValue*, std::string>>* errors) {
	std::vector<const SettingValue*> markersDone;
	for (const auto& [sv, e] : items) {
		if (std::find(markersDone.begin(), markersDone.end(), sv) != markersDone.end()) {
			continue;
		}
		std::string why;
		EditValue now;
		if (e != nullptr && !e->readOnly && !shown[indexOf(*e)] && offeredHere(indexOf(*e))) {
			if (!settingValue(*e, &now) || now != sv->value) {
				why = hiddenError(indexOf(*e));
			}
		}
		else if (e != nullptr && e->route == Route::LoopPoint && !e->readOnly) {
			const int32_t osc = edit::menuSetting(indexOf(*e)).source;
			std::array<std::optional<int64_t>, 4> markers;
			std::vector<const SettingValue*> group;
			for (const auto& [sv2, e2] : items) {
				if (e2 == nullptr || e2->route != Route::LoopPoint || e2->readOnly
				    || edit::menuSetting(indexOf(*e2)).source != osc || !shown[indexOf(*e2)]) {
					continue;
				}
				markersDone.push_back(sv2);
				if (sv2->value.isText) {
					errors->emplace_back(sv2, "wrong value type: a number");
					continue;
				}
				markers[static_cast<size_t>(edit::markerOf(e2->name))] = sv2->value.number;
				group.push_back(sv2);
			}
			const std::string groupWhy =
			    group.empty() ? std::string() : edit::markersApply(menuTarget(), indexOf(*e), markers);
			if (!groupWhy.empty()) {
				for (const SettingValue* g : group) {
					errors->emplace_back(g, groupWhy);
				}
			}
			continue;
		}
		else {
			why = applySetting(e, *sv, drag);
		}
		if (!why.empty()) {
			errors->emplace_back(sv, std::move(why));
		}
	}
}

// The oscillators (as name prefixes, `osc1.`) the first pass takes out of Sample (E53): its type set to another, its
// file emptied, or the synth mode set to FM.
std::vector<std::string> oscillatorsLeavingSample(
    const std::vector<std::pair<const SettingEntry*, const SettingValue*>>& first) {
	std::vector<std::string> out;
	auto now = [](const char* name) {
		const SettingEntry* e = rowNamed(name, gTarget);
		EditValue v;
		return e != nullptr && settingValue(*e, &v) && v.isText ? v.text : std::string();
	};
	for (const auto& [e, sv] : first) {
		const std::string_view name = e->name;
		const std::string want = sv->value.isText ? sv->value.text : std::string();
		for (const char* osc : {"osc1.", "osc2."}) {
			const std::string type = std::string(osc) + "type";
			const std::string file = std::string(osc) + "fileName";
			const bool sample = now(type.c_str()) == "sample";
			if ((name == type && sample && want != "sample")
			    || (name == file && sample && want.empty() && !now(file.c_str()).empty())
			    || (name == "mode" && sample && want == "fm" && now("mode") != "fm")) {
				out.emplace_back(osc);
			}
		}
	}
	return out;
}

// E53 (spec-v2 §13.2): a file loaded into an oscillator resets what the sample browser sets (loadAsSample):
// the oscillator's repeat mode, transpose and cents, markers and volume, and a drum's name and sidechain send. The
// reply of an edit that changes the file, either way, carries each of those Settings, changed or not, so that the
// undo built from it (every old value, the file in the first pass and the rest after) puts them back once it has
// loaded the old file again; and so its redo, for an edit that loads one. `changes` comes back in the
// reading's (catalogue) order.
void addLoadResets(const Snapshot& before, const Snapshot& after, std::vector<SettingChange>* changes) {
	const std::string pre = prefix();
	std::vector<std::string> keep;
	for (const SettingChange& c : *changes) {
		for (const char* osc : {"osc1.", "osc2."}) {
			// Either way: an edit that loads a file, or one whose undo does (an emptied file, a type or mode that
			// takes the sample away, all of which change the file's reading).
			if (c.name == pre + osc + "fileName") {
				for (const char* tail : {"loopMode", "transpose", "cents", "zone.startSamplePos", "zone.startLoopPos",
				                         "zone.endLoopPos", "zone.endSamplePos"}) {
					keep.push_back(pre + osc + tail);
				}
				keep.push_back(pre + (osc[3] == '1' ? "defaultParams.oscAVolume" : "defaultParams.oscBVolume"));
				if (gTarget >= 0) {
					keep.push_back(pre + "name");
					keep.push_back(pre + "sideChainSend");
				}
			}
		}
	}
	if (keep.empty()) {
		return;
	}
	std::vector<SettingChange> out;
	for (const SettingValue& a : after.values) {
		const auto changed =
		    std::find_if(changes->begin(), changes->end(), [&](const SettingChange& c) { return c.name == a.name; });
		if (changed != changes->end()) {
			out.push_back(std::move(*changed));
			continue;
		}
		if (std::find(keep.begin(), keep.end(), a.name) == keep.end()) {
			continue;
		}
		const auto b = std::find_if(before.values.begin(), before.values.end(),
		                            [&](const SettingValue& v) { return v.name == a.name; });
		if (b != before.values.end()) {
			out.push_back({a.name, b->value, a.value});
		}
	}
	*changes = std::move(out);
}

// One target's part of an edit (spec-v2 §5.4), as an Edit of a Synth runs whole: the first pass, the rest in the
// edit's order, then the cables; its changes and options join `result`. Its hidden list replaces the target's in
// gEditor.kitHidden for a Kit.
void editTarget(const std::vector<std::pair<const SettingValue*, const SettingEntry*>>& settings,
                const std::vector<std::pair<const CableValue*, CableValue>>& cables, bool drag, EditResult* result,
                std::vector<std::pair<const SettingValue*, std::string>>* errors,
                std::vector<std::pair<const CableValue*, std::string>>* cableErrors) {
	const Snapshot before = snapshot();

	// Which Settings go first, and whether one of them kills voices on its way.
	std::vector<std::pair<const SettingEntry*, const SettingValue*>> first;
	bool cuts = false;
	for (const auto& [sv, e] : settings) {
		if (e == nullptr || (e->route != Route::Menu && e->route != Route::SampleFile) || e->readOnly) {
			continue;
		}
		const edit::MenuSettingInfo& info = edit::menuSetting(indexOf(*e));
		EditValue now;
		if (info.cutsVoices && settingValue(*e, &now) && now != sv->value) {
			cuts = true;
		}
		if (info.changesShown && offeredHere(indexOf(*e))) {
			first.emplace_back(e, sv);
		}
	}
	if (cuts && releaseVoicesFirst()) {
		result->voicesReleased = true;
	}
	auto isFirst = [&](const SettingValue* sv) {
		return std::any_of(first.begin(), first.end(), [&](const auto& f) { return f.second == sv; });
	};

	// E53: an oscillator the first pass takes out of Sample (its type, its file emptied, FM) hides its sample
	// Settings, which an undo of a sample's assignment also puts back: those of its Settings the menu shows now go
	// first. One that fails here (a marker that only holds once the sample has gone) is tried again in its turn.
	std::vector<Item> early;
	const std::vector<bool> shownNow = edit::menuRelevance(menuTarget());
	const std::vector<std::string> leaving = oscillatorsLeavingSample(first);
	for (const auto& [sv, e] : settings) {
		if (e != nullptr && !e->readOnly && !isFirst(sv) && shownNow[indexOf(*e)]
		    && std::any_of(leaving.begin(), leaving.end(),
		                   [&](const std::string& osc) { return std::string_view(e->name).starts_with(osc); })) {
			early.emplace_back(sv, e);
		}
	}
	std::vector<std::pair<const SettingValue*, std::string>> earlyErrors;
	applyInOrder(early, shownNow, drag, &earlyErrors);

	firstPass(first, errors);

	// The other Settings in the order given (applyInOrder).
	std::vector<Item> rest;
	for (const auto& [sv, e] : settings) {
		const bool doneBefore =
		    std::any_of(early.begin(), early.end(), [&](const Item& b) { return b.first == sv; })
		    && std::none_of(earlyErrors.begin(), earlyErrors.end(), [&](const auto& b) { return b.first == sv; });
		if ((e == nullptr || !isFirst(sv)) && !doneBefore) {
			rest.emplace_back(sv, e);
		}
	}
	applyInOrder(rest, edit::menuRelevance(menuTarget()), drag, errors);
	for (const auto& [cv, local] : cables) {
		std::string why = applyCable(local, drag);
		if (!why.empty()) {
			cableErrors->emplace_back(cv, std::move(why));
		}
	}
	const Snapshot after = snapshot();
	EditResult part;
	diff(before, after, &part);
	addLoadResets(before, after, &part.changes);
	std::move(part.changes.begin(), part.changes.end(), std::back_inserter(result->changes));
	std::move(part.cableChanges.begin(), part.cableChanges.end(), std::back_inserter(result->cableChanges));
	std::move(part.options.begin(), part.options.end(), std::back_inserter(result->options));
	if (part.hiddenChanged) {
		result->hiddenChanged = true;
		result->hidden = part.hidden;
		if (isKit()) {
			const std::vector<int32_t> all = targets();
			const auto at = std::find(all.begin(), all.end(), gTarget);
			if (at != all.end() && static_cast<size_t>(at - all.begin()) < gEditor.kitHidden.size()) {
				gEditor.kitHidden[static_cast<size_t>(at - all.begin())] = part.hidden;
			}
		}
	}
}

// Loads a Synth's or Kit's bytes as the Editor sound, through the overlay's _ENGINE/OPEN.XML (spec-v2 §5.1). A file
// that is neither is refused before anything is loaded, so the open sound stays; so does one that fails to load.
bool openBytes(Engine& engine, const std::string& bytes, std::string* error) {
	const PresetRoot root = presetRoot(bytes);
	if (root == PresetRoot::None) {
		*error = "the editor opens Synths and Kits only";
		return false;
	}
	return writeOpenFile(bytes, error) && detail::loadEditorInstrument(engine, kOpenPath, root == PresetRoot::Kit, error);
}

} // namespace

namespace detail {

void forgetEditorSound() {
	gEditor = EditorSound{};
	detail::restoreSongReverb();
}

void serviceEditor() {
	if (gEditor.ramps.empty() || setupBusy() || detail::editorInstrument() == nullptr) {
		return;
	}
	const double now = plat::virtualSeconds();
	for (size_t i = 0; i < gEditor.ramps.size();) {
		Ramp& r = gEditor.ramps[i];
		// The cable may have gone another way (a Setting that unpatches it): its ramp goes with it.
		if (!rampAlive(r)) {
			gEditor.ramps.erase(gEditor.ramps.begin() + static_cast<std::ptrdiff_t>(i));
			continue;
		}
		const auto due = static_cast<int32_t>((now - r.startedAt) / kRampStepSeconds) + 1;
		const int32_t k = std::min(due, kRampSteps);
		if (k > r.stepsDone) {
			applyRampStep(r, k);
		}
		if (r.stepsDone >= kRampSteps) {
			gEditor.ramps.erase(gEditor.ramps.begin() + static_cast<std::ptrdiff_t>(i));
			continue;
		}
		++i;
	}
}

} // namespace detail

namespace {

constexpr const char* kPreviousPath = "_ENGINE/PREV.XML"; // the open sound, kept while a new Kit is made (E53)

// OpenSound{kit_from_sample} (E53, spec-v2 §13.3): the firmware's new Kit, the firmware's new drum in it (EditKit's
// add_drum, selected as the Deluge selects the drum it makes), and the sample assigned to it as an `osc1.fileName`
// edit assigns one, which names the drum after the file. The Kit is unsaved, named `request.name`. When any step
// fails, the sound open before comes back.
SoundState openKitFromSample(Engine& engine, const OpenSoundRequest& request) {
	SoundState result;
	const std::string path = normalisePath(request.kitFromSample);
	FILINFO info;
	if (path.empty() || f_stat(path.c_str(), &info) != FR_OK || (info.fattrib & AM_DIR) != 0) {
		result.error = "no such sample on the card: " + request.kitFromSample;
		return result;
	}
	const bool hadSound = gEditor.open && detail::editorInstrument() != nullptr;
	std::string previous;
	if (hadSound && !engine.writeSound(kPreviousPath, &previous, &result.error)) {
		return result;
	}
	EditorSound kept = gEditor;
	kept.ramps.clear(); // they ended with the write
	{
		detail::SetupBusy busy;
		if (!detail::loadBlankEditorInstrument(engine, &result.error, true)) {
			return result; // nothing loaded: the open sound stays
		}
	}
	gEditor = EditorSound{};
	gEditor.open = true;
	gEditor.name = request.name;

	EditKitRequest add;
	add.op = EditKitRequest::Op::AddDrum;
	add.after = -1;
	add.selected = true;
	const KitChangeResult added = engine.editKit(add);
	std::string why = added.ok ? std::string() : added.error;
	if (why.empty()) {
		EditRequest assign;
		assign.settings.push_back({"soundSources.0.osc1.fileName", EditValue::ofText(path)});
		const EditResult r = engine.edit(assign);
		why = !r.ok ? r.error : !r.errors.empty() ? r.errors.front().message : std::string();
	}
	if (!why.empty()) {
		std::string error;
		if (hadSound) {
			detail::SetupBusy busy;
			if (openBytes(engine, previous, &error)) {
				gEditor = kept;
			}
		}
		else {
			engine.closeSound(&error);
		}
		result.error = "the new Kit couldn't play " + path + ": " + why;
		return result;
	}
	detail::restoreSongReverb(); // the old sound closed (spec-v2 §15)
	gEditor.name = request.name;
	return stateNow(true);
}

} // namespace

SoundState Engine::openSound(const OpenSoundRequest& request) {
	SoundState result;
	if (!isBooted()) {
		result.error = "engine is not booted";
		return result;
	}
	if (detail::setupBusy()) {
		result.error = "busy: a Setup change or audition is running";
		return result;
	}
	if (sdRoutineLock) {
		result.error = "busy: the card routine is running";
		return result;
	}
	if (!request.kitFromSample.empty()) {
		return openKitFromSample(*this, request);
	}
	detail::SetupBusy busy;
	std::string bytes = request.xml;
	if (bytes.empty()) {
		const std::string path = normalisePath(request.path);
		if (path.empty()) {
			result.error = "open needs a card path or the preset's XML";
			return result;
		}
		if (!readCardFile(path, &bytes, &result.error)) {
			return result;
		}
	}
	if (!openBytes(*this, bytes, &result.error)) {
		return result;
	}
	detail::restoreSongReverb(); // the old sound closed (spec-v2 §15)
	gEditor = EditorSound{};
	gEditor.open = true;
	gEditor.name = request.name;
	gEditor.sourcePath = request.sourcePath;
	return stateNow(true);
}

SoundState Engine::openBlankSynth(const std::string& name) {
	SoundState result;
	if (!isBooted()) {
		result.error = "engine is not booted";
		return result;
	}
	if (detail::setupBusy()) {
		result.error = "busy: a Setup change or audition is running";
		return result;
	}
	if (sdRoutineLock) {
		result.error = "busy: the card routine is running";
		return result;
	}
	detail::SetupBusy busy;
	if (!detail::loadBlankEditorInstrument(*this, &result.error)) {
		return result;
	}
	detail::restoreSongReverb(); // the old sound closed (spec-v2 §15)
	gEditor = EditorSound{};
	gEditor.open = true;
	gEditor.name = name;
	return stateNow(true);
}

namespace {

// The Deluge's own new drum, written by its writer, for add_drum with no XML (E52). A small host copy (spec-v2 §2) of
// the drum steps of InstrumentClipView::enterDrumCreator (gui/views/instrument_clip_view.cpp, firmware fc5aa8f67; the
// text-hash guard engine/edit/new_drum_hashes.json covers it): the name "U" made unique in the Kit, a SoundDrum on a
// ParamManager with patching and Sound::initParams, setupAsSample, the name. The UI's parts (backing up the
// ParamManager for a NoteRow, setSelectedDrum(newDrum), the browser it opens) aren't the drum's and are skipped: the
// new drum isn't selected (add_drum{selected} selects one), and it is written with SoundDrum::writeToFile (the Kit
// writer's own call for each drum) and freed, and the Kit reads it back with the rest.
bool newDrumXml(std::string* xml, std::string* error) {
	String soundName;
	soundName.set("U");
	if (kit()->makeDrumNameUnique(&soundName, 1) != Error::NONE) {
		*error = "no name for the new drum";
		return false;
	}
	void* memory = GeneralMemoryAllocator::get().allocMaxSpeed(sizeof(SoundDrum));
	if (memory == nullptr) {
		*error = "out of memory for the new drum";
		return false;
	}
	ParamManagerForTimeline paramManager;
	if (paramManager.setupWithPatching() != Error::NONE) {
		delugeDealloc(memory);
		*error = "out of memory for the new drum's params";
		return false;
	}
	Sound::initParams(&paramManager);
	auto* drum = new (memory) SoundDrum();
	drum->setupAsSample(&paramManager);
	drum->drumName = soundName.get();
	drum->nameIsDiscardable = true;

	bool ok = StorageManager::createXMLFile(kNewDrumPath, smSerializer, true, false) == Error::NONE;
	if (ok) {
		drum->writeToFile(GetSerializer(), false, &paramManager);
		ok = GetSerializer().closeFileAfterWriting() == Error::NONE;
	}
	drum->~SoundDrum();
	delugeDealloc(memory);
	if (!ok) {
		*error = std::string("writing the new drum to ") + kNewDrumPath + " failed";
		return false;
	}
	std::string bytes;
	return readCardFile(kNewDrumPath, &bytes, error) && edit::drumElement(bytes, xml, error);
}

} // namespace

KitChangeResult Engine::editKit(const EditKitRequest& request) {
	KitChangeResult result;
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		result.error = kNoSoundOpen;
		return result;
	}
	if (!isKit()) {
		result.error = "the open sound isn't a Kit";
		return result;
	}
	if (detail::setupBusy()) {
		result.error = "busy: a Setup change or audition is running";
		return result;
	}
	if (sdRoutineLock) {
		result.error = "busy: the card routine is running";
		return result;
	}
	std::string written;
	if (!writeSound(kKitEditPath, &written, &result.error)) {
		return result;
	}
	edit::KitXml kitXml;
	if (!edit::splitKitXml(written, &kitXml, &result.error)) {
		return result;
	}
	std::vector<std::string>& drums = kitXml.drums;
	const auto n = static_cast<int32_t>(drums.size());
	// The selected drum's index moves with its drum (the writer writes it after the list; kit_xml.h). Nothing is
	// remembered here: a remove says whether its drum was the selected one, and its undo's add passes that back.
	int32_t selected = edit::selectedDrumIndex(kitXml.tail);
	auto inRange = [n](int32_t i) { return i >= 0 && i < n; };
	switch (request.op) {
	case EditKitRequest::Op::AddDrum: {
		if (request.after < -1 || request.after >= n) {
			result.error = "index out of range: after is -1 (first) to " + std::to_string(n - 1);
			return result;
		}
		std::string element;
		const bool made = request.hasXml ? edit::drumElement(request.xml, &element, &result.error)
		                                 : newDrumXml(&element, &result.error);
		if (!made) {
			return result;
		}
		const int32_t at = request.after + 1;
		selected = request.selected ? at : edit::selectionAfterAdd(selected, at);
		drums.insert(drums.begin() + at, std::move(element));
		break;
	}
	case EditKitRequest::Op::RemoveDrum:
		if (!inRange(request.index)) {
			result.error = "index out of range: the Kit has " + std::to_string(n) + " drums";
			return result;
		}
		if (n == 1) {
			result.error = "a Kit keeps at least one drum";
			return result;
		}
		result.removedXml.push_back(drums[request.index]);
		result.removedSelected.push_back(selected == request.index);
		selected = edit::selectionAfterRemove(selected, request.index);
		drums.erase(drums.begin() + request.index);
		break;
	case EditKitRequest::Op::MoveDrum: {
		if (!inRange(request.from) || !inRange(request.to)) {
			result.error = "index out of range: the Kit has " + std::to_string(n) + " drums";
			return result;
		}
		std::string moving = std::move(drums[request.from]);
		drums.erase(drums.begin() + request.from);
		drums.insert(drums.begin() + request.to, std::move(moving));
		selected = edit::selectionAfterMove(selected, request.from, request.to);
		break;
	}
	case EditKitRequest::Op::SetDrums: {
		// Every drum replaced (E58: a slice's undo). The selection is the request's, never the Kit's before: the
		// undo passes back the removed_selected it got, so the Kit comes back byte for byte.
		if (request.drums.empty()) {
			result.error = "set_drums needs at least one drum";
			return result;
		}
		const auto count = static_cast<int32_t>(request.drums.size());
		if (request.drumsSelected < -1 || request.drumsSelected >= count) {
			result.error = "index out of range: selected is -1 (none) to " + std::to_string(count - 1);
			return result;
		}
		std::vector<std::string> elements(request.drums.size());
		for (size_t i = 0; i < request.drums.size(); ++i) {
			if (!edit::drumElement(request.drums[i], &elements[i], &result.error)) {
				result.error = "drum " + std::to_string(i) + ": " + result.error;
				return result;
			}
		}
		for (int32_t i = 0; i < n; ++i) {
			result.removedXml.push_back(drums[i]);
			result.removedSelected.push_back(selected == i);
		}
		drums = std::move(elements);
		selected = request.drumsSelected;
		break;
	}
	}
	kitXml.tail = edit::withSelectedDrumIndex(kitXml.tail, selected);
	detail::SetupBusy busy;
	if (!openBytes(*this, edit::joinKitXml(kitXml), &result.error)) {
		result.removedXml.clear();
		result.removedSelected.clear();
		return result;
	}
	const std::string name = gEditor.name;
	const std::string sourcePath = gEditor.sourcePath;
	gEditor = EditorSound{};
	gEditor.open = true;
	gEditor.name = name;
	gEditor.sourcePath = sourcePath;
	result.ok = true;
	result.state = stateNow(false);
	return result;
}

namespace {

constexpr int32_t kMinSlices = 2;   // Slicer::selectEncoderAction's range (region mode)
constexpr int32_t kMaxSlices = 256;
constexpr int32_t kMaxManualSlices = MAX_MANUAL_SLICES;
constexpr int32_t kMaxSliceTranspose = 24; // Slicer::verticalEncoderAction's clamp

// The menu list's index of the Setting named `name`, or the list's size.
size_t settingIndexOf(std::string_view name) {
	for (size_t i = 0; i < edit::menuSettingCount(); ++i) {
		if (name == edit::menuSetting(i).name) {
			return i;
		}
	}
	return edit::menuSettingCount();
}

// The request's rules (spec-v2 §13.6) that need no file: the mode, the count, the number of points and their order.
std::string sliceRequestError(const SliceRequest& request) {
	const bool region = request.count != 0;
	if (region == !request.points.empty()) {
		return "a SliceSample names a count or points, not both";
	}
	if (region && (request.count < kMinSlices || request.count > kMaxSlices)) {
		return "count is 2 to 256 slices";
	}
	if (request.points.size() > static_cast<size_t>(kMaxManualSlices)) {
		return "at most " + std::to_string(kMaxManualSlices) + " points";
	}
	for (size_t i = 0; i < request.points.size(); ++i) {
		if (request.points[i].start < 0) {
			return "point " + std::to_string(i) + " starts before the file";
		}
		if (i > 0 && request.points[i].start <= request.points[i - 1].start) {
			return "point " + std::to_string(i)
			       + (request.points[i].start == request.points[i - 1].start ? " is the same as the one before"
			                                                                : " is before the one before: points go in order");
		}
	}
	return {};
}

} // namespace

KitChangeResult Engine::sliceSample(const SliceRequest& request) {
	KitChangeResult result;
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		result.error = kNoSoundOpen;
		return result;
	}
	if (!isKit()) {
		result.error = "the open sound isn't a Kit";
		return result;
	}
	if (detail::setupBusy()) {
		result.error = "busy: a Setup change or audition is running";
		return result;
	}
	if (sdRoutineLock) {
		result.error = "busy: the card routine is running";
		return result;
	}
	// The firmware's rule (SampleBrowser::canImportWholeKit): a Kit with one drum, a sound drum.
	if (drumCount() != 1) {
		result.error = "the slicer takes a Kit with one drum: this one has " + std::to_string(drumCount());
		return result;
	}
	if (!isSoundDrum(0)) {
		result.error = "the slicer takes a sound drum: this Kit's drum is a MIDI or gate drum";
		return result;
	}
	result.error = sliceRequestError(request);
	if (!result.error.empty()) {
		return result;
	}
	auto* drum = static_cast<SoundDrum*>(drumRow(0)->drum);
	if (drum->getSynthMode() != SynthMode::SUBTRACTIVE) {
		result.error = "the drum's oscillator 1 can't take a sample in FM or ring mod";
		return result;
	}
	Source& source = drum->sources[0];
	if (source.ranges.getNumElements() > 1) { // any type: a Wavetable's ranges survive a type change
		result.error = edit::multisampleError(source); // spec-v2 §13.2
		return result;
	}
	const std::string path = normalisePath(request.path);
	FILINFO info;
	if (path.empty() || f_stat(path.c_str(), &info) != FR_OK || (info.fattrib & AM_DIR) != 0) {
		result.error = "no such sample on the card: " + request.path;
		return result;
	}
	// The file loads before anything changes (as an osc1.fileName edit loads it, edit/sample_route.cpp), so a file
	// that won't, or points past its end, change nothing. The reason held keeps it in memory for the slicer's load.
	String filePath;
	Error error = filePath.set(path.c_str());
	AudioFile* loaded = error == Error::NONE ? audioFileManager.getAudioFileFromFilename(filePath, true, &error, nullptr,
	                                                                                    AudioFileType::SAMPLE)
	                                         : nullptr;
	if (loaded == nullptr) {
		result.error = "the file didn't load as a sample (firmware error "
		               + std::to_string(static_cast<int>(error == Error::NONE ? Error::FILE_UNSUPPORTED : error)) + ")";
		return result;
	}
	loaded->addReason();
	struct Release {
		AudioFile* file;
		~Release() { file->removeReason("E58"); }
	} release{loaded};
	const uint64_t length = static_cast<Sample*>(loaded)->lengthInSamples;
	// A host rule, as the points' rules keep manual slices non-empty: more slices than frames would give empty ones,
	// whose end 0 reads back as the whole file.
	if (static_cast<uint64_t>(request.count) > length) {
		result.error = "count is more slices than the file has frames (" + std::to_string(length) + ")";
		return result;
	}
	for (size_t i = 0; i < request.points.size(); ++i) {
		if (static_cast<uint64_t>(request.points[i].start) >= length) {
			result.error = "point " + std::to_string(i) + " starts at or past the file's end (" + std::to_string(length)
			               + " frames)";
			return result;
		}
	}

	std::string written;
	if (!writeSound(kKitEditPath, &written, &result.error)) {
		return result;
	}
	edit::KitXml kitXml;
	if (!edit::splitKitXml(written, &kitXml, &result.error)) {
		return result;
	}
	if (kitXml.drums.size() != 1) {
		result.error = "the slicer takes a Kit with one drum";
		return result;
	}
	std::vector<SlicePoint> points = request.points;
	for (SlicePoint& p : points) {
		p.transpose = std::clamp(p.transpose, -kMaxSliceTranspose, kMaxSliceTranspose);
	}
	const auto numClips = request.count != 0 ? request.count : static_cast<int32_t>(points.size());
	std::string why;
	{
		TargetScope target(0);
		why = edit::sliceIntoKit(menuTarget(), settingIndexOf("osc1.fileName"), path, numClips,
		                         points.empty() ? nullptr : &points);
	}
	if (!why.empty()) {
		// The slicer may have changed the Kit before it stopped: the Kit as written before comes back.
		detail::SetupBusy busy;
		std::string reopenError;
		if (!openBytes(*this, written, &reopenError)) {
			why += "; reopening the Kit as it was failed: " + reopenError;
		}
		result.error = why;
		return result;
	}
	result.removedXml.push_back(kitXml.drums[0]);
	result.removedSelected.push_back(edit::selectedDrumIndex(kitXml.tail) == 0);
	const std::string name = gEditor.name;
	const std::string sourcePath = gEditor.sourcePath;
	gEditor = EditorSound{};
	gEditor.open = true;
	gEditor.name = name;
	gEditor.sourcePath = sourcePath;
	result.ok = true;
	result.state = stateNow(false);
	return result;
}

bool Engine::closeSound(std::string* error) {
	auto refuse = [error](const char* why) {
		if (error != nullptr) {
			*error = why;
		}
		return false;
	};
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		return refuse(kNoSoundOpen);
	}
	if (detail::setupBusy()) {
		return refuse("busy: a Setup change or audition is running");
	}
	detail::releaseEditorInstrument();
	detail::restoreSongReverb(); // spec-v2 §15; the bend ranges go with the clip
	gEditor = EditorSound{};
	return true;
}

EditResult Engine::edit(const EditRequest& request) {
	EditResult result;
	result.seq = request.seq;
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		result.error = kNoSoundOpen;
		return result;
	}
	if (detail::setupBusy()) {
		result.error = "busy: a Setup change or audition is running";
		return result;
	}
	if (!menuTableMatches()) {
		result.error = "the menu route's table doesn't match the catalogue's (a build mixing two catalogues)";
		return result;
	}
	result.ok = true;

	// Each Setting and cable to its target (E52: a Kit's drum or Kit FX, by name); the targets in the edit's order.
	std::vector<int32_t> order;
	std::vector<std::vector<std::pair<const SettingValue*, const SettingEntry*>>> settings;
	std::vector<std::vector<std::pair<const CableValue*, CableValue>>> cables;
	auto slot = [&](int32_t target) {
		const auto at = std::find(order.begin(), order.end(), target);
		if (at != order.end()) {
			return static_cast<size_t>(at - order.begin());
		}
		order.push_back(target);
		settings.emplace_back();
		cables.emplace_back();
		return order.size() - 1;
	};
	std::vector<std::pair<const SettingValue*, std::string>> errors;
	std::vector<std::pair<const CableValue*, std::string>> cableErrors;
	for (const SettingValue& sv : request.settings) {
		const Resolved r = resolve(sv.name);
		settings[slot(r.target)].emplace_back(&sv, r.e);
	}
	for (const CableValue& cv : request.cables) {
		CableValue local = cv;
		int32_t target = kTargetSynth;
		if (!resolveCable(&local, &target)) {
			cableErrors.emplace_back(&cv, "unknown cable: a Kit's cables are a drum's, named soundSources.<i>.<name>");
			continue;
		}
		cables[slot(target)].emplace_back(&cv, std::move(local));
	}

	bool hiddenChanged = false;
	for (size_t k = 0; k < order.size(); ++k) {
		const TargetScope target(order[k]);
		editTarget(settings[k], cables[k], request.drag, &result, &errors, &cableErrors);
		if (isKit() && result.hiddenChanged) {
			hiddenChanged = true;
		}
	}
	if (isKit()) {
		// The whole Kit's hidden list (spec-v2 §10.3), when an edit changed any target's.
		result.hiddenChanged = hiddenChanged;
		result.hidden.clear();
		if (hiddenChanged) {
			for (const std::vector<HiddenSetting>& h : gEditor.kitHidden) {
				result.hidden.insert(result.hidden.end(), h.begin(), h.end());
			}
		}
	}
	// The errors in the edit's order.
	for (const SettingValue& sv : request.settings) {
		for (auto& [which, why] : errors) {
			if (which == &sv) {
				result.errors.push_back({sv.name, std::move(why)});
			}
		}
	}
	for (const CableValue& cv : request.cables) {
		for (auto& [which, why] : cableErrors) {
			if (which == &cv) {
				result.errors.push_back({cableText(cv.cable), std::move(why)});
			}
		}
	}
	// The Song's reverb is the AudioEngine's now, not the Song's: it goes back when the sound closes (spec-v2 §15).
	if (std::any_of(result.changes.begin(), result.changes.end(),
	                [](const SettingChange& c) { return c.name.starts_with("song.reverb."); })) {
		detail::markSongReverbTried();
	}
	return result;
}

EditResult Engine::loadDx7Patch(const Dx7LoadRequest& request) {
	EditResult result;
	result.seq = request.seq;
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		result.error = kNoSoundOpen;
		return result;
	}
	if (detail::setupBusy()) {
		result.error = "busy: a Setup change or audition is running";
		return result;
	}
	int32_t target = kTargetSynth;
	if (isKit()) {
		if (request.drum < 0 || request.drum >= drumCount() || !isSoundDrum(request.drum)) {
			result.error = "wrong drum: a Kit's DX7 voice loads into one of its sound drums (soundSources.<i>)";
			return result;
		}
		target = request.drum;
	}
	const TargetScope scope(target);
	const SettingEntry* algorithm = rowNamed("osc1.dx7patch.algorithm", target);
	if (algorithm == nullptr) {
		result.error = "the catalogue has no DX7 voice";
		return result;
	}
	if (!edit::menuRelevance(menuTarget())[indexOf(*algorithm)]) {
		result.error = "oscillator 1 isn't DX7: set osc1.type to dx7 first";
		return result;
	}
	// The reader runs before anything changes, so a refused file leaves the sound (and its voices) as they were.
	std::vector<std::string> names;
	if (!dx7BankNames(request.bank, &names, &result.error)) {
		return result;
	}
	if (request.index < 0 || static_cast<size_t>(request.index) >= names.size()) {
		result.error = "wrong value: the file has " + std::to_string(names.size()) + " voice(s)";
		return result;
	}
	const Snapshot before = snapshot();
	result.voicesReleased = releaseVoicesFirst();
	const auto* bytes = reinterpret_cast<const std::byte*>(request.bank.data());
	result.error = edit::dx7LoadPatch(menuTarget(), indexOf(*algorithm), {bytes, request.bank.size()}, request.index);
	if (!result.error.empty()) {
		return result;
	}
	result.ok = true;
	const Snapshot after = snapshot();
	diff(before, after, &result);
	if (isKit()) {
		result.hiddenChanged = false; // a voice changes no Setting that shows or hides another
		result.hidden.clear();
	}
	return result;
}

bool Engine::dx7BankNames(std::string_view bank, std::vector<std::string>* names, std::string* error) {
	const auto* bytes = reinterpret_cast<const std::byte*>(bank.data());
	return edit::dx7BankNames({bytes, bank.size()}, names, error);
}

bool Engine::writeSound(std::string_view overlayPath, std::string* xml, std::string* error) {
	auto refuse = [error](std::string why) {
		if (error != nullptr) {
			*error = std::move(why);
		}
		return false;
	};
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		return refuse(kNoSoundOpen);
	}
	if (detail::setupBusy()) {
		return refuse("busy: a Setup change or audition is running");
	}
	if (sdRoutineLock) {
		return refuse("busy: the card routine is running");
	}
	const std::string path = normalisePath(overlayPath);
	if (path.empty()) {
		return refuse("the overlay writer needs a path");
	}
	finishRamps();
	detail::SetupBusy busy; // card I/O may yield to the scheduler: no other command starts meanwhile
	// SaveInstrumentPresetUI::performSave's writer calls (gui/ui/save/save_instrument_preset_ui.cpp, firmware
	// fc5aa8f67; the text-hash guard engine/edit/save_preset_hashes.json covers it), minus the UI
	// (docs/edit-findings.md §3). Output::writeToFile through Instrument* (Sound::writeToFile writes only the sound's
	// body); the arp settings come from the clip.
	Error made = StorageManager::createXMLFile(path.c_str(), smSerializer, true, false);
	if (made != Error::NONE) {
		return refuse("creating " + path + " in the overlay failed (error " + std::to_string(static_cast<int>(made))
		              + ")");
	}
	detail::editorInstrument()->writeToFile(clip(), currentSong);
	const Error closed = GetSerializer().closeFileAfterWriting(
	    path.c_str(), "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n", isKit() ? "\n</kit>\n" : "\n</sound>\n");
	if (closed != Error::NONE) {
		return refuse("writing " + path + " in the overlay failed (error " + std::to_string(static_cast<int>(closed))
		              + ")");
	}
	std::string why;
	if (!readCardFile(path, xml, &why)) {
		return refuse("reading back what was written: " + why);
	}
	return true;
}

bool Engine::nameSound(std::string_view name, std::string_view sourcePath, std::string* error) {
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		if (error != nullptr) {
			*error = kNoSoundOpen;
		}
		return false;
	}
	// SaveInstrumentPresetUI::performSave (firmware fc5aa8f67), after its writer: "Give the Instrument in memory its
	// new slot". A small host copy (spec-v2 §2): engine/edit/save_preset_hashes.json's guard covers it.
	const std::string path = normalisePath(sourcePath);
	const size_t slash = path.rfind('/');
	Instrument* instrument = detail::editorInstrument();
	const std::string stem(name);
	instrument->name.set(stem.c_str());
	instrument->dirPath.set(path.c_str(), slash == std::string::npos ? 0 : static_cast<int32_t>(slash));
	instrument->mightExistOnCard = true;
	gEditor.name = std::string(name);
	gEditor.sourcePath = std::string(sourcePath);
	return true;
}

bool Engine::writeCardFile(std::string_view cardPath, std::string_view bytes, std::string* error) {
	auto refuse = [error](std::string why) {
		if (error != nullptr) {
			*error = std::move(why);
		}
		return false;
	};
	if (!isBooted()) {
		return refuse("engine is not booted");
	}
	if (detail::setupBusy()) {
		return refuse("busy: a Setup change or audition is running");
	}
	if (sdRoutineLock) {
		return refuse("busy: the card routine is running");
	}
	const std::string path = normalisePath(cardPath);
	if (path.empty()) {
		return refuse("a card file needs a path");
	}
	detail::SetupBusy busy;
	for (size_t slash = path.find('/'); slash != std::string::npos; slash = path.find('/', slash + 1)) {
		const FRESULT made = f_mkdir(path.substr(0, slash).c_str());
		if (made != FR_OK && made != FR_EXIST) {
			return refuse("cannot make " + path.substr(0, slash) + " in the overlay (FatFS "
			              + std::to_string(static_cast<int>(made)) + ")");
		}
	}
	FIL fil;
	FRESULT fr = f_open(&fil, path.c_str(), FA_WRITE | FA_CREATE_ALWAYS);
	if (fr != FR_OK) {
		return refuse("cannot open " + path + " in the overlay for writing (FatFS " + std::to_string(static_cast<int>(fr))
		              + ")");
	}
	UINT written = 0;
	fr = f_write(&fil, bytes.data(), static_cast<UINT>(bytes.size()), &written);
	const FRESULT closed = f_close(&fil);
	if (fr != FR_OK || written != bytes.size() || closed != FR_OK) {
		return refuse("writing " + path + " in the overlay failed");
	}
	return true;
}

SoundState Engine::soundState() const {
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		SoundState s;
		s.error = kNoSoundOpen;
		return s;
	}
	return stateNow(false);
}

bool Engine::liveSettingValue(std::string_view name, EditValue* out) const {
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		return false;
	}
	const Resolved r = resolve(name);
	if (r.e == nullptr || (r.e->route != Route::Patched && r.e->route != Route::Unpatched)) {
		return false;
	}
	const TargetScope target(r.target);
	*out = EditValue::ofNumber(readParam(r.e->route, r.e->param));
	return true;
}

bool Engine::editorNote(bool on, uint8_t note, uint8_t velocity) {
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		return false;
	}
	const int32_t channel = detail::editorListenChannel();
	if (channel >= 0) {
		const uint8_t msg[3] = {static_cast<uint8_t>((on ? 0x90 : 0x80) | channel), static_cast<uint8_t>(note & 0x7F),
		                        static_cast<uint8_t>(on ? std::max<uint8_t>(1, velocity & 0x7F) : 64)};
		return plat::injectDinMidi(msg, sizeof(msg));
	}
	if (isKit()) {
		return false; // a Kit plays only from its channel (E52): no pad audition with all 16 bound
	}
	// No channel (all 16 bound): the instrument's own audition, as pressing a pad does.
	auto* instrument = static_cast<MelodicInstrument*>(detail::editorInstrument());
	char memory[MODEL_STACK_MAX_SIZE];
	ModelStack* ms = setupModelStackWithSong(memory, currentSong);
	if (on) {
		instrument->beginAuditioningForNote(ms, note & 0x7F, std::max<uint8_t>(1, velocity & 0x7F), zeroMPEValues);
	}
	else {
		instrument->endAuditioningForNote(ms, note & 0x7F);
	}
	return true;
}

bool Engine::soundOpen() const {
	return gEditor.open && detail::editorInstrument() != nullptr;
}

bool Engine::rampsRunning() const {
	return !gEditor.ramps.empty();
}

int32_t Engine::soundVoiceCount() const {
	if (!soundOpen()) {
		return 0;
	}
	if (!isKit()) {
		return static_cast<int32_t>(sound()->numActiveVoices());
	}
	int32_t n = 0;
	for (int32_t i = 0; i < drumCount(); ++i) {
		n += kitDrumVoiceCount(i);
	}
	return n;
}

int32_t Engine::kitDrumVoiceCount(int32_t drum) const {
	if (!soundOpen() || !isSoundDrum(drum)) {
		return 0;
	}
	return static_cast<int32_t>(static_cast<SoundDrum*>(drumRow(drum)->drum)->numActiveVoices());
}

bool Engine::soundClipIsCurrent() const {
	return soundOpen() && currentSong->getCurrentClip() == clip();
}

} // namespace deluge::engine::core
