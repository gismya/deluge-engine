// `--setup` for `deluge-engine render` and `play` (E11, spec §5).
#pragma once

#include "core/engine.h"
#include "core/midi_input.h"

#include <cstdint>
#include <string>
#include <vector>

namespace deluge::engine::cli {

// A change at a time in the render: `--setup-at S:SPEC`, `--audition-at S:NOTE:VELOCITY:MS:PATH` or
// `--fx-song-at S:PATH`.
struct TimedSetupCommand {
	double atSeconds = 0.0; // from the start of the render (lead-in included, as MIDI events are placed after it)
	bool audition = false;
	bool fxSongChange = false; // --fx-song-at: the Setup stays, its FX song changes (the others keep the FX song)
	std::vector<core::SetupBinding> bindings; // setup
	std::string fxSong;                       // --fx-song-at: the card path, or empty for None
	std::string path;                         // audition
	uint8_t note = 60;
	uint8_t velocity = 100;
	uint32_t milliseconds = 500;
};

bool parseSetupAt(const std::string& text, TimedSetupCommand* out, std::string* error);
bool parseAuditionAt(const std::string& text, TimedSetupCommand* out, std::string* error);
bool parseFxSongAt(const std::string& text, TimedSetupCommand* out, std::string* error);

// Prints one line per binding to stderr ("setup: ch 1 loaded PATH (5.9 ms)"), and the FX song's ("setup: fx song
// applied PATH (3.1 ms)"). Returns the number of bindings that failed (a failed FX song isn't counted).
int printSetupResult(const core::SetupResult& result, const char* prefix);
// "PREFIX: fx song applied PATH (3.1 ms)", "... unchanged ...", "... failed PATH: why", or "... none" for None.
void printFxSongResult(const core::FxSongResult& result, const char* prefix);

struct SetupRenderOptions {
	core::Config config;
	std::vector<core::SetupBinding> bindings;
	std::string fxSong; // --fx-song: the Setup's FX song from the start; empty: None
	std::vector<TimedSetupCommand> commands;
	core::MidiSequence midi;
	double leadInSeconds = 0.1;
	size_t totalFrames = 0;
	std::string outPath;
	// >= 0: the WAV starts once the firmware's audio sample timer reaches this (frames before are dropped), so renders
	// of Setups that take different times to load start at the same time since boot (free-running oscillators and
	// LFOs then meet their notes at the same phase, as render --script's --start-sample does for Parity).
	int64_t startSample = -1;
};

// Boots, makes the Setup, then renders the MIDI (lead-in first) with the timed commands to a 24-bit WAV. Every frame
// the firmware plays after the Setup is made goes into the WAV, those played while a command loads too. Returns the
// process exit status. A binding that fails is reported and the rest render (status 0).
int renderSetup(const SetupRenderOptions& options);

} // namespace deluge::engine::cli
