// Spike #143 (branch spike/edit-preset only): host edits of the current preset (the current Clip's SoundInstrument,
// as the test port's "load synth" leaves it), and saving it with the firmware's own writer. Every edit calls what the
// firmware's sound menu calls (gui/menu_item/...), but with a ModelStack built from the current Clip, not from
// soundEditor, so nothing here opens a UI.
//
// Commands (one "edit ..." line each, values raw firmware int32 unless said):
//   param NAME VALUE          a patched or unpatched param by its file name (lpfFrequency, volume, ...): through its
//                             AutoParam, setCurrentValueInResponseToUserInput, as a knob or menu does
//   get NAME                  print a param's current value
//   ramp NAME VALUE TICKS     Generative's AutoParam::setLiveRamp to VALUE over TICKS (as SoundControls::armRamp)
//   cable SOURCE NAME VALUE   the cable SOURCE (file name: lfo1, envelope2, velocity, ...) -> param NAME: created if
//                             missing (the menu's getAutoParamFromId(allowCreation)), deleted at 0 (the firmware's own
//                             notifyParamModifiedInSomeWay)
//   osc N TYPE                gui/menu_item/osc/type.h: kill voices for sample/input/DX7/wavetable, setOscType,
//                             setupPatching for square
//   synthmode MODE            Sound::setSynthMode (kills voices itself)
//   unison N                  Sound::setNumUnison
//   lpfmode N | hpfmode N     the FilterMode value, as FilterInfo::setModeForModControllable (a plain field write)
//   lfotype N TYPE            lfoConfig[N].waveType, then resyncGlobalLFOs(), as gui/menu_item/lfo/type.h
//   menu X Y SOURCE VALUE     the firmware's menu item paramShortcutsForSounds[X][Y]: SoundEditor::setup, setValue,
//                             selectEncoderAction(0) (its own writeCurrentValue). Value<int32_t> items only
//   fastrelease               Sound::fastReleaseAllVoices (the soft cull: a release of a few ms)
//   killvoices                Sound::killAllVoices
//   save CARDPATH             SaveInstrumentPresetUI::performSave's writer calls: createXMLFile, writeToFile with the
//                             current Clip, closeFileAfterWriting. Overwrites.
//   export CARD => HOST       reads CARDPATH back through FatFS (so out of the write overlay) to a host file
//   dump                      synth mode, osc types, unison, filter modes, LFO types, cables
#include "core/edit_spike.h"

#include "definitions_cxx.hpp"
#include "fatfs/ff.h"
#include "gui/menu_item/value.h"
#include "gui/ui/menus.h"
#include "gui/ui/sound_editor.h"
#include "model/clip/instrument_clip.h"
#include "model/model_stack.h"
#include "model/song/song.h"
#include "modulation/params/param.h"
#include "modulation/params/param_manager.h"
#include "modulation/params/param_set.h"
#include "modulation/patch/patch_cable_set.h"
#include "processing/sound/sound.h"
#include "processing/sound/sound_instrument.h"
#include "storage/storage_manager.h"
#include "util/functions.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

namespace deluge::engine::core {

namespace params = deluge::modulation::params;

namespace {

std::vector<std::string> words(std::string_view s) {
	std::vector<std::string> out;
	size_t i = 0;
	while (i < s.size()) {
		while (i < s.size() && s[i] == ' ') {
			++i;
		}
		size_t j = i;
		while (j < s.size() && s[j] != ' ') {
			++j;
		}
		if (j > i) {
			out.emplace_back(s.substr(i, j - i));
		}
		i = j;
	}
	return out;
}

int32_t number(const std::string& s) {
	return static_cast<int32_t>(std::strtoll(s.c_str(), nullptr, 0));
}

struct Target {
	SoundInstrument* sound = nullptr;
	InstrumentClip* clip = nullptr;
};

bool current(Target* t, std::string* out) {
	Instrument* inst = getCurrentInstrument();
	Clip* clip = getCurrentClip();
	if (inst == nullptr || clip == nullptr || inst->type != OutputType::SYNTH) {
		*out = "no current synth";
		return false;
	}
	t->sound = static_cast<SoundInstrument*>(inst);
	t->clip = static_cast<InstrumentClip*>(clip);
	return true;
}

ModelStackWithThreeMainThings* stackOf(const Target& t, char* memory) {
	return setupModelStackWithSong(memory, currentSong)
	    ->addTimelineCounter(t.clip)
	    ->addOtherTwoThingsButNoNoteRow(t.sound, &t.clip->paramManager);
}

std::string dump(const Target& t) {
	char buf[256];
	std::string s;
	Sound& snd = *t.sound;
	snprintf(buf, sizeof buf, "synthMode=%d osc0=%d osc1=%d unison=%d lpfMode=%d hpfMode=%d", (int)snd.getSynthMode(),
	         (int)snd.sources[0].oscType, (int)snd.sources[1].oscType, (int)snd.numUnison, (int)snd.lpfMode,
	         (int)snd.hpfMode);
	s += buf;
	for (int i = 0; i < LFO_COUNT; ++i) {
		snprintf(buf, sizeof buf, " lfo%d=%d", i + 1, (int)snd.lfoConfig[i].waveType);
		s += buf;
	}
	PatchCableSet* cables = t.clip->paramManager.getPatchCableSet();
	snprintf(buf, sizeof buf, " cables=%d/%d:", (int)cables->numUsablePatchCables, (int)cables->numPatchCables);
	s += buf;
	for (int c = 0; c < cables->numPatchCables; ++c) {
		PatchCable& cable = cables->patchCables[c];
		snprintf(buf, sizeof buf, " [%s->%d %d]", sourceToString(cable.from),
		         cable.destinationParamDescriptor.isJustAParam()
		             ? (int)cable.destinationParamDescriptor.getJustTheParam()
		             : -1,
		         (int)cable.param.getCurrentValue());
		s += buf;
	}
	return s;
}

bool exportFile(const std::string& cardPath, const std::string& hostPath, std::string* out) {
	FIL fil;
	if (f_open(&fil, cardPath.c_str(), FA_READ) != FR_OK) {
		*out = "export: cannot open " + cardPath + " on the card";
		return false;
	}
	FILE* f = std::fopen(hostPath.c_str(), "wb");
	if (f == nullptr) {
		f_close(&fil);
		*out = "export: cannot write " + hostPath;
		return false;
	}
	static char buf[4096];
	size_t total = 0;
	for (;;) {
		UINT got = 0;
		if (f_read(&fil, buf, sizeof buf, &got) != FR_OK) {
			std::fclose(f);
			f_close(&fil);
			*out = "export: read failed";
			return false;
		}
		if (got == 0) {
			break;
		}
		std::fwrite(buf, 1, got, f);
		total += got;
	}
	std::fclose(f);
	f_close(&fil);
	*out = "exported " + std::to_string(total) + " bytes to " + hostPath;
	return true;
}

} // namespace

bool runEditLine(std::string_view line, std::string* out) {
	const std::vector<std::string> w = words(line);
	if (w.empty()) {
		*out = "empty edit line";
		return false;
	}
	const std::string& cmd = w[0];
	// save and export take paths with spaces: save's is the rest of the line, export's are split at " => "
	const std::string rest = w.size() > 1 ? std::string(line.substr(line.find(w[1]))) : std::string();
	if (cmd == "export") {
		const size_t arrow = rest.find(" => ");
		if (arrow == std::string::npos) {
			*out = "export CARDPATH => HOSTPATH";
			return false;
		}
		return exportFile(rest.substr(0, arrow), rest.substr(arrow + 4), out);
	}

	Target t;
	if (!current(&t, out)) {
		return false;
	}
	char memory[MODEL_STACK_MAX_SIZE];

	if (cmd == "dump") {
		*out = dump(t);
		return true;
	}
	if (cmd == "param" && w.size() == 3) {
		const params::ParamType p = params::fileStringToParam(params::Kind::UNPATCHED_SOUND, w[1].c_str(), true);
		if (p == params::GLOBAL_NONE) {
			*out = "unknown param " + w[1];
			return false;
		}
		ModelStackWithThreeMainThings* ms = stackOf(t, memory);
		ModelStackWithAutoParam* m = p >= params::UNPATCHED_START
		                                 ? ms->getUnpatchedAutoParamFromId(p - params::UNPATCHED_START)
		                                 : ms->getPatchedAutoParamFromId(p);
		if (m == nullptr || m->autoParam == nullptr) {
			*out = "no AutoParam for " + w[1];
			return false;
		}
		const int32_t before = m->autoParam->getCurrentValue();
		m->autoParam->setCurrentValueInResponseToUserInput(number(w[2]), m);
		*out = w[1] + (p >= params::UNPATCHED_START ? " (unpatched " : " (patched ") + std::to_string(p) + ") "
		       + std::to_string(before) + " -> " + std::to_string(m->autoParam->getCurrentValue());
		return true;
	}
	if (cmd == "get" && w.size() == 2) {
		const params::ParamType p = params::fileStringToParam(params::Kind::UNPATCHED_SOUND, w[1].c_str(), true);
		if (p == params::GLOBAL_NONE) {
			*out = "unknown param " + w[1];
			return false;
		}
		ParamManagerForTimeline& pm = t.clip->paramManager;
		const bool unpatched = p >= params::UNPATCHED_START;
		*out = w[1] + " = "
		       + std::to_string(unpatched ? pm.getUnpatchedParamSet()->getValue(p - params::UNPATCHED_START)
		                                  : pm.getPatchedParamSet()->getValue(p));
		return true;
	}
	if (cmd == "ramp" && w.size() == 4) {
		// Generative's live ramp (AutoParam::setLiveRamp, as SoundControls::armRamp): no nodes, moved per render window
		const params::ParamType p = params::fileStringToParam(params::Kind::UNPATCHED_SOUND, w[1].c_str(), true);
		if (p == params::GLOBAL_NONE) {
			*out = "unknown param " + w[1];
			return false;
		}
		const bool unpatched = p >= params::UNPATCHED_START;
		const int32_t slot = unpatched ? p - params::UNPATCHED_START : p;
		ParamManagerForTimeline& pm = t.clip->paramManager;
		ParamCollectionSummary* summary = unpatched ? pm.getUnpatchedParamSetSummary() : pm.getPatchedParamSetSummary();
		AutoParam* param = unpatched ? &pm.getUnpatchedParamSet()->params[slot] : &pm.getPatchedParamSet()->params[slot];
		const int32_t before = param->getCurrentValue();
		if (param->setLiveRamp(number(w[2]), number(w[3]))) {
			summary->whichParamsAreInterpolating[slot >> 5] |= 1U << (slot & 31);
		}
		*out = "ramp " + w[1] + " from " + std::to_string(before) + " to " + w[2] + " over " + w[3] + " ticks";
		return true;
	}
	if (cmd == "cable" && w.size() == 4) {
		const PatchSource s = stringToSource(w[1].c_str());
		const params::ParamType p = params::fileStringToParam(params::Kind::UNPATCHED_SOUND, w[2].c_str(), true);
		if (s == PatchSource::NONE || p == params::GLOBAL_NONE || p >= params::UNPATCHED_START) {
			*out = "bad cable " + w[1] + " -> " + w[2];
			return false;
		}
		ParamDescriptor dest;
		dest.setToHaveParamOnly(p);
		ModelStackWithThreeMainThings* ms = stackOf(t, memory);
		ParamCollectionSummary* summary = ms->paramManager->getPatchCableSetSummary();
		ModelStackWithParamId* withId =
		    ms->addParamCollectionSummary(summary)->addParamId(PatchCableSet::getParamId(dest, s));
		const int32_t value = number(w[3]);
		ModelStackWithAutoParam* m = summary->paramCollection->getAutoParamFromId(withId, value != 0);
		if (m->autoParam == nullptr) {
			*out = "no cable " + w[1] + " -> " + w[2] + (value != 0 ? " (could not create)" : "");
			return value == 0;
		}
		const int32_t before = m->autoParam->getCurrentValue();
		m->autoParam->setCurrentValueInResponseToUserInput(value, m); // may delete the cable at 0: don't touch m after
		*out = "cable " + w[1] + " -> " + w[2] + " " + std::to_string(before) + " -> " + std::to_string(value);
		return true;
	}
	if (cmd == "osc" && w.size() == 3) {
		const int src = number(w[1]);
		const OscType newType = stringToOscType(w[2].c_str());
		const OscType oldType = t.sound->sources[src].oscType;
		auto unassign = [](OscType o) {
			return o == OscType::INPUT_L || o == OscType::INPUT_R || o == OscType::INPUT_STEREO
			       || o == OscType::SAMPLE || o == OscType::DX7 || o == OscType::WAVETABLE;
		};
		const bool killed = unassign(oldType) || unassign(newType);
		if (killed) {
			t.sound->killAllVoices();
		}
		t.sound->sources[src].setOscType(newType);
		if (oldType == OscType::SQUARE || newType == OscType::SQUARE) {
			t.sound->setupPatchingForAllParamManagers(currentSong);
		}
		*out = "osc" + w[1] + " " + std::to_string((int)oldType) + " -> " + std::to_string((int)newType)
		       + (killed ? " (voices killed)" : "");
		return true;
	}
	if (cmd == "synthmode" && w.size() == 2) {
		t.sound->setSynthMode(stringToSynthMode(w[1].c_str()), currentSong);
		*out = "synthMode -> " + std::to_string((int)t.sound->getSynthMode()) + " (voices killed)";
		return true;
	}
	if (cmd == "unison" && w.size() == 2) {
		ModelStackWithSoundFlags* ms = stackOf(t, memory)->addSoundFlags();
		t.sound->setNumUnison(number(w[1]), ms);
		*out = "unison -> " + std::to_string((int)t.sound->numUnison);
		return true;
	}
	if ((cmd == "lpfmode" || cmd == "hpfmode") && w.size() == 2) {
		(cmd == "lpfmode" ? t.sound->lpfMode : t.sound->hpfMode) = static_cast<FilterMode>(number(w[1]));
		*out = cmd + " -> " + w[1];
		return true;
	}
	if (cmd == "lfotype" && w.size() == 3) {
		const int n = number(w[1]);
		t.sound->lfoConfig[n].waveType = stringToLFOType(w[2].c_str());
		t.sound->resyncGlobalLFOs();
		*out = "lfo" + std::to_string(n + 1) + " type -> " + std::to_string((int)t.sound->lfoConfig[n].waveType);
		return true;
	}
	if (cmd == "menu" && w.size() == 5) {
		// The firmware's own menu item: paramShortcutsForSounds[X][Y] (the shortcut pad grid), opened on the current
		// Clip by SoundEditor::setup, then its value set and written by selectEncoderAction(0), which clamps and calls
		// the item's own writeCurrentValue. Only items that are Value<int32_t> (Enumeration, Integer, params).
		MenuItem* item = paramShortcutsForSounds[number(w[1])][number(w[2])];
		if (item == nullptr) {
			*out = "no menu item there";
			return false;
		}
		if (!soundEditor.setup(t.clip, item, number(w[3]))) {
			*out = "SoundEditor::setup refused";
			return false;
		}
		item->readCurrentValue();
		auto* v = static_cast<deluge::gui::menu_item::Value<int32_t>*>(item);
		const int32_t before = v->getValue();
		v->setValue(number(w[4]));
		item->selectEncoderAction(0);
		item->readCurrentValue();
		*out = std::string("menu ") + w[1] + "," + w[2] + " (" + item->getName().data() + ") " + std::to_string(before)
		       + " -> " + std::to_string(v->getValue()) + "; " + dump(t);
		return true;
	}
	if (cmd == "fastrelease") {
		ModelStackWithSoundFlags* ms = stackOf(t, memory)->addSoundFlags();
		t.sound->fastReleaseAllVoices(ms);
		*out = "voices fast-released (SOFT_CULL)";
		return true;
	}
	if (cmd == "killvoices") {
		t.sound->killAllVoices();
		*out = "voices killed";
		return true;
	}
	if (cmd == "save" && w.size() >= 2) {
		// SaveInstrumentPresetUI::performSave (gui/ui/save/save_instrument_preset_ui.cpp:181-226), minus the UI.
		Error error = StorageManager::createXMLFile(rest.c_str(), smSerializer, true, false);
		if (error != Error::NONE) {
			*out = "createXMLFile failed: " + std::to_string((int)error);
			return false;
		}
		static_cast<Instrument*>(t.sound)->writeToFile(t.clip, currentSong);
		error = GetSerializer().closeFileAfterWriting(rest.c_str(), "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n",
		                                              "\n</sound>\n");
		if (error != Error::NONE) {
			*out = "closeFileAfterWriting failed: " + std::to_string((int)error);
			return false;
		}
		*out = "saved " + rest;
		return true;
	}
	*out = "unknown edit line: " + std::string(line);
	return false;
}

} // namespace deluge::engine::core
