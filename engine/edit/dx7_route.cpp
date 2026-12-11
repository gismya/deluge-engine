// The DX7 route (E54): see dx7_route.h. The host copies follow firmware b48f32701 (the pin E54 builds on):
// - kInitVoice: dx7note.cpp's init_voice, the voice DxPatch::DxPatch gives a new patch (random detune 0, engine mode
//   0), which a DX7 Setting reads while the oscillator has no patch;
// - readBank: cartridge.cpp's openFile (at most 8192 bytes read, DX7Cartridge::load, every error but a checksum's
//   refused), without its popups;
// - dx7LoadPatch: DxCartridge::loadPatch, without the instrument's rename (below).
// tools/startup_guard.py's `dx7` row hashes each: a pin move that changes one fails the guards step until the copy is
// brought up to date.
#include "edit/dx7_route.h"

#include "dsp/dx/dx7note.h"
#include "gui/l10n/l10n.h"
#include "gui/menu_item/dx/engine_select.h"
#include "gui/menu_item/dx/param.h"
#include "gui/ui/sound_editor.h"
#include "gui/ui_timer_manager.h"
#include "processing/sound/sound.h"
#include "processing/source.h"
#include "storage/DX7Cartridge.h"

#include <algorithm>
#include <array>
#include <memory>
#include <optional>
#include <string_view>

namespace deluge::engine::edit {

using core::EditValue;
namespace mi = deluge::gui::menu_item;

namespace {

// dx7note.cpp's init_voice (DxPatch::DxPatch copies it into a new patch).
constexpr std::array<uint8_t, 156> kInitVoice = {
    99, 99, 99, 99, 99, 99, 99, 00, 0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  7,  99, 99, 99, 99, 99,
    99, 99, 00, 0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  7,  99, 99, 99, 99, 99, 99, 99, 00, 0,  0,
    0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  7,  99, 99, 99, 99, 99, 99, 99, 00, 0,  0,  0,  0,  0,  0,  0,
    0,  0,  0,  1,  0,  7,  99, 99, 99, 99, 99, 99, 99, 00, 0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,
    7,  99, 99, 99, 99, 99, 99, 99, 00, 0,  0,  0,  0,  0,  0,  0,  0,  99, 0,  1,  0,  7,  99, 99, 99, 99,
    50, 50, 50, 50, 0,  0,  1,  35, 0,  0,  0,  1,  0,  3,  24, 73, 78, 73, 84, 32, 86, 79, 73, 67, 69, 63};

// The DX7's parameter names (the catalogue's DX7_OP_NAMES and DX7_VOICE_NAMES, tools/sound_catalogue.py): index i
// of kOpNames is byte i of an operator's 21, index i of kVoiceNames byte 126 + i.
constexpr std::array<std::string_view, 21> kOpNames = {
    "rate1",     "rate2",      "rate3",      "rate4",       "level1",      "level2",
    "level3",    "level4",     "breakPoint", "leftDepth",   "rightDepth",  "leftCurve",
    "rightCurve", "rateScaling", "ampModSensitivity", "velocitySensitivity", "outputLevel", "oscMode",
    "freqCoarse", "freqFine",  "detune"};
constexpr std::array<std::string_view, 18> kVoiceNames = {
    "pitchRate1", "pitchRate2", "pitchRate3", "pitchRate4", "pitchLevel1", "pitchLevel2",
    "pitchLevel3", "pitchLevel4", "algorithm", "feedback", "oscKeySync", "lfoSpeed",
    "lfoDelay",   "lfoPitchModDepth", "lfoAmpModDepth", "lfoKeySync", "lfoWaveform", "pitchModSensitivity"};

constexpr int32_t kOps = 6;
constexpr int32_t kOpBytes = 21;
constexpr int32_t kVoiceFirst = kOps * kOpBytes; // 126
constexpr int32_t kLfoWaveform = kVoiceFirst + 16;
// The LFO wave's top: DxParam stops at 4, the DX7 has 6 waves (a bank's s-hold is 5), and DX7Cartridge::unpackProgram
// reads the field as 4 bits (docs/implementation-notes/editor.md, E54), so a loaded voice may hold up to 15.
constexpr int32_t kLfoWaveMax = 15;
constexpr int32_t kTranspose = 144;
constexpr int32_t kTransposeMax = 48; // the DX7's transpose, C1 to C5 (24 is C3)
constexpr int32_t kNameFirst = 145;
constexpr int32_t kNameLength = 10;
constexpr int32_t kRandomDetune = -1; // DxParam's param for it
constexpr int32_t kEngineMode = -2;   // not a DxParam param: DxEngineSelect's
constexpr int32_t kNameField = -3;    // bytes 145..154
constexpr size_t kMaxBankRead = 8192; // openFile's readsize cap

// What a DX7 Setting's name (`osc1.` and on, without a drum's prefix) names: a byte of DxPatch::params, or one of
// the k* fields above.
std::optional<int32_t> fieldOf(std::string_view name) {
	const size_t dot = name.find('.');
	if (dot == std::string_view::npos) {
		return std::nullopt;
	}
	std::string_view tail = name.substr(dot + 1);
	if (tail == "dx7randomdetune") {
		return kRandomDetune;
	}
	if (tail == "dx7enginemode") {
		return kEngineMode;
	}
	constexpr std::string_view kPatch = "dx7patch.";
	if (!tail.starts_with(kPatch)) {
		return std::nullopt;
	}
	tail.remove_prefix(kPatch.size());
	if (tail == "transpose") {
		return kTranspose;
	}
	if (tail == "name") {
		return kNameField;
	}
	if (tail.size() > 4 && tail.starts_with("op") && tail[2] >= '1' && tail[2] <= '6' && tail[3] == '.') {
		const int32_t op = tail[2] - '0';
		const auto at = std::find(kOpNames.begin(), kOpNames.end(), tail.substr(4));
		if (at == kOpNames.end()) {
			return std::nullopt;
		}
		// DxPatch::params holds operator 6 first (DxParam::getTitle: '6' - op).
		return (kOps - op) * kOpBytes + static_cast<int32_t>(at - kOpNames.begin());
	}
	const auto at = std::find(kVoiceNames.begin(), kVoiceNames.end(), tail);
	if (at == kVoiceNames.end()) {
		return std::nullopt;
	}
	return kVoiceFirst + static_cast<int32_t>(at - kVoiceNames.begin());
}

// The name's ten bytes, each as its Latin-1 character in UTF-8, so every byte reads back as it was.
std::string latin1Text(const uint8_t* bytes, int32_t n) {
	std::string out;
	for (int32_t k = 0; k < n; ++k) {
		const uint8_t b = bytes[k];
		if (b < 0x80) {
			out.push_back(static_cast<char>(b));
		}
		else {
			out.push_back(static_cast<char>(0xC0 | (b >> 6)));
			out.push_back(static_cast<char>(0x80 | (b & 0x3F)));
		}
	}
	return out;
}

// The bytes of a name given as UTF-8 text of Latin-1 characters, or nullopt for a character past U+00FF or text
// that isn't UTF-8.
std::optional<std::vector<uint8_t>> latin1Bytes(std::string_view text) {
	std::vector<uint8_t> out;
	for (size_t k = 0; k < text.size(); ++k) {
		const auto c = static_cast<uint8_t>(text[k]);
		if (c < 0x80) {
			out.push_back(c);
		}
		else if ((c == 0xC2 || c == 0xC3) && k + 1 < text.size()
		         && (static_cast<uint8_t>(text[k + 1]) & 0xC0) == 0x80) {
			out.push_back(static_cast<uint8_t>(((c & 0x03) << 6) | (static_cast<uint8_t>(text[k + 1]) & 0x3F)));
			++k;
		}
		else {
			return std::nullopt;
		}
	}
	return out;
}

const DxPatch* patchOf(const Sound& sound) {
	return sound.sources[0].dxPatch;
}

// The firmware's reader on at most kMaxBankRead bytes of the file (openFile). The buffer is zero-padded to the cap:
// DX7Cartridge::load copies 4096 bytes from a file that doesn't start a sysex, whatever its size (a host addition,
// so a short file's refusal reads no further than the buffer).
std::string readBank(std::span<const std::byte> file, DX7Cartridge* cartridge) {
	std::vector<std::byte> buffer(kMaxBankRead, std::byte{0});
	const size_t readsize = std::min(file.size(), kMaxBankRead);
	std::copy_n(file.begin(), readsize, buffer.begin());
	const deluge::l10n::String error = cartridge->load(std::span<std::byte>(buffer.data(), readsize));
	// Loading goes on after a checksum error, as on the Deluge; any other refuses the file.
	if (error != deluge::l10n::String::EMPTY_STRING && error != deluge::l10n::String::STRING_FOR_DX_ERROR_CHECKSUM_FAIL) {
		return std::string("not a DX7 bank or voice the Deluge loads: ") + deluge::l10n::get(error);
	}
	return {};
}

// After DxParam's readValueAgain in a session the menu never shows: the blinks it started (a pad's, the keyboard's
// DX column) stop, as leaving the menu stops them. A host addition.
void stopDxBlinks() {
	uiTimerManager.unsetTimer(TimerName::SHORTCUT_BLINK);
	uiTimerManager.unsetTimer(TimerName::UI_SPECIFIC);
}

std::string hiddenNow() {
	return "hidden: the menu doesn't show this Setting now (Only a DX7 oscillator)";
}

} // namespace

bool dx7Read(const MenuTarget& target, size_t i, EditValue* out) {
	const std::optional<int32_t> field = fieldOf(menuSetting(i).name);
	if (target.sound == nullptr || !field) {
		return false;
	}
	const DxPatch* patch = patchOf(*target.sound);
	const uint8_t* bytes = patch != nullptr ? patch->params : kInitVoice.data();
	switch (*field) {
	case kRandomDetune:
		*out = EditValue::ofNumber(patch != nullptr ? patch->random_detune : 0);
		return true;
	case kEngineMode:
		*out = EditValue::ofNumber(patch != nullptr ? patch->engineMode : 0);
		return true;
	case kNameField:
		*out = EditValue::ofText(latin1Text(bytes + kNameFirst, kNameLength));
		return true;
	default:
		*out = EditValue::ofNumber(bytes[*field]);
		return true;
	}
}

std::string dx7Apply(const MenuTarget& target, size_t i, const EditValue& want) {
	const std::optional<int32_t> field = fieldOf(menuSetting(i).name);
	if (target.sound == nullptr || !field) {
		return "unknown Setting";
	}
	if (*field == kNameField) {
		if (!want.isText) {
			return "wrong value type: the voice's name";
		}
		std::optional<std::vector<uint8_t>> name = latin1Bytes(want.text);
		if (!name || name->size() > kNameLength) {
			return "wrong value: a DX7 voice's name is at most 10 Latin-1 characters";
		}
		name->resize(kNameLength, ' '); // the DX7 pads its names with spaces
		DxPatch* patch = target.sound->sources[0].ensureDxPatch();
		if (patch == nullptr) {
			return "the DX7 engine has no memory";
		}
		// A host addition: the menu doesn't edit the name (a bank load sets it). As DxParam::setValue marks a change.
		std::copy(name->begin(), name->end(), patch->params + kNameFirst);
		target.sound->sources[0].dxPatchChanged = true;
		return {};
	}
	if (want.isText) {
		return "wrong value type: a number";
	}
	if (*field == kEngineMode) {
		if (want.number < 0 || want.number > 2) {
			return "wrong value: the engine mode is 0 (auto), 1 (modern) or 2 (vintage)";
		}
		const bool opened = withItemSession(target, i, [&] {
			mi::dxEngineSelect.readValueAgain();
			mi::dxEngineSelect.selectEncoderAction(static_cast<int32_t>(want.number) - mi::dxEngineSelect.currentValue);
		});
		return opened ? std::string() : hiddenNow();
	}
	if (*field == kTranspose) {
		DxPatch* patch = target.sound->sources[0].ensureDxPatch();
		if (patch == nullptr) {
			return "the DX7 engine has no memory";
		}
		// A host addition: the menu doesn't edit the transpose (a bank load sets it).
		patch->params[kTranspose] = static_cast<uint8_t>(std::clamp<int64_t>(want.number, 0, kTransposeMax));
		target.sound->sources[0].dxPatchChanged = true;
		return {};
	}
	// A parameter DxParam edits (its param, the random detune's -1): its own readValueAgain finds the patch and the
	// limit, and its setValue writes the value held to it, as selectEncoderAction holds it. The LFO wave also takes
	// what a bank load can give it (kLfoWaveMax), so the undo of a load puts it back.
	const bool opened = withItemSession(target, i, [&] {
		mi::dxParam.param = *field;
		mi::dxParam.readValueAgain();
		stopDxBlinks();
		const int64_t limit = *field == kLfoWaveform ? kLfoWaveMax : mi::dxParam.upper_limit;
		mi::dxParam.setValue(static_cast<int>(std::clamp<int64_t>(want.number, 0, limit)));
	});
	return opened ? std::string() : hiddenNow();
}

bool dx7BankNames(std::span<const std::byte> file, std::vector<std::string>* names, std::string* error) {
	auto cartridge = std::make_unique<DX7Cartridge>();
	*error = readBank(file, cartridge.get());
	if (!error->empty()) {
		return false;
	}
	names->clear();
	for (int32_t k = 0; k < cartridge->numPatches(); ++k) {
		char name[11];
		cartridge->getProgramName(k, name);
		names->emplace_back(name);
	}
	return true;
}

std::string dx7LoadPatch(const MenuTarget& target, size_t i, std::span<const std::byte> file, int32_t index) {
	if (target.sound == nullptr || !fieldOf(menuSetting(i).name)) {
		return "unknown Setting";
	}
	if (target.sound->sources[0].oscType != OscType::DX7) {
		return "oscillator 1 isn't DX7: set osc1.type to dx7 first";
	}
	auto cartridge = std::make_unique<DX7Cartridge>();
	std::string error = readBank(file, cartridge.get());
	if (!error.empty()) {
		return error;
	}
	if (index < 0 || index >= cartridge->numPatches()) {
		return "wrong value: the file has " + std::to_string(cartridge->numPatches()) + " voice(s)";
	}
	// DxCartridge::loadPatch, with its menu's currentValue as `index`. The firmware also names a new synth that isn't
	// on the card after the voice; the Editor sound's name is the GUI's (spec-v2 §10.2), so it's left out.
	const bool opened = withItemSession(target, i, [&] {
		DxPatch* patch = soundEditor.currentSource->ensureDxPatch();
		if (patch == nullptr) {
			error = "the DX7 engine has no memory";
			return;
		}
		cartridge->unpackProgram(patch->params, static_cast<size_t>(index));
		soundEditor.currentSound->killAllVoices();
	});
	return opened ? error : hiddenNow();
}

} // namespace deluge::engine::edit
