// `serve`'s Render player and audio output (E16). See player_handler.h.
#include "server/player_handler.h"

#include "pump/wav_reader.h"

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <sys/stat.h>

namespace deluge::engine::server {

namespace {

bool endsWithWav(const std::string& path) {
	if (path.size() < 4) {
		return false;
	}
	std::string tail = path.substr(path.size() - 4);
	std::transform(tail.begin(), tail.end(), tail.begin(), [](unsigned char c) { return std::tolower(c); });
	return tail == ".wav";
}

// The frame `seconds` falls on (negative: 0). False for NaN or infinity.
bool frameAt(double seconds, uint64_t* frame) {
	if (!std::isfinite(seconds)) {
		return false;
	}
	*frame = seconds <= 0.0 ? 0 : static_cast<uint64_t>(std::llround(seconds * pump::kSampleRate));
	return true;
}

std::vector<std::string> outputNames(const std::vector<pump::OutputDevice>& list) {
	std::vector<std::string> out;
	for (const pump::OutputDevice& d : list) {
		out.push_back(d.name);
	}
	return out;
}

proto::FromEngine positionMessage(const std::string& path, uint64_t frame) {
	proto::FromEngine out;
	auto* p = out.mutable_position();
	p->set_wav_path(path);
	p->set_time_s(static_cast<double>(frame) / pump::kSampleRate);
	return out;
}

} // namespace

PlayerHandler::PlayerHandler(pump::Mixer& mixer, pump::OutputSwitch& outputs, PlayerConfig config,
                             RequestHandler& next)
    : mixer_(mixer), outputs_(outputs), config_(std::move(config)), next_(next), renders_(mixer), auditions_(mixer),
      devices_(config_.devices ? config_.devices : std::make_shared<DevicesReporter>()) {
	const auto tickFrames = static_cast<uint32_t>(config_.positionInterval.count() * pump::kSampleRate / 1000);
	renders_.setTick(&wake_, tickFrames);
	mixer_.addSource(&renders_);
	mixer_.addSource(&auditions_);
	thread_ = std::thread([this] { run(); });
}

PlayerHandler::~PlayerHandler() {
	{
		std::lock_guard<std::mutex> lock(mutex_);
		stopping_ = true;
		sender_ = nullptr;
	}
	wake_.release();
	if (thread_.joinable()) {
		thread_.join();
	}
	watch_.reset();
	mixer_.removeSource(&renders_);
	mixer_.removeSource(&auditions_);
}

bool PlayerHandler::takes(const proto::ToEngine& msg) {
	switch (msg.kind_case()) {
	case proto::ToEngine::kPlay:
	case proto::ToEngine::kSeek:
	case proto::ToEngine::kStop:
	case proto::ToEngine::kSetDevices:
		return true;
	case proto::ToEngine::kAudition:
		return endsWithWav(msg.audition().path());
	default:
		return false;
	}
}

void PlayerHandler::onConnect(MessageSender& sender) {
	{
		std::lock_guard<std::mutex> lock(mutex_);
		sender_ = &sender;
	}
	const std::vector<pump::OutputDevice> list = config_.listOutputs ? config_.listOutputs()
	                                                                 : std::vector<pump::OutputDevice>{};
	devices_->setAudioOutputs(outputNames(list));
	devices_->start(sender); // spec §7.4: Devices at start, with the MIDI inputs the LiveHandler put in
	if (config_.watchOutputs && !watch_) {
		watch_ = config_.watchOutputs([this](const std::vector<pump::OutputDevice>& list) { outputsChanged(list); });
	}
	next_.onConnect(sender);
}

void PlayerHandler::outputsChanged(const std::vector<pump::OutputDevice>& list) {
	const std::string fellBack = outputs_.outputsChanged(list);
	devices_->setAudioOutputs(outputNames(list)); // sends Devices when the names changed
	std::lock_guard<std::mutex> lock(mutex_);
	if (!fellBack.empty()) {
		std::fprintf(stderr, "serve: %s\n", fellBack.c_str());
		sendLocked(makeErrorReply("set_devices", fellBack));
	}
}

void PlayerHandler::sendLocked(const proto::FromEngine& msg) {
	if (sender_ != nullptr) {
		sender_->send(msg);
	}
}

void PlayerHandler::handle(const proto::ToEngine& msg, MessageSender& sender) {
	switch (msg.kind_case()) {
	case proto::ToEngine::kPlay:
		play(msg.play(), sender);
		return;
	case proto::ToEngine::kSeek:
		seek(msg.seek(), sender);
		return;
	case proto::ToEngine::kStop:
		stop();
		return;
	case proto::ToEngine::kSetDevices:
		setDevices(msg.set_devices(), sender);
		return;
	case proto::ToEngine::kAudition:
		if (takes(msg)) {
			audition(msg.audition(), sender);
			return;
		}
		break;
	default:
		break;
	}
	next_.handle(msg, sender);
}

void PlayerHandler::play(const proto::Play& msg, MessageSender& sender) {
	uint64_t frame = 0;
	if (msg.wav_path().empty() || !frameAt(msg.position_s(), &frame)) {
		sender.send(makeErrorReply("play", msg.wav_path().empty() ? "Play needs a wav_path"
		                                                          : "Play's position_s is not a number"));
		return;
	}
	if (!outputs_.running()) {
		sender.send(makeErrorReply("play", "no audio output is playing (" + outputs_.description() + ")"));
		return;
	}
	{
		std::lock_guard<std::mutex> lock(mutex_);
		playJob_ = Job{msg.wav_path(), msg.wav_path(), msg.position_s(), pump::PlayerSource::kToEnd, ++generation_};
	}
	wake_.release();
}

void PlayerHandler::seek(const proto::Seek& msg, MessageSender& sender) {
	uint64_t frame = 0;
	if (!frameAt(msg.position_s(), &frame)) {
		sender.send(makeErrorReply("seek", "Seek's position_s is not a number"));
		return;
	}
	std::lock_guard<std::mutex> lock(mutex_);
	if (playJob_) {
		playJob_->position = msg.position_s(); // still decoding: it starts there
		return;
	}
	if (playing_.empty()) {
		return; // nothing plays: nothing to move (the GUI's playhead is its own)
	}
	// An ended Render gets no ticks, so a file deleted since would go unnoticed: look before playing any of it.
	const pump::PlayerSource::Status st = renders_.status();
	struct stat sb {};
	if (st.track && ::stat(playingFileLocked(st.track).c_str(), &sb) != 0) {
		playingFileGoneLocked(st.track);
		return;
	}
	if (renders_.seek(frame)) { // an ended Render plays again from there
		lastSent_ = std::min<uint64_t>(frame, renders_.status().track->frames());
		sendLocked(positionMessage(playing_, lastSent_));
		wake_.release();
	}
}

void PlayerHandler::stop() {
	std::lock_guard<std::mutex> lock(mutex_);
	playJob_.reset();
	++generation_;
	renders_.stop();
	playing_.clear();
}

void PlayerHandler::audition(const proto::Audition& msg, MessageSender& sender) {
	const std::string folder = config_.cardFolder ? config_.cardFolder() : std::string();
	if (folder.empty()) {
		sender.send(makeErrorReply("audition", "no card folder to audition " + msg.path() + " from: send SetCard"));
		return;
	}
	if (!msg.path().empty() && msg.path().front() == '/') {
		sender.send(makeErrorReply("audition", "an audition path is relative to the card folder: " + msg.path()));
		return;
	}
	if (!outputs_.running()) {
		sender.send(makeErrorReply("audition", "no audio output is playing (" + outputs_.description() + ")"));
		return;
	}
	Job job;
	job.path = folder + (folder.back() == '/' ? "" : "/") + msg.path();
	job.reported = msg.path();
	job.frames = msg.ms() == 0 ? pump::PlayerSource::kToEnd : uint64_t{msg.ms()} * pump::kSampleRate / 1000;
	job.startFrame = msg.start_frame();
	job.endFrame = msg.end_frame();
	if (job.endFrame != 0 && job.startFrame >= job.endFrame) {
		sender.send(makeErrorReply("audition", "start_frame " + std::to_string(job.startFrame)
		                                           + " isn't before end_frame " + std::to_string(job.endFrame)));
		return;
	}
	{
		std::lock_guard<std::mutex> lock(mutex_);
		job.generation = ++generation_;
		auditionJob_ = std::move(job);
	}
	wake_.release();
}

void PlayerHandler::setDevices(const proto::SetDevices& msg, MessageSender& sender) {
	pump::AudioSpec spec;
	if (msg.audio_output().empty()) {
		spec.kind = pump::AudioSpec::Kind::Default;
	}
	else {
		spec.kind = pump::AudioSpec::Kind::Named; // a name from Devices (or a UID): never the null/default keywords
		spec.name = msg.audio_output();
	}
	if (outputs_.pinnedToNull()) {
		std::fprintf(stderr, "serve: --audio null: keeping the null output (SetDevices asked for %s)\n",
		             msg.audio_output().empty() ? "the system default" : ("'" + msg.audio_output() + "'").c_str());
		return;
	}
	std::string err;
	if (!outputs_.select(spec, &err)) {
		sender.send(makeErrorReply("set_devices", "audio output " + pump::describe(spec) + ": " + err + "; playing to "
		                                              + outputs_.description()));
		return;
	}
	std::fprintf(stderr, "serve: audio output: %s\n", outputs_.description().c_str());
}

std::shared_ptr<const pump::Track> PlayerHandler::load(const Job& job, std::vector<CacheEntry>& cache, size_t entries,
                                                       std::string* err) {
	struct stat st {};
	if (::stat(job.path.c_str(), &st) != 0) {
		*err = "cannot open " + job.reported + ": " + std::strerror(errno);
		return nullptr;
	}
	const int64_t mtimeNs = static_cast<int64_t>(st.st_mtimespec.tv_sec) * 1000000000 + st.st_mtimespec.tv_nsec;
	{
		std::lock_guard<std::mutex> lock(cacheMutex_);
		for (auto it = cache.begin(); it != cache.end(); ++it) {
			if (it->path == job.path) {
				if (it->size == static_cast<uint64_t>(st.st_size) && it->mtimeNs == mtimeNs
				    && it->inode == static_cast<uint64_t>(st.st_ino)) {
					CacheEntry hit = std::move(*it);
					cache.erase(it);
					cache.push_back(std::move(hit));
					return cache.back().track;
				}
				cache.erase(it); // the file changed
				break;
			}
		}
	}
	pump::WavAudio audio;
	if (!pump::readWavFile(job.path, &audio, err, &cancelDecode_)) {
		return nullptr;
	}
	auto track = std::make_shared<pump::Track>();
	track->path = job.reported;
	track->samples = std::move(audio.samples);
	track->sourceRate = audio.sourceRate;
	track->sourceFrames = audio.sourceFrames;
	std::lock_guard<std::mutex> lock(cacheMutex_);
	cache.push_back(CacheEntry{job.path, static_cast<uint64_t>(st.st_size), mtimeNs,
	                           static_cast<uint64_t>(st.st_ino), track});
	while (cache.size() > std::max<size_t>(entries, 1)) {
		cache.erase(cache.begin());
	}
	return track;
}

bool PlayerHandler::auditionRange(const Job& job, const pump::Track& track, uint64_t* from, uint64_t* frames,
                                  std::string* err) {
	if (job.startFrame == 0 && job.endFrame == 0) {
		return true; // the whole file
	}
	const uint64_t end = job.endFrame == 0 ? track.sourceFrames : job.endFrame;
	if (job.startFrame >= end || end > track.sourceFrames || track.sourceRate == 0) {
		*err = "the range " + std::to_string(job.startFrame) + " to " + std::to_string(end) + " is outside "
		       + job.reported + " (" + std::to_string(track.sourceFrames) + " frames)";
		return false;
	}
	// The file's frames at the player's rate, as the reader resamples them (its last frame rounded up).
	const uint64_t rate = track.sourceRate;
	*from = job.startFrame * pump::kSampleRate / rate;
	const uint64_t to = std::min<uint64_t>((end * pump::kSampleRate + rate - 1) / rate, track.frames());
	*frames = std::min(*frames, to - *from);
	return true;
}

void PlayerHandler::run() {
	std::unique_lock<std::mutex> lock(mutex_);
	while (!stopping_) {
		if (auditionJob_) {
			const Job job = *auditionJob_;
			auditionJob_.reset();
			lock.unlock();
			std::string err;
			std::shared_ptr<const pump::Track> track = load(job, auditionCache_, 1, &err);
			lock.lock();
			if (stopping_) {
				break;
			}
			if (!track) {
				sendLocked(makeErrorReply("audition", err));
			}
			else if (!auditionJob_) { // a newer audition replaces this one before it starts
				uint64_t from = 0;
				uint64_t frames = job.frames;
				if (!auditionRange(job, *track, &from, &frames, &err)) {
					sendLocked(makeErrorReply("audition", err));
				}
				else {
					auditions_.play(std::move(track), from, frames, config_.auditionFadeFrames);
				}
			}
			continue;
		}
		if (playJob_ && playJob_->generation != 0) {
			const Job job = *playJob_;
			lock.unlock();
			std::string err;
			std::shared_ptr<const pump::Track> track = load(job, cache_, config_.cacheEntries, &err);
			lock.lock();
			if (stopping_) {
				break;
			}
			if (!playJob_ || playJob_->generation != job.generation) {
				continue; // stopped, or a newer Play: drop this one
			}
			const double position = playJob_->position; // a Seek while it decoded moved it
			playJob_.reset();
			if (!track) {
				renders_.stop();
				playing_.clear();
				sendLocked(makeErrorReply("play", err));
				continue;
			}
			uint64_t frame = 0;
			frameAt(position, &frame);
			renders_.play(std::move(track), frame); // A/B: the old track plays until this very block
			playing_ = job.reported;
			lastSent_ = std::min<uint64_t>(frame, renders_.status().track->frames());
			sendLocked(positionMessage(playing_, lastSent_));
			continue;
		}
		if (!playing_.empty()) {
			tickLocked(); // a tick from the audio clock (or a command: then the frame hasn't moved, and nothing goes)
		}
		lock.unlock();
		wake_.acquire(); // untimed: every command that gives this thread work, and every tick, releases
		while (wake_.try_acquire()) {
			// ticks that piled up while this thread was busy (decoding) make one Position, not a burst
		}
		lock.lock();
	}
}

void PlayerHandler::tickLocked() {
	const pump::PlayerSource::Status st = renders_.status();
	if (!st.track) {
		playing_.clear();
		return;
	}
	struct stat sb {};
	if (::stat(playingFileLocked(st.track).c_str(), &sb) != 0) {
		playingFileGoneLocked(st.track);
		return;
	}
	// At the end: one last Position, then quiet. The Render stays cued, so a Seek plays it again (the GUI still
	// thinks it plays; its Stop lets go of it).
	if (st.frame != lastSent_) {
		lastSent_ = st.frame;
		sendLocked(positionMessage(playing_, st.frame));
	}
}

std::string PlayerHandler::playingFileLocked(const std::shared_ptr<const pump::Track>& track) {
	std::lock_guard<std::mutex> lock(cacheMutex_);
	for (const CacheEntry& e : cache_) {
		if (e.track == track) {
			return e.path;
		}
	}
	return track->path; // a Render's path is the client's own
}

void PlayerHandler::playingFileGoneLocked(const std::shared_ptr<const pump::Track>& track) {
	// Spec §6.5: the GUI owns the files and may delete them. Stop, say so, and don't keep it.
	renders_.stop();
	const std::string path = playing_;
	playing_.clear();
	{
		std::lock_guard<std::mutex> lock(cacheMutex_);
		std::erase_if(cache_, [&](const CacheEntry& e) { return e.track == track; });
	}
	std::fprintf(stderr, "serve: %s disappeared while it played: stopped\n", path.c_str());
	sendLocked(makeErrorReply("play", path + " disappeared while it played; playback stopped"));
}

void PlayerHandler::onShutdown() {
	cancelDecode_.store(true);
	{
		std::lock_guard<std::mutex> lock(mutex_);
		stopping_ = true;
	}
	wake_.release();
	if (thread_.joinable()) {
		thread_.join();
	}
	watch_.reset(); // waits for a change notification in progress; outputsChanged takes mutex_, so not held here
	{
		std::lock_guard<std::mutex> lock(mutex_);
		renders_.stop();
		auditions_.stop();
		playing_.clear();
		sender_ = nullptr;
	}
	devices_->stop();
	next_.onShutdown();
}

} // namespace deluge::engine::server
