// `deluge-engine render --piece` (E14, spec §6.2): a Piece from a genre, a Seed and Sound picks to a WAV, with its
// result (the Recipe as played, Sections, peaks, warnings, peak voices) as JSON beside it.
#include "cli/piece_cmd.h"

#include "core/engine.h"
#include "core/piece_render.h"
#include "core/wav.h"
#include "server/framing.h"
#include "server/render_messages.h"

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <mutex>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>

namespace core = deluge::engine::core;
namespace server = deluge::engine::server;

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
	const uint32_t limit = static_cast<uint32_t>(kind == "lane" ? core::kPieceLanes : core::kPieceParts);
	if (!parseUint32(text.substr(colon + 1, eq - colon - 1).c_str(), &index) || index >= limit) {
		return false;
	}
	out->lane = kind == "lane";
	out->index = static_cast<int32_t>(index);
	out->path = text.substr(eq + 1);
	return true;
}

bool parseInt32(const char* s, int32_t lo, int32_t hi, int32_t* out) {
	if (s == nullptr || *s == '\0') {
		return false;
	}
	char* end = nullptr;
	errno = 0;
	const long long v = std::strtoll(s, &end, 10);
	if (errno != 0 || *end != '\0' || v < lo || v > hi) {
		return false;
	}
	*out = static_cast<int32_t>(v);
	return true;
}

// E,D,C,M: four OLED points, 0 to 50.
bool parseMacros(const std::string& text, core::PieceRequest* request) {
	size_t from = 0;
	for (int32_t m = 0; m < core::kNumMacros; ++m) {
		const size_t comma = text.find(',', from);
		if ((m < core::kNumMacros - 1) != (comma != std::string::npos)) {
			return false;
		}
		int32_t v = 0;
		if (!parseInt32(text.substr(from, comma - from).c_str(), 0, core::kPieceMacroPoints, &v)) {
			return false;
		}
		request->macros[m] = v;
		from = comma + 1;
	}
	return true;
}

// The files a render in progress owns, removed on every way out but success, a freeze too (it exits from inside the
// firmware, so no destructor runs).
struct PartFiles {
	std::string paths[2];
	void removeAll() const {
		for (const std::string& p : paths) {
			if (!p.empty()) {
				::unlink(p.c_str());
			}
		}
	}
};
PartFiles gPartFiles;

// Worker mode (`--frames ID`, spec §6.4): the progress and the result as protocol frames on stdout. The firmware's
// own prints would corrupt them, so fd 1 goes to stderr and the frames to a private copy of the old stdout.
class FrameOut {
public:
	bool open(const std::string& id) {
		id_ = id;
		// serve gone (SIGKILLed) closes the pipe: a write then fails with EPIPE, which send() handles, rather than
		// SIGPIPE killing the worker with its .part file left behind.
		std::signal(SIGPIPE, SIG_IGN);
		fd_ = claimStdoutForFrames();
		return fd_ >= 0;
	}
	bool active() const { return fd_ >= 0; }
	void send(const deluge::engine::proto::FromEngine& msg) {
		if (fd_ < 0) {
			return;
		}
		std::lock_guard<std::mutex> lock(mutex_);
		if (!server::writeProtoFrame(fd_, msg)) {
			// Nobody reads the frames: serve is gone, and so is whoever wanted this render. Leave no file behind
			// (the finished WAV too, when its RenderDone can't be delivered) and stop.
			gPartFiles.removeAll();
			if (msg.has_render_done()) {
				::unlink(msg.render_done().wav_path().c_str());
			}
			std::fprintf(stderr, "render: serve is gone (a frame write failed): stopping\n");
			std::_Exit(1);
		}
	}
	// Every 0.1 s of wall time at most, and always when `force`.
	void progress(double done, double total, bool force = false) {
		const auto now = std::chrono::steady_clock::now();
		if (!force && now - last_ < std::chrono::milliseconds(100)) {
			return;
		}
		last_ = now;
		send(server::renderProgressMessage(id_, done, total));
	}
	void failed(const std::string& error, const std::string& freezeCode = "") {
		send(server::renderFailedMessage(id_, error, freezeCode));
	}
	const std::string& id() const { return id_; }

private:
	std::string id_;
	int fd_ = -1;
	std::mutex mutex_;
	std::chrono::steady_clock::time_point last_{};
};

FrameOut gFrames;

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

int claimStdoutForFrames() {
	const int fd = ::dup(STDOUT_FILENO);
	if (fd < 0 || ::dup2(STDERR_FILENO, STDOUT_FILENO) < 0) {
		return -1;
	}
	::fcntl(fd, F_SETFD, FD_CLOEXEC);
	return fd;
}

void printPieceUsage() {
	std::fprintf(stderr,
	             "  deluge-engine render --piece --card FOLDER --genre NAME --seed N [--entropy N]\n"
	             "                       [--pick part:P=PATH]... [--pick lane:L=PATH]... [--length S] --out WAV\n"
	             "                       [--macros E,D,C,M] [--tempo BPM] [--key K] [--scale S] [--swing W]\n"
	             "                       [--result JSON] [--card-image FILE] [--card-cache DIR] [--audio null]\n"
	             "                       [--frames ID] [--recipe-file XML]\n"
	             "      a Piece (spec 6.2): S seconds (default 60, at most 1200) from gen_start; the result goes to\n"
	             "      JSON (default: WAV's name with .json). --frames ID makes it a render worker (spec 6.4):\n"
	             "      RenderProgress and RenderDone or RenderFailed as protocol frames on stdout, and no JSON\n"
	             "      unless --result asks. --events prints the test events. --recipe-file writes the Current Recipe\n"
	             "      as it played, as a Recipe file (Piece Parity's check 1). Test options: --test-no-recipe,\n"
	             "      --test-freeze-at S, --test-stall-at S (the worker stops making progress),\n"
	             "      --test-stall-before-done (it stalls with the WAV in place, before RenderDone)\n");
}

int cmdRenderPiece(int argc, char** argv) {
	core::PieceRequest request;
	request.entryText = kPieceEntryText;
	std::string cardFolder;
	std::string cardImage;
	std::string cardCacheDir;
	std::string outPath;
	std::string resultPath;
	std::string recipeFilePath;
	std::string audioDevice = "null";
	std::string frameId;
	bool frames = false;
	bool haveGenre = false;
	bool haveSeed = false;
	double freezeAt = -1.0;
	double stallAt = -1.0;
	bool stallBeforeDone = false;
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
		if (arg == "--test-stall-before-done") {
			stallBeforeDone = true;
			continue;
		}
		if (arg == "--help" || arg == "-h") {
			printPieceUsage();
			return 0;
		}
		static const char* const kValued[] = {"--card",   "--card-image", "--card-cache", "--genre",  "--seed",
		                                      "--entropy", "--pick",      "--length",     "--out",    "--result",
		                                      "--audio",  "--test-freeze-at", "--test-stall-at", "--frames",
		                                      "--macros", "--tempo",      "--key",        "--scale",  "--swing",
		                                      "--recipe-file"};
		if (std::find(std::begin(kValued), std::end(kValued), arg) == std::end(kValued)) {
			std::fprintf(stderr, "render: unknown option for --piece: %s\n", arg.c_str());
			return 2;
		}
		if ((v = value()) == nullptr) {
			return 2;
		}
		int32_t n = 0;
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
				std::fprintf(stderr,
				             "render: --pick takes part:P=PATH (P 0 to 6) or lane:L=PATH (L 0 to 14) (got '%s')\n", v);
				return 2;
			}
			request.picks.push_back(pick);
		}
		else if (arg == "--macros") {
			if (!parseMacros(v, &request)) {
				std::fprintf(stderr, "render: --macros takes four values of 0 to 50: Energy,Density,Complexity,Motion\n");
				return 2;
			}
		}
		else if (arg == "--tempo") {
			double bpm = 0.0;
			const double hundredths = parseDouble(v, &bpm) ? std::round(bpm * 100.0) : -1.0;
			if (hundredths < core::kPieceMinTempo || hundredths > core::kPieceMaxTempo) {
				std::fprintf(stderr, "render: --tempo takes 10 to 999 BPM\n");
				return 2;
			}
			request.tempoHundredths = static_cast<int32_t>(hundredths);
		}
		else if (arg == "--key") {
			if (!parseInt32(v, 0, 11, &n)) {
				std::fprintf(stderr, "render: --key takes a pitch class, 0 (C) to 11\n");
				return 2;
			}
			request.key = n;
		}
		else if (arg == "--scale") {
			if (!parseInt32(v, 0, core::kPieceScales - 1, &n)) {
				std::fprintf(stderr, "render: --scale takes the firmware's Scale, 0 to 11\n");
				return 2;
			}
			request.scale = n;
		}
		else if (arg == "--swing") {
			if (!parseInt32(v, -core::kPieceMaxSwing, core::kPieceMaxSwing, &n)) {
				std::fprintf(stderr, "render: --swing takes -49 to 49\n");
				return 2;
			}
			request.swing = n;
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
		else if (arg == "--recipe-file") {
			recipeFilePath = v;
		}
		else if (arg == "--audio") {
			audioDevice = v;
		}
		else if (arg == "--frames") {
			frameId = v;
			frames = true;
		}
		else if (arg == "--test-freeze-at" || arg == "--test-stall-at") {
			double at = -1.0;
			if (!parseDouble(v, &at) || at < 0.0) {
				std::fprintf(stderr, "render: %s takes virtual seconds\n", arg.c_str());
				return 2;
			}
			(arg == "--test-freeze-at" ? freezeAt : stallAt) = at;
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
	if (resultPath.empty() && !frames) {
		resultPath = resultPathFor(outPath);
	}
	if (frames && !gFrames.open(frameId)) {
		std::fprintf(stderr, "render: cannot set up the frame output: %s\n", std::strerror(errno));
		return 1;
	}
	// A failure before the render reports itself as RenderFailed too.
	auto failWith = [&](int status, const std::string& error) {
		std::fprintf(stderr, "render: %s\n", error.c_str());
		gPartFiles.removeAll();
		gFrames.failed(error);
		return status;
	};

	const auto wallStart = std::chrono::steady_clock::now();
	core::Engine engine;
	core::Config cfg;
	cfg.cardFolder = cardFolder;
	cfg.cardImagePath = cardImage;
	cfg.cardCacheDir = cardCacheDir;
	// A freeze (spec §3.5) exits 70 from inside the firmware: the .part files go, and a worker reports the code.
	auto onFreeze = [](std::string_view code, std::string_view loaded, std::string_view) {
		gPartFiles.removeAll();
		gFrames.failed("firmware freeze " + std::string(code) + " (loaded: " + std::string(loaded) + ")",
		               std::string(code));
	};
	cfg.callbacks.onFreeze = onFreeze;
	if (frames) {
		// A card image build can take a while: each file it copies counts as progress, so serve doesn't take it for
		// a hang.
		cfg.onCardProgress = [&](uint32_t, uint32_t) { gFrames.progress(0.0, request.seconds); };
		gFrames.progress(0.0, request.seconds, true);
	}
	std::string bootErr;
	if (!engine.boot(cfg, &bootErr)) {
		return failWith(1, bootErr);
	}
	const std::vector<std::string> genres = engine.genreNames();
	if (std::find(genres.begin(), genres.end(), request.genre) == genres.end()) {
		std::string list;
		for (const std::string& g : genres) {
			list += (list.empty() ? "" : ", ") + g;
		}
		return failWith(2, "unknown genre '" + request.genre + "' (have " + list + ")");
	}

	// The WAV goes to <out>.part and is renamed once the render is done (spec §6.4).
	const std::string wavPart = outPath + ".part";
	gPartFiles.paths[0] = wavPart;
	core::WavWriter24 wav;
	std::string err;
	if (!wav.open(wavPart, core::kSampleRate, &err)) {
		return failWith(1, err);
	}
	core::PieceCallbacks callbacks;
	uint64_t written = 0;
	callbacks.onAudio = [&](const int32_t* audio, size_t n) {
		written += n;
		gFrames.progress(static_cast<double>(written) / core::kSampleRate, request.seconds);
		return wav.append(audio, n, &err);
	};
	callbacks.onLog = [](std::string_view line) {
		std::fprintf(stderr, "render: %.*s\n", static_cast<int>(line.size()), line.data());
	};
	callbacks.onFreeze = onFreeze;
	if (printEvents) {
		callbacks.onEvent = [](double t, std::string_view event) {
			std::fprintf(stderr, "event %.3f %.*s\n", t, static_cast<int>(event.size()), event.data());
		};
	}
	if (freezeAt >= 0.0 || stallAt >= 0.0 || frames) {
		// A worker shows it is alive during the entry too, before any audio (serve stops a silent one as a hang).
		callbacks.onTick = [freezeAt, stallAt, &written, &request](double virtualSeconds) {
			gFrames.progress(static_cast<double>(written) / core::kSampleRate, request.seconds);
			if (freezeAt >= 0.0 && virtualSeconds >= freezeAt) {
				core::Engine::freeze("TEST");
			}
			if (stallAt >= 0.0 && virtualSeconds >= stallAt) {
				std::fprintf(stderr, "render: --test-stall-at: stalling at %.3f s virtual\n", virtualSeconds);
				for (;;) {
					std::this_thread::sleep_for(std::chrono::seconds(1));
				}
			}
		};
	}

	const core::PieceResult result = core::renderPiece(engine, request, callbacks);
	if (!result.ok) {
		wav.finish(nullptr);
		return failWith(1, result.error + (err.empty() ? "" : ": " + err));
	}
	if (!wav.finish(&err) || std::rename(wavPart.c_str(), outPath.c_str()) != 0) {
		return failWith(1, err.empty() ? std::string(std::strerror(errno)) : err);
	}
	gPartFiles.paths[0].clear();
	if (!resultPath.empty()) {
		gPartFiles.paths[1] = resultPath + ".part";
		if (!writeText(resultPath, core::pieceResultJson(request, result), &err)) {
			return failWith(1, err);
		}
		gPartFiles.paths[1].clear();
	}
	if (!recipeFilePath.empty()) {
		if (result.recipeFile.empty()) {
			return failWith(1, "no Current Recipe to write to " + recipeFilePath);
		}
		gPartFiles.paths[1] = recipeFilePath + ".part";
		if (!writeText(recipeFilePath, result.recipeFile, &err)) {
			return failWith(1, err);
		}
		gPartFiles.paths[1].clear();
	}
	if (frames) {
		gFrames.progress(static_cast<double>(result.frames) / core::kSampleRate, request.seconds, true);
		if (stallBeforeDone) {
			std::fprintf(stderr, "render: --test-stall-before-done: %s is in place; stalling\n", outPath.c_str());
			for (;;) {
				std::this_thread::sleep_for(std::chrono::seconds(1));
			}
		}
		gFrames.send(server::renderDoneMessage(frameId, outPath, request, result));
	}
	if (!result.notesError.empty()) {
		std::fprintf(stderr, "render: no notes: %s\n", result.notesError.c_str());
	}
	const double wall = std::chrono::duration<double>(std::chrono::steady_clock::now() - wallStart).count();
	std::fprintf(stderr,
	             "wrote %s: %llu frames (24-bit), %s %s seed %u, %zu sections, %zu warnings, peak_voices %d, "
	             "overruns %llu, %.2f s wall%s%s\n",
	             outPath.c_str(), static_cast<unsigned long long>(result.frames), result.recipe.genre.c_str(),
	             result.recipe.scaleName.c_str(), result.recipe.seed, result.sections.size(), result.warnings.size(),
	             result.peakVoices, static_cast<unsigned long long>(result.dmaOverruns), wall,
	             resultPath.empty() ? "" : "; result ", resultPath.c_str());
	return 0;
}

} // namespace deluge::engine::cli
