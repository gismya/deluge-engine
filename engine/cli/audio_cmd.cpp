#include "cli/audio_cmd.h"

#include "pump/audio_output.h"
#include "pump/frame_fifo.h"
#include "pump/midi_in.h"

#include <atomic>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <numbers>
#include <string>
#include <thread>

namespace deluge::engine::cli {

namespace {

using namespace deluge::engine::pump;

constexpr double kFullScale24 = (1 << 23) - 1;

// Frame n of the tone: round(A * sin) left and round(A * cos) right in 24-bit units, as the 24-bit word of an int32
// sample. tests/pump/test_pump.py checks a capture against this formula frame by frame.
class Tone {
public:
	Tone(double freq, double amplitude) : freq_(freq), amplitude_(amplitude * kFullScale24) {}
	void frames(int32_t* out, size_t count) {
		for (size_t i = 0; i < count; ++i, ++n_) {
			const double phase = 2.0 * std::numbers::pi * freq_ * static_cast<double>(n_) / kSampleRate;
			out[i * 2 + 0] = static_cast<int32_t>(std::lround(amplitude_ * std::sin(phase))) * 256;
			out[i * 2 + 1] = static_cast<int32_t>(std::lround(amplitude_ * std::cos(phase))) * 256;
		}
	}

private:
	double freq_;
	double amplitude_;
	uint64_t n_ = 0;
};

class ToneSource : public Source {
public:
	explicit ToneSource(Tone tone) : tone_(tone) {}
	void render(int32_t* out, size_t frames) override { tone_.frames(out, frames); }

private:
	Tone tone_;
};

bool parsePositive(const char* s, double* out) {
	errno = 0;
	char* end = nullptr;
	const double v = std::strtod(s, &end);
	if (errno != 0 || end == s || *end != '\0' || !std::isfinite(v) || v <= 0.0) {
		return false;
	}
	*out = v;
	return true;
}

} // namespace

void printAudioUsage() {
	std::fprintf(stderr,
	             "  deluge-engine tone [--audio null|default|NAME] [--capture WAV] [--seconds S] [--freq HZ]\n"
	             "                     [--amplitude A] [--via-fifo]\n"
	             "  deluge-engine outputs\n"
	             "  deluge-engine midi-inputs      the MIDI inputs, NAME<TAB>UNIQUE_ID (names for --midi-in)\n");
}

int cmdTone(int argc, char** argv) {
	std::string audioArg = "null";
	std::string capturePath;
	double seconds = 2.0;
	double freq = 440.0;
	double amplitude = 0.25;
	bool viaFifo = false;
	for (int i = 0; i < argc; ++i) {
		const char* arg = argv[i];
		auto value = [&](const char* name) -> const char* {
			if (i + 1 >= argc) {
				std::fprintf(stderr, "tone: %s needs a value\n", name);
				return nullptr;
			}
			return argv[++i];
		};
		auto number = [&](const char* name, double* out) {
			const char* v = value(name);
			if (v == nullptr || !parsePositive(v, out)) {
				if (v != nullptr) {
					std::fprintf(stderr, "tone: %s must be a positive number (got '%s')\n", name, v);
				}
				return false;
			}
			return true;
		};
		if (std::strcmp(arg, "--audio") == 0) {
			const char* v = value("--audio");
			if (v == nullptr) {
				return 2;
			}
			audioArg = v;
		}
		else if (std::strcmp(arg, "--capture") == 0) {
			const char* v = value("--capture");
			if (v == nullptr) {
				return 2;
			}
			capturePath = v;
		}
		else if (std::strcmp(arg, "--seconds") == 0) {
			if (!number("--seconds", &seconds)) {
				return 2;
			}
		}
		else if (std::strcmp(arg, "--freq") == 0) {
			if (!number("--freq", &freq)) {
				return 2;
			}
		}
		else if (std::strcmp(arg, "--amplitude") == 0) {
			if (!number("--amplitude", &amplitude) || amplitude > 1.0) {
				std::fprintf(stderr, "tone: --amplitude must be in (0, 1]\n");
				return 2;
			}
		}
		else if (std::strcmp(arg, "--via-fifo") == 0) {
			viaFifo = true;
		}
		else if (std::strcmp(arg, "--help") == 0 || std::strcmp(arg, "-h") == 0) {
			printAudioUsage();
			return 0;
		}
		else {
			std::fprintf(stderr, "tone: unknown option: %s\n", arg);
			return 2;
		}
	}

	AudioSpec spec;
	std::string err;
	if (!parseAudioSpec(audioArg, &spec, &err)) {
		std::fprintf(stderr, "tone: %s\n", err.c_str());
		return 2;
	}
	if (!capturePath.empty() && spec.kind != AudioSpec::Kind::Null) {
		std::fprintf(stderr, "tone: --capture works only with --audio null\n");
		return 2;
	}

	// The FIFO path is E8's: a producer thread (the engine thread there) keeps the FIFO at its target.
	constexpr size_t kFifoTarget = 8192;
	FrameFifo fifo(kFifoTarget * 2);
	FifoSource fifoSource(fifo);
	ToneSource toneSource(Tone(freq, amplitude));
	std::atomic<bool> producing{true};
	std::thread producer;

	Mixer mixer;
	OutputOptions options;
	options.capturePath = capturePath;
	std::atomic<bool> failed{false};
	options.onError = [&failed](const std::string& msg) {
		std::fprintf(stderr, "tone: %s\n", msg.c_str());
		failed = true;
	};
	std::unique_ptr<AudioOutput> output = openOutput(spec, mixer, options, &err);
	if (!output) {
		std::fprintf(stderr, "tone: %s\n", err.c_str());
		return 1;
	}

	if (viaFifo) {
		producer = std::thread([&] {
			Tone tone(freq, amplitude);
			int32_t block[256 * kChannels];
			while (producing.load()) {
				if (fifo.fill() >= kFifoTarget) {
					std::this_thread::sleep_for(std::chrono::milliseconds(1));
					continue;
				}
				tone.frames(block, 256);
				size_t written = 0;
				while (written < 256) {
					written += fifo.write(block + written * kChannels, 256 - written);
				}
			}
		});
		// Let the FIFO reach its target first, as the engine thread does before the backend starts.
		while (fifo.fill() < kFifoTarget) {
			std::this_thread::sleep_for(std::chrono::milliseconds(1));
		}
		mixer.addSource(&fifoSource);
	}
	else {
		mixer.addSource(&toneSource);
	}

	if (!output->start(&err)) {
		std::fprintf(stderr, "tone: %s\n", err.c_str());
		producing = false;
		if (producer.joinable()) {
			producer.join();
		}
		return 1;
	}
	std::fprintf(stderr, "tone: %.0f Hz for %.2f s on %s\n", freq, seconds, output->description().c_str());
	const uint64_t wanted = static_cast<uint64_t>(std::ceil(seconds * kSampleRate));
	// A device that stops calling back would hold us here forever: give up 5 s after the tone should have ended.
	const auto giveUp = std::chrono::steady_clock::now()
	                    + std::chrono::duration_cast<std::chrono::steady_clock::duration>(
	                        std::chrono::duration<double>(seconds + 5.0));
	bool timedOut = false;
	while (mixer.framesPulled() < wanted && !failed.load()) {
		if (std::chrono::steady_clock::now() >= giveUp) {
			std::fprintf(stderr, "tone: %s stopped taking frames (%llu of %llu)\n", output->description().c_str(),
			             static_cast<unsigned long long>(mixer.framesPulled()),
			             static_cast<unsigned long long>(wanted));
			timedOut = true;
			break;
		}
		std::this_thread::sleep_for(std::chrono::milliseconds(5));
	}
	output->stop();
	producing = false;
	if (producer.joinable()) {
		producer.join();
	}
	mixer.removeSource(viaFifo ? static_cast<Source*>(&fifoSource) : &toneSource);
	std::fprintf(stderr, "tone: done frames=%llu underruns=%llu\n",
	             static_cast<unsigned long long>(mixer.framesPulled()),
	             static_cast<unsigned long long>(fifoSource.underruns()));
	return (failed.load() || timedOut) ? 1 : 0;
}

int cmdOutputs(int argc, char** argv) {
	if (argc > 0) {
		if (std::strcmp(argv[0], "--help") == 0 || std::strcmp(argv[0], "-h") == 0) {
			printAudioUsage();
			return 0;
		}
		std::fprintf(stderr, "outputs: unknown option: %s\n", argv[0]);
		return 2;
	}
	std::string err;
	const std::vector<OutputDevice> outputs = listOutputs(&err);
	if (!err.empty()) {
		std::fprintf(stderr, "outputs: %s\n", err.c_str());
		return 1;
	}
	for (const OutputDevice& d : outputs) {
		std::printf("%s\t%s%s\n", d.name.c_str(), d.uid.c_str(), d.isDefault ? "\tdefault" : "");
	}
	return 0;
}

int cmdMidiInputs(int argc, char** argv) {
	if (argc > 0) {
		if (std::strcmp(argv[0], "--help") == 0 || std::strcmp(argv[0], "-h") == 0) {
			printAudioUsage();
			return 0;
		}
		std::fprintf(stderr, "midi-inputs: unknown option: %s\n", argv[0]);
		return 2;
	}
	std::string err;
	const std::vector<MidiInputDevice> inputs = listMidiInputs(&err);
	if (!err.empty()) {
		std::fprintf(stderr, "midi-inputs: %s\n", err.c_str());
		return 1;
	}
	for (const MidiInputDevice& d : inputs) {
		std::printf("%s\t%d\n", d.name.c_str(), static_cast<int>(d.uniqueId));
	}
	return 0;
}

} // namespace deluge::engine::cli
