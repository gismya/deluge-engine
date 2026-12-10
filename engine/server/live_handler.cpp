// `serve`'s live firmware (E12). See live_handler.h.
#include "server/live_handler.h"

#include "server/render_messages.h"

#include <algorithm>
#include <cctype>
#include <climits>
#include <cstdlib>
#include <cstdio>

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

std::string quotedList(const std::vector<std::string>& names) {
	std::string out;
	for (const std::string& n : names) {
		out += (out.empty() ? "'" : ", '") + n + "'";
	}
	return out;
}

// A card folder as a real path, so the same folder written another way compares equal. One that doesn't exist (yet)
// is compared as written, without trailing slashes.
std::string canonicalCard(const std::string& folder) {
	char resolved[PATH_MAX];
	if (::realpath(folder.c_str(), resolved) != nullptr) {
		return resolved;
	}
	std::string out = folder;
	while (out.size() > 1 && out.back() == '/') {
		out.pop_back();
	}
	return out;
}

std::vector<std::string> names(const std::vector<pump::MidiInputDevice>& inputs) {
	std::vector<std::string> out;
	out.reserve(inputs.size());
	for (const pump::MidiInputDevice& d : inputs) {
		out.push_back(d.name);
	}
	return out;
}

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

} // namespace

bool LiveHandler::InputSink::push(const uint8_t* bytes, size_t len) {
	if (!owner_.booted_.load(std::memory_order_acquire) || !owner_.firmware_.midiIn(bytes, len)) {
		return false;
	}
	owner_.markActivity(bytes, len);
	return true;
}

LiveHandler::LiveHandler(LiveFirmware& firmware, LiveConfig config, RequestHandler& next)
    : firmware_(firmware), config_(std::move(config)), next_(next) {
	if (!config_.devices) {
		config_.devices = std::make_shared<DevicesReporter>();
	}
	firmware_.setOnFreeze([this](const LiveFreeze& f) {
		// On the freezing thread, just before the exit: straight to the socket.
		proto::FromEngine out;
		auto* freeze = out.mutable_freeze();
		freeze->set_code(f.code);
		freeze->set_message(f.message);
		freeze->set_loaded(f.loaded);
		send(out);
	});
	liveThread_ = std::thread([this] { runJobs(); });
	reportThread_ = std::thread([this] { runReports(); });
}

LiveHandler::~LiveHandler() {
	midi_.reset();
	stopThreads();
	firmware_.setOnFreeze(nullptr);
}

bool LiveHandler::takes(const proto::ToEngine& msg) {
	switch (msg.kind_case()) {
	case proto::ToEngine::kSetCard:
	case proto::ToEngine::kSetSetup:
	case proto::ToEngine::kNote:
	case proto::ToEngine::kSetDevices:
	case proto::ToEngine::kPlayPiece:
	case proto::ToEngine::kStopPiece:
		return true;
	case proto::ToEngine::kAudition:
		return !endsWithWav(msg.audition().path());
	default:
		return false;
	}
}

std::vector<std::string> LiveHandler::capabilities() const {
	std::vector<std::string> caps = next_.capabilities();
	caps.emplace_back(capabilities::kSetups);
	caps.emplace_back(capabilities::kAudition);
	caps.emplace_back(capabilities::kPlayLive);
	return caps;
}

HeartbeatStats LiveHandler::heartbeatStats() const {
	if (!booted_.load(std::memory_order_acquire)) {
		return next_.heartbeatStats();
	}
	const LiveStats s = firmware_.stats();
	return {s.voices, s.cpuLoad, s.underruns};
}

void LiveHandler::onConnect(MessageSender& sender) {
	sender_.store(&sender);
	if (config_.listMidi) {
		std::string err;
		const std::vector<pump::MidiInputDevice> list = config_.listMidi(&err);
		if (!err.empty()) {
			std::fprintf(stderr, "serve: MIDI inputs: %s\n", err.c_str());
		}
		config_.devices->setMidiInputs(names(list)); // goes out with the outputs when next_ starts the reporter
	}
	if (config_.openMidi && !midi_) {
		pump::MidiInputOptions options;
		options.virtualName = config_.midiVirtualName;
		options.onInputsChanged = [this](const std::vector<pump::MidiInputDevice>& list) {
			// CoreMIDI's thread, its locks held: hand the list over and return.
			{
				std::lock_guard<std::mutex> lock(reportMutex_);
				inputsChanged_ = names(list);
			}
			reportCv_.notify_all();
		};
		midi_ = config_.openMidi(sink_, options, &midiError_);
		if (midi_) {
			midi_->select(pump::MidiInputSelection{}); // every input, until SetDevices names some (spec §7.4)
			std::fprintf(stderr, "serve: MIDI in: every input, and the virtual input '%s'\n",
			             midi_->virtualName().c_str());
		}
		else {
			std::fprintf(stderr, "serve: MIDI in unavailable: %s\n", midiError_.c_str());
		}
	}
	next_.onConnect(sender);
}

void LiveHandler::handle(const proto::ToEngine& msg, MessageSender& sender) {
	switch (msg.kind_case()) {
	case proto::ToEngine::kSetCard:
		setCard(msg, sender);
		return;
	case proto::ToEngine::kSetSetup: {
		LiveSetup setup;
		for (const proto::SetupBinding& b : msg.set_setup().bindings()) {
			setup.bindings.push_back({b.channel(), b.path()});
		}
		setup.fxSong = msg.set_setup().fx_song();
		enqueue([this, setup = std::move(setup)] { runSetup(setup); });
		return;
	}
	case proto::ToEngine::kNote:
		note(msg.note(), sender);
		return;
	case proto::ToEngine::kPlayPiece: {
		core::PieceRequest piece;
		std::string error;
		if (!pieceRequestFromRecipe(msg.play_piece().recipe(), &piece, &error)) {
			sender.send(makeErrorReply("play_piece", error));
			return;
		}
		enqueue([this, piece = std::move(piece)] { runPlayPiece(piece); });
		return;
	}
	case proto::ToEngine::kStopPiece:
		enqueue([this] { runStopPiece(); });
		return;
	case proto::ToEngine::kSetDevices:
		setDevices(msg.set_devices(), sender);
		next_.handle(msg, sender); // the audio half
		return;
	case proto::ToEngine::kAudition:
		if (takes(msg)) {
			const proto::Audition& a = msg.audition();
			const uint32_t ms = a.ms() == 0 ? config_.defaultAuditionMs : a.ms();
			const uint8_t velocity =
			    a.velocity() == 0 ? 100 : static_cast<uint8_t>(std::min<uint32_t>(a.velocity(), 127));
			const uint8_t noteNumber = static_cast<uint8_t>(std::min<uint32_t>(a.note(), 127));
			enqueue([this, path = a.path(), noteNumber, velocity, ms] { runAudition(path, noteNumber, velocity, ms); });
			return;
		}
		break;
	default:
		break;
	}
	next_.handle(msg, sender);
}

void LiveHandler::setCard(const proto::ToEngine& msg, MessageSender& sender) {
	const std::string& folder = msg.set_card().folder();
	bool changed = false;
	bool queueBoot = false;
	std::string playing;
	{
		std::lock_guard<std::mutex> lock(jobsMutex_);
		if (bootStarted_ && canonicalCard(folder) != canonicalCard(bootedCard_)) {
			changed = true;
			playing = bootedCard_;
		}
		else if (!bootStarted_) {
			queueBoot = !cardWanted_.has_value(); // one boot job; a SetCard before it starts changes its card
			cardWanted_ = folder;
		}
	}
	if (changed) {
		const std::string text = "the live Engine plays the card it started on (" + playing
		                         + "); it restarts to play " + folder;
		std::fprintf(stderr, "serve: %s\n", text.c_str());
		// The GUI knows a planned restart by the reason (spec §7.7); the text is for humans.
		proto::FromEngine reply = makeErrorReply("set_card", text);
		reply.mutable_error()->set_reason(proto::ErrorReply::REASON_CARD_RESTART);
		sender.send(reply);
		if (config_.onRestart) {
			config_.onRestart();
		}
		return;
	}
	next_.handle(msg, sender); // CardStatus, Catalog and Genres come from the helper
	if (queueBoot) {
		enqueue([this] { boot(); });
	}
}

void LiveHandler::note(const proto::Note& msg, MessageSender& sender) {
	if (msg.channel() < 1 || msg.channel() > 16 || msg.note() > 127 || msg.velocity() > 127) {
		sender.send(makeErrorReply("note", "a Note needs channel 1-16, note 0-127 and velocity 0-127"));
		return;
	}
	if (!booted_.load(std::memory_order_acquire)) {
		sender.send(makeErrorReply("note", "the live Engine isn't running: send SetCard first"));
		return;
	}
	const uint8_t channel = static_cast<uint8_t>(msg.channel() - 1);
	uint8_t bytes[3];
	if (msg.on()) {
		// A note on at velocity 0 is a note off in MIDI: the key was pressed, so it plays, softly.
		bytes[0] = static_cast<uint8_t>(0x90 | channel);
		bytes[2] = static_cast<uint8_t>(std::max<uint32_t>(msg.velocity(), 1));
	}
	else {
		bytes[0] = static_cast<uint8_t>(0x80 | channel);
		bytes[2] = msg.velocity() == 0 ? 64 : static_cast<uint8_t>(msg.velocity());
	}
	bytes[1] = static_cast<uint8_t>(msg.note());
	if (!firmware_.note(bytes)) {
		std::fprintf(stderr, "serve: Note dropped: the MIDI queue is full\n");
		return;
	}
	markActivity(bytes, 3);
}

void LiveHandler::setDevices(const proto::SetDevices& msg, MessageSender& sender) {
	std::vector<std::string> wanted(msg.midi_inputs().begin(), msg.midi_inputs().end());
	if (!midi_) {
		if (!wanted.empty()) {
			sender.send(makeErrorReply("set_devices", "MIDI input " + quotedList(wanted) + ": no MIDI here ("
			                                              + (midiError_.empty() ? "not opened" : midiError_) + ")"));
		}
		return;
	}
	const std::vector<std::string> missing = midi_->select(pump::selectionFromNames(wanted));
	if (!missing.empty()) {
		sender.send(makeErrorReply("set_devices", "no MIDI input named " + quotedList(missing)
		                                              + " is there now; it connects when it appears"));
	}
}

void LiveHandler::enqueue(Job job) {
	{
		std::lock_guard<std::mutex> lock(jobsMutex_);
		if (stopping_) {
			return;
		}
		jobs_.push_back(std::move(job));
	}
	jobsCv_.notify_all();
}

void LiveHandler::runJobs() {
	std::unique_lock<std::mutex> lock(jobsMutex_);
	for (;;) {
		jobsCv_.wait(lock, [&] { return stopping_ || !jobs_.empty(); });
		if (stopping_) {
			return;
		}
		Job job = std::move(jobs_.front());
		jobs_.pop_front();
		lock.unlock();
		job();
		lock.lock();
	}
}

void LiveHandler::boot() {
	std::string folder;
	{
		std::lock_guard<std::mutex> lock(jobsMutex_);
		folder = cardWanted_.value_or("");
		cardWanted_.reset();
		bootStarted_ = true;
		bootedCard_ = folder;
	}
	std::fprintf(stderr, "serve: live Engine: booting on %s\n", folder.c_str());
	std::string err;
	const BootResult result = firmware_.boot(folder, &err);
	if (result != BootResult::Ok) {
		std::fprintf(stderr, "serve: live Engine: boot failed: %s\n", err.c_str());
		const bool forGood = result == BootResult::FailedForGood;
		{
			std::lock_guard<std::mutex> lock(jobsMutex_);
			bootStarted_ = forGood; // Failed: the next SetCard tries again
			bootError_ = err;
		}
		send(makeErrorReply("set_card", "the live Engine didn't start on " + folder + ": " + err
		                                    + (forGood ? "; it restarts to try again" : "")));
		if (forGood && config_.onRestart) {
			config_.onRestart(); // the firmware can't boot twice in one process
		}
		return;
	}
	{
		std::lock_guard<std::mutex> lock(jobsMutex_);
		bootError_.clear();
	}
	booted_.store(true, std::memory_order_release);
	std::fprintf(stderr, "serve: live Engine: playing\n");
}

void LiveHandler::runSetup(const LiveSetup& setup) {
	if (!booted_.load(std::memory_order_acquire)) {
		std::string why;
		{
			std::lock_guard<std::mutex> lock(jobsMutex_);
			why = bootError_.empty() ? "the live Engine isn't running: send SetCard first"
			                         : "the live Engine didn't start: " + bootError_;
		}
		proto::FromEngine out;
		auto* applied = out.mutable_setup_applied();
		for (const LiveBinding& b : setup.bindings) {
			auto* item = applied->add_results();
			item->set_channel(b.channel);
			item->set_ok(false);
			item->set_error(why);
		}
		// None needs nothing from the firmware; a song does.
		applied->mutable_fx_song_result()->set_ok(setup.fxSong.empty());
		if (!setup.fxSong.empty()) {
			applied->mutable_fx_song_result()->set_error(why);
		}
		send(out);
		return;
	}
	setup_ = setup;
	if (piece_) {
		return; // it loads when the Piece stops, and SetupApplied comes then
	}
	applySetup(setup);
}

template <typename T>
bool LiveHandler::await(const std::shared_ptr<T>& outcome) {
	std::unique_lock<std::mutex> wait(outcome->mutex);
	while (!outcome->value) {
		outcome->cv.wait_for(wait, std::chrono::milliseconds(50));
		std::lock_guard<std::mutex> lock(jobsMutex_);
		if (stopping_) {
			return false; // shutting down: the engine thread may never get to it
		}
	}
	return true;
}

bool LiveHandler::applySetup(const LiveSetup& setup) {
	auto outcome = std::make_shared<Outcome<LiveSetupResult>>();
	firmware_.setSetup(setup, [outcome](LiveSetupResult r) { outcome->set(std::move(r)); });
	if (!await(outcome)) {
		return false;
	}
	proto::FromEngine out;
	auto* applied = out.mutable_setup_applied();
	for (const LiveBindingResult& r : outcome->value->bindings) {
		auto* item = applied->add_results();
		item->set_channel(r.channel);
		item->set_ok(r.ok);
		item->set_error(r.error);
	}
	applied->mutable_fx_song_result()->set_ok(outcome->value->fxSong.ok);
	applied->mutable_fx_song_result()->set_error(outcome->value->fxSong.error);
	send(out);
	return true;
}

void LiveHandler::runPlayPiece(const core::PieceRequest& piece) {
	if (!booted_.load(std::memory_order_acquire)) {
		send(makeErrorReply("play_piece", "the live Engine isn't running: send SetCard first"));
		return;
	}
	using Result = Outcome<std::pair<bool, std::string>>;
	if (piece_) {
		// Another Piece: the one playing leaves first (the Setup stays unloaded).
		auto left = std::make_shared<Result>();
		firmware_.leavePiece([left](bool ok, std::string err) { left->set({ok, std::move(err)}); });
		if (!await(left)) {
			return;
		}
		if (!left->value->first) {
			// The GUI gets here with Stop live, then Play live within the 10-15 s a failed leave takes. The old Piece
			// plays on: ErrorReply{stop_piece} after the play_piece one shows "Stop live" again, as a failed
			// StopPiece does.
			std::fprintf(stderr, "serve: live Piece: leaving failed: %s\n", left->value->second.c_str());
			send(makeErrorReply("play_piece", "the Piece playing couldn't leave Perform: " + left->value->second));
			send(makeErrorReply("stop_piece", "the Piece couldn't leave Perform: " + left->value->second));
			return;
		}
	}
	piece_ = true;
	std::fprintf(stderr, "serve: live Piece: %s seed %u\n", piece.genre.c_str(), piece.seed);
	auto played = std::make_shared<Result>();
	firmware_.playPiece(piece, [played](bool ok, std::string err) { played->set({ok, std::move(err)}); });
	if (!await(played)) {
		return;
	}
	if (played->value->first) {
		std::fprintf(stderr, "serve: live Piece: playing\n");
		return;
	}
	std::fprintf(stderr, "serve: live Piece: failed: %s\n", played->value->second.c_str());
	send(makeErrorReply("play_piece", played->value->second));
	leaveAndReloadSetup(); // the Setup comes back
}

void LiveHandler::runStopPiece() {
	if (!piece_) {
		return; // nothing plays: nothing to stop
	}
	leaveAndReloadSetup();
}

bool LiveHandler::leaveAndReloadSetup() {
	auto left = std::make_shared<Outcome<std::pair<bool, std::string>>>();
	firmware_.leavePiece([left](bool ok, std::string err) { left->set({ok, std::move(err)}); });
	if (!await(left)) {
		return false;
	}
	if (!left->value->first) {
		// Still in Perform: loading the Setup would put presets into the Piece's song. A later StopPiece tries again.
		std::fprintf(stderr, "serve: live Piece: leaving failed: %s\n", left->value->second.c_str());
		send(makeErrorReply("stop_piece", "the Piece couldn't leave Perform: " + left->value->second));
		return true;
	}
	piece_ = false;
	std::fprintf(stderr, "serve: live Piece: left; the Setup loads again\n");
	return applySetup(setup_);
}

void LiveHandler::runAudition(const std::string& path, uint8_t noteNumber, uint8_t velocity, uint32_t ms) {
	if (!booted_.load(std::memory_order_acquire)) {
		send(makeErrorReply("audition", "the live Engine isn't running: send SetCard first"));
		return;
	}
	if (piece_) {
		send(makeErrorReply("audition", "a Piece plays live: stop it to audition a preset"));
		return;
	}
	auto outcome = std::make_shared<Outcome<std::pair<bool, std::string>>>();
	firmware_.audition(path, noteNumber, velocity, ms,
	                   [outcome](bool ok, std::string err) { outcome->set({ok, std::move(err)}); });
	if (!await(outcome)) {
		return;
	}
	if (!outcome->value->first) {
		send(makeErrorReply("audition", outcome->value->second));
	}
}

void LiveHandler::markActivity(const uint8_t* bytes, size_t len) {
	uint32_t bits = 0;
	for (size_t i = 0; i < len; ++i) {
		if (bytes[i] >= 0x80 && bytes[i] < 0xF0) {
			bits |= 1u << (bytes[i] & 0x0F);
		}
	}
	if (bits != 0) {
		activity_.fetch_or(bits, std::memory_order_relaxed);
		// No notify: the report thread looks every activityInterval. (A notify takes a lock: not on CoreMIDI's thread.)
	}
}

uint32_t ActivityThrottle::take(uint32_t seen, Clock::time_point now) {
	pending_ |= seen;
	uint32_t out = 0;
	for (uint32_t ch = 0; ch < 16; ++ch) {
		if ((pending_ & (1u << ch)) == 0 || (everSent_[ch] && now - lastSent_[ch] < interval_)) {
			continue; // too soon: it goes on a later call
		}
		pending_ &= ~(1u << ch);
		lastSent_[ch] = now;
		everSent_[ch] = true;
		out |= 1u << ch;
	}
	return out;
}

void LiveHandler::runReports() {
	ActivityThrottle throttle(config_.activityInterval);
	std::unique_lock<std::mutex> lock(reportMutex_);
	while (!reportStopping_) {
		reportCv_.wait_for(lock, config_.activityInterval);
		if (reportStopping_) {
			break;
		}
		std::optional<std::vector<std::string>> inputs = std::move(inputsChanged_);
		inputsChanged_.reset();
		lock.unlock();
		if (inputs) {
			std::fprintf(stderr, "serve: MIDI inputs changed: %s\n",
			             inputs->empty() ? "none" : quotedList(*inputs).c_str());
			config_.devices->setMidiInputs(std::move(*inputs));
		}
		const uint32_t report =
		    throttle.take(activity_.exchange(0, std::memory_order_relaxed), ActivityThrottle::Clock::now());
		for (uint32_t ch = 0; ch < 16; ++ch) {
			if ((report & (1u << ch)) == 0) {
				continue;
			}
			proto::FromEngine out;
			out.mutable_midi_activity()->set_channel(ch + 1);
			send(out);
		}
		lock.lock();
	}
}

void LiveHandler::send(const proto::FromEngine& msg) {
	if (MessageSender* s = sender_.load()) {
		s->send(msg);
	}
}

void LiveHandler::stopThreads() {
	{
		std::lock_guard<std::mutex> lock(reportMutex_);
		reportStopping_ = true;
	}
	reportCv_.notify_all();
	if (reportThread_.joinable()) {
		reportThread_.join();
	}
	{
		std::lock_guard<std::mutex> lock(jobsMutex_);
		stopping_ = true;
		jobs_.clear();
	}
	jobsCv_.notify_all();
	if (liveThread_.joinable()) {
		liveThread_.join(); // a boot in progress finishes first (the card image may be building)
	}
}

void LiveHandler::onShutdown() {
	if (shutDown_) {
		return;
	}
	shutDown_ = true;
	midi_.reset(); // the sink is no longer called
	stopThreads();
	firmware_.stop();
	sender_.store(nullptr);
	next_.onShutdown();
}

} // namespace deluge::engine::server
