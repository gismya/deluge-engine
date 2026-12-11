// serve's live firmware (E12, spec §3.8): core::Engine on the pump's engine thread, playing into serve's Mixer
// beside the Render player. The LiveHandler (engine/server) drives it through server::LiveFirmware; this is the one
// place serve meets the firmware.
#pragma once

#include "core/engine.h"
#include "core/live_piece.h"
#include "pump/live_engine.h"
#include "pump/mixer.h"
#include "pump/pump.h"
#include "server/live_handler.h"

#include <atomic>
#include <chrono>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>

namespace deluge::engine::cli {

struct ServeLiveOptions {
	std::string cardCacheDir; // `serve --card-cache`
	// Tests (`serve --test-freeze-note N`, `--test-stall-note N`): a Note on with this note number freezes the
	// firmware on the engine thread (code TEST), or stalls the engine thread so the watchdog reports HANG. -1: off.
	int testFreezeNote = -1;
	int testStallNote = -1;
	// `serve --fifo FRAMES` (tests): the pump's FIFO target (spec §3.8's default 512). CI's macOS runner wakes threads
	// up to ~28 ms late, longer than 512 frames last (docs/implementation-notes.md, E8).
	size_t fifoTargetFrames = 512;
	// `serve --test-boot-gate FILE` (tests): the first boot waits until FILE exists, as a big card image build would
	// (E24: a card change during it must restart serve with its Heartbeats going); after 60 s the boot fails. Empty: off.
	std::string testBootGate;
};

class ServeLive final : public server::LiveFirmware {
public:
	ServeLive(pump::Mixer& mixer, ServeLiveOptions options);
	~ServeLive() override;

	void setOnFreeze(std::function<void(const server::LiveFreeze&)> onFreeze) override;
	server::BootResult boot(const std::string& cardFolder, std::string* err) override;
	void setSetup(const server::LiveSetup& setup, std::function<void(server::LiveSetupResult)> done) override;
	void audition(const std::string& path, uint8_t note, uint8_t velocity, uint32_t ms,
	              std::function<void(bool ok, std::string error, uint32_t channel)> done) override;
	void openSound(const core::OpenSoundRequest& request, std::function<void(core::SoundState)> done) override;
	void closeSound(std::function<void(bool ok, std::string error)> done) override;
	void edit(const core::EditRequest& request, std::function<void(core::EditResult)> done) override;
	void editKit(const core::EditKitRequest& request, std::function<void(core::KitChangeResult)> done) override;
	void sliceSample(const core::SliceRequest& request, std::function<void(core::KitChangeResult)> done) override;
	void loadDx7Patch(const core::Dx7LoadRequest& request, std::function<void(core::EditResult)> done) override;
	void soundState(std::function<void(core::SoundState)> done) override;
	void writeSound(const std::string& overlayPath,
	                std::function<void(bool ok, std::string xml, std::string error)> done) override;
	std::vector<core::CardFile> bootedCardFiles() override;
	void putCardFile(const std::string& path, std::string bytes,
	                 std::function<void(bool ok, std::string error)> done) override;
	void nameSound(const std::string& name, const std::string& sourcePath,
	               std::function<void(bool ok, std::string error)> done) override;
	bool editorNote(bool on, uint8_t note, uint8_t velocity) override;
	void playPiece(const core::PieceRequest& piece, std::function<void(bool ok, std::string error)> done) override;
	void leavePiece(std::function<void(bool ok, std::string error)> done) override;
	bool midiIn(const uint8_t* bytes, size_t len) override;
	bool note(const uint8_t bytes[3]) override;
	server::LiveStats stats() override;
	void stop() override;
	// After boot: one line of how the live firmware kept up since it booted (engine load, the longest wait for room
	// in the FIFO, underruns, real-time class), for serve's log at exit. Empty when it never booted.
	std::string summary() const;

private:
	pump::Mixer& mixer_;
	ServeLiveOptions options_;
	core::Engine engine_;
	std::unique_ptr<pump::LiveEngine> live_;
	std::unique_ptr<pump::Pump> pump_;
	std::atomic<pump::Pump*> running_{nullptr}; // set once booted, cleared by stop()
	std::mutex freezeMutex_;
	std::function<void(const server::LiveFreeze&)> onFreeze_;
	std::atomic<int32_t> voices_{0};
	// Engine thread only (E19): the live Piece, moved on at each host-task turn, and who waits for its start or leave.
	core::LivePiece piece_{engine_};
	std::function<void(bool ok, std::string error)> pieceDone_;
	std::mutex statsMutex_;
	std::chrono::steady_clock::time_point statsAt_;
	std::chrono::steady_clock::time_point bootedAt_;
	uint64_t bootedWaitNs_ = 0;
	uint64_t statsWaitNs_ = 0;
};

} // namespace deluge::engine::cli
