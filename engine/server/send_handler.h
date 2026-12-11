// `serve`'s Send to a Deluge (E61, spec-v2 §7, §10.4): SendToDeluge, CancelSend, the Deluge half of SetDevices and
// Devices, and capability `send_to_deluge`. It sits in front of the LiveHandler and passes on everything else.
//
// - A sender thread runs the sends, one at a time in the order they came, never the engine thread; it calls no
//   firmware code (spec-v2 §3.8 changes). Each send opens the link (SendConfig::openLink: the CoreMIDI port found by
//   name or SetDevices.deluge_port, or the UDP link of `--deluge-udp`), runs send::sendCardFileVia from the card
//   folder (the file and the samples it names, E55), and closes the link.
// - SendToDeluge{id, path, on_clash} -> SendProgress{id, done_bytes, total_bytes, files, current, file_done_bytes,
//   present} as blocks go (the first and last, and each file's start and end, always; at most one per
//   progressInterval between) -> SendDone{id, ok, error, deluge_path, sent, present, size_clashes, missing,
//   bytes_sent}. With ASK and a clash:
//   SendClash{id, path} instead of SendDone, and the send stops (the GUI sends again with REPLACE or KEEP_BOTH).
// - CancelSend{id}: a send that runs stops after its current request, closes the file and deletes the partial file
//   (send::SendOptions::isCancelled); a queued one never starts. Either answers SendDone{id, ok: false, "cancelled
//   ..."}.
//   An id that is neither (it has finished) is ignored.
// - SetDevices.deluge_port: the port the next sends use (empty: found by name, spec-v2 §7.1); passed on to `next`.
// - Devices.deluge_ports: the candidates (SendConfig::listPorts) at connect, then whenever they change.
//
// Portable: no firmware or Apple headers.
#pragma once

#include "send/link.h"
#include "send/sender.h"
#include "server/devices.h"
#include "server/handler.h"

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

namespace deluge::engine::server {

struct SendConfig {
	// The card folder sends read from (the PiecesHandler's: `serve --card`, then each SetCard). Empty: none yet.
	std::function<std::string()> cardFolder;
	// Opens the link to the Deluge for one send: `wanted` is SetDevices.deluge_port (empty: found by name). `portOut`:
	// the port it took. Null with `err` when there is no Deluge. Called on the sender thread. Empty: no route (serve
	// --no-midi, or DELUGE_ENGINE_NO_DELUGE_MIDI set, without --deluge-udp), and SendToDeluge answers ErrorReply.
	std::function<std::unique_ptr<send::SysexLink>(const std::string& wanted, std::string* portOut, std::string* err)>
	    openLink;
	// Devices.deluge_ports now. Empty function: none.
	std::function<std::vector<std::string>()> listPorts;
	// Calls `onChange` when the ports may have changed (from any thread, maybe with locks held: it only flags), until
	// the handle is destroyed. Empty function: the list never changes.
	std::function<std::shared_ptr<void>(std::function<void()> onChange)> watchPorts;
	// Shared with the other handlers (Devices carries every list). Null: one of its own.
	std::shared_ptr<DevicesReporter> devices;
	// Per request (spec-v2 §7.2: 2 s).
	std::chrono::milliseconds requestTimeout{2000};
	std::chrono::milliseconds progressInterval{50};
};

class SendHandler : public RequestHandler {
public:
	SendHandler(SendConfig config, RequestHandler& next);
	~SendHandler() override;

	std::vector<std::string> capabilities() const override;
	HeartbeatStats heartbeatStats() const override { return next_.heartbeatStats(); }
	void onConnect(MessageSender& sender) override;
	void handle(const proto::ToEngine& msg, MessageSender& sender) override;
	// Cancels the send that runs and the queued ones (without replies), waits for the sender thread, then `next`'s.
	void onShutdown() override;

private:
	struct Job {
		std::string id;
		std::string path;
		proto::SendToDeluge::OnClash onClash = proto::SendToDeluge::ASK;
	};

	void enqueue(Job job);
	void cancel(const std::string& id);
	void runSends();
	void runOne(const Job& job);
	void runPorts();
	void send(const proto::FromEngine& msg);
	void sendDone(const std::string& id, bool ok, const std::string& error, const std::string& delugePath,
	              const deluge::engine::send::SendResult* result = nullptr);
	void stopThreads();

	SendConfig config_;
	RequestHandler& next_;
	std::atomic<MessageSender*> sender_{nullptr};

	std::mutex mutex_; // everything below
	std::condition_variable cv_;
	std::deque<Job> jobs_;
	std::optional<std::string> running_; // the id of the send that runs
	std::atomic<bool> cancelRunning_{false};
	std::string wantedPort_;
	bool portsChanged_ = false;
	bool stopping_ = false;
	std::thread senderThread_;
	std::thread portsThread_;
	std::shared_ptr<void> watch_;
	bool shutDown_ = false;
};

} // namespace deluge::engine::server
