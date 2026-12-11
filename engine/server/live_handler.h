// `serve`'s live firmware (E12, spec §3.8, §5, §7.3, §7.4, §7.7): SetCard boots it, SetSetup, Note, Audition of a
// preset, the MIDI half of SetDevices; SetupApplied, MidiActivity, the MIDI half of Devices, Freeze, and the live
// numbers in Heartbeat. Capabilities `setups` and `audition`.
//
// - SetCard goes on to `next` (the PiecesHandler's helper builds the image and sends CardStatus, Catalog and Genres)
//   and boots the firmware on that card on the live thread. Both build the same card image; its build lock makes one
//   wait for the other. The firmware boots once per process (it is all globals): a SetCard naming another card once
//   it has booted gets ErrorReply{set_card} and calls LiveConfig::onRestart (serve stops and exits 75, and the GUI
//   restarts it, spec §7.7, then sends the new card again). Folders are compared as real paths: a trailing slash or a
//   symlink to the same folder is the same card. A boot that fails before the firmware starts (a missing folder) is
//   tried again on the next SetCard; one that fails after it started restarts serve the same way.
// - SetSetup and preset Auditions run on the live thread, one at a time, in the order they came: each is posted to the
//   engine thread (the pump's command queue, whose guard never starts one inside another, spec §3.8) and waited for.
//   The protocol thread never waits on the firmware, so Heartbeat goes on during a long load (spec §7.7).
// - Note goes to the firmware as MIDI bytes at once (LiveFirmware::note: the pump's second MIDI queue, so it never
//   breaks the MIDI input's single producer).
// - MIDI in: every input until SetDevices names some (spec §7.4), plus the virtual input. MidiActivity for a channel
//   whose channel-voice messages the firmware's MIDI queues took (from the inputs or Note; none before it runs), at
//   most one per channel per activityInterval.
// - Devices.midi_inputs: the list at connect, then each change; through the DevicesReporter, which the PlayerHandler
//   fills with the outputs.
// - A firmware freeze or a HANG: Freeze{code, message, loaded} just before the process exits with status 70.
// - PlayPiece and StopPiece (E19, spec §6.6), capability `play_live`: live-thread jobs like SetSetup. PlayPiece unloads
//   the Setup and plays the Piece in Perform (a Piece already playing is left first); it has no reply when it plays,
//   ErrorReply{play_piece} when it doesn't, and then the Setup loads again (SetupApplied). StopPiece leaves Perform and
//   loads the Setup again: SetupApplied with what loaded. StopPiece with no Piece playing does nothing. While a Piece
//   plays, a SetSetup only changes the Setup that comes back (its SetupApplied comes then), and a preset Audition
//   answers ErrorReply{audition}: both would load presets into the Piece's song. Notes and MIDI in go to the firmware.
//   A Setup refused as a whole (spec §7.4) changes nothing, the Setup a Piece's end loads included; one that comes back
//   refused after a Piece answers its refusal, and the last Setup applied loads again with no SetupApplied of its own
//   (the refusal's editor fields say where it put the editor).
// - The editor (E44, spec-v2 §5, §10.3), capability `editor`. OpenSound, CloseSound, Edit and GetSoundXml are live-thread
//   jobs in the same queue, so each runs after every command that came before it. **Every Edit gets exactly one reply,
//   in the order the Edits came:** SoundChanged{seq}, or ErrorReply{edit} for a refusal of the whole edit (no card, a
//   Piece playing live, no sound open, busy), decided when its turn comes, never early on the protocol thread; the job
//   queue has no limit, so no Edit is dropped. OpenSound answers SoundOpened (ok false when it doesn't load), or
//   ErrorReply{open_sound} with no card or while a Piece plays. CloseSound has no reply (one with nothing open does
//   nothing). GetSoundXml answers SoundXml now; the recovery copy goes out as SoundXml about recoveryDelay after the
//   last edit that changed something (spec-v2 §5.7). Both write _ENGINE/EDITOR.XML through the overlay writer.
//   SetSetup carries the editor channel, and SetupApplied where the editor listens. Note on channel 0 plays the Editor
//   sound (LiveFirmware::editorNote).
// - PlayPiece keeps the Editor sound (spec-v2 §5.8): it is written to _ENGINE/EDITOR.XML (sent as SoundXml when it had
//   edits the GUI's copy lacks), freed with the Setup, and opened again from those bytes after the Setup comes back,
//   with no SoundOpened (its values are the same, so the GUI's undo stays valid). A sound that won't load again sends
//   SoundOpened{ok false, engine_initiated true}, which answers no OpenSound. While the Piece plays, Edit and
//   OpenSound answer ErrorReply, GetSoundXml gives the kept bytes, and CloseSound drops them. A sound that can't be
//   written keeps the Piece from playing (ErrorReply{play_piece}).
// - SaveSound (E45, spec-v2 §6.1, §10.4), capability `save`: a live-thread job in the same queue, so it holds every Edit
//   before it. ErrorReply{save_sound} with no card, a Piece playing live or no sound open; otherwise SoundSaved. The
//   path checks (card_folder::checkSavePath) and `exists` (a file of that name in the card folder, without case, and
//   overwrite false) refuse with SoundSaved{ok false} before anything is written. Then the overlay writer writes the
//   sound to _ENGINE/SAVE.XML, card_folder::save copies those bytes into the card folder through a temporary file and
//   a rename, they go into the overlay at the file's path (only now: a failed save leaves the overlay as the folder
//   is), and the Editor sound takes the file's name and path. SoundSaved{path} names the file as the card has it
//   (a replaced file keeps its own case). Then the card image refreshes as a same-folder SetCard does: `next` gets
//   one, so its CardStatus, Catalog and Genres follow SoundSaved.
// - Try in a Piece (E47, spec-v2 §9), capability `try_in_piece`: a RenderPiece with an `editor` pick is a live-thread
//   job in the same queue, so it holds every Edit before it. Its editor picks become `xml{name, xml}` with the Editor
//   sound's name and the overlay writer's bytes (while a Piece plays, the bytes the sound left with), and it goes on to
//   `next` (the PiecesHandler) as an XML pick. With no sound open it answers RenderFailed{"no sound is open"}; a
//   CancelRender that finds it still queued answers RenderFailed{cancelled} at once, and its job then ends with no
//   reply. A second one with the id of one still queued is ErrorReply{render_piece}. Other RenderPieces and
//   CancelRenders go straight on. PlayPiece takes XML picks and refuses an editor pick (ErrorReply{play_piece}): the
//   Editor sound leaves while a Piece plays.
// - Area rolls (E50, spec-v2 §8.5): a Roll with an `area` is a live-thread job in the same queue, so it rolls the sound
//   every Edit before it made. Its turn writes the Editor sound with the overlay writer (while a Piece plays, the bytes
//   the sound left with) and hands the bytes to `roll` (the PiecesHandler), which runs the worker on them; with no
//   sound open it hands on none, and the PiecesHandler answers RollFailed{"no sound is open"}. Any newer Roll answers
//   one still queued RollFailed{cancelled} at once (the newest wins, as in the PiecesHandler), and its job then ends
//   with no reply. A Roll whose template or area is wrong, and every whole roll, go straight on to `next`.
// - Late files (E45, spec-v2 §6.3): before a command that names a card path reads it (OpenSound by path, SetSetup's
//   bindings and FX song, a preset Audition, PlayPiece's picks), a file the card folder has that the image the
//   firmware booted on lacks, or holds with another size or mtime, is copied into the overlay through FatFS. The
//   Engine's own saves count as in the image.
//
// Portable: no firmware or Apple headers. The firmware is behind LiveFirmware (serve: engine/cli/serve_live.cpp).
#pragma once

#include "core/engine.h"
#include "core/piece_render.h"
#include "pump/midi_in.h"
#include "server/card_folder.h"
#include "server/devices.h"
#include "server/handler.h"

#include <array>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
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

// MidiActivity's rate limit (spec §7.4: at most 10 a second per channel), apart from its clock so it can be tested
// with made-up times. One thread.
class ActivityThrottle {
public:
	using Clock = std::chrono::steady_clock;
	explicit ActivityThrottle(std::chrono::milliseconds interval) : interval_(interval) {}
	// `seen`: the channels (a bit each, 0-based) with MIDI since the last call. Returns the channels to report now:
	// each at most once per interval; one seen too soon waits for a later call (it isn't lost).
	uint32_t take(uint32_t seen, Clock::time_point now);

private:
	std::chrono::milliseconds interval_;
	std::array<Clock::time_point, 16> lastSent_{};
	std::array<bool, 16> everSent_{};
	uint32_t pending_ = 0;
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

struct LiveConfig {
	// The MIDI input backend (serve: pump::openMidiInput and pump::listMidiInputs). Empty: no MIDI input.
	std::function<std::unique_ptr<pump::MidiInput>(pump::MidiSink&, const pump::MidiInputOptions&, std::string*)>
	    openMidi;
	std::function<std::vector<pump::MidiInputDevice>(std::string*)> listMidi;
	std::string midiVirtualName = std::string(pump::kVirtualInputName);
	// Shared with the PlayerHandler, which reports the outputs and starts it on connect. Null: one of its own.
	std::shared_ptr<DevicesReporter> devices;
	// Spec §7.4: MidiActivity at most 10 a second per channel.
	std::chrono::milliseconds activityInterval{100};
	// An Audition of a preset with ms 0 plays its note this long. (A .wav with ms 0 plays to its end: PlayerHandler.)
	uint32_t defaultAuditionMs = 1000;
	// Spec-v2 §5.7: the recovery copy goes out this long after the last edit that changed something.
	std::chrono::milliseconds recoveryDelay{1000};
	// The firmware can't play what the client asks without a new process: a SetCard naming another card once it has
	// booted, or a boot that failed after the firmware started. serve stops and exits 75, for a restart. Called from
	// the protocol thread or the live thread.
	std::function<void()> onRestart;
	// Runs a Roll on the base given (spec-v2 §8.5: the Editor sound's XML for an area roll; empty: no sound open). serve:
	// the PiecesHandler's roll(). Empty: area Rolls go on to `next` with no base.
	std::function<void(const proto::Roll&, const std::string& baseXml, MessageSender&)> roll;
};

class LiveHandler : public RequestHandler {
public:
	LiveHandler(LiveFirmware& firmware, LiveConfig config, RequestHandler& next);
	~LiveHandler() override;

	// Whether this handler takes `msg` itself (SetCard and SetDevices it also passes on).
	static bool takes(const proto::ToEngine& msg);

	std::vector<std::string> capabilities() const override;
	HeartbeatStats heartbeatStats() const override;
	void onConnect(MessageSender& sender) override;
	void handle(const proto::ToEngine& msg, MessageSender& sender) override;
	// Closes the MIDI input, waits for the live thread's command, stops the firmware, then `next`'s onShutdown.
	// Idempotent. A first boot still building a big card image can't be stopped: Shutdown (or a restart) waits for it,
	// with serveClientFd still sending Heartbeats meanwhile (E24), and the GUI kills an Engine that doesn't exit within
	// its shutdown timeout.
	void onShutdown() override;

	bool booted() const { return booted_.load(); }

private:
	class InputSink : public pump::MidiSink {
	public:
		explicit InputSink(LiveHandler& owner) : owner_(owner) {}
		bool push(const uint8_t* bytes, size_t len) override;

	private:
		LiveHandler& owner_;
	};
	using Job = std::function<void()>;

	void setCard(const proto::ToEngine& msg, MessageSender& sender);
	void note(const proto::Note& msg, MessageSender& sender);
	void setDevices(const proto::SetDevices& msg, MessageSender& sender);
	void enqueue(Job job);
	void runJobs();
	void boot();
	void runSetup(const LiveSetup& setup);
	void runAudition(const std::string& path, uint8_t note, uint8_t velocity, uint32_t ms);
	void runOpenSound(const core::OpenSoundRequest& request);
	void runCloseSound();
	void runEdit(const core::EditRequest& request);
	void runGetSoundXml();
	void runRecoveryCopy();
	void runSaveSound(const std::string& path, bool overwrite);
	// Live thread (E47): a RenderPiece whose editor picks become the Editor sound's XML, passed on to `next`.
	// `ticket` is its entry in editorRenders_: gone (or another's) once a CancelRender has answered it.
	void runEditorRender(proto::RenderPiece request, uint64_t ticket);
	// An area roll's turn: the Editor sound's XML handed to config_.roll, unless a newer Roll took `ticket` out.
	void runAreaRoll(proto::Roll request, uint64_t ticket);
	// Live thread (E45): copies a late file named by `cardPath` into the overlay. Empty when there was nothing to do
	// or it was copied; else why it couldn't be. Empty optional when shutting down.
	std::optional<std::string> bringInLateFile(const std::string& cardPath);
	// Live thread: the overlay writer into _ENGINE/EDITOR.XML. Empty optional when shutting down; else ok, the bytes
	// or why not.
	struct Written {
		bool ok = false;
		std::string xml;
		std::string error;
	};
	std::optional<Written> writeEditorXml();
	// Live thread: the sound as it is now (spec-v2 §5.8). While a Piece plays, the bytes it left with; else the overlay
	// writer's. Not ok with no error when no sound is open (the caller says core::kNoSoundOpen); not ok with the
	// writer's why when it failed. Empty optional when shutting down.
	std::optional<Written> currentSoundXml();
	// Live thread, at a Piece's start: keeps the open Editor sound's bytes for after it. False (with why) when it can't.
	bool keepSoundForPiece(std::string* error);
	// Live thread, once the Setup is back after a Piece: opens the kept sound again.
	void reopenKeptSound();
	// Live thread (E51): the open Editor sound as the engine thread reads it now. Empty when shutting down, or when no
	// sound is open.
	std::optional<core::SoundState> readSound();
	// Live thread (E51): tells the GUI what changed between two readings of the sound with no Edit behind it (the
	// Song's reverb at an FX song change, the values a Piece reset): a SoundChanged with seq 0, which answers no Edit
	// (spec-v2 §10.3). Nothing when nothing changed.
	void reportChangesWithoutEdit(const core::SoundState& before, const core::SoundState& after);
	void runPlayPiece(const core::PieceRequest& piece);
	void runStopPiece();
	// Live thread: leaves the Piece (if one plays or a start failed in Perform) and loads the Setup again. False when
	// shutting down meanwhile.
	bool leaveAndReloadSetup();
	// Live thread: the Setup's SetSetup on the engine thread, answered with SetupApplied; it becomes setup_ only when
	// it applied (#227). Refused with `reloadOnRefusal` (after a Piece nothing is loaded), setup_ loads again and the
	// refusal's editor fields are its. False when shutting down.
	bool applySetup(const LiveSetup& setup, bool reloadOnRefusal = false);
	// Live thread: the Setup's late files, then the firmware's setSetup. Nothing when shutting down.
	std::optional<LiveSetupResult> loadSetup(const LiveSetup& setup, std::optional<core::SoundState>* before);
	// Live thread: waits for an outcome the engine thread sets. False when shutting down meanwhile.
	template <typename T>
	bool await(const std::shared_ptr<T>& outcome);
	void runReports();
	// Real-time safe: notes which channels' messages `bytes` holds.
	void markActivity(const uint8_t* bytes, size_t len);
	void send(const proto::FromEngine& msg);
	void stopThreads();

	LiveFirmware& firmware_;
	LiveConfig config_;
	RequestHandler& next_;
	InputSink sink_{*this};
	std::atomic<MessageSender*> sender_{nullptr};
	std::atomic<bool> booted_{false};
	std::atomic<uint32_t> activity_{0}; // a bit per channel (0-based)

	// The live thread: boot, SetSetup and Audition, one at a time.
	std::mutex jobsMutex_;
	std::condition_variable jobsCv_;
	std::deque<Job> jobs_;
	bool stopping_ = false;
	std::optional<std::string> cardWanted_; // the card the next boot takes (the latest SetCard before it starts)
	bool bootStarted_ = false;              // a boot has started or succeeded (failures clear it: a SetCard retries)
	std::string bootedCard_;
	std::string bootError_;
	// RenderPieces with an editor pick waiting in the queue (E47), by id, each with its job's ticket. A CancelRender
	// answers one at once and erases it. Its own mutex, held while a job hands its render on to `next` (lock order:
	// this, then the PiecesHandler's).
	std::mutex editorRendersMutex_;
	std::map<std::string, uint64_t> editorRenders_;
	uint64_t editorRenderTickets_ = 0;
	// The area roll waiting in the queue, if any: its id and ticket (E50). Held while one is handed on.
	struct QueuedRoll {
		std::string id;
		uint64_t ticket = 0;
	};
	std::mutex areaRollMutex_;
	std::optional<QueuedRoll> areaRoll_;
	uint64_t areaRollTickets_ = 0;
	std::thread liveThread_;
	// Live thread only: the last Setup the firmware applied (a Piece's end loads it again; a refused one never gets
	// here, #227), the latest SetSetup that came while a Piece played (tried at its end), and whether a Piece holds the
	// firmware (from PlayPiece until StopPiece, a failed start included).
	LiveSetup setup_;
	std::optional<LiveSetup> pendingSetup_;
	bool piece_ = false;
	// Live thread only (E44): the Editor sound as serve knows it, and the bytes kept while a Piece plays (spec-v2 §5.8).
	struct EditorSound {
		bool open = false;
		std::string name;
		std::string sourcePath;
		uint64_t lastSeq = 0; // the last Edit that ran: what a SoundXml holds
		bool dirty = false;   // an edit changed it since the last SoundXml
	} sound_;
	std::optional<core::OpenSoundRequest> keptSound_;
	// Live thread only (E51): the sound as the GUI knew it when it left for a Piece, to report what its reload changed.
	std::optional<core::SoundState> keptState_;
	// Live thread only (E45): the card folder the firmware booted on, and the stamp of each file its card image holds
	// (keyed by card_folder::foldCase of the path), updated as late files and saves reach the overlay.
	std::string liveCard_;
	std::map<std::string, card_folder::Stamp> overlayFiles_;
	// When the recovery copy is due (live thread; runJobs waits for it as well as for jobs).
	std::optional<std::chrono::steady_clock::time_point> recoveryDue_;

	// The report thread: MidiActivity, and Devices after a MIDI input change (handed over from CoreMIDI's thread).
	std::mutex reportMutex_;
	std::condition_variable reportCv_;
	bool reportStopping_ = false;
	std::optional<std::vector<std::string>> inputsChanged_;
	std::thread reportThread_;

	std::unique_ptr<pump::MidiInput> midi_; // protocol thread only
	std::string midiError_;
	bool shutDown_ = false;
};

} // namespace deluge::engine::server
