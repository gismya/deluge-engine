// A roll (E49, spec-v2 §8.3): a Starting sound from a template, on a booted Engine. The worker form of
// `deluge-engine roll` runs it; serve runs that in a child process, so a freeze can't take the live Engine down.
#pragma once

#include "core/engine.h"
#include "roll/draw.h"
#include "roll/metrics.h"
#include "roll/templates.h"

#include <functional>
#include <map>
#include <string>

namespace deluge::engine::roll {

inline constexpr uint32_t kMaxDraws = 20;
// Where the roll writes each draw in the Engine's overlay (spec-v2 §5.7's overlay writer). Never on the card folder.
inline constexpr const char* kRollOverlayPath = "_ENGINE/ROLL.XML";

struct RollOptions {
	const Template* tmpl = nullptr;
	uint32_t rollNumber = 0;
	uint32_t maxDraws = kMaxDraws; // at least 1
	// An area roll (spec-v2 §8.5): only this area is drawn, on `baseXml` (the sound as it is now). Empty: a whole roll
	// on the template's base.
	std::string area;
	std::string baseXml;
	// The card's files below SAMPLES/ (cardSampleFiles), for a template that picks samples (E56, spec-v2 §13.7).
	std::vector<std::string> cardFiles;
	// Tests: every draw also fails this rule ("peak", "rms", "sound" or "silence"), so the redraws run to the end.
	std::string testFailRule;
	// Called between render chunks (about every 0.1 s of virtual time) and between draws: a worker shows it's alive.
	std::function<void()> onProgress;
};

// One draw's outcome: its metrics and the rules it failed (none for the passing draw).
struct DrawTry {
	Draw draw;
	Metrics metrics;
	std::vector<std::string> failed;
};

struct RollResult {
	bool ok = false;
	std::string error;      // why it failed: a rule failed in every draw, or the Engine couldn't load or edit
	std::string mostFailed; // the rule that failed most, when every draw failed one
	uint32_t draws = 0;     // the draws it took (the passing one included)
	Draw draw;              // the passing draw (or the last one tried)
	Metrics metrics;        // the passing draw's (or the last one's)
	std::string xml;        // the Starting sound, as the overlay writer wrote it
	core::EditRequest areaEdit; // an area roll's: the edit that turns the base into `xml` (RollDone.area_edit)
	std::map<std::string, uint32_t> failures; // per rule, how many draws failed it
	std::vector<DrawTry> tries;               // every draw, in order
	std::vector<std::string> leftOut;         // a Kit's: the words of the drums left out (none found), base order
};

// A draw whose picked file the Engine refused (not a sample or a wavetable it loads) fails this rule and draws again.
inline constexpr const char* kFileRule = "file";

// Steps 1 to 4 of spec-v2 §8.3 on a booted Engine (with no sound open): for each draw, open the base as the Editor
// sound, apply the drawn Settings and cables through Engine::edit (the editor's own code), check the caps, write it
// with the overlay writer, open what it wrote, play the playability script into it and check the rules. A failed draw
// draws again from the same stream (the Roll number's SplitMix64); after `maxDraws` failed draws the roll fails with
// the rule that failed most. A drawn Setting the sound hides once the draw's other Settings apply (Mod-FX depth with
// no Mod-FX: the firmware's own isRelevant() says) keeps the base's value, and `draw` marks it not applied. Any other
// item the Engine refuses fails the roll at once: the template is wrong.
// A template without a base file starts from the firmware's new synth (Engine::openBlankSynth), written once by the
// overlay writer; a value of it the ranges couldn't draw fails the roll. An area roll (options.area) draws the whole
// stream as a whole roll does but applies only its area's part, on options.baseXml; the playability rules judge the
// whole sound, and `areaEdit` is the edit that makes it from the base.
RollResult rollSound(core::Engine& engine, const RollOptions& options);

// Plays `script` into the open Editor sound (editorNote, velocity 100, note-off 64) and returns what it rendered,
// `script.frames` interleaved stereo frames. `onProgress` is called about every 0.1 s of virtual time (may be empty).
// The roll's renders and `render --metrics` (E59) use it.
std::vector<int32_t> playScript(core::Engine& engine, const PlayScript& script, const std::function<void()>& onProgress);

} // namespace deluge::engine::roll
