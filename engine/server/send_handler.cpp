#include "server/send_handler.h"

#include "send/sender.h"

#include <cstdio>

namespace deluge::engine::server {

namespace {

namespace snd = deluge::engine::send;

constexpr const char* kNoRoute =
    "no route to a Deluge here (serve --no-midi, or DELUGE_ENGINE_NO_DELUGE_MIDI set, without --deluge-udp)";

snd::ClashPolicy clashPolicy(proto::SendToDeluge::OnClash onClash) {
	switch (onClash) {
	case proto::SendToDeluge::REPLACE:
		return snd::ClashPolicy::Replace;
	case proto::SendToDeluge::KEEP_BOTH:
		return snd::ClashPolicy::KeepBoth;
	default:
		return snd::ClashPolicy::Ask;
	}
}

} // namespace

SendHandler::SendHandler(SendConfig config, RequestHandler& next) : config_(std::move(config)), next_(next) {
	if (!config_.devices) {
		config_.devices = std::make_shared<DevicesReporter>();
	}
	senderThread_ = std::thread([this] { runSends(); });
	portsThread_ = std::thread([this] { runPorts(); });
}

SendHandler::~SendHandler() {
	stopThreads();
}

std::vector<std::string> SendHandler::capabilities() const {
	std::vector<std::string> caps = next_.capabilities();
	if (config_.openLink) {
		caps.emplace_back(capabilities::kSendToDeluge);
	}
	return caps;
}

void SendHandler::onConnect(MessageSender& sender) {
	sender_.store(&sender);
	if (config_.listPorts) {
		config_.devices->setDelugePorts(config_.listPorts()); // goes out with the other lists when `next` starts it
	}
	if (config_.watchPorts && !watch_) {
		watch_ = config_.watchPorts([this] {
			// Maybe CoreMIDI's thread with its locks held: flag it for the ports thread and return.
			{
				std::lock_guard<std::mutex> lock(mutex_);
				portsChanged_ = true;
			}
			cv_.notify_all();
		});
	}
	next_.onConnect(sender);
}

void SendHandler::handle(const proto::ToEngine& msg, MessageSender& sender) {
	switch (msg.kind_case()) {
	case proto::ToEngine::kSendToDeluge:
		if (!config_.openLink) {
			sender.send(makeErrorReply("send_to_deluge", kNoRoute));
			return;
		}
		enqueue({msg.send_to_deluge().id(), msg.send_to_deluge().path(), msg.send_to_deluge().on_clash()});
		return;
	case proto::ToEngine::kCancelSend:
		if (!config_.openLink) {
			sender.send(makeErrorReply("cancel_send", kNoRoute));
			return;
		}
		cancel(msg.cancel_send().id());
		return;
	case proto::ToEngine::kSetDevices: {
		std::lock_guard<std::mutex> lock(mutex_);
		wantedPort_ = msg.set_devices().deluge_port();
	}
		next_.handle(msg, sender); // the audio and MIDI halves
		return;
	default:
		next_.handle(msg, sender);
		return;
	}
}

void SendHandler::onShutdown() {
	if (shutDown_) {
		return;
	}
	shutDown_ = true;
	stopThreads();
	watch_.reset();
	sender_.store(nullptr);
	next_.onShutdown();
}

void SendHandler::enqueue(Job job) {
	{
		std::lock_guard<std::mutex> lock(mutex_);
		if (stopping_) {
			return;
		}
		jobs_.push_back(std::move(job));
	}
	cv_.notify_all();
}

void SendHandler::cancel(const std::string& id) {
	std::vector<std::string> dropped;
	{
		std::lock_guard<std::mutex> lock(mutex_);
		if (running_ && *running_ == id) {
			cancelRunning_.store(true);
		}
		for (auto it = jobs_.begin(); it != jobs_.end();) {
			if (it->id == id) {
				dropped.push_back(it->id);
				it = jobs_.erase(it);
			}
			else {
				++it;
			}
		}
	}
	for (const std::string& queued : dropped) {
		sendDone(queued, false, "cancelled before it started", "");
	}
}

void SendHandler::runSends() {
	for (;;) {
		Job job;
		{
			std::unique_lock<std::mutex> lock(mutex_);
			cv_.wait(lock, [this] { return stopping_ || !jobs_.empty(); });
			if (stopping_) {
				return;
			}
			job = std::move(jobs_.front());
			jobs_.pop_front();
			running_ = job.id;
			cancelRunning_.store(false);
		}
		runOne(job);
		std::lock_guard<std::mutex> lock(mutex_);
		running_.reset();
	}
}

void SendHandler::runOne(const Job& job) {
	const std::string folder = config_.cardFolder ? config_.cardFolder() : std::string();
	if (folder.empty()) {
		sendDone(job.id, false, "no card folder: send SetCard first", "");
		return;
	}
	std::string wanted;
	{
		std::lock_guard<std::mutex> lock(mutex_);
		wanted = wantedPort_;
	}
	// The link opens only after the file has loaded (sendCardFileVia): a missing file never touches CoreMIDI.
	std::string port;
	const snd::LinkFactory openLink = [&](std::string* err) { return config_.openLink(wanted, &port, err); };

	snd::SendOptions options;
	options.onClash = clashPolicy(job.onClash);
	options.timeout = config_.requestTimeout;
	options.isCancelled = [this] { return cancelRunning_.load(); };
	auto last = std::chrono::steady_clock::time_point{};
	bool first = true;
	size_t lastFile = 0;
	options.onProgress = [&](const snd::SendProgress& p) {
		// The first and the last always, and the start and end of each file; at most one per interval between.
		const auto now = std::chrono::steady_clock::now();
		const bool fileEnd = p.plan != nullptr && p.current < p.plan->files.size()
		                     && p.fileDoneBytes == p.plan->files[p.current].size;
		const bool fileEdge = p.current != lastFile || p.fileDoneBytes == 0 || fileEnd;
		if (!first && !fileEdge && p.doneBytes < p.totalBytes && now - last < config_.progressInterval) {
			return;
		}
		first = false;
		last = now;
		lastFile = p.current;
		proto::FromEngine out;
		auto* progress = out.mutable_send_progress();
		progress->set_id(job.id);
		progress->set_done_bytes(p.doneBytes);
		progress->set_total_bytes(p.totalBytes);
		if (p.plan != nullptr) {
			for (const snd::PlannedFile& f : p.plan->files) {
				auto* file = progress->add_files();
				file->set_path(f.cardPath);
				file->set_size(f.size);
			}
			for (const std::string& present : p.plan->present) {
				progress->add_present(present);
			}
			progress->set_current(static_cast<uint32_t>(p.current));
			progress->set_file_done_bytes(p.fileDoneBytes);
		}
		send(out);
	};
	// The link closes inside: the Deluge's SysEx goes to the firmware again.
	const snd::SendResult res = snd::sendCardFileVia(openLink, folder, job.path, options);

	switch (res.status) {
	case snd::SendStatus::Ok:
		std::fprintf(stderr, "serve: sent %s to %s (%llu bytes, %zu files, %zu samples there already)\n",
		             res.delugePath.c_str(), port.c_str(), static_cast<unsigned long long>(res.bytesSent),
		             res.sent.size(), res.present.size());
		sendDone(job.id, true, "", res.delugePath, &res);
		return;
	case snd::SendStatus::Clash: {
		proto::FromEngine out;
		out.mutable_send_clash()->set_id(job.id);
		out.mutable_send_clash()->set_path(res.delugePath);
		send(out);
		return;
	}
	case snd::SendStatus::Cancelled:
	case snd::SendStatus::Error:
		std::fprintf(stderr, "serve: send %s to %s: %s\n", job.path.c_str(), port.c_str(), res.error.c_str());
		sendDone(job.id, false, res.error, res.delugePath, &res);
		return;
	}
}

void SendHandler::runPorts() {
	for (;;) {
		{
			std::unique_lock<std::mutex> lock(mutex_);
			cv_.wait(lock, [this] { return stopping_ || portsChanged_; });
			if (stopping_) {
				return;
			}
			portsChanged_ = false;
		}
		if (config_.listPorts) {
			config_.devices->setDelugePorts(config_.listPorts()); // sends Devices when the list changed
		}
	}
}

void SendHandler::send(const proto::FromEngine& msg) {
	if (MessageSender* s = sender_.load()) {
		s->send(msg);
	}
}

void SendHandler::sendDone(const std::string& id, bool ok, const std::string& error, const std::string& delugePath,
                           const snd::SendResult* result) {
	proto::FromEngine out;
	auto* done = out.mutable_send_done();
	done->set_id(id);
	done->set_ok(ok);
	done->set_error(error);
	done->set_deluge_path(delugePath);
	if (result != nullptr) {
		for (const std::string& path : result->sent) {
			done->add_sent(path);
		}
		for (const std::string& path : result->present) {
			done->add_present(path);
		}
		for (const snd::SampleSizeClash& c : result->sizeClashes) {
			auto* clash = done->add_size_clashes();
			clash->set_path(c.cardPath);
			clash->set_size(c.size);
			clash->set_deluge_size(c.delugeSize);
		}
		for (const std::string& path : result->missing) {
			done->add_missing(path);
		}
		done->set_bytes_sent(result->bytesSent);
	}
	send(out);
}

void SendHandler::stopThreads() {
	{
		std::lock_guard<std::mutex> lock(mutex_);
		stopping_ = true;
		jobs_.clear();
		cancelRunning_.store(true);
	}
	cv_.notify_all();
	if (senderThread_.joinable()) {
		senderThread_.join();
	}
	if (portsThread_.joinable()) {
		portsThread_.join();
	}
}

} // namespace deluge::engine::server
