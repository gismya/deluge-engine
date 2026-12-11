// The playability script, measurements and rules (E49). See metrics.h.
#include "roll/metrics.h"

#include <algorithm>
#include <cmath>
#include <complex>
#include <numbers>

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

namespace {

using Complex = std::complex<double>;

// An in-place iterative radix-2 FFT (`x.size()` a power of 2), as tools/parity/dsp.py's.
void fft(std::vector<Complex>& x) {
	const size_t n = x.size();
	for (size_t i = 1, j = 0; i < n; ++i) {
		size_t bit = n >> 1;
		for (; (j & bit) != 0; bit >>= 1) {
			j ^= bit;
		}
		j ^= bit;
		if (i < j) {
			std::swap(x[i], x[j]);
		}
	}
	for (size_t size = 2; size <= n; size <<= 1) {
		const double angle = -2.0 * std::numbers::pi / static_cast<double>(size);
		for (size_t start = 0; start < n; start += size) {
			for (size_t k = 0; k < size / 2; ++k) {
				const Complex w = std::polar(1.0, angle * static_cast<double>(k));
				const Complex p = x[start + k];
				const Complex q = w * x[start + k + size / 2];
				x[start + k] = p + q;
				x[start + k + size / 2] = p - q;
			}
		}
	}
}

// 10 log10 of a mean square at full scale 1, floored as parity's db_power.
double dbPower(double p) {
	return p > 1e-15 ? 10.0 * std::log10(p) : -150.0;
}

double sample(const int32_t* audio, size_t i) {
	return static_cast<double>(audio[i]) / 2147483648.0;
}

} // namespace

std::vector<Band> thirdOctaveBands(const int32_t* audio, size_t frames, size_t from, size_t to) {
	constexpr size_t n = kSpectrumFft;
	constexpr double rate = kRate;
	const size_t a = from;
	const size_t b = std::min(to, frames);
	const size_t length = b > a ? b - a : 0;
	size_t frame = 0;
	std::vector<size_t> starts;
	if (length >= n) {
		frame = n;
		for (size_t s = a; s + n <= b; s += n / 2) {
			starts.push_back(s);
		}
	}
	else if (length > 0) {
		frame = length;
		starts.push_back(a);
	}
	std::vector<double> power(n / 2 + 1, 0.0);
	if (frame > 0) {
		std::vector<double> window(frame);
		double norm = 0.0;
		for (size_t i = 0; i < frame; ++i) {
			window[i] = 0.5 - 0.5 * std::cos(2.0 * std::numbers::pi * static_cast<double>(i) / static_cast<double>(frame));
			norm += window[i] * window[i];
		}
		norm *= static_cast<double>(n);
		std::vector<Complex> z(n);
		for (const size_t s : starts) {
			std::fill(z.begin(), z.end(), Complex{});
			for (size_t i = 0; i < frame; ++i) {
				z[i] = Complex(sample(audio, (s + i) * 2) * window[i], sample(audio, (s + i) * 2 + 1) * window[i]);
			}
			fft(z);
			// |L_k|^2 + |R_k|^2 from the FFT of left + i right (parity's stereo_fft_powers).
			for (size_t k = 0; k <= n / 2; ++k) {
				power[k] += (std::norm(z[k]) + std::norm(z[(n - k) % n])) / 2.0;
			}
		}
		for (double& p : power) {
			p /= static_cast<double>(starts.size()) * norm;
		}
	}
	const double step = rate / static_cast<double>(n);
	std::vector<Band> out;
	for (int k = -16; k < -16 + static_cast<int>(kBandCount); ++k) {
		Band band;
		band.hz = 1000.0 * std::pow(2.0, k / 3.0);
		const double lo = band.hz * std::pow(2.0, -1.0 / 6.0);
		const double hi = band.hz * std::pow(2.0, 1.0 / 6.0);
		band.judged = frame > 0 && hi - lo >= 2.0 * rate / static_cast<double>(frame) && hi < rate / 2.0;
		if (band.judged) {
			const size_t k0 = static_cast<size_t>(std::ceil(lo / step));
			const size_t k1 = std::min(static_cast<size_t>(std::ceil(hi / step)), power.size());
			double sum = 0.0;
			for (size_t i = k0; i < k1; ++i) {
				sum += power[i];
			}
			band.db = dbPower(sum);
		}
		out.push_back(band);
	}
	return out;
}

std::vector<NoteMetrics> measureNotes(const PlayScript& script, const int32_t* audio, size_t frames) {
	const size_t n = std::min(frames, script.frames);
	std::vector<NoteMetrics> out;
	for (size_t i = 0; i < script.held.size(); ++i) {
		NoteMetrics m;
		m.on = std::min(script.held[i].from, n);
		m.off = std::min(script.held[i].to, n);
		m.end = i + 1 < script.held.size() ? std::min(script.held[i + 1].from, n) : n;
		for (const NoteEvent& e : script.events) {
			if (e.on && e.frame == script.held[i].from) {
				m.pitches.push_back(e.note);
			}
		}
		m.levelDbfs = rmsDbfs(audio, m.on, m.end);
		int64_t peak = 0;
		for (size_t f = m.on * 2; f < m.end * 2; ++f) {
			const int64_t s = audio[f];
			peak = std::max(peak, s < 0 ? -s : s);
		}
		m.peakDbfs = dbfs(static_cast<double>(peak));
		for (size_t w = m.on; w + kEnvelopeWindow <= m.end; w += kEnvelopeWindow) {
			m.envelopeDbfs.push_back(rmsDbfs(audio, w, w + kEnvelopeWindow));
		}
		// The attack: the held part's windows.
		const size_t heldWindows = std::min(m.envelopeDbfs.size(), (m.off - m.on) / kEnvelopeWindow);
		double loudest = kFloorDbfs;
		for (size_t w = 0; w < heldWindows; ++w) {
			loudest = std::max(loudest, m.envelopeDbfs[w]);
		}
		for (size_t w = 0; w < heldWindows; ++w) {
			if (m.envelopeDbfs[w] >= loudest - kAttackWithinDb) {
				m.attackS = static_cast<double>((w + 1) * kEnvelopeWindow) / kRate;
				break;
			}
		}
		// The release: from the note-off, windows of 10 ms until kReleaseDropDb below the 50 ms before it.
		const double atOff = rmsDbfs(audio, m.off > kReleaseLevelFrames ? m.off - kReleaseLevelFrames : 0, m.off);
		double segmentLoudest = kFloorDbfs;
		for (const double e : m.envelopeDbfs) {
			segmentLoudest = std::max(segmentLoudest, e);
		}
		if (atOff >= segmentLoudest - kDecayedBelowDb && atOff > kFloorDbfs) {
			for (size_t w = m.off; w + kEnvelopeWindow <= m.end; w += kEnvelopeWindow) {
				if (rmsDbfs(audio, w, w + kEnvelopeWindow) <= atOff - kReleaseDropDb) {
					m.hasRelease = true;
					m.releaseS = static_cast<double>(w + kEnvelopeWindow - m.off) / kRate;
					break;
				}
			}
		}
		m.bands = thirdOctaveBands(audio, n, m.on, m.off);
		out.push_back(std::move(m));
	}
	return out;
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
