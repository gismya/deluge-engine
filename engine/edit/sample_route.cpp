// The sample routes (E53): see sample_route.h. The two host copies follow firmware b48f32701 (the pin E53 took):
// - sampleFileApply: SampleBrowser::claimCurrentFile's Instrument branch, with claimAudioFileForInstrument,
//   autoDetectSideChainSending, audioFileIsNowSet and the name Browser::setEnteredTextFromCurrentFilename gives. Into a
//   Wavetable oscillator (E54) it is the browser's own call, claimCurrentFile(1, 1, 1), whose wavetable branch a
//   Wavetable takes (loadAsWaveTable); into any other, claimCurrentFile(1, 1, 0) (mayDoWaveTable 0, so a file never
//   turns an oscillator into a Wavetable here: loadAsSample);
// - markersApply: SampleMarkerEditor::writeValue, with the clamp selectEncoderAction applies first
//   (shouldAllowExtraScrollRight decides whether the end may pass the file's end).
// tools/startup_guard.py hashes each function they follow (`sample-file`, `sample-markers`): a pin move that changes
// one fails the guards step until the copy is brought up to date.
#include "edit/sample_route.h"

#include "definitions_cxx.hpp"
#include "fatfs/ff.h"
#include "gui/ui/sound_editor.h"
#include "model/instrument/instrument.h"
#include "model/instrument/kit.h"
#include "model/model_stack.h"
#include "model/output.h"
#include "model/sample/sample.h"
#include "model/sample/sample_holder_for_voice.h"
#include "model/song/song.h"
#include "modulation/params/param.h"
#include "modulation/params/param_manager.h"
#include "modulation/params/param_set.h"
#include "processing/sound/sound.h"
#include "processing/sound/sound_drum.h"
#include "processing/source.h"
#include "storage/audio/audio_file_manager.h"
#include "storage/multi_range/multisample_range.h"
#include "util/d_string.h"

#include <algorithm>
#include <cstring>
#include <strings.h>

namespace deluge::engine::edit {

using core::EditValue;
namespace params = deluge::modulation::params;

namespace {

constexpr std::string_view kFileName = "fileName";
constexpr std::string_view kSampleRanges = "sampleRanges";

// The part of a Setting's name after `osc<n>.`.
std::string_view tailOf(size_t i) {
	const std::string_view name = menuSetting(i).name;
	const size_t dot = name.find('.');
	return dot == std::string_view::npos ? std::string_view{} : name.substr(dot + 1);
}

// The oscillator's one sample range, as the writer writes it: a Sample oscillator outside FM with a single range.
MultisampleRange* singleSampleRange(Sound& sound, int32_t osc) {
	Source& source = sound.sources[osc];
	if (sound.getSynthMode() == SynthMode::FM || source.oscType != OscType::SAMPLE
	    || source.ranges.getNumElements() != 1) {
		return nullptr;
	}
	return static_cast<MultisampleRange*>(source.ranges.getElement(0));
}

// Whether the oscillator's one range has no file (neither loaded nor named).
bool holderEmpty(Source& source) {
	AudioFileHolder* holder = source.ranges.getElement(0)->getAudioFileHolder();
	return holder->audioFile == nullptr && holder->filePath.isEmpty();
}

// The name the sample browser gives a drum for a file: its display name without the extension (the OLED Deluge's
// whole entered text).
std::string drumNameFor(const std::string& path) {
	std::string name = path.substr(path.rfind('/') + 1);
	const size_t dot = name.rfind('.');
	return dot == std::string::npos ? name : name.substr(0, dot);
}

// audioFileIsNowSet: the oscillator's volume back up if it isn't automated and was at 0.
void audioFileIsNowSet() {
	char modelStackMemory[MODEL_STACK_MAX_SIZE];
	ModelStackWithThreeMainThings* modelStack = soundEditor.getCurrentModelStack(modelStackMemory);
	ParamCollectionSummary* summary = modelStack->paramManager->getPatchedParamSetSummary();
	auto* paramSet = static_cast<PatchedParamSet*>(summary->paramCollection);
	const int32_t paramId = params::LOCAL_OSC_A_VOLUME + soundEditor.currentSourceIndex;
	ModelStackWithAutoParam* modelStackWithParam =
	    modelStack->addParam(paramSet, summary, paramId, &paramSet->params[paramId]);
	if (!modelStackWithParam->autoParam->containsSomething(-2147483648)) {
		modelStackWithParam->autoParam->setCurrentValueWithNoReversionOrRecording(modelStackWithParam, 2147483647);
	}
}

// claimAudioFileForInstrument: the file into the session's range.
Error claimAudioFileForInstrument(const std::string& path, bool makeWaveTableWorkAtAllCosts) {
	soundEditor.cutSound();
	AudioFileHolder* holder = soundEditor.getCurrentAudioFileHolder();
	holder->setAudioFile(nullptr);
	Error error = holder->filePath.set(path.c_str());
	if (error != Error::NONE) {
		return error;
	}
	return holder->loadFile(soundEditor.currentSource->sampleControls.isCurrentlyReversed(), true, true,
	                        CLUSTER_ENQUEUE, nullptr, makeWaveTableWorkAtAllCosts);
}

// SampleBrowser::claimCurrentFile(1, 1, 1)'s Instrument branch into a Wavetable oscillator (E54): its wavetable
// branch, which a Wavetable takes with mayDoWaveTable 1. The oscillator is a Wavetable already, so its gold knobs
// stay as they are. A file that doesn't load as a wavetable was refused before (sampleFileApply), where the browser
// would try it as a sample. Display calls left out as in loadAsSample.
std::string loadAsWaveTable(const std::string& path) {
	soundEditor.currentSound->killAllVoices();
	const bool makeWaveTableWorkAtAllCosts = soundEditor.currentSound->getSynthMode() == SynthMode::RINGMOD;
	soundEditor.currentSource->setOscType(OscType::WAVETABLE);
	// As in loadAsSample: the range the session edits, which nothing else sets here (a host addition).
	soundEditor.currentMultiRange = soundEditor.currentSource->getOrCreateFirstRange();
	const Error error = claimAudioFileForInstrument(path, makeWaveTableWorkAtAllCosts);
	if (error != Error::NONE) {
		return "the file didn't load as a wavetable (firmware error " + std::to_string(static_cast<int>(error)) + ")";
	}
	audioFileIsNowSet();
	getCurrentInstrument()->beenEdited();
	return {};
}

} // namespace

std::string multisampleError(Source& source) {
	const std::string count = std::to_string(source.ranges.getNumElements());
	switch (source.oscType) {
	case OscType::SAMPLE:
		return "read only: Multisample, " + count + " zones: edit on the Deluge";
	case OscType::WAVETABLE:
		return "read only: Multi-wavetable, " + count + " zones: edit on the Deluge";
	default:
		return "read only: " + count + " ranges: edit on the Deluge";
	}
}

std::string claimAsSample(const std::string& path) {
	soundEditor.currentSound->killAllVoices();

	soundEditor.currentSource->setOscType(OscType::SAMPLE);
	// setOscType re-points currentMultiRange from currentMultiRangeIndex, which the range menu sets on a Deluge and
	// nothing sets here; changing the ranges' type reallocates them. A host addition: the one range it made.
	soundEditor.currentMultiRange = soundEditor.currentSource->ranges.getElement(0);
	// makeWaveTableWorkAtAllCosts false: not Ringmod, which offers no Sample.
	Error error = claimAudioFileForInstrument(path, false);
	if (error != Error::NONE) {
		return "the file didn't load as a sample (firmware error " + std::to_string(static_cast<int>(error)) + ")";
	}
	return {};
}

namespace {

// SampleBrowser::claimCurrentFile(1, 1, 0)'s Instrument branch, in a session on the file selector. The error, or
// empty. The firmware's display calls (the loading animation, popups) and its view.setKnobIndicatorLevels() /
// setModLedStates() (the hardware's LEDs) are left out.
std::string loadAsSample(Kit* kit, const std::string& path) {
	if (std::string error = claimAsSample(path); !error.empty()) {
		return error;
	}
	auto* sample = static_cast<Sample*>(soundEditor.getCurrentAudioFileHolder()->audioFile);
	bool doingSingleCycleNow = false;
	const int32_t mSec = static_cast<int32_t>(sample->getLengthInMSec());

	// 20 ms or less in a Synth: single-cycle. The wavetable engine would take it with mayDoWaveTable; without, LOOP.
	if (!soundEditor.editingKit() && mSec <= 20) {
		soundEditor.currentSource->repeatMode = SampleRepeatMode::LOOP;
		doingSingleCycleNow = true;
	}

	if (soundEditor.currentSource->repeatMode == SampleRepeatMode::STRETCH
	    || soundEditor.currentSource->repeatMode == SampleRepeatMode::LOOP) {}
	else {
		if (sample->fileLoopEndSamples) {
			if (static_cast<MultisampleRange*>(soundEditor.currentMultiRange)->sampleHolder.loopEndPos
			    && mSec < 2002) {
				soundEditor.currentSource->repeatMode = SampleRepeatMode::ONCE;
			}
			else {
				soundEditor.currentSource->repeatMode = SampleRepeatMode::LOOP;
			}
		}
		else {
			soundEditor.currentSource->repeatMode = (mSec < 2002) ? SampleRepeatMode::ONCE : SampleRepeatMode::CUT;
		}
	}

	if (soundEditor.editingKit()) {
		auto* drum = static_cast<SoundDrum*>(soundEditor.currentSound);
		const std::string enteredText = drumNameFor(path);

		// autoDetectSideChainSending: if this looks like a kick, make it send to sidechain.
		if (soundEditor.currentSource->repeatMode == SampleRepeatMode::ONCE
		    && (strcasestr(enteredText.c_str(), "kick") || strcasestr(enteredText.c_str(), "bd"))) {
			drum->sideChainSendLevel = 2147483647;
		}

		drum->drumName.clear();
		String newName;
		Error error = newName.set(enteredText.c_str());
		if (error == Error::NONE && kit->getDrumFromName(newName.get())) {
			error = kit->makeDrumNameUnique(&newName, 2);
		}
		if (error != Error::NONE) {
			return "the drum couldn't be named (firmware error " + std::to_string(static_cast<int>(error)) + ")";
		}
		drum->drumName = newName.get();
	}
	else {
		static_cast<MultisampleRange*>(soundEditor.currentMultiRange)
		    ->sampleHolder.setTransposeAccordingToSamplePitch(soundEditor.currentSource->ranges.getNumElements() == 1,
		                                                      doingSingleCycleNow);
	}

	// Loaded as a Sample: the wavetable's gold-knob assignments go.
	bool anyChange = false;
	const int32_t p = params::LOCAL_OSC_A_WAVE_INDEX + soundEditor.currentSourceIndex;
	if (soundEditor.currentSound->modKnobs[7][0].paramDescriptor.getJustTheParam() == p) {
		soundEditor.currentSound->modKnobs[7][0].paramDescriptor.setToHaveParamOnly(params::UNPATCHED_BITCRUSHING
		                                                                            + params::UNPATCHED_START);
		anyChange = true;
	}
	if (soundEditor.currentSound->modKnobs[7][1].paramDescriptor.getJustTheParam() == p) {
		soundEditor.currentSound->modKnobs[7][1].paramDescriptor.setToHaveParamOnly(
		    params::UNPATCHED_SAMPLE_RATE_REDUCTION + params::UNPATCHED_START);
		anyChange = true;
	}
	if (anyChange) {
		getCurrentOutput()->modKnobMode = 1;
	}

	audioFileIsNowSet();
	getCurrentInstrument()->beenEdited();
	return {};
}

// SampleMarkerEditor::writeValue for one marker of the session's range (a Sound's, never an AudioClip's).
void writeMarker(uint32_t value, MarkerType markerTypeNow) {
	auto& sampleHolder = static_cast<MultisampleRange*>(soundEditor.currentMultiRange)->sampleHolder;
	if (markerTypeNow == MarkerType::START) {
		sampleHolder.startPos = value;
	}
	else if (markerTypeNow == MarkerType::LOOP_START) {
		if (sampleHolder.loopLocked) {
			uint32_t intendedLoopEndPos = value + static_cast<uint32_t>(sampleHolder.loopLength());
			if (uint64_t{intendedLoopEndPos} <= sampleHolder.endPos) {
				sampleHolder.loopStartPos = value;
				sampleHolder.loopEndPos = intendedLoopEndPos;
			}
		}
		else {
			sampleHolder.loopStartPos = value;
		}
	}
	else if (markerTypeNow == MarkerType::LOOP_END) {
		if (sampleHolder.loopLocked) {
			int32_t intendedLoopStartPos = static_cast<int32_t>(value) - sampleHolder.loopLength();
			if (intendedLoopStartPos >= 1 && static_cast<uint64_t>(intendedLoopStartPos) >= sampleHolder.startPos) {
				sampleHolder.loopEndPos = value;
				sampleHolder.loopStartPos = intendedLoopStartPos;
			}
		}
		else {
			sampleHolder.loopEndPos = value;
		}
	}
	else if (markerTypeNow == MarkerType::END) {
		sampleHolder.endPos = value;
	}

	sampleHolder.claimClusterReasons(soundEditor.currentSource->sampleControls.reversed,
	                                 CLUSTER_LOAD_IMMEDIATELY_OR_ENQUEUE);

	char modelStackMemory[MODEL_STACK_MAX_SIZE];
	ModelStackWithSoundFlags* modelStack = soundEditor.getCurrentModelStack(modelStackMemory)->addSoundFlags();
	soundEditor.currentSound->sampleZoneChanged(markerTypeNow, soundEditor.currentSourceIndex, modelStack);
	getCurrentInstrument()->beenEdited(true);
}

} // namespace

int32_t markerOf(std::string_view settingName) {
	const size_t dot = settingName.find('.');
	const std::string_view tail = dot == std::string_view::npos ? std::string_view{} : settingName.substr(dot + 1);
	for (size_t m = 0; m < kMarkerNames.size(); ++m) {
		if (tail == kMarkerNames[m]) {
			return static_cast<int32_t>(m);
		}
	}
	return -1;
}

bool sampleRead(const MenuTarget& target, size_t i, EditValue* out) {
	if (target.sound == nullptr) {
		return false;
	}
	Sound& sound = *target.sound;
	const int32_t osc = menuSetting(i).source;
	const std::string_view tail = tailOf(i);
	if (tail == kSampleRanges) {
		Source& source = sound.sources[osc];
		// A Wavetable's ranges too, so a multi-wavetable (its file read-only) shows as one (#277 review).
		const bool ranges = sound.getSynthMode() != SynthMode::FM
		                    && (source.oscType == OscType::SAMPLE || source.oscType == OscType::WAVETABLE);
		*out = EditValue::ofNumber(ranges ? source.ranges.getNumElements() : 0);
		return true;
	}
	if (tail == kFileName) {
		// The writer writes a Wavetable's file too (E54 sets it).
		Source& source = sound.sources[osc];
		const bool file = sound.getSynthMode() != SynthMode::FM
		                  && (source.oscType == OscType::SAMPLE || source.oscType == OscType::WAVETABLE)
		                  && source.ranges.getNumElements() == 1;
		std::string path;
		if (file) {
			AudioFileHolder* holder = source.ranges.getElement(0)->getAudioFileHolder();
			path = holder->audioFile != nullptr ? holder->audioFile->filePath.get() : holder->filePath.get();
		}
		*out = EditValue::ofText(std::move(path));
		return true;
	}
	const int32_t m = markerOf(menuSetting(i).name);
	if (m < 0) {
		return false;
	}
	const MultisampleRange* range = singleSampleRange(sound, osc);
	int64_t v = 0;
	if (range != nullptr) {
		const SampleHolderForVoice& h = range->sampleHolder;
		const uint64_t fields[] = {h.startPos, h.loopStartPos, h.loopEndPos, h.endPos};
		v = static_cast<int64_t>(fields[m]);
	}
	*out = EditValue::ofNumber(v);
	return true;
}

std::string sampleFileApply(const MenuTarget& target, size_t i, const std::string& path) {
	if (target.sound == nullptr || tailOf(i) != kFileName) {
		return "unknown Setting";
	}
	Source& source = target.sound->sources[menuSetting(i).source];
	// Any type: a Wavetable keeps its ranges through a type change (MultiRangeArray::changeType), and the claim would
	// make them sample ranges, a multisample with empty zones.
	if (source.ranges.getNumElements() > 1) {
		return multisampleError(source);
	}
	const bool waveTable = source.oscType == OscType::WAVETABLE;
	AudioFile* loaded = nullptr;
	if (!path.empty()) {
		FILINFO info;
		if (f_stat(path.c_str(), &info) != FR_OK || (info.fattrib & AM_DIR) != 0) {
			return "wrong value: no such file on the card: " + path;
		}
		// A host addition: the file loads as a sample before anything changes, so a refusal changes nothing
		// (claimCurrentFile's own load comes after setOscType and cutSound, with the old file gone). The firmware's
		// load, as AudioFileHolder::loadFile calls it, puts it in memory, where loadAsSample's loadFile finds it; the
		// reason held here keeps it there until the holder takes its own.
		// E54: into a Wavetable, as a wavetable (makeWaveTableWorkAtAllCosts only in Ringmod, as the browser's
		// claimCurrentFile(1, 1, 1) has it). One that won't load as one is refused, where the browser would load it as
		// a sample: an edit never changes the oscillator's type that way.
		String filePath;
		Error error = filePath.set(path.c_str());
		if (error == Error::NONE) {
			loaded = audioFileManager.getAudioFileFromFilename(
			    filePath, true, &error, nullptr, waveTable ? AudioFileType::WAVETABLE : AudioFileType::SAMPLE,
			    waveTable && target.sound->getSynthMode() == SynthMode::RINGMOD);
		}
		if (loaded == nullptr) {
			if (error == Error::FILE_NOT_LOADABLE_AS_WAVETABLE_BECAUSE_STEREO) {
				return "wrong value: a wavetable is mono, and this file is stereo (set osc" + std::to_string(
				           menuSetting(i).source + 1) + ".type to sample to load it as a sample)";
			}
			if (error == Error::FILE_NOT_LOADABLE_AS_WAVETABLE) {
				return "wrong value: the file isn't a wavetable (no clm chunk, and its length isn't a multiple of "
				       "2048 frames; set osc" + std::to_string(menuSetting(i).source + 1)
				       + ".type to sample to load it as a sample)";
			}
			return std::string("wrong value: the file didn't load as a ") + (waveTable ? "wavetable" : "sample")
			       + " (firmware error "
			       + std::to_string(static_cast<int>(error == Error::NONE ? Error::FILE_UNSUPPORTED : error)) + ")";
		}
		loaded->addReason();
	}
	if (path.empty() && waveTable) {
		// E54: a Wavetable keeps its one range, with no file, as choosing Wavetable as the type leaves it (setOscType
		// makes the range; the writer writes fileName=""), so the undo of an assignment puts its bytes back. As
		// claimAudioFileForInstrument starts: the voices cut, then the file let go. A host addition: the browser
		// never empties a file.
		if (source.ranges.getNumElements() == 1 && !holderEmpty(source)) {
			const bool opened = withItemSession(target, i, [&] {
				soundEditor.currentSound->killAllVoices();
				soundEditor.currentMultiRange = soundEditor.currentSource->ranges.getElement(0);
				soundEditor.cutSound();
				AudioFileHolder* holder = soundEditor.getCurrentAudioFileHolder();
				holder->setAudioFile(nullptr);
				holder->filePath.clear();
				getCurrentInstrument()->beenEdited();
			});
			if (!opened) {
				return "hidden: the menu doesn't show this Setting now";
			}
		}
		return {};
	}
	if (path.empty()) {
		// No file: the oscillator keeps its type and loses its range, as a new sample drum has none (the writer then
		// writes no file and no markers), so the undo of an assignment to such an oscillator puts its bytes back.
		// The multi-range menu's own deletion (Sound::deleteMultiRange, which unassigns the voices).
		if (source.oscType == OscType::SAMPLE && source.ranges.getNumElements() == 1) {
			target.sound->deleteMultiRange(menuSetting(i).source, 0);
			getCurrentInstrument()->beenEdited();
		}
		return {};
	}
	std::string error;
	const bool opened = withItemSession(target, i, [&] {
		error = waveTable ? loadAsWaveTable(path) : loadAsSample(target.kit, path);
	});
	loaded->removeReason("E53");
	return opened ? error : "hidden: the menu doesn't show this Setting now";
}

std::string markersApply(const MenuTarget& target, size_t i, const std::array<std::optional<int64_t>, 4>& want) {
	if (target.sound == nullptr) {
		return "unknown Setting";
	}
	const int32_t osc = menuSetting(i).source;
	Source& source = target.sound->sources[osc];
	MultisampleRange* range = singleSampleRange(*target.sound, osc);
	if (range == nullptr) {
		return source.oscType == OscType::SAMPLE && source.ranges.getNumElements() > 1
		           ? multisampleError(source)
		           : "hidden: the menu doesn't show this Setting now";
	}
	SampleHolderForVoice& h = range->sampleHolder;
	const auto* sample = static_cast<const Sample*>(h.audioFile);
	if (sample == nullptr) {
		return "hidden: the menu doesn't show this Setting now";
	}
	// The encoder's clamp: from 0 to the file's end; only the end of a time-stretched, forward sample may pass it
	// (shouldAllowExtraScrollRight).
	const auto length = static_cast<int64_t>(sample->lengthInSamples);
	const bool endMayPass = source.repeatMode == SampleRepeatMode::STRETCH && !source.sampleControls.reversed;
	std::array<int64_t, 4> now = {static_cast<int64_t>(h.startPos), static_cast<int64_t>(h.loopStartPos),
	                              static_cast<int64_t>(h.loopEndPos), static_cast<int64_t>(h.endPos)};
	std::array<int64_t, 4> next = now;
	for (size_t m = 0; m < 4; ++m) {
		if (want[m]) {
			const int64_t hi = m == 3 && endMayPass ? int64_t{INT32_MAX} : length;
			next[m] = std::clamp<int64_t>(*want[m], 0, hi);
		}
	}
	if (next == now) {
		return {}; // no change (a file's own markers stand even where they break the order)
	}
	// The marker editor's order: no two markers share a place (it never drives one into another's column), and a
	// loop point is inside the file (padAction refuses one at or past lengthInSamples, even past a time-stretched end).
	const auto [start, loopStart, loopEnd, end] = next;
	const bool ordered = start < end && (loopStart == 0 || (start < loopStart && loopStart < end))
	                     && (loopEnd == 0 || (start < loopEnd && loopEnd < end))
	                     && (loopStart == 0 || loopEnd == 0 || loopStart < loopEnd) && loopStart < length
	                     && loopEnd < length;
	if (!ordered) {
		return "wrong value: the markers keep their order (start before end; a loop point is 0 for none, or between "
		       "them and inside the file; loop start before loop end; no two in one place)";
	}
	// Written so that no marker passes another on the way (sampleZoneChanged runs after each): first those that move
	// earlier, from the start on, then those that move later, from the end back.
	const bool opened = withItemSession(target, i, [&] {
		for (size_t m = 0; m < 4; ++m) {
			if (next[m] < now[m]) {
				writeMarker(static_cast<uint32_t>(next[m]), static_cast<MarkerType>(m));
			}
		}
		for (size_t m = 4; m-- > 0;) {
			if (next[m] > now[m]) {
				writeMarker(static_cast<uint32_t>(next[m]), static_cast<MarkerType>(m));
			}
		}
	});
	return opened ? std::string() : "hidden: the menu doesn't show this Setting now";
}

} // namespace deluge::engine::edit
