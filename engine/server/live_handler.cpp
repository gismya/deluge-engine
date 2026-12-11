// `serve`'s live firmware (E12). See live_handler.h.
#include "server/live_handler.h"

#include "server/render_messages.h"

#include <algorithm>
#include <cctype>
#include <climits>
#include <cstdlib>
#include <cstdio>
#include <tuple>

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

// A late file bigger than this isn't copied (presets and songs are far smaller); a sample (E53) may be bigger. The
// overlay holds it in memory.
constexpr size_t kLateFileLimit = 16u << 20;
constexpr size_t kLateSampleLimit = 128u << 20;

bool isSamplePath(const std::string& path) {
	const std::string folded = card_folder::foldCase(path);
	return folded.ends_with(".WAV") || folded.ends_with(".AIF") || folded.ends_with(".AIFF"); // foldCase: upper
}

} // namespace

bool LiveHandler::InputSink::push(const uint8_t* bytes, size_t len) {
	if (!owner_.booted_.load(std::memory_order_acquire) || !owner_.firmware_.midiIn(bytes, len)) {
		return false;
	}
	owner_.markActivity(bytes, len);
	return true;
}

LiveHandler::LiveHandler(LiveFirmware& firmware, LiveConfig config, RequestHandler& next)
    : firmware_(firmware), config_(std::move(config)), next_(next),
      editor_(firmware, *this, next, LiveEditorConfig{config_.recoveryDelay, config_.roll}) {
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
	if (LiveEditor::takes(msg)) {
		return true;
	}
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
	caps.emplace_back(capabilities::kEditor);
	caps.emplace_back(capabilities::kKits);
	caps.emplace_back(capabilities::kDx7Banks);
	caps.emplace_back(capabilities::kSave);
	caps.emplace_back(capabilities::kTryInPiece);
	caps.emplace_back(capabilities::kTryUnsaved);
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
		setup.editorChannel = msg.set_setup().editor_channel();
		enqueue([this, setup = std::move(setup)] { runSetup(setup); });
		return;
	}
	// The editor (E44, E45, E47, E50, E52, E58): its jobs go in this queue, so every Edit's one reply comes in turn.
	case proto::ToEngine::kOpenSound:
	case proto::ToEngine::kCloseSound:
	case proto::ToEngine::kEdit:
	case proto::ToEngine::kEditKit:
	case proto::ToEngine::kSliceSample:
	case proto::ToEngine::kLoadDx7Patch:
	case proto::ToEngine::kGetSoundXml:
	case proto::ToEngine::kSaveSound:
	case proto::ToEngine::kImportSample:
	case proto::ToEngine::kRenderPiece:
	case proto::ToEngine::kCancelRender:
	case proto::ToEngine::kRoll:
		if (editor_.handle(msg, sender)) {
			return;
		}
		break;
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
	if (msg.channel() > 16 || msg.note() > 127 || msg.velocity() > 127) {
		sender.send(makeErrorReply("note", "a Note needs channel 0 (the editor) or 1-16, note 0-127 and velocity 0-127"));
		return;
	}
	if (!booted_.load(std::memory_order_acquire)) {
		sender.send(makeErrorReply("note", kNotRunning));
		return;
	}
	if (msg.channel() == 0) {
		// The Editor sound (spec-v2 §5.2): on its channel, or straight to it with all 16 bound.
		if (!firmware_.editorNote(msg.on(), static_cast<uint8_t>(msg.note()), static_cast<uint8_t>(msg.velocity()))) {
			std::fprintf(stderr, "serve: editor Note dropped: the command queue is gone\n");
		}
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

bool LiveHandler::stopping() {
	std::lock_guard<std::mutex> lock(jobsMutex_);
	return stopping_;
}

void LiveHandler::overlayHolds(const std::string& path, std::optional<card_folder::Stamp> stamp) {
	const std::string key = card_folder::foldCase(path);
	if (stamp) {
		overlayFiles_[key] = *stamp;
	}
	else {
		overlayFiles_.erase(key);
	}
}

void LiveHandler::runJobs() {
	std::unique_lock<std::mutex> lock(jobsMutex_);
	for (;;) {
		// The editor's recovery copy is this thread's own: set by the jobs below, read here.
		const std::optional<std::chrono::steady_clock::time_point> recoveryDue = editor_.recoveryDue();
		if (recoveryDue) {
			jobsCv_.wait_until(lock, *recoveryDue, [&] { return stopping_ || !jobs_.empty(); });
		}
		else {
			jobsCv_.wait(lock, [&] { return stopping_ || !jobs_.empty(); });
		}
		if (stopping_) {
			return;
		}
		if (recoveryDue && std::chrono::steady_clock::now() >= *recoveryDue) {
			// Due: before the next job (a run of jobs never puts it off for long).
			lock.unlock();
			editor_.runRecoveryCopy();
			lock.lock();
			continue;
		}
		if (jobs_.empty()) {
			continue;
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
	liveCard_ = folder;
	overlayFiles_.clear();
	for (const core::CardFile& f : firmware_.bootedCardFiles()) {
		overlayFiles_[card_folder::foldCase(f.path)] = {f.size, f.mtimeNs};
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
	if (piece_) {
		pendingSetup_ = setup; // it loads when the Piece stops, and SetupApplied comes then
		return;
	}
	applySetup(setup);
}

std::optional<LiveSetupResult> LiveHandler::loadSetup(const LiveSetup& setup, std::optional<core::SoundState>* before) {
	for (const LiveBinding& b : setup.bindings) {
		if (!bringInLateFile(b.path)) {
			return std::nullopt;
		}
	}
	if (!bringInLateFile(setup.fxSong)) {
		return std::nullopt;
	}
	// An FX song change puts the Song's reverb back (spec-v2 §15): the GUI hears what moved. Not while the sound is
	// away for a Piece; reopenKeptSound reports that.
	if (before != nullptr) {
		*before = editor_.readBeforeSetup();
	}
	auto outcome = std::make_shared<Outcome<LiveSetupResult>>();
	firmware_.setSetup(setup, [outcome](LiveSetupResult r) { outcome->set(std::move(r)); });
	if (!await(outcome)) {
		return std::nullopt;
	}
	return std::move(*outcome->value);
}

bool LiveHandler::applySetup(const LiveSetup& setup, bool reloadOnRefusal) {
	std::optional<core::SoundState> before;
	std::optional<LiveSetupResult> result = loadSetup(setup, &before);
	if (!result) {
		return false;
	}
	if (!result->refused) {
		setup_ = setup;
	}
	else if (reloadOnRefusal) {
		// Nothing is loaded after a Piece: the last Setup applied comes back, as if the refused one never came.
		std::fprintf(stderr, "serve: live Setup: refused; the last one applied loads again\n");
		const std::optional<LiveSetupResult> again = loadSetup(setup_, nullptr);
		if (!again) {
			return false;
		}
		// The reply is the refusal's: what failed in the reload has no SetupApplied to say it, so the log does.
		for (const LiveBindingResult& r : again->bindings) {
			if (!r.ok) {
				std::fprintf(stderr, "serve: live Setup: reloaded, channel %u failed: %s\n", r.channel,
				             r.error.c_str());
			}
		}
		result->editorChannel = again->editorChannel;
		result->editorAllChannels = again->editorAllChannels;
	}
	proto::FromEngine out;
	auto* applied = out.mutable_setup_applied();
	for (const LiveBindingResult& r : result->bindings) {
		auto* item = applied->add_results();
		item->set_channel(r.channel);
		item->set_ok(r.ok);
		item->set_error(r.error);
	}
	applied->mutable_fx_song_result()->set_ok(result->fxSong.ok);
	applied->mutable_fx_song_result()->set_error(result->fxSong.error);
	applied->set_editor_channel(result->editorChannel);
	applied->set_editor_all_channels(result->editorAllChannels);
	send(out);
	if (before) {
		editor_.reportChangesSince(*before);
	}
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
	else {
		// The Editor sound leaves with the Setup (spec-v2 §5.8): its bytes first, or the Piece doesn't play.
		std::string why;
		if (!editor_.keepSoundForPiece(&why)) {
			if (!why.empty()) {
				std::fprintf(stderr, "serve: live Piece: not played: %s\n", why.c_str());
				send(makeErrorReply("play_piece", why));
			}
			return;
		}
	}
	for (const core::PiecePick& pick : piece.picks) {
		if (!bringInLateFile(pick.path)) {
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
	std::optional<LiveSetup> pending = std::move(pendingSetup_);
	pendingSetup_.reset();
	if (!(pending ? applySetup(*pending, true) : applySetup(setup_))) {
		return false;
	}
	editor_.reopenKeptSound();
	return true;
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
	if (!bringInLateFile(path)) {
		return;
	}
	auto outcome = std::make_shared<Outcome<std::tuple<bool, std::string, uint32_t>>>();
	firmware_.audition(path, noteNumber, velocity, ms, [outcome](bool ok, std::string err, uint32_t channel) {
		outcome->set({ok, std::move(err), channel});
	});
	if (!await(outcome)) {
		return;
	}
	const auto& [ok, error, channel] = *outcome->value;
	if (!ok) {
		send(makeErrorReply("audition", error));
		return;
	}
	std::fprintf(stderr, "serve: audition: %s on channel %u\n", path.c_str(), channel);
}

std::optional<std::string> LiveHandler::bringInLateFile(const std::string& cardPath) {
	if (cardPath.empty() || liveCard_.empty()) {
		return std::string();
	}
	const card_folder::Resolved r = card_folder::resolve(liveCard_, cardPath);
	if (!r.ok) {
		// A symlink, `..`: nothing outside the card folder is read. The card image answers.
		std::fprintf(stderr, "serve: late file %s: not copied: %s\n", cardPath.c_str(), r.error.c_str());
		return std::string();
	}
	card_folder::Stamp now;
	if (!r.isFile || !card_folder::statFile(liveCard_, r.path, &now)) {
		return std::string(); // not a file of the card folder: the card image answers (or says it isn't there)
	}
	const std::string key = card_folder::foldCase(r.path);
	const auto known = overlayFiles_.find(key);
	if (known != overlayFiles_.end() && known->second == now) {
		return std::string();
	}
	std::string bytes;
	std::string error;
	if (!card_folder::readFile(liveCard_, r.path, isSamplePath(r.path) ? kLateSampleLimit : kLateFileLimit, &bytes,
	                           &error)) {
		std::fprintf(stderr, "serve: late file %s: %s\n", r.path.c_str(), error.c_str());
		return "the card folder's " + r.path + " couldn't be read: " + error;
	}
	auto outcome = std::make_shared<Outcome<std::pair<bool, std::string>>>();
	firmware_.putCardFile(r.path, std::move(bytes),
	                      [outcome](bool ok, std::string err) { outcome->set({ok, std::move(err)}); });
	if (!await(outcome)) {
		return std::nullopt;
	}
	if (!outcome->value->first) {
		std::fprintf(stderr, "serve: late file %s: %s\n", r.path.c_str(), outcome->value->second.c_str());
		return "the card folder's " + r.path + " couldn't be copied in: " + outcome->value->second;
	}
	overlayFiles_[key] = now;
	std::fprintf(stderr, "serve: late file: %s copied into the overlay\n", r.path.c_str());
	return std::string();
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
