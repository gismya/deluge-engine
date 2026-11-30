#include "pump/output_switch.h"

#include <algorithm>

namespace deluge::engine::pump {

namespace {

bool sameSpec(const AudioSpec& a, const AudioSpec& b) {
	return a.kind == b.kind && (a.kind != AudioSpec::Kind::Named || a.name == b.name);
}

AudioSpec defaultOutput() {
	AudioSpec spec;
	spec.kind = AudioSpec::Kind::Default;
	return spec;
}

// The device `spec` names in `list` (by name first, then UID, as openOutput matches), or null.
const OutputDevice* findOutput(const AudioSpec& spec, const std::vector<OutputDevice>& list) {
	for (const OutputDevice& d : list) {
		if (d.name == spec.name) {
			return &d;
		}
	}
	for (const OutputDevice& d : list) {
		if (d.uid == spec.name) {
			return &d;
		}
	}
	return nullptr;
}

} // namespace

bool outputPresent(const AudioSpec& spec, const std::vector<OutputDevice>& list) {
	return spec.kind != AudioSpec::Kind::Named || findOutput(spec, list) != nullptr;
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
	if (out_ && sameSpec(spec, chosen_) && sameSpec(spec, active_)) {
		return true; // already playing it
	}
	chosen_ = spec; // even if it fails now: an output plugged in later is opened then (outputsChanged)
	if (openLocked(spec, err)) {
		return true;
	}
	if (spec.kind != AudioSpec::Kind::Default) {
		std::string ignored;
		openLocked(defaultOutput(), &ignored);
	}
	return false;
}

std::string OutputSwitch::outputsChanged(const std::vector<OutputDevice>& list) {
	std::lock_guard<std::mutex> lock(mutex_);
	if (pinned_ || chosen_.kind != AudioSpec::Kind::Named) {
		return "";
	}
	const OutputDevice* listed = findOutput(chosen_, list);
	const bool onChosen = out_ && sameSpec(active_, chosen_);
	std::string err;
	if (listed == nullptr && onChosen) {
		if (openLocked(defaultOutput(), &err)) {
			return "audio output '" + chosen_.name + "' went away: playing to the system default output";
		}
		return "audio output '" + chosen_.name + "' went away, and the system default output failed: " + err;
	}
	// Back, or there all along under a new device ID while the old one plays nowhere (#83): open it.
	const bool stale = onChosen && listed != nullptr && out_->deviceId() != 0 && listed->id != 0
	                   && listed->id != out_->deviceId();
	if (listed != nullptr && (!onChosen || stale)) {
		if (!openLocked(chosen_, &err)) {
			std::string ignored;
			openLocked(defaultOutput(), &ignored);
			return "audio output '" + chosen_.name + "' came back but failed to start: " + err;
		}
	}
	return "";
}

uint64_t OutputSwitch::lateWakes() const {
	std::lock_guard<std::mutex> lock(mutex_);
	return out_ ? out_->lateWakes() : 0;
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
