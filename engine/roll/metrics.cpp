// The playability script, measurements and rules (E49). See metrics.h.
#include "roll/metrics.h"

#include <algorithm>
#include <cmath>

namespace deluge::engine::roll {

namespace {

constexpr uint32_t kRate = 44100;

// The frames a wait of `ms` lasts: ms * 44.1, rounded half up (tools/parity/script.py's wait_samples).
size_t waitFrames(long long ms) {
	return static_cast<size_t>((ms * (kRate / 100) + 5) / 10);
}

double dbfs(double level) {
	return level > 0.0 ? std::max(kFloorDbfs, 20.0 * std::log10(level / 2147483648.0)) : kFloorDbfs;
}

double rmsDbfs(const int32_t* audio, size_t from, size_t to) {
	if (to <= from) {
		return kFloorDbfs;
	}
	double sum = 0.0;
	for (size_t i = from * 2; i < to * 2; ++i) {
		const double s = static_cast<double>(audio[i]);
		sum += s * s;
	}
	return dbfs(std::sqrt(sum / static_cast<double>((to - from) * 2)));
}

} // namespace

PlayScript playabilityScript(double releaseS) {
	struct Step {
		std::vector<uint8_t> notes;
		long long heldMs;
	};
	const Step steps[] = {{{48}, 1000}, {{72}, 1000}, {{60, 64, 67}, 2000}};
	constexpr long long kLeadInMs = 500;
	constexpr long long kReleaseMs = 1500;
	const long long afterReleaseMs = std::llround((releaseS + kSilenceAfterReleaseS) * 1000.0);
	const long long tailMs = std::max(std::llround(kMinTailS * 1000.0), afterReleaseMs);

	PlayScript s;
	size_t at = waitFrames(kLeadInMs);
	for (size_t i = 0; i < std::size(steps); ++i) {
		const size_t on = at;
		for (uint8_t n : steps[i].notes) {
			s.events.push_back(NoteEvent{on, true, n});
		}
		at += waitFrames(steps[i].heldMs);
		for (uint8_t n : steps[i].notes) {
			s.events.push_back(NoteEvent{at, false, n});
		}
		s.held.push_back(HeldNote{on, at});
		const bool last = i + 1 == std::size(steps);
		if (last) {
			s.silenceEnd = at + waitFrames(afterReleaseMs);
		}
		at += waitFrames(last ? tailMs : kReleaseMs);
	}
	s.frames = at;
	return s;
}

PlayScript kitPlayabilityScript(size_t drums, double releaseS) {
	constexpr long long kLeadInMs = 500;
	constexpr long long kHoldMs = 250;    // tools/parity/script.py KIT_HOLD_MS
	constexpr long long kSpacingMs = 500; // KIT_SPACING_MS
	const long long afterReleaseMs = std::llround((releaseS + kSilenceAfterReleaseS) * 1000.0);
	const long long tailMs = std::max(std::llround(kMinTailS * 1000.0), afterReleaseMs);

	PlayScript s;
	size_t at = waitFrames(kLeadInMs);
	for (size_t i = 0; i < drums; ++i) {
		const uint8_t note = static_cast<uint8_t>(36 + i);
		const size_t on = at;
		s.events.push_back(NoteEvent{on, true, note});
		at += waitFrames(kHoldMs);
		s.events.push_back(NoteEvent{at, false, note});
		s.held.push_back(HeldNote{on, at});
		if (i + 1 == drums) {
			s.silenceEnd = at + waitFrames(afterReleaseMs);
			at += waitFrames(tailMs);
		}
		else {
			at += waitFrames(kSpacingMs - kHoldMs);
		}
	}
	s.frames = drums == 0 ? at + waitFrames(tailMs) : at;
	if (drums == 0) {
		s.silenceEnd = s.frames;
	}
	return s;
}

Metrics measure(const PlayScript& script, const int32_t* audio, size_t frames) {
	Metrics m;
	const size_t n = std::min(frames, script.frames);
	int64_t peak = 0;
	for (size_t i = 0; i < n * 2; ++i) {
		const int64_t s = audio[i];
		peak = std::max(peak, s < 0 ? -s : s);
	}
	m.peakDbfs = dbfs(static_cast<double>(peak));

	double sum = 0.0;
	size_t count = 0;
	m.minNoteRmsDbfs = 0.0;
	for (const HeldNote& h : script.held) {
		const size_t to = std::min(h.to, n);
		for (size_t i = h.from * 2; i < to * 2; ++i) {
			const double s = static_cast<double>(audio[i]);
			sum += s * s;
		}
		count += to > h.from ? (to - h.from) * 2 : 0;
		m.minNoteRmsDbfs = std::min(m.minNoteRmsDbfs, rmsDbfs(audio, h.from, to));
	}
	m.rmsDbfs = count > 0 ? dbfs(std::sqrt(sum / static_cast<double>(count))) : kFloorDbfs;

	const size_t window = waitFrames(std::llround(kSilenceWindowS * 1000.0));
	const size_t end = std::min(script.silenceEnd, n);
	m.tailRmsDbfs = rmsDbfs(audio, end > window ? end - window : 0, end);
	return m;
}

std::vector<std::string> failedRules(const Metrics& m, const Template& t) {
	std::vector<std::string> out;
	if (m.peakDbfs > kPeakMaxDbfs) {
		out.emplace_back("peak");
	}
	if (std::fabs(m.rmsDbfs - t.rmsDb) > kRmsToleranceDb) {
		out.emplace_back("rms");
	}
	if (m.minNoteRmsDbfs <= kSoundMinDbfs) {
		out.emplace_back("sound");
	}
	if (m.tailRmsDbfs >= kSilenceMaxDbfs) {
		out.emplace_back("silence");
	}
	return out;
}

std::vector<std::string> failedCaps(const Template& t, const std::vector<core::SettingValue>& values) {
	std::vector<std::string> out;
	for (const Cap& c : t.caps) {
		for (const core::SettingValue& v : values) {
			if (v.name == c.name && !v.value.isText && v.value.number > c.max) {
				out.push_back(std::string("cap ") + c.name);
			}
		}
	}
	return out;
}

} // namespace deluge::engine::roll
