// `deluge-engine send` (E48, E61, spec-v2 §7.4): send a file from a card folder to a Deluge over smSysex JSON MIDI
// SysEx: through CoreMIDI to `--port NAME` or the port found by name (spec-v2 §7.1), or with `--deluge-udp
// LISTEN:SEND` over UDP to the fake Deluge (tests and CI), which turns CoreMIDI off.
#include "cli/send_cmd.h"

#include "pump/deluge_midi.h"
#include "pump/midi_in.h"
#include "send/sender.h"
#include "send/udp_link.h"

#include <memory>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

namespace snd = deluge::engine::send;

namespace deluge::engine::cli {

bool delugeMidiForbidden() {
	const char* v = std::getenv(kNoDelugeMidiEnv);
	return v != nullptr && v[0] != '\0' && std::strcmp(v, "0") != 0;
}

void printSendUsage() {
	std::fprintf(stderr,
	             "  deluge-engine send --card FOLDER --path CARDPATH [--port NAME | --deluge-udp LISTEN:SEND]\n"
	             "                     [--on-clash replace|keep-both|fail]\n"
	             "      Send a file from FOLDER to the same path on a Deluge over smSysex (spec-v2 §7.4). Without\n"
	             "      --port, the MIDI port whose name has \"Deluge\" and ends in \"Port 1\" (or the only \"Deluge\"\n"
	             "      one). Default --on-clash is fail; it never applies to a sample. A preset's samples the Deluge\n"
	             "      lacks go first (spec-v2 §13.5); one there at another size stops the send before any write.\n"
	             "      --deluge-udp turns CoreMIDI off (tests/CI).\n"
	             "      With DELUGE_ENGINE_NO_DELUGE_MIDI=1 (tools/check.py, tests) only --deluge-udp is allowed.\n");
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
	if (hasPort && portName.empty()) {
		std::fprintf(stderr, "send: --port needs a name\n");
		return 2;
	}
	if (!hasUdp && delugeMidiForbidden()) {
		std::fprintf(stderr, "send: %s is set: no CoreMIDI route to a Deluge (tests use --deluge-udp LISTEN:SEND)\n",
		             kNoDelugeMidiEnv);
		return 2;
	}

	// The link opens only after the file has loaded (sendCardFileVia): a bad --card or --path fails without touching
	// CoreMIDI or the UDP port.
	std::string err;
	snd::LinkFactory openLink;
	if (hasUdp) {
		int listenPort = 0;
		int sendPort = 0;
		if (!snd::parseUdpSpec(udpSpec, &listenPort, &sendPort, &err)) {
			std::fprintf(stderr, "send: %s\n", err.c_str());
			return 2;
		}
		openLink = [&, listenPort, sendPort](std::string* e) -> std::unique_ptr<snd::SysexLink> {
			auto udp = std::make_unique<snd::UdpLink>();
			if (!udp->open(listenPort, sendPort, e)) {
				*e = "failed to open UDP link " + udpSpec + ": " + *e;
				return nullptr;
			}
			return udp;
		};
	}
	else {
		openLink = [&](std::string* e) -> std::unique_ptr<snd::SysexLink> {
			// Never a Deluge Engine's own virtual input, though its name has "Deluge" in it.
			std::string port;
			auto link = deluge::engine::pump::openDelugeMidiLink(
			    portName, {std::string(deluge::engine::pump::kVirtualInputName)}, &port, e);
			if (link) {
				std::fprintf(stderr, "send: through MIDI port '%s'\n", port.c_str());
			}
			return link;
		};
	}

	snd::SendOptions opts;
	opts.onClash = onClash;
	const snd::SendResult res = snd::sendCardFileVia(openLink, cardFolder, cardPath, opts);
	for (const std::string& present : res.present) {
		std::printf("on the Deluge already, not sent: %s\n", present.c_str());
	}
	// Every file sent is a sample but the preset, which comes last and only when the send is Ok.
	const size_t samplesSent = res.sent.size() - (res.status == snd::SendStatus::Ok && !res.sent.empty() ? 1 : 0);
	for (size_t i = 0; i < samplesSent; ++i) {
		std::printf("sent sample %s\n", res.sent[i].c_str());
	}
	if (res.status == snd::SendStatus::Ok) {
		std::printf("sent %s (%llu bytes)\n", res.delugePath.c_str(), static_cast<unsigned long long>(res.bytesSent));
		return 0;
	}
	std::fprintf(stderr, "send: %s\n", res.error.c_str());
	return 1;
}

} // namespace deluge::engine::cli
