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
	             "                       [--pick part:P=PATH]... [--pick lane:L=PATH]... [--pick-xml part:P=XML]...\n"
	             "                       [--length S] --out WAV\n"
	             "                       [--macros E,D,C,M] [--tempo BPM] [--key K] [--scale S] [--swing W]\n"
	             "                       [--result JSON] [--card-image FILE] [--card-cache DIR] [--audio null]\n"
	             "                       [--frames ID] [--recipe-file XML]\n"
	             "      a Piece (spec 6.2): S seconds (default 60, at most 1200) from gen_start; the result goes to\n"
	             "      JSON (default: WAV's name with .json). --frames ID makes it a render worker (spec 6.4):\n"
	             "      RenderProgress and RenderDone or RenderFailed as protocol frames on stdout, and no JSON\n"
	             "      unless --result asks. --pick-xml gives Part P a preset's XML itself (spec-v2 9), written into the\n"
	             "      overlay at SYNTHS/_EDITOR/PART_P.XML, never the card folder. --events prints the test events.\n"
	             "      --recipe-file writes the Current Recipe as it played, as a Recipe file (Piece Parity's check 1).\n"
	             "      Test options: --test-no-recipe,\n"
	             "      --test-freeze-at S, --test-stall-at S (the worker stops making progress),\n"
	             "      --test-stall-before-done (it stalls with the WAV in place, before RenderDone)\n");
}

int cmdRenderPiece(int argc, char** argv) {
	for (int i = 0; i < argc; ++i) {
		if (std::strcmp(argv[i], "--help") == 0 || std::strcmp(argv[i], "-h") == 0) {
			printPieceUsage();
			return 0;
		}
	}
	// The Piece and the worker's flags are the shared codec's (E34: serve writes them with workerArgs); this command's
	// own flags come back in `rest`.
	static const std::vector<std::string> kOwnValued = {"--card-image", "--result", "--recipe-file",
	                                                    "--test-freeze-at", "--test-stall-at"};
	server::PieceArgs pieceArgs;
	std::vector<std::string> rest;
	std::string parseError;
	if (!server::parsePieceArgs(std::vector<std::string>(argv, argv + argc), kOwnValued, &pieceArgs, &rest,
	                            &parseError)) {
		std::fprintf(stderr, "render: %s\n", parseError.c_str());
		return 2;
	}
	core::PieceRequest& request = pieceArgs.request;
	request.entryText = kPieceEntryText;
	const std::string& cardFolder = pieceArgs.cardFolder;
	const std::string& cardCacheDir = pieceArgs.cardCacheDir;
	const std::string& outPath = pieceArgs.outPath;
	const std::string& frameId = pieceArgs.frameId;
	const bool frames = pieceArgs.frames;
	std::string cardImage;
	std::string resultPath;
	std::string recipeFilePath;
	double freezeAt = -1.0;
	double stallAt = -1.0;
	bool stallBeforeDone = false;
	bool printEvents = false;

	for (size_t i = 0; i < rest.size(); ++i) {
		const std::string& arg = rest[i];
		if (arg == "--events") {
			printEvents = true;
		}
		else if (arg == "--test-no-recipe") {
			request.skipRecipeLines = true;
		}
		else if (arg == "--test-stall-before-done") {
			stallBeforeDone = true;
		}
		else if (std::find(kOwnValued.begin(), kOwnValued.end(), arg) == kOwnValued.end()) {
			std::fprintf(stderr, "render: unknown option for --piece: %s\n", arg.c_str());
			return 2;
		}
		else {
			const std::string& v = rest[++i]; // parsePieceArgs keeps each with its value
			if (arg == "--card-image") {
				cardImage = v;
			}
			else if (arg == "--result") {
				resultPath = v;
			}
			else if (arg == "--recipe-file") {
				recipeFilePath = v;
			}
			else {
				double at = -1.0;
				if (!parseDouble(v.c_str(), &at) || at < 0.0) {
					std::fprintf(stderr, "render: %s takes virtual seconds\n", arg.c_str());
					return 2;
				}
				(arg == "--test-freeze-at" ? freezeAt : stallAt) = at;
			}
		}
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
