// A worker's protocol frames on stdout (spec §6.4, spec-v2 §10.5): the render worker (`render --piece --frames ID`)
// and the roll worker (`roll --frames ID`) send their progress and their result to serve this way.
#pragma once

#include "proto/engine.pb.h"

#include <chrono>
#include <mutex>
#include <string>

namespace deluge::engine::cli {

class WorkerFrames {
public:
	// The worker's failure frame for its id (server::renderFailedMessage, server::rollFailedMessage).
	using FailedMessage = proto::FromEngine (*)(const std::string& id, const std::string& error,
	                                            const std::string& freezeCode);
	// Runs when a frame can't be written (serve is gone), with that frame, before the worker exits.
	using OnGone = void (*)(const proto::FromEngine& unsent);

	// `worker` names it in the stderr line ("render", "roll").
	WorkerFrames(const char* worker, FailedMessage failedMessage, OnGone onGone = nullptr)
	    : worker_(worker), failedMessage_(failedMessage), onGone_(onGone) {}

	// Takes stdout for the frames (claimStdoutForFrames: the firmware's prints go to stderr from now on). SIGPIPE is
	// ignored: serve gone (SIGKILLed) closes the pipe, and a write then fails with EPIPE, which send() handles, rather
	// than SIGPIPE killing the worker with its files left behind. False when stdout can't be taken.
	bool open(const std::string& id);
	bool active() const { return fd_ >= 0; }
	// Writes `msg` as a frame (nothing before open()). A write that fails means nobody reads the frames: serve is
	// gone, and so is whoever wanted the result. onGone runs, and the worker stops with _Exit(1).
	void send(const proto::FromEngine& msg);
	// Sends `make()` once 0.1 s of wall time has passed since the last one sent this way, and always when `force`.
	template <typename Make>
	void throttled(Make make, bool force = false) {
		const auto now = std::chrono::steady_clock::now();
		if (fd_ < 0 || (!force && now - last_ < std::chrono::milliseconds(100))) {
			return;
		}
		last_ = now;
		send(make());
	}
	void failed(const std::string& error, const std::string& freezeCode = "") {
		send(failedMessage_(id_, error, freezeCode));
	}
	const std::string& id() const { return id_; }

private:
	const char* worker_;
	FailedMessage failedMessage_;
	OnGone onGone_;
	std::string id_;
	int fd_ = -1;
	std::mutex mutex_;
	std::chrono::steady_clock::time_point last_{};
};

} // namespace deluge::engine::cli
