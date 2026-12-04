// `deluge-engine play` (E8, spec §3.8, §3.9): boots the Engine on the pump's engine thread, loads a preset, and plays
// it in real time through `--audio`. `--midi-in all|NAME` (E9) connects CoreMIDI inputs and the virtual input
// "Deluge Engine": the CoreMIDI callback pushes their bytes onto the pump's MIDI queue. `--midi-file`/`--notes` feed
// timed MIDI bytes through the same queue: each event is pushed when the backend has taken its frame, so it reaches
// the firmware as live input does, with the same latency. A feeder thread pushes them, woken by every pull of the
// mixer (the audio clock), not by a timer.
#include "cli/play_cmd.h"
#include "cli/setup_cli.h"

#include "core/engine.h"
#include "core/midi_input.h"
#include "pump/audio_output.h"
#include "pump/live_engine.h"
#include "pump/midi_in.h"
#include "pump/pump.h"

#include <atomic>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <optional>
#include <semaphore>
#include <string>
#include <thread>

namespace core = deluge::engine::core;
namespace pump = deluge::engine::pump;

namespace deluge::engine::cli {

namespace {

std::atomic<bool> gInterrupted{false};

// The first SIGINT/SIGTERM asks play to stop; the handler then puts the default back, so a second one ends the process
// even if stopping hangs.
void onSignal(int sig) {
	gInterrupted = true;
	std::signal(sig, SIG_DFL);
}

bool parseNonNegative(const char* s, double* out) {
	if (s == nullptr || *s == '\0') {
		return false;
	}
	char* end = nullptr;
	errno = 0;
	const double v = std::strtod(s, &end);
	if (errno != 0 || end == s || *end != '\0' || !std::isfinite(v) || v < 0.0) {
		return false;
	}
	*out = v;
	return true;
}

bool parseFrames(const char* s, size_t* out) {
	double v = 0.0;
	if (!parseNonNegative(s, &v) || v < 1.0 || v > 1 << 20 || v != std::floor(v)) {
		return false;
	}
	*out = static_cast<size_t>(v);
	return true;
}

std::string inputNames(const std::vector<pump::MidiInputDevice>& inputs) {
	std::string out;
	for (const pump::MidiInputDevice& d : inputs) {
		out += (out.empty() ? "'" : ", '") + d.name + "'";
	}
	return out.empty() ? "none" : out;
}

uint64_t secondsToFrames(double s) {
	return static_cast<uint64_t>(std::llround(s * static_cast<double>(core::kSampleRate)));
}

} // namespace

void printPlayUsage() {
	std::fprintf(stderr,
	             "  deluge-engine play --card FOLDER (--preset PATH | --setup \"1=SYNTHS/A.XML,10=KITS/B.XML\")\n"
	             "                     [--audio null|default|NAME] [--capture WAV]\n"
	             "                     [--midi-in all|NAME ... | --midi-file FILE.mid | --notes LIST] [--lead-in S]\n"
	             "                     [--tail S] [--seconds S] [--card-image FILE] [--card-cache DIR] [--fifo FRAMES]\n"
	             "                     [--period FRAMES] [--midi-virtual-name NAME] [--test-stall-at S]\n"
	             "                     [--test-log-midi] [--fx-song PATH]\n"
	             "      real time; without --midi-file, --notes or --seconds it plays until interrupted.\n"
	             "      --midi-in: every MIDI input (all) or the named ones (repeat it; names from `midi-inputs`),\n"
	             "      plus a virtual input other apps send to, \"Deluge Engine\" (or --midi-virtual-name).\n"
	             "      --capture and --period: the null backend's file and buffer size. --test-stall-at: the\n"
	             "      watchdog's test, stalls the engine thread S seconds in (expect a HANG freeze, exit 70).\n"
	             "      --test-log-midi: prints the backend frame each --midi-file/--notes event went in at.\n"
	             "      --fx-song PATH: play under the card song PATH's Song FX and tempo (spec 5, the FX song).\n");
}

int cmdPlay(int argc, char** argv) {
	std::string cardFolder;
	std::string cardImage;
	std::string cardCacheDir;
	std::string presetPath;
	std::string setupSpec;
	std::string fxSong;
	std::string midiPath;
	std::string notesSpec;
	std::string audioArg = "null";
	std::optional<pump::MidiInputSelection> midiIn;
	std::string midiVirtualName(pump::kVirtualInputName);
	std::string capturePath;
	double leadInSec = 0.5;
	double tailSec = 1.0;
	double seconds = -1.0;
	double stallAt = -1.0;
	bool logMidi = false;
	size_t fifoTarget = 512;
	size_t periodFrames = 256;

	for (int i = 0; i < argc; ++i) {
		const char* arg = argv[i];
		auto value = [&](const char* name) -> const char* {
			if (i + 1 >= argc) {
				std::fprintf(stderr, "play: %s needs a value\n", name);
				return nullptr;
			}
			return argv[++i];
		};
		auto text = [&](const char* name, std::string* out) {
			const char* v = value(name);
			if (v != nullptr) {
				*out = v;
			}
			return v != nullptr;
		};
		auto number = [&](const char* name, double* out) {
			const char* v = value(name);
			if (v == nullptr || !parseNonNegative(v, out)) {
				if (v != nullptr) {
					std::fprintf(stderr, "play: %s must be a number >= 0 (got '%s')\n", name, v);
				}
				return false;
			}
			return true;
		};
		auto frames = [&](const char* name, size_t* out) {
			const char* v = value(name);
			if (v == nullptr || !parseFrames(v, out)) {
				if (v != nullptr) {
					std::fprintf(stderr, "play: %s must be a whole number of frames >= 1 (got '%s')\n", name, v);
				}
				return false;
			}
			return true;
		};
		bool ok = true;
		if (std::strcmp(arg, "--card") == 0) {
			ok = text(arg, &cardFolder);
		}
		else if (std::strcmp(arg, "--card-image") == 0) {
			ok = text(arg, &cardImage);
		}
		else if (std::strcmp(arg, "--card-cache") == 0) {
			ok = text(arg, &cardCacheDir);
		}
		else if (std::strcmp(arg, "--preset") == 0) {
			ok = text(arg, &presetPath);
		}
		else if (std::strcmp(arg, "--setup") == 0) {
			ok = text(arg, &setupSpec);
		}
		else if (std::strcmp(arg, "--fx-song") == 0) {
			ok = text(arg, &fxSong);
		}
		else if (std::strcmp(arg, "--midi-file") == 0) {
			ok = text(arg, &midiPath);
		}
		else if (std::strcmp(arg, "--notes") == 0) {
			ok = text(arg, &notesSpec);
		}
		else if (std::strcmp(arg, "--midi-in") == 0) {
			const char* v = value(arg);
			std::string midiErr;
			ok = v != nullptr && pump::parseMidiInSpec(v, &midiIn, &midiErr);
			if (v != nullptr && !ok) {
				std::fprintf(stderr, "play: %s\n", midiErr.c_str());
			}
		}
		else if (std::strcmp(arg, "--midi-virtual-name") == 0) {
			ok = text(arg, &midiVirtualName);
		}
		else if (std::strcmp(arg, "--audio") == 0) {
			ok = text(arg, &audioArg);
		}
		else if (std::strcmp(arg, "--capture") == 0) {
			ok = text(arg, &capturePath);
		}
		else if (std::strcmp(arg, "--lead-in") == 0) {
			ok = number(arg, &leadInSec);
		}
		else if (std::strcmp(arg, "--tail") == 0) {
			ok = number(arg, &tailSec);
		}
		else if (std::strcmp(arg, "--seconds") == 0) {
			ok = number(arg, &seconds);
		}
		else if (std::strcmp(arg, "--test-stall-at") == 0) {
			ok = number(arg, &stallAt);
		}
		else if (std::strcmp(arg, "--test-log-midi") == 0) {
			logMidi = true;
		}
		else if (std::strcmp(arg, "--fifo") == 0) {
			ok = frames(arg, &fifoTarget);
		}
		else if (std::strcmp(arg, "--period") == 0) {
			ok = frames(arg, &periodFrames);
		}
		else if (std::strcmp(arg, "--help") == 0 || std::strcmp(arg, "-h") == 0) {
			printPlayUsage();
			return 0;
		}
		else {
			std::fprintf(stderr, "play: unknown option: %s\n", arg);
			return 2;
		}
		if (!ok) {
			return 2;
		}
	}

	pump::AudioSpec spec;
	std::string err;
	if (!pump::parseAudioSpec(audioArg, &spec, &err)) {
		std::fprintf(stderr, "play: %s\n", err.c_str());
		return 2;
	}
	if (presetPath.empty() == setupSpec.empty()) {
		std::fprintf(stderr, "play: give one of --preset PATH or --setup SPEC\n");
		return 2;
	}
	std::vector<core::SetupBinding> setupBindings;
	if (!setupSpec.empty() && !core::parseSetupSpec(setupSpec, &setupBindings, &err)) {
		std::fprintf(stderr, "play: --setup: %s\n", err.c_str());
		return 2;
	}
	if (!midiPath.empty() && !notesSpec.empty()) {
		std::fprintf(stderr, "play: give --midi-file or --notes, not both\n");
		return 2;
	}
	// The pump's MIDI queue has one producer: the CoreMIDI callback, or the file feeder.
	if (midiIn.has_value() && (!midiPath.empty() || !notesSpec.empty())) {
		std::fprintf(stderr, "play: give --midi-in or --midi-file/--notes, not both\n");
		return 2;
	}
	const char* envImage = std::getenv("DELUGE_SD_IMAGE");
	if (cardFolder.empty() && cardImage.empty() && (envImage == nullptr || envImage[0] == '\0')) {
		std::fprintf(stderr, "play: --card FOLDER (or --card-image / DELUGE_SD_IMAGE) is required\n");
		return 2;
	}

	core::MidiSequence seq;
	const bool haveMidi = !midiPath.empty() || !notesSpec.empty();
	if (haveMidi) {
		const bool parsed = !midiPath.empty() ? core::parseMidiFile(midiPath, &seq, &err)
		                                      : core::parseNotesList(notesSpec, &seq, &err);
		if (!parsed) {
			std::fprintf(stderr, "play: %s\n", err.c_str());
			return 2;
		}
	}
	// 0 = until interrupted.
	const uint64_t totalFrames = seconds >= 0.0 ? secondsToFrames(seconds)
	                             : haveMidi     ? secondsToFrames(leadInSec + seq.durationSeconds + tailSec)
	                                            : 0;

	// Released by every pull of the mixer; the MIDI feeder waits on it. Declared before the mixer, which keeps a
	// pointer to it.
	std::counting_semaphore<> pulledSignal{0};
	pump::Mixer mixer;
	mixer.setPullSignal(&pulledSignal);
	pump::OutputOptions outOptions;
	outOptions.capturePath = capturePath;
	outOptions.periodFrames = periodFrames;
	std::atomic<bool> outputFailed{false};
	outOptions.onError = [&outputFailed](const std::string& msg) {
		std::fprintf(stderr, "play: %s\n", msg.c_str());
		outputFailed = true;
	};
	// Before the boot, so a wrong NAME fails at once.
	std::unique_ptr<pump::AudioOutput> output = pump::openOutput(spec, mixer, outOptions, &err);
	if (!output) {
		std::fprintf(stderr, "play: %s\n", err.c_str());
		return 1;
	}
	if (midiIn.has_value()) {
		const std::vector<pump::MidiInputDevice> inputs = pump::listMidiInputs(&err);
		if (!err.empty()) {
			std::fprintf(stderr, "play: MIDI input: %s\n", err.c_str());
			return 1;
		}
		const pump::SelectionMatch match = pump::matchSelection(*midiIn, inputs);
		if (!match.missing.empty()) {
			std::fprintf(stderr, "play: no MIDI input named %s; the inputs are: %s\n",
			             describe(pump::MidiInputSelection{false, match.missing}).c_str(),
			             inputNames(inputs).c_str());
			return 1;
		}
	}

	core::Engine engine;
	pump::LiveEngine live(engine, [&](core::Engine& e, std::string* bootErr) {
		core::Config cfg;
		cfg.cardFolder = cardFolder;
		cfg.cardImagePath = cardImage;
		cfg.cardCacheDir = cardCacheDir;
		cfg.callbacks.onError = [](std::string_view msg) {
			std::fprintf(stderr, "play error: %.*s\n", static_cast<int>(msg.size()), msg.data());
		};
		if (!e.boot(cfg, bootErr)) {
			return false;
		}
		if (!setupBindings.empty()) {
			// A binding that fails is reported; the others play.
			const core::SetupResult made = e.setSetup(setupBindings, fxSong);
			printSetupResult(made, "setup");
			if (!made.ok) {
				*bootErr = made.error;
			}
			return made.ok;
		}
		const core::PresetLoadResult loaded = e.loadPreset(presetPath);
		if (!loaded.ok) {
			*bootErr = loaded.error;
			return false;
		}
		// The FX song (E36): one that doesn't read is reported, and the preset plays under the blank song's defaults.
		if (!fxSong.empty()) {
			printFxSongResult(e.setFxSong(fxSong), "play");
		}
		return true;
	});
	pump::PumpOptions options;
	options.fifoTargetFrames = fifoTarget;
	options.onHang = [] { pump::LiveEngine::reportHang(); };
	pump::Pump pump(live, mixer, options);

	if (!pump.start(&err)) {
		std::fprintf(stderr, "play: %s\n", err.c_str());
		return 1;
	}
	// Bytes that arrive before the output starts wait in the pump's queue; the engine thread drains it as it plays.
	pump::PumpMidiSink midiSink(pump);
	std::unique_ptr<pump::MidiInput> midiInput;
	if (midiIn.has_value()) {
		pump::MidiInputOptions midiOptions;
		midiOptions.virtualName = midiVirtualName;
		midiOptions.onInputsChanged = [](const std::vector<pump::MidiInputDevice>& list) {
			std::fprintf(stderr, "play: MIDI inputs changed: %s\n", inputNames(list).c_str());
		};
		midiInput = pump::openMidiInput(midiSink, midiOptions, &err);
		if (!midiInput) {
			std::fprintf(stderr, "play: MIDI input: %s\n", err.c_str());
			pump.stop();
			return 1;
		}
		const std::vector<std::string> missing = midiInput->select(*midiIn);
		if (!missing.empty()) { // went between the check above and now; connected if it comes back
			std::fprintf(stderr, "play: MIDI input %s has gone\n",
			             describe(pump::MidiInputSelection{false, missing}).c_str());
		}
		// The MIDI test waits for this line before it sends.
		std::fprintf(stderr, "play: MIDI in: virtual input '%s' ready; %s; connected: %s\n",
		             midiInput->virtualName().c_str(), describe(*midiIn).c_str(),
		             inputNames(midiInput->connected()).c_str());
		std::fflush(stderr);
	}
	if (!output->start(&err)) {
		std::fprintf(stderr, "play: %s\n", err.c_str());
		midiInput.reset();
		pump.stop();
		return 1;
	}
	const auto playStart = std::chrono::steady_clock::now();
	const uint64_t waitAtStart = pump.waitNanoseconds();
	std::signal(SIGINT, onSignal);
	std::signal(SIGTERM, onSignal);
	std::fprintf(stderr, "play: %s on %s, FIFO target %zu frames%s\n",
	             setupSpec.empty() ? presetPath.c_str() : setupSpec.c_str(),
	             output->description().c_str(), fifoTarget, totalFrames == 0 ? ", until interrupted" : "");

	// Feed the MIDI by the backend's clock: an event at T s goes in when the backend has taken (lead-in + T) s. The
	// feeder wakes on every pull, not on a timer: on a loaded Mac (GitHub's runner) this thread's 1 ms sleep woke
	// up to ~300 ms late, so notes went in late and bunched (E25).
	const uint64_t leadInFrames = secondsToFrames(leadInSec);
	std::atomic<bool> feedDone{false};
	std::thread feeder;
	if (!seq.events.empty()) {
		feeder = std::thread([&] {
			size_t next = 0;
			bool reportedFirstNote = false;
			while (next < seq.events.size()) {
				pulledSignal.acquire();
				if (feedDone.load()) {
					return;
				}
				const uint64_t pulled = mixer.framesPulled();
				while (next < seq.events.size() &&
				       pulled >= leadInFrames + secondsToFrames(seq.events[next].timeSeconds)) {
					const std::vector<uint8_t>& bytes = seq.events[next].bytes;
					pump.pushMidi(bytes.data(), bytes.size());
					if (!reportedFirstNote && bytes.size() == 3 && (bytes[0] & 0xF0) == 0x90 && bytes[2] != 0) {
						// The latency test reads this: the backend frame the note went in at.
						std::fprintf(stderr, "play: first note-on pushed at backend frame %llu\n",
						             static_cast<unsigned long long>(pulled));
						reportedFirstNote = true;
					}
					if (logMidi) {
						std::string hex;
						for (uint8_t b : bytes) {
							char byte[4];
							std::snprintf(byte, sizeof byte, " %02X", b);
							hex += hex.empty() ? byte + 1 : byte;
						}
						std::fprintf(stderr, "play: pushed %s at backend frame %llu (due %llu)\n", hex.c_str(),
						             static_cast<unsigned long long>(pulled),
						             static_cast<unsigned long long>(
						                 leadInFrames + secondsToFrames(seq.events[next].timeSeconds)));
					}
					++next;
				}
			}
		});
	}
	const uint64_t stallFrame = stallAt >= 0.0 ? secondsToFrames(stallAt) : UINT64_MAX;
	bool stalled = false;
	uint64_t reportedMidiIn = 0;
	while (!gInterrupted.load() && !outputFailed.load()) {
		if (midiInput && midiInput->bytesReceived() != reportedMidiIn) {
			// The MIDI test waits for this line: CoreMIDI has no delivery receipt for the sender.
			reportedMidiIn = midiInput->bytesReceived();
			std::fprintf(stderr, "play: MIDI in: %llu bytes received\n", static_cast<unsigned long long>(reportedMidiIn));
			std::fflush(stderr);
		}
		const uint64_t pulled = mixer.framesPulled();
		if (totalFrames != 0 && pulled >= totalFrames) {
			break;
		}
		if (!stalled && pulled >= stallFrame) {
			stalled = true;
			std::fprintf(stderr, "play: stalling the engine thread (test) at backend frame %llu\n",
			             static_cast<unsigned long long>(pulled));
			std::fflush(stderr);
			pump.post([] {
				for (;;) {
					std::this_thread::sleep_for(std::chrono::seconds(1));
				}
			});
		}
		std::this_thread::sleep_for(std::chrono::milliseconds(1));
	}

	const double playWall = std::chrono::duration<double>(std::chrono::steady_clock::now() - playStart).count();
	const double waited = static_cast<double>(pump.waitNanoseconds() - waitAtStart) * 1e-9;
	output->stop();
	mixer.setPullSignal(nullptr);
	if (feeder.joinable()) {
		feedDone.store(true);
		pulledSignal.release();
		feeder.join();
	}
	// Before the pump: when it returns, the CoreMIDI callback no longer pushes.
	const uint64_t midiReceived = midiInput ? midiInput->bytesReceived() : 0;
	const uint64_t midiInDropped = midiInput ? midiInput->bytesDropped() : 0;
	midiInput.reset();
	pump.stop();
	// How busy the engine thread was while playing (1.0: it never waited, so it couldn't keep up), its longest wait for
	// room in the FIFO (a pull wakes it; much longer than the backend's period means the OS woke it late), and how
	// often the null backend's timer woke a period late (it then starts its schedule again).
	std::fprintf(stderr, "play: engine_load=%.2f max_wait_ms=%.1f backend_late_wakes=%llu realtime=%d\n",
	             playWall > 0 ? 1.0 - waited / playWall : 0.0, static_cast<double>(pump.maxWaitNanoseconds()) * 1e-6,
	             static_cast<unsigned long long>(output->lateWakes()), pump.realtime() ? 1 : 0);
	std::fprintf(stderr,
	             "play: done frames=%llu produced=%llu underruns=%llu underrun_frames=%llu midi_dropped=%llu "
	             "dma_overruns=%llu peak_voices=%d\n",
	             static_cast<unsigned long long>(mixer.framesPulled()),
	             static_cast<unsigned long long>(pump.framesProduced()),
	             static_cast<unsigned long long>(pump.underruns()),
	             static_cast<unsigned long long>(pump.underrunFrames()),
	             static_cast<unsigned long long>(pump.midiBytesDropped()),
	             static_cast<unsigned long long>(engine.dmaOverruns()), engine.peakVoiceCount());
	if (midiIn.has_value()) {
		std::fprintf(stderr, "play: midi_in received=%llu dropped=%llu\n", static_cast<unsigned long long>(midiReceived),
		             static_cast<unsigned long long>(midiInDropped));
	}
	return outputFailed.load() ? 1 : 0;
}

} // namespace deluge::engine::cli
