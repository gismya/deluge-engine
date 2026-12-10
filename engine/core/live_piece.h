// Playing a Piece in the live Engine (E19, spec §6.6): the Setup unloaded, then the render's lines (spec §6.2: the
// "next recipe" lines, the Perform entry, PLAY) through the inject route, at the firmware's own pace; and leaving
// Perform again with the firmware's own leave (scripts/generative/perform_leave.txt). Nothing here renders: the
// caller runs the firmware (the pump's engine thread, or render() in a test) and calls poll() often, on the thread
// that runs it. Pure C++ over the Engine API.
#pragma once

#include "core/engine.h"
#include "core/piece_render.h"

#include <deque>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::core {

// The entry's lines from Song view (the "#@ song-view" marker in the entry text on): where Setup mode and a left
// Perform both are. Empty when the text has no marker.
std::vector<std::string> pieceEntryLinesFromSongView(std::string_view text);

class LivePiece {
public:
	enum class Phase {
		Idle,      // outside Perform (the Setup may play)
		Resetting, // "reset recipe" sent: the Current Recipe goes back to boot's, as before a render
		Entering,  // the Recipe and entry lines sent: waiting for gen_perform_entered
		Settling,  // entered: waiting kSettleSeconds before PLAY, as a render does
		Starting,  // PLAY pressed: waiting for gen_start
		Playing,   // the Piece plays
		Leaving,   // BACK held for the leave menu, then its option: waiting for gen_left
		Failed,    // start() or leave() failed: error() says why; leave() tidies up
	};
	// What a start() or leave() came to, once: poll() returns it.
	struct Outcome {
		bool ok = false;
		std::string error;
	};

	// What LivePiece asks of the firmware: the Engine's calls of the same names (engine.h). A test scripts its own.
	class Firmware {
	public:
		virtual ~Firmware() = default;
		virtual bool unloadSetup(std::string_view loaded, std::string* error) = 0;
		virtual bool writeCardFile(std::string_view path, std::string_view bytes, std::string* error) = 0;
		virtual TestLineStatus testLine(std::string_view line) = 0;
		virtual double virtualSeconds() const = 0;
		virtual bool contextMenuOpen() const = 0;
	};

	explicit LivePiece(Engine& engine);
	explicit LivePiece(Firmware& firmware) : firmware_(firmware) {}

	// Engine thread. Writes the XML picks into the overlay, unloads the Setup and starts entering Perform with
	// `request`'s Recipe (its entryText is the whole entry file: the lines from Song view are taken). False (nothing
	// started) when it isn't Idle, an XML pick can't be written, or the Setup can't be unloaded now.
	bool start(const PieceRequest& request, std::string* error);
	// Engine thread. Leaves Perform: from Playing, or from a failed start or leave that got into Perform. From Idle, or
	// a start that failed before Perform was entered, poll() reports it done at once. A leave that fails lets go of
	// BACK and closes the leave menu if it is still open, so the next leave() can open it again.
	bool leave(std::string* error);
	// Every test event (callbacks.onTestEvent), on the engine thread.
	void onEvent(std::string_view raw);
	// Engine thread, often (each host-task turn): sends lines the test port's queue took no room for yet, follows the
	// virtual-time limits, and moves on. Returns the outcome when a start() is playing (or failed) or a leave() is done.
	// With nothing to wait for (Idle, Playing, Failed) and no lines to send, it returns at once.
	std::optional<Outcome> poll();

	Phase phase() const { return phase_; }
	// Perform holds the song: from gen_perform_entered until gen_left.
	bool inPerform() const { return inPerform_; }
	const std::string& error() const { return error_; }

private:
	void queue(std::string line);
	void fail(std::string why);
	void startEntry();

	std::unique_ptr<Firmware> engineFirmware_; // the Engine's, when made from one
	Firmware& firmware_;
	PieceRequest request_;
	Phase phase_ = Phase::Idle;
	std::deque<std::string> lines_; // waiting for room in the test port's queue
	double since_ = 0.0;            // virtual time the current phase started
	double retryAt_ = 0.0;          // Resetting: when to ask again after "busy"
	bool resetAnswered_ = false;
	bool resetBusy_ = false;
	bool recipeTaken_ = false;
	bool entered_ = false;
	bool started_ = false;
	bool leaveMenu_ = false;
	bool leaveRefused_ = false;
	bool left_ = false;
	bool inPerform_ = false;
	bool leaving_ = false;  // the leave menu's option is sent
	bool backHeld_ = false; // "button BACK down" reached the test port, and its "up" hasn't
	double leftAt_ = -1.0; // virtual time gen_left arrived
	std::string error_;
	std::optional<Outcome> outcome_;
};

} // namespace deluge::engine::core
