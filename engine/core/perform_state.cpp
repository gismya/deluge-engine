// Perform state host code reads from the firmware (E14, spec §6.2): the Current Recipe, the genre list, the transport
// and whether a context menu is open. Compiled in `engine_core_obj` with firmware headers and flags; exposes only
// `core/engine.h`'s plain types.
#include "core/engine.h"
#include "core/piece_render.h"

#include "generative/core/genre.h"
#include "generative/core/lane_names.h"
#include "generative/core/recipe.h"
#include "generative/core/recipe_file.h"
#include "generative/core/types.h"
#include "generative/core/palette.h"
#include "generative/firmware/card_sounds.h"
#include "generative/firmware/current_recipe.h"
#include "gui/ui/ui.h"
#include "playback/playback_handler.h"

#include <algorithm>
#include <map>
#include <string>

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

// The Scale enum's values in order, kebab case, as gen_emu.py's scale_names() derives them from types.h. It may name
// more scales than the firmware it is built against has (the pin can trail generative's tip, #123): lookups stop at
// gen::kNumScales, and a scale the firmware adds past this table still fails the build until it is named here.
constexpr const char* kScaleNames[] = {"major",          "minor",           "dorian",  "phrygian",
                                       "lydian",         "mixolydian",      "locrian", "melodic-minor",
                                       "harmonic-minor", "hungarian-minor", "marva",   "arabian",
                                       "phrygian-dominant"};
static_assert(sizeof(kScaleNames) / sizeof(kScaleNames[0]) >= gen::kNumScales,
              "a scale was added to the firmware's Scale enum: name it here");
static_assert(kPieceParts == gen::kMaxParts && kPieceLanes == gen::kNumLanes,
              "the firmware's roster or lane count changed: update piece_render.h");
static_assert(kPieceMacroPoints == gen::kMacroPoints && kPieceMinTempo == gen::kMinTempo
                  && kPieceMaxTempo == gen::kMaxTempo && kPieceScales == gen::kNumScales
                  && kPieceMaxSwing == gen::kMaxSwing,
              "a Recipe field's range changed in the firmware: update piece_render.h");

// The card's folders as the firmware lists them, each read once: a lane's roll lists its folders several times, and
// thousands of rolls would otherwise read the card each time.
class CachedFolders final : public gen::FolderLister {
public:
	bool list(const char* folder, gen::FileVisitor& visitor) override {
		auto it = cache_.find(folder);
		if (it == cache_.end()) {
			struct Collect final : gen::FileVisitor {
				std::vector<std::string> names;
				void file(const char* name) override { names.emplace_back(name); }
			} collect;
			if (!card_.list(folder, collect)) {
				return false;
			}
			it = cache_.emplace(folder, std::move(collect.names)).first;
		}
		for (const std::string& name : it->second) {
			visitor.file(name.c_str());
		}
		return true;
	}

private:
	gen::firmware::CardFolders card_;
	std::map<std::string, std::vector<std::string>> cache_;
};

std::vector<PaletteSound> paletteFromCounts(const std::map<std::string, uint32_t>& counts) {
	std::vector<PaletteSound> out;
	for (const auto& [path, count] : counts) {
		out.push_back({path, count});
	}
	std::stable_sort(out.begin(), out.end(), [](const PaletteSound& a, const PaletteSound& b) {
		return a.weight > b.weight;
	});
	return out;
}

// A Recipe file as text: each tag and attribute on a line of its own, as RecipeFileWriter's comments describe.
class TextRecipeWriter final : public gen::RecipeFileWriter {
public:
	void openTag(const char* tag) override { text += std::string("<") + tag; }
	void attribute(const char* name, const char* value) override {
		text += std::string("\n\t") + name + "=\"" + value + "\"";
	}
	void endAttributes() override { text += ">\n"; }
	void closeEmptyTag() override { text += " />\n"; }
	void closeTag(const char* tag) override { text += std::string("</") + tag + ">\n"; }

	std::string text = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n";
};

} // namespace

std::string Engine::currentRecipeFile() const {
	const gen::firmware::CurrentRecipe& current = gen::firmware::currentRecipe;
	if (!current.exists || current.recipe.genre == nullptr) {
		return {};
	}
	// As saveCurrentRecipe() takes its snapshot for a save.
	gen::RecipeFile file;
	file.recipe = current.recipe;
	file.sounds = current.sounds;
	file.seed = current.seed;
	file.takes = current.takes;
	TextRecipeWriter writer;
	gen::writeRecipeFile(writer, file);
	return writer.text;
}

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

bool Engine::genres(std::vector<GenreListing>* out, std::string* error, int32_t laneRolls) {
	out->clear();
	CachedFolders folders;
	for (const gen::Genre* genre : gen::allGenres()) {
		if (genre == nullptr || gen::findGenre(genre->name) != genre) {
			continue; // a parent: it never plays
		}
		gen::firmware::CurrentRecipe& current = gen::firmware::currentRecipe;
		if (current.stagePalette(*genre) != Error::NONE) {
			*error = std::string("the card failed reading ") + genre->name + "'s palette override";
			return false;
		}
		const gen::Palette& palette = current.stagedPalette();
		GenreListing listing;
		listing.name = genre->name;
		listing.displayName = genre->oledName;
		// The lanes' rolls: the firmware's own fresh roll of every pick, over fixed entropies.
		std::map<std::string, uint32_t> laneCounts[gen::kNumLanes];
		gen::SoundPicks sounds;
		for (int32_t i = 0; i < laneRolls; ++i) {
			const uint32_t entropy = 0x9E3779B9u * static_cast<uint32_t>(i + 1);
			if (!gen::rollSounds(*genre, palette, sounds, entropy, folders)) {
				*error = std::string("the card failed rolling ") + genre->name + "'s sounds";
				return false;
			}
			for (int32_t lane = 0; lane < gen::kNumLanes; ++lane) {
				if (!sounds.lane[lane].empty()) {
					laneCounts[lane][sounds.lane[lane].c_str()]++;
				}
			}
		}
		for (size_t p = 0; p < genre->parts.size() && p < static_cast<size_t>(gen::kMaxParts); ++p) {
			const gen::PartSpec& spec = genre->parts[p];
			GenrePartListing part;
			part.index = static_cast<int32_t>(p);
			part.name = spec.name;
			part.role = roleName(spec.role);
			if (spec.lanes.empty()) {
				for (const gen::PaletteEntry& entry : palette.partEntries(spec)) {
					if (entry.path != nullptr && entry.weight > 0) {
						part.palette.push_back({entry.path, entry.weight});
					}
				}
			}
			for (const gen::LaneSpec& laneSpec : spec.lanes) {
				GenreLaneListing lane;
				lane.lane = static_cast<int32_t>(laneSpec.lane);
				lane.name = gen::laneName(laneSpec.lane);
				if (lane.lane >= 0 && lane.lane < gen::kNumLanes) {
					lane.palette = paletteFromCounts(laneCounts[lane.lane]);
				}
				part.lanes.push_back(std::move(lane));
			}
			listing.parts.push_back(std::move(part));
		}
		out->push_back(std::move(listing));
	}
	return true;
}

bool Engine::transportPlaying() const {
	return isBooted() && playbackHandler.isEitherClockActive();
}

bool Engine::contextMenuOpen() const {
	UI* ui = isBooted() ? getCurrentUI() : nullptr;
	return ui != nullptr && ui->getUIType() == UIType::CONTEXT_MENU;
}

} // namespace deluge::engine::core
