// The live Engine behind the pump (E8, spec §3.8): core::Engine as a PumpEngine. The one place the pump meets the
// firmware; linked as `engine_live` (engine_pump + engine_core), so engine_pump and its tests stay firmware-free.
#pragma once

#include "core/engine.h"
#include "pump/pump.h"

#include <functional>
#include <string>

namespace deluge::engine::pump {

class LiveEngine : public PumpEngine {
public:
	// `setup` runs on the engine thread before anything plays: boot the Engine, load what it plays. Frames start to
	// flow into the pump only after it returns true.
	using Setup = std::function<bool(core::Engine& engine, std::string* err)>;

	LiveEngine(core::Engine& engine, Setup setup) : engine_(engine), setup_(std::move(setup)) {}

	bool boot(Pump& pump, std::string* err) override;
	void run(size_t frames) override;
	void midi(const uint8_t* bytes, size_t len) override;

	// The watchdog's action: a freeze with code HANG, then exit 70 (core::Engine::freeze).
	[[noreturn]] static void reportHang();

private:
	core::Engine& engine_;
	Setup setup_;
};

} // namespace deluge::engine::pump
