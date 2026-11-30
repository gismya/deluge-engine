// `deluge-engine probe` (E14, spec §3.7): the firmware booted on the card and run by its own scheduler with the DIN
// MIDI port carried over UDP (`--din-udp LISTEN:SEND`), so the firmware's deluge_probe.py --udp LISTEN:SEND runs its
// scripts against the Engine as it runs them against delugemu. The probe times its expects by the wall clock, so the
// virtual clock is held to --pace times wall time (default 1). tools/probe_run.py starts it.
#include "cli/piece_cmd.h"

#include "core/engine.h"
#include "platform/host_platform.h"

#include <chrono>
#include <cmath>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

namespace core = deluge::engine::core;
namespace plat = deluge::engine::platform;

namespace deluge::engine::cli {

namespace {

volatile std::sig_atomic_t gStop = 0;

void onSignal(int sig) {
	gStop = 1;
	std::signal(sig, SIG_DFL); // a second one ends the process
}

} // namespace

void printProbeUsage() {
	std::fprintf(stderr,
	             "  deluge-engine probe --card FOLDER --din-udp LISTEN:SEND [--pace F] [--seconds S]\n"
	             "                      [--card-image FILE] [--card-cache DIR] [--audio null]\n"
	             "      DIN MIDI over UDP for deluge_probe.py --udp LISTEN:SEND (spec 3.7); runs until SIGTERM/SIGINT\n"
	             "      or S virtual seconds. --pace defaults to 1 (the probe times its expects by the wall clock)\n");
}

int cmdProbe(int argc, char** argv) {
	std::string cardFolder;
	std::string cardImage;
	std::string cardCacheDir;
	std::string audioDevice = "null";
	int listenPort = 0;
	int sendPort = 0;
	double pace = 1.0;
	double seconds = 0.0;

	for (int i = 0; i < argc; ++i) {
		const std::string arg = argv[i];
		if (arg == "--help" || arg == "-h") {
			printProbeUsage();
			return 0;
		}
		if (i + 1 >= argc) {
			std::fprintf(stderr, "probe: %s requires a value\n", arg.c_str());
			return 2;
		}
		const char* v = argv[++i];
		char* end = nullptr;
		if (arg == "--card") {
			cardFolder = v;
		}
		else if (arg == "--card-image") {
			cardImage = v;
		}
		else if (arg == "--card-cache") {
			cardCacheDir = v;
		}
		else if (arg == "--audio") {
			audioDevice = v;
		}
		else if (arg == "--din-udp") {
			if (std::sscanf(v, "%d:%d", &listenPort, &sendPort) != 2 || listenPort <= 0 || listenPort > 65535
			    || sendPort <= 0 || sendPort > 65535) {
				std::fprintf(stderr, "probe: --din-udp takes LISTEN:SEND ports (got '%s')\n", v);
				return 2;
			}
		}
		else if (arg == "--pace") {
			pace = std::strtod(v, &end);
			if (end == v || *end != '\0' || !std::isfinite(pace) || pace < 0.0) {
				std::fprintf(stderr, "probe: --pace takes a factor >= 0 (0 runs free)\n");
				return 2;
			}
		}
		else if (arg == "--seconds") {
			seconds = std::strtod(v, &end);
			if (end == v || *end != '\0' || !std::isfinite(seconds) || seconds <= 0.0) {
				std::fprintf(stderr, "probe: --seconds takes virtual seconds > 0\n");
				return 2;
			}
		}
		else {
			std::fprintf(stderr, "probe: unknown option: %s\n", arg.c_str());
			return 2;
		}
	}
	if (audioDevice != "null") {
		std::fprintf(stderr, "probe: only --audio null (got '%s')\n", audioDevice.c_str());
		return 2;
	}
	if (listenPort == 0) {
		std::fprintf(stderr, "probe: --din-udp LISTEN:SEND is required\n");
		return 2;
	}
	const char* envImage = std::getenv("DELUGE_SD_IMAGE");
	if (cardFolder.empty() && cardImage.empty() && (envImage == nullptr || envImage[0] == '\0')) {
		std::fprintf(stderr, "probe: --card FOLDER (or --card-image / DELUGE_SD_IMAGE) is required\n");
		return 2;
	}

	core::Engine engine;
	core::Config cfg;
	cfg.cardFolder = cardFolder;
	cfg.cardImagePath = cardImage;
	cfg.cardCacheDir = cardCacheDir;
	cfg.pace = pace;
	std::string err;
	if (!engine.boot(cfg, &err)) {
		std::fprintf(stderr, "probe: %s\n", err.c_str());
		return 1;
	}
	if (!plat::openDinUdp(listenPort, sendPort, &err)) {
		std::fprintf(stderr, "probe: %s\n", err.c_str());
		return 1;
	}
	std::signal(SIGINT, onSignal);
	std::signal(SIGTERM, onSignal);
	const auto wallStart = std::chrono::steady_clock::now();
	const double bootedAt = engine.virtualSeconds();
	std::fprintf(stderr, "probe: booted at %.3f s virtual; DIN over UDP, probe listens on %d and sends to %d, pace %g\n",
	             bootedAt, listenPort, sendPort, pace);

	while (gStop == 0 && (seconds <= 0.0 || engine.virtualSeconds() - bootedAt < seconds)) {
		engine.render(nullptr, core::kSampleRate / 100);
	}
	const double wall = std::chrono::duration<double>(std::chrono::steady_clock::now() - wallStart).count();
	std::fprintf(stderr,
	             "probe: done (%s): %.2f s virtual in %.2f s wall; udp in %llu out %llu bytes; overruns %llu; "
	             "peak voices %d\n",
	             gStop != 0 ? "signal" : "--seconds", engine.virtualSeconds() - bootedAt, wall,
	             static_cast<unsigned long long>(plat::dinUdpBytesIn()),
	             static_cast<unsigned long long>(plat::dinUdpBytesOut()),
	             static_cast<unsigned long long>(engine.dmaOverruns()), engine.peakVoiceCount());
	plat::closeDinUdp();
	return 0;
}

} // namespace deluge::engine::cli
