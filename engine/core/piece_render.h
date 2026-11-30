// Rendering a Piece offline (E14, spec §6.1, §6.2): the Recipe as S7's "next recipe" lines, the Perform entry, PLAY,
// and the audio from gen_start, every step at a fixed virtual time through the test port's inject route (§3.7).
// Pure C++ header: includes no firmware or protobuf headers.
#pragma once

#include "core/engine.h"

#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace deluge::engine::core {

constexpr double kMaxPieceSeconds = 20.0 * 60.0; // spec §6.2: at most 20 minutes
constexpr double kDefaultPieceSeconds = 60.0;
constexpr size_t kPeakPairs = 2000; // about 2000 min/max pairs for the waveform (spec §6.2)

// A Sound pick: `next recipe part P PATH` (roster index) or `next recipe lane L PATH` (the firmware's Lane order).
struct PiecePick {
	bool lane = false;
	int32_t index = 0;
	std::string path;
};

struct PieceRequest {
	std::string genre;              // stable name (techno-dub)
	uint32_t seed = 0;              // sets `seed` and, unless `entropy` is given, `entropy` too (spec §6.1)
	std::optional<uint32_t> entropy;
	std::vector<PiecePick> picks;
	double seconds = kDefaultPieceSeconds; // audio from gen_start
	// The test-port lines that enter Perform from boot (engine/cli/piece_entry.txt): '#' comments and blank lines
	// skipped. They stop at the DISCARD SONG? prompt's OK; renderPiece() presses PLAY itself.
	std::string entryText;
	// Test only: leave the "next recipe" lines out, so the entry rolls without them and the render must fail.
	bool skipRecipeLines = false;
};

struct PieceSection {
	std::string name; // INTRO, GROOVE ... as gen_section names it
	int32_t occurrence = 0;
	int32_t bar = 0;       // the Piece's bar it starts on (bar 0 at PLAY)
	double seconds = 0.0;  // when its event arrived, from gen_start (the test port sends events from the buttons task:
	                       // a few ms after the Section line)
};

// What one Part or lane played, from its gen_sound event at the entry.
struct PieceSound {
	int32_t part = 0;
	std::string partName;
	int32_t lane = -1; // -1 for a synth part
	std::string laneName;
	std::string source; // pick, fallback, default, silent, card_error
	std::string path;   // empty when nothing loaded
};

struct PieceResult {
	bool ok = false;
	std::string error;
	CurrentRecipeInfo recipe;          // the Current Recipe as played
	std::vector<PieceSound> sounds;    // every Part's and lane's gen_sound, in event order
	std::vector<PieceSound> warnings;  // the ones that didn't load their pick: missing or silent
	int32_t soundsMissing = 0;         // the gen_sound_missing count (0 when none was sent)
	std::vector<PieceSection> sections;
	std::vector<std::pair<float, float>> peaks; // min, max per bucket, -1..1, over both channels
	uint64_t frames = 0;
	int32_t peakVoices = 0;
	uint64_t dmaOverruns = 0;
	double playVirtualSeconds = 0.0; // virtual time of gen_start since boot
	bool sawRecipeTaken = false;
	// Notes per Part and lane (spec §6.2): "perform_log" (Perform's log replayed as Capture replays it, source 1), or
	// "none" (source 3) with why in notesError. Notes starting at or after the length are left out.
	std::string notesSource = "none";
	std::string notesError;
	std::vector<PieceNote> notes;
};

struct PieceCallbacks {
	// Audio from gen_start, in order; return false to stop (an I/O error).
	std::function<bool(const int32_t* interleavedStereo, size_t frames)> onAudio;
	// Called after every rendered chunk (offline: about every 10 ms of virtual time).
	std::function<void(double virtualSeconds)> onTick;
	std::function<void(std::string_view line)> onLog;
	// Every test event as it arrives, with the virtual time (seconds since boot).
	std::function<void(double virtualSeconds, std::string_view event)> onEvent;
};

// The entry text's lines, comments and blanks skipped.
std::vector<std::string> pieceEntryLines(std::string_view text);
// The "next recipe" lines a request sends, in order (spec §6.1).
std::vector<std::string> pieceRecipeLines(const PieceRequest& request);
// Parses one gen_sound event against the genre's parts and lanes. False for anything else.
bool parsePieceSound(std::string_view event, const CurrentRecipeInfo& recipe, PieceSound* out);
// The result as JSON (RenderDone's fields, spec §7.5), the same bytes for the same render.
std::string pieceResultJson(const PieceRequest& request, const PieceResult& result);

// Runs a booted Engine through spec §6.2's steps 2 to 4. The caller writes the WAV from callbacks.onAudio.
PieceResult renderPiece(Engine& engine, const PieceRequest& request, const PieceCallbacks& callbacks);

} // namespace deluge::engine::core
