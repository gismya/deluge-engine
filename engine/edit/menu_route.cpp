// The menu route (E43, spec-v2 §5.4, §5.5). See menu_route.h.
//
// Each menu-item class the catalogue routes through the menu has a codec here, chosen by the class the table declares
// the item with (no RTTI). A codec knows three things about its class and nothing more:
// - read: the stored value, from the firmware's fields, as the preset writer writes it (Sound::writeToFile,
//   ModControllableAudio::writeAttributesToFile/writeTagsToFile, ArpeggiatorSettings::writeCommonParamsToFile). Not
//   through readCurrentValue(): several items show a rounded value (the compressor knobs, the sidechain's rate
//   tables, Max Voices past 16, the phases), and an item the menu hides refuses a session.
// - toMenu: the item's own value for a stored value (an option index, a knob position, cents), or why there is none.
// - fromMenu (choices only): the stored value of an option index, for the options the item offers now.
// Writing is always the item's own: SoundEditor::setup on it, setValue, selectEncoderAction, so its writeCurrentValue
// runs with its kill rules, patching redos and knob swaps. No writeCurrentValue body is copied here (spec-v2 §5.4).
#define CATALOGUE_DECLARATIONS
#include "edit/catalogue.g.inc"
#undef CATALOGUE_DECLARATIONS

#include "edit/menu_route.h"

#include "definitions_cxx.hpp"
#include "gui/menu_item/value_scaling.h"
#include "gui/ui/sound_editor.h"
#include "gui/ui/ui.h"
#include "gui/views/instrument_clip_view.h"
#include "model/clip/instrument_clip.h"
#include "model/drum/drum.h"
#include "model/instrument/kit.h"
#include "model/mod_controllable/filters/filter_config.h"
#include "model/song/song.h"
#include "model/sync.h"
#include "modulation/arpeggiator.h"
#include "processing/sound/sound.h"
#include "processing/source.h"
#include "util/functions.h"
#include "util/lookuptables/lookuptables.h"

#include <algorithm>
#include <charconv>
#include <cstring>
#include <iterator>
#include <string_view>
#include <type_traits>

namespace deluge::engine::edit {

namespace {

namespace mi = deluge::gui::menu_item;
using core::EditValue;
using core::OptionChoice;

struct Ctx {
	Sound* sound;
	InstrumentClip* clip;
	int32_t source;
	std::string_view name;
	ModControllableAudio* mca; // the effects' owner: the sound, or the Kit (Kit FX, E52)
	ArpeggiatorSettings* arpSettings;
	const MenuTarget* target;

	Source& src() const { return sound->sources[source]; }
	// A Synth's writer takes the clip's (edit-findings §3); a drum's are its own (E52).
	ArpeggiatorSettings& arp() const { return *arpSettings; }
};

// The item's value for a wanted stored value, or why there is none.
struct MenuValue {
	bool ok = false;
	int32_t value = 0;
	std::string why;
};

MenuValue menuValue(int64_t v) {
	return {true, static_cast<int32_t>(v), {}};
}

MenuValue refuse(std::string why) {
	return {false, 0, std::move(why)};
}

constexpr const char* kNotOffered = "not one of the options the menu offers now";

MenuValue needNumber(const EditValue& want) {
	return want.isText ? refuse("wrong value type: a number") : menuValue(0);
}

int32_t clamp32(int64_t v, int64_t lo, int64_t hi) {
	return static_cast<int32_t>(std::clamp(v, lo, hi));
}

// A stored number that is the option's index (a Selection of 0..size-1).
MenuValue indexOption(const EditValue& want, size_t size) {
	if (want.isText) {
		return refuse("wrong value type: a number");
	}
	if (want.number < 0 || want.number >= static_cast<int64_t>(size)) {
		return refuse(kNotOffered);
	}
	return menuValue(want.number);
}

// A stored string the firmware's own string functions name, whose enum value is the option's index (through `index`).
template <class E>
MenuValue textOption(const EditValue& want, E (*fromString)(const char*), const char* (*toString)(E), size_t size,
                     int32_t (*index)(E, const Ctx&), const Ctx& c) {
	if (!want.isText) {
		return refuse("wrong value type: the stored string");
	}
	const E e = fromString(want.text.c_str());
	if (want.text != toString(e)) {
		return refuse("wrong value: no option stores \"" + want.text + "\"");
	}
	const int32_t i = index(e, c);
	if (i < 0 || i >= static_cast<int32_t>(size)) {
		return refuse(kNotOffered);
	}
	return menuValue(i);
}

template <class E>
int32_t sameIndex(E e, const Ctx&) {
	return static_cast<int32_t>(e);
}

// `<a>:<b>`, two integers.
bool parsePair(const std::string& text, int32_t* a, int32_t* b) {
	const char* p = text.data();
	const char* end = p + text.size();
	auto r = std::from_chars(p, end, *a);
	if (r.ec != std::errc{} || r.ptr == end || *r.ptr != ':') {
		return false;
	}
	r = std::from_chars(r.ptr + 1, end, *b);
	return r.ec == std::errc{} && r.ptr == end;
}

std::string pairText(int64_t a, int64_t b) {
	return std::to_string(a) + ":" + std::to_string(b);
}

// ---- Syncs: `<syncType>:<syncLevel>` with the file's values (the level relative to the song, as the writer writes
// it: Song::convertSyncLevelFromInternalValueToFileValue).

EditValue syncText(SyncType type, SyncLevel level) {
	return EditValue::ofText(pairText(static_cast<int32_t>(type),
	                                  currentSong->convertSyncLevelFromInternalValueToFileValue(level)));
}

MenuValue syncOption(mi::SyncLevel& item, const EditValue& want) {
	int32_t type = 0;
	int32_t fileLevel = 0;
	if (!want.isText || !parsePair(want.text, &type, &fileLevel)) {
		return refuse("wrong value: a sync is \"<syncType>:<syncLevel>\"");
	}
	if (type != SYNC_TYPE_EVEN && type != SYNC_TYPE_TRIPLET && type != SYNC_TYPE_DOTTED) {
		return refuse("wrong value: syncType is 0, 10 or 19");
	}
	if (fileLevel < 0) {
		return refuse("wrong value: syncLevel is 0 (off) or more");
	}
	const int32_t level = currentSong->convertSyncLevelFromFileValueToInternalValue(fileLevel);
	if (level == 0 && type != SYNC_TYPE_EVEN) {
		return refuse("wrong value: off is \"0:0\"");
	}
	const int32_t i = item.syncTypeAndLevelToMenuOption(static_cast<SyncType>(type), static_cast<SyncLevel>(level));
	if (i < 0 || i >= static_cast<int32_t>(item.size())) {
		return refuse(kNotOffered);
	}
	return menuValue(i);
}

EditValue syncFromMenu(int32_t i) {
	return syncText(syncValueToSyncType(i), syncValueToSyncLevel(i));
}

// ---- Transposes: one item, two Settings (`transpose` and `cents`); the item's value is semitones * 100 + cents.

bool isCents(std::string_view name) {
	return name == "cents" || name.ends_with(".cents");
}

MenuValue transposeOption(const Ctx& c, const EditValue& want, int32_t transpose, int32_t cents) {
	if (want.isText) {
		return refuse("wrong value type: a number");
	}
	if (isCents(c.name)) {
		cents = clamp32(want.number, -50, 49);
	}
	else {
		transpose = clamp32(want.number, -96, 96);
	}
	return menuValue(std::clamp(computeCurrentValueForTranspose(transpose, cents), -9600, 9600));
}

EditValue transposeRead(const Ctx& c, int32_t transpose, int32_t cents) {
	return EditValue::ofNumber(isCents(c.name) ? cents : transpose);
}

// ---- The codecs, one per menu-item class. `known` marks a class the menu route sets; `toggle` an item whose value
// is a bool (Toggle: selectEncoderAction(offset) sets offset > 0).

template <class C>
struct Codec {
	static constexpr bool known = false;
};

#define CODEC(cls) template <> struct Codec<cls>
#define KNOWN static constexpr bool known = true

CODEC(mi::SynthModeSelection) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofText(synthModeToString(c.sound->synthMode)); }
	static MenuValue toMenu(const Ctx& c, mi::SynthModeSelection& item, const EditValue& want) {
		return textOption<SynthMode>(want, stringToSynthMode, synthModeToString, item.size(), sameIndex, c);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) {
		return EditValue::ofText(synthModeToString(static_cast<SynthMode>(i)));
	}
};

CODEC(mi::MasterTranspose) {
	KNOWN;
	static EditValue read(const Ctx& c) { return transposeRead(c, c.sound->transpose, c.sound->cents); }
	static MenuValue toMenu(const Ctx& c, mi::MasterTranspose&, const EditValue& want) {
		return transposeOption(c, want, c.sound->transpose, c.sound->cents);
	}
};

// The oscillator's own transpose; a Sample oscillator's item writes its first multisample range's (sample/transpose.h).
bool transposeOnRange(const Ctx& c) {
	Source& s = c.src();
	return s.ranges.getNumElements() != 0 && c.sound->getSynthMode() != SynthMode::FM && s.oscType == OscType::SAMPLE;
}

CODEC(mi::sample::Transpose) {
	KNOWN;
	static void current(const Ctx& c, int32_t* transpose, int32_t* cents) {
		if (transposeOnRange(c)) {
			const auto* range = static_cast<MultisampleRange*>(c.src().ranges.getElement(0));
			*transpose = range->sampleHolder.transpose;
			*cents = range->sampleHolder.cents;
		}
		else {
			*transpose = c.src().transpose;
			*cents = c.src().cents;
		}
	}
	static EditValue read(const Ctx& c) {
		int32_t t = 0;
		int32_t ct = 0;
		current(c, &t, &ct);
		return transposeRead(c, t, ct);
	}
	static MenuValue toMenu(const Ctx& c, mi::sample::Transpose&, const EditValue& want) {
		int32_t t = 0;
		int32_t ct = 0;
		current(c, &t, &ct);
		return transposeOption(c, want, t, ct);
	}
};

CODEC(mi::modulator::Transpose) {
	KNOWN;
	static EditValue read(const Ctx& c) {
		return transposeRead(c, c.sound->modulatorTranspose[c.source], c.sound->modulatorCents[c.source]);
	}
	static MenuValue toMenu(const Ctx& c, mi::modulator::Transpose&, const EditValue& want) {
		return transposeOption(c, want, c.sound->modulatorTranspose[c.source], c.sound->modulatorCents[c.source]);
	}
};

// The arpeggiator (the clip's settings).
CODEC(mi::arpeggiator::Mode) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofText(arpModeToString(c.arp().mode)); }
	static MenuValue toMenu(const Ctx& c, mi::arpeggiator::Mode& item, const EditValue& want) {
		return textOption<ArpMode>(want, stringToArpMode, arpModeToString, item.size(), sameIndex, c);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) {
		return EditValue::ofText(arpModeToString(static_cast<ArpMode>(i)));
	}
};

CODEC(mi::arpeggiator::Sync) {
	KNOWN;
	static EditValue read(const Ctx& c) { return syncText(c.arp().syncType, c.arp().syncLevel); }
	static MenuValue toMenu(const Ctx&, mi::arpeggiator::Sync& item, const EditValue& want) {
		return syncOption(item, want);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) { return syncFromMenu(i); }
};

CODEC(mi::arpeggiator::Octaves) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.arp().numOctaves); }
	static MenuValue toMenu(const Ctx&, mi::arpeggiator::Octaves&, const EditValue& want) {
		return want.isText ? needNumber(want) : menuValue(clamp32(want.number, 1, 8));
	}
};

CODEC(mi::arpeggiator::StepRepeat) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.arp().numStepRepeats); }
	static MenuValue toMenu(const Ctx&, mi::arpeggiator::StepRepeat&, const EditValue& want) {
		return want.isText ? needNumber(want) : menuValue(clamp32(want.number, 1, 8));
	}
};

CODEC(mi::arpeggiator::OctaveMode) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofText(arpOctaveModeToString(c.arp().octaveMode)); }
	static MenuValue toMenu(const Ctx& c, mi::arpeggiator::OctaveMode& item, const EditValue& want) {
		return textOption<ArpOctaveMode>(want, stringToArpOctaveMode, arpOctaveModeToString, item.size(), sameIndex,
		                                 c);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) {
		return EditValue::ofText(arpOctaveModeToString(static_cast<ArpOctaveMode>(i)));
	}
};

CODEC(mi::arpeggiator::NoteMode) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofText(arpNoteModeToString(c.arp().noteMode)); }
	static MenuValue toMenu(const Ctx& c, mi::arpeggiator::NoteMode& item, const EditValue& want) {
		return textOption<ArpNoteMode>(want, stringToArpNoteMode, arpNoteModeToString, item.size(), sameIndex, c);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) {
		return EditValue::ofText(arpNoteModeToString(static_cast<ArpNoteMode>(i)));
	}
};

CODEC(mi::arpeggiator::ArpMpeVelocity) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofText(arpMpeModSourceToString(c.arp().mpeVelocity)); }
	static MenuValue toMenu(const Ctx& c, mi::arpeggiator::ArpMpeVelocity& item, const EditValue& want) {
		return textOption<ArpMpeModSource>(want, stringToArpMpeModSource, arpMpeModSourceToString, item.size(),
		                                   sameIndex, c);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) {
		return EditValue::ofText(arpMpeModSourceToString(static_cast<ArpMpeModSource>(i)));
	}
};

CODEC(mi::randomizer::RandomizerLock) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.arp().randomizerLock ? 1 : 0); }
	static MenuValue toMenu(const Ctx&, mi::randomizer::RandomizerLock& item, const EditValue& want) {
		return indexOption(want, item.size());
	}
	static EditValue fromMenu(const Ctx&, int32_t i) { return EditValue::ofNumber(i); }
};

// The compressor's knobs: the stored value is the knob position << 24; the menu's 128 writes 127 << 24 (Blend:
// ONE_Q31), and reads stored >> 24.
template <class C>
struct CompressorCodec {
	KNOWN;
	static MenuValue toMenu(const Ctx&, C&, const EditValue& want) {
		if (want.isText) {
			return needNumber(want);
		}
		const int64_t v = std::clamp<int64_t>(want.number, 0, 0x7FFFFFFF);
		return menuValue(v == 0x7FFFFFFF ? kMaxKnobPos : v >> 24);
	}
};
CODEC(mi::audio_compressor::Attack) : CompressorCodec<mi::audio_compressor::Attack> {
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.mca->compressor.getAttack()); }
};
CODEC(mi::audio_compressor::Release) : CompressorCodec<mi::audio_compressor::Release> {
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.mca->compressor.getRelease()); }
};
CODEC(mi::audio_compressor::Ratio) : CompressorCodec<mi::audio_compressor::Ratio> {
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.mca->compressor.getRatio()); }
};
CODEC(mi::audio_compressor::SideHPF) : CompressorCodec<mi::audio_compressor::SideHPF> {
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.mca->compressor.getSidechain()); }
};
CODEC(mi::audio_compressor::Blend) : CompressorCodec<mi::audio_compressor::Blend> {
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.mca->compressor.getBlend()); }
};

// Filter modes: the LPF menu lists the LPF modes then Off; the HPF menu the modes from SVF band on (filter/info.h's
// getModeValue and setModeForModControllable, read here only to number the options).
bool isHpf(const Ctx& c) {
	return c.name == "hpfMode";
}

int32_t filterIndex(FilterMode m, const Ctx& c) {
	const auto v = static_cast<int32_t>(m);
	if (isHpf(c)) {
		return v - kFirstHPFMode;
	}
	if (m == FilterMode::OFF) {
		return kNumLPFModes;
	}
	return v < kNumLPFModes ? v : -1;
}

CODEC(mi::filter::FilterModeSelection) {
	KNOWN;
	static EditValue read(const Ctx& c) {
		return EditValue::ofText(lpfTypeToString(isHpf(c) ? c.mca->hpfMode : c.mca->lpfMode));
	}
	static MenuValue toMenu(const Ctx& c, mi::filter::FilterModeSelection& item, const EditValue& want) {
		return textOption<FilterMode>(want, stringToLPFType, lpfTypeToString, item.size(), filterIndex, c);
	}
	static EditValue fromMenu(const Ctx& c, int32_t i) {
		FilterMode m = FilterMode::OFF;
		if (isHpf(c)) {
			m = static_cast<FilterMode>(i + kFirstHPFMode);
		}
		else if (i < kNumLPFModes) {
			m = static_cast<FilterMode>(i);
		}
		return EditValue::ofText(lpfTypeToString(m));
	}
};

CODEC(mi::FilterRouting) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofText(filterRouteToString(c.mca->filterRoute)); }
	static MenuValue toMenu(const Ctx& c, mi::FilterRouting& item, const EditValue& want) {
		return textOption<FilterRoute>(want, stringToFilterRoute, filterRouteToString, item.size(), sameIndex, c);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) {
		return EditValue::ofText(filterRouteToString(static_cast<FilterRoute>(i)));
	}
};

// FX.
CODEC(mi::delay::PingPong) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.mca->delay.pingPong ? 1 : 0); }
	static MenuValue toMenu(const Ctx&, mi::delay::PingPong& item, const EditValue& want) {
		return indexOption(want, item.size());
	}
	static EditValue fromMenu(const Ctx&, int32_t i) { return EditValue::ofNumber(i); }
};

CODEC(mi::delay::Analog) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.mca->delay.analog ? 1 : 0); }
	static MenuValue toMenu(const Ctx&, mi::delay::Analog& item, const EditValue& want) {
		return indexOption(want, item.size());
	}
	static EditValue fromMenu(const Ctx&, int32_t i) { return EditValue::ofNumber(i); }
};

CODEC(mi::delay::Sync) {
	KNOWN;
	static EditValue read(const Ctx& c) { return syncText(c.mca->delay.syncType, c.mca->delay.syncLevel); }
	static MenuValue toMenu(const Ctx&, mi::delay::Sync& item, const EditValue& want) { return syncOption(item, want); }
	static EditValue fromMenu(const Ctx&, int32_t i) { return syncFromMenu(i); }
};

// Stutter direction: `<reverse>:<pingPong>`. A Sound's menu lists Use Song Settings first (not in the preset), then
// the four directions in StutterDirection::Direction's order.
CODEC(mi::stutter::StutterDirection) {
	KNOWN;
	static EditValue read(const Ctx& c) {
		return EditValue::ofText(pairText(c.mca->stutterConfig.reversed ? 1 : 0, c.mca->stutterConfig.pingPong ? 1 : 0));
	}
	static MenuValue toMenu(const Ctx&, mi::stutter::StutterDirection& item, const EditValue& want) {
		int32_t reversed = 0;
		int32_t pingPong = 0;
		if (!want.isText || !parsePair(want.text, &reversed, &pingPong) || (reversed & ~1) != 0 || (pingPong & ~1) != 0) {
			return refuse("wrong value: \"<reverse>:<pingPong>\", each 0 or 1");
		}
		using D = mi::stutter::StutterDirection;
		const int32_t d = reversed != 0 ? (pingPong != 0 ? D::REVERSED_PING_PONG : D::REVERSED)
		                                : (pingPong != 0 ? D::FORWARD_PING_PONG : D::FORWARD);
		return d < static_cast<int32_t>(item.size()) ? menuValue(d) : refuse(kNotOffered);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) {
		using D = mi::stutter::StutterDirection;
		if (i == D::USE_SONG_STUTTER) {
			return EditValue::ofText(""); // not a preset value: left out of the options
		}
		return EditValue::ofText(pairText(i == D::REVERSED || i == D::REVERSED_PING_PONG,
		                                  i == D::FORWARD_PING_PONG || i == D::REVERSED_PING_PONG));
	}
};

CODEC(mi::stutter::QuantizedStutter) {
	KNOWN;
	static constexpr bool toggle = true;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.mca->stutterConfig.quantized ? 1 : 0); }
	static MenuValue toMenu(const Ctx&, mi::stutter::QuantizedStutter&, const EditValue& want) {
		return indexOption(want, 2);
	}
};

CODEC(mi::mod_fx::Type) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofText(fxTypeToString(c.mca->modFXType_)); }
	static MenuValue toMenu(const Ctx& c, mi::mod_fx::Type& item, const EditValue& want) {
		return textOption<ModFXType>(want, stringToFXType, fxTypeToString, item.size(), sameIndex, c);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) {
		return EditValue::ofText(fxTypeToString(static_cast<ModFXType>(i)));
	}
};

CODEC(mi::fx::Clipping) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.mca->clippingAmount); }
	static MenuValue toMenu(const Ctx&, mi::fx::Clipping&, const EditValue& want) {
		return want.isText ? needNumber(want) : menuValue(clamp32(want.number, 0, 15));
	}
};

// The Sound's sidechain: the file stores the rate table's value (<< 2 attack, << 3 release); the menu shows the
// table index nearest it (getLookupIndexFromValue, as readCurrentValue does).
CODEC(mi::sidechain::Attack) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.mca->sidechain.attack); }
	static MenuValue toMenu(const Ctx&, mi::sidechain::Attack&, const EditValue& want) {
		if (want.isText) {
			return needNumber(want);
		}
		return menuValue(getLookupIndexFromValue(clamp32(want.number, 0, INT32_MAX) >> 2, attackRateTable, 50));
	}
};

CODEC(mi::sidechain::Release) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.mca->sidechain.release); }
	static MenuValue toMenu(const Ctx&, mi::sidechain::Release&, const EditValue& want) {
		if (want.isText) {
			return needNumber(want);
		}
		return menuValue(getLookupIndexFromValue(clamp32(want.number, 0, INT32_MAX) >> 3, releaseRateTable, 50));
	}
};

CODEC(mi::sidechain::Sync) {
	KNOWN;
	static EditValue read(const Ctx& c) { return syncText(c.mca->sidechain.syncType, c.mca->sidechain.syncLevel); }
	static MenuValue toMenu(const Ctx&, mi::sidechain::Sync& item, const EditValue& want) {
		return syncOption(item, want);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) { return syncFromMenu(i); }
};

// Oscillators. The second oscillator's menu has no DX7 option (osc/type.h's mayUseDx), so its options past DX7 sit
// one lower. With no input plugged in, the menu offers one Input option where Input (left) is.
int32_t oscIndex(OscType t, const Ctx& c) {
	auto v = static_cast<int32_t>(t);
	if (c.source != 0) {
		if (t == OscType::DX7) {
			return -1;
		}
		if (v > static_cast<int32_t>(OscType::DX7)) {
			--v;
		}
	}
	return v;
}

CODEC(mi::osc::Type) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofText(oscTypeToString(c.src().oscType)); }
	static MenuValue toMenu(const Ctx& c, mi::osc::Type& item, const EditValue& want) {
		return textOption<OscType>(want, stringToOscType, oscTypeToString, item.size(), oscIndex, c);
	}
	static EditValue fromMenu(const Ctx& c, int32_t i) {
		if (c.source != 0 && i >= static_cast<int32_t>(OscType::DX7)) {
			++i;
		}
		return EditValue::ofText(oscTypeToString(static_cast<OscType>(i)));
	}
};

// Retrigger phase: the file holds the firmware's uint32 (degrees * 11930464, off 0xFFFFFFFF) as an int32; the menu's
// value is the degrees, -1 for off.
template <class C>
struct PhaseCodec {
	KNOWN;
	static MenuValue toMenu(const Ctx&, C&, const EditValue& want) {
		if (want.isText) {
			return needNumber(want);
		}
		const auto u = static_cast<uint32_t>(clamp32(want.number, INT32_MIN, INT32_MAX));
		return menuValue(u == 0xFFFFFFFFu ? -1 : std::min<uint32_t>(u / 11930464u, 360));
	}
};
CODEC(mi::osc::RetriggerPhase) : PhaseCodec<mi::osc::RetriggerPhase> {
	static EditValue read(const Ctx& c) {
		const uint32_t v = c.name.starts_with("modulator") ? c.sound->modulatorRetriggerPhase[c.source]
		                                                   : c.sound->oscRetriggerPhase[c.source];
		return EditValue::ofNumber(static_cast<int32_t>(v));
	}
};

// The sample settings (they show only with a sample loaded; E53 tests them with one).
CODEC(mi::sample::Reverse) {
	KNOWN;
	static constexpr bool toggle = true;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.src().sampleControls.reversed ? 1 : 0); }
	static MenuValue toMenu(const Ctx&, mi::sample::Reverse&, const EditValue& want) { return indexOption(want, 2); }
};

CODEC(mi::sample::Repeat) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(static_cast<int32_t>(c.src().repeatMode)); }
	static MenuValue toMenu(const Ctx&, mi::sample::Repeat& item, const EditValue& want) {
		return indexOption(want, item.size());
	}
	static EditValue fromMenu(const Ctx&, int32_t i) { return EditValue::ofNumber(i); }
};

CODEC(mi::sample::TimeStretch) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.src().timeStretchAmount); }
	static MenuValue toMenu(const Ctx&, mi::sample::TimeStretch&, const EditValue& want) {
		return want.isText ? needNumber(want) : menuValue(clamp32(want.number, -48, 48));
	}
};

CODEC(mi::sample::PitchSpeed) {
	KNOWN;
	static EditValue read(const Ctx& c) {
		return EditValue::ofNumber(c.src().sampleControls.pitchAndSpeedAreIndependent ? 1 : 0);
	}
	static MenuValue toMenu(const Ctx&, mi::sample::PitchSpeed& item, const EditValue& want) {
		return indexOption(want, item.size());
	}
	static EditValue fromMenu(const Ctx&, int32_t i) { return EditValue::ofNumber(i); }
};

// The file writes linearInterpolation="1" for Linear (InterpolationMode::LINEAR, the menu's first option) and leaves
// it out for Sinc: stored 1 is option 0, stored 0 option 1.
CODEC(mi::sample::Interpolation) {
	KNOWN;
	static EditValue read(const Ctx& c) {
		return EditValue::ofNumber(c.src().sampleControls.interpolationMode == InterpolationMode::LINEAR ? 1 : 0);
	}
	static MenuValue toMenu(const Ctx&, mi::sample::Interpolation& item, const EditValue& want) {
		MenuValue m = indexOption(want, item.size());
		if (m.ok) {
			m.value = m.value == 1 ? static_cast<int32_t>(InterpolationMode::LINEAR)
			                       : static_cast<int32_t>(InterpolationMode::SMOOTH);
		}
		return m;
	}
	static EditValue fromMenu(const Ctx&, int32_t i) {
		return EditValue::ofNumber(i == static_cast<int32_t>(InterpolationMode::LINEAR) ? 1 : 0);
	}
};

CODEC(mi::modulator::Destination) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.sound->modulator1ToModulator0 ? 1 : 0); }
	static MenuValue toMenu(const Ctx&, mi::modulator::Destination& item, const EditValue& want) {
		return indexOption(want, item.size());
	}
	static EditValue fromMenu(const Ctx&, int32_t i) { return EditValue::ofNumber(i); }
};

CODEC(mi::osc::Sync) {
	KNOWN;
	static constexpr bool toggle = true;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.sound->oscillatorSync ? 1 : 0); }
	static MenuValue toMenu(const Ctx&, mi::osc::Sync&, const EditValue& want) { return indexOption(want, 2); }
};

// LFOs: lfo{n}.* (n 1 to 4).
int32_t lfoIndex(const Ctx& c) {
	return c.name[3] - '1';
}

CODEC(mi::lfo::Type) {
	KNOWN;
	static EditValue read(const Ctx& c) {
		return EditValue::ofText(lfoTypeToString(c.sound->lfoConfig[lfoIndex(c)].waveType));
	}
	static MenuValue toMenu(const Ctx& c, mi::lfo::Type& item, const EditValue& want) {
		return textOption<LFOType>(want, stringToLFOType, lfoTypeToString, item.size(), sameIndex, c);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) {
		return EditValue::ofText(lfoTypeToString(static_cast<LFOType>(i)));
	}
};

CODEC(mi::lfo::Sync) {
	KNOWN;
	static EditValue read(const Ctx& c) {
		const LFOConfig& l = c.sound->lfoConfig[lfoIndex(c)];
		return syncText(l.syncType, l.syncLevel);
	}
	static MenuValue toMenu(const Ctx&, mi::lfo::Sync& item, const EditValue& want) { return syncOption(item, want); }
	static EditValue fromMenu(const Ctx&, int32_t i) { return syncFromMenu(i); }
};

// Voice.
CODEC(mi::voice::Priority) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(static_cast<int32_t>(c.sound->voicePriority)); }
	static MenuValue toMenu(const Ctx&, mi::voice::Priority& item, const EditValue& want) {
		return indexOption(want, item.size());
	}
	static EditValue fromMenu(const Ctx&, int32_t i) { return EditValue::ofNumber(i); }
};

CODEC(mi::voice::PolyphonyType) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofText(polyphonyModeToString(c.sound->polyphonic)); }
	static MenuValue toMenu(const Ctx& c, mi::voice::PolyphonyType& item, const EditValue& want) {
		return textOption<PolyphonyMode>(want, stringToPolyphonyMode, polyphonyModeToString, item.size(), sameIndex,
		                                 c);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) {
		return EditValue::ofText(polyphonyModeToString(static_cast<PolyphonyMode>(i)));
	}
};

// Max Voices: the menu's 1..16 are stored as they are, its 0 (no limit) as 127. A stored value past 16 is no limit.
CODEC(mi::voice::VoiceCount) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.sound->maxVoiceCount); }
	static MenuValue toMenu(const Ctx&, mi::voice::VoiceCount&, const EditValue& want) {
		if (want.isText) {
			return needNumber(want);
		}
		return menuValue(want.number > 16 ? 0 : clamp32(want.number, 1, 16));
	}
};

CODEC(mi::unison::CountToStereoSpread) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.sound->numUnison); }
	static MenuValue toMenu(const Ctx&, mi::unison::CountToStereoSpread&, const EditValue& want) {
		return want.isText ? needNumber(want) : menuValue(clamp32(want.number, 1, kMaxNumVoicesUnison));
	}
};

CODEC(mi::unison::Detune) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.sound->unisonDetune); }
	static MenuValue toMenu(const Ctx&, mi::unison::Detune&, const EditValue& want) {
		return want.isText ? needNumber(want) : menuValue(clamp32(want.number, 0, kMaxUnisonDetune));
	}
};

CODEC(mi::unison::StereoSpread) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.sound->unisonStereoSpread); }
	static MenuValue toMenu(const Ctx&, mi::unison::StereoSpread&, const EditValue& want) {
		return want.isText ? needNumber(want) : menuValue(clamp32(want.number, 0, kMaxUnisonStereoSpread));
	}
};

// MIDI output channel: stored 0..15, or 255 (MIDI_CHANNEL_NONE) for off; the menu shows stored + 1 and off as 0.
CODEC(mi::midi::sound::OutputMidiChannel) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.sound->outputMidiChannel); }
	static MenuValue toMenu(const Ctx&, mi::midi::sound::OutputMidiChannel&, const EditValue& want) {
		if (want.isText) {
			return needNumber(want);
		}
		return menuValue(want.number == MIDI_CHANNEL_NONE ? 0 : clamp32(want.number, 0, 15) + 1);
	}
};

// ---- The Kit-row items (E52, spec-v2 §13.1): a drum's own. Each item reads soundEditor's drum, which the session sets
// to the target's (Kit::selectedDrum).

// A drum's Note mode: the drum modes only (Up to Walk3), the option index being the enum's value.
CODEC(mi::arpeggiator::NoteModeForDrums) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofText(arpNoteModeToString(c.arp().noteMode)); }
	static MenuValue toMenu(const Ctx& c, mi::arpeggiator::NoteModeForDrums& item, const EditValue& want) {
		return textOption<ArpNoteMode>(want, stringToArpNoteMode, arpNoteModeToString, item.size(), sameIndex, c);
	}
	static EditValue fromMenu(const Ctx&, int32_t i) {
		return EditValue::ofText(arpNoteModeToString(static_cast<ArpNoteMode>(i)));
	}
};

// The chord simulator: the file stores the chord type's index, the option's.
CODEC(mi::arpeggiator::ChordType) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.arp().chordTypeIndex); }
	static MenuValue toMenu(const Ctx&, mi::arpeggiator::ChordType& item, const EditValue& want) {
		return indexOption(want, item.size());
	}
	static EditValue fromMenu(const Ctx&, int32_t i) { return EditValue::ofNumber(i); }
};

CODEC(mi::arpeggiator::IncludeInKitArp) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.arp().includeInKitArp ? 1 : 0); }
	static MenuValue toMenu(const Ctx&, mi::arpeggiator::IncludeInKitArp& item, const EditValue& want) {
		return indexOption(want, item.size());
	}
	static EditValue fromMenu(const Ctx&, int32_t i) { return EditValue::ofNumber(i); }
};

// Send to sidechain: stored 0..INT32_MAX; the menu shows (stored * 50 + 2^30) >> 31 (sidechain/send.h's
// readCurrentValue) and writes its 50 as INT32_MAX.
CODEC(mi::sidechain::Send) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.sound->sideChainSendLevel); }
	static MenuValue toMenu(const Ctx&, mi::sidechain::Send&, const EditValue& want) {
		if (want.isText) {
			return needNumber(want);
		}
		const auto v = static_cast<uint64_t>(clamp32(want.number, 0, INT32_MAX));
		return menuValue(static_cast<int32_t>((v * kMaxMenuValue + 1073741824) >> 31));
	}
};

// A drum's MIDI-out note: stored 0..127, or 255 (MIDI_NOTE_NONE), which the menu shows as 60 (kNoteForDrum) and can't
// write.
CODEC(mi::midi::sound::OutputMidiNoteForDrum) {
	KNOWN;
	static EditValue read(const Ctx& c) { return EditValue::ofNumber(c.sound->outputMidiNoteForDrum); }
	static MenuValue toMenu(const Ctx&, mi::midi::sound::OutputMidiNoteForDrum&, const EditValue& want) {
		if (want.isText) {
			return needNumber(want);
		}
		if (want.number == MIDI_NOTE_NONE) {
			return refuse("the menu has no \"none\": a note from 0 to 127");
		}
		return menuValue(clamp32(want.number, 0, kMaxMIDIValue));
	}
};

#undef CODEC
#undef KNOWN

// ---- The table.

template <class C>
concept HasCodec = Codec<C>::known;

template <class C>
constexpr bool isToggle() {
	if constexpr (requires { Codec<C>::toggle; }) {
		return Codec<C>::toggle;
	}
	return false;
}

// The root UI while an item runs: SoundEditor::setup edits the current clip only when the root UI is a clip view
// (editingClip()); in Setup mode it's the session view. The clip view is swapped in without opening it (no redraw,
// no focus change) and swapped back after.
class ClipRootUi {
public:
	ClipRootUi() : old_(getRootUI()) {
		if (old_ != nullptr && !rootUIIsClipMinderScreen()) {
			swapOutRootUILowLevel(&instrumentClipView);
			swapped_ = true;
		}
	}
	~ClipRootUi() {
		if (swapped_) {
			swapOutRootUILowLevel(old_);
		}
	}
	ClipRootUi(const ClipRootUi&) = delete;
	ClipRootUi& operator=(const ClipRootUi&) = delete;

private:
	UI* old_;
	bool swapped_ = false;
};

// The firmware's own selection while an item runs on a Kit (E52): SoundEditor::setup edits the Kit's selectedDrum,
// or the Kit itself when setupKitGlobalFXMenu is set (Kit FX), and the items' isRelevant()s read the same two
// (editingKitRow(), editingKitAffectEntire()). Both go back after.
class KitSelection {
public:
	explicit KitSelection(const MenuTarget& t) : kit_(t.kit) {
		if (kit_ != nullptr) {
			oldDrum_ = kit_->selectedDrum;
			oldFx_ = soundEditor.setupKitGlobalFXMenu;
			kit_->selectedDrum = t.drum;
			soundEditor.setupKitGlobalFXMenu = t.drum == nullptr;
		}
	}
	~KitSelection() {
		if (kit_ != nullptr) {
			kit_->selectedDrum = oldDrum_;
			soundEditor.setupKitGlobalFXMenu = oldFx_;
		}
	}
	KitSelection(const KitSelection&) = delete;
	KitSelection& operator=(const KitSelection&) = delete;

private:
	Kit* kit_;
	Drum* oldDrum_ = nullptr;
	bool oldFx_ = false;
};

template <class C, C* Item>
bool readOp(const Ctx& c, EditValue* out) {
	*out = Codec<C>::read(c);
	return true;
}

template <class C, C* Item>
std::string applyOp(const Ctx& c, const EditValue& want) {
	ClipRootUi root;
	KitSelection selection(*c.target);
	if (!soundEditor.setup(c.clip, Item, c.source)) {
		return "hidden: the menu doesn't show this Setting now";
	}
	const MenuValue m = Codec<C>::toMenu(c, *Item, want);
	if (!m.ok) {
		return m.why;
	}
	MenuItem& item = *Item;
	item.readCurrentValue();
	if constexpr (isToggle<C>()) {
		static_cast<mi::Value<bool>&>(*Item).setValue(m.value != 0);
		item.selectEncoderAction(m.value != 0 ? 1 : -1);
	}
	else {
		static_cast<mi::Value<int32_t>&>(*Item).setValue(m.value);
		item.selectEncoderAction(0);
	}
	return {};
}

// The options of a choice item that `soundEditor` has a session on: its stored values (fromMenu) with its labels.
template <class C, C* Item>
void listOptions(const Ctx& c, EditValue (*fromMenu)(const Ctx&, int32_t), std::vector<OptionChoice>* out) {
	out->clear();
	if constexpr (std::is_base_of_v<mi::SyncLevel, C>) {
		const int32_t n = static_cast<int32_t>(Item->size());
		const int32_t tickMagnitude = currentSong->getInputTickMagnitude();
		for (int32_t i = 0; i < n; ++i) {
			DEF_STACK_STRING_BUF(label, 32);
			// The firmware's label for a level longer than a bar shifts by a negative amount
			// (getNoteLengthNameFromMagnitude computes 1 << -magnitude before it looks at the sign: undefined, and
			// UBSan stops the run; #217). Those levels get no label until the firmware fixes it; their stored value
			// is enough to name them. syncValueToString's own note length, to tell them apart:
			const uint32_t noteLength = uint32_t{3} << (SYNC_LEVEL_256TH - syncValueToSyncLevel(i));
			if (i == 0) {
				label.append(l10n::get(l10n::String::STRING_FOR_OFF));
			}
			else if (getNoteMagnitudeFfromNoteLength(noteLength, tickMagnitude) <= 0) {
				syncValueToString(i, label, tickMagnitude);
			}
			out->push_back({fromMenu(c, i), std::string(label.c_str())});
		}
	}
	else {
		const auto labels = static_cast<mi::Selection&>(*Item).getOptions(mi::Selection::OptType::FULL);
		for (int32_t i = 0; i < static_cast<int32_t>(labels.size()); ++i) {
			EditValue v = fromMenu(c, i);
			if (v.isText && v.text.empty()) {
				continue; // an option that isn't a preset value (stutter's Use Song Settings)
			}
			out->push_back({std::move(v), std::string(labels[i])});
		}
	}
}

template <class C, C* Item>
bool optionsOp(const Ctx& c, std::vector<OptionChoice>* out) {
	ClipRootUi root;
	KitSelection selection(*c.target);
	if (!soundEditor.setup(c.clip, Item, c.source)) {
		return false; // hidden: no options now
	}
	listOptions<C, Item>(c, &Codec<C>::fromMenu, out);
	return true;
}

// ---- The values the user may try (spec-v2 §15, E51): the Song's reverb with its sidechain, and the clip's two bend
// ranges. The preset doesn't store them, so their value is the menu's own (the catalogue's rule for not_in_preset
// items; a sync is "<syncType>:<syncLevel>", as every other sync). Each is read with its item's readCurrentValue()
// and set with its selectEncoderAction(), as the menu does, in a session opened on an always-shown item rather than
// on the item itself: the bend range items work on soundEditor.currentParamManager, and the per-finger one is
// relevant only inside a Synth's Bend range submenu (navigationDepth 1), where a session never starts. Whether one is
// hidden is the editor's check (menuRelevance), as for every Setting.
template <class C>
concept TryUnsavedItem = std::is_base_of_v<mi::Integer, C> || std::is_base_of_v<mi::Enumeration, C>;

bool tryUnsavedSession(const Ctx& c); // after the table

EditValue numberFromMenu(const Ctx&, int32_t i) {
	return EditValue::ofNumber(i);
}

EditValue syncFromMenuFor(const Ctx&, int32_t i) {
	return syncFromMenu(i);
}

template <class C, C* Item>
bool tryUnsavedRead(const Ctx& c, EditValue* out) {
	ClipRootUi root;
	if (!tryUnsavedSession(c)) {
		return false;
	}
	Item->readCurrentValue();
	const int32_t v = static_cast<mi::Value<int32_t>&>(*Item).getValue();
	*out = std::is_base_of_v<mi::SyncLevel, C> ? syncFromMenu(v) : EditValue::ofNumber(v);
	return true;
}

template <class C, C* Item>
std::string tryUnsavedApply(const Ctx& c, const EditValue& want) {
	ClipRootUi root;
	if (!tryUnsavedSession(c)) {
		return "the menu has no session on the Editor sound";
	}
	MenuValue m;
	if constexpr (std::is_base_of_v<mi::SyncLevel, C>) {
		m = syncOption(*Item, want);
	}
	else if constexpr (std::is_base_of_v<mi::Enumeration, C>) {
		m = indexOption(want, Item->size());
	}
	else { // Integer::selectEncoderAction clamps it to the item's range
		m = want.isText ? needNumber(want) : menuValue(clamp32(want.number, INT32_MIN, INT32_MAX));
	}
	if (!m.ok) {
		return m.why;
	}
	static_cast<mi::Value<int32_t>&>(*Item).setValue(m.value);
	Item->selectEncoderAction(0);
	return {};
}

template <class C, C* Item>
bool tryUnsavedOptions(const Ctx& c, std::vector<OptionChoice>* out) {
	ClipRootUi root;
	if (!tryUnsavedSession(c)) {
		return false;
	}
	listOptions<C, Item>(c, std::is_base_of_v<mi::SyncLevel, C> ? &syncFromMenuFor : &numberFromMenu, out);
	return true;
}

struct RouteRow {
	MenuItem* item;
	bool (*read)(const Ctx&, EditValue*);
	std::string (*apply)(const Ctx&, const EditValue&);
	bool (*options)(const Ctx&, std::vector<OptionChoice>*);
};

// The catalogue's routes for the rows that aren't params or cables. Only the menu route has codecs. A drum's name
// (E52), a sample marker (LoopPoint) and an oscillator's file (SampleFile, E53) are the editor's own (editor.cpp),
// not a menu item's codec; the DX7 rows (E54) are read-only until their ticket adds their own branch.
enum class MenuRoute : uint8_t { Menu, LoopPoint, SampleFile, Dx7, DrumName };

template <class C, C* Item>
constexpr RouteRow menuRow(std::string_view name, MenuRoute route, bool readOnly) {
	if (core::isTryUnsavedSetting(name)) {
		if constexpr (TryUnsavedItem<C>) {
			if (route == MenuRoute::Menu && !readOnly) {
				bool (*options)(const Ctx&, std::vector<OptionChoice>*) = nullptr;
				if constexpr (std::is_base_of_v<mi::Enumeration, C>) {
					options = &tryUnsavedOptions<C, Item>;
				}
				return {Item, &tryUnsavedRead<C, Item>, &tryUnsavedApply<C, Item>, options};
			}
		}
		return {Item, nullptr, nullptr, nullptr};
	}
	if constexpr (HasCodec<C>) {
		if (route == MenuRoute::Menu && !readOnly) {
			bool (*options)(const Ctx&, std::vector<OptionChoice>*) = nullptr;
			if constexpr (requires { Codec<C>::fromMenu; }) {
				options = &optionsOp<C, Item>;
			}
			return {Item, &readOp<C, Item>, &applyOp<C, Item>, options};
		}
	}
	return {Item, nullptr, nullptr, nullptr};
}

#define CATALOGUE_ROUTE_MENU MenuRoute::Menu
#define CATALOGUE_ROUTE_LOOP_POINT MenuRoute::LoopPoint
#define CATALOGUE_ROUTE_SAMPLE_FILE MenuRoute::SampleFile
#define CATALOGUE_ROUTE_DX7 MenuRoute::Dx7
#define CATALOGUE_ROUTE_DRUM_NAME MenuRoute::DrumName
#define CATALOGUE_SOURCE_BIT(s) 0u
// The Sound rows, then the Kit's (E52): one index space, as editor.cpp's table.
#define CATALOGUE_PATCHED(name, param, item, cls, lo, hi) {&(item), nullptr, nullptr, nullptr},
#define CATALOGUE_UNPATCHED(name, param, item, cls, lo, hi) {&(item), nullptr, nullptr, nullptr},
#define CATALOGUE_CABLE(name, source, destination, item, cls, lo, hi) {&(item), nullptr, nullptr, nullptr},
#define CATALOGUE_MENU(name, route, item, cls, read_only) menuRow<cls, &(item)>(name, route, read_only),
#define CATALOGUE_ITEM(name, item, cls, source, changes_shown, cuts_voices, not_in_preset, hidden_reason, via)
#define CATALOGUE_CABLE_DESTINATION(name, param, patch_cable_name, sources)
#define CATALOGUE_KIT_UNPATCHED(scope, name, param, item, cls, lo, hi) {&(item), nullptr, nullptr, nullptr},
#define CATALOGUE_KIT_MENU(scope, name, route, item, cls, read_only) menuRow<cls, &(item)>(name, route, read_only),
const RouteRow kRoutes[] = {
#include "edit/catalogue.g.inc"
};
#undef CATALOGUE_PATCHED
#undef CATALOGUE_UNPATCHED
#undef CATALOGUE_CABLE
#undef CATALOGUE_MENU
#undef CATALOGUE_ITEM
#undef CATALOGUE_KIT_UNPATCHED
#undef CATALOGUE_KIT_MENU

#define CATALOGUE_SCOPE_KIT_ROW MenuScope::KitRow
#define CATALOGUE_SCOPE_KIT_FX MenuScope::KitFx
#define CATALOGUE_PATCHED(name, param, item, cls, lo, hi)
#define CATALOGUE_UNPATCHED(name, param, item, cls, lo, hi)
#define CATALOGUE_CABLE(name, source, destination, item, cls, lo, hi)
#define CATALOGUE_MENU(name, route, item, cls, read_only)
#define CATALOGUE_ITEM(name, item, cls, source, changes_shown, cuts_voices, not_in_preset, hidden_reason, via)     \
	{name,  source, changes_shown, cuts_voices, not_in_preset, hidden_reason, false, false,                     \
	 MenuScope::Sound, false, false, false},
#define CATALOGUE_KIT_ITEM(scope, name, item, cls, source, changes_shown, cuts_voices, not_in_preset, replaces,     \
                           hidden_reason)                                                                         \
	{name, source, changes_shown, cuts_voices, not_in_preset, hidden_reason, false, false, scope, replaces, false, false},
MenuSettingInfo kInfo[] = {
#include "edit/catalogue.g.inc"
};
#undef CATALOGUE_ITEM
#undef CATALOGUE_KIT_ITEM

// The Sound Settings a Kit drum hides (only a Synth shows them).
#define CATALOGUE_ITEM(name, item, cls, source, changes_shown, cuts_voices, not_in_preset, hidden_reason, via)
#define CATALOGUE_NOT_IN_KIT_DRUM(name) name,
const char* const kNotInKitDrum[] = {
#include "edit/catalogue.g.inc"
};
#undef CATALOGUE_ITEM
#undef CATALOGUE_NOT_IN_KIT_DRUM

// The item whose select press opens each Setting's menu, for the items reached that way (the DX7 items, through the
// oscillator type: osc/type.h's selectButtonPress opens dxMenu only for a DX7 oscillator). isRelevant() alone doesn't
// hide them.
#define CATALOGUE_ITEM(name, item, cls, source, changes_shown, cuts_voices, not_in_preset, hidden_reason, via)     \
	static_cast<MenuItem*>(via),
#define CATALOGUE_KIT_ITEM(scope, name, item, cls, source, changes_shown, cuts_voices, not_in_preset, replaces,     \
                           hidden_reason)                                                                         \
	nullptr,
MenuItem* const kEnteredThrough[] = {
#include "edit/catalogue.g.inc"
};
#undef CATALOGUE_PATCHED
#undef CATALOGUE_UNPATCHED
#undef CATALOGUE_CABLE
#undef CATALOGUE_MENU
#undef CATALOGUE_ITEM
#undef CATALOGUE_KIT_ITEM
#undef CATALOGUE_CABLE_DESTINATION
#undef CATALOGUE_SCOPE_KIT_ROW
#undef CATALOGUE_SCOPE_KIT_FX

static_assert(std::size(kRoutes) == std::size(kInfo), "every Setting has one CATALOGUE_ITEM row");
static_assert(std::size(kEnteredThrough) == std::size(kInfo), "every Setting has one CATALOGUE_ITEM row");

struct InfoInit {
	InfoInit() {
		for (size_t i = 0; i < std::size(kInfo); ++i) {
			// Only a Synth tries the Song's and clip's values (spec-v2 §15); a Kit offers none of them.
			kInfo[i].tryUnsaved = kInfo[i].scope == MenuScope::Sound && kInfo[i].notInPreset
			                      && core::isTryUnsavedSetting(kInfo[i].name);
			kInfo[i].menuRoute = kRoutes[i].apply != nullptr && (!kInfo[i].notInPreset || kInfo[i].tryUnsaved);
			if (kInfo[i].scope != MenuScope::Sound) {
				continue;
			}
			const std::string_view name = kInfo[i].name;
			for (const char* n : kNotInKitDrum) {
				kInfo[i].notInKitDrum = kInfo[i].notInKitDrum || name == n;
			}
			for (const MenuSettingInfo& k : kInfo) {
				kInfo[i].replacedInDrum = kInfo[i].replacedInDrum
				                          || (k.scope == MenuScope::KitRow && k.replaces && name == k.name);
			}
		}
	}
};
const InfoInit kInfoInit;

Ctx ctxFor(const MenuTarget& t, size_t i) {
	return {t.sound, t.clip, kInfo[i].source, kInfo[i].name, t.mca, t.arp, &t};
}

// Volume: an item that always shows, so a session on it opens for any Synth or drum; the Kit's own Volume for Kit FX.
size_t anchorIndex(MenuScope scope) {
	auto find = [](MenuScope sc) {
		size_t i = 0;
		while (i < std::size(kInfo)
		       && (kInfo[i].scope != sc || std::string_view(kInfo[i].name) != "defaultParams.volume")) {
			++i;
		}
		return i;
	};
	static const size_t sound = find(MenuScope::Sound);
	static const size_t kitFx = find(MenuScope::KitFx);
	return scope == MenuScope::KitFx ? kitFx : sound;
}

size_t anchorIndex() {
	return anchorIndex(MenuScope::Sound);
}

bool tryUnsavedSession(const Ctx& c) {
	return anchorIndex() < std::size(kInfo) && soundEditor.setup(c.clip, kRoutes[anchorIndex()].item, 0);
}

// Whether Setting i belongs to the target: a Synth's are the Sound rows, a drum's the Sound and KitRow rows, Kit
// FX's the KitFx rows.
bool inTarget(const MenuTarget& t, size_t i) {
	if (t.kit == nullptr) {
		return kInfo[i].scope == MenuScope::Sound;
	}
	if (t.drum == nullptr) {
		return kInfo[i].scope == MenuScope::KitFx;
	}
	return kInfo[i].scope != MenuScope::KitFx;
}

} // namespace

size_t menuSettingCount() {
	return std::size(kInfo);
}

const MenuSettingInfo& menuSetting(size_t i) {
	return kInfo[i];
}

bool menuRead(const MenuTarget& target, size_t i, core::EditValue* out) {
	if (!kInfo[i].menuRoute) {
		return false;
	}
	return kRoutes[i].read(ctxFor(target, i), out);
}

std::string menuApply(const MenuTarget& target, size_t i, const core::EditValue& want) {
	if (!kInfo[i].menuRoute) {
		return kInfo[i].notInPreset
		           ? "not in the preset: of the Song's and clip's Settings, only the reverb and the bend ranges can be "
		             "tried (spec-v2 §15)"
		           : "read only: no route sets this Setting yet";
	}
	return kRoutes[i].apply(ctxFor(target, i), want);
}

std::vector<bool> menuRelevance(const MenuTarget& target) {
	std::vector<bool> shown(std::size(kInfo), true);
	// One session for all: the few isRelevant()s that read soundEditor (the stutter's useSongStutter, the arp's Kit
	// rows) see the Editor sound. Volume always shows.
	ClipRootUi root;
	KitSelection selection(target);
	const size_t anchor = anchorIndex(target.kit != nullptr && target.drum == nullptr ? MenuScope::KitFx
	                                                                                   : MenuScope::Sound);
	if (anchor == std::size(kInfo) || !soundEditor.setup(target.clip, kRoutes[anchor].item, 0)) {
		return shown;
	}
	for (size_t i = 0; i < std::size(kInfo); ++i) {
		if (!inTarget(target, i)) {
			continue;
		}
		shown[i] = kRoutes[i].item->isRelevant(target.mca, kInfo[i].source)
		           && (kEnteredThrough[i] == nullptr || kEnteredThrough[i]->selectButtonPress() != nullptr);
		// The per-finger bend range is relevant at navigationDepth 1: a Synth's menu shows it inside its Bend range
		// submenu, always (bend_range/per_finger.h). A session opened here is at depth 0. The catalogue hashes that
		// header (class_hashes): a pin move that changes its isRelevant() fails `sound_catalogue.py --check`.
		if (std::string_view(kInfo[i].name) == "clip.bendRangeMPE") {
			shown[i] = true;
		}
	}
	return shown;
}

bool withItemSession(const MenuTarget& target, size_t i, const std::function<void()>& fn) {
	ClipRootUi root;
	KitSelection selection(target);
	if (!soundEditor.setup(target.clip, kRoutes[i].item, kInfo[i].source)) {
		return false;
	}
	fn();
	return true;
}

bool menuOptions(const MenuTarget& target, size_t i, std::vector<core::OptionChoice>* out) {
	if (!kInfo[i].menuRoute || kRoutes[i].options == nullptr) {
		return false;
	}
	return kRoutes[i].options(ctxFor(target, i), out);
}

} // namespace deluge::engine::edit
