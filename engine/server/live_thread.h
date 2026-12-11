// The live thread as the jobs it runs see it (E64): the wait for a command the engine thread runs, and what the
// LiveHandler, which owns the thread, gives the jobs it runs for the LiveEditor. Portable.
#pragma once

#include "server/card_folder.h"
#include "server/handler.h"

#include <chrono>
#include <condition_variable>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string>

namespace deluge::engine::server {

inline constexpr const char* kNotRunning = "the live Engine isn't running: send SetCard first";

// The live thread's wait for a command the engine thread runs: the outcome, or a stop.
template <typename T>
struct Outcome {
	std::mutex mutex;
	std::condition_variable cv;
	std::optional<T> value;

	void set(T v) {
		{
			std::lock_guard<std::mutex> lock(mutex);
			value = std::move(v);
		}
		cv.notify_all();
	}
};

// The thread that runs the live jobs, one at a time in the order they came (serve: the LiveHandler's; a unit test's
// fake can run them when it likes).
class LiveThread {
public:
	virtual ~LiveThread() = default;
	// Protocol thread: `job` runs on the live thread after every job queued before it. Dropped when shutting down.
	virtual void enqueue(std::function<void()> job) = 0;
	// Shutting down: a job's wait for the engine thread gives up.
	virtual bool stopping() = 0;
	// The firmware has booted.
	virtual bool booted() const = 0;
	// Live thread: a Piece holds the firmware (from PlayPiece until StopPiece, a failed start included).
	virtual bool piecePlaying() const = 0;
	// The client's sender; null before a client connects and after shutdown.
	virtual MessageSender* sender() const = 0;
	// Live thread (E45): copies a late file named by `cardPath` into the overlay. Empty when there was nothing to do
	// or it was copied; else why it couldn't be. Empty optional when shutting down.
	virtual std::optional<std::string> bringInLateFile(const std::string& cardPath) = 0;
	// Live thread (E45): the card folder the firmware booted on.
	virtual std::string liveCard() const = 0;
	// Live thread (E45): the overlay holds the card folder's file `path` as `stamp` stamps it. None: it may not, so the
	// late-file check copies the folder's file when it's named.
	virtual void overlayHolds(const std::string& path, std::optional<card_folder::Stamp> stamp) = 0;

	// Live thread: waits for an outcome the engine thread sets. False when shutting down meanwhile.
	template <typename T>
	bool await(const std::shared_ptr<T>& outcome) {
		std::unique_lock<std::mutex> wait(outcome->mutex);
		while (!outcome->value) {
			outcome->cv.wait_for(wait, std::chrono::milliseconds(50));
			if (stopping()) {
				return false; // shutting down: the engine thread may never get to it
			}
		}
		return true;
	}
};

} // namespace deluge::engine::server
