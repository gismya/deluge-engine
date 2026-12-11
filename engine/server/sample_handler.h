// The sample browser's reads in `serve` (E53, spec-v2 §13.2, §10.8): ListFolder and GetWaveform, from the card
// folder on the computer (sample_files.h), never the firmware. Capability `samples` (with ImportSample and
// OpenSound{kit_from_sample}, which the LiveEditor runs).
//
// - Each is a job on this handler's own thread, so a long file's waveform never holds the protocol thread (Heartbeat
//   goes on), and they run one at a time in the order they came: **every ListFolder gets exactly one reply,**
//   FolderListing or ErrorReply{list_folder}, and every GetWaveform one, Waveform or ErrorReply{get_waveform}, in the
//   order they came, so the GUI can match a refusal to its request by that order (a reply echoes the path, and a
//   Waveform the range).
// - The card folder is the current card's (the PiecesHandler's, `cardFolder`); none: ErrorReply "no card".
// - Everything else goes on to `next`.
//
// Portable: no firmware or Apple headers.
#pragma once

#include "server/handler.h"

#include <condition_variable>
#include <deque>
#include <functional>
#include <mutex>
#include <string>
#include <thread>

namespace deluge::engine::server {

class SampleHandler : public RequestHandler {
public:
	SampleHandler(std::function<std::string()> cardFolder, RequestHandler& next);
	~SampleHandler() override;

	static bool takes(const proto::ToEngine& msg);

	std::vector<std::string> capabilities() const override;
	HeartbeatStats heartbeatStats() const override { return next_.heartbeatStats(); }
	void onConnect(MessageSender& sender) override { next_.onConnect(sender); }
	void handle(const proto::ToEngine& msg, MessageSender& sender) override;
	// Waits for the job running, drops the rest (the client has gone), then `next`'s onShutdown.
	void onShutdown() override;

private:
	void run();
	static proto::FromEngine answer(const proto::ToEngine& msg, const std::string& cardFolder);

	std::function<std::string()> cardFolder_;
	RequestHandler& next_;
	std::mutex mutex_;
	std::condition_variable cv_;
	std::deque<std::pair<proto::ToEngine, MessageSender*>> jobs_;
	bool stopping_ = false;
	std::thread thread_;
};

} // namespace deluge::engine::server
