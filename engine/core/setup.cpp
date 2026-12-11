// Setups (E11, spec §5): host code builds the Setup in the running song with the firmware's own calls, as the spike
// in #42 did (docs/setup-findings.md). Per binding: a preset, an always-active session clip linked as Generative
// mode's link() does it (perform_song.cpp), and Instrument::midiInput set to the channel with no cable, so the
// firmware's own MIDI parser and PlaybackHandler::noteMessageReceived() route each channel to its preset.
//
// All of it runs on the engine thread. A load yields to the scheduler (card reads), and so does freeing a Kit, so
// `busy` covers every change: the host task isn't started meanwhile, and a call back into setSetup or audition from
// inside one is refused.
#include "core/engine.h"
#include "core/engine_internal.h"

#include "definitions_cxx.hpp"
#include "gui/ui/ui.h"
#include "gui/views/session_view.h"
#include "gui/views/view.h"
#include "io/midi/midi_engine.h"
#include "io/midi/midi_follow.h"
#include "model/action/action_logger.h"
#include "model/clip/instrument_clip.h"
#include "model/drum/drum.h"
#include "processing/sound/sound_drum.h"
#include "model/instrument/kit.h"
#include "model/model_stack.h"
#include "model/song/song.h"
#include "platform/host_platform.h"
#include "processing/engines/audio_engine.h"
#include "processing/sound/sound.h"
#include "processing/sound/sound_instrument.h"
#include "storage/audio/audio_file_holder.h"
#include "storage/multi_range/multi_range.h"
#include "storage/storage_manager.h"

#include <algorithm>
#include <cstring>
#include <string>
#include <vector>

extern bool sdRoutineLock;

namespace plat = deluge::engine::platform;

namespace deluge::engine::core {

namespace {

struct Bound {
	Instrument* instrument = nullptr;
	InstrumentClip* clip = nullptr;
	std::string path;
	PresetKind kind = PresetKind::Synth;
	std::vector<std::string> missing;
};

struct Retiring {
	Instrument* instrument;
	InstrumentClip* clip;
	double releasedAt;
};

struct NoteOff {
	double at;
	uint8_t note;
};

struct State {
	bool active = false;
	bool busy = false;
	bool requested[kMidiChannels] = {}; // channels the last Setup named, loaded or not
	Bound bound[kMidiChannels];
	Bound audition;
	int32_t auditionChannel = -1; // 0-based; -1 none
	std::vector<NoteOff> auditionNotes;
	double auditionLastNoteAt = 0.0; // virtual time of its last note-on/off sent through the DIN ring
	std::vector<Retiring> retiring;
	std::string fxSong; // the FX song whose Song FX apply (E36); empty: the blank song's defaults
	// The Editor sound (E42, spec-v2 §5.1), loaded from the overlay's _ENGINE/OPEN.XML, and the Setup's editor
	// channel: 0 Auto, 1 to 16 that channel.
	Bound editor;
	int32_t editorRequest = 0;
	int32_t editorBoundChannel = -1; // the channel its midiInput is set to now, 0-based; -1 none
};

State g;

constexpr double kDinSettleSeconds = 0.05;

struct BusyScope {
	BusyScope() { g.busy = true; }
	~BusyScope() { g.busy = false; }
	BusyScope(const BusyScope&) = delete;
	BusyScope& operator=(const BusyScope&) = delete;
};

std::string normalisePath(std::string_view path) {
	while (!path.empty() && path.front() == '/') {
		path.remove_prefix(1);
	}
	return std::string(path);
}

// Sample paths the Sound names that didn't load (the firmware ignores loadFile()'s result: Source::loadAllSamples).
void collectMissing(Sound* sound, std::vector<std::string>* out) {
	for (Source& source : sound->sources) {
		if (source.oscType != OscType::SAMPLE && source.oscType != OscType::WAVETABLE) {
			continue;
		}
		for (int32_t e = 0; e < source.ranges.getNumElements(); ++e) {
			AudioFileHolder* holder = source.ranges.getElement(e)->getAudioFileHolder();
			if (holder != nullptr && holder->audioFile == nullptr && !holder->filePath.isEmpty()) {
				out->emplace_back(holder->filePath.get());
			}
		}
	}
}

std::vector<std::string> missingSamples(Instrument* instrument) {
	std::vector<std::string> out;
	if (instrument->type == OutputType::SYNTH) {
		collectMissing(static_cast<SoundInstrument*>(instrument), &out);
	}
	else if (instrument->type == OutputType::KIT) {
		for (Drum* d = static_cast<Kit*>(instrument)->firstDrum; d != nullptr; d = d->next) {
			if (d->type == DrumType::SOUND) {
				collectMissing(static_cast<SoundDrum*>(d), &out);
			}
		}
	}
	return out;
}

// The firmware's own end-of-tail flag: a Sound skips rendering once it has no voice, no delay repeats and no mod FX
// tail (Sound::setSkippingRendering).
bool silent(Instrument* instrument) {
	if (instrument->type == OutputType::SYNTH) {
		return static_cast<SoundInstrument*>(instrument)->skippingRendering;
	}
	if (instrument->type == OutputType::KIT) {
		for (Drum* d = static_cast<Kit*>(instrument)->firstDrum; d != nullptr; d = d->next) {
			if (d->type == DrumType::SOUND && !static_cast<SoundDrum*>(d)->skippingRendering) {
				return false;
			}
		}
	}
	return true;
}

std::string missingText(const std::vector<std::string>& missing) {
	std::string text = missing.size() == 1 ? "missing sample: " : "missing samples: ";
	for (size_t i = 0; i < missing.size(); ++i) {
		text += (i == 0 ? "" : ", ") + missing[i];
	}
	return text;
}

// Loads a preset from the card image, not yet linked into the song. Yields to the scheduler while it reads.
Instrument* loadInstrument(const std::string& path, PresetKind kind, std::string* error) {
	FilePointer fp;
	if (!StorageManager::fileExists(path.c_str(), &fp)) {
		*error = "preset not found on card image: " + path;
		return nullptr;
	}
	// Folder and stem without extension, as TestPort::loadPreset() and perform_song.cpp split them.
	const char* slash = std::strrchr(path.c_str(), '/');
	const char* file = slash != nullptr ? slash + 1 : path.c_str();
	const char* dot = std::strrchr(file, '.');
	String dirPath;
	String presetName;
	dirPath.set(path.c_str(), slash != nullptr ? static_cast<int32_t>(slash - path.c_str()) : 0);
	presetName.set(file, dot != nullptr ? static_cast<int32_t>(dot - file) : -1);

	const OutputType type = kind == PresetKind::Kit ? OutputType::KIT : OutputType::SYNTH;
	Instrument* loaded = nullptr;
	Error err =
	    StorageManager::loadInstrumentFromFile(currentSong, nullptr, type, false, &loaded, &fp, &presetName, &dirPath);
	if (err == Error::NONE && loaded != nullptr) {
		err = loaded->loadAllAudioFiles(true);
		if (err != Error::NONE) {
			loaded->prepareForHibernationOrDeletion();
			currentSong->deleteOutput(loaded);
			loaded = nullptr;
		}
	}
	if (err != Error::NONE || loaded == nullptr) {
		*error = "failed to load preset " + path + " (firmware error " + std::to_string(static_cast<int>(err)) + ")";
		return nullptr;
	}
	return loaded;
}

// An empty, always-active, 1-bar session clip for `instrument`, both linked into the current song, as Generative
// mode's link() (perform_song.cpp) and the spike's linkIntoSong() build them. The preset keeps its own arp.
InstrumentClip* link(Instrument* instrument, std::string* error) {
	Song* song = currentSong;
	void* memory = GeneralMemoryAllocator::get().allocMaxSpeed(sizeof(InstrumentClip));
	if (memory == nullptr) {
		*error = "out of memory for the clip";
		instrument->prepareForHibernationOrDeletion();
		song->deleteOutput(instrument);
		return nullptr;
	}
	auto* clip = new (memory) InstrumentClip(song);
	clip->loopLength = song->getBarLength(); // before setAudioInstrument(), which trims the ParamManager to it
	clip->activeIfNoSolo = true;
	Error err = clip->setAudioInstrument(instrument, song, true, nullptr);
	if (err != Error::NONE) {
		clip->~InstrumentClip();
		delugeDealloc(memory);
		instrument->prepareForHibernationOrDeletion();
		song->deleteOutput(instrument);
		*error = "linking the preset failed (firmware error " + std::to_string(static_cast<int>(err)) + ")";
		return nullptr;
	}
	char modelStackMemory[MODEL_STACK_MAX_SIZE];
	ModelStackWithTimelineCounter* modelStack =
	    setupModelStackWithSong(modelStackMemory, song)->addTimelineCounter(clip);
	if (instrument->type == OutputType::KIT) {
		clip->setupAsNewKitClipIfNecessary(modelStack); // one NoteRow per drum, in drum order
	}
	err = song->sessionClips.insertClipAtIndex(clip, song->sessionClips.getNumElements());
	if (err != Error::NONE) {
		song->deleteClipObject(clip, false, InstrumentRemoval::NONE);
		instrument->prepareForHibernationOrDeletion();
		song->deleteOutput(instrument);
		*error = "linking the preset failed (firmware error " + std::to_string(static_cast<int>(err)) + ")";
		return nullptr;
	}
	song->addOutput(instrument, false);
	instrument->setActiveClip(modelStack);
	return clip;
}

// Any input (cable nullptr) on `channel` (0-based). A Kit's noteOrCC is its first row's note (Kit::offerReceivedNote).
void bindInput(Instrument* instrument, int32_t channel) {
	instrument->midiInput.clear();
	instrument->midiInput.cable = nullptr;
	instrument->midiInput.channelOrZone = static_cast<uint8_t>(channel);
	instrument->midiInput.noteOrCC = instrument->type == OutputType::KIT ? kSetupKitFirstNote : 255;
}

// Takes the instrument off its channel and releases its notes (their release tails play on), to be freed once silent.
void release(Instrument* instrument, InstrumentClip* clip) {
	instrument->midiInput.clear();
	char modelStackMemory[MODEL_STACK_MAX_SIZE];
	instrument->stopAnyAuditioning(setupModelStackWithSong(modelStackMemory, currentSong));
	g.retiring.push_back({instrument, clip, plat::virtualSeconds()});
}

// Unlinks the clip and its instrument from the song and deletes both, in the stock order (SessionView::removeClip(),
// as perform_song.cpp's freePartOutput() does). A Kit's clip yields once per row while it lets go of its drums.
void freeLinked(Instrument* instrument, InstrumentClip* clip) {
	Song* song = currentSong;
	char modelStackMemory[MODEL_STACK_MAX_SIZE];
	ModelStack* modelStack = setupModelStackWithSong(modelStackMemory, song);
	instrument->stopAnyAuditioning(modelStack);
	clip->stopAllNotesPlaying(modelStack->addTimelineCounter(clip));
	if (view.instrumentPressedForMIDILearn == instrument) {
		view.instrumentPressedForMIDILearn = nullptr;
	}
	if (view.kitPressedForMIDILearn == instrument) {
		view.kitPressedForMIDILearn = nullptr;
	}
	if (instrument->type == OutputType::KIT) {
		for (Drum* d = static_cast<Kit*>(instrument)->firstDrum; d != nullptr; d = d->next) {
			if (view.drumPressedForMIDILearn == d) {
				view.drumPressedForMIDILearn = nullptr;
			}
		}
	}
	midiFollow.removeClip(clip);
	if (song->getCurrentClip() == clip) {
		song->setCurrentClip(nullptr);
	}
	if (song->getSyncScalingClip() == clip) {
		song->setInputTickScaleClip(nullptr);
	}
	instrument->midiInput.clear();
	actionLogger.deleteAllLogs(); // nothing in the undo log may point at it
	const int32_t index = song->sessionClips.getIndexForClip(clip);
	if (index >= 0) {
		song->removeSessionClipLowLevel(clip, index);
	}
	song->deleteClipObject(clip, false, InstrumentRemoval::DELETE);
	AudioEngine::mustUpdateReverbParamsBeforeNextRender = true;
	detail::deleteUnusedAudioFiles();
}

bool ours(const Output* output) {
	if (output == g.audition.instrument || output == g.editor.instrument) {
		return true;
	}
	for (const Bound& b : g.bound) {
		if (output == b.instrument) {
			return true;
		}
	}
	for (const Retiring& r : g.retiring) {
		if (output == r.instrument) {
			return true;
		}
	}
	return false;
}

// Setup mode: MIDI follow off (it would also play the follow channel's notes on the current clip), the blank song's
// default clip gone (setupBlankSong's ensureAtLeastOneSessionClip; a preset loadPreset() put there goes too), and
// session view as the root UI.
void enterSetupMode(Engine& engine) {
	if (g.active) {
		return;
	}
	g.active = true;
	engine.setMidiFollowAnyChannel(false);
	for (auto& follow : midiEngine.midiFollowChannelType) {
		follow.clear();
	}
	for (int32_t i = currentSong->sessionClips.getNumElements() - 1; i >= 0; --i) {
		Clip* clip = currentSong->sessionClips.getClipAtIndex(i);
		if (clip->type != ClipType::INSTRUMENT || clip->output == nullptr || ours(clip->output)) {
			continue;
		}
		freeLinked(static_cast<Instrument*>(clip->output), static_cast<InstrumentClip*>(clip));
	}
	// The blank song's root UI is the clip view, which draws the current clip (none now). Session view is where the
	// firmware puts a song with no current clip (setUIForLoadedSong).
	changeRootUI(&sessionView);
}

// The audition loses its channel (a Setup now binds it, or another preset is auditioned): its notes are released and
// it goes once silent.
void releaseAudition() {
	if (g.audition.instrument == nullptr) {
		return;
	}
	release(g.audition.instrument, g.audition.clip);
	g.audition = Bound{};
	g.auditionChannel = -1;
	g.auditionNotes.clear();
}

// What a freeze report names as loaded: "setup 1=SYNTHS/A.XML,10=KITS/B.XML" (the platform keeps what fits).
void setSetupFreezeContext() {
	std::string text = "setup";
	for (int32_t c = 0; c < kMidiChannels; ++c) {
		if (g.bound[c].instrument != nullptr) {
			text += (text.size() == 5 ? " " : ",") + std::to_string(c + 1) + "=" + g.bound[c].path;
		}
	}
	if (g.audition.instrument != nullptr) {
		text += " audition " + std::to_string(g.auditionChannel + 1) + "=" + g.audition.path;
	}
	if (g.editor.instrument != nullptr) {
		text += " editor " + std::to_string(g.editorBoundChannel + 1) + "=" + g.editor.path;
	}
	if (!g.fxSong.empty()) {
		text += " fx " + g.fxSong;
	}
	plat::setFreezeLoadedContext(text.c_str());
}

// The FX song (E36, spec §5), only when it differs from the one applied. A failed one leaves the blank song's defaults
// and isn't remembered, so the same path asked for again is read again. Inside a BusyScope: the read yields.
FxSongResult applyFxSong(std::string_view requested) {
	FxSongResult r;
	r.path = normalisePath(requested);
	if (r.path == g.fxSong) {
		r.status = FxSongStatus::Unchanged;
		return r;
	}
	const double t0 = plat::virtualSeconds();
	if (r.path.empty()) {
		detail::resetSongFx();
		r.status = FxSongStatus::Applied;
	}
	else {
		// A freeze while it reads names the song; after it, what was loaded before (the Setup sets its own after).
		const std::string loaded = plat::freezeLoadedContext();
		plat::setFreezeLoadedContext(("fx song " + r.path).c_str());
		r.status = detail::readFxSong(r.path, &r.error) ? FxSongStatus::Applied : FxSongStatus::Failed;
		plat::setFreezeLoadedContext(loaded.c_str());
	}
	g.fxSong = r.status == FxSongStatus::Applied ? r.path : std::string{};
	r.loadVirtualSeconds = plat::virtualSeconds() - t0;
	return r;
}

void injectNote(bool on, int32_t channel, uint8_t note, uint8_t velocity) {
	const uint8_t msg[3] = {static_cast<uint8_t>((on ? 0x90 : 0x80) | (channel & 0x0F)), static_cast<uint8_t>(note & 0x7F),
	                        static_cast<uint8_t>(on ? (velocity & 0x7F) : 64)};
	plat::injectDinMidi(msg, sizeof(msg));
}

// The editor channel (spec-v2 §5.2), 0-based: the one asked for, or Auto's highest channel the Setup doesn't name;
// -1 when Auto finds none (all 16 bound). Reserved whether or not a sound is open, so an Audition never takes it.
int32_t editorChannelFor(int32_t request, const bool named[kMidiChannels]) {
	if (request >= 1 && request <= kMidiChannels) {
		return request - 1;
	}
	for (int32_t c = kMidiChannels - 1; c >= 0; --c) {
		if (!named[c]) {
			return c;
		}
	}
	return -1;
}

int32_t editorChannel() {
	return editorChannelFor(g.editorRequest, g.requested);
}

// Auto with an empty Setup: the Editor sound plays from every external channel (the host rewrites them).
bool editorAllChannels() {
	if (g.editorRequest != 0) {
		return false;
	}
	for (bool named : g.requested) {
		if (named) {
			return false;
		}
	}
	return true;
}

// Audition's channel (spec-v2 §5.2): the highest that has neither a binding nor the editor.
int32_t freeAuditionChannel() {
	const int32_t editor = editorChannel();
	for (int32_t c = kMidiChannels - 1; c >= 0; --c) {
		if (!g.requested[c] && c != editor) {
			return c;
		}
	}
	return -1;
}

// Points the Editor sound's MIDI input at the editor channel. A move releases its held notes first: their note-offs
// would come on the old channel.
void bindEditor() {
	if (g.editor.instrument == nullptr) {
		g.editorBoundChannel = -1;
		return;
	}
	const int32_t channel = editorChannel();
	if (channel == g.editorBoundChannel) {
		return;
	}
	if (g.editorBoundChannel != -2) { // -2: just loaded, nothing held yet
		char modelStackMemory[MODEL_STACK_MAX_SIZE];
		g.editor.instrument->stopAnyAuditioning(setupModelStackWithSong(modelStackMemory, currentSong));
	}
	if (channel >= 0) {
		bindInput(g.editor.instrument, channel);
	}
	else {
		g.editor.instrument->midiInput.clear();
	}
	g.editorBoundChannel = channel;
}

} // namespace

namespace detail {

bool setupBusy() {
	return g.busy;
}

int32_t auditionChannel() {
	return g.audition.instrument != nullptr ? g.auditionChannel : -1;
}

SetupBusy::SetupBusy() : wasBusy_(g.busy) {
	g.busy = true;
}

SetupBusy::~SetupBusy() {
	g.busy = wasBusy_;
}

int32_t editorListenChannel() {
	return g.editor.instrument != nullptr ? g.editorBoundChannel : -1;
}

int32_t editorRewriteChannel() {
	return g.editor.instrument != nullptr && editorAllChannels() ? g.editorBoundChannel : -1;
}

Instrument* editorInstrument() {
	return g.editor.instrument;
}

InstrumentClip* editorClip() {
	return g.editor.clip;
}

namespace {

// Links `fresh` (an instrument not yet in the song, or null after a failed load) and makes it the Editor sound.
bool takeEditorInstrument(Instrument* fresh, const std::string& path, PresetKind kind, std::string* error) {
	InstrumentClip* clip = fresh != nullptr ? link(fresh, error) : nullptr;
	if (clip == nullptr) {
		setSetupFreezeContext();
		return false;
	}
	// The old sound's notes are released and it goes once silent (as a binding's change does).
	if (g.editor.instrument != nullptr) {
		release(g.editor.instrument, g.editor.clip);
	}
	g.editor.instrument = fresh;
	g.editor.clip = clip;
	g.editor.path = path;
	g.editor.kind = kind;
	g.editor.missing = missingSamples(fresh);
	g.editorBoundChannel = -2; // nothing held yet
	bindEditor();
	// The menu items E43 drives work on the current clip (spec-v2 §5.1).
	currentSong->setCurrentClip(clip);
	setSetupFreezeContext();
	return true;
}

// The Deluge's own new synth, not yet in the song. A small host copy (spec-v2 §2) of the synth steps of
// InstrumentClipMinder::createNewInstrument (model/clip/instrument_clip_minder.cpp, firmware 775637caf; the text-hash
// guard engine/core/blank_synth_hashes.json covers it): createNewInstrument with a ParamManager, the SYNTHS folder,
// setupAsBlankSynth (not DX), the ParamManager backed up in the song for the clip link() makes, and the flags it sets.
// The UI's parts (an unused slot's name, the popup, the action log, the clip swap) aren't the sound's.
Instrument* newBlankSynth(std::string* error) {
	ParamManagerForTimeline paramManager;
	auto* synth = static_cast<SoundInstrument*>(StorageManager::createNewInstrument(OutputType::SYNTH, &paramManager));
	if (synth == nullptr) {
		*error = "out of memory for the new synth";
		return nullptr;
	}
	synth->dirPath.set("SYNTHS");
	synth->setupAsBlankSynth(&paramManager, false);
	currentSong->backUpParamManager(synth, nullptr, &paramManager, true);
	synth->editedByUser = true;
	synth->mightExistOnCard = false;
	return synth;
}

// The Deluge's own new Kit, not yet in the song (E53): the same function's Kit steps (createNewInstrument's Kit: an
// unpatched ParamManager with GlobalEffectableForClip::initParams), the KITS folder, the ParamManager backed up for the
// clip link() makes. It has no drums; on the Deluge a new drum comes with the first sample.
Instrument* newBlankKit(std::string* error) {
	ParamManagerForTimeline paramManager;
	auto* kit = static_cast<Kit*>(StorageManager::createNewInstrument(OutputType::KIT, &paramManager));
	if (kit == nullptr) {
		*error = "out of memory for the new Kit";
		return nullptr;
	}
	kit->dirPath.set("KITS");
	currentSong->backUpParamManager(static_cast<ModControllableAudio*>(kit->toModControllable()), nullptr, &paramManager,
	                                true);
	kit->editedByUser = true;
	kit->mightExistOnCard = false;
	return kit;
}

} // namespace

bool loadEditorInstrument(Engine& engine, const std::string& path, bool kit, std::string* error) {
	enterSetupMode(engine);
	plat::setFreezeLoadedContext(("editor " + path).c_str());
	const PresetKind kind = kit ? PresetKind::Kit : PresetKind::Synth;
	return takeEditorInstrument(loadInstrument(path, kind, error), path, kind, error);
}

bool loadBlankEditorInstrument(Engine& engine, std::string* error, bool kit) {
	enterSetupMode(engine);
	plat::setFreezeLoadedContext(kit ? "editor new kit" : "editor new synth");
	return takeEditorInstrument(kit ? newBlankKit(error) : newBlankSynth(error), "",
	                            kit ? PresetKind::Kit : PresetKind::Synth, error);
}

void releaseEditorInstrument() {
	if (g.editor.instrument == nullptr) {
		return;
	}
	release(g.editor.instrument, g.editor.clip);
	g.editor = Bound{};
	g.editorBoundChannel = -1;
	setSetupFreezeContext();
}

void serviceSetup() {
	if (!g.active || g.busy || sdRoutineLock) {
		return;
	}
	const double now = plat::virtualSeconds();
	// The audition's notes end on time. Once none is held and its tail is silent, it is removed; until then another
	// audition of the same preset reuses it. Its last note goes through the DIN ring, which the MIDI task reads every
	// millisecond or so: kDinSettleSeconds after it, the voice it starts or releases is there to be seen.
	if (g.audition.instrument != nullptr) {
		for (auto it = g.auditionNotes.begin(); it != g.auditionNotes.end();) {
			if (now >= it->at) {
				injectNote(false, g.auditionChannel, it->note, 0);
				g.auditionLastNoteAt = now;
				it = g.auditionNotes.erase(it);
			}
			else {
				++it;
			}
		}
		if (g.auditionNotes.empty() && now - g.auditionLastNoteAt >= kDinSettleSeconds && silent(g.audition.instrument)) {
			const Bound gone = g.audition;
			g.audition = Bound{};
			g.auditionChannel = -1;
			BusyScope busy;
			freeLinked(gone.instrument, gone.clip);
			setSetupFreezeContext();
			return;
		}
	}
	for (size_t i = 0; i < g.retiring.size(); ++i) {
		const Retiring r = g.retiring[i];
		// Its released voices play their release tails (and a delay or mod FX tail may follow): wait for silence.
		if (!silent(r.instrument) && now - r.releasedAt < kRetireMaxSeconds) {
			continue;
		}
		g.retiring.erase(g.retiring.begin() + static_cast<std::ptrdiff_t>(i));
		BusyScope busy;
		freeLinked(r.instrument, r.clip);
		return; // one free per turn: each may yield
	}
}

} // namespace detail

SetupResult Engine::setSetup(const std::vector<SetupBinding>& requested, std::string_view fxSong,
                              int32_t editorChannelRequest) {
	SetupResult result;
	if (!isBooted()) {
		result.error = "engine is not booted";
		return result;
	}
	if (g.busy) {
		result.error = "busy: another Setup change or audition is running";
		return result;
	}
	if (sdRoutineLock) {
		result.error = "busy: the card routine is running";
		return result;
	}
	std::vector<SetupBinding> wanted = requested;
	bool seen[kMidiChannels] = {};
	for (SetupBinding& b : wanted) {
		if (b.channel < 1 || b.channel > kMidiChannels) {
			result.error = "channel " + std::to_string(b.channel) + " is outside 1-16";
			return result;
		}
		if (seen[b.channel - 1]) {
			result.error = "channel " + std::to_string(b.channel) + " is bound twice";
			return result;
		}
		seen[b.channel - 1] = true;
		b.path = normalisePath(b.path);
		if (b.path.empty()) {
			result.error = "channel " + std::to_string(b.channel) + " has no preset path";
			return result;
		}
		b.kind = detail::resolvePresetKind(b.path, b.kind);
	}
	std::sort(wanted.begin(), wanted.end(),
	          [](const SetupBinding& a, const SetupBinding& b) { return a.channel < b.channel; });
	// The editor channel is part of the Setup's whole state (spec-v2 §5.2): a binding on it refuses the Setup, as a
	// channel given twice does.
	if (editorChannelRequest < 0 || editorChannelRequest > kMidiChannels) {
		result.error = "editor channel " + std::to_string(editorChannelRequest) + " is outside 0-16";
		return result;
	}
	if (editorChannelRequest != 0 && seen[editorChannelRequest - 1]) {
		result.error = "channel " + std::to_string(editorChannelRequest) + " is the editor's";
		return result;
	}

	BusyScope busy;
	enterSetupMode(*this);
	result.ok = true;
	// The FX song first: it takes effect at once, while the bindings load.
	result.fxSong = applyFxSong(fxSong);

	// Channels the new Setup leaves out: released, freed once silent.
	for (int32_t c = 0; c < kMidiChannels; ++c) {
		g.requested[c] = seen[c];
		if (!seen[c] && g.bound[c].instrument != nullptr) {
			release(g.bound[c].instrument, g.bound[c].clip);
			g.bound[c] = Bound{};
			result.removed.push_back(c + 1);
		}
	}
	g.editorRequest = editorChannelRequest;
	// A channel the audition holds is the Setup's or the editor's now.
	if (g.auditionChannel >= 0 && (seen[g.auditionChannel] || g.auditionChannel == editorChannel())) {
		releaseAudition();
	}
	// The Editor sound follows its channel; nothing else of the Setup touches it.
	bindEditor();
	result.editorChannel = editorChannel() + 1;
	result.editorAllChannels = editorAllChannels();

	for (const SetupBinding& b : wanted) {
		const int32_t c = b.channel - 1;
		Bound& slot = g.bound[c];
		BindingResult br;
		br.channel = b.channel;
		br.path = b.path;
		br.kind = b.kind;
		if (slot.instrument != nullptr && slot.path == b.path && slot.kind == b.kind) {
			br.status = BindingStatus::Unchanged;
			br.missingSamples = slot.missing;
			if (!slot.missing.empty()) {
				br.error = missingText(slot.missing);
			}
			result.bindings.push_back(std::move(br));
			continue;
		}
		// Load beside the old preset, which keeps playing (and gets the MIDI that arrives meanwhile) until this is done.
		const double t0 = plat::virtualSeconds();
		plat::setFreezeLoadedContext(b.path.c_str());
		std::string error;
		Instrument* fresh = loadInstrument(b.path, b.kind, &error);
		InstrumentClip* clip = fresh != nullptr ? link(fresh, &error) : nullptr;
		br.loadVirtualSeconds = plat::virtualSeconds() - t0;
		if (slot.instrument != nullptr) {
			release(slot.instrument, slot.clip);
			slot = Bound{};
		}
		if (clip == nullptr) {
			br.status = BindingStatus::Failed;
			br.error = error;
			result.bindings.push_back(std::move(br));
			continue;
		}
		bindInput(fresh, c);
		slot.instrument = fresh;
		slot.clip = clip;
		slot.path = b.path;
		slot.kind = b.kind;
		slot.missing = missingSamples(fresh);
		br.status = BindingStatus::Loaded;
		br.missingSamples = slot.missing;
		if (!slot.missing.empty()) {
			br.error = missingText(slot.missing);
		}
		result.bindings.push_back(std::move(br));
	}
	setSetupFreezeContext();
	return result;
}

FxSongResult Engine::setFxSong(std::string_view fxSong) {
	FxSongResult result;
	result.path = normalisePath(fxSong);
	result.status = FxSongStatus::Failed;
	if (!isBooted()) {
		result.error = "engine is not booted";
		return result;
	}
	if (g.busy) {
		result.error = "busy: a Setup change or audition is running";
		return result;
	}
	if (sdRoutineLock) {
		result.error = "busy: the card routine is running";
		return result;
	}
	BusyScope busy;
	result = applyFxSong(fxSong);
	if (g.active) {
		setSetupFreezeContext();
	}
	return result;
}

AuditionResult Engine::audition(std::string_view pathIn, uint8_t note, uint8_t velocity, uint32_t milliseconds,
                                PresetKind kindIn) {
	AuditionResult result;
	if (!isBooted()) {
		result.error = "engine is not booted";
		return result;
	}
	if (g.busy) {
		result.error = "busy: a Setup change or audition is running";
		return result;
	}
	if (sdRoutineLock) {
		result.error = "busy: the card routine is running";
		return result;
	}
	const std::string path = normalisePath(pathIn);
	if (path.empty()) {
		result.error = "audition has no preset path";
		return result;
	}
	const PresetKind kind = detail::resolvePresetKind(path, kindIn);

	BusyScope busy;
	enterSetupMode(*this);
	// The same preset again keeps its instrument and channel, even when a Setup change has freed a higher channel
	// since: moving it would strand notes it still holds on the old channel. The next different preset takes the
	// highest free channel.
	if (g.audition.instrument == nullptr || g.audition.path != path || g.audition.kind != kind) {
		const int32_t channel = freeAuditionChannel();
		if (channel < 0) {
			result.error = "all 16 channels are bound or the editor's: no channel for the audition";
			return result;
		}
		releaseAudition();
		plat::setFreezeLoadedContext(path.c_str());
		std::string error;
		Instrument* fresh = loadInstrument(path, kind, &error);
		InstrumentClip* clip = fresh != nullptr ? link(fresh, &error) : nullptr;
		if (clip == nullptr) {
			setSetupFreezeContext();
			result.error = error;
			return result;
		}
		bindInput(fresh, channel);
		g.audition.instrument = fresh;
		g.audition.clip = clip;
		g.audition.path = path;
		g.audition.kind = kind;
		g.audition.missing = missingSamples(fresh);
		g.auditionChannel = channel;
		result.loaded = true;
	}
	result.ok = true;
	result.channel = g.auditionChannel + 1;
	result.missingSamples = g.audition.missing;
	if (!g.audition.missing.empty()) {
		result.error = missingText(g.audition.missing);
	}
	setSetupFreezeContext();
	injectNote(true, g.auditionChannel, note, velocity == 0 ? 1 : velocity);
	g.auditionLastNoteAt = plat::virtualSeconds();
	g.auditionNotes.push_back({plat::virtualSeconds() + milliseconds / 1000.0, note});
	return result;
}

bool Engine::unloadSetup(std::string_view loaded, std::string* error) {
	auto refuse = [error](const char* why) {
		if (error != nullptr) {
			*error = why;
		}
		return false;
	};
	if (!isBooted()) {
		return refuse("engine is not booted");
	}
	if (g.busy) {
		return refuse("busy: a Setup change or audition is running");
	}
	if (sdRoutineLock) {
		return refuse("busy: the card routine is running");
	}
	{
		BusyScope busy;
		// Every preset of the Setup, the audition and the ones still retiring: their notes stop now (no tails), and
		// each is freed as a binding's change frees it. A Kit yields once per row while it lets go of its drums.
		std::vector<std::pair<Instrument*, InstrumentClip*>> all;
		for (Bound& b : g.bound) {
			if (b.instrument != nullptr) {
				all.emplace_back(b.instrument, b.clip);
			}
		}
		if (g.audition.instrument != nullptr) {
			all.emplace_back(g.audition.instrument, g.audition.clip);
		}
		// The Editor sound goes too (E42). E44 writes it out first and loads it back after the Piece (spec-v2 §5.8).
		if (g.editor.instrument != nullptr) {
			all.emplace_back(g.editor.instrument, g.editor.clip);
		}
		for (const Retiring& r : g.retiring) {
			all.emplace_back(r.instrument, r.clip);
		}
		for (const auto& [instrument, clip] : all) {
			instrument->midiInput.clear(); // nothing plays them while the others are freed
		}
		for (const auto& [instrument, clip] : all) {
			freeLinked(instrument, clip);
		}
		// A Piece never plays under the FX song (spec §6.6): the next setSetup() reads it again.
		if (!g.fxSong.empty()) {
			detail::resetSongFx();
		}
	}
	// Not Setup mode any more: the next setSetup or audition enters it again (it frees whatever clips the song has
	// then, and puts session view back as the root UI). MIDI follow stays off. The editor channel is the GUI's, part
	// of the Setup it sends again.
	const bool hadEditor = g.editor.instrument != nullptr;
	g = State{};
	if (hadEditor) {
		detail::forgetEditorSound();
	}
	plat::setFreezeLoadedContext(std::string(loaded).c_str());
	return true;
}

SetupState Engine::setupState() const {
	SetupState s;
	s.active = g.active;
	for (int32_t c = 0; c < kMidiChannels; ++c) {
		if (g.bound[c].instrument != nullptr) {
			s.bindings.push_back({c + 1, g.bound[c].path, g.bound[c].kind});
		}
	}
	if (g.audition.instrument != nullptr) {
		s.auditionChannel = g.auditionChannel + 1;
		s.auditionPath = g.audition.path;
	}
	s.retiring = static_cast<int32_t>(g.retiring.size());
	s.fxSong = g.fxSong;
	s.editorChannelRequested = g.editorRequest;
	s.editorChannel = editorChannel() + 1;
	s.editorAllChannels = editorAllChannels();
	return s;
}

bool Engine::setupBusy() const {
	return g.busy;
}

} // namespace deluge::engine::core
