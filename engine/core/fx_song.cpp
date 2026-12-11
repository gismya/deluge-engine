// The FX song (E36, spec §5): a song file's Song FX and tempo, read into the song the Setup plays in.
//
// Host code built from the firmware's own readers, as Song::readFromFile uses them for a song's song-level part:
// GlobalEffectable::readTagFromFile for the globalEffectable tags (delay, audioCompressor, sidechain, stutter, the
// filter modes, the mod FX type), GlobalEffectable::readParamsFromFile for songParams. The `reverb` block and the
// legacy `songCompressor` are read inline in Song::readFromFile, with no function of their own to call, so they are
// read here tag by tag as it reads them. It stops at the first clip or instrument tag: nothing of those is read,
// nothing loads.
// readSongFxInto, readReverb, readLegacyCompressor, bpmOf and pushReverb are small host copies (spec-v2 §2) of
// Song::readFromFile (model/song/song.cpp), Song::calculateBPM (model/song/song.h) and
// AudioEngine::getReverbParamsFromSong (processing/engines/audio_engine.cpp), at firmware fc5aa8f67: the text-hash
// guard engine/core/fx_song_hashes.json (tools/startup_guard.py --copy fx-song) covers the firmware code each follows,
// and its note says what of Song::readFromFile it doesn't.
//
// The file is read into a scratch blank song, not the live one: reading yields on card reads, and the live song
// mustn't play half a change, or the blank defaults in between. Then every Song FX setting and param is copied onto
// the live song at once (settings only: the song delay keeps its buffer, the reverb its model unless the model
// changes), so what rings goes on through the new FX.
//
// Traps (docs/implementation-notes/, the notes tagged E36):
// - The live reverb is AudioEngine's, not the Song's: the Song's fields are pushed to it, and Reverb::setModel() is
//   called only when the model changes (it emplaces a fresh reverb even for the same model, cutting the tail).
// - The file's sync levels count from its own inputTickMagnitude, and its tempo is ticks at that magnitude. Read into
//   the live song, a sync level converts through the live song's magnitude (as the firmware converts a preset's), and
//   the tempo is set as BPM, so a synced delay keeps its note length whatever magnitude the file was saved at.
// - Params are read without their automation (readAutomationUpToPos 0): the Setup's song never plays its timeline,
//   so the values the Deluge shows for a stopped song are what play.
#include "core/engine.h"
#include "core/engine_internal.h"

#include "definitions_cxx.hpp"
#include "dsp/reverb/reverb.hpp"
#include "gui/menu_item/integer_range.h"
#include "model/global_effectable/global_effectable.h"
#include "model/mod_controllable/filters/filter_config.h"
#include "model/song/song.h"
#include "modulation/params/param.h"
#include "modulation/params/param_set.h"
#include "processing/engines/audio_engine.h"
#include "storage/flash_storage.h"
#include "storage/storage_manager.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <string>
#include <type_traits>

extern deluge::gui::menu_item::IntegerRange defaultTempoMenu;

namespace deluge::engine::core {

namespace {

namespace params = deluge::modulation::params;

// From here on a song file holds its clips and instruments: the reader stops.
bool endOfSongLevel(const char* tag) {
	for (const char* name :
	     {"instruments", "sessionClips", "tracks", "arrangementOnlyClips", "arrangementOnlyTracks"}) {
		if (std::strcmp(tag, name) == 0) {
			return true;
		}
	}
	return false;
}

// Song-level tags the globalEffectable reader would take that aren't Song FX: learned MIDI knobs (CCs from any input
// would move the song's params), and which filter the gold knobs edit (only the knob handlers read it).
// `modFXCurrentParam` is not among them: the mod FX play only while the param it names is above its minimum
// (GlobalEffectable::getActiveModFXType, every render), so a song chorus saved on DEPTH needs it.
bool notSongFx(const char* tag) {
	for (const char* name : {"midiKnobs", "currentFilterType"}) {
		if (std::strcmp(tag, name) == 0) {
			return true;
		}
	}
	return false;
}

// Song::readFromFile's `reverb` block (model/song/song.cpp, firmware fc5aa8f67), into `song`'s reverb fields.
void readReverb(Deserializer& reader, Song* song) {
	const char* tag;
	reader.match('{');
	while (*(tag = reader.readNextTagOrAttributeName())) {
		if (!std::strcmp(tag, "model")) {
			const int32_t model = reader.readTagOrAttributeValueInt();
			if (model >= 0 && model <= static_cast<int32_t>(dsp::Reverb::Model::DIGITAL)) {
				song->model = static_cast<dsp::Reverb::Model>(model);
			}
			reader.exitTag("model");
		}
		else if (!std::strcmp(tag, "roomSize")) {
			song->reverbRoomSize = static_cast<float>(reader.readTagOrAttributeValueInt()) / 2147483648u;
			reader.exitTag("roomSize");
		}
		else if (!std::strcmp(tag, "dampening")) {
			song->reverbDamp = static_cast<float>(reader.readTagOrAttributeValueInt()) / 2147483648u;
			reader.exitTag("dampening");
		}
		else if (!std::strcmp(tag, "width")) {
			int32_t width = reader.readTagOrAttributeValueInt();
			if (width == -2147483648) {
				width = 2147483647; // V2.1.0-beta1 and alphas saved it wrongly; the firmware fixes it on read
			}
			song->reverbWidth = static_cast<float>(width) / 2147483648u;
			reader.exitTag("width");
		}
		else if (!std::strcmp(tag, "hpf")) {
			song->reverbHPF = static_cast<float>(reader.readTagOrAttributeValueInt()) / 2147483648u;
			reader.exitTag("hpf");
		}
		else if (!std::strcmp(tag, "lpf")) {
			song->reverbLPF = static_cast<float>(reader.readTagOrAttributeValueInt()) / 2147483648u;
			reader.exitTag("lpf");
		}
		else if (!std::strcmp(tag, "pan")) {
			song->reverbPan = reader.readTagOrAttributeValueInt();
			reader.exitTag("pan");
		}
		else if (!std::strcmp(tag, "compressor")) {
			reader.match('{');
			while (*(tag = reader.readNextTagOrAttributeName())) {
				if (!std::strcmp(tag, "attack")) {
					song->reverbSidechainAttack = reader.readTagOrAttributeValueInt();
					reader.exitTag("attack");
				}
				else if (!std::strcmp(tag, "release")) {
					song->reverbSidechainRelease = reader.readTagOrAttributeValueInt();
					reader.exitTag("release");
				}
				else if (!std::strcmp(tag, "volume")) {
					song->reverbSidechainVolume = reader.readTagOrAttributeValueInt(); // below 0: AUTO
					reader.exitTag("volume");
				}
				else if (!std::strcmp(tag, "shape")) {
					song->reverbSidechainShape = reader.readTagOrAttributeValueInt();
					reader.exitTag("shape");
				}
				else if (!std::strcmp(tag, "syncLevel")) {
					const int32_t level =
					    song->convertSyncLevelFromFileValueToInternalValue(reader.readTagOrAttributeValueInt());
					song->reverbSidechainSync = static_cast<SyncLevel>(std::min<int32_t>(level, 9));
					reader.exitTag("syncLevel");
				}
				else {
					reader.exitTag(tag);
				}
			}
			reader.exitTag("compressor", true);
		}
		else {
			reader.exitTag(tag);
		}
	}
	reader.exitTag(nullptr, true);
}

// Song::readFromFile's legacy `songCompressor` (model/song/song.cpp, firmware fc5aa8f67; files before c1.1 keep the
// master compressor there).
void readLegacyCompressor(Deserializer& reader, Song* song) {
	RMSFeedbackCompressor& c = song->globalEffectable.compressor;
	const char* tag;
	while (*(tag = reader.readNextTagOrAttributeName())) {
		if (!std::strcmp(tag, "attack")) {
			c.setAttack(reader.readTagOrAttributeValueInt());
			reader.exitTag("attack");
		}
		else if (!std::strcmp(tag, "release")) {
			c.setRelease(reader.readTagOrAttributeValueInt());
			reader.exitTag("release");
		}
		else if (!std::strcmp(tag, "thresh")) {
			c.setThreshold(reader.readTagOrAttributeValueInt());
			reader.exitTag("thresh");
		}
		else if (!std::strcmp(tag, "ratio")) {
			c.setRatio(reader.readTagOrAttributeValueInt());
			reader.exitTag("ratio");
		}
		else if (!std::strcmp(tag, "compHPF")) {
			c.setSidechain(reader.readTagOrAttributeValueInt());
			reader.exitTag("compHPF");
		}
		else {
			reader.exitTag(tag);
		}
	}
	reader.exitTag("songCompressor");
}

// Song::calculateBPM(float) (model/song/song.h, firmware fc5aa8f67) for ticks of `timePerTimerTickBig` (32.32
// samples) at tick magnitude `magnitude`.
// A power of two by ldexp, not a shift: a malformed magnitude far outside [-31, 31] gives 0 or inf (refused by the
// caller's range check), not a shift of undefined width.
float bpmOf(uint64_t timePerTimerTickBig, int32_t magnitude) {
	const float timePerTimerTick = static_cast<float>(timePerTimerTickBig) / 4294967296.0f;
	return std::ldexp(110250.0f / timePerTimerTick, -std::clamp(magnitude, -64, 64));
}

// The blank song's tempo (Song::setupDefault: the default tempo menu's range, 120 to 120 unless the settings say
// otherwise; a range's low end, so it never draws a random number).
float blankTempo() {
	return static_cast<float>(defaultTempoMenu.lower);
}

// `value` with `decimals` digits after the point, rounded half away from zero ("0.900", "-1.50").
std::string fixed(double value, int decimals) {
	long long scale = 1;
	for (int i = 0; i < decimals; ++i) {
		scale *= 10;
	}
	const long long n = std::llround(value * static_cast<double>(scale));
	const long long whole = (n < 0 ? -n : n) / scale;
	std::string frac = std::to_string((n < 0 ? -n : n) % scale);
	if (frac.size() < static_cast<size_t>(decimals)) {
		frac.insert(0, static_cast<size_t>(decimals) - frac.size(), '0');
	}
	return (n < 0 ? "-" : "") + std::to_string(whole) + (decimals > 0 ? "." + frac : "");
}

// The editor changed the AudioEngine's reverb, not the Song's (spec-v2 §15): the Song still holds its own.
bool gReverbTried = false;

// The song's reverb into the AudioEngine's live one (AudioEngine::getReverbParamsFromSong(),
// processing/engines/audio_engine.cpp, firmware fc5aa8f67; but the model is set only when it changes:
// Reverb::setModel() emplaces a fresh, empty reverb even for the same model, which would cut its tail).
void pushReverb(Song* song) {
	gReverbTried = false;
	dsp::Reverb& reverb = AudioEngine::reverb;
	if (reverb.getModel() != song->model) {
		reverb.setModel(song->model);
	}
	reverb.setRoomSize(song->reverbRoomSize);
	reverb.setHPF(song->reverbHPF);
	reverb.setLPF(song->reverbLPF);
	reverb.setDamping(song->reverbDamp);
	reverb.setWidth(song->reverbWidth);
	AudioEngine::reverbPan = song->reverbPan;
	AudioEngine::reverbSidechainVolume = song->reverbSidechainVolume;
	AudioEngine::reverbSidechainShape = song->reverbSidechainShape;
	AudioEngine::reverbSidechain.attack = song->reverbSidechainAttack;
	AudioEngine::reverbSidechain.release = song->reverbSidechainRelease;
	AudioEngine::reverbSidechain.syncLevel = song->reverbSidechainSync;
	AudioEngine::reverbSidechain.syncType = SYNC_TYPE_EVEN; // as resetSongSettings(); song files don't hold it
	AudioEngine::mustUpdateReverbParamsBeforeNextRender = true;
}

// A blank song to read a song file's Song FX into, as setupBlankSong() and LoadSongUI make one (Song(), its unpatched
// params, GlobalEffectable::initParams), at the live song's tick magnitude so its sync levels convert as the live
// song's do. Its defaults are the blank song's Song FX. nullptr when out of memory.
Song* makeScratchSong(const Song& live) {
	void* memory = GeneralMemoryAllocator::get().allocMaxSpeed(sizeof(Song));
	if (memory == nullptr) {
		return nullptr;
	}
	Song* song = new (memory) Song();
	if (song->paramManager.setupUnpatched() != Error::NONE) {
		song->~Song();
		delugeDealloc(memory);
		return nullptr;
	}
	GlobalEffectable::initParams(&song->paramManager);
	song->insideWorldTickMagnitude = live.insideWorldTickMagnitude;
	song->insideWorldTickMagnitudeOffsetFromBPM = live.insideWorldTickMagnitudeOffsetFromBPM;
	return song;
}

void freeScratchSong(Song* song) {
	void* memory = dynamic_cast<void*>(song);
	song->~Song();
	delugeDealloc(memory);
}

// Reads `path`'s song-level part into `song` (a scratch song: it yields on card reads, and the live song mustn't play
// half of it). `bpm` gets the file's tempo, or stays as it was when the file has none. Follows Song::readFromFile
// (model/song/song.cpp, firmware fc5aa8f67): its tempo, songParams and pre-1.2 steps.
bool readSongFxInto(Song* song, const std::string& path, float* bpm, std::string* error) {
	FilePointer fp;
	if (!StorageManager::fileExists(path.c_str(), &fp)) {
		*error = "song not found on card image: " + path;
		return false;
	}
	if (StorageManager::openXMLFile(&fp, smDeserializer, "song") != Error::NONE) {
		*error = "couldn't open as a song file: " + path;
		return false;
	}
	XMLDeserializer& reader = smDeserializer;
	uint64_t timePerTimerTick = uint64_t{1} << 32; // Song::readFromFile's starting value
	bool hasTempo = false;                         // no tempo tag: the tempo stays the blank song's
	int32_t magnitude = FlashStorage::defaultMagnitude; // a new Song's, until the file says
	// Files from before the reverb models are Freeverb; newer ones name their model (Song::readFromFile).
	song->model = dsp::Reverb::Model::FREEVERB;
	Error err = Error::NONE;
	const char* tag;
	while (err == Error::NONE && *(tag = reader.readNextTagOrAttributeName())) {
		if (endOfSongLevel(tag)) {
			break;
		}
		if (!std::strcmp(tag, "reverb")) {
			readReverb(reader, song);
		}
		else if (!std::strcmp(tag, "timePerTimerTick")) {
			timePerTimerTick = (timePerTimerTick & 0xFFFFFFFFu)
			                   | (static_cast<uint64_t>(reader.readTagOrAttributeValueInt()) << 32);
			hasTempo = true;
			reader.exitTag("timePerTimerTick");
		}
		else if (!std::strcmp(tag, "timerTickFraction")) {
			timePerTimerTick = (timePerTimerTick & (uint64_t{0xFFFFFFFFu} << 32))
			                   | static_cast<uint32_t>(reader.readTagOrAttributeValueInt());
			hasTempo = true;
			reader.exitTag("timerTickFraction");
		}
		else if (!std::strcmp(tag, "inputTickMagnitude")) {
			magnitude = reader.readTagOrAttributeValueInt();
			reader.exitTag("inputTickMagnitude");
		}
		else if (!std::strcmp(tag, "songCompressor")) {
			readLegacyCompressor(reader, song);
		}
		else if (!std::strcmp(tag, "songParams")) {
			reader.match('{');
			GlobalEffectable::readParamsFromFile(reader, &song->paramManager, 0);
			reader.exitTag("songParams", true);
		}
		else if (!std::strcmp(tag, "firmwareVersion") || !std::strcmp(tag, "earliestCompatibleFirmware")) {
			// Too new a firmware (earliestCompatibleFirmware) closes the file and says so: the song doesn't apply.
			const Error result = reader.tryReadingFirmwareTagFromFile(tag, false);
			if (result != Error::NONE && result != Error::RESULT_TAG_UNUSED) {
				*error = "the song needs newer firmware (firmware error " + std::to_string(static_cast<int>(result))
				         + "): " + path;
				return false; // the reader closed the file
			}
			reader.exitTag(tag);
		}
		else if (notSongFx(tag)) {
			reader.exitTag(tag);
		}
		else {
			const Error result =
			    song->globalEffectable.readTagFromFile(reader, tag, &song->paramManager, 0, nullptr, song);
			if (result == Error::RESULT_TAG_UNUSED) {
				reader.exitTag(tag);
			}
			else if (result != Error::NONE) {
				err = result;
			}
		}
	}
	reader.closeWriter();
	if (err != Error::NONE) {
		*error = "reading the song failed (firmware error " + std::to_string(static_cast<int>(err)) + "): " + path;
		return false;
	}
	// Pre V1.2 files: an open filter's resonance goes back to 0 (Song::readFromFile).
	if (song_firmware_version < FirmwareVersion::official({1, 2, 0})) {
		song->globalEffectable.compensateVolumeForResonance(&song->paramManager);
	}
	if (hasTempo) {
		const float fileBpm = bpmOf(timePerTimerTick, magnitude);
		if (fileBpm > 0.0f && fileBpm < 100000.0f) {
			*bpm = fileBpm;
		}
	}
	return true;
}

// Every Song FX setting and param of `from` onto `to`, and the tempo, in one go (nothing here yields, so the live
// song never plays half of a change). Settings only: the delay keeps its buffer and the compressor its envelope, so
// what rings on goes through the new FX. Not taken: learned MIDI knobs and the filter the gold knobs edit.
void copySongFx(Song* from, Song* to, float bpm) {
	to->model = from->model;
	to->reverbRoomSize = from->reverbRoomSize;
	to->reverbDamp = from->reverbDamp;
	to->reverbWidth = from->reverbWidth;
	to->reverbHPF = from->reverbHPF;
	to->reverbLPF = from->reverbLPF;
	to->reverbPan = from->reverbPan;
	to->reverbSidechainVolume = from->reverbSidechainVolume;
	to->reverbSidechainShape = from->reverbSidechainShape;
	to->reverbSidechainAttack = from->reverbSidechainAttack;
	to->reverbSidechainRelease = from->reverbSidechainRelease;
	to->reverbSidechainSync = from->reverbSidechainSync;

	GlobalEffectableForSong& f = from->globalEffectable;
	GlobalEffectableForSong& t = to->globalEffectable;
	t.lpfMode = f.lpfMode;
	t.hpfMode = f.hpfMode;
	t.filterRoute = f.filterRoute;
	t.clippingAmount = f.clippingAmount;
	t.setModFXType(f.getModFXType());
	t.currentModFXParam = f.currentModFXParam; // which param switches the mod FX off at its minimum
	t.delay.pingPong = f.delay.pingPong;
	t.delay.analog = f.delay.analog;
	t.delay.syncLevel = f.delay.syncLevel;
	t.delay.syncType = f.delay.syncType;
	t.sidechain.cloneFrom(&f.sidechain);
	t.stutterConfig = f.stutterConfig;
	t.compressor.setAttack(f.compressor.getAttack());
	t.compressor.setRelease(f.compressor.getRelease());
	t.compressor.setThreshold(f.compressor.getThreshold());
	t.compressor.setRatio(f.compressor.getRatio());
	t.compressor.setSidechain(f.compressor.getSidechain());
	t.compressor.setBlend(f.compressor.getBlend());

	UnpatchedParamSet* in = from->paramManager.getUnpatchedParamSet();
	UnpatchedParamSet* out = to->paramManager.getUnpatchedParamSet();
	for (int32_t p = 0; p < out->getNumParams() && p < in->getNumParams(); ++p) {
		if (p != params::UNPATCHED_TEMPO) { // setBPM() sets it with the ticks
			out->params[p].setCurrentValueBasicForSetup(in->getValue(p));
		}
	}
	to->setBPM(bpm, false);
	pushReverb(to);
}

// The blank song's Song FX, or `path`'s on top of them, onto the current song. A song that doesn't read leaves the
// blank song's (false, with why).
bool applySongFx(const std::string& path, std::string* error) {
	Song* live = currentSong;
	Song* scratch = makeScratchSong(*live);
	if (scratch == nullptr) {
		*error = "out of memory for the song's FX";
		return false;
	}
	float bpm = blankTempo();
	bool ok = true;
	if (!path.empty()) {
		ok = readSongFxInto(scratch, path, &bpm, error);
		if (!ok) { // the defaults, not a half-read song
			freeScratchSong(scratch);
			scratch = makeScratchSong(*live);
			bpm = blankTempo();
			if (scratch == nullptr) {
				return false;
			}
		}
	}
	copySongFx(scratch, live, bpm);
	freeScratchSong(scratch); // yields (~Song runs the audio routine): the live song has its new FX by then
	return ok;
}

} // namespace

namespace detail {

void markSongReverbTried() {
	gReverbTried = true;
}

void restoreSongReverb() {
	if (gReverbTried && currentSong != nullptr) {
		pushReverb(currentSong);
	}
}

void resetSongFx() {
	std::string unused;
	applySongFx({}, &unused);
}

bool readFxSong(const std::string& path, std::string* error) {
	return applySongFx(path, error);
}

std::string songFxSummary() {
	Song* song = currentSong;
	if (song == nullptr) {
		return {};
	}
	// Not through printf: in firmware-side code that is the firmware's own, whose %d negates INT_MIN (UB).
	std::string out;
	auto add = [&](const std::string& key, auto value, int decimals = 3) {
		out += key + "=";
		using T = decltype(value);
		if constexpr (std::is_floating_point_v<T>) {
			out += fixed(static_cast<double>(value), decimals);
		}
		else if constexpr (std::is_integral_v<T>) {
			out += std::to_string(static_cast<long long>(value));
		}
		else {
			out += value;
		}
		out += '\n';
	};
	GlobalEffectableForSong& g = song->globalEffectable;
	add("bpm", static_cast<double>(song->calculateBPM()), 2);
	add("reverb_model", static_cast<int>(song->model));
	add("reverb_room_size", static_cast<double>(song->reverbRoomSize));
	add("reverb_damping", static_cast<double>(song->reverbDamp));
	add("reverb_width", static_cast<double>(song->reverbWidth));
	add("reverb_hpf", static_cast<double>(song->reverbHPF));
	add("reverb_lpf", static_cast<double>(song->reverbLPF));
	add("reverb_pan", static_cast<int>(song->reverbPan));
	add("audio_engine_reverb_model", static_cast<int>(AudioEngine::reverb.getModel()));
	add("audio_engine_reverb_room_size", static_cast<double>(AudioEngine::reverb.getRoomSize()));
	add("audio_engine_reverb_damping", static_cast<double>(AudioEngine::reverb.getDamping()));
	add("audio_engine_reverb_width", static_cast<double>(AudioEngine::reverb.getWidth()));
	add("audio_engine_reverb_hpf", static_cast<double>(AudioEngine::reverb.getHPF()));
	add("audio_engine_reverb_lpf", static_cast<double>(AudioEngine::reverb.getLPF()));
	add("audio_engine_reverb_pan", static_cast<int>(AudioEngine::reverbPan));
	add("reverb_sidechain_volume", static_cast<int>(AudioEngine::reverbSidechainVolume));
	add("reverb_sidechain_shape", static_cast<int>(AudioEngine::reverbSidechainShape));
	add("reverb_sidechain_attack", static_cast<int>(AudioEngine::reverbSidechain.attack));
	add("reverb_sidechain_release", static_cast<int>(AudioEngine::reverbSidechain.release));
	add("reverb_sidechain_sync_file",
	    static_cast<int>(song->convertSyncLevelFromInternalValueToFileValue(AudioEngine::reverbSidechain.syncLevel)));
	add("delay_sync_file", static_cast<int>(song->convertSyncLevelFromInternalValueToFileValue(g.delay.syncLevel)));
	add("delay_sync_type", static_cast<int>(g.delay.syncType));
	add("delay_ping_pong", g.delay.pingPong ? 1 : 0);
	add("delay_analog", g.delay.analog ? 1 : 0);
	add("sidechain_sync_file",
	    static_cast<int>(song->convertSyncLevelFromInternalValueToFileValue(g.sidechain.syncLevel)));
	add("sidechain_attack", static_cast<int>(g.sidechain.attack));
	add("sidechain_release", static_cast<int>(g.sidechain.release));
	add("lpf_mode", lpfTypeToString(g.lpfMode));
	add("hpf_mode", lpfTypeToString(g.hpfMode));
	add("filter_route", filterRouteToString(g.filterRoute));
	add("mod_fx_type", static_cast<int>(g.getModFXType()));
	add("mod_fx_param", static_cast<int>(g.currentModFXParam));
	add("clipping_amount", static_cast<int>(g.clippingAmount));
	add("compressor_threshold", static_cast<int>(g.compressor.getThreshold()));
	add("compressor_ratio", static_cast<int>(g.compressor.getRatio()));
	add("compressor_attack", static_cast<int>(g.compressor.getAttack()));
	add("compressor_release", static_cast<int>(g.compressor.getRelease()));
	add("compressor_sidechain", static_cast<int>(g.compressor.getSidechain()));
	add("compressor_blend", static_cast<int>(g.compressor.getBlend()));
	add("stutter_quantized", g.stutterConfig.quantized ? 1 : 0);
	add("stutter_reversed", g.stutterConfig.reversed ? 1 : 0);
	add("stutter_ping_pong", g.stutterConfig.pingPong ? 1 : 0);
	UnpatchedParamSet* set = song->paramManager.getUnpatchedParamSet();
	add("param_reverb_send", static_cast<int>(set->getValue(params::UNPATCHED_REVERB_SEND_AMOUNT)));
	add("param_delay_amount", static_cast<int>(set->getValue(params::UNPATCHED_DELAY_AMOUNT)));
	add("param_lpf_freq", static_cast<int>(set->getValue(params::UNPATCHED_LPF_FREQ)));
	add("param_lpf_res", static_cast<int>(set->getValue(params::UNPATCHED_LPF_RES)));
	add("param_hpf_freq", static_cast<int>(set->getValue(params::UNPATCHED_HPF_FREQ)));
	add("param_volume", static_cast<int>(set->getValue(params::UNPATCHED_VOLUME)));
	for (int32_t p = 0; p < set->getNumParams(); ++p) {
		add("param_" + std::to_string(p), static_cast<int>(set->getValue(p)));
	}
	// What an FX song leaves alone.
	add("root_note", static_cast<int>(song->key.rootNote));
	add("swing_amount", static_cast<int>(song->swingAmount));
	add("swing_interval", static_cast<int>(song->swingInterval));
	add("mod_knob_mode", static_cast<int>(g.modKnobMode));
	add("current_filter_type", static_cast<int>(g.currentFilterType));
	return out;
}

} // namespace detail

std::string Engine::songFxSummary() const {
	return isBooted() ? detail::songFxSummary() : std::string{};
}

} // namespace deluge::engine::core
