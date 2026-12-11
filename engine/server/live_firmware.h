// The live firmware as serve's live handlers see it (E12, E44, E45): LiveFirmware and the values it takes and gives.
// Portable: no firmware or Apple headers (serve's implementation: engine/cli/serve_live.cpp).
#pragma once

#include "core/engine.h"
#include "core/piece_render.h"

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace deluge::engine::server {

struct LiveBinding {
	uint32_t channel = 0; // 1 to 16
	std::string path;
};

struct LiveBindingResult {
	uint32_t channel = 0;
	bool ok = false;
	std::string error; // why it failed; or, when ok, a missing sample it plays without
};

// A SetSetup: the bindings, the FX song (E36, spec §5; empty: None) and the editor channel (E44, spec-v2 §5.2: 0 Auto,
// 1 to 16 that channel).
struct LiveSetup {
	std::vector<LiveBinding> bindings;
	std::string fxSong;
	uint32_t editorChannel = 0;
};

struct LiveFxSongResult {
	bool ok = true;
	std::string error; // why it didn't read (the blank song's defaults apply)
};

struct LiveSetupResult {
	bool refused = false; // refused as a whole (each binding says why): nothing changed
	std::vector<LiveBindingResult> bindings;
	LiveFxSongResult fxSong;
	uint32_t editorChannel = 0;     // where the Editor sound listens (1 to 16; 0: none, all 16 bound)
	bool editorAllChannels = false; // Auto with an empty Setup: every external channel plays it
};

struct LiveStats {
	uint32_t voices = 0;
	float cpuLoad = 0.0f; // the engine thread's busy share of wall time since the last call, 0 to 1
	uint64_t underruns = 0;
};

struct LiveFreeze {
	std::string code; // the firmware's code (E380 ...), or HANG
	std::string message;
	std::string loaded;
};

enum class BootResult {
	Ok,
	Failed,        // before the firmware started (no card image, say): a later SetCard tries again
	FailedForGood, // once the firmware had started: it can't boot again in this process, so serve must restart
};

// The firmware running in real time (serve: core::Engine on the pump's engine thread, in the output's mixer).
class LiveFirmware {
public:
	virtual ~LiveFirmware() = default;
	// Set before boot. Called on the freezing thread (the engine thread, or the watchdog's for a HANG) just before the
	// process exits with status 70.
	virtual void setOnFreeze(std::function<void(const LiveFreeze&)> onFreeze) = 0;
	// Boots on `cardFolder` and starts playing into the mix. Blocks (the card image may build). The firmware boots
	// once per process: after Ok or FailedForGood, never again.
	virtual BootResult boot(const std::string& cardFolder, std::string* err) = 0;
	// After boot. Run on the engine thread one at a time; `done` is called there with the outcome. It must only hand
	// the outcome on (no I/O, no waiting).
	virtual void setSetup(const LiveSetup& setup, std::function<void(LiveSetupResult)> done) = 0;
	// `channel`: the channel the audition played on (spec-v2 §5.2: the highest with neither a binding nor the editor).
	virtual void audition(const std::string& path, uint8_t note, uint8_t velocity, uint32_t ms,
	                      std::function<void(bool ok, std::string error, uint32_t channel)> done) = 0;
	// After boot (E19, spec §6.6). Unloads the Setup and plays `piece` in Perform with a render's lines (its length and
	// entry text are the firmware's to fill). `done` on the engine thread once the Piece plays (gen_start), or with why
	// it doesn't; after a failure, leavePiece() tidies up. Only while no Piece plays.
	virtual void playPiece(const core::PieceRequest& piece, std::function<void(bool ok, std::string error)> done) = 0;
	// After boot. Leaves Perform (done at once when the firmware isn't in it). `done` on the engine thread once it has
	// left, or with why it couldn't. The Setup stays unloaded: setSetup() loads it again.
	virtual void leavePiece(std::function<void(bool ok, std::string error)> done) = 0;
	// After boot, like setSetup: the Editor sound (E44, spec-v2 §5), core::Engine's openSound, closeSound and edit.
	virtual void openSound(const core::OpenSoundRequest& request, std::function<void(core::SoundState)> done) = 0;
	virtual void closeSound(std::function<void(bool ok, std::string error)> done) = 0;
	virtual void edit(const core::EditRequest& request, std::function<void(core::EditResult)> done) = 0;
	// After boot, like setSetup (E52): core::Engine's editKit, the Editor Kit's drum list.
	virtual void editKit(const core::EditKitRequest& request, std::function<void(core::KitChangeResult)> done) = 0;
	// After boot, like editKit (E58): core::Engine's sliceSample, the slicer on the Editor Kit.
	virtual void sliceSample(const core::SliceRequest& request, std::function<void(core::KitChangeResult)> done) = 0;
	// After boot, like setSetup (E54): core::Engine's loadDx7Patch, a .syx bank's voice into a DX7 oscillator.
	virtual void loadDx7Patch(const core::Dx7LoadRequest& request, std::function<void(core::EditResult)> done) = 0;
	// After boot, like setSetup (E51): the Editor sound as the Engine reads it now (core::Engine::soundState: values,
	// cables, hidden Settings, options); ok false with no sound open.
	virtual void soundState(std::function<void(core::SoundState)> done) = 0;
	// After boot, like setSetup: the overlay writer (core::Engine::writeSound) to `overlayPath`, with the bytes it read
	// back.
	virtual void writeSound(const std::string& overlayPath,
	                        std::function<void(bool ok, std::string xml, std::string error)> done) = 0;
	// After boot (E45, spec-v2 §6.3): the files of the card image it booted on, as that image's manifest has them.
	virtual std::vector<core::CardFile> bootedCardFiles() = 0;
	// After boot, like setSetup (E45): core::Engine's writeCardFile (a late file's bytes into the overlay at `path`)
	// and nameSound (the Editor sound takes a saved file's name and path, spec-v2 §6.1 step 4).
	virtual void putCardFile(const std::string& path, std::string bytes,
	                         std::function<void(bool ok, std::string error)> done) = 0;
	virtual void nameSound(const std::string& name, const std::string& sourcePath,
	                       std::function<void(bool ok, std::string error)> done) = 0;
	// After boot, from the protocol thread: a Note for the editor (`Note` on channel 0, spec-v2 §5.2). False: dropped.
	virtual bool editorNote(bool on, uint8_t note, uint8_t velocity) = 0;
	// After boot. The MIDI input's bytes, from its receive thread (one producer; real-time safe). False: dropped.
	virtual bool midiIn(const uint8_t* bytes, size_t len) = 0;
	// After boot. One Note message as 3 MIDI bytes, from the protocol thread. False: dropped.
	virtual bool note(const uint8_t bytes[3]) = 0;
	// After boot, from the protocol thread.
	virtual LiveStats stats() = 0;
	// Stops the firmware playing (after boot, or not booted: nothing). Idempotent.
	virtual void stop() = 0;
};

} // namespace deluge::engine::server
