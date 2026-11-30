// deluge-engine CLI entrypoint (spec §3.9, §7.1).
//
// Subcommands:
//   serve  --socket PATH [--audio null|default|NAME] [--capture WAV] [--card FOLDER] [--card-cache DIR] [--trace]
//   render --card FOLDER --preset PATH (--midi FILE.mid | --notes LIST) --out WAV [--audio null]
//   tone [--audio null|default|NAME] [--capture WAV] ...   a test tone through the audio output (E21)
//   outputs                                                the audio outputs, one per line (E21)
//   midi-inputs                                            the MIDI inputs, one per line (E9)
//   play   --card FOLDER --preset PATH [--audio ...] [--midi-in all|NAME | --midi-file FILE.mid | --notes LIST]
//                                                          real time (E8; --midi-in E9)
//   render --piece --card FOLDER --genre NAME --seed N [--pick ...] --out WAV   a Piece offline (E14)
//   probe  --card FOLDER --din-udp LISTEN:SEND [--pace F]   DIN MIDI over UDP for the firmware's probe (E14)
//   list   --card FOLDER [--card-cache DIR]   the Catalog and Genres as protocol frames (E15, spec §6.3)

#include "cli/audio_cmd.h"
#include "cli/piece_cmd.h"
#include "cli/play_cmd.h"
#include "cli/render_cmd.h"
#include "engine_version.h"
#include "server/handler.h"
#include "pump/audio_output.h"
#include "pump/mixer.h"
#include "pump/output_switch.h"
#include "server/pieces_handler.h"
#include "server/player_handler.h"
#include "server/server.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits.h>
#include <stdlib.h>
#include <string>
#include <unistd.h>

namespace {

std::string gSelfPath; // this executable, for serve's render workers and list helper

// argv[0] as an absolute path: as given when it holds a '/', else found on PATH.
std::string resolveSelf(const char* argv0) {
	std::string candidate = argv0 != nullptr ? argv0 : "";
	if (candidate.find('/') == std::string::npos) {
		const char* path = std::getenv("PATH");
		std::string dirs = path != nullptr ? path : "";
		size_t from = 0;
		while (from <= dirs.size()) {
			const size_t colon = dirs.find(':', from);
			const std::string dir = dirs.substr(from, colon == std::string::npos ? std::string::npos : colon - from);
			const std::string full = (dir.empty() ? "." : dir) + "/" + candidate;
			if (::access(full.c_str(), X_OK) == 0) {
				candidate = full;
				break;
			}
			if (colon == std::string::npos) {
				break;
			}
			from = colon + 1;
		}
	}
	char resolved[PATH_MAX];
	return ::realpath(candidate.c_str(), resolved) != nullptr ? std::string(resolved) : candidate;
}

void printUsage() {
	std::fprintf(stderr,
	             "usage:\n"
	             "  deluge-engine serve --socket PATH [--audio null|default|NAME] [--capture WAV] [--card FOLDER]\n"
	             "                      [--card-cache DIR] [--trace]\n"
	             "      --capture WAV: with --audio null, every frame the player plays goes to WAV (tests)\n"
	             "      test options: --test-worker-arg ARG (repeatable), --test-list-arg ARG (repeatable),\n"
	             "      --worker-stall-s S (default 60)\n");
	deluge::engine::cli::printListUsage();
	deluge::engine::cli::printRenderUsage();
	deluge::engine::cli::printPlayUsage();
	deluge::engine::cli::printProbeUsage();
	deluge::engine::cli::printAudioUsage();
}

int cmdServe(int argc, char** argv) {
	deluge::engine::server::ServerConfig config;
	config.engineVersion = DELUGE_ENGINE_VERSION;
	config.firmwareCommit = DELUGE_FIRMWARE_COMMIT;
	deluge::engine::server::PiecesConfig pieces;
	pieces.binary = gSelfPath;
	deluge::engine::pump::OutputOptions outputOptions;

	for (int i = 0; i < argc; ++i) {
		const char* arg = argv[i];
		if (std::strcmp(arg, "--socket") == 0) {
			if (i + 1 >= argc) {
				std::fprintf(stderr, "serve: --socket requires a path\n");
				return 2;
			}
			config.socketPath = argv[++i];
		}
		else if (std::strcmp(arg, "--audio") == 0) {
			if (i + 1 >= argc) {
				std::fprintf(stderr, "serve: --audio requires a value (null|default|NAME)\n");
				return 2;
			}
			config.audioDevice = argv[++i];
			if (config.audioDevice.empty()) {
				std::fprintf(stderr, "serve: --audio value must not be empty\n");
				return 2;
			}
		}
		else if (std::strcmp(arg, "--capture") == 0) {
			if (i + 1 >= argc || argv[i + 1][0] == '\0') {
				std::fprintf(stderr, "serve: --capture requires a WAV path\n");
				return 2;
			}
			outputOptions.capturePath = argv[++i];
		}
		else if (std::strcmp(arg, "--card") == 0) {
			if (i + 1 >= argc) {
				std::fprintf(stderr, "serve: --card requires a folder path\n");
				return 2;
			}
			config.cardFolder = argv[++i];
		}
		else if (std::strcmp(arg, "--card-cache") == 0 || std::strcmp(arg, "--test-worker-arg") == 0
		         || std::strcmp(arg, "--test-list-arg") == 0 || std::strcmp(arg, "--worker-stall-s") == 0) {
			if (i + 1 >= argc) {
				std::fprintf(stderr, "serve: %s requires a value\n", arg);
				return 2;
			}
			const char* v = argv[++i];
			if (std::strcmp(arg, "--card-cache") == 0) {
				pieces.cardCacheDir = v;
			}
			else if (std::strcmp(arg, "--test-worker-arg") == 0) {
				pieces.workerExtraArgs.emplace_back(v);
			}
			else if (std::strcmp(arg, "--test-list-arg") == 0) {
				pieces.listExtraArgs.emplace_back(v);
			}
			else {
				char* end = nullptr;
				const double seconds = std::strtod(v, &end);
				if (*end != '\0' || !(seconds > 0.0 && seconds <= 3600.0)) {
					std::fprintf(stderr, "serve: --worker-stall-s takes more than 0 and at most 3600 seconds\n");
					return 2;
				}
				pieces.stallTimeout = std::chrono::milliseconds(static_cast<long long>(seconds * 1000.0));
			}
		}
		else if (std::strcmp(arg, "--trace") == 0) {
			config.trace = true;
		}
		else if (std::strcmp(arg, "--help") == 0 || std::strcmp(arg, "-h") == 0) {
			printUsage();
			return 0;
		}
		else {
			std::fprintf(stderr, "serve: unknown option: %s\n", arg);
			return 2;
		}
	}

	if (config.socketPath.empty()) {
		std::fprintf(stderr, "serve: --socket PATH is required\n");
		return 2;
	}

	namespace pump = deluge::engine::pump;
	pump::AudioSpec spec;
	std::string err;
	if (!pump::parseAudioSpec(config.audioDevice, &spec, &err)) {
		std::fprintf(stderr, "serve: %s\n", err.c_str());
		return 2;
	}
	if (!outputOptions.capturePath.empty() && spec.kind != pump::AudioSpec::Kind::Null) {
		std::fprintf(stderr, "serve: --capture needs --audio null\n");
		return 2;
	}

	// The player (E16) plays into this mixer; E12 adds the live Engine's FIFO source to it.
	pump::Mixer mixer;
	outputOptions.onError = [](const std::string& e) { std::fprintf(stderr, "serve: audio output: %s\n", e.c_str()); };
	pump::OutputSwitch outputs(spec, [&](const pump::AudioSpec& s, std::string* e) {
		return pump::openOutput(s, mixer, outputOptions, e);
	});
	if (!outputs.start(&err)) {
		// Renders still work without sound; Play and Audition say why they can't.
		std::fprintf(stderr, "serve: audio output %s failed: %s\n", pump::describe(spec).c_str(), err.c_str());
	}
	else {
		std::fprintf(stderr, "serve: audio output: %s\n", outputs.description().c_str());
	}

	pieces.cardFolder = config.cardFolder;
	deluge::engine::server::PiecesHandler piecesHandler(std::move(pieces));
	deluge::engine::server::PlayerConfig player;
	player.cardFolder = [&piecesHandler] { return piecesHandler.cardFolder(); };
	player.listOutputs = [] { return pump::listOutputs(); };
	player.watchOutputs = [](std::function<void(const std::vector<pump::OutputDevice>&)> onChange) {
		return pump::watchOutputs(std::move(onChange));
	};
	deluge::engine::server::PlayerHandler handler(mixer, outputs, std::move(player), piecesHandler);
	return deluge::engine::server::runServer(config, handler);
}

int dispatch(int argc, char** argv) {
	if (argc < 2) {
		printUsage();
		return 2;
	}
	const char* cmd = argv[1];
	if (std::strcmp(cmd, "serve") == 0) {
		return cmdServe(argc - 2, argv + 2);
	}
	if (std::strcmp(cmd, "render") == 0) {
		return deluge::engine::cli::cmdRender(argc - 2, argv + 2);
	}
	if (std::strcmp(cmd, "play") == 0) {
		return deluge::engine::cli::cmdPlay(argc - 2, argv + 2);
	}
	if (std::strcmp(cmd, "list") == 0) {
		return deluge::engine::cli::cmdList(argc - 2, argv + 2);
	}
	if (std::strcmp(cmd, "probe") == 0) {
		return deluge::engine::cli::cmdProbe(argc - 2, argv + 2);
	}
	if (std::strcmp(cmd, "tone") == 0) {
		return deluge::engine::cli::cmdTone(argc - 2, argv + 2);
	}
	if (std::strcmp(cmd, "outputs") == 0) {
		return deluge::engine::cli::cmdOutputs(argc - 2, argv + 2);
	}
	if (std::strcmp(cmd, "midi-inputs") == 0) {
		return deluge::engine::cli::cmdMidiInputs(argc - 2, argv + 2);
	}
	if (std::strcmp(cmd, "--help") == 0 || std::strcmp(cmd, "-h") == 0) {
		printUsage();
		return 0;
	}
	std::fprintf(stderr, "unknown subcommand: %s\n", cmd);
	printUsage();
	return 2;
}

} // namespace

int main(int argc, char** argv) {
	gSelfPath = resolveSelf(argc > 0 ? argv[0] : nullptr);
	const int status = dispatch(argc, argv);
	// The Deluge firmware never exits, so its global destructors (e.g. FileReader::~FileReader) must not run.
	// dispatch() has already destroyed all local RAII resources (such as serve's socket file guard).
	std::fflush(nullptr);
	std::_Exit(status);
}
