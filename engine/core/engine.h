// Single-threaded, deterministic Engine API (E4, spec §3.7 & §3.9).
//
// Pure C++ header: includes neither firmware headers nor protobuf headers, so front ends that link protobuf/RTTI
// (e.g. `deluge-engine`) can call Engine without inheriting the firmware target's `-fno-rtti`, `-ffast-math`, or
// `host_prefix.h` macros.
#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <initializer_list>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::core {

constexpr uint32_t kSampleRate = 44100;
constexpr uint32_t kChannels = 2;

// Every refusal for want of an Editor sound says this, the Engine's and serve's alike (ErrorReply, RenderFailed,
// RollFailed, spec-v2 §10.5).
inline constexpr const char* kNoSoundOpen = "no sound is open";

enum class PresetKind {
	Auto, // inferred from path ("KITS/..." case-insensitively -> Kit, else Synth)
	Synth,
	Kit,
};

struct Callbacks {
	// Called on firmware freeze right before _Exit(70).
	std::function<void(std::string_view code, std::string_view loaded, std::string_view backtrace)> onFreeze;
	// Called on recoverable Engine errors (preset load failure, test-port parse/queue error, etc.).
	std::function<void(std::string_view message)> onError;
	// Called when the firmware emits a TestPort event line (trailing newline stripped).
	std::function<void(std::string_view event)> onTestEvent;
	// Called during render() whenever the active voice count changes.
	std::function<void(int32_t voices)> onVoiceCount;
};

struct Config {
	std::string cardFolder;    // Card folder to build/refresh into a cached FAT32 image (if non-empty)
	std::string cardImagePath; // Pre-built FAT32 card image (used if cardFolder is empty; else DELUGE_SD_IMAGE)
	std::string cardCacheDir;  // Optional cache directory override for buildOrRefreshCardImage()
	double pace = 0.0;         // Virtual clock pace (0 = offline free-running, 1 = real time)
	size_t stealableBudgetBytes = 0; // 0 = platform default (1 GiB)
	bool cardReadModel = true;       // true = 300 us + 40 us/sector (spec §3.6); false = instant
	// Virtual clock ticks per timer read (0 = platform default, 33 = ~1 us). A bigger step moves more virtual time
	// between audio routine calls, so the firmware renders bigger windows (up to 128 samples): the Parity
	// render-window check (spec §9.1) renders at two sizes.
	uint32_t ticksPerRead = 0;
	Callbacks callbacks;
	std::function<void(uint32_t done, uint32_t total)> onCardProgress;
};

// A file of the card image the Engine booted on, as its manifest has it (E45, spec-v2 §6.3: late files).
struct CardFile {
	std::string path; // the card path, in the folder's case
	uint64_t size = 0;
	int64_t mtimeNs = 0;
};

// The audio routine's renders since boot (the firmware's TestPort::renderTiming): how many, and how many samples.
struct RenderWindows {
	uint64_t renders = 0;
	uint64_t samples = 0;
};

struct PresetLoadResult {
	bool ok = false;
	std::string error;
	PresetKind kind = PresetKind::Synth;
	std::string path;
	int32_t drumCount = 0; // for Kits: number of drums in the loaded Kit
};

// ---- Perform (E14, spec §6): the Current Recipe as host code reads it from the firmware.
constexpr int32_t kNumMacros = 4; // Energy, Density, Complexity, Motion

struct RecipeLanePick {
	int32_t lane = 0;  // the firmware's Lane order (0 to 14), as `next recipe lane L` takes it
	std::string name;  // KICK, CLOSED HAT ...
	std::string pick;  // the card path, or empty: nothing to load
};

struct RecipePartPick {
	int32_t index = 0;  // roster index, as `next recipe part P` takes it
	std::string name;   // the genre's name for the part (BASS, DRUMS ...)
	std::string role;   // drums, bass, chords, pad, lead, fx
	std::string pick;   // synth parts: the preset's card path, or empty
	std::vector<RecipeLanePick> lanes; // Drums and FX parts: their lanes in the genre's order
};

struct CurrentRecipeInfo {
	bool exists = false;
	std::string genre; // stable name (techno-dub)
	uint32_t seed = 0;
	int32_t tempoHundredths = 0;
	int32_t keyRoot = 0; // pitch class, 0 = C
	int32_t scale = 0;   // the firmware's Scale enum value, as `next recipe scale` takes it
	std::string scaleName; // kebab case (harmonic-minor), as gen_emu.py names them
	int32_t swing = 0;
	int32_t swingInterval = 0;
	int32_t macros[kNumMacros] = {}; // OLED points, 0 to 50
	std::vector<RecipePartPick> parts;
};

// One note of a Piece (spec §6.2's notes per Part and lane), from Perform's own log replayed as Capture replays it.
constexpr int32_t kTicksPerBeat = 96; // the Generator's ticks: 24 a 16th

struct PieceNote {
	int32_t part = 0;  // roster index
	int32_t lane = -1; // the firmware's Lane order for a Drums or FX lane; -1 on a pitched part
	int32_t tick = 0;  // from the Piece's step 0 (gen_start)
	int32_t lengthTicks = 0;
	double seconds = 0.0;       // from the song's tempo map (swing not applied)
	double lengthSeconds = 0.0;
	uint8_t pitch = 0;  // MIDI note
	uint8_t velocity = 0;
};

struct PieceNotesInfo {
	bool ok = false;
	std::string error;
	std::vector<PieceNote> notes; // by part, lane, tick
};

// ---- Genres and Palettes (E15, spec §6.3), as host code reads them from the firmware's tables.
struct PaletteSound {
	std::string path;    // card path of a preset or sample
	uint32_t weight = 0; // its share of re-rolls is weight / the Palette's total
};

struct GenreLaneListing {
	int32_t lane = 0; // the firmware's Lane order (0 to 14)
	std::string name; // KICK, CLOSED HAT ...
	std::vector<PaletteSound> palette;
};

struct GenrePartListing {
	int32_t index = 0; // roster index
	std::string name;  // the genre's name for the part (BASS, DRUMS ...)
	std::string role;  // drums, bass, chords, pad, lead, fx
	std::vector<PaletteSound> palette;    // synth parts
	std::vector<GenreLaneListing> lanes; // Drums and FX parts
};

struct GenreListing {
	std::string name;        // stable name (techno-dub), as Recipe.genre takes it
	std::string displayName; // the firmware's full name (DUB TECHNO)
	std::vector<GenrePartListing> parts; // roster order
};

constexpr int32_t kDefaultLaneRolls = 1000;

// ---- Setups (E11, spec §5): several presets at once, each on its own MIDI channel, plus an audition instrument.
constexpr int32_t kMidiChannels = 16;
constexpr uint8_t kSetupKitFirstNote = 36; // a Kit binding's first row plays on note 36, the next on 37 ...
// A released preset (a changed binding, an ended audition) is freed once the firmware says it is silent (every Sound
// skips rendering: no voice, delay or mod FX tail left), and at the latest this long after its release.
constexpr double kRetireMaxSeconds = 30.0;

struct SetupBinding {
	int32_t channel = 0; // 1 to 16
	std::string path;    // card path, "SYNTHS/..." or "KITS/..."
	PresetKind kind = PresetKind::Auto;
};

enum class BindingStatus {
	Unchanged, // the same preset was already bound to the channel: left alone
	Loaded,    // loaded and bound now (error may still name missing samples: it plays without them)
	Failed,    // not playing: error says why (missing file, failed load). The channel is silent.
};

struct BindingResult {
	int32_t channel = 0;
	std::string path;
	PresetKind kind = PresetKind::Synth; // resolved
	BindingStatus status = BindingStatus::Failed;
	std::string error;                       // empty when it loaded with every sample
	std::vector<std::string> missingSamples; // sample paths the preset names that the card doesn't have
	double loadVirtualSeconds = 0.0;         // how long its load took on the firmware's clock
};

// The FX song (E36, spec §5): the song file whose Song FX and tempo a Setup plays under. "None" (an empty path) is the
// blank song's defaults.
enum class FxSongStatus {
	Unchanged, // the same FX song (or None) was already applied: nothing read, nothing reset
	Applied,   // its Song FX and tempo were read and apply now (None: the blank song's defaults were put back)
	Failed,    // not read (error says why): the blank song's defaults apply
};

struct FxSongResult {
	std::string path; // as asked for, without a leading '/'; empty: None
	FxSongStatus status = FxSongStatus::Unchanged;
	std::string error;
	double loadVirtualSeconds = 0.0;
};

struct SetupResult {
	bool ok = false;   // false: the whole request was refused (error says why) and nothing changed
	std::string error;
	std::vector<BindingResult> bindings; // one per requested binding, by channel
	std::vector<int32_t> removed;        // channels that were bound before and aren't now (released, freed later)
	FxSongResult fxSong;                 // the Setup's FX song (E36)
	// The editor channel (E42, spec-v2 §5.2): the channel the Editor sound listens on (1 to 16; 0: none, all 16 are
	// bound), and whether it takes every external channel (Auto with an empty Setup). Set whether or not a sound is
	// open: it is where one would play.
	int32_t editorChannel = 0;
	bool editorAllChannels = false;
};

struct AuditionResult {
	bool ok = false;
	std::string error;
	int32_t channel = 0;  // the channel the audition plays on (1 to 16)
	bool loaded = false;  // false: the preset was already the audition instrument
	std::vector<std::string> missingSamples;
};

// What the Setup holds now (engine thread).
struct SetupState {
	bool active = false;                 // setSetup has been called: MIDI follow is off
	std::vector<SetupBinding> bindings;  // what plays, by channel (failed bindings left out)
	int32_t auditionChannel = 0;         // 0: no audition instrument
	std::string auditionPath;
	int32_t retiring = 0;                // released presets not freed yet
	std::string fxSong;                  // the FX song whose Song FX apply now; empty: the blank song's defaults
	int32_t editorChannelRequested = 0;  // the Setup's editor channel: 0 Auto, 1 to 16 that channel
	int32_t editorChannel = 0;           // where the Editor sound listens (1 to 16; 0: none)
	bool editorAllChannels = false;      // Auto with an empty Setup: every external channel plays it
};

// ---- The Editor sound (E42, spec-v2 §5): one Synth preset the live Engine plays for the editor, edited by name.

// A Setting's value (spec-v2 §5.3): what the preset file stores. A number for a param or a cable amount (the raw
// integer), the file's string for an enum or text field.
struct EditValue {
	bool isText = false;
	int64_t number = 0;
	std::string text;

	static EditValue ofNumber(int64_t n) {
		EditValue v;
		v.number = n;
		return v;
	}
	static EditValue ofText(std::string t) {
		EditValue v;
		v.isText = true;
		v.text = std::move(t);
		return v;
	}
	bool operator==(const EditValue& o) const {
		return isText == o.isText && (isText ? text == o.text : number == o.number);
	}
	bool operator!=(const EditValue& o) const { return !(*this == o); }
};

struct SettingValue {
	std::string name;
	EditValue value;
};

// A patch cable's name (spec-v2 §5.3): its source as the file writes it, its destination's protocol name from the
// catalogue, and for a cable on another cable's amount the controlled cable's source.
struct CableId {
	std::string source;
	std::string destination;
	std::string depthOf; // empty: a cable to a param

	bool operator==(const CableId& o) const {
		return source == o.source && destination == o.destination && depthOf == o.depthOf;
	}
};

struct CableValue {
	CableId cable;
	int64_t amount = 0;   // the stored amount; 0 deletes the cable in an edit
	std::string polarity; // "bipolar" or "unipolar". In an edit, empty keeps the cable's polarity (a new cable: the
	                      // firmware's default for its source)
};

struct EditRequest {
	uint64_t seq = 0;
	std::vector<SettingValue> settings;
	std::vector<CableValue> cables;
	bool drag = false; // applies at once; otherwise params and non-zero cable amounts ramp (spec-v2 §5.4)
};

struct SettingChange {
	std::string name;
	EditValue oldValue;
	EditValue newValue;
};

struct CableChange {
	CableId cable;
	int64_t oldAmount = 0; // 0: the cable didn't exist
	int64_t newAmount = 0; // 0: it doesn't now
	std::string oldPolarity;
	std::string newPolarity;
};

struct EditError {
	std::string name; // the Setting's name, or the cable as "source->destination" ("[depth_of]" appended)
	std::string message;
};

// A Setting the firmware's menu hides now (its item's isRelevant() is false, spec-v2 §5.5), with the catalogue's
// hidden_reason.
struct HiddenSetting {
	std::string name;
	std::string reason;

	bool operator==(const HiddenSetting& o) const { return name == o.name && reason == o.reason; }
};

// One option a choice Setting's menu item offers now (getOptions(), or a sync's levels): the stored value and the
// firmware's label. Never a menu index (spec-v2 §5.3).
struct OptionChoice {
	EditValue value;
	std::string label;

	bool operator==(const OptionChoice& o) const { return value == o.value && label == o.label; }
};

struct SettingOptions {
	std::string name;
	std::vector<OptionChoice> choices;

	bool operator==(const SettingOptions& o) const { return name == o.name && choices == o.choices; }
};

struct EditResult {
	bool ok = false; // false: the edit wasn't run at all (no sound open, busy): error says why
	std::string error;
	uint64_t seq = 0;
	std::vector<SettingChange> changes;     // every Setting that changed, side effects included; a ramp's target is new
	std::vector<CableChange> cableChanges;  // every cable that changed
	std::vector<EditError> errors;          // the items refused; the rest applied
	bool voicesReleased = false;            // a Setting that kills voices fast-released the sounding ones first
	bool hiddenChanged = false;             // the hidden Settings changed: `hidden` is the whole new list
	std::vector<HiddenSetting> hidden;
	std::vector<SettingOptions> options; // only the choice Settings whose options changed
};

// A DX7 voice from a `.syx` bank (E54, spec-v2 §13.4): LoadDx7Patch. The bank's bytes are the GUI's file, read by the
// caller (serve reads it from the card folder, as ListFolder does).
struct Dx7LoadRequest {
	uint64_t seq = 0;
	std::string bank;   // the .syx file's bytes (only its first 8192 are read, as on the Deluge)
	int32_t index = 0;  // the voice, 0 to 31 (0 for a single-voice file)
	int32_t drum = -1;  // a Kit's drum (soundSources.<i>); -1 for a Synth
};

struct OpenSoundRequest {
	std::string path;       // a card path to read the preset from, or empty when `xml` holds it
	std::string xml;        // the preset's bytes (a roll, a recovery copy)
	std::string name;       // the name the GUI shows; kept as given
	std::string sourcePath; // the file it came from; empty for a roll; kept as given
	// E53 (spec-v2 §13.3): a card sample. A new unsaved Kit with one drum, the firmware's new sample drum, playing it
	// (assigned as an `osc1.fileName` edit is), named `name`. `path` and `xml` are empty.
	std::string kitFromSample;
};

// The values the user may try that the preset never stores (spec-v2 §15, E51): the Song's reverb and the clip's two
// bend ranges. Their value is the menu's own; saving, the recovery copy and undo leave them out.
constexpr bool isTryUnsavedSetting(std::string_view name) {
	return name.starts_with("song.reverb.") || name.starts_with("clip.bendRange");
}

// A Kit's drum as SoundOpened and KitChanged list it (E52, spec-v2 §13.1), in file order: drum i plays on MIDI note
// 36 + i, and its Settings are named `soundSources.<i>.<name>`.
struct DrumInfo {
	std::string name;
	std::string kind;       // "sound", "midi" or "gate"
	std::string samplePath; // osc 1's file; empty for none (and for a MIDI or gate drum)
};

// The Editor sound as the Engine reads it (SoundOpened, spec-v2 §10.3).
struct SoundState {
	bool ok = false; // false: no sound open, or the open failed (error says why)
	std::string error;
	std::string name;
	std::string sourcePath;
	std::string kind;                 // "synth" or "kit"
	std::vector<SettingValue> values; // every Setting the preset stores, and the values §15 lets the user try
	std::vector<CableValue> cables;   // every cable that has a protocol name
	std::vector<HiddenSetting> hidden;   // the Settings the menu hides now
	std::vector<SettingOptions> options; // every choice Setting's options now
	std::vector<std::string> warnings; // e.g. a kept cable with no protocol name, once per open
	std::vector<DrumInfo> drums;       // a Kit's drums (E52); empty for a Synth
};

// A change to the Editor Kit's drum list (E52, spec-v2 §13.1). Indices count every drum, in file order.
struct EditKitRequest {
	enum class Op : uint8_t { AddDrum, RemoveDrum, MoveDrum, SetDrums };
	Op op = Op::AddDrum;
	int32_t after = -1;  // AddDrum: the new drum goes after this one; -1 puts it first
	bool hasXml = false; // AddDrum: the drum's XML (a removed drum's, to put it back); without: the firmware's new drum
	std::string xml;
	bool selected = false; // AddDrum: the new drum becomes the selected one (the undo of removing the selected drum)
	int32_t index = 0;   // RemoveDrum
	int32_t from = 0;    // MoveDrum
	int32_t to = 0;
	std::vector<std::string> drums; // SetDrums (E58): every drum's element, in order
	int32_t drumsSelected = -1;     // SetDrums: the selected drum, an index into drums; -1 for none
};

// SliceSample (E58, spec-v2 §13.6): a WAV sliced into the drums of the one-drum Editor Kit, as the firmware's slicer
// slices. `count` equal slices (region mode), or the manual points (manual mode): exactly one of them.
struct SlicePoint {
	int64_t start = 0;     // in the file's frames
	int32_t transpose = 0; // semitones; clamped to -24..+24
};
struct SliceRequest {
	std::string path; // the WAV's card path
	int32_t count = 0;
	std::vector<SlicePoint> points;
};

// The reply (KitChanged): the whole Kit as SoundOpened gives it, under the new names, and the XML of every drum the
// change removed, with whether it was the selected drum (its undo passes that back as EditKitRequest::selected).
struct KitChangeResult {
	bool ok = false; // false: refused as a whole, nothing changed (error says why)
	std::string error;
	SoundState state;
	std::vector<std::string> removedXml;
	std::vector<bool> removedSelected; // one per removedXml
};

// "1=SYNTHS/A.XML,10=KITS/B.XML": CHANNEL=PATH items separated by commas. A comma starts a new item only when a
// channel number and '=' follow it, so a path may hold commas. Pure: no firmware.
bool parseSetupSpec(std::string_view spec, std::vector<SetupBinding>* out, std::string* error);

enum class TestLineStatus {
	Queued,
	QueueFull,
	ParseError,
	BadKey,
	NotBooted,
};

class Engine {
public:
	Engine();
	~Engine();

	Engine(const Engine&) = delete;
	Engine& operator=(const Engine&) = delete;

	// Builds/refreshes the card image on a dedicated thread (if cardFolder is set), opens it read-only,
	// boots the firmware headless, configures MIDI follow for single-preset routing, and attaches the
	// TestPort event sink and freeze callback.
	// Only one booted Engine may exist per process (the firmware is all globals).
	bool boot(const Config& config, std::string* errorOut = nullptr);
	bool isBooted() const;

	// Loads a Synth or Kit preset from the card image, swapping cleanly if another preset is already loaded.
	// On failure, invokes callbacks.onError and leaves any previously loaded preset intact.
	PresetLoadResult loadPreset(std::string_view cardPath, PresetKind kind = PresetKind::Auto);

	// Feeds raw MIDI bytes into the DIN UART stand-in so the firmware's own MIDI parser handles them (spec §3.7).
	// When midiFollowAnyChannel() is true (default for single-preset mode), channel voice status bytes are routed
	// to the MIDI follow channel so any MIDI channel 1..16 plays the loaded preset (spec §5). In Setup mode, `external`
	// MIDI (from an input) is rewritten to the editor's channel while an empty Setup's Editor sound takes every channel
	// (spec-v2 §5.2); the Engine's own (serve's `Note`, posted by the pump: external false) never is.
	bool midi(const uint8_t* bytes, size_t len, bool external = true);
	bool midi(std::initializer_list<uint8_t> bytes);

	void setMidiFollowAnyChannel(bool enable);
	bool midiFollowAnyChannel() const;

	// ---- Setups (E11, spec §5). Engine thread; a protocol thread posts these through the pump's command queue.

	// Makes the Setup `bindings`: a message on channel c from any input plays the preset bound to c; other channels
	// are ignored. Only bindings that differ from what is loaded change. A changed one loads beside the old preset
	// (which plays on until the load is done), then takes its channel; the old one's notes are released and it is
	// freed after its tail. The first call switches MIDI follow off and drops the blank song's clip, so loadPreset()
	// no longer applies. A binding that fails leaves its channel silent; the others still load. Refused as a whole
	// (ok false, nothing changed) for a channel outside 1-16, a channel given twice, an empty path, or while another
	// Setup change or audition is running (a load yields to the scheduler, which may call back into the Engine).
	//
	// `fxSong` (E36, spec §5.1) is the Setup's FX song, a card path ("SONGS/MY SONG.XML"); empty is None. Only when
	// it differs from what is applied: the file's song-level part (its reverb, delay, mod FX, EQ, filters, lo-fi,
	// stutter, pan, master compressor, volume, reverb send, and its tempo) is read into a scratch blank song, and the
	// song the Setup plays in switches to all of it in one step (None: to the scratch song's blank defaults, 120 BPM).
	// Nothing else is taken (no clip, instrument, swing or key). Tails ringing go on through the new FX, except that a
	// song with another reverb model replaces the reverb (it starts empty) and one with its delay off ends the echoes.
	// Bindings and held notes are untouched. A song that doesn't read leaves the blank defaults (fxSong.status Failed)
	// and the bindings load as usual.
	//
	// `editorChannel` (E42, spec-v2 §5.2) is where the Editor sound plays: 0 is Auto (the highest channel no binding
	// takes), 1 to 16 that channel. A Setup that binds the editor's channel is refused as a whole. A move releases the
	// Editor sound's held notes; nothing else of the Setup touches it.
	SetupResult setSetup(const std::vector<SetupBinding>& bindings, std::string_view fxSong = {},
	                     int32_t editorChannel = 0);
	// The FX song outside a Setup (a single preset: render --preset, play --preset), as setSetup takes it. Doesn't
	// start Setup mode. Refused (Failed) while a Setup change or audition runs, or in the card routine.
	FxSongResult setFxSong(std::string_view fxSong);
	// The song's Song FX as `key=value` lines (the song's fields and params, the AudioEngine's live reverb, the tempo,
	// and the key and swing that an FX song leaves alone), for tests. Engine thread.
	std::string songFxSummary() const;

	// Plays `note` on the audition instrument for `milliseconds`: `path` loaded (unless it already is) on the highest
	// channel that has neither a binding nor the editor (spec-v2 §5.2), beside the Setup, which it doesn't disturb. Then its note is released and, once
	// its tail is silent, it is removed. Fails with all 16 channels bound, for a preset that doesn't load, or while a
	// Setup change runs. Starts Setup mode as setSetup does.
	AuditionResult audition(std::string_view path, uint8_t note, uint8_t velocity, uint32_t milliseconds,
	                        PresetKind kind = PresetKind::Auto);

	SetupState setupState() const;
	// Leaves Setup mode (E19, spec §6.6: a Piece plays live): every bound preset, the audition and the presets still
	// retiring stop at once (no release tails) and are freed, and the Setup is forgotten, so Perform's entry can swap
	// the song. MIDI follow stays off; the next setSetup() or audition() enters Setup mode again. `loaded` is what a
	// freeze report names as loaded from now on. Refused (false, nothing changed) while a Setup change or audition
	// runs, or in the card routine. Yields to the scheduler (a Kit's free does). The FX song goes too: the blank
	// song's defaults apply (a Piece never plays under it), and the next setSetup() reads it again.
	// An open Editor sound goes too (E42): closed and freed. E44 writes it out first and opens it again after the
	// Piece (spec-v2 §5.8).
	bool unloadSetup(std::string_view loaded, std::string* error = nullptr);
	// True while a Setup change, an audition load or a free runs. The host task (setHostTask) isn't started then.
	bool setupBusy() const;

	// ---- The Editor sound (E42, spec-v2 §5). Engine thread, through the command queue as Setup changes are.

	// Opens the Editor sound: the preset's bytes (read from the card image, or given) are written into the overlay at
	// _ENGINE/OPEN.XML and loaded from there, so it never shares an instrument with a binding. It plays beside the
	// Setup on the editor channel (starting Setup mode as setSetup does), and its clip becomes the song's current
	// clip. An open sound is released (its tails play on) and freed once silent. Synths and Kits (E52). On failure the
	// old one stays open.
	SoundState openSound(const OpenSoundRequest& request);
	// Changes the Editor Kit's drum list (E52, spec-v2 §13.1): writes the Kit with the firmware's writer, changes the
	// drum elements of its <soundSources> list, and opens the result as openSound does (the name and source path
	// stay). The Kit's held notes are released. Refused as a whole, changing nothing, when no Kit is open or an index
	// or the XML is wrong.
	KitChangeResult editKit(const EditKitRequest& request);
	// Slices a WAV into the Editor Kit's drums (E58, spec-v2 §13.6), with the firmware slicer's own calls on the Kit
	// (a host copy of Slicer::doSlice and its manual-points block). The Kit must have one sound drum; the result holds
	// it as removedXml, so EditKitRequest::SetDrums puts it back. Refused as a whole, changing nothing, like editKit.
	KitChangeResult sliceSample(const SliceRequest& request);
	// Opens the Deluge's own new synth as the Editor sound (E50, spec-v2 §8.2: Blank's base): the firmware's
	// Sound::setupAsBlankSynth, made as its UI makes a new synth, never read from a file. Otherwise as openSound.
	SoundState openBlankSynth(const std::string& name);
	// Releases the Editor sound's notes and frees it once silent. False with why when nothing is open or it's busy.
	bool closeSound(std::string* error = nullptr);
	// Applies an edit (spec-v2 §5.4): first the Settings that change what shows (synth mode, oscillator types,
	// filter modes, ...) in the order given, the refused ones tried again until a round applies none, then the other
	// Settings in the order given, then cables, each refused or applied on its own; errors in the edit's order. A
	// change to a Setting that kills voices fast-releases them and waits 10 ms of virtual time first. Returns every
	// value that changed and what the menu hides and offers now (§5.5).
	EditResult edit(const EditRequest& request);
	// Loads a DX7 voice into oscillator 1 (E54, spec-v2 §13.4) as the Deluge's DX7 cartridge menu does (the firmware's
	// DX7Cartridge reader, then DxCartridge::loadPatch), the sounding voices fast-released first as for a Setting
	// that kills voices. Answers as edit() does: every DX7 Setting the voice changed, so their old values undo it.
	// Refused as a whole (ok false, error), changing nothing: no sound open, a Kit's drum that isn't a sound drum,
	// oscillator 1 not DX7 (or hidden), a file the reader refuses, or an index outside it.
	EditResult loadDx7Patch(const Dx7LoadRequest& request);
	// A `.syx` file's voice names as the cartridge menu lists them (32 for a bank, 1 for a single voice), read by the
	// firmware's DX7Cartridge. False with why when it refuses the file. Any thread: it reads only `bank`.
	static bool dx7BankNames(std::string_view bank, std::vector<std::string>* names, std::string* error);
	// What the Editor sound holds now, ramp targets for params that are ramping (as edit() reports them).
	SoundState soundState() const;
	// The overlay writer (E44, spec-v2 §5.7, §6.1 step 2 and the read of 3): finishes any running ramp (each param
	// jumps to its target, so the file holds what the replies said), writes the Editor sound with the firmware's own
	// writer into the overlay at `overlayPath` (StorageManager::createXMLFile, Output::writeToFile through
	// Instrument* with the Editor clip, closeFileAfterWriting; overwriting) and reads the file back through FatFS into
	// `xml`. Rewriting one file reuses its clusters (FatFS's cluster hole), so the overlay doesn't grow. False with why
	// (no sound open, busy, the writer failed).
	bool writeSound(std::string_view overlayPath, std::string* xml, std::string* error = nullptr);
	// Names the Editor sound after a save (E45, spec-v2 §6.1 step 4), as SaveInstrumentPresetUI::performSave does:
	// the instrument's name and folder become the file's (`sourcePath`'s stem and folder) and it may exist on the
	// card; soundState() reports `name` and `sourcePath` from now on. False with why when no sound is open.
	bool nameSound(std::string_view name, std::string_view sourcePath, std::string* error = nullptr);
	// Writes `bytes` into the overlay at card path `path` through FatFS, making the folders it lacks (E45, spec-v2
	// §6.3: a late file the card folder gained after the image was built). False with why (busy, FatFS failed).
	bool writeCardFile(std::string_view path, std::string_view bytes, std::string* error = nullptr);
	// A Setting's value as the firmware holds it at this moment: mid-ramp, the step it has reached (tests). False for
	// an unknown name or with no sound open.
	bool liveSettingValue(std::string_view name, EditValue* out) const;
	// A note for "the editor" (spec-v2 §5.2, `Note` on channel 0): on the editor channel through the DIN stand-in, not
	// rewritten; with no editor channel (all 16 bound), straight to the instrument as a pad press auditions it.
	bool editorNote(bool on, uint8_t note, uint8_t velocity);
	// Whether the Editor sound is open, and whether a ramp is still stepping.
	bool soundOpen() const;
	bool rampsRunning() const;
	// A Kit's drum i's voices now (0 for no such sound drum; tests).
	int32_t kitDrumVoiceCount(int32_t drum) const;
	// The Editor sound's voices now (0 with none open), and whether its clip is the song's current clip (tests).
	int32_t soundVoiceCount() const;
	bool soundClipIsCurrent() const;

	// Injects one text line directly into TestPort::injectReceived() immediately (spec §3.7).
	TestLineStatus testLine(std::string_view line);

	// Schedules a test-port line to be injected deterministically during render() once virtualSeconds() >= atVirtualSeconds.
	void scheduleTestLine(double atVirtualSeconds, std::string line);
	void clearScheduledTestLines();

	// Advances the firmware scheduler until `frames` stereo int32 frames (2 * frames int32_t samples) have been
	// produced into `interleavedOut` (or discarded when `interleavedOut == nullptr`).
	size_t render(int32_t* interleavedOut, size_t frames);

	void setCallbacks(Callbacks callbacks);

	// ---- Real time (E8, spec §3.8). The pump (engine/pump) drives these from the engine thread.

	// Every frame the simulated DMA plays goes to `sink` as it plays, wherever the firmware is: inside render(), or
	// inside a preset load that yields to the scheduler. A sink that blocks holds the virtual clock (it advances
	// only as the firmware reads it), which is how the pump paces the firmware on the audio backend. With a sink,
	// render() keeps no frames past its target for the next call. Empty: frames only go to render()'s buffer.
	void setFrameSink(std::function<void(const int32_t* frame)> sink);

	// Registers `task` with the firmware's scheduler as a repeating host task (the pump's command queue). The
	// scheduler never starts it while sdRoutineLock is set or while a card read is in progress, and it is never
	// re-entered: while it runs (a preset load yields to the scheduler) its turns are skipped. Registered on the
	// first call only (an offline render never has it, so its scheduling stays as it was); later calls replace the
	// function. Engine thread.
	void setHostTask(std::function<void()> task);

	// Reports a freeze with `code` (as FREEZE_WITH_ERROR does: code, what was loaded, a backtrace of the calling
	// thread, then the onFreeze callback) and exits the process with status 70. Any thread: the pump's watchdog
	// calls it with "HANG" while the engine thread is stuck.
	[[noreturn]] static void freeze(std::string_view code);

	// ---- Perform (E14, spec §6). Engine thread.

	// The firmware's Current Recipe: facts, macros, seed and every Part's and lane's Sound pick (rolled ones too).
	CurrentRecipeInfo currentRecipe() const;
	// The Current Recipe as a Recipe file: the firmware's own writeRecipeFile() (every fact, the macros, each Part's
	// take, octave, biases and pick, each lane's pick, the variants, the seed), so Piece Parity can hold it against the
	// file delugemu's quick save writes (E17, spec §9.3 check 1). The layout is this writer's, not byte for byte the
	// card's: compare it parsed. Empty when there is no Current Recipe.
	std::string currentRecipeFile() const;
	// Every playable genre's stable name, in the firmware's order (parents, which never play, left out).
	std::vector<std::string> genreNames() const;
	// Every playable genre with its Parts in roster order, their lanes and Palettes (spec §6.3), with the card's
	// Palette override files read as a genre pick reads them. A synth part's Palette is its table's entries with their
	// weights. A lane's is what the firmware's own rollSounds() picks over this card in `laneRolls` rolls of fixed
	// entropies: each file (or FX preset) it picked, weighted by how often (a lane's roll goes through the genre's drum
	// kits, tags and folders, so no table lists its files). Outside Perform only: it stages each genre's override. False
	// on a card error, with why.
	bool genres(std::vector<GenreListing>* out, std::string* error, int32_t laneRolls = kDefaultLaneRolls);
	// Whether the firmware's transport (internal or external clock) is running.
	bool transportPlaying() const;
	// Whether a context menu (Perform's leave menu among them) is the current UI. Engine thread.
	bool contextMenuOpen() const;
	// Perform's current piece replayed from its log, as Capture replays it, into notes. Only once the transport has
	// stopped: it closes the card log's files (cardLog.finish()), so Perform logs nothing more after it.
	PieceNotesInfo pieceNotes();

	// Inspection & metrics
	double virtualSeconds() const;
	// The firmware scheduler's clock (getSystemTime(), which stamps test events "S.SSSS: ...") minus virtualSeconds(),
	// read once at boot: an event's stamp minus this is the virtual time it was sent at.
	double schedulerClockOffset() const;
	uint64_t totalFramesRendered() const;
	uint64_t dmaOverruns() const;
	int32_t voiceCount() const;
	int32_t peakVoiceCount() const;
	void resetPeakVoiceCount();
	size_t stealableBytesUsed() const;
	size_t allocatorLiveBytes() const;  // every live GeneralMemoryAllocator byte, stealable or not
	size_t allocatorLiveBlocks() const;
	size_t allocatorArenaBytes() const; // how far the allocator's arena has carved blocks: its high-water mark
	size_t clusterLoadQueueDepth() const; // sample Clusters queued for loading from the card, not yet loaded
	RenderWindows renderWindows() const;  // the audio routine's renders since boot (spec §9.1, the render window)
	// The firmware's AudioEngine::audioSampleTimer: samples rendered since boot. A free-running global LFO's phase at a
	// new Sound's first note follows it (Sound::stopSkippingRendering), so Parity starts the Engine's play lines at
	// the Reference's value (render --start-sample).
	uint32_t audioSampleTimer() const;
	std::string loadedPresetPath() const;
	std::string cardImagePath() const;
	// The files of the card image boot() built or refreshed from the card folder, as its manifest has them (E45,
	// spec-v2 §6.3); empty when it booted on a given image. Set once at boot.
	const std::vector<CardFile>& bootedCardFiles() const;

private:
	struct Impl;
	std::unique_ptr<Impl> impl_;
};

} // namespace deluge::engine::core
