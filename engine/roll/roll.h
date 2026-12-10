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
	std::map<std::string, uint32_t> failures; // per rule, how many draws failed it
	std::vector<DrawTry> tries;               // every draw, in order
};

// Steps 1 to 4 of spec-v2 §8.3 on a booted Engine (with no sound open): for each draw, open the base as the Editor
// sound, apply the drawn Settings and cables through Engine::edit (the editor's own code), check the caps, write it
// with the overlay writer, open what it wrote, play the playability script into it and check the rules. A failed draw
// draws again from the same stream (the Roll number's SplitMix64); after `maxDraws` failed draws the roll fails with
// the rule that failed most. A drawn Setting the sound hides once the draw's other Settings apply (Mod-FX depth with
// no Mod-FX: the firmware's own isRelevant() says) keeps the base's value, and `draw` marks it not applied. Any other
// item the Engine refuses fails the roll at once: the template is wrong.
RollResult rollSound(core::Engine& engine, const RollOptions& options);

} // namespace deluge::engine::roll
