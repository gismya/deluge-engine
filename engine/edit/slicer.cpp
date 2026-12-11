// The slicer's host copy (E58, spec-v2 §13.6, the small-copy rule of §2), following firmware b48f327 (gismya/
// deluge-generative `generative`), src/deluge/gui/ui/slicer.cpp:
// - Slicer::doSlice, from its stopAnyPreviewing to assignDrumsToNoteRows and beenEdited (its steps 2 to 6 in
//   research/slicer-size.md), with SampleBrowser::claimAudioFileForInstrument's calls taking the card path where the
//   browser's selected file was;
// - Slicer::buttonAction's SELECT_ENC block: region mode calls doSlice; manual mode kills the first drum's voices,
//   sets numClips to the number of points, calls doSlice, then sets each drum's start, end and transpose from its
//   point (the last end at the file's length). Its quirk stays: the fades and the repeat mode come from doSlice's
//   equal division, not from each point's length.
// Left out: the UI's parts (displayError, recalculateColours, the browser's exit, the redraws). tools/startup_guard.py's
// `slicer` row hashes doSlice and buttonAction (and claimAudioFileForInstrument, in `sample-file`): a pin move that
// changes one fails the guards step until this copy is brought up to date.
#include "edit/slicer.h"

#include "definitions_cxx.hpp"
#include "gui/ui/sound_editor.h"
#include "memory/general_memory_allocator.h"
#include "model/clip/instrument_clip.h"
#include "model/instrument/kit.h"
#include "model/model_stack.h"
#include "model/sample/sample.h"
#include "model/song/song.h"
#include "modulation/params/param_manager.h"
#include "modulation/params/param_set.h"
#include "processing/engines/audio_engine.h"
#include "processing/sound/sound.h"
#include "processing/sound/sound_drum.h"
#include "storage/flash_storage.h"
#include "storage/multi_range/multisample_range.h"
#include "util/functions.h"
#include "util/string.h"

namespace deluge::engine::edit {

namespace params = deluge::modulation::params;

namespace {

std::string firmwareError(const char* what, Error error) {
	return std::string(what) + " (firmware error " + std::to_string(static_cast<int>(error)) + ")";
}

// Slicer::doSlice, in the session on the first drum's file selector. The error, or empty.
std::string doSlice(const std::string& path, int32_t numClips) {
	AudioEngine::stopAnyPreviewing();

	// A host addition: on a Deluge the slicer is reached through the browser, whose preview leaves the oscillator as
	// it is; here a Wavetable or DX7 oscillator's range isn't a sample range, and setOscType below would reallocate it
	// with the claimed file gone (the firmware's i032). So the type becomes Sample first, as the browser's
	// claimCurrentFile does, with the one range it makes as the session's (edit/sample_route.cpp's loadAsSample).
	if (soundEditor.currentSource->oscType != OscType::SAMPLE) {
		soundEditor.currentSound->killAllVoices();
		soundEditor.currentSource->setOscType(OscType::SAMPLE);
		soundEditor.currentMultiRange = soundEditor.currentSource->ranges.getElement(0);
	}

	// sampleBrowser.claimAudioFileForInstrument(), the file being the card path.
	soundEditor.cutSound();
	AudioFileHolder* holder = soundEditor.getCurrentAudioFileHolder();
	holder->setAudioFile(nullptr);
	Error error = holder->filePath.set(path.c_str());
	if (error == Error::NONE) {
		error = holder->loadFile(soundEditor.currentSource->sampleControls.isCurrentlyReversed(), true, true,
		                         CLUSTER_ENQUEUE, nullptr, false);
	}
	if (error != Error::NONE) {
		return firmwareError("the file didn't load as a sample", error);
	}

	Kit* kit = getCurrentKit();

	// Ensure osc type is "sample"
	if (soundEditor.currentSource->oscType != OscType::SAMPLE) {
		soundEditor.currentSound->killAllVoices();
		soundEditor.currentSource->setOscType(OscType::SAMPLE);
	}

	char modelStackMemory[MODEL_STACK_MAX_SIZE];
	{
		ModelStackWithThreeMainThings* modelStack = soundEditor.getCurrentModelStack(modelStackMemory);
		ParamCollectionSummary* summary = modelStack->paramManager->getPatchedParamSetSummary();
		ParamSet* paramSet = (ParamSet*)summary->paramCollection;
		int32_t paramId = params::LOCAL_OSC_A_VOLUME + soundEditor.currentSourceIndex;
		ModelStackWithAutoParam* modelStackWithParam =
		    modelStack->addParam(paramSet, summary, paramId, &paramSet->params[paramId]);

		// Reset osc volume, if it's not automated
		if (!modelStackWithParam->autoParam->isAutomated()) {
			modelStackWithParam->autoParam->setCurrentValueWithNoReversionOrRecording(modelStackWithParam, 2147483647);
		}

		SoundDrum* firstDrum = (SoundDrum*)soundEditor.currentSound;

		if (firstDrum->nameIsDiscardable) {
			firstDrum->drumName = "1";
		}

		MultisampleRange* firstRange = (MultisampleRange*)firstDrum->sources[0].getOrCreateFirstRange();

		Sample* sample = (Sample*)firstRange->sampleHolder.audioFile;

		uint32_t lengthInSamples = sample->lengthInSamples;

		uint32_t lengthSamplesPerSlice = lengthInSamples / numClips;
		uint32_t lengthMSPerSlice = lengthSamplesPerSlice * 1000 / sample->sampleRate;

		bool doEnvelopes = (lengthMSPerSlice >= 90);

		firstRange->sampleHolder.startPos = 0;
		uint32_t nextDrumStart = lengthInSamples / numClips;
		firstRange->sampleHolder.endPos = nextDrumStart;

		firstDrum->sources[0].repeatMode =
		    (lengthMSPerSlice < 2002) ? SampleRepeatMode::ONCE : FlashStorage::defaultSliceMode;

		firstDrum->sources[0].sampleControls.reversed = false;
		firstDrum->sources[0].sampleControls.invertReversed = false;

		if (!firstRange->sampleHolder.audioFile) {
			return "the slice's sample went away"; // the firmware freezes here (i032)
		}

		firstRange->sampleHolder.claimClusterReasons(firstDrum->sources[0].sampleControls.isCurrentlyReversed(),
		                                             CLUSTER_ENQUEUE);
		if (doEnvelopes) {
			ParamCollectionSummary* summary = modelStack->paramManager->getPatchedParamSetSummary();
			ModelStackWithParamId* modelStackWithParamId =
			    modelStack->addParamCollectionAndId(summary->paramCollection, summary, params::LOCAL_ENV_0_RELEASE);
			ModelStackWithAutoParam* modelStackWithAutoParam =
			    modelStackWithParamId->paramCollection->getAutoParamFromId(modelStackWithParamId);
			modelStackWithAutoParam->autoParam->setCurrentValueWithNoReversionOrRecording(
			    modelStackWithAutoParam, getParamFromUserValue(params::LOCAL_ENV_0_RELEASE, 1));
		}

		// Do the rest of the Drums
		for (int32_t i = 1; i < numClips; i++) {
			ParamManagerForTimeline paramManager;
			error = paramManager.setupWithPatching();
			if (error != Error::NONE) {
				return firmwareError("out of memory for a slice's params", error);
			}
			void* drumMemory = GeneralMemoryAllocator::get().allocMaxSpeed(sizeof(SoundDrum));
			if (!drumMemory) {
				return "out of memory for a slice's drum";
			}
			SoundDrum* newDrum = new (drumMemory) SoundDrum();
			MultisampleRange* range = (MultisampleRange*)newDrum->sources[0].getOrCreateFirstRange();
			if (!range) {
				newDrum->~SoundDrum();
				delugeDealloc(drumMemory);
				return "out of memory for a slice's sample range";
			}
			newDrum->drumName = deluge::string::fromInt(i + 1);
			Sound::initParams(&paramManager);
			kit->addDrum(newDrum);
			newDrum->setupAsSample(&paramManager);

			range->sampleHolder.startPos = nextDrumStart;
			nextDrumStart = (uint64_t)lengthInSamples * (i + 1) / numClips;
			range->sampleHolder.endPos = nextDrumStart;

			newDrum->sources[0].repeatMode =
			    (lengthMSPerSlice < 2002) ? SampleRepeatMode::ONCE : FlashStorage::defaultSliceMode;

			range->sampleHolder.filePath.set(&sample->filePath);
			range->sampleHolder.loadFile(false, false, true);

			if (doEnvelopes) {
				paramManager.getPatchedParamSet()->params[params::LOCAL_ENV_0_ATTACK].setCurrentValueBasicForSetup(
				    getParamFromUserValue(params::LOCAL_ENV_0_ATTACK, 1));
				if (i != numClips - 1) {
					paramManager.getPatchedParamSet()->params[params::LOCAL_ENV_0_RELEASE].setCurrentValueBasicForSetup(
					    getParamFromUserValue(params::LOCAL_ENV_0_RELEASE, 1));
				}
			}
			currentSong->backUpParamManager(newDrum, getCurrentClip(), &paramManager, true);
		}

		// Make NoteRows for all these new Drums
		getCurrentKit()->resetDrumTempValues();
		firstDrum->noteRowAssignedTemp = 1;
	}
	ModelStackWithTimelineCounter* modelStack = (ModelStackWithTimelineCounter*)modelStackMemory;
	getCurrentInstrumentClip()->assignDrumsToNoteRows(modelStack);

	getCurrentInstrument()->beenEdited();
	return {};
}

} // namespace

std::string sliceIntoKit(const MenuTarget& drum0, size_t i, const std::string& path, int32_t numClips,
                         const std::vector<core::SlicePoint>* manual) {
	std::string error;
	const bool opened = withItemSession(drum0, i, [&] {
		// buttonAction's manual block kills the first drum's voices before doSlice. Region mode doesn't: on a Deluge
		// the browser's preview stopped them. A host addition kills them in region mode too.
		getCurrentKit()->firstDrum->killAllVoices();
		error = doSlice(path, numClips);
		if (!error.empty() || manual == nullptr) {
			return;
		}
		Kit* kit = getCurrentKit();
		const auto numManualSlice = static_cast<int32_t>(manual->size());
		for (int32_t i = 0; i < numManualSlice; i++) {
			Drum* drum = kit->getDrumFromIndex(i);
			SoundDrum* soundDrum = (SoundDrum*)drum;
			MultisampleRange* range = (MultisampleRange*)soundDrum->sources[0].getOrCreateFirstRange();
			Sample* sample = (Sample*)range->sampleHolder.audioFile;
			range->sampleHolder.startPos = (*manual)[i].start;
			range->sampleHolder.endPos =
			    (i == numManualSlice - 1) ? sample->lengthInSamples : static_cast<uint64_t>((*manual)[i + 1].start);
			range->sampleHolder.transpose = (*manual)[i].transpose;
		}
	});
	return opened ? error : "the drum's oscillator 1 can't take a sample now";
}

} // namespace deluge::engine::edit
