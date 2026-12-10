// Playing a Piece in the live Engine (E19, spec §6.6). See live_piece.h.
#include "core/live_piece.h"

#include <cstdlib>
#include <utility>

namespace deluge::engine::core {

namespace {

constexpr std::string_view kSongViewMarker = "#@ song-view";
// The render's limits (piece_render.cpp), in virtual time: the firmware's clock, which stands still while it isn't
// run, so a stalled engine thread is the watchdog's (HANG), not these.
constexpr double kResetLimitSeconds = 10.0;  // deluge_probe.py's RECIPE_RESET_TIMEOUT
constexpr double kResetRetrySeconds = 0.3;   // after "refused why=busy" (a runner job from the last leave)
constexpr double kEntryLimitSeconds = 60.0;  // to gen_perform_entered
constexpr double kSettleSeconds = 0.5;       // after it, before PLAY
constexpr double kStartLimitSeconds = 10.0;  // PLAY to gen_start
constexpr double kLeaveMenuLimitSeconds = 10.0; // BACK held to gen_leave_menu (perform_leave.txt: within=10)
constexpr double kLeftLimitSeconds = 15.0;      // the option to gen_left (within=15)

bool startsWith(std::string_view s, std::string_view prefix) {
	return s.substr(0, prefix.size()) == prefix;
}

// "S.SSSS: text" → "text".
std::string_view withoutStamp(std::string_view raw) {
	const size_t colon = raw.find(": ");
	if (colon != std::string_view::npos && colon > 0 && colon < 16
	    && raw.substr(0, colon).find_first_not_of("0123456789.") == std::string_view::npos) {
		return raw.substr(colon + 2);
	}
	return raw;
}

class EngineFirmware final : public LivePiece::Firmware {
public:
	explicit EngineFirmware(Engine& engine) : engine_(engine) {}
	bool unloadSetup(std::string_view loaded, std::string* error) override { return engine_.unloadSetup(loaded, error); }
	bool writeCardFile(std::string_view path, std::string_view bytes, std::string* error) override {
		return engine_.writeCardFile(path, bytes, error);
	}
	TestLineStatus testLine(std::string_view line) override { return engine_.testLine(line); }
	double virtualSeconds() const override { return engine_.virtualSeconds(); }
	bool contextMenuOpen() const override { return engine_.contextMenuOpen(); }

private:
	Engine& engine_;
};

} // namespace

LivePiece::LivePiece(Engine& engine)
    : engineFirmware_(std::make_unique<EngineFirmware>(engine)), firmware_(*engineFirmware_) {}

std::vector<std::string> pieceEntryLinesFromSongView(std::string_view text) {
	size_t at = 0;
	while (at < text.size()) {
		const size_t nl = text.find('\n', at);
		const std::string_view line = text.substr(at, nl == std::string_view::npos ? std::string_view::npos : nl - at);
		if (startsWith(line, kSongViewMarker)) {
			return pieceEntryLines(text.substr(at));
		}
		if (nl == std::string_view::npos) {
			break;
		}
		at = nl + 1;
	}
	return {};
}

bool LivePiece::start(const PieceRequest& request, std::string* error) {
	if (phase_ != Phase::Idle) {
		*error = "a Piece is playing live already";
		return false;
	}
	const std::vector<std::string> entry = pieceEntryLinesFromSongView(request.entryText);
	if (entry.empty()) {
		*error = "the Perform entry text has no \"#@ song-view\" line";
		return false;
	}
	// The XML picks go into the overlay first (spec-v2 §9): one that can't be written leaves the Setup playing.
	if (!writePieceXmlPicks(
	        request,
	        [this](std::string_view path, std::string_view xml, std::string* why) {
		        return firmware_.writeCardFile(path, xml, why);
	        },
	        error)) {
		return false;
	}
	const std::string loaded = "piece " + request.genre + " seed " + std::to_string(request.seed);
	if (!firmware_.unloadSetup(loaded, error)) {
		return false;
	}
	request_ = request;
	lines_.clear();
	error_.clear();
	outcome_.reset();
	resetAnswered_ = resetBusy_ = recipeTaken_ = entered_ = started_ = false;
	leaveMenu_ = leaveRefused_ = left_ = leaving_ = inPerform_ = backHeld_ = false;
	retryAt_ = 0.0; // a "busy" retry left by a start that failed while it waited
	// As after boot, which is where a render starts: no Current Recipe, no "next recipe" fields left from before.
	phase_ = Phase::Resetting;
	since_ = firmware_.virtualSeconds();
	queue("reset recipe");
	return true;
}

void LivePiece::startEntry() {
	phase_ = Phase::Entering;
	since_ = firmware_.virtualSeconds();
	for (std::string& line : pieceRecipeLines(request_)) {
		queue(std::move(line));
	}
	for (std::string& line : pieceEntryLinesFromSongView(request_.entryText)) {
		queue(std::move(line));
	}
}

bool LivePiece::leave(std::string* error) {
	switch (phase_) {
	case Phase::Playing:
	case Phase::Settling:
	case Phase::Starting:
		break;
	case Phase::Failed:
		if (inPerform_) {
			break;
		}
		[[fallthrough]];
	case Phase::Idle:
		// Out of Perform (or never in it): a failed leave's tidying up, still queued when gen_left came in the same
		// turn, would press BACK in Song view (an undo).
		lines_.clear();
		phase_ = Phase::Idle;
		outcome_ = Outcome{true, ""};
		return true;
	default:
		*error = "the Piece is still starting or leaving";
		return false;
	}
	if (phase_ != Phase::Failed) {
		lines_.clear(); // a failed leave's tidying up (fail()) still goes first
	}
	error_.clear();
	leaveMenu_ = leaveRefused_ = left_ = leaving_ = false;
	leftAt_ = -1.0;
	phase_ = Phase::Leaving;
	since_ = firmware_.virtualSeconds();
	// perform_leave.txt: hold BACK for the leave menu, which opens while it is held; the rest once it has.
	queue("button BACK down");
	return true;
}

void LivePiece::queue(std::string line) {
	lines_.push_back(std::move(line));
}

void LivePiece::fail(std::string why) {
	const bool leaving = phase_ == Phase::Leaving;
	error_ = std::move(why);
	phase_ = Phase::Failed;
	lines_.clear();
	outcome_ = Outcome{false, error_};
	if (leaving) {
		// Still in Perform: let go of BACK, or Perform's next BACK press isn't a new hold and the next leave() never
		// opens the menu; and close the leave menu if it is still open (a BACK press there is its CANCEL). Only
		// then: in Perform itself a BACK tap cancels the newest queued action.
		if (backHeld_) {
			queue("button BACK up");
		}
		// contextMenuOpen() is the firmware's UI now: it can be stale while lines this poll() sent (the option's
		// encoder turns and SELECT) still wait in the test port and haven't run.
		if (firmware_.contextMenuOpen()) {
			for (const char* line : {"button BACK down", "wait 50", "button BACK up"}) {
				queue(line);
			}
		}
	}
}

void LivePiece::onEvent(std::string_view raw) {
	const std::string_view event = withoutStamp(raw);
	if (startsWith(event, "gen_recipe_reset ")) {
		resetAnswered_ = true;
		resetBusy_ = event.find("why=busy") != std::string_view::npos;
		if (event != "gen_recipe_reset done" && !resetBusy_) {
			error_ = std::string(event);
		}
	}
	else if (event == "gen_next_recipe taken") {
		recipeTaken_ = true;
	}
	else if (startsWith(event, "gen_perform_entered")) {
		entered_ = true;
		inPerform_ = true;
	}
	else if (startsWith(event, "gen_start ")) {
		started_ = true;
	}
	else if (startsWith(event, "gen_leave_menu ")) {
		leaveMenu_ = startsWith(event, "gen_leave_menu open");
		leaveRefused_ = !leaveMenu_;
	}
	else if (startsWith(event, "gen_left")) {
		left_ = true;
		inPerform_ = false;
	}
}

std::optional<LivePiece::Outcome> LivePiece::poll() {
	if (lines_.empty() && (phase_ == Phase::Idle || phase_ == Phase::Playing || phase_ == Phase::Failed)) {
		return std::exchange(outcome_, std::nullopt); // nothing to send or wait for
	}
	while (!lines_.empty()) {
		const TestLineStatus status = firmware_.testLine(lines_.front());
		if (status == TestLineStatus::QueueFull) {
			break; // the next turn
		}
		if (status != TestLineStatus::Queued) {
			if (phase_ == Phase::Failed) {
				lines_.clear(); // a failure's tidying up: its outcome is out already
				break;
			}
			fail("the test port refused \"" + lines_.front() + "\"");
			break;
		}
		if (lines_.front() == "button BACK down") {
			backHeld_ = true;
		}
		else if (lines_.front() == "button BACK up") {
			backHeld_ = false;
		}
		lines_.pop_front();
	}
	const double now = firmware_.virtualSeconds();
	const double elapsed = now - since_;
	switch (phase_) {
	case Phase::Resetting:
		if (resetAnswered_) {
			resetAnswered_ = false;
			if (resetBusy_) {
				retryAt_ = now + kResetRetrySeconds;
			}
			else if (!error_.empty()) {
				fail("the Current Recipe couldn't be reset (" + error_ + ")");
				break;
			}
			else {
				startEntry();
				break;
			}
		}
		if (retryAt_ > 0.0 && now >= retryAt_) {
			retryAt_ = 0.0;
			queue("reset recipe");
		}
		else if (elapsed > kResetLimitSeconds) {
			fail("the Current Recipe couldn't be reset (no gen_recipe_reset done in 10 s of virtual time)");
		}
		break;
	case Phase::Entering:
		if (entered_) {
			phase_ = Phase::Settling;
			since_ = now;
		}
		else if (elapsed > kEntryLimitSeconds) {
			fail("Perform never entered (no gen_perform_entered in 60 s of virtual time)");
		}
		break;
	case Phase::Settling:
		if (elapsed >= kSettleSeconds) {
			if (!recipeTaken_) {
				fail("the entry's roll never took the Piece's Recipe (no gen_next_recipe taken)");
				break;
			}
			phase_ = Phase::Starting;
			since_ = now;
			for (const char* line : {"button PLAY down", "wait 50", "button PLAY up"}) {
				queue(line);
			}
		}
		break;
	case Phase::Starting:
		if (started_) {
			phase_ = Phase::Playing;
			outcome_ = Outcome{true, ""};
		}
		else if (elapsed > kStartLimitSeconds) {
			fail("PLAY never started the Piece (no gen_start in 10 s of virtual time)");
		}
		break;
	case Phase::Leaving:
		if (leaveRefused_) {
			fail("Perform refused its leave menu");
		}
		else if (leaveMenu_ && !leaving_) {
			// The menu is open: let go of BACK, then the last option before CANCEL (NOTHING, or LEAVE before any
			// piece), one detent at a time as perform_leave.txt turns, and SELECT.
			leaving_ = true;
			since_ = now;
			for (const char* line : {"button BACK up", "encoder 3 1", "encoder 3 1", "encoder 3 1", "encoder 3 -1",
			                         "button 4 3 down", "wait 50", "button 4 3 up"}) {
				queue(line);
			}
		}
		else if (left_) {
			// gen_left comes as the leave job ends; the blank song it lands on gets its moment, as after an entry.
			if (leftAt_ < 0.0) {
				leftAt_ = now;
			}
			else if (now - leftAt_ >= kSettleSeconds) {
				phase_ = Phase::Idle;
				outcome_ = Outcome{true, ""};
			}
		}
		else if (!leaving_ && elapsed > kLeaveMenuLimitSeconds) {
			fail("Perform's leave menu never opened (no gen_leave_menu in 10 s of virtual time)");
		}
		else if (leaving_ && elapsed > kLeftLimitSeconds) {
			fail("Perform never left (no gen_left in 15 s of virtual time)");
		}
		break;
	case Phase::Idle:
	case Phase::Playing:
	case Phase::Failed:
		break;
	}
	return std::exchange(outcome_, std::nullopt);
}

} // namespace deluge::engine::core
