// Perform state host code reads from the firmware (E14, spec §6.2): the Current Recipe, the genre list and the
// transport. Compiled in `engine_core_obj` with firmware headers and flags; exposes only `core/engine.h`'s plain types.
#include "core/engine.h"

#include "generative/core/genre.h"
#include "generative/core/lane_names.h"
#include "generative/core/recipe.h"
#include "generative/core/types.h"
#include "generative/firmware/current_recipe.h"
#include "playback/playback_handler.h"

namespace deluge::engine::core {

namespace {

namespace gen = deluge::generative;

const char* roleName(gen::Role role) {
	switch (role) {
	case gen::Role::Drums:
		return "drums";
	case gen::Role::Bass:
		return "bass";
	case gen::Role::Chords:
		return "chords";
	case gen::Role::Pad:
		return "pad";
	case gen::Role::Lead:
		return "lead";
	case gen::Role::FX:
		return "fx";
	}
	return "?";
}

// The Scale enum's values in order, kebab case, as gen_emu.py's scale_names() derives them from types.h.
constexpr const char* kScaleNames[] = {"major",      "minor",          "dorian",          "phrygian",
                                       "lydian",     "mixolydian",     "locrian",         "melodic-minor",
                                       "harmonic-minor", "hungarian-minor", "marva",      "arabian"};
static_assert(sizeof(kScaleNames) / sizeof(kScaleNames[0]) == gen::kNumScales,
              "a scale was added to the firmware's Scale enum: name it here");

} // namespace

CurrentRecipeInfo Engine::currentRecipe() const {
	CurrentRecipeInfo info;
	const gen::firmware::CurrentRecipe& current = gen::firmware::currentRecipe;
	info.exists = current.exists && current.recipe.genre != nullptr;
	if (!info.exists) {
		return info;
	}
	const gen::Recipe& recipe = current.recipe;
	const gen::Genre& genre = *recipe.genre;
	info.genre = genre.name;
	info.seed = current.seed;
	info.tempoHundredths = recipe.tempo;
	info.keyRoot = recipe.keyRoot;
	info.scale = static_cast<int32_t>(recipe.scale);
	info.scaleName = info.scale >= 0 && info.scale < gen::kNumScales ? kScaleNames[info.scale] : "?";
	info.swing = recipe.swing;
	info.swingInterval = recipe.swingInterval;
	for (int32_t m = 0; m < kNumMacros; ++m) {
		info.macros[m] = gen::macroToPoints(recipe.macros.value[m]);
	}
	for (size_t p = 0; p < genre.parts.size() && p < static_cast<size_t>(gen::kMaxParts); ++p) {
		const gen::PartSpec& spec = genre.parts[p];
		RecipePartPick part;
		part.index = static_cast<int32_t>(p);
		part.name = spec.name;
		part.role = roleName(spec.role);
		if (spec.lanes.empty()) {
			part.pick = current.sounds.part[p].c_str();
		}
		for (const gen::LaneSpec& laneSpec : spec.lanes) {
			RecipeLanePick lane;
			lane.lane = static_cast<int32_t>(laneSpec.lane);
			lane.name = gen::laneName(laneSpec.lane);
			if (lane.lane >= 0 && lane.lane < gen::kNumLanes) {
				lane.pick = current.sounds.lane[lane.lane].c_str();
			}
			part.lanes.push_back(std::move(lane));
		}
		info.parts.push_back(std::move(part));
	}
	return info;
}

std::vector<std::string> Engine::genreNames() const {
	std::vector<std::string> names;
	for (const gen::Genre* genre : gen::allGenres()) {
		if (genre != nullptr && gen::findGenre(genre->name) == genre) {
			names.emplace_back(genre->name);
		}
	}
	return names;
}

bool Engine::transportPlaying() const {
	return isBooted() && playbackHandler.isEitherClockActive();
}

} // namespace deluge::engine::core
