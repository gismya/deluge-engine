// A worker's protocol frames on stdout. See worker_frames.h.
#include "cli/worker_frames.h"

#include "cli/piece_cmd.h"
#include "server/framing.h"

#include <csignal>
#include <cstdio>
#include <cstdlib>

namespace deluge::engine::cli {

bool WorkerFrames::open(const std::string& id) {
	id_ = id;
	std::signal(SIGPIPE, SIG_IGN);
	fd_ = claimStdoutForFrames();
	return fd_ >= 0;
}

void WorkerFrames::send(const proto::FromEngine& msg) {
	if (fd_ < 0) {
		return;
	}
	std::lock_guard<std::mutex> lock(mutex_);
	if (!server::writeProtoFrame(fd_, msg)) {
		if (onGone_ != nullptr) {
			onGone_(msg);
		}
		std::fprintf(stderr, "%s: serve is gone (a frame write failed): stopping\n", worker_);
		std::_Exit(1);
	}
}

} // namespace deluge::engine::cli
