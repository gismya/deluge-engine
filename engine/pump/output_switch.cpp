#include "pump/output_switch.h"

#include <algorithm>

namespace deluge::engine::pump {

bool outputPresent(const AudioSpec& spec, const std::vector<OutputDevice>& list) {
	if (spec.kind != AudioSpec::Kind::Named) {
		return true;
	}
	return std::any_of(list.begin(), list.end(),
	                   [&](const OutputDevice& d) { return d.name == spec.name || d.uid == spec.name; });
}

OutputSwitch::OutputSwitch(AudioSpec initial, Opener open)
    : pinned_(initial.kind == AudioSpec::Kind::Null), open_(std::move(open)), chosen_(initial), active_(initial) {}

OutputSwitch::~OutputSwitch() {
	std::lock_guard<std::mutex> lock(mutex_);
	if (out_) {
		out_->stop();
		out_.reset();
	}
}

bool OutputSwitch::start(std::string* err) {
	std::lock_guard<std::mutex> lock(mutex_);
	return openLocked(chosen_, err);
}

bool OutputSwitch::openLocked(const AudioSpec& spec, std::string* err) {
	if (out_) {
		out_->stop(); // one backend pulls a Mixer at a time: the old one is done before the new one starts
		out_.reset();
	}
	std::unique_ptr<AudioOutput> next = open_(spec, err);
	if (!next || !next->start(err)) {
		return false;
	}
	out_ = std::move(next);
	active_ = spec;
	return true;
}

bool OutputSwitch::select(const AudioSpec& spec, std::string* err) {
	std::lock_guard<std::mutex> lock(mutex_);
	if (pinned_) {
		return true;
	}
	const AudioSpec before = active_;
	const bool wasRunning = out_ != nullptr;
	if (openLocked(spec, err)) {
		chosen_ = spec;
		return true;
	}
	// Back to what played; failing that, the default.
	std::string ignored;
	if (!(wasRunning && openLocked(before, &ignored)) && before.kind != AudioSpec::Kind::Default) {
		AudioSpec fallback;
		fallback.kind = AudioSpec::Kind::Default;
		openLocked(fallback, &ignored);
	}
	return false;
}

std::string OutputSwitch::outputsChanged(const std::vector<OutputDevice>& list) {
	std::lock_guard<std::mutex> lock(mutex_);
	if (pinned_ || chosen_.kind != AudioSpec::Kind::Named) {
		return "";
	}
	const bool present = outputPresent(chosen_, list);
	const bool onChosen = active_.kind == AudioSpec::Kind::Named && active_.name == chosen_.name && out_;
	std::string err;
	if (!present && onChosen) {
		AudioSpec fallback;
		fallback.kind = AudioSpec::Kind::Default;
		if (openLocked(fallback, &err)) {
			return "audio output '" + chosen_.name + "' went away: playing to the system default output";
		}
		return "audio output '" + chosen_.name + "' went away, and the system default output failed: " + err;
	}
	if (present && !onChosen) {
		openLocked(chosen_, &err); // back to the chosen output; on failure it stays where it was told to be
		if (!out_) {
			AudioSpec fallback;
			fallback.kind = AudioSpec::Kind::Default;
			std::string ignored;
			openLocked(fallback, &ignored);
			return "audio output '" + chosen_.name + "' came back but failed to start: " + err;
		}
	}
	return "";
}

bool OutputSwitch::running() const {
	std::lock_guard<std::mutex> lock(mutex_);
	return out_ != nullptr;
}

AudioSpec OutputSwitch::chosen() const {
	std::lock_guard<std::mutex> lock(mutex_);
	return chosen_;
}

AudioSpec OutputSwitch::active() const {
	std::lock_guard<std::mutex> lock(mutex_);
	return active_;
}

std::string OutputSwitch::description() const {
	std::lock_guard<std::mutex> lock(mutex_);
	return out_ ? out_->description() : "no output";
}

} // namespace deluge::engine::pump
