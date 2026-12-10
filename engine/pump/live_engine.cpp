#include "pump/live_engine.h"

namespace deluge::engine::pump {

bool LiveEngine::boot(Pump& pump, std::string* err) {
	if (!setup_(engine_, err)) {
		return false;
	}
	engine_.setFrameSink([&pump](const int32_t* frame) { pump.deliver(frame); });
	engine_.setHostTask([this, &pump] {
		pump.runCommand();
		if (onTurn_) {
			onTurn_();
		}
	});
	return true;
}

void LiveEngine::run(size_t frames) {
	engine_.render(nullptr, frames);
}

bool LiveEngine::midi(const uint8_t* bytes, size_t len, bool external) {
	return engine_.midi(bytes, len, external);
}

void LiveEngine::reportHang() {
	core::Engine::freeze("HANG");
}

} // namespace deluge::engine::pump
