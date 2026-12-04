// The FX song (E36, spec §5): a song file's Song FX and tempo, read into the song the Setup plays in.
//
// Host code built from the firmware's own readers, as Song::readFromFile uses them for a song's song-level part:
// GlobalEffectable::readTagFromFile for the globalEffectable tags (delay, audioCompressor, sidechain, stutter, the
// filter modes, the mod FX type), GlobalEffectable::readParamsFromFile for songParams. The `reverb` block and the
// legacy `songCompressor` are read inline in Song::readFromFile, with no function of their own to call, so they are
// read here tag by tag as it reads them. It stops at the first clip or instrument tag: nothing of those is read, nothing loads.
//
// Traps (docs/implementation-notes.md, E36):
// - The live reverb is AudioEngine's, not the Song's: the Song's fields are pushed with getReverbParamsFromSong().
// - The file's sync levels count from its own inputTickMagnitude, and its tempo is ticks at that magnitude. Read into
//   the live song, a sync level converts through the live song's magnitude (as the firmware converts a preset's), and
//   the tempo is set as BPM, so a synced delay keeps its note length whatever magnitude the file was saved at.
// - Params are read without their automation (readAutomationUpToPos 0): the Setup's song never plays its timeline,
//   so the values the Deluge shows for a stopped song are what play.
#include "core/engine.h"
#include "core/engine_internal.h"

#include "definitions_cxx.hpp"
#include "dsp/reverb/reverb.hpp"
#include "generative/firmware/settings_tracker.h"
#include "gui/menu_item/integer_range.h"
#include "model/global_effectable/global_effectable.h"
#include "model/mod_controllable/filters/filter_config.h"
#include "model/song/song.h"
#include "modulation/params/param.h"
#include "modulation/params/param_set.h"
#include "processing/engines/audio_engine.h"
#include "storage/flash_storage.h"
#include "storage/storage_manager.h"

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
// would move the song's params), and which param the gold knobs edit.
bool notSongFx(const char* tag) {
	for (const char* name : {"midiKnobs", "modFXCurrentParam", "currentFilterType"}) {
		if (std::strcmp(tag, name) == 0) {
			return true;
		}
	}
	return false;
}

// Song::readFromFile's `reverb` block, into `song`'s reverb fields.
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

// Song::readFromFile's legacy `songCompressor` (files before c1.1 keep the master compressor there).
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

// Song::calculateBPM() for ticks of `timePerTimerTickBig` (32.32 samples) at tick magnitude `magnitude`.
float bpmOf(uint64_t timePerTimerTickBig, int32_t magnitude) {
	float timePerTimerTick = static_cast<float>(timePerTimerTickBig) / 4294967296.0f;
	if (magnitude > 0) {
		timePerTimerTick *= static_cast<float>(uint32_t{1} << magnitude);
	}
	float bpm = 110250.0f / timePerTimerTick;
	if (magnitude < 0) {
		bpm *= static_cast<float>(uint32_t{1} << -magnitude);
	}
	return bpm;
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

void pushReverb(Song* song) {
	AudioEngine::getReverbParamsFromSong(song);
	AudioEngine::reverbSidechain.syncType = SYNC_TYPE_EVEN; // as resetSongSettings(); song files don't hold it
	AudioEngine::mustUpdateReverbParamsBeforeNextRender = true;
}

} // namespace

namespace detail {

void resetSongFx() {
	Song* song = currentSong;
	// The Song constructor's reverb, sidechain, compressor and FX settings, pushed to the AudioEngine (Perform's own
	// reset of a song's non-param settings), then setupBlankSong()'s params and the default tempo.
	generative::firmware::resetSongSettings(*song, true);
	GlobalEffectable::initParams(&song->paramManager);
	song->setBPM(blankTempo(), false);
	pushReverb(song);
}

bool readFxSong(const std::string& path, std::string* error) {
	resetSongFx();
	FilePointer fp;
	if (!StorageManager::fileExists(path.c_str(), &fp)) {
		*error = "song not found on card image: " + path;
		return false;
	}
	if (StorageManager::openXMLFile(&fp, smDeserializer, "song") != Error::NONE) {
		*error = "not a song file (no <song>): " + path;
		return false;
	}
	Song* song = currentSong;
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
			reader.tryReadingFirmwareTagFromFile(tag, false);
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
		resetSongFx();
		*error = "reading the song failed (firmware error " + std::to_string(static_cast<int>(err)) + "): " + path;
		return false;
	}
	// Pre V1.2 files: an open filter's resonance goes back to 0 (Song::readFromFile).
	if (song_firmware_version < FirmwareVersion::official({1, 2, 0})) {
		song->globalEffectable.compensateVolumeForResonance(&song->paramManager);
	}
	if (hasTempo) {
		const float bpm = bpmOf(timePerTimerTick, magnitude);
		if (bpm > 0.0f && bpm < 100000.0f) {
			song->setBPM(bpm, false);
		}
	}
	pushReverb(song);
	return true;
}

std::string songFxSummary() {
	Song* song = currentSong;
	if (song == nullptr) {
		return {};
	}
	// Not through printf: in firmware-side code that is the firmware's own, whose %d negates INT_MIN (UB).
	std::string out;
	auto add = [&](const std::string& key, const char* format, auto value) {
		out += key + "=";
		using T = decltype(value);
		if constexpr (std::is_floating_point_v<T>) {
			out += fixed(static_cast<double>(value), format[2] - '0'); // "%.2f", "%.3f"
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
	add("bpm", "%.2f", static_cast<double>(song->calculateBPM()));
	add("reverb_model", "%d", static_cast<int>(song->model));
	add("reverb_room_size", "%.3f", static_cast<double>(song->reverbRoomSize));
	add("reverb_damping", "%.3f", static_cast<double>(song->reverbDamp));
	add("reverb_width", "%.3f", static_cast<double>(song->reverbWidth));
	add("reverb_hpf", "%.3f", static_cast<double>(song->reverbHPF));
	add("reverb_lpf", "%.3f", static_cast<double>(song->reverbLPF));
	add("reverb_pan", "%d", static_cast<int>(song->reverbPan));
	add("audio_engine_reverb_model", "%d", static_cast<int>(AudioEngine::reverb.getModel()));
	add("audio_engine_reverb_room_size", "%.3f", static_cast<double>(AudioEngine::reverb.getRoomSize()));
	add("audio_engine_reverb_damping", "%.3f", static_cast<double>(AudioEngine::reverb.getDamping()));
	add("audio_engine_reverb_width", "%.3f", static_cast<double>(AudioEngine::reverb.getWidth()));
	add("audio_engine_reverb_hpf", "%.3f", static_cast<double>(AudioEngine::reverb.getHPF()));
	add("audio_engine_reverb_lpf", "%.3f", static_cast<double>(AudioEngine::reverb.getLPF()));
	add("audio_engine_reverb_pan", "%d", static_cast<int>(AudioEngine::reverbPan));
	add("reverb_sidechain_volume", "%d", static_cast<int>(AudioEngine::reverbSidechainVolume));
	add("reverb_sidechain_shape", "%d", static_cast<int>(AudioEngine::reverbSidechainShape));
	add("reverb_sidechain_attack", "%d", static_cast<int>(AudioEngine::reverbSidechain.attack));
	add("reverb_sidechain_release", "%d", static_cast<int>(AudioEngine::reverbSidechain.release));
	add("reverb_sidechain_sync_file", "%d",
	    static_cast<int>(song->convertSyncLevelFromInternalValueToFileValue(AudioEngine::reverbSidechain.syncLevel)));
	add("delay_sync_file", "%d",
	    static_cast<int>(song->convertSyncLevelFromInternalValueToFileValue(g.delay.syncLevel)));
	add("delay_sync_type", "%d", static_cast<int>(g.delay.syncType));
	add("delay_ping_pong", "%d", g.delay.pingPong ? 1 : 0);
	add("delay_analog", "%d", g.delay.analog ? 1 : 0);
	add("sidechain_sync_file", "%d",
	    static_cast<int>(song->convertSyncLevelFromInternalValueToFileValue(g.sidechain.syncLevel)));
	add("sidechain_attack", "%d", static_cast<int>(g.sidechain.attack));
	add("sidechain_release", "%d", static_cast<int>(g.sidechain.release));
	add("lpf_mode", "%s", lpfTypeToString(g.lpfMode));
	add("hpf_mode", "%s", lpfTypeToString(g.hpfMode));
	add("filter_route", "%s", filterRouteToString(g.filterRoute));
	add("mod_fx_type", "%d", static_cast<int>(g.getModFXType()));
	add("clipping_amount", "%d", static_cast<int>(g.clippingAmount));
	add("compressor_threshold", "%d", static_cast<int>(g.compressor.getThreshold()));
	add("compressor_ratio", "%d", static_cast<int>(g.compressor.getRatio()));
	add("compressor_attack", "%d", static_cast<int>(g.compressor.getAttack()));
	add("compressor_release", "%d", static_cast<int>(g.compressor.getRelease()));
	add("compressor_sidechain", "%d", static_cast<int>(g.compressor.getSidechain()));
	add("compressor_blend", "%d", static_cast<int>(g.compressor.getBlend()));
	add("stutter_quantized", "%d", g.stutterConfig.quantized ? 1 : 0);
	add("stutter_reversed", "%d", g.stutterConfig.reversed ? 1 : 0);
	add("stutter_ping_pong", "%d", g.stutterConfig.pingPong ? 1 : 0);
	UnpatchedParamSet* set = song->paramManager.getUnpatchedParamSet();
	add("param_reverb_send", "%d", static_cast<int>(set->getValue(params::UNPATCHED_REVERB_SEND_AMOUNT)));
	add("param_delay_amount", "%d", static_cast<int>(set->getValue(params::UNPATCHED_DELAY_AMOUNT)));
	add("param_lpf_freq", "%d", static_cast<int>(set->getValue(params::UNPATCHED_LPF_FREQ)));
	add("param_lpf_res", "%d", static_cast<int>(set->getValue(params::UNPATCHED_LPF_RES)));
	add("param_hpf_freq", "%d", static_cast<int>(set->getValue(params::UNPATCHED_HPF_FREQ)));
	add("param_volume", "%d", static_cast<int>(set->getValue(params::UNPATCHED_VOLUME)));
	for (int32_t p = 0; p < set->getNumParams(); ++p) {
		add("param_" + std::to_string(p), "%d", static_cast<int>(set->getValue(p)));
	}
	// What an FX song leaves alone.
	add("root_note", "%d", static_cast<int>(song->key.rootNote));
	add("swing_amount", "%d", static_cast<int>(song->swingAmount));
	add("swing_interval", "%d", static_cast<int>(song->swingInterval));
	add("mod_knob_mode", "%d", static_cast<int>(g.modKnobMode));
	add("current_filter_type", "%d", static_cast<int>(g.currentFilterType));
	return out;
}

} // namespace detail

std::string Engine::songFxSummary() const {
	return isBooted() ? detail::songFxSummary() : std::string{};
}

} // namespace deluge::engine::core
