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
#include "edit/menu_route.h"

#include "definitions_cxx.hpp"
#include "fatfs/ff.h"
#include "model/clip/instrument_clip.h"
#include "model/instrument/melodic_instrument.h"
#include "model/model_stack.h"
#include "model/song/song.h"
#include "modulation/params/param.h"
#include "modulation/params/param_manager.h"
#include "modulation/params/param_set.h"
#include "modulation/patch/patch_cable_set.h"
#include "OSLikeStuff/scheduler_api.h"
#include "platform/host_platform.h"
#include "processing/sound/sound.h"
#include "processing/sound/sound_instrument.h"
#include "storage/storage_manager.h"
#include "util/functions.h"

#include <algorithm>
#include <cctype>
#include <cstring>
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

enum class Route : uint8_t { Patched, Unpatched, Cable, Menu };

struct SettingEntry {
	const char* name;
	Route route;
	int32_t param;           // params: the ID (unpatched ones from 0, as the unpatched set counts them)
	PatchSource source;      // cable rows
	const char* destination; // cable rows: the destination's protocol name
	bool readOnly;
	int64_t min; // params and cable rows: the stored value's range
	int64_t max;
};

struct DestinationEntry {
	const char* name;
	int32_t param;
	uint32_t sources; // the sources whose cable to `param` this name names (CATALOGUE_SOURCE_BIT)
};

#define CATALOGUE_ROUTE_MENU 0
#define CATALOGUE_ROUTE_LOOP_POINT 0
#define CATALOGUE_ROUTE_DX7 0
#define CATALOGUE_SOURCE_BIT(s) (1u << static_cast<unsigned>(s))

#define CATALOGUE_PATCHED(name, param, item, cls, lo, hi)                                                              \
	{name, Route::Patched, static_cast<int32_t>(param), PatchSource::NONE, nullptr, false, lo, hi},
#define CATALOGUE_UNPATCHED(name, param, item, cls, lo, hi)                                                            \
	{name, Route::Unpatched, static_cast<int32_t>(param), PatchSource::NONE, nullptr, false, lo, hi},
#define CATALOGUE_CABLE(name, source, destination, item, cls, lo, hi)                                                  \
	{name, Route::Cable, -1, source, destination, false, lo, hi},
#define CATALOGUE_MENU(name, route, item, cls, read_only)                                                              \
	{name, Route::Menu, -1, PatchSource::NONE, nullptr, read_only, 0, 0},
#define CATALOGUE_ITEM(name, item, cls, source, changes_shown, cuts_voices, not_in_preset, hidden_reason, via)
#define CATALOGUE_CABLE_DESTINATION(name, param, patch_cable_name, sources)
constexpr SettingEntry kSettings[] = {
#include "edit/catalogue.g.inc"
};
#undef CATALOGUE_PATCHED
#undef CATALOGUE_UNPATCHED
#undef CATALOGUE_CABLE
#undef CATALOGUE_MENU
#undef CATALOGUE_CABLE_DESTINATION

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
constexpr size_t kNumSettings = std::size(kSettings);

const SettingEntry* findSetting(std::string_view name) {
	for (const SettingEntry& e : kSettings) {
		if (name == e.name) {
			return &e;
		}
	}
	return nullptr;
}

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

struct Ramp {
	Route route = Route::Patched; // Patched, Unpatched, or Cable (an amount)
	int32_t param = 0;            // params
	PatchSource source = PatchSource::NONE;   // cables
	ParamDescriptor destination;              // cables
	int32_t from = 0;
	int32_t to = 0;
	int32_t stepsDone = 0;
	double startedAt = 0.0;

	bool sameTarget(const Ramp& o) const {
		return route == o.route
		       && (route == Route::Cable ? source == o.source && destination == o.destination : param == o.param);
	}
};

struct EditorSound {
	bool open = false;
	std::string name;
	std::string sourcePath;
	std::vector<Ramp> ramps;
};

EditorSound gEditor;

SoundInstrument* sound() {
	return static_cast<SoundInstrument*>(detail::editorInstrument());
}

InstrumentClip* clip() {
	return detail::editorClip();
}

edit::MenuTarget menuTarget() {
	return {sound(), clip()};
}

ModelStackWithThreeMainThings* stackOf(char* memory) {
	return setupModelStackWithSong(memory, currentSong)
	    ->addTimelineCounter(clip())
	    ->addOtherTwoThingsButNoNoteRow(sound(), &clip()->paramManager);
}

PatchCableSet* cableSet() {
	return clip()->paramManager.getPatchCableSet();
}

int32_t readParam(Route route, int32_t p) {
	ParamManagerForTimeline& pm = clip()->paramManager;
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

// What the menu hides now (spec-v2 §5.5): every Setting the editor offers whose item isn't relevant.
std::vector<HiddenSetting> hiddenNow(const std::vector<bool>& shown) {
	std::vector<HiddenSetting> out;
	for (size_t i = 0; i < kNumSettings; ++i) {
		const edit::MenuSettingInfo& info = edit::menuSetting(i);
		if (!shown[i] && offered(info)) {
			out.push_back({info.name, info.hiddenReason != nullptr ? info.hiddenReason : ""});
		}
	}
	return out;
}

std::vector<SettingOptions> optionsNow() {
	std::vector<SettingOptions> out;
	for (size_t i = 0; i < kNumSettings; ++i) {
		SettingOptions o;
		if (edit::menuOptions(menuTarget(), i, &o.choices)) {
			o.name = kSettings[i].name;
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

Snapshot snapshot() {
	Snapshot s;
	for (const SettingEntry& e : kSettings) {
		EditValue v;
		if (settingValue(e, &v)) {
			s.values.push_back({e.name, v});
		}
	}
	s.cables = readCables().named;
	s.hidden = hiddenNow(edit::menuRelevance(menuTarget()));
	s.options = optionsNow();
	return s;
}

void diff(const Snapshot& before, const Snapshot& after, EditResult* out) {
	for (const SettingValue& a : after.values) {
		for (const SettingValue& b : before.values) {
			if (b.name == a.name) {
				if (b.value != a.value) {
					out->changes.push_back({a.name, b.value, a.value});
				}
				break;
			}
		}
	}
	auto find = [](const std::vector<CableValue>& list, const CableId& id) -> const CableValue* {
		for (const CableValue& v : list) {
			if (v.cable == id) {
				return &v;
			}
		}
		return nullptr;
	};
	for (const CableValue& b : before.cables) {
		const CableValue* a = find(after.cables, b.cable);
		if (a == nullptr) {
			out->cableChanges.push_back({b.cable, b.amount, 0, b.polarity, ""});
		}
		else if (a->amount != b.amount || a->polarity != b.polarity) {
			out->cableChanges.push_back({b.cable, b.amount, a->amount, b.polarity, a->polarity});
		}
	}
	for (const CableValue& a : after.cables) {
		if (find(before.cables, a.cable) == nullptr) {
			out->cableChanges.push_back({a.cable, 0, a.amount, "", a.polarity});
		}
	}
	if (after.hidden != before.hidden) {
		out->hiddenChanged = true;
		out->hidden = after.hidden;
	}
	for (const SettingOptions& a : after.options) {
		const auto b = std::find_if(before.options.begin(), before.options.end(),
		                            [&](const SettingOptions& o) { return o.name == a.name; });
		if (b == before.options.end() || *b != a) {
			out->options.push_back(a);
		}
	}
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
		return sound()->maySourcePatchToParam(source, p, &clip()->paramManager) == PatchCableAcceptance::DISALLOWED;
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
		return "read only: no route sets this Setting yet";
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
	}
	return "unknown Setting";
}

std::string hiddenError(size_t i) {
	const char* reason = edit::menuSetting(i).hiddenReason;
	return std::string("hidden: the menu doesn't show this Setting now")
	       + (reason != nullptr ? std::string(" (") + reason + ")" : "");
}

// Settings that kill voices (spec-v2 §5.4): the sounding ones are fast-released and the change waits 10 ms of virtual
// time, so the cut is a short release. Held notes stay silent until their next note-on.
double gReleaseUntil = 0.0;

bool releaseVoicesFirst() {
	if (sound()->numActiveVoices() == 0) {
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

// Whether a preset file's root element is <sound> (a Synth), not <kit>: the first of the two tags in the file (a
// Kit holds <sound> rows inside <kit>; <firmwareVersion> and comments may come first).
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

SoundState stateNow(bool withWarnings) {
	SoundState s;
	s.ok = true;
	s.name = gEditor.name;
	s.sourcePath = gEditor.sourcePath;
	s.kind = "synth";
	Snapshot snap = snapshot();
	s.values = std::move(snap.values);
	s.cables = std::move(snap.cables);
	s.hidden = std::move(snap.hidden);
	s.options = std::move(snap.options);
	if (withWarnings) {
		s.warnings = readCables().nameless;
	}
	return s;
}

// Every running ramp jumps to its target (the overlay writer: the file holds what the replies said).
void finishRamps() {
	for (Ramp& r : gEditor.ramps) {
		if (r.route == Route::Cable && cableIndex(r.destination, r.source) < 0) {
			continue; // gone another way: its ramp goes with it
		}
		applyRampStep(r, kRampSteps);
	}
	gEditor.ramps.clear();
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
		if (r.route == Route::Cable && cableIndex(r.destination, r.source) < 0) {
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
	// Synths only (E52 adds Kits): refused before anything is loaded, so the open sound stays.
	if (!isSynthPreset(bytes)) {
		result.error = "the editor opens Synths only";
		return result;
	}
	if (!writeOpenFile(bytes, &result.error)) {
		return result;
	}
	if (!detail::loadEditorInstrument(*this, kOpenPath, &result.error)) {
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

bool Engine::closeSound(std::string* error) {
	auto refuse = [error](const char* why) {
		if (error != nullptr) {
			*error = why;
		}
		return false;
	};
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		return refuse("no sound is open");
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
		result.error = "no sound is open";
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
	const Snapshot before = snapshot();

	// Which Settings go first, and whether one of them kills voices on its way.
	std::vector<std::pair<const SettingEntry*, const SettingValue*>> first;
	bool cuts = false;
	for (const SettingValue& s : request.settings) {
		const SettingEntry* e = findSetting(s.name);
		if (e == nullptr || e->route != Route::Menu || e->readOnly) {
			continue;
		}
		const edit::MenuSettingInfo& info = edit::menuSetting(indexOf(*e));
		EditValue now;
		if (info.cutsVoices && settingValue(*e, &now) && now != s.value) {
			cuts = true;
		}
		if (info.changesShown && offered(info)) {
			first.emplace_back(e, &s);
		}
	}
	if (cuts) {
		result.voicesReleased = releaseVoicesFirst();
	}
	std::vector<std::pair<const SettingValue*, std::string>> errors;
	firstPass(first, &errors);

	// The other Settings in the order given: one the menu hides now is refused unless it's already at the value.
	const std::vector<bool> shown = edit::menuRelevance(menuTarget());
	for (const SettingValue& s : request.settings) {
		const SettingEntry* e = findSetting(s.name);
		if (e != nullptr && std::any_of(first.begin(), first.end(), [&](const auto& f) { return f.second == &s; })) {
			continue;
		}
		std::string why;
		EditValue now;
		if (e != nullptr && !e->readOnly && !shown[indexOf(*e)] && offered(edit::menuSetting(indexOf(*e)))) {
			if (!settingValue(*e, &now) || now != s.value) {
				why = hiddenError(indexOf(*e));
			}
		}
		else {
			why = applySetting(e, s, request.drag);
		}
		if (!why.empty()) {
			errors.emplace_back(&s, std::move(why));
		}
	}
	// The errors in the edit's order.
	for (const SettingValue& s : request.settings) {
		for (auto& [which, why] : errors) {
			if (which == &s) {
				result.errors.push_back({s.name, std::move(why)});
			}
		}
	}
	for (const CableValue& c : request.cables) {
		std::string why = applyCable(c, request.drag);
		if (!why.empty()) {
			result.errors.push_back({cableText(c.cable), std::move(why)});
		}
	}
	diff(before, snapshot(), &result);
	// The Song's reverb is the AudioEngine's now, not the Song's: it goes back when the sound closes (spec-v2 §15).
	if (std::any_of(result.changes.begin(), result.changes.end(),
	                [](const SettingChange& c) { return c.name.starts_with("song.reverb."); })) {
		detail::markSongReverbTried();
	}
	return result;
}

bool Engine::writeSound(std::string_view overlayPath, std::string* xml, std::string* error) {
	auto refuse = [error](std::string why) {
		if (error != nullptr) {
			*error = std::move(why);
		}
		return false;
	};
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		return refuse("no sound is open");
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
	// SaveInstrumentPresetUI::performSave's writer calls, minus the UI (docs/edit-findings.md §3). Output::writeToFile
	// through Instrument* (Sound::writeToFile writes only the sound's body); the arp settings come from the clip.
	Error made = StorageManager::createXMLFile(path.c_str(), smSerializer, true, false);
	if (made != Error::NONE) {
		return refuse("creating " + path + " in the overlay failed (error " + std::to_string(static_cast<int>(made))
		              + ")");
	}
	static_cast<Instrument*>(sound())->writeToFile(clip(), currentSong);
	const Error closed = GetSerializer().closeFileAfterWriting(
	    path.c_str(), "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n", "\n</sound>\n");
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
			*error = "no sound is open";
		}
		return false;
	}
	// SaveInstrumentPresetUI::performSave (firmware 775637caf), after its writer: "Give the Instrument in memory its
	// new slot". No text-hash guard covers it yet (E44's writer calls follow the same function; #224's guard tool).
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
		s.error = "no sound is open";
		return s;
	}
	return stateNow(false);
}

bool Engine::liveSettingValue(std::string_view name, EditValue* out) const {
	if (!gEditor.open || detail::editorInstrument() == nullptr) {
		return false;
	}
	const SettingEntry* e = findSetting(name);
	if (e == nullptr || (e->route != Route::Patched && e->route != Route::Unpatched)) {
		return false;
	}
	*out = EditValue::ofNumber(readParam(e->route, e->param));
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
	return soundOpen() ? static_cast<int32_t>(sound()->numActiveVoices()) : 0;
}

bool Engine::soundClipIsCurrent() const {
	return soundOpen() && currentSong->getCurrentClip() == clip();
}

} // namespace deluge::engine::core
