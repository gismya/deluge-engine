// `deluge-engine render --piece` (E14, spec §6.2): a Piece from a genre, a Seed and Sound picks to a WAV, with its
// result (the Recipe as played, Sections, peaks, warnings, peak voices) as JSON beside it.
#include "cli/piece_cmd.h"

#include "core/engine.h"
#include "core/piece_render.h"
#include "core/wav.h"

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

namespace core = deluge::engine::core;

namespace deluge::engine::cli {

namespace {

constexpr const char* kPieceEntryText =
#include "piece_entry.inc"
    ;

bool parseDouble(const char* s, double* out) {
	if (s == nullptr || *s == '\0') {
		return false;
	}
	char* end = nullptr;
	errno = 0;
	const double v = std::strtod(s, &end);
	if (errno != 0 || end == s || *end != '\0' || !std::isfinite(v)) {
		return false;
	}
	*out = v;
	return true;
}

bool parseUint32(const char* s, uint32_t* out) {
	if (s == nullptr || *s < '0' || *s > '9') {
		return false;
	}
	char* end = nullptr;
	errno = 0;
	const unsigned long long v = std::strtoull(s, &end, 10);
	if (errno != 0 || *end != '\0' || v > 0xFFFFFFFFull) {
		return false;
	}
	*out = static_cast<uint32_t>(v);
	return true;
}

// part:P=PATH or lane:L=PATH
bool parsePick(const std::string& text, core::PiecePick* out) {
	const size_t colon = text.find(':');
	const size_t eq = text.find('=');
	if (colon == std::string::npos || eq == std::string::npos || eq < colon + 2 || eq + 1 >= text.size()) {
		return false;
	}
	const std::string kind = text.substr(0, colon);
	if (kind != "part" && kind != "lane") {
		return false;
	}
	uint32_t index = 0;
	if (!parseUint32(text.substr(colon + 1, eq - colon - 1).c_str(), &index) || index > 63) {
		return false;
	}
	out->lane = kind == "lane";
	out->index = static_cast<int32_t>(index);
	out->path = text.substr(eq + 1);
	return true;
}

std::string resultPathFor(const std::string& wav) {
	const size_t slash = wav.find_last_of('/');
	const size_t dot = wav.find_last_of('.');
	if (dot != std::string::npos && (slash == std::string::npos || dot > slash)) {
		return wav.substr(0, dot) + ".json";
	}
	return wav + ".json";
}

bool writeText(const std::string& path, const std::string& text, std::string* err) {
	const std::string part = path + ".part";
	FILE* f = std::fopen(part.c_str(), "wb");
	if (f == nullptr) {
		*err = "cannot write " + part + ": " + std::strerror(errno);
		return false;
	}
	const bool ok = std::fwrite(text.data(), 1, text.size(), f) == text.size();
	if (std::fclose(f) != 0 || !ok || std::rename(part.c_str(), path.c_str()) != 0) {
		*err = "cannot write " + path + ": " + std::strerror(errno);
		std::remove(part.c_str());
		return false;
	}
	return true;
}

} // namespace

void printPieceUsage() {
	std::fprintf(stderr,
	             "  deluge-engine render --piece --card FOLDER --genre NAME --seed N [--entropy N]\n"
	             "                       [--pick part:P=PATH]... [--pick lane:L=PATH]... [--length S] --out WAV\n"
	             "                       [--result JSON] [--card-image FILE] [--card-cache DIR] [--audio null]\n"
	             "      a Piece (spec 6.2): S seconds (default 60, at most 1200) from gen_start; the result goes to\n"
	             "      JSON (default: WAV's name with .json). --events prints the test events. Test options:\n"
	             "      --test-no-recipe, --test-freeze-at S\n");
}

int cmdRenderPiece(int argc, char** argv) {
	core::PieceRequest request;
	request.entryText = kPieceEntryText;
	std::string cardFolder;
	std::string cardImage;
	std::string cardCacheDir;
	std::string outPath;
	std::string resultPath;
	std::string audioDevice = "null";
	bool haveGenre = false;
	bool haveSeed = false;
	double freezeAt = -1.0;
	bool printEvents = false;

	for (int i = 0; i < argc; ++i) {
		const std::string arg = argv[i];
		auto value = [&]() -> const char* {
			if (i + 1 >= argc) {
				std::fprintf(stderr, "render: %s requires a value\n", arg.c_str());
				return nullptr;
			}
			return argv[++i];
		};
		const char* v = nullptr;
		if (arg == "--piece") {
			continue;
		}
		if (arg == "--events") {
			printEvents = true;
			continue;
		}
		if (arg == "--test-no-recipe") {
			request.skipRecipeLines = true;
			continue;
		}
		if (arg == "--help" || arg == "-h") {
			printPieceUsage();
			return 0;
		}
		if (arg != "--card" && arg != "--card-image" && arg != "--card-cache" && arg != "--genre" && arg != "--seed"
		    && arg != "--entropy" && arg != "--pick" && arg != "--length" && arg != "--out" && arg != "--result"
		    && arg != "--audio" && arg != "--test-freeze-at") {
			std::fprintf(stderr, "render: unknown option for --piece: %s\n", arg.c_str());
			return 2;
		}
		if ((v = value()) == nullptr) {
			return 2;
		}
		if (arg == "--card") {
			cardFolder = v;
		}
		else if (arg == "--card-image") {
			cardImage = v;
		}
		else if (arg == "--card-cache") {
			cardCacheDir = v;
		}
		else if (arg == "--genre") {
			request.genre = v;
			haveGenre = !request.genre.empty();
		}
		else if (arg == "--seed") {
			if (!parseUint32(v, &request.seed)) {
				std::fprintf(stderr, "render: --seed takes 0 to 4294967295\n");
				return 2;
			}
			haveSeed = true;
		}
		else if (arg == "--entropy") {
			uint32_t entropy = 0;
			if (!parseUint32(v, &entropy)) {
				std::fprintf(stderr, "render: --entropy takes 0 to 4294967295\n");
				return 2;
			}
			request.entropy = entropy;
		}
		else if (arg == "--pick") {
			core::PiecePick pick;
			if (!parsePick(v, &pick)) {
				std::fprintf(stderr, "render: --pick takes part:P=PATH or lane:L=PATH (got '%s')\n", v);
				return 2;
			}
			request.picks.push_back(pick);
		}
		else if (arg == "--length") {
			if (!parseDouble(v, &request.seconds) || request.seconds <= 0.0
			    || request.seconds > core::kMaxPieceSeconds) {
				std::fprintf(stderr, "render: --length takes more than 0 and at most 1200 seconds\n");
				return 2;
			}
		}
		else if (arg == "--out") {
			outPath = v;
		}
		else if (arg == "--result") {
			resultPath = v;
		}
		else if (arg == "--audio") {
			audioDevice = v;
		}
		else if (arg == "--test-freeze-at") {
			if (!parseDouble(v, &freezeAt) || freezeAt < 0.0) {
				std::fprintf(stderr, "render: --test-freeze-at takes virtual seconds\n");
				return 2;
			}
		}
	}

	if (audioDevice != "null") {
		std::fprintf(stderr, "render: offline rendering only supports --audio null (got '%s')\n", audioDevice.c_str());
		return 2;
	}
	if (!haveGenre || !haveSeed || outPath.empty()) {
		std::fprintf(stderr, "render: --piece needs --genre NAME, --seed N and --out WAV\n");
		return 2;
	}
	const char* envImage = std::getenv("DELUGE_SD_IMAGE");
	if (cardFolder.empty() && cardImage.empty() && (envImage == nullptr || envImage[0] == '\0')) {
		std::fprintf(stderr, "render: --card FOLDER (or --card-image / DELUGE_SD_IMAGE) is required\n");
		return 2;
	}
	if (resultPath.empty()) {
		resultPath = resultPathFor(outPath);
	}

	const auto wallStart = std::chrono::steady_clock::now();
	core::Engine engine;
	core::Config cfg;
	cfg.cardFolder = cardFolder;
	cfg.cardImagePath = cardImage;
	cfg.cardCacheDir = cardCacheDir;
	std::string bootErr;
	if (!engine.boot(cfg, &bootErr)) {
		std::fprintf(stderr, "render: %s\n", bootErr.c_str());
		return 1;
	}
	const std::vector<std::string> genres = engine.genreNames();
	if (std::find(genres.begin(), genres.end(), request.genre) == genres.end()) {
		std::string list;
		for (const std::string& g : genres) {
			list += (list.empty() ? "" : ", ") + g;
		}
		std::fprintf(stderr, "render: unknown genre '%s' (have %s)\n", request.genre.c_str(), list.c_str());
		return 2;
	}

	// The WAV goes to <out>.part and is renamed once the render is done (spec §6.4).
	const std::string wavPart = outPath + ".part";
	core::WavWriter24 wav;
	std::string err;
	if (!wav.open(wavPart, core::kSampleRate, &err)) {
		std::fprintf(stderr, "render: %s\n", err.c_str());
		return 1;
	}
	core::PieceCallbacks callbacks;
	callbacks.onAudio = [&](const int32_t* audio, size_t frames) { return wav.append(audio, frames, &err); };
	callbacks.onLog = [](std::string_view line) {
		std::fprintf(stderr, "render: %.*s\n", static_cast<int>(line.size()), line.data());
	};
	if (printEvents) {
		callbacks.onEvent = [](double t, std::string_view event) {
			std::fprintf(stderr, "event %.3f %.*s\n", t, static_cast<int>(event.size()), event.data());
		};
	}
	if (freezeAt >= 0.0) {
		callbacks.onTick = [freezeAt](double virtualSeconds) {
			if (virtualSeconds >= freezeAt) {
				core::Engine::freeze("TEST");
			}
		};
	}

	const core::PieceResult result = core::renderPiece(engine, request, callbacks);
	if (!result.ok) {
		std::fprintf(stderr, "render: %s%s%s\n", result.error.c_str(), err.empty() ? "" : ": ", err.c_str());
		wav.finish(nullptr);
		std::remove(wavPart.c_str());
		return 1;
	}
	if (!wav.finish(&err) || std::rename(wavPart.c_str(), outPath.c_str()) != 0) {
		std::fprintf(stderr, "render: %s\n", err.empty() ? std::strerror(errno) : err.c_str());
		std::remove(wavPart.c_str());
		return 1;
	}
	if (!writeText(resultPath, core::pieceResultJson(request, result), &err)) {
		std::fprintf(stderr, "render: %s\n", err.c_str());
		return 1;
	}
	const double wall = std::chrono::duration<double>(std::chrono::steady_clock::now() - wallStart).count();
	std::fprintf(stderr,
	             "wrote %s: %llu frames (24-bit), %s %s seed %u, %zu sections, %zu warnings, peak_voices %d, "
	             "overruns %llu, %.2f s wall; result %s\n",
	             outPath.c_str(), static_cast<unsigned long long>(result.frames), result.recipe.genre.c_str(),
	             result.recipe.scaleName.c_str(), result.recipe.seed, result.sections.size(), result.warnings.size(),
	             result.peakVoices, static_cast<unsigned long long>(result.dmaOverruns), wall, resultPath.c_str());
	return 0;
}

} // namespace deluge::engine::cli
