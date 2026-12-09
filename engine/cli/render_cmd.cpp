// `deluge-engine render` CLI subcommand (E4, spec §3.9).
// Renders a Synth or Kit preset driven by `--midi FILE.mid` or `--notes LIST` to a 44.1 kHz stereo 24-bit WAV.
#include "cli/render_cmd.h"
#include "cli/piece_cmd.h"
#include "cli/setup_cli.h"
#include "core/engine.h"
#include "core/midi_input.h"
#include "core/test_script.h"
#include "core/edit_spike.h"
#include "core/wav.h"

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

namespace core = deluge::engine::core;

namespace deluge::engine::cli {

namespace {

bool parseNonNegativeDouble(const char* s, double* out) {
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

bool readFile(const std::string& path, std::string* out) {
	std::ifstream in(path, std::ios::binary);
	if (!in) {
		return false;
	}
	std::ostringstream ss;
	ss << in.rdbuf();
	*out = ss.str();
	return true;
}

// The audio routine's windows over the capture (spec §9.1's render-window check reads this line).
void writeWindowSummary(const core::RenderWindows& before, const core::RenderWindows& after) {
	const uint64_t renders = after.renders - before.renders;
	const uint64_t samples = after.samples - before.samples;
	std::fprintf(stderr, "render windows: %llu renders, mean %.1f samples\n", static_cast<unsigned long long>(renders),
	             renders > 0 ? static_cast<double>(samples) / static_cast<double>(renders) : 0.0);
}

void writePeakSummary(const std::string& outPath, const std::vector<int32_t>& audio, size_t frames,
                      const core::Engine& engine, const char* extra) {
	int64_t peak = 0;
	for (int32_t s : audio) {
		peak = std::max<int64_t>(peak, s < 0 ? -static_cast<int64_t>(s) : s);
	}
	const double peakDbfs = peak > 0 ? 20.0 * std::log10(static_cast<double>(peak) / 2147483648.0) : -999.0;
	std::fprintf(stderr, "wrote %s: %zu frames (24-bit), peak %.1f dBFS, peak_voices %d, overruns %llu%s\n",
	             outPath.c_str(), frames, peakDbfs, engine.peakVoiceCount(),
	             static_cast<unsigned long long>(engine.dmaOverruns()), extra);
}

constexpr size_t kStepFrames = core::kSampleRate / 100; // 10 ms: how often a load's event is looked for
constexpr double kLoadLimitSec = 30.0;                  // virtual seconds a load may take (preset_emu.py)
constexpr int kQueueFullRetries = 1000;

// Injects one line, rendering 10 ms at a time while the test port's queue is full.
bool injectLine(core::Engine& engine, const std::string& line) {
	for (int attempt = 0; attempt < kQueueFullRetries; ++attempt) {
		const core::TestLineStatus st = engine.testLine(line);
		if (st == core::TestLineStatus::Queued) {
			return true;
		}
		if (st != core::TestLineStatus::QueueFull) {
			std::fprintf(stderr, "render: the test port refused \"%s\" (status %d)\n", line.c_str(),
			             static_cast<int>(st));
			return false;
		}
		engine.render(nullptr, kStepFrames);
	}
	std::fprintf(stderr, "render: the test port queue stayed full for \"%s\"\n", line.c_str());
	return false;
}

// `--script FILE` (E5, spec §9.1): the Parity route. An optional `--fx-song PATH` (E37) applies its Song FX and tempo
// before the script's loads (at `--fx-song-sample N` when given, matching when delugemu's `load song` constructed a
// new reverb model so its tank LFOs start at the same phase) and fails the render if the song doesn't read. Setup lines
// go in one by one, each load waited out by its preset_loaded event; then the play lines go in at once and the capture
// lasts as long as their waits.
int renderScript(core::Engine& engine, const core::TestScript& script, const std::string& outPath,
                 int64_t startSample, const std::string& fxSong, int64_t fxSongSample) {
	std::vector<std::string> events;
	core::Callbacks callbacks;
	callbacks.onTestEvent = [&events](std::string_view ev) { events.emplace_back(ev); };
	callbacks.onError = [](std::string_view msg) {
		std::fprintf(stderr, "render error: %.*s\n", static_cast<int>(msg.size()), msg.data());
	};
	engine.setCallbacks(std::move(callbacks));

	auto advanceTo = [&](int64_t sample, const char* flag, const char* when) -> bool {
		if (sample < 0) {
			return true;
		}
		const uint32_t target = static_cast<uint32_t>(sample);
		if (static_cast<int32_t>(engine.audioSampleTimer() - target) > 0) {
			std::fprintf(stderr, "render: %s %u is behind the Engine's sample timer %u %s\n", flag, target,
			             engine.audioSampleTimer(), when);
			return false;
		}
		while (static_cast<int32_t>(engine.audioSampleTimer() - target) < 0) {
			const uint32_t left = target - engine.audioSampleTimer();
			engine.render(nullptr, std::min<size_t>(left, 64));
		}
		return true;
	};

	auto applyFx = [&]() -> bool {
		if (!advanceTo(fxSongSample, "--fx-song-sample", "before FX song")) {
			return false;
		}
		const core::FxSongResult fxRes = engine.setFxSong(fxSong);
		printFxSongResult(fxRes, "render");
		return fxRes.status != core::FxSongStatus::Failed;
	};

	bool fxApplied = fxSong.empty();
	std::string loadEvents;
	for (const std::string& line : script.setupLines) {
		if (!fxApplied && line.rfind("load ", 0) == 0) {
			if (!applyFx()) {
				return 1;
			}
			fxApplied = true;
		}
		if (line.rfind("edit ", 0) == 0) { // spike #143: a host edit, run now
			std::string msg;
			const bool ok = core::runEditLine(std::string_view(line).substr(5), &msg);
			std::fprintf(stderr, "edit %s: %s\n", ok ? "ok" : "FAILED", msg.c_str());
			if (!ok) {
				return 1;
			}
			continue;
		}
		const size_t seen = events.size();
		if (!injectLine(engine, line)) {
			return 1;
		}
		if (line.rfind("load ", 0) != 0) {
			continue;
		}
		const size_t limitSteps = static_cast<size_t>(kLoadLimitSec * 100);
		std::string result;
		for (size_t step = 0; step <= limitSteps && result.empty(); ++step) {
			for (size_t i = seen; i < events.size() && result.empty(); ++i) {
				if (events[i].find("preset_load") != std::string::npos) {
					result = events[i];
				}
			}
			if (result.empty()) {
				engine.render(nullptr, kStepFrames);
			}
		}
		if (result.empty()) {
			std::fprintf(stderr, "render: no preset_load event in %.0f s of virtual time after \"%s\"\n",
			             kLoadLimitSec, line.c_str());
			return 1;
		}
		std::fprintf(stderr, "%s\n", result.c_str());
		if (result.find("preset_loaded ") == std::string::npos) {
			return 1;
		}
		loadEvents += " " + result.substr(result.find("preset_loaded "));
	}

	if (!fxApplied && !applyFx()) {
		return 1;
	}

	// --start-sample: the Reference's audioSampleTimer when its play lines went in. Render (and drop) until the
	// Engine's reaches it, so a free-running LFO meets the first note at the same phase (spec 9.1, E6).
	if (!advanceTo(startSample, "--start-sample", "after setup")) {
		return 1;
	}
	std::fprintf(stderr, "start sample: %u\n", engine.audioSampleTimer());

	const size_t frames =
	    static_cast<size_t>(std::llround(static_cast<double>(script.playMilliseconds) * core::kSampleRate / 1000.0));
	std::vector<int32_t> audio(frames * core::kChannels);
	engine.resetPeakVoiceCount();
	const core::RenderWindows windowsBefore = engine.renderWindows();
	const size_t playEvents = events.size();
	// Spike #143: "edit ..." play lines run on the host at the sample their preceding waits add up to; the rest go in
	// at once, timed by the firmware.
	std::vector<std::pair<size_t, std::string>> edits;
	size_t waitedFrames = 0;
	for (const std::string& line : script.playLines) {
		if (line.rfind("edit ", 0) == 0) {
			edits.emplace_back(waitedFrames, line.substr(5));
			continue;
		}
		if (line.rfind("wait ", 0) == 0) {
			const long long ms = std::atoll(line.c_str() + 5);
			waitedFrames += static_cast<size_t>((ms * 441 + 5) / 10);
		}
		if (!injectLine(engine, line)) {
			return 1;
		}
	}
	size_t done = 0;
	for (const auto& [at, edit] : edits) {
		const size_t to = std::min(at, frames);
		if (to > done) {
			engine.render(audio.data() + done * core::kChannels, to - done);
			done = to;
		}
		std::string msg;
		const int32_t voicesBefore = engine.voiceCount();
		const bool ok = core::runEditLine(edit, &msg);
		std::fprintf(stderr, "edit at %.4f s (voices %d -> %d) %s: %s\n", static_cast<double>(done) / core::kSampleRate,
		             voicesBefore, engine.voiceCount(), ok ? "ok" : "FAILED", msg.c_str());
		if (!ok) {
			return 1;
		}
	}
	if (frames > done) {
		engine.render(audio.data() + done * core::kChannels, frames - done);
	}
	std::fprintf(stderr, "voices at end: %d\n", engine.voiceCount());
	writeWindowSummary(windowsBefore, engine.renderWindows());
	// The play lines' own events (seam S8's "sample_timer sample=N" for "report sample", "sample_late ..."): Parity
	// reads the Engine's stamps from these, as it reads delugemu's from its test port.
	for (size_t i = playEvents; i < events.size(); ++i) {
		std::fprintf(stderr, "play event: %s\n", events[i].c_str());
	}

	std::string wavErr;
	if (!core::writeWav24(outPath, audio.data(), frames, core::kSampleRate, &wavErr)) {
		std::fprintf(stderr, "render: %s\n", wavErr.c_str());
		return 1;
	}
	writePeakSummary(outPath, audio, frames, engine, "");
	return 0;
}

} // namespace

void printRenderUsage() {
	std::fprintf(stderr,
	             "  deluge-engine render --card FOLDER --preset PATH (--midi FILE.mid | --notes LIST) --out WAV\n"
	             "                       [--card-image FILE] [--card-cache DIR] [--lead-in S] [--tail S]\n"
	             "                       [--duration S] [--pace F] [--audio null] [--fx-song PATH]\n"
	             "  deluge-engine render --card FOLDER --setup \"1=SYNTHS/A.XML,10=KITS/B.XML\" (--midi FILE.mid | --notes LIST)\n"
	             "                       --out WAV [--setup-at S:SPEC]... [--audition-at S:NOTE:VEL:MS:PATH]...\n"
	             "                       [--card-image FILE] [--card-cache DIR] [--lead-in S] [--tail S] [--duration S]\n"
	             "                       [--start-sample N] [--fx-song PATH] [--fx-song-at S:PATH]...\n"
	             "      a Setup (spec 5): each channel's MIDI plays the preset bound to it, a Kit's first row on note 36.\n"
	             "      --setup-at, --audition-at: change the Setup, or audition a preset, S seconds into the WAV\n"
	             "      --fx-song PATH (with --preset or --setup): play under the card song PATH's Song FX and tempo\n"
	             "                     (spec 5, the FX song). --fx-song-at S:PATH changes it S seconds into a Setup's\n"
	             "                     WAV (S: alone for None, the blank song's defaults)\n"
	             "  deluge-engine render --card FOLDER --script FILE --out WAV [--card-image FILE] [--card-cache DIR]\n"
	             "                       [--pace F] [--ticks-per-read N] [--start-sample N]\n"
	             "                       [--fx-song PATH [--fx-song-sample N]] [--audio null]\n"
	             "      FILE: test-port lines (Parity, spec 9.1): loads, then midi/wait lines; captures their waits\n"
	             "      --ticks-per-read N: virtual clock ticks per timer read (default 33, ~1 us); bigger renders\n"
	             "                          bigger audio windows (spec 9.1's render-window check)\n"
	             "      --start-sample N: play once the firmware's audio sample timer reaches N (a Reference's)\n");
	printPieceUsage();
}

int cmdRender(int argc, char** argv) {
	for (int i = 0; i < argc; ++i) {
		if (std::strcmp(argv[i], "--piece") == 0) {
			return cmdRenderPiece(argc, argv);
		}
	}
	std::string cardFolder;
	std::string cardImage;
	std::string cardCacheDir;
	std::string presetPath;
	std::string midiPath;
	std::string notesSpec;
	std::string scriptPath;
	std::string setupSpec;
	std::string fxSong;
	std::vector<TimedSetupCommand> setupCommands;
	std::string outPath;
	std::string audioDevice = "null";
	double leadInSec = 0.1;
	double tailSec = 1.5;
	double durationOverride = -1.0;
	double pace = 0.0;
	uint32_t ticksPerRead = 0;
	int64_t startSample = -1;
	int64_t fxSongSample = -1;

	for (int i = 0; i < argc; ++i) {
		const char* arg = argv[i];
		auto needValue = [&](const char* opt) -> const char* {
			if (i + 1 >= argc) {
				std::fprintf(stderr, "render: %s requires a value\n", opt);
				return nullptr;
			}
			return argv[++i];
		};

		if (std::strcmp(arg, "--card") == 0) {
			const char* v = needValue("--card");
			if (v == nullptr) return 2;
			cardFolder = v;
		}
		else if (std::strcmp(arg, "--card-image") == 0) {
			const char* v = needValue("--card-image");
			if (v == nullptr) return 2;
			cardImage = v;
		}
		else if (std::strcmp(arg, "--card-cache") == 0) {
			const char* v = needValue("--card-cache");
			if (v == nullptr) return 2;
			cardCacheDir = v;
		}
		else if (std::strcmp(arg, "--preset") == 0) {
			const char* v = needValue("--preset");
			if (v == nullptr) return 2;
			presetPath = v;
		}
		else if (std::strcmp(arg, "--midi") == 0) {
			const char* v = needValue("--midi");
			if (v == nullptr) return 2;
			midiPath = v;
		}
		else if (std::strcmp(arg, "--notes") == 0) {
			const char* v = needValue("--notes");
			if (v == nullptr) return 2;
			notesSpec = v;
		}
		else if (std::strcmp(arg, "--script") == 0) {
			const char* v = needValue("--script");
			if (v == nullptr) return 2;
			scriptPath = v;
		}
		else if (std::strcmp(arg, "--setup") == 0) {
			const char* v = needValue("--setup");
			if (v == nullptr) return 2;
			setupSpec = v;
		}
		else if (std::strcmp(arg, "--fx-song") == 0) {
			const char* v = needValue("--fx-song");
			if (v == nullptr) return 2;
			fxSong = v;
		}
		else if (std::strcmp(arg, "--setup-at") == 0 || std::strcmp(arg, "--audition-at") == 0
		         || std::strcmp(arg, "--fx-song-at") == 0) {
			const bool audition = std::strcmp(arg, "--audition-at") == 0;
			const bool fxSongAt = std::strcmp(arg, "--fx-song-at") == 0;
			const char* v = needValue(arg);
			if (v == nullptr) return 2;
			TimedSetupCommand c;
			std::string err;
			if (!(audition   ? parseAuditionAt(v, &c, &err)
			      : fxSongAt ? parseFxSongAt(v, &c, &err)
			                 : parseSetupAt(v, &c, &err))) {
				std::fprintf(stderr, "render: %s\n", err.c_str());
				return 2;
			}
			setupCommands.push_back(std::move(c));
		}
		else if (std::strcmp(arg, "--out") == 0) {
			const char* v = needValue("--out");
			if (v == nullptr) return 2;
			outPath = v;
		}
		else if (std::strcmp(arg, "--audio") == 0) {
			const char* v = needValue("--audio");
			if (v == nullptr) return 2;
			audioDevice = v;
		}
		else if (std::strcmp(arg, "--lead-in") == 0) {
			const char* v = needValue("--lead-in");
			if (v == nullptr || !parseNonNegativeDouble(v, &leadInSec)) {
				std::fprintf(stderr, "render: invalid --lead-in value\n");
				return 2;
			}
		}
		else if (std::strcmp(arg, "--tail") == 0) {
			const char* v = needValue("--tail");
			if (v == nullptr || !parseNonNegativeDouble(v, &tailSec)) {
				std::fprintf(stderr, "render: invalid --tail value\n");
				return 2;
			}
		}
		else if (std::strcmp(arg, "--duration") == 0) {
			const char* v = needValue("--duration");
			if (v == nullptr || !parseNonNegativeDouble(v, &durationOverride) || durationOverride <= 0.0) {
				std::fprintf(stderr, "render: invalid --duration value\n");
				return 2;
			}
		}
		else if (std::strcmp(arg, "--pace") == 0) {
			const char* v = needValue("--pace");
			if (v == nullptr || !parseNonNegativeDouble(v, &pace)) {
				std::fprintf(stderr, "render: invalid --pace value\n");
				return 2;
			}
		}
		else if (std::strcmp(arg, "--ticks-per-read") == 0) {
			const char* v = needValue("--ticks-per-read");
			char* end = nullptr;
			const unsigned long n = v != nullptr ? std::strtoul(v, &end, 10) : 0;
			if (v == nullptr || end == v || *end != '\0' || n == 0 || n > 1000000) {
				std::fprintf(stderr, "render: invalid --ticks-per-read value (1..1000000)\n");
				return 2;
			}
			ticksPerRead = static_cast<uint32_t>(n);
		}
		else if (std::strcmp(arg, "--start-sample") == 0 || std::strcmp(arg, "--fx-song-sample") == 0) {
			const bool isFx = std::strcmp(arg, "--fx-song-sample") == 0;
			const char* v = needValue(arg);
			char* end = nullptr;
			const unsigned long long n = v != nullptr ? std::strtoull(v, &end, 10) : 0;
			if (v == nullptr || end == v || *end != '\0' || n > 0xFFFFFFFFull) {
				std::fprintf(stderr, "render: invalid %s value (0..4294967295)\n", arg);
				return 2;
			}
			(isFx ? fxSongSample : startSample) = static_cast<int64_t>(n);
		}
		else if (std::strcmp(arg, "--help") == 0 || std::strcmp(arg, "-h") == 0) {
			printRenderUsage();
			return 0;
		}
		else {
			std::fprintf(stderr, "render: unknown option: %s\n", arg);
			return 2;
		}
	}

	if (audioDevice != "null") {
		std::fprintf(stderr, "render: offline rendering only supports --audio null (got '%s')\n", audioDevice.c_str());
		return 2;
	}
	if (outPath.empty()) {
		std::fprintf(stderr, "render: --out WAV is required\n");
		return 2;
	}
	core::TestScript script;
	if (!scriptPath.empty()) {
		if (!presetPath.empty() || !setupSpec.empty() || !midiPath.empty() || !notesSpec.empty()) {
			std::fprintf(stderr, "render: --script takes no --preset, --setup, --midi or --notes "
			                     "(the script loads and plays)\n");
			return 2;
		}
		std::string text;
		if (!readFile(scriptPath, &text)) {
			std::fprintf(stderr, "render: cannot read --script %s\n", scriptPath.c_str());
			return 2;
		}
		std::string scriptErr;
		if (!core::parseTestScript(text, &script, &scriptErr)) {
			std::fprintf(stderr, "render: %s\n", scriptErr.c_str());
			return 2;
		}
	}
	else if (!setupSpec.empty()) {
		if (!presetPath.empty()) {
			std::fprintf(stderr, "render: give --preset or --setup, not both\n");
			return 2;
		}
	}
	else if (presetPath.empty()) {
		std::fprintf(stderr, "render: --preset PATH (or --setup SPEC or --script FILE) is required\n");
		return 2;
	}
	if (fxSongSample >= 0 && (scriptPath.empty() || fxSong.empty())) {
		std::fprintf(stderr, "render: --fx-song-sample requires --script and --fx-song\n");
		return 2;
	}
	if (setupSpec.empty() && !setupCommands.empty()) {
		std::fprintf(stderr, "render: --setup-at, --audition-at and --fx-song-at need --setup\n");
		return 2;
	}
	std::vector<core::SetupBinding> setupBindings;
	if (!setupSpec.empty()) {
		std::string err;
		if (!core::parseSetupSpec(setupSpec, &setupBindings, &err)) {
			std::fprintf(stderr, "render: --setup: %s\n", err.c_str());
			return 2;
		}
	}
	if (scriptPath.empty() && midiPath.empty() == notesSpec.empty()) {
		std::fprintf(stderr, "render: specify exactly one of --midi FILE.mid or --notes LIST\n");
		return 2;
	}

	const char* envImage = std::getenv("DELUGE_SD_IMAGE");
	if (cardFolder.empty() && cardImage.empty() && (envImage == nullptr || envImage[0] == '\0')) {
		std::fprintf(stderr, "render: --card FOLDER (or --card-image / DELUGE_SD_IMAGE) is required\n");
		return 2;
	}

	if (!scriptPath.empty()) {
		core::Engine engine;
		core::Config cfg;
		cfg.cardFolder = cardFolder;
		cfg.cardImagePath = cardImage;
		cfg.cardCacheDir = cardCacheDir;
		cfg.pace = pace;
		cfg.ticksPerRead = ticksPerRead;
		std::string bootErr;
		if (!engine.boot(cfg, &bootErr)) {
			std::fprintf(stderr, "render: %s\n", bootErr.c_str());
			return 1;
		}
		return renderScript(engine, script, outPath, startSample, fxSong, fxSongSample);
	}

	core::MidiSequence seq;
	std::string parseErr;
	const bool parsed = !midiPath.empty() ? core::parseMidiFile(midiPath, &seq, &parseErr)
	                                      : core::parseNotesList(notesSpec, &seq, &parseErr);
	if (!parsed) {
		std::fprintf(stderr, "render: %s\n", parseErr.c_str());
		return 2;
	}

	const double totalSec = (durationOverride > 0.0) ? durationOverride : (leadInSec + seq.durationSeconds + tailSec);
	const size_t totalFrames = static_cast<size_t>(std::llround(totalSec * static_cast<double>(core::kSampleRate)));
	if (totalFrames == 0) {
		std::fprintf(stderr, "render: computed duration is 0 frames\n");
		return 2;
	}

	core::Config cfg;
	cfg.cardFolder = cardFolder;
	cfg.cardImagePath = cardImage;
	cfg.cardCacheDir = cardCacheDir;
	cfg.pace = pace;
	cfg.ticksPerRead = ticksPerRead;

	if (!setupBindings.empty()) {
		SetupRenderOptions options;
		options.config = cfg;
		options.bindings = std::move(setupBindings);
		options.fxSong = fxSong;
		options.commands = std::move(setupCommands);
		options.midi = std::move(seq);
		options.leadInSeconds = leadInSec;
		options.totalFrames = totalFrames;
		options.outPath = outPath;
		options.startSample = startSample;
		return renderSetup(options);
	}

	core::Engine engine;
	std::string bootErr;
	if (!engine.boot(cfg, &bootErr)) {
		std::fprintf(stderr, "render: %s\n", bootErr.c_str());
		return 1;
	}

	const core::PresetLoadResult loaded = engine.loadPreset(presetPath);
	if (!loaded.ok) {
		std::fprintf(stderr, "render: %s\n", loaded.error.c_str());
		return 1;
	}
	// The FX song (E36, spec §5): as a Setup's, a song that doesn't read leaves the blank song's defaults and the
	// render goes on.
	if (!fxSong.empty()) {
		printFxSongResult(engine.setFxSong(fxSong), "render");
	}

	core::Callbacks renderCallbacks;
	renderCallbacks.onError = [](std::string_view msg) {
		std::fprintf(stderr, "render error: %.*s\n", static_cast<int>(msg.size()), msg.data());
	};
	engine.setCallbacks(std::move(renderCallbacks));

	std::vector<int32_t> audio(totalFrames * core::kChannels);
	size_t currentFrame = 0;

	for (const auto& ev : seq.events) {
		const size_t evFrame =
		    static_cast<size_t>(std::llround((leadInSec + ev.timeSeconds) * static_cast<double>(core::kSampleRate)));
		if (evFrame >= totalFrames) {
			break;
		}
		if (evFrame > currentFrame) {
			const size_t delta = evFrame - currentFrame;
			engine.render(audio.data() + currentFrame * core::kChannels, delta);
			currentFrame += delta;
		}
		if (!engine.midi(ev.bytes.data(), ev.bytes.size())) {
			std::fprintf(stderr, "render: MIDI buffer full at frame %zu\n", currentFrame);
			return 1;
		}
	}

	if (currentFrame < totalFrames) {
		engine.render(audio.data() + currentFrame * core::kChannels, totalFrames - currentFrame);
	}

	std::string wavErr;
	if (!core::writeWav24(outPath, audio.data(), totalFrames, core::kSampleRate, &wavErr)) {
		std::fprintf(stderr, "render: %s\n", wavErr.c_str());
		return 1;
	}

	writePeakSummary(outPath, audio, totalFrames, engine, "");
	return 0;
}

} // namespace deluge::engine::cli
