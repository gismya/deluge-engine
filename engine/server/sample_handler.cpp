// The sample browser's reads in serve (E53). See sample_handler.h.
#include "server/sample_handler.h"

#include "server/sample_files.h"
#include "server/utf8_text.h"

#include <optional>

namespace deluge::engine::server {

SampleHandler::SampleHandler(std::function<std::string()> cardFolder, RequestHandler& next, Dx7BankNames dx7BankNames)
    : cardFolder_(std::move(cardFolder)), next_(next), dx7BankNames_(std::move(dx7BankNames)),
      thread_([this] { run(); }) {}

SampleHandler::~SampleHandler() {
	{
		std::lock_guard<std::mutex> lock(mutex_);
		stopping_ = true;
		jobs_.clear();
	}
	cv_.notify_all();
	if (thread_.joinable()) {
		thread_.join();
	}
}

bool SampleHandler::takes(const proto::ToEngine& msg) const {
	return msg.kind_case() == proto::ToEngine::kListFolder || msg.kind_case() == proto::ToEngine::kGetWaveform
	       || (msg.kind_case() == proto::ToEngine::kListDx7Bank && dx7BankNames_ != nullptr);
}

std::vector<std::string> SampleHandler::capabilities() const {
	std::vector<std::string> caps = next_.capabilities();
	caps.emplace_back(capabilities::kSamples);
	return caps;
}

void SampleHandler::handle(const proto::ToEngine& msg, MessageSender& sender) {
	if (!takes(msg)) {
		next_.handle(msg, sender);
		return;
	}
	{
		std::lock_guard<std::mutex> lock(mutex_);
		if (stopping_) {
			return;
		}
		jobs_.emplace_back(msg, &sender);
	}
	cv_.notify_all();
}

void SampleHandler::onShutdown() {
	{
		std::lock_guard<std::mutex> lock(mutex_);
		stopping_ = true;
		jobs_.clear();
	}
	cv_.notify_all();
	if (thread_.joinable()) {
		thread_.join();
	}
	next_.onShutdown();
}

void SampleHandler::run() {
	std::unique_lock<std::mutex> lock(mutex_);
	for (;;) {
		cv_.wait(lock, [&] { return stopping_ || !jobs_.empty(); });
		if (stopping_) {
			return;
		}
		auto [msg, sender] = std::move(jobs_.front());
		jobs_.pop_front();
		lock.unlock();
		const proto::FromEngine reply = answer(msg, cardFolder_ ? cardFolder_() : std::string());
		lock.lock();
		if (!stopping_) {
			sender->send(reply); // the sender lives until onShutdown, which waits for this
		}
	}
}

proto::FromEngine SampleHandler::answerDx7Bank(const proto::ListDx7Bank& msg, const std::string& cardFolder) const {
	const sample_files::Dx7File file = sample_files::readDx7Bank(cardFolder, msg.path());
	if (!file.ok) {
		return makeErrorReply("list_dx7_bank", utf8_text::valid(file.error));
	}
	std::vector<std::string> names;
	std::string error;
	if (!dx7BankNames_(file.bytes, &names, &error)) {
		return makeErrorReply("list_dx7_bank", utf8_text::valid(error));
	}
	proto::FromEngine out;
	proto::Dx7Bank* reply = out.mutable_dx7_bank();
	reply->set_path(msg.path());
	for (const std::string& name : names) {
		reply->add_names(utf8_text::valid(name)); // DX7Cartridge::normalizePgmName leaves ASCII only
	}
	return out;
}

proto::FromEngine SampleHandler::answer(const proto::ToEngine& msg, const std::string& cardFolder) const {
	if (msg.kind_case() == proto::ToEngine::kListDx7Bank) {
		if (cardFolder.empty()) {
			return makeErrorReply("list_dx7_bank", "no card: send SetCard first");
		}
		return answerDx7Bank(msg.list_dx7_bank(), cardFolder);
	}
	const bool list = msg.kind_case() == proto::ToEngine::kListFolder;
	const char* command = list ? "list_folder" : "get_waveform";
	if (cardFolder.empty()) {
		return makeErrorReply(command, "no card: send SetCard first");
	}
	proto::FromEngine out;
	if (list) {
		const std::string& path = msg.list_folder().path();
		const sample_files::Listing l = sample_files::listFolder(cardFolder, path);
		if (!l.ok) {
			return makeErrorReply(command, utf8_text::valid(l.error));
		}
		proto::FolderListing* reply = out.mutable_folder_listing();
		reply->set_path(path);
		for (const sample_files::FolderInfo& f : l.folders) {
			proto::FolderEntry* e = reply->add_folders();
			e->set_name(f.name);
			e->set_file_count(f.fileCount);
		}
		for (const sample_files::FileInfo& f : l.files) {
			proto::FileEntry* e = reply->add_files();
			e->set_name(f.name);
			e->set_size(f.size);
		}
		return out;
	}
	const proto::GetWaveform& g = msg.get_waveform();
	const std::optional<uint64_t> start = g.has_start_frame() ? std::optional<uint64_t>(g.start_frame()) : std::nullopt;
	const std::optional<uint64_t> end = g.has_end_frame() ? std::optional<uint64_t>(g.end_frame()) : std::nullopt;
	const sample_files::Waveform w = sample_files::waveform(cardFolder, g.path(), start, end);
	if (!w.ok) {
		return makeErrorReply(command, utf8_text::valid(w.error));
	}
	proto::Waveform* reply = out.mutable_waveform();
	reply->set_path(g.path());
	reply->set_frames(w.frames);
	reply->set_sample_rate(w.sampleRate);
	reply->set_channels(w.channels);
	reply->set_start_frame(w.startFrame);
	reply->set_end_frame(w.endFrame);
	for (const auto& [lo, hi] : w.peaks) {
		proto::PeakPair* p = reply->add_peaks();
		p->set_min(lo);
		p->set_max(hi);
	}
	reply->set_cycle_frames(w.cycleFrames);
	return out;
}

} // namespace deluge::engine::server
