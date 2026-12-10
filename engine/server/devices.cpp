#include "server/devices.h"

namespace deluge::engine::server {

void DevicesReporter::setAudioOutputs(std::vector<std::string> names) {
	std::lock_guard<std::mutex> lock(mutex_);
	if (names == audio_) {
		return;
	}
	audio_ = std::move(names);
	sendLocked();
}

void DevicesReporter::setMidiInputs(std::vector<std::string> names) {
	std::lock_guard<std::mutex> lock(mutex_);
	if (names == midi_) {
		return;
	}
	midi_ = std::move(names);
	sendLocked();
}

void DevicesReporter::setDelugePorts(std::vector<std::string> names) {
	std::lock_guard<std::mutex> lock(mutex_);
	if (names == deluge_) {
		return;
	}
	deluge_ = std::move(names);
	sendLocked();
}

void DevicesReporter::start(MessageSender& sender) {
	std::lock_guard<std::mutex> lock(mutex_);
	sender_ = &sender;
	sendLocked();
}

void DevicesReporter::stop() {
	std::lock_guard<std::mutex> lock(mutex_);
	sender_ = nullptr;
}

std::vector<std::string> DevicesReporter::audioOutputs() const {
	std::lock_guard<std::mutex> lock(mutex_);
	return audio_;
}

std::vector<std::string> DevicesReporter::midiInputs() const {
	std::lock_guard<std::mutex> lock(mutex_);
	return midi_;
}

std::vector<std::string> DevicesReporter::delugePorts() const {
	std::lock_guard<std::mutex> lock(mutex_);
	return deluge_;
}

void DevicesReporter::sendLocked() {
	if (sender_ == nullptr) {
		return;
	}
	proto::FromEngine out;
	auto* devices = out.mutable_devices();
	for (const std::string& name : audio_) {
		devices->add_audio_outputs(name);
	}
	for (const std::string& name : midi_) {
		devices->add_midi_inputs(name);
	}
	for (const std::string& name : deluge_) {
		devices->add_deluge_ports(name);
	}
	sender_->send(out);
}

} // namespace deluge::engine::server
