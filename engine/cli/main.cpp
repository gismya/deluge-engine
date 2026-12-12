// deluge-engine CLI entrypoint (spec §3.9, §7.1).
//
// Subcommands:
//   serve  --socket PATH [--audio null|default|NAME] [--capture WAV] [--card FOLDER] [--card-cache DIR] [--trace]
//          [--midi-virtual-name NAME] [--no-midi] [--deluge-udp LISTEN:SEND]   SetCard boots the live firmware (E12);
//          SendToDeluge through CoreMIDI, or over UDP to a fake Deluge (E61)
//   render --card FOLDER --preset PATH (--midi FILE.mid | --notes LIST) --out WAV [--audio null]
//   tone [--audio null|default|NAME] [--capture WAV] ...   a test tone through the audio output (E21)
//   outputs                                                the audio outputs, one per line (E21)
//   midi-inputs                                            the MIDI inputs, one per line (E9)
//   play   --card FOLDER --preset PATH [--audio ...] [--midi-in all|NAME | --midi-file FILE.mid | --notes LIST]
//                                                          real time (E8; --midi-in E9)
//   render --piece --card FOLDER --genre NAME --seed N [--pick ...] --out WAV   a Piece offline (E14)
//   probe  --card FOLDER --din-udp LISTEN:SEND [--pace F]   DIN MIDI over UDP for the firmware's probe (E14)
//   list   --card FOLDER [--card-cache DIR]   the Catalog and Genres as protocol frames (E15, spec §6.3)
//   templates, get, set, save-as, roll --name, render --metrics   the agent verbs (E59, spec-v2 §14; agent_cmd.h)

#include "cli/agent_cmd.h"
#include "cli/audio_cmd.h"
#include "core/engine.h"
#include "cli/serve_live.h"
#include "cli/piece_cmd.h"
#include "cli/play_cmd.h"
#include "cli/render_cmd.h"
#include "cli/roll_cmd.h"
#include "cli/send_cmd.h"
#include "engine_version.h"
#include "server/handler.h"
#include "pump/audio_output.h"
#include "pump/deluge_midi.h"
#include "pump/midi_in.h"
#include "pump/mixer.h"
#include "pump/output_switch.h"
#include "server/live_handler.h"
#include "server/pieces_handler.h"
#include "server/player_handler.h"
#include "server/sample_handler.h"
#include "server/send_handler.h"
#include "server/server.h"
#include "send/udp_link.h"

#include <atomic>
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
	             "                      [--card-cache DIR] [--trace] [--midi-virtual-name NAME] [--no-midi]\n"
	             "                      [--deluge-udp LISTEN:SEND]\n"
	             "      --capture WAV: with --audio null, every frame the player plays goes to WAV (tests)\n"
	             "      SetCard boots the live firmware on the card; MIDI in: every input and the virtual input\n"
	             "      \"Deluge Engine\" (--midi-virtual-name), until SetDevices names some; --no-midi: none.\n"
	             "      A SetCard naming another card once the firmware runs ends serve with status 75 (restart).\n"
	             "      SendToDeluge: through CoreMIDI to the Deluge's port (none with --no-midi), or with\n"
	             "      --deluge-udp over UDP to a fake Deluge (tests), which turns CoreMIDI off for it.\n"
	             "      DELUGE_ENGINE_NO_DELUGE_MIDI=1 (tools/check.py, tests): no CoreMIDI route to a Deluge.\n"
	             "      test options: --test-worker-arg ARG (repeatable), --test-list-arg ARG (repeatable),\n"
	             "      --test-roll-arg ARG (repeatable: options for every roll worker),\n"
	             "      --worker-stall-s S (default 60), --fifo FRAMES (the live FIFO target, default 512),\n"
	             "      --test-freeze-note N, --test-stall-note N (a Note on with\n"
	             "      that number freezes the firmware with code TEST, or stalls the engine thread: HANG),\n"
	             "      --test-boot-gate FILE (the first boot waits until FILE exists, like a slow card build)\n");
	deluge::engine::cli::printListUsage();
	deluge::engine::cli::printRenderUsage();
	deluge::engine::cli::printRollUsage();
	deluge::engine::cli::printPlayUsage();
	deluge::engine::cli::printProbeUsage();
	deluge::engine::cli::printSendUsage();
	deluge::engine::cli::printAudioUsage();
	deluge::engine::cli::printAgentUsage();
}

int cmdServe(int argc, char** argv) {
	deluge::engine::server::ServerConfig config;
	config.engineVersion = DELUGE_ENGINE_VERSION;
	config.firmwareCommit = DELUGE_FIRMWARE_COMMIT;
	deluge::engine::server::PiecesConfig pieces;
	pieces.binary = gSelfPath;
	deluge::engine::pump::OutputOptions outputOptions;
	deluge::engine::cli::ServeLiveOptions liveOptions;
	std::string midiVirtualName(deluge::engine::pump::kVirtualInputName);
	bool midiIn = true;
	std::string delugeUdp;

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
		         || std::strcmp(arg, "--test-list-arg") == 0 || std::strcmp(arg, "--test-roll-arg") == 0
		         || std::strcmp(arg, "--worker-stall-s") == 0) {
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
			else if (std::strcmp(arg, "--test-roll-arg") == 0) {
				pieces.rollExtraArgs.emplace_back(v);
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
		else if (std::strcmp(arg, "--no-midi") == 0) {
			midiIn = false;
		}
		else if (std::strcmp(arg, "--deluge-udp") == 0) {
			if (i + 1 >= argc || argv[i + 1][0] == '\0') {
				std::fprintf(stderr, "serve: --deluge-udp requires LISTEN:SEND\n");
				return 2;
			}
			delugeUdp = argv[++i];
			int listen = 0;
			int send = 0;
			std::string udpErr;
			if (!deluge::engine::send::parseUdpSpec(delugeUdp, &listen, &send, &udpErr)) {
				std::fprintf(stderr, "serve: --deluge-udp: %s\n", udpErr.c_str());
				return 2;
			}
		}
		else if (std::strcmp(arg, "--midi-virtual-name") == 0) {
			if (i + 1 >= argc || argv[i + 1][0] == '\0') {
				std::fprintf(stderr, "serve: --midi-virtual-name requires a name\n");
				return 2;
			}
			midiVirtualName = argv[++i];
		}
		else if (std::strcmp(arg, "--fifo") == 0) {
			char* end = nullptr;
			const long n = i + 1 < argc ? std::strtol(argv[i + 1], &end, 10) : -1;
			if (i + 1 >= argc || *end != '\0' || n < 128 || n > 3072) {
				std::fprintf(stderr, "serve: --fifo takes 128-3072 frames\n");
				return 2;
			}
			++i;
			liveOptions.fifoTargetFrames = static_cast<size_t>(n);
		}
		else if (std::strcmp(arg, "--test-boot-gate") == 0) {
			if (i + 1 >= argc || argv[i + 1][0] == '\0') {
				std::fprintf(stderr, "serve: --test-boot-gate takes a file path\n");
				return 2;
			}
			liveOptions.testBootGate = argv[++i];
		}
		else if (std::strcmp(arg, "--test-freeze-note") == 0 || std::strcmp(arg, "--test-stall-note") == 0) {
			char* end = nullptr;
			const long n = i + 1 < argc ? std::strtol(argv[i + 1], &end, 10) : -1;
			if (i + 1 >= argc || *end != '\0' || n < 0 || n > 127) {
				std::fprintf(stderr, "serve: %s takes a note number 0-127\n", arg);
				return 2;
			}
			++i;
			(std::strcmp(arg, "--test-freeze-note") == 0 ? liveOptions.testFreezeNote : liveOptions.testStallNote) =
			    static_cast<int>(n);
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

	// The live firmware (E12) plays into the same mixer as the player; built before the handlers, gone after them.
	liveOptions.cardCacheDir = pieces.cardCacheDir;
	deluge::engine::cli::ServeLive live(mixer, liveOptions);

	pieces.cardFolder = config.cardFolder;
	deluge::engine::server::PiecesHandler piecesHandler(std::move(pieces));
	auto devices = std::make_shared<deluge::engine::server::DevicesReporter>();
	deluge::engine::server::PlayerConfig player;
	player.cardFolder = [&piecesHandler] { return piecesHandler.cardFolder(); };
	player.listOutputs = [] { return pump::listOutputs(); };
	player.watchOutputs = [](std::function<void(const std::vector<pump::OutputDevice>&)> onChange) {
		return pump::watchOutputs(std::move(onChange));
	};
	player.devices = devices;
	deluge::engine::server::PlayerHandler playerHandler(mixer, outputs, std::move(player), piecesHandler);

	deluge::engine::server::LiveConfig liveConfig;
	liveConfig.devices = devices;
	liveConfig.midiVirtualName = midiVirtualName;
	if (midiIn) {
		liveConfig.openMidi = [](pump::MidiSink& sink, const pump::MidiInputOptions& o, std::string* e) {
			return pump::openMidiInput(sink, o, e);
		};
		liveConfig.listMidi = [](std::string* e) { return pump::listMidiInputs(e); };
	}
	std::atomic<bool> restart{false};
	liveConfig.onRestart = [&restart] {
		restart = true; // the protocol or the live thread; read after runServer returns
		deluge::engine::server::requestServerStop();
	};
	// Area rolls (E50): the live Engine writes the Editor sound, the PiecesHandler runs the worker on it.
	liveConfig.roll = [&piecesHandler](const deluge::engine::proto::Roll& msg, const std::string& baseXml,
	                                   deluge::engine::server::MessageSender& sender) {
		piecesHandler.roll(msg, baseXml, sender);
	};
	// The sample browser's reads (E53): from the current card's folder, on a thread of their own; with a .syx bank's
	// names (E54), which the firmware's DX7Cartridge reads.
	deluge::engine::server::SampleHandler sampleHandler([&piecesHandler] { return piecesHandler.cardFolder(); },
	                                                    playerHandler, &deluge::engine::core::Engine::dx7BankNames);
	deluge::engine::server::LiveHandler liveHandler(live, std::move(liveConfig), sampleHandler);

	// Send to a Deluge (E61, spec-v2 §7.1): over UDP to a fake Deluge with --deluge-udp (CoreMIDI off for it), else
	// through CoreMIDI unless --no-midi.
	deluge::engine::server::SendConfig sendConfig;
	sendConfig.devices = devices;
	sendConfig.cardFolder = [&piecesHandler] { return piecesHandler.cardFolder(); };
	if (!delugeUdp.empty()) {
		const std::string udpPort = "udp " + delugeUdp; // its one port, as Devices lists it
		sendConfig.listPorts = [udpPort] { return std::vector<std::string>{udpPort}; };
		sendConfig.openLink = [udpPort, delugeUdp](const std::string& wanted, std::string* port,
		                                           std::string* e) -> std::unique_ptr<deluge::engine::send::SysexLink> {
			if (!wanted.empty() && wanted != udpPort) {
				*e = "no MIDI port named '" + wanted + "' is there now";
				return nullptr;
			}
			int listen = 0;
			int send = 0;
			deluge::engine::send::parseUdpSpec(delugeUdp, &listen, &send, e);
			auto link = std::make_unique<deluge::engine::send::UdpLink>();
			if (!link->open(listen, send, e)) {
				*e = "UDP link " + delugeUdp + ": " + *e;
				return nullptr;
			}
			*port = udpPort;
			return link;
		};
		std::fprintf(stderr, "serve: Send to Deluge: over UDP %s (CoreMIDI off for it)\n", delugeUdp.c_str());
	}
	else if (midiIn && deluge::engine::cli::delugeMidiForbidden()) {
		std::fprintf(stderr, "serve: Send to Deluge: off (%s is set; tests use --deluge-udp)\n",
		             deluge::engine::cli::kNoDelugeMidiEnv);
	}
	else if (midiIn) {
		// Never this Engine's own virtual input, nor another Engine's under the default name.
		const std::vector<std::string> own = {midiVirtualName, std::string(pump::kVirtualInputName)};
		sendConfig.listPorts = [own] { return pump::delugePortCandidates(pump::listMidiDestinations(), own); };
		sendConfig.watchPorts = [](std::function<void()> onChange) {
			return pump::watchMidiDestinations(std::move(onChange));
		};
		sendConfig.openLink = [own](const std::string& wanted, std::string* port, std::string* e) {
			return pump::openDelugeMidiLink(wanted, own, port, e);
		};
	}
	deluge::engine::server::SendHandler handler(std::move(sendConfig), liveHandler);
	const int status = deluge::engine::server::runServer(config, handler);
	const std::string summary = live.summary();
	if (!summary.empty()) {
		std::fprintf(stderr, "serve: live: %s backend_late_wakes=%llu\n", summary.c_str(),
		             static_cast<unsigned long long>(outputs.lateWakes()));
	}
	// EX_TEMPFAIL: the GUI restarts the Engine (spec §7.7) and sends the card again to the new one.
	return status == 0 && restart.load() ? 75 : status;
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
	if (std::strcmp(cmd, "roll") == 0) {
		return deluge::engine::cli::cmdRoll(argc - 2, argv + 2);
	}
	if (std::strcmp(cmd, "templates") == 0) {
		return deluge::engine::cli::cmdTemplates(argc - 2, argv + 2);
	}
	if (std::strcmp(cmd, "get") == 0) {
		return deluge::engine::cli::cmdGet(argc - 2, argv + 2);
	}
	if (std::strcmp(cmd, "set") == 0) {
		return deluge::engine::cli::cmdSet(argc - 2, argv + 2);
	}
	if (std::strcmp(cmd, "save-as") == 0) {
		return deluge::engine::cli::cmdSaveAs(argc - 2, argv + 2);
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
	if (std::strcmp(cmd, "send") == 0) {
		return deluge::engine::cli::cmdSend(argc - 2, argv + 2);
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
