// The sample browser's reads in `serve` (E53, spec-v2 §13.2, §10.8): ListFolder and GetWaveform, from the card
// folder on the computer (sample_files.h), never the firmware. Capability `samples` (with ImportSample and
// OpenSound{kit_from_sample}, which the LiveEditor runs).
//
// - Each is a job on this handler's own thread, so a long file's waveform never holds the protocol thread (Heartbeat
//   goes on), and they run one at a time in the order they came: **every ListFolder gets exactly one reply,**
//   FolderListing or ErrorReply{list_folder}, and every GetWaveform one, Waveform or ErrorReply{get_waveform}, in the
//   order they came, so the GUI can match a refusal to its request by that order (a reply echoes the path, and a
//   Waveform the range).
// - E54: ListDx7Bank, a .syx file's voice names, read in turn with them by `dx7BankNames` (serve passes the firmware's
//   reader, core::Engine::dx7BankNames): exactly one reply, Dx7Bank or ErrorReply{list_dx7_bank}. Without a reader it
//   goes on to `next` like any other message.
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
#include <string_view>
#include <thread>
#include <vector>

namespace deluge::engine::server {

class SampleHandler : public RequestHandler {
public:
	// A .syx file's voice names (E54): true with the names, false with why.
	using Dx7BankNames = std::function<bool(std::string_view bank, std::vector<std::string>* names, std::string* error)>;

	SampleHandler(std::function<std::string()> cardFolder, RequestHandler& next, Dx7BankNames dx7BankNames = nullptr);
	~SampleHandler() override;

	bool takes(const proto::ToEngine& msg) const;

	std::vector<std::string> capabilities() const override;
	HeartbeatStats heartbeatStats() const override { return next_.heartbeatStats(); }
	void onConnect(MessageSender& sender) override { next_.onConnect(sender); }
	void handle(const proto::ToEngine& msg, MessageSender& sender) override;
	// Waits for the job running, drops the rest (the client has gone), then `next`'s onShutdown.
	void onShutdown() override;

private:
	void run();
	proto::FromEngine answer(const proto::ToEngine& msg, const std::string& cardFolder) const;
	proto::FromEngine answerDx7Bank(const proto::ListDx7Bank& msg, const std::string& cardFolder) const;

	std::function<std::string()> cardFolder_;
	RequestHandler& next_;
	Dx7BankNames dx7BankNames_;
	std::mutex mutex_;
	std::condition_variable cv_;
	std::deque<std::pair<proto::ToEngine, MessageSender*>> jobs_;
	bool stopping_ = false;
	std::thread thread_;
};

} // namespace deluge::engine::server
