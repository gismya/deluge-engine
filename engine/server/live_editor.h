// The Editor sound in `serve` (E44, E45, E47, E50, spec-v2 §5, §6, §8.5, §9, §10.3): the editor's jobs, which run on
// the LiveHandler's live thread (LiveThread), in its one queue with SetSetup, Audition, PlayPiece and StopPiece.
//
// - The editor (E44, spec-v2 §5, §10.3), capability `editor`. OpenSound, CloseSound, Edit and GetSoundXml are live-thread
//   jobs in the same queue, so each runs after every command that came before it. **Every Edit gets exactly one reply,
//   in the order the Edits came:** SoundChanged{seq}, or ErrorReply{edit} for a refusal of the whole edit (no card, a
//   Piece playing live, no sound open, busy), decided when its turn comes, never early on the protocol thread; the job
//   queue has no limit, so no Edit is dropped. OpenSound answers SoundOpened (ok false when it doesn't load), or
//   ErrorReply{open_sound} with no card or while a Piece plays. CloseSound has no reply (one with nothing open does
//   nothing). GetSoundXml answers SoundXml now; the recovery copy goes out as SoundXml about recoveryDelay after the
//   last edit that changed something (spec-v2 §5.7). Both write _ENGINE/EDITOR.XML through the overlay writer.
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
//   CancelRenders go straight on.
// - Area rolls (E50, spec-v2 §8.5): a Roll with an `area` is a live-thread job in the same queue, so it rolls the sound
//   every Edit before it made. Its turn writes the Editor sound with the overlay writer (while a Piece plays, the bytes
//   the sound left with) and hands the bytes to `roll` (the PiecesHandler), which runs the worker on them; with no
//   sound open it hands on none, and the PiecesHandler answers RollFailed{"no sound is open"}. Any newer Roll answers
//   one still queued RollFailed{cancelled} at once (the newest wins, as in the PiecesHandler), and its job then ends
//   with no reply. A Roll whose template or area is wrong, and every whole roll, go straight on to `next`.
//
// Portable: no firmware or Apple headers.
#pragma once

#include "core/engine.h"
#include "server/handler.h"
#include "server/live_firmware.h"
#include "server/live_thread.h"

#include <chrono>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>

namespace deluge::engine::server {

struct LiveEditorConfig {
	// Spec-v2 §5.7: the recovery copy goes out this long after the last edit that changed something.
	std::chrono::milliseconds recoveryDelay{1000};
	// Runs a Roll on the base given (spec-v2 §8.5: the Editor sound's XML for an area roll; empty: no sound open). serve:
	// the PiecesHandler's roll(). Empty: area Rolls go on to `next` with no base.
	std::function<void(const proto::Roll&, const std::string& baseXml, MessageSender&)> roll;
};

class LiveEditor {
public:
	// `live` runs the jobs; `next` (the PiecesHandler in serve) gets the renders and the card refresh handed on.
	LiveEditor(LiveFirmware& firmware, LiveThread& live, RequestHandler& next, LiveEditorConfig config);

	// The messages the editor always takes itself: OpenSound, CloseSound, Edit, GetSoundXml, SaveSound, and a
	// RenderPiece with an editor pick.
	static bool takes(const proto::ToEngine& msg);
	// Protocol thread: queues the job for `msg` on the live thread, or answers it now. False when `msg` isn't the
	// editor's and goes on: a RenderPiece with no editor pick, a CancelRender of none still queued, a Roll that isn't
	// an area roll (after it has cancelled a queued one), anything else.
	bool handle(const proto::ToEngine& msg, MessageSender& sender);

	// Live thread: when the recovery copy is due (the live thread waits for it as well as for jobs).
	std::optional<std::chrono::steady_clock::time_point> recoveryDue() const { return recoveryDue_; }
	// Live thread: the recovery copy, once it is due (nothing is due after it).
	void runRecoveryCopy();
	// Live thread (E51), before a Setup loads: the open sound as the engine thread reads it now, so
	// reportChangesSince() can say what the Setup moved. Empty with no sound open, while it is away for a Piece
	// (reopenKeptSound reports that), or when shutting down.
	std::optional<core::SoundState> readBeforeSetup();
	// Live thread (E51), once a Setup has loaded: what changed in the sound since `before`, as a SoundChanged with no
	// Edit behind it.
	void reportChangesSince(const core::SoundState& before);
	// Live thread, at a Piece's start: keeps the open Editor sound's bytes for after it. False (with why) when it can't;
	// false with no why when shutting down.
	bool keepSoundForPiece(std::string* error);
	// Live thread, once the Setup is back after a Piece: opens the kept sound again.
	void reopenKeptSound();

private:
	void runOpenSound(const core::OpenSoundRequest& request);
	void runCloseSound();
	void runEdit(const core::EditRequest& request);
	void runEditKit(const proto::EditKit& request);
	// E58 (spec-v2 §13.6): the slicer on the Editor Kit; one reply, KitChanged or ErrorReply{slice_sample}.
	void runSliceSample(const proto::SliceSample& request);
	void runLoadDx7Patch(const proto::LoadDx7Patch& request);
	void runGetSoundXml();
	void runSaveSound(const std::string& path, bool overwrite);
	// E53 (spec-v2 §13.3): a file from the computer into the card folder's SAMPLES/IMPORTED/ and the overlay, then the
	// card image's refresh.
	void runImportSample(const std::string& hostPath);
	// Live thread (E47): a RenderPiece whose editor picks become the Editor sound's XML, passed on to `next`.
	// `ticket` is its entry in editorRenders_: gone (or another's) once a CancelRender has answered it.
	void runEditorRender(proto::RenderPiece request, uint64_t ticket);
	// An area roll's turn: the Editor sound's XML handed to config_.roll, unless a newer Roll took `ticket` out.
	void runAreaRoll(proto::Roll request, uint64_t ticket);
	// The recovery copy's work (runRecoveryCopy clears the due time first).
	void writeRecoveryCopy();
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
	// Live thread (E51): the open Editor sound as the engine thread reads it now. Empty when shutting down, or when no
	// sound is open.
	std::optional<core::SoundState> readSound();
	// Live thread (E51): tells the GUI what changed between two readings of the sound with no Edit behind it (the
	// Song's reverb at an FX song change, the values a Piece reset): a SoundChanged with seq 0, which answers no Edit
	// (spec-v2 §10.3). Nothing when nothing changed.
	void reportChangesWithoutEdit(const core::SoundState& before, const core::SoundState& after);
	template <typename T>
	bool await(const std::shared_ptr<T>& outcome) {
		return live_.await(outcome);
	}
	void send(const proto::FromEngine& msg);

	LiveFirmware& firmware_;
	LiveThread& live_;
	RequestHandler& next_;
	LiveEditorConfig config_;
	// RenderPieces with an editor pick waiting in the queue (E47), by id, each with its job's ticket. A CancelRender
	// answers one at once and erases it. Its own mutex, held while a job hands its render on to `next` (lock order:
	// this, then the PiecesHandler's).
	std::mutex editorRendersMutex_;
	std::map<std::string, uint64_t> editorRenders_;
	uint64_t editorRenderTickets_ = 0;
	// The area roll waiting in the queue, if any: its id and ticket (E50). Held while one is handed on (lock order:
	// this, then the live thread's queue).
	struct QueuedRoll {
		std::string id;
		uint64_t ticket = 0;
	};
	std::mutex areaRollMutex_;
	std::optional<QueuedRoll> areaRoll_;
	uint64_t areaRollTickets_ = 0;
	// Live thread only (E44): the Editor sound as serve knows it, and the bytes kept while a Piece plays (spec-v2 §5.8).
	struct EditorSound {
		bool open = false;
		std::string name;
		std::string sourcePath;
		uint64_t lastSeq = 0; // the last Edit that ran: what a SoundXml holds
		bool dirty = false;   // an edit changed it since the last SoundXml
		bool kit = false;     // a Kit (E52): saved under KITS/
	} sound_;
	std::optional<core::OpenSoundRequest> keptSound_;
	// Live thread only (E51): the sound as the GUI knew it when it left for a Piece, to report what its reload changed.
	std::optional<core::SoundState> keptState_;
	// When the recovery copy is due (live thread only).
	std::optional<std::chrono::steady_clock::time_point> recoveryDue_;
};

} // namespace deluge::engine::server
