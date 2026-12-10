// A roll (E49). See roll.h.
#include "roll/roll.h"

#include <algorithm>
#include <vector>

namespace deluge::engine::roll {

namespace {

constexpr size_t kChunkFrames = core::kSampleRate / 10; // render 0.1 s at a time, so progress shows
constexpr double kQuietLimitS = 30.0;                   // longest a closed sound's tail may ring before the next draw
constexpr double kQuietAfterS = 1.0;                    // then this much more, for the song's reverb

void renderFrames(core::Engine& engine, int32_t* out, size_t frames, const RollOptions& options) {
	size_t done = 0;
	while (done < frames) {
		const size_t n = std::min(kChunkFrames, frames - done);
		engine.render(out != nullptr ? out + done * core::kChannels : nullptr, n);
		done += n;
		if (options.onProgress) {
			options.onProgress();
		}
	}
}

// Plays the script into the open Editor sound and returns what it rendered.
std::vector<int32_t> play(core::Engine& engine, const PlayScript& script, const RollOptions& options) {
	std::vector<int32_t> audio(script.frames * core::kChannels);
	size_t at = 0;
	for (const NoteEvent& e : script.events) {
		renderFrames(engine, audio.data() + at * core::kChannels, e.frame - at, options);
		at = e.frame;
		engine.editorNote(e.on, e.note, e.on ? kScriptVelocity : 64);
	}
	renderFrames(engine, audio.data() + at * core::kChannels, script.frames - at, options);
	return audio;
}

// Closes the Editor sound and renders until its tail is silent, so the next draw starts from quiet.
void closeQuietly(core::Engine& engine, const RollOptions& options) {
	std::string ignored;
	engine.closeSound(&ignored);
	const size_t limit = static_cast<size_t>(kQuietLimitS * 10);
	for (size_t i = 0; i < limit && engine.voiceCount() > 0; ++i) {
		renderFrames(engine, nullptr, kChunkFrames, options);
	}
	renderFrames(engine, nullptr, static_cast<size_t>(kQuietAfterS * core::kSampleRate), options);
}

std::string describe(const core::EditError& e) {
	return e.name + ": " + e.message;
}

} // namespace

RollResult rollSound(core::Engine& engine, const RollOptions& options) {
	RollResult result;
	const Template& t = *options.tmpl;
	SplitMix64 rng(options.rollNumber);
	const PlayScript script = playabilityScript(t.releaseS);
	if (options.maxDraws == 0) {
		result.error = "a roll needs at least one draw";
		return result;
	}
	const bool areaRoll = !options.area.empty();
	std::string baseXml = areaRoll ? options.baseXml : std::string(t.baseXml);
	if (areaRoll) {
		result.error = areaProblem(t, options.area);
		if (result.error.empty() && baseXml.empty()) {
			result.error = "an area roll needs the sound it rolls as its base";
		}
		if (!result.error.empty()) {
			return result;
		}
	}
	if (baseXml.empty()) {
		// Blank (spec-v2 §8.2): the firmware's new synth is the base. Its bytes, as the overlay writer writes them,
		// are what every draw opens.
		const core::SoundState blank = engine.openBlankSynth(t.name);
		if (!blank.ok) {
			result.error = "the new synth didn't open: " + blank.error;
			return result;
		}
		std::string names;
		for (const std::string& name : baseOutOfRange(t, blank.values)) {
			names += (names.empty() ? "" : ", ") + name;
		}
		if (!names.empty()) {
			result.error = "the new synth holds a value the template can't draw (the template is wrong): " + names;
			return result;
		}
		std::string error;
		if (!engine.writeSound(kRollOverlayPath, &baseXml, &error)) {
			result.error = "the overlay writer failed on the new synth: " + error;
			return result;
		}
	}

	for (uint32_t draw = 1; draw <= options.maxDraws; ++draw) {
		if (draw > 1) {
			closeQuietly(engine, options);
		}
		result.draws = draw;
		core::OpenSoundRequest base;
		base.xml = baseXml;
		base.name = t.name;
		const core::SoundState opened = engine.openSound(base);
		if (!opened.ok) {
			result.error = std::string("the template's base didn't load: ") + opened.error;
			return result;
		}
		result.draw = drawSound(t, rng);
		if (areaRoll) {
			result.draw = onlyArea(result.draw, options.area);
		}
		const core::EditResult edited = engine.edit(editFor(result.draw, opened.cables));
		if (!edited.ok) {
			result.error = "the Engine didn't apply the draw: " + edited.error;
			return result;
		}
		const core::SoundState drawn = engine.soundState();
		for (const core::EditError& e : edited.errors) {
			const bool hidden = std::any_of(drawn.hidden.begin(), drawn.hidden.end(),
			                                [&](const core::HiddenSetting& h) { return h.name == e.name; });
			auto it = std::find_if(result.draw.settings.begin(), result.draw.settings.end(),
			                       [&](const DrawnSetting& s) { return s.name == e.name; });
			if (!hidden || it == result.draw.settings.end()) {
				result.error = std::string(areaRoll ? "the sound refused a drawn value (it may not suit the template): "
				                                    : "the Engine refused a drawn value (the template is wrong): ")
				               + describe(e);
				return result;
			}
			it->applied = false;
		}
		std::vector<std::string> failed = failedCaps(t, drawn.values);

		std::string error;
		if (!engine.writeSound(kRollOverlayPath, &result.xml, &error)) {
			result.error = "the overlay writer failed: " + error;
			return result;
		}
		// What the user gets is the file: open what was written and judge that.
		core::OpenSoundRequest written;
		written.xml = result.xml;
		written.name = t.name;
		const core::SoundState reopened = engine.openSound(written);
		if (!reopened.ok) {
			result.error = "the rolled sound didn't load: " + reopened.error;
			return result;
		}
		const std::vector<int32_t> audio = play(engine, script, options);
		result.metrics = measure(script, audio.data(), script.frames);
		for (std::string& rule : failedRules(result.metrics, t)) {
			failed.push_back(std::move(rule));
		}
		if (!options.testFailRule.empty()
		    && std::find(failed.begin(), failed.end(), options.testFailRule) == failed.end()) {
			failed.push_back(options.testFailRule);
		}
		result.tries.push_back(DrawTry{result.draw, result.metrics, failed});
		if (failed.empty()) {
			result.ok = true;
			if (areaRoll) {
				result.areaEdit = areaEdit(result.draw, opened.cables);
			}
			return result;
		}
		for (const std::string& rule : failed) {
			++result.failures[rule];
		}
	}
	const auto most = std::max_element(result.failures.begin(), result.failures.end(),
	                                   [](const auto& a, const auto& b) { return a.second < b.second; });
	result.mostFailed = most->first;
	result.error = "no draw passed the playability rules in " + std::to_string(options.maxDraws) + ": '"
	               + most->first + "' failed " + std::to_string(most->second) + " times";
	return result;
}

} // namespace deluge::engine::roll
