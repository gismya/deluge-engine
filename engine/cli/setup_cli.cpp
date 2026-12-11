// `--setup` for `deluge-engine render` and `play` (E11, spec §5).
#include "cli/setup_cli.h"

#include "core/wav.h"

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>

namespace core = deluge::engine::core;

namespace deluge::engine::cli {

namespace {

bool parseSeconds(const std::string& s, double* out) {
	if (s.empty()) {
		return false;
	}
	char* end = nullptr;
	errno = 0;
	const double v = std::strtod(s.c_str(), &end);
	if (errno != 0 || end != s.c_str() + s.size() || !std::isfinite(v) || v < 0.0) {
		return false;
	}
	*out = v;
	return true;
}

bool parseUint(const std::string& s, unsigned long max, unsigned long* out) {
	if (s.empty()) {
		return false;
	}
	char* end = nullptr;
	errno = 0;
	const unsigned long v = std::strtoul(s.c_str(), &end, 10);
	if (errno != 0 || end != s.c_str() + s.size() || v > max) {
		return false;
	}
	*out = v;
	return true;
}

const char* kindName(core::PresetKind kind) {
	return kind == core::PresetKind::Kit ? "kit" : "synth";
}

uint64_t secondsToFrames(double s) {
	return static_cast<uint64_t>(std::llround(s * static_cast<double>(core::kSampleRate)));
}

} // namespace

bool parseSetupAt(const std::string& text, TimedSetupCommand* out, std::string* error) {
	const size_t colon = text.find(':');
	if (colon == std::string::npos || !parseSeconds(text.substr(0, colon), &out->atSeconds)) {
		*error = "--setup-at takes SECONDS:SPEC (got '" + text + "')";
		return false;
	}
	out->audition = false;
	return core::parseSetupSpec(text.substr(colon + 1), &out->bindings, error);
}

bool parseAuditionAt(const std::string& text, TimedSetupCommand* out, std::string* error) {
	// S:NOTE:VELOCITY:MS:PATH, PATH last so it may hold ':'.
	std::string parts[4];
	size_t pos = 0;
	for (std::string& part : parts) {
		const size_t colon = text.find(':', pos);
		if (colon == std::string::npos) {
			*error = "--audition-at takes SECONDS:NOTE:VELOCITY:MS:PATH (got '" + text + "')";
			return false;
		}
		part = text.substr(pos, colon - pos);
		pos = colon + 1;
	}
	unsigned long note = 0;
	unsigned long velocity = 0;
	unsigned long ms = 0;
	if (!parseSeconds(parts[0], &out->atSeconds) || !parseUint(parts[1], 127, &note)
	    || !parseUint(parts[2], 127, &velocity) || velocity == 0 || !parseUint(parts[3], 600000, &ms)
	    || pos >= text.size()) {
		*error = "--audition-at takes SECONDS:NOTE(0-127):VELOCITY(1-127):MS:PATH (got '" + text + "')";
		return false;
	}
	out->audition = true;
	out->note = static_cast<uint8_t>(note);
	out->velocity = static_cast<uint8_t>(velocity);
	out->milliseconds = static_cast<uint32_t>(ms);
	out->path = text.substr(pos);
	return true;
}

bool parseFxSongAt(const std::string& text, TimedSetupCommand* out, std::string* error) {
	const size_t colon = text.find(':');
	if (colon == std::string::npos || !parseSeconds(text.substr(0, colon), &out->atSeconds)) {
		*error = "--fx-song-at takes SECONDS:PATH, or SECONDS: for None (got '" + text + "')";
		return false;
	}
	out->audition = false;
	out->fxSongChange = true;
	out->fxSong = text.substr(colon + 1);
	return true;
}

void printFxSongResult(const core::FxSongResult& result, const char* prefix) {
	const char* status = result.status == core::FxSongStatus::Unchanged ? "unchanged"
	                     : result.status == core::FxSongStatus::Applied ? "applied"
	                                                                     : "failed";
	if (result.path.empty() && result.status != core::FxSongStatus::Failed) {
		std::fprintf(stderr, "%s: fx song none (%s)\n", prefix, status);
		return;
	}
	std::fprintf(stderr, "%s: fx song %s %s (%.1f ms)%s%s\n", prefix, status, result.path.c_str(),
	             result.loadVirtualSeconds * 1000.0, result.error.empty() ? "" : ": ", result.error.c_str());
}

int printSetupResult(const core::SetupResult& result, const char* prefix) {
	if (!result.ok) {
		std::fprintf(stderr, "%s: refused: %s\n", prefix, result.error.c_str());
		return 1;
	}
	int failed = 0;
	for (int32_t ch : result.removed) {
		std::fprintf(stderr, "%s: ch %d removed\n", prefix, ch);
	}
	for (const core::BindingResult& b : result.bindings) {
		const char* status = b.status == core::BindingStatus::Unchanged ? "unchanged"
		                     : b.status == core::BindingStatus::Loaded  ? "loaded"
		                                                                : "failed";
		failed += b.status == core::BindingStatus::Failed ? 1 : 0;
		std::fprintf(stderr, "%s: ch %d %s %s %s (%.1f ms)%s%s\n", prefix, b.channel, status, kindName(b.kind),
		             b.path.c_str(), b.loadVirtualSeconds * 1000.0, b.error.empty() ? "" : ": ", b.error.c_str());
	}
	printFxSongResult(result.fxSong, prefix);
	return failed;
}

int renderSetup(const SetupRenderOptions& options) {
	core::Engine engine;
	core::Config cfg = options.config;
	cfg.callbacks.onError = [](std::string_view msg) {
		std::fprintf(stderr, "render error: %.*s\n", static_cast<int>(msg.size()), msg.data());
	};
	std::string bootErr;
	if (!engine.boot(cfg, &bootErr)) {
		std::fprintf(stderr, "render: %s\n", bootErr.c_str());
		return 1;
	}
	// What the Setup is now: a --setup-at keeps the FX song, an --fx-song-at keeps the bindings.
	std::vector<core::SetupBinding> bindings = options.bindings;
	std::string fxSong = options.fxSong;
	const core::SetupResult initial = engine.setSetup(bindings, fxSong);
	printSetupResult(initial, "setup");
	if (!initial.ok) {
		return 1;
	}

	if (options.startSample >= 0) {
		const uint32_t target = static_cast<uint32_t>(options.startSample);
		if (static_cast<int32_t>(engine.audioSampleTimer() - target) > 0) {
			std::fprintf(stderr, "render: --start-sample %u is behind the Engine's sample timer %u after the setup\n",
			             target, engine.audioSampleTimer());
			return 1;
		}
		while (static_cast<int32_t>(engine.audioSampleTimer() - target) < 0) {
			engine.render(nullptr, std::min<uint32_t>(target - engine.audioSampleTimer(), 64));
		}
	}
	std::fprintf(stderr, "start sample: %u\n", engine.audioSampleTimer());

	// Every frame from here on, those a command's load plays too, in the order the firmware plays them.
	const size_t total = options.totalFrames;
	std::vector<int32_t> audio;
	audio.reserve(total * core::kChannels);
	engine.setFrameSink([&audio, total](const int32_t* frame) {
		if (audio.size() < total * core::kChannels) {
			audio.push_back(frame[0]);
			audio.push_back(frame[1]);
		}
	});
	auto produced = [&audio] { return audio.size() / core::kChannels; };
	const uint64_t overrunsAtStart = engine.dmaOverruns();
	engine.resetPeakVoiceCount();

	core::SetupState lastState = engine.setupState();
	auto reportState = [&] {
		const core::SetupState s = engine.setupState();
		const double t = static_cast<double>(produced()) / core::kSampleRate;
		if (s.auditionChannel != lastState.auditionChannel) {
			if (s.auditionChannel == 0) {
				std::fprintf(stderr, "audition: removed from ch %d at %.4f s\n", lastState.auditionChannel, t);
			}
		}
		if (s.retiring != lastState.retiring) {
			std::fprintf(stderr, "setup: %d released preset(s) waiting to be freed at %.4f s\n", s.retiring, t);
		}
		lastState = s;
	};
	// 10 ms at a time, so changes in the Setup's state are reported to the nearest 10 ms.
	auto renderTo = [&](size_t frame) {
		frame = std::min(frame, total);
		while (produced() < frame) {
			engine.render(nullptr, std::min<size_t>(frame - produced(), core::kSampleRate / 100));
			reportState();
		}
	};

	std::vector<TimedSetupCommand> commands = options.commands;
	std::stable_sort(commands.begin(), commands.end(),
	                 [](const TimedSetupCommand& a, const TimedSetupCommand& b) { return a.atSeconds < b.atSeconds; });
	size_t nextCommand = 0;
	size_t nextEvent = 0;
	const std::vector<core::TimedMidiEvent>& events = options.midi.events;
	for (;;) {
		const uint64_t commandFrame =
		    nextCommand < commands.size() ? secondsToFrames(commands[nextCommand].atSeconds) : UINT64_MAX;
		const uint64_t eventFrame = nextEvent < events.size()
		                                ? secondsToFrames(options.leadInSeconds + events[nextEvent].timeSeconds)
		                                : UINT64_MAX;
		const uint64_t frame = std::min(commandFrame, eventFrame);
		if (frame >= total) {
			break;
		}
		renderTo(static_cast<size_t>(frame));
		if (commandFrame <= eventFrame) { // a command before the MIDI at the same time
			const TimedSetupCommand& c = commands[nextCommand++];
			const double t0 = engine.virtualSeconds();
			const uint64_t overruns0 = engine.dmaOverruns();
			const double at = static_cast<double>(produced()) / core::kSampleRate;
			if (c.audition) {
				const core::AuditionResult r = engine.audition(c.path, c.note, c.velocity, c.milliseconds);
				std::fprintf(stderr, "audition: at %.4f s %s note %d on ch %d: %s%s%s; took %.1f ms virtual, %llu overruns\n",
				             at, c.path.c_str(), c.note, r.channel, r.ok ? (r.loaded ? "loaded" : "reused") : "failed",
				             r.error.empty() ? "" : ": ", r.error.c_str(), (engine.virtualSeconds() - t0) * 1000.0,
				             static_cast<unsigned long long>(engine.dmaOverruns() - overruns0));
			}
			else {
				// Kept only when it applied: a Setup refused as a whole changed nothing, and the next change builds on
				// what plays (#227).
				const auto& nextBindings = c.fxSongChange ? bindings : c.bindings;
				const auto& nextFxSong = c.fxSongChange ? c.fxSong : fxSong;
				const core::SetupResult r = engine.setSetup(nextBindings, nextFxSong);
				if (r.ok) {
					bindings = nextBindings;
					fxSong = nextFxSong;
				}
				std::fprintf(stderr, "setup-at: at %.4f s took %.1f ms virtual, %llu overruns\n", at,
				             (engine.virtualSeconds() - t0) * 1000.0,
				             static_cast<unsigned long long>(engine.dmaOverruns() - overruns0));
				printSetupResult(r, "setup-at");
			}
			reportState();
			continue;
		}
		const std::vector<uint8_t>& bytes = events[nextEvent++].bytes;
		if (!engine.midi(bytes.data(), bytes.size())) {
			std::fprintf(stderr, "render: MIDI buffer full at frame %zu\n", produced());
			return 1;
		}
	}
	renderTo(total);
	engine.setFrameSink(nullptr);

	std::string wavErr;
	if (!core::writeWav24(options.outPath, audio.data(), total, core::kSampleRate, &wavErr)) {
		std::fprintf(stderr, "render: %s\n", wavErr.c_str());
		return 1;
	}
	int64_t peak = 0;
	for (int32_t s : audio) {
		peak = std::max<int64_t>(peak, s < 0 ? -static_cast<int64_t>(s) : s);
	}
	const double peakDbfs = peak > 0 ? 20.0 * std::log10(static_cast<double>(peak) / 2147483648.0) : -999.0;
	std::fprintf(stderr, "wrote %s: %zu frames (24-bit), peak %.1f dBFS, peak_voices %d, setup_overruns %llu\n",
	             options.outPath.c_str(), total, peakDbfs, engine.peakVoiceCount(),
	             static_cast<unsigned long long>(engine.dmaOverruns() - overrunsAtStart));
	return 0;
}

} // namespace deluge::engine::cli
