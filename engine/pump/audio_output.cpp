// The portable half of the audio output: `--audio` parsing, the backend choice, the null backend (E21, spec §3.8).
#include "pump/audio_output.h"

#include "pump/coreaudio_output.h"
#include "pump/wav_capture.h"

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <mutex>
#include <thread>

namespace deluge::engine::pump {

namespace {

bool fail(std::string* err, const std::string& msg) {
	if (err != nullptr) {
		*err = msg;
	}
	return false;
}

// The null backend: a timer thread pulls `periodFrames` at the device rate and drops them, or captures them.
class NullOutput : public AudioOutput {
public:
	NullOutput(Mixer& mixer, OutputOptions options) : mixer_(mixer), options_(std::move(options)) {
		if (options_.periodFrames == 0) {
			options_.periodFrames = 256;
		}
	}
	~NullOutput() override { stop(); }

	bool start(std::string* err) override {
		if (thread_.joinable()) {
			return true;
		}
		if (!options_.capturePath.empty() && !capture_.open(options_.capturePath, kSampleRate, err)) {
			return false;
		}
		stopping_ = false;
		thread_ = std::thread([this] { run(); });
		return true;
	}

	void stop() override {
		{
			std::lock_guard<std::mutex> lock(mutex_);
			stopping_ = true;
		}
		wake_.notify_all();
		if (thread_.joinable()) {
			thread_.join();
		}
		std::string err;
		if (!capture_.close(&err)) {
			report(err);
		}
	}

	uint64_t lateWakes() const override { return resyncs_.load(std::memory_order_relaxed); }

	std::string description() const override {
		return options_.capturePath.empty() ? "null" : "null (capture " + options_.capturePath + ")";
	}

private:
	void report(const std::string& msg) {
		if (options_.onError) {
			options_.onError(msg);
		}
	}

	void run() {
		using Clock = std::chrono::steady_clock;
		const size_t period = options_.periodFrames;
		// Like a device's IO thread. If the OS refuses, the late-wake resync below still keeps the rate.
		(void)makeThreadRealtime(period);
		std::vector<int32_t> buf(period * kChannels);
		Clock::time_point t0 = Clock::now();
		uint64_t pulled = 0;
		bool capturing = !options_.capturePath.empty();
		std::unique_lock<std::mutex> lock(mutex_);
		while (!stopping_) {
			lock.unlock();
			// Like a device: take the next buffer, then wait until it has played.
			mixer_.pull(buf.data(), period);
			pulled += period;
			if (capturing) {
				std::string err;
				if (!capture_.append(buf.data(), period, &err)) {
					capturing = false;
					report(err);
				}
			}
			auto deadline = t0 + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(
			                         static_cast<double>(pulled) / static_cast<double>(kSampleRate)));
			// Woken more than a period late (a loaded machine, a VM): a device would have played on, so start the
			// schedule again from now. Catching up instead would pull the missed periods back to back, a burst
			// faster than any device, and drain the FIFO behind it in no time.
			const auto periodTime = std::chrono::duration_cast<Clock::duration>(
			    std::chrono::duration<double>(static_cast<double>(period) / static_cast<double>(kSampleRate)));
			const Clock::time_point now = Clock::now();
			if (now > deadline + periodTime) {
				t0 += now - deadline;
				deadline = now;
				resyncs_.fetch_add(1, std::memory_order_relaxed);
			}
			lock.lock();
			wake_.wait_until(lock, deadline, [this] { return stopping_; });
		}
	}

	Mixer& mixer_;
	OutputOptions options_;
	WavCapture capture_;
	std::thread thread_;
	std::mutex mutex_;
	std::condition_variable wake_;
	bool stopping_ = false;
	std::atomic<uint64_t> resyncs_{0};
};

} // namespace

bool parseAudioSpec(std::string_view text, AudioSpec* out, std::string* err) {
	if (text.empty()) {
		return fail(err, "--audio needs a value: null, default or an output's name");
	}
	AudioSpec spec;
	if (text == "null") {
		spec.kind = AudioSpec::Kind::Null;
	}
	else if (text == "default") {
		spec.kind = AudioSpec::Kind::Default;
	}
	else {
		spec.kind = AudioSpec::Kind::Named;
		spec.name = std::string(text);
	}
	*out = std::move(spec);
	return true;
}

std::string describe(const AudioSpec& spec) {
	switch (spec.kind) {
	case AudioSpec::Kind::Null:
		return "null";
	case AudioSpec::Kind::Default:
		return "default";
	case AudioSpec::Kind::Named:
		return spec.name;
	}
	return "?";
}

std::unique_ptr<AudioOutput> makeNullOutput(Mixer& mixer, const OutputOptions& options) {
	return std::make_unique<NullOutput>(mixer, options);
}

std::unique_ptr<AudioOutput> openOutput(const AudioSpec& spec, Mixer& mixer, const OutputOptions& options,
                                        std::string* err) {
	if (spec.kind == AudioSpec::Kind::Null) {
		return makeNullOutput(mixer, options);
	}
	if (!options.capturePath.empty()) {
		fail(err, "--capture works only with --audio null");
		return nullptr;
	}
	return makeCoreAudioOutput(spec, mixer, options, err);
}

bool OutputListTracker::update(const std::vector<OutputDevice>& list) {
	if (seen_ && list == last_) {
		return false;
	}
	seen_ = true;
	last_ = list;
	return true;
}

} // namespace deluge::engine::pump
