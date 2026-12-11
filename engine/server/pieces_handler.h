// `serve`'s card and Piece commands (E15, spec §6.3, §6.4, §7.4, §7.5): SetCard, RenderPiece and CancelRender.
//
// Both run in child processes of the same binary, so serve itself never runs the firmware for them:
// - SetCard starts `deluge-engine list --card FOLDER`, which builds the card image (its CardStatus progress frames are
//   passed on), boots, and writes Catalog and Genres. When it exits 0, serve sends CardStatus ready, Catalog, Genres;
//   otherwise CardStatus error. A newer SetCard stops an older one's helper.
// - RenderPiece starts a render worker, `deluge-engine render --piece --frames ID`, at most `maxWorkers` at once, the
//   rest queued in order, and none starts while the list helper runs (it may be building the same card image). Its
//   RenderProgress frames are passed on as they come; its RenderDone or RenderFailed once it
//   has exited. A worker that exits without either (a crash) or sends nothing for `stallTimeout` (a hang: it is
//   killed) becomes RenderFailed, with freeze_code HANG for the hang. An XML pick (E47, spec-v2 §9) travels on the
//   worker's command line; the worker writes it into its own overlay, and its RenderDone gets the pick back as sent. After every worker, serve removes
//   `<wav_path>.part`, and the WAV too unless it passed the worker's RenderDone on (only then is it a Render).
// - CancelRender drops a queued render or kills its worker, removes its files as above, then sends
//   RenderFailed{error: "cancelled"}. An unknown id (a render that has already finished) gets no reply.
// - Roll (E49, spec-v2 §8.3, §10.5) starts one roll worker, `deluge-engine roll --frames ID`, outside the render
//   workers' limit and, like them, not while the list helper runs. A second Roll cancels the first (RollFailed
//   "cancelled"). The worker sends Heartbeats while it works and RollDone or RollFailed at the end; a worker that exits
//   without either, or stalls, becomes RollFailed as a render's would. A Roll without a Roll number gets one here.
// - Templates (spec-v2 §10.5) goes out after Catalog and Genres, whenever they do.
// The Engine never lists, keeps or deletes Renders otherwise (spec §6.5).
#pragma once

#include "server/handler.h"

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <functional>
#include <list>
#include <memory>
#include <mutex>
#include <string>
#include <sys/types.h>
#include <thread>
#include <vector>

namespace deluge::engine::server {

struct PiecesConfig {
	std::string binary;       // this executable: workers and the list helper are the same binary
	std::string cardFolder;   // `serve --card`: the card renders use until a SetCard
	std::string cardCacheDir; // `serve --card-cache`: passed to every child; empty for the default
	std::vector<std::string> workerExtraArgs; // `serve --test-worker-arg`: test options for every worker
	std::vector<std::string> listExtraArgs;   // `serve --test-list-arg`: options for the list helper
	std::vector<std::string> rollExtraArgs;   // `serve --test-roll-arg`: options for every roll worker
	size_t maxWorkers = 2;                    // spec §6.4
	std::chrono::milliseconds stallTimeout{60000};
};

class PiecesHandler : public RequestHandler {
public:
	explicit PiecesHandler(PiecesConfig config);
	~PiecesHandler() override;

	std::vector<std::string> capabilities() const override {
		return {capabilities::kPieces, capabilities::kRender, capabilities::kRoll};
	}
	// The current card folder (`serve --card`, then each SetCard): what an Audition's path is relative to.
	std::string cardFolder();
	// A Roll (spec-v2 §10.5) with its base: for an area roll the Editor sound's XML (the LiveHandler's LiveEditor
	// writes it when the Roll's turn comes in its queue; empty: no sound is open), unused for a whole roll. handle()
	// passes none.
	void roll(const proto::Roll& msg, const std::string& baseXml, MessageSender& sender);
	void handle(const proto::ToEngine& msg, MessageSender& sender) override;
	// Kills every child, waits for their threads, removes their .part files.
	void onShutdown() override;

private:
	struct Child;
	struct RenderJob;
	struct RollJob;

	void setCard(const proto::SetCard& msg, MessageSender& sender);
	void renderPiece(const proto::RenderPiece& msg, MessageSender& sender);
	void cancelRender(const proto::CancelRender& msg, MessageSender& sender);
	// Starts the waiting roll unless the list helper runs. Holds mutex_.
	void startRollLocked(MessageSender& sender);
	void runRoll(std::shared_ptr<RollJob> job, MessageSender* sender);
	// Starts queued renders while fewer than maxWorkers run. Holds mutex_.
	void startQueuedLocked(MessageSender& sender);
	void runRender(std::shared_ptr<RenderJob> job, MessageSender* sender);
	void runList(std::shared_ptr<Child> child, MessageSender* sender);
	// A worker's thread: passes the worker's frames to `onFrame` until its stdout closes, or until it sends nothing for
	// stallTimeout (then kills it), and waits for it to exit without reaping it. Returns whether it stalled.
	bool readWorker(Child& child, const std::function<void(proto::FromEngine&)>& onFrame);
	// Reaps the worker readWorker() waited for and returns its wait status. Holds mutex_.
	int reapWorkerLocked(Child& child);
	void joinFinished();

	PiecesConfig config_;
	std::mutex mutex_;
	std::string cardFolder_;
	std::deque<std::shared_ptr<RenderJob>> queue_;
	std::list<std::shared_ptr<RenderJob>> running_;
	std::shared_ptr<Child> list_;
	std::shared_ptr<RollJob> roll_; // the one roll: waiting (no pid yet) or running
	std::list<std::thread> threads_;
	std::vector<std::thread::id> finished_;
	bool stopping_ = false;
};

namespace detail {

// Starts `binary args...` with stdin from /dev/null, stdout to a pipe (its read end returned in `fd`) and stderr
// shared with serve's log; the child gets no other fd of this process. SIGPIPE, SIGINT and SIGTERM go back to their
// defaults, so a child whose serve died dies on its next frame.
bool spawnChild(const std::string& binary, const std::vector<std::string>& args, pid_t* pid, int* fd,
                std::string* error);

} // namespace detail

} // namespace deluge::engine::server
