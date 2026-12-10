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

	// `onTurn` (may be empty) runs on the engine thread at each turn of the firmware's host task, after the command
	// queue's (never inside a command, nor inside another turn): serve's live Piece moves on there (E19).
	LiveEngine(core::Engine& engine, Setup setup, std::function<void()> onTurn = {})
	    : engine_(engine), setup_(std::move(setup)), onTurn_(std::move(onTurn)) {}

	bool boot(Pump& pump, std::string* err) override;
	void run(size_t frames) override;
	bool midi(const uint8_t* bytes, size_t len, bool external) override;

	// The watchdog's action: a freeze with code HANG, then exit 70 (core::Engine::freeze).
	[[noreturn]] static void reportHang();

private:
	core::Engine& engine_;
	Setup setup_;
	std::function<void()> onTurn_;
};

} // namespace deluge::engine::pump
