// `deluge-engine send` (E48, spec-v2 §7.4): send a file from a card folder to a Deluge over smSysex JSON MIDI SysEx.
// In E48 only `--deluge-udp LISTEN:SEND` is wired (for tests and CI against the fake Deluge); E61 adds `--port NAME`
// and the CoreMIDI link.
#include "cli/send_cmd.h"

#include "send/sender.h"
#include "send/udp_link.h"

#include <cstdio>
#include <cstring>
#include <string>

namespace snd = deluge::engine::send;

namespace deluge::engine::cli {

void printSendUsage() {
	std::fprintf(stderr,
	             "  deluge-engine send --card FOLDER --path CARDPATH [--port NAME | --deluge-udp LISTEN:SEND]\n"
	             "                     [--on-clash replace|keep-both|fail]\n"
	             "      Send a file from FOLDER to the same path on a Deluge over smSysex (spec-v2 §7.4).\n"
	             "      Default --on-clash is fail. --deluge-udp turns CoreMIDI off (tests/CI).\n");
}

int cmdSend(int argc, char** argv) {
	std::string cardFolder;
	std::string cardPath;
	std::string portName;
	std::string udpSpec;
	bool hasPort = false;
	bool hasUdp = false;
	snd::ClashPolicy onClash = snd::ClashPolicy::Fail;

	for (int i = 0; i < argc; ++i) {
		const std::string arg = argv[i];
		if (arg == "--help" || arg == "-h") {
			printSendUsage();
			return 0;
		}
		if (arg != "--card" && arg != "--path" && arg != "--port" && arg != "--deluge-udp" && arg != "--on-clash") {
			std::fprintf(stderr, "send: unknown option: %s\n", arg.c_str());
			return 2;
		}
		if (i + 1 >= argc) {
			std::fprintf(stderr, "send: %s requires a value\n", arg.c_str());
			return 2;
		}
		const char* v = argv[++i];
		if (arg == "--card") {
			cardFolder = v;
		}
		else if (arg == "--path") {
			cardPath = v;
		}
		else if (arg == "--port") {
			hasPort = true;
			portName = v;
		}
		else if (arg == "--deluge-udp") {
			hasUdp = true;
			udpSpec = v;
		}
		else if (arg == "--on-clash") {
			if (std::strcmp(v, "replace") == 0) {
				onClash = snd::ClashPolicy::Replace;
			}
			else if (std::strcmp(v, "keep-both") == 0) {
				onClash = snd::ClashPolicy::KeepBoth;
			}
			else if (std::strcmp(v, "fail") == 0) {
				onClash = snd::ClashPolicy::Fail;
			}
			else {
				std::fprintf(stderr, "send: --on-clash must be replace, keep-both, or fail (got '%s')\n", v);
				return 2;
			}
		}
	}

	if (cardFolder.empty()) {
		std::fprintf(stderr, "send: --card FOLDER is required\n");
		return 2;
	}
	if (cardPath.empty()) {
		std::fprintf(stderr, "send: --path CARDPATH is required\n");
		return 2;
	}
	if (hasPort && hasUdp) {
		std::fprintf(stderr, "send: --port and --deluge-udp are mutually exclusive\n");
		return 2;
	}
	if (!hasUdp) {
		(void)portName;
		std::fprintf(stderr, "send: CoreMIDI port is not implemented yet (use --deluge-udp LISTEN:SEND)\n");
		return 2;
	}

	int listenPort = 0;
	int sendPort = 0;
	std::string err;
	if (!snd::parseUdpSpec(udpSpec, &listenPort, &sendPort, &err)) {
		std::fprintf(stderr, "send: %s\n", err.c_str());
		return 2;
	}

	snd::UdpLink link;
	if (!link.open(listenPort, sendPort, &err)) {
		std::fprintf(stderr, "send: failed to open UDP link %s: %s\n", udpSpec.c_str(), err.c_str());
		return 1;
	}

	snd::SendOptions opts;
	opts.onClash = onClash;
	const snd::SendResult res = snd::sendCardFile(link, cardFolder, cardPath, opts);
	if (res.status == snd::SendStatus::Ok) {
		std::printf("sent %s (%llu bytes)\n", res.delugePath.c_str(), static_cast<unsigned long long>(res.bytesSent));
		return 0;
	}
	std::fprintf(stderr, "send: %s\n", res.error.c_str());
	return 1;
}

} // namespace deluge::engine::cli
