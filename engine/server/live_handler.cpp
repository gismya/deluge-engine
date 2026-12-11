// `serve`'s live firmware (E12). See live_handler.h.
#include "server/live_handler.h"

#include "core/sound_diff.h"

#include "server/editor_messages.h"
#include "server/render_messages.h"
#include "server/roll_messages.h"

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

constexpr const char* kEditorXml = "_ENGINE/EDITOR.XML"; // the recovery copy (spec-v2 §5.7, §5.8)
constexpr const char* kSaveXml = "_ENGINE/SAVE.XML";     // a save's bytes, before they reach the card folder (E45)
constexpr const char* kNotRunning = "the live Engine isn't running: send SetCard first";

bool hasEditorPick(const proto::ToEngine& msg) {
	if (!msg.has_render_piece()) {
		return false;
	}
	const auto& picks = msg.render_piece().recipe().picks();
	return std::any_of(picks.begin(), picks.end(), [](const proto::SoundPick& p) { return p.has_editor(); });
}

// A late file bigger than this isn't copied (presets and songs are far smaller).
constexpr size_t kLateFileLimit = 16u << 20;

proto::FromEngine soundSaved(const std::string& path, bool ok, const std::string& error) {
	proto::FromEngine out;
	auto* saved = out.mutable_sound_saved();
	saved->set_path(path);
	saved->set_ok(ok);
	saved->set_error(error);
	return out;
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
	case proto::ToEngine::kOpenSound:
	case proto::ToEngine::kCloseSound:
	case proto::ToEngine::kEdit:
	case proto::ToEngine::kGetSoundXml:
	case proto::ToEngine::kSaveSound:
		return true;
	case proto::ToEngine::kRenderPiece:
		return hasEditorPick(msg);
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
	// The editor (E44): live-thread jobs in the queue's order, so every Edit's one reply comes in turn.
	case proto::ToEngine::kOpenSound:
		enqueue([this, request = openSoundRequestFrom(msg.open_sound())] { runOpenSound(request); });
		return;
	case proto::ToEngine::kCloseSound:
		enqueue([this] { runCloseSound(); });
		return;
	case proto::ToEngine::kEdit:
		enqueue([this, request = editRequestFrom(msg.edit())] { runEdit(request); });
		return;
	case proto::ToEngine::kGetSoundXml:
		enqueue([this] { runGetSoundXml(); });
		return;
	case proto::ToEngine::kSaveSound:
		enqueue([this, path = msg.save_sound().path(), overwrite = msg.save_sound().overwrite()] {
			runSaveSound(path, overwrite);
		});
		return;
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
	// Try in a Piece (E47): an editor pick becomes the Editor sound's XML when its turn comes in the queue, so it holds
	// every Edit sent before it. A render with none goes straight on to the PiecesHandler.
	case proto::ToEngine::kRenderPiece:
		if (hasEditorPick(msg)) {
			uint64_t ticket = 0;
			{
				std::lock_guard<std::mutex> lock(editorRendersMutex_);
				const std::string& id = msg.render_piece().id();
				if (editorRenders_.count(id) != 0) {
					// As the PiecesHandler refuses an id it already holds.
					sender.send(makeErrorReply("render_piece", "a render with id '" + id + "' is already running"));
					return;
				}
				ticket = ++editorRenderTickets_;
				editorRenders_[id] = ticket;
			}
			enqueue([this, request = msg.render_piece(), ticket] { runEditorRender(request, ticket); });
			return;
		}
		break;
	case proto::ToEngine::kCancelRender: {
		bool queued = false;
		{
			// Held by the job while it hands its render on: a cancel then finds it in the PiecesHandler.
			std::lock_guard<std::mutex> lock(editorRendersMutex_);
			queued = editorRenders_.erase(msg.cancel_render().id()) != 0;
		}
		if (queued) {
			// Answered now, not when its turn comes (that can be a card boot away); its job then ends with no reply.
			sender.send(renderFailedMessage(msg.cancel_render().id(), "cancelled", ""));
			return;
		}
		break;
	}
	case proto::ToEngine::kRoll: {
		// The newest Roll is the one the user wants (spec-v2 §10.5): an area roll still queued is cancelled now.
		const proto::Roll& roll = msg.roll();
		std::optional<QueuedRoll> cancelled;
		{
			std::lock_guard<std::mutex> lock(areaRollMutex_);
			cancelled.swap(areaRoll_);
			if (roll.has_area() && config_.roll && rollRequestProblem(roll).empty()) {
				areaRoll_ = QueuedRoll{roll.id(), ++areaRollTickets_};
				enqueue([this, roll, ticket = areaRoll_->ticket] { runAreaRoll(roll, ticket); });
			}
		}
		if (cancelled) {
			sender.send(rollFailedMessage(cancelled->id, "cancelled", ""));
		}
		if (roll.has_area() && config_.roll && rollRequestProblem(roll).empty()) {
			return;
		}
		break;
	}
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

void LiveHandler::runJobs() {
	std::unique_lock<std::mutex> lock(jobsMutex_);
	for (;;) {
		// recoveryDue_ is this thread's own: set by the jobs below, read here.
		if (recoveryDue_) {
			jobsCv_.wait_until(lock, *recoveryDue_, [&] { return stopping_ || !jobs_.empty(); });
		}
		else {
			jobsCv_.wait(lock, [&] { return stopping_ || !jobs_.empty(); });
		}
		if (stopping_) {
			return;
		}
		if (recoveryDue_ && std::chrono::steady_clock::now() >= *recoveryDue_) {
			// Due: before the next job (a run of jobs never puts it off for long).
			recoveryDue_.reset();
			lock.unlock();
			runRecoveryCopy();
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
	if (before != nullptr && sound_.open && !keptSound_) {
		*before = readSound();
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
		const std::optional<core::SoundState> after = readSound();
		if (after) {
			reportChangesWithoutEdit(*before, *after);
		}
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
		if (!keepSoundForPiece(&why)) {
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
	reopenKeptSound();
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

void LiveHandler::runOpenSound(const core::OpenSoundRequest& request) {
	if (!booted_.load(std::memory_order_acquire)) {
		send(makeErrorReply("open_sound", kNotRunning));
		return;
	}
	if (piece_) {
		send(makeErrorReply("open_sound", "a Piece plays live: stop it to open a sound"));
		return;
	}
	if (request.xml.empty()) {
		const std::optional<std::string> late = bringInLateFile(request.path);
		if (!late) {
			return;
		}
		if (!late->empty()) {
			core::SoundState failed;
			failed.error = *late;
			send(soundOpenedFrom(failed, request));
			return;
		}
	}
	auto outcome = std::make_shared<Outcome<core::SoundState>>();
	firmware_.openSound(request, [outcome](core::SoundState s) { outcome->set(std::move(s)); });
	if (!await(outcome)) {
		return;
	}
	if (outcome->value->ok) {
		// A new sound: nothing of the old one's recovery copy is due.
		sound_ = EditorSound{true, request.name, request.sourcePath, 0, false};
		recoveryDue_.reset();
	}
	else {
		std::fprintf(stderr, "serve: editor: open failed: %s\n", outcome->value->error.c_str());
	}
	send(soundOpenedFrom(*outcome->value, request));
}

void LiveHandler::runCloseSound() {
	if (!booted_.load(std::memory_order_acquire)) {
		return; // nothing is open
	}
	recoveryDue_.reset();
	if (piece_) {
		// Unloaded already: it doesn't come back after the Piece.
		keptSound_.reset();
		keptState_.reset();
		sound_ = EditorSound{};
		return;
	}
	auto outcome = std::make_shared<Outcome<std::pair<bool, std::string>>>();
	firmware_.closeSound([outcome](bool ok, std::string err) { outcome->set({ok, std::move(err)}); });
	if (!await(outcome)) {
		return;
	}
	if (outcome->value->first || !sound_.open) {
		sound_ = EditorSound{}; // closed, or nothing was open (no reply)
		return;
	}
	send(makeErrorReply("close_sound", outcome->value->second)); // still open (busy)
}

void LiveHandler::runEdit(const core::EditRequest& request) {
	// Whole-edit refusals are ErrorReply{edit}, here in the queue's order (spec-v2 §10.3).
	if (!booted_.load(std::memory_order_acquire)) {
		send(makeErrorReply("edit", kNotRunning));
		return;
	}
	if (piece_) {
		send(makeErrorReply("edit", "a Piece plays live: stop it to edit the sound"));
		return;
	}
	auto outcome = std::make_shared<Outcome<core::EditResult>>();
	firmware_.edit(request, [outcome](core::EditResult r) { outcome->set(std::move(r)); });
	if (!await(outcome)) {
		return;
	}
	const core::EditResult& r = *outcome->value;
	if (!r.ok) {
		send(makeErrorReply("edit", r.error));
		return;
	}
	sound_.lastSeq = r.seq;
	if (core::changesThePreset(r)) { // the values §15 lets the user try are never in the file
		sound_.dirty = true;
	}
	if (sound_.dirty) {
		recoveryDue_ = std::chrono::steady_clock::now() + config_.recoveryDelay;
	}
	send(soundChangedFrom(r));
}

std::optional<LiveHandler::Written> LiveHandler::writeEditorXml() {
	auto outcome = std::make_shared<Outcome<Written>>();
	firmware_.writeSound(kEditorXml, [outcome](bool ok, std::string xml, std::string err) {
		outcome->set({ok, std::move(xml), std::move(err)});
	});
	if (!await(outcome)) {
		return std::nullopt;
	}
	return std::move(*outcome->value);
}

std::optional<LiveHandler::Written> LiveHandler::currentSoundXml() {
	if (piece_) {
		// Unloaded for the Piece: the bytes it left with.
		return keptSound_ ? Written{true, keptSound_->xml, ""} : Written{};
	}
	if (!booted_.load(std::memory_order_acquire) || !sound_.open) {
		return Written{};
	}
	return writeEditorXml();
}

void LiveHandler::runGetSoundXml() {
	if (!booted_.load(std::memory_order_acquire)) {
		send(makeErrorReply("get_sound_xml", kNotRunning));
		return;
	}
	const std::optional<Written> now = currentSoundXml();
	if (!now) {
		return;
	}
	if (!now->ok) {
		send(makeErrorReply("get_sound_xml", now->error.empty() ? core::kNoSoundOpen : now->error));
		return;
	}
	if (!piece_) { // the GUI has what the overlay holds: nothing is due for recovery
		sound_.dirty = false;
		recoveryDue_.reset();
	}
	send(soundXmlFrom(now->xml, sound_.lastSeq));
}

void LiveHandler::runEditorRender(proto::RenderPiece request, uint64_t ticket) {
	// Still this job's render: a CancelRender that answered it took it out (and a later render may reuse the id, with
	// its own ticket). Call with editorRendersMutex_ held.
	auto ours = [this, &request, ticket] {
		const auto it = editorRenders_.find(request.id());
		return it != editorRenders_.end() && it->second == ticket;
	};
	// Ends the render here (no sound, a failed write), unless a cancel has answered it already.
	auto finish = [this, &request, &ours](const std::string& error) {
		{
			std::lock_guard<std::mutex> lock(editorRendersMutex_);
			if (!ours()) {
				return;
			}
			editorRenders_.erase(request.id());
		}
		send(renderFailedMessage(request.id(), error, ""));
	};
	{
		std::lock_guard<std::mutex> lock(editorRendersMutex_);
		if (!ours()) {
			return; // cancelled while it waited: already answered
		}
	}
	const std::optional<Written> now = currentSoundXml();
	if (!now) {
		return; // shutting down
	}
	if (!now->ok) {
		finish(now->error.empty() ? core::kNoSoundOpen : "the Editor sound couldn't be written: " + now->error);
		return;
	}
	const std::string& xml = now->xml;
	for (proto::SoundPick& pick : *request.mutable_recipe()->mutable_picks()) {
		if (pick.has_editor()) {
			pick.mutable_xml()->set_name(sound_.name);
			pick.mutable_xml()->set_xml(xml);
		}
	}
	MessageSender* sender = sender_.load();
	std::lock_guard<std::mutex> lock(editorRendersMutex_);
	if (!ours()) {
		return; // cancelled meanwhile: already answered
	}
	editorRenders_.erase(request.id());
	if (sender == nullptr) {
		return; // no client to render for
	}
	// Handed on with the lock held, so a CancelRender that no longer finds it here finds it in the PiecesHandler.
	proto::ToEngine msg;
	*msg.mutable_render_piece() = std::move(request);
	next_.handle(msg, *sender);
}

void LiveHandler::runAreaRoll(proto::Roll request, uint64_t ticket) {
	auto ours = [this, ticket] { return areaRoll_ && areaRoll_->ticket == ticket; };
	{
		std::lock_guard<std::mutex> lock(areaRollMutex_);
		if (!ours()) {
			return; // a newer Roll answered it
		}
	}
	// No sound open: no base, and the PiecesHandler refuses an area roll without one.
	const std::optional<Written> now = currentSoundXml();
	if (!now) {
		return; // shutting down
	}
	const std::string xml = now->ok ? now->xml : std::string();
	const std::string error = now->ok || now->error.empty() ? std::string()
	                                                        : "the Editor sound couldn't be written: " + now->error;
	MessageSender* sender = sender_.load();
	std::lock_guard<std::mutex> lock(areaRollMutex_);
	if (!ours()) {
		return; // cancelled meanwhile: already answered
	}
	areaRoll_.reset();
	if (sender == nullptr) {
		return; // no client to roll for
	}
	if (!error.empty()) {
		sender->send(rollFailedMessage(request.id(), error, ""));
		return;
	}
	// Handed on with the lock held, so a newer Roll that no longer finds it here finds it in the PiecesHandler.
	config_.roll(request, xml, *sender);
}

void LiveHandler::runRecoveryCopy() {
	if (!sound_.open || !sound_.dirty || piece_ || !booted_.load(std::memory_order_acquire)) {
		return;
	}
	const std::optional<Written> w = writeEditorXml();
	if (!w) {
		return;
	}
	if (!w->ok) {
		std::fprintf(stderr, "serve: editor: the recovery copy failed: %s\n", w->error.c_str());
		return;
	}
	sound_.dirty = false;
	send(soundXmlFrom(w->xml, sound_.lastSeq));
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
	if (!card_folder::readFile(liveCard_, r.path, kLateFileLimit, &bytes, &error)) {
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

void LiveHandler::runSaveSound(const std::string& path, bool overwrite) {
	// Refusals of the whole save (spec-v2 §5.8 for the Piece) are ErrorReply{save_sound}; a save that was tried
	// answers SoundSaved.
	if (!booted_.load(std::memory_order_acquire)) {
		send(makeErrorReply("save_sound", kNotRunning));
		return;
	}
	if (piece_) {
		send(makeErrorReply("save_sound", "a Piece plays live: stop it to save"));
		return;
	}
	if (!sound_.open) {
		send(makeErrorReply("save_sound", core::kNoSoundOpen));
		return;
	}
	auto fail = [&](const std::string& why) {
		std::fprintf(stderr, "serve: save %s: %s\n", path.c_str(), why.c_str());
		send(soundSaved(path, false, why));
	};
	if (const std::string why = card_folder::checkSavePath(path); !why.empty()) {
		fail(why);
		return;
	}
	const card_folder::Resolved r = card_folder::resolve(liveCard_, path);
	if (!r.ok) {
		fail(r.error);
		return;
	}
	if (r.exists && !r.isFile) {
		fail(r.path + " isn't a file");
		return;
	}
	if (r.exists && !overwrite) {
		fail("exists");
		return;
	}
	// The firmware's writer, into the overlay at _ENGINE/SAVE.XML; its bytes reach the file's own overlay path only
	// once they are in the card folder, so a save that fails never leaves the live Engine playing bytes the folder,
	// the render workers and Send don't have.
	auto written = std::make_shared<Outcome<Written>>();
	firmware_.writeSound(kSaveXml, [written](bool ok, std::string xml, std::string err) {
		written->set({ok, std::move(xml), std::move(err)});
	});
	if (!await(written)) {
		return;
	}
	if (!written->value->ok) {
		fail(written->value->error);
		return;
	}
	const card_folder::Saved saved = card_folder::save(liveCard_, r.path, written->value->xml, overwrite);
	if (!saved.ok) {
		fail(saved.error);
		return;
	}
	const std::string key = card_folder::foldCase(saved.path);
	auto put = std::make_shared<Outcome<std::pair<bool, std::string>>>();
	firmware_.putCardFile(saved.path, written->value->xml,
	                      [put](bool ok, std::string err) { put->set({ok, std::move(err)}); });
	if (!await(put)) {
		overlayFiles_.erase(key);
		return;
	}
	if (put->value->first) {
		overlayFiles_[key] = saved.stamp; // the overlay holds the folder's bytes
	}
	else {
		// Saved, but the overlay may hold part of it: the late-file check copies the folder's file when it's named.
		overlayFiles_.erase(key);
		std::fprintf(stderr, "serve: save %s: into the overlay: %s\n", saved.path.c_str(), put->value->second.c_str());
	}
	const std::string file = saved.path.substr(saved.path.rfind('/') + 1);
	const std::string name = file.substr(0, file.size() - 4); // checkSavePath: it ends in .XML
	auto named = std::make_shared<Outcome<std::pair<bool, std::string>>>();
	firmware_.nameSound(name, saved.path, [named](bool ok, std::string err) { named->set({ok, std::move(err)}); });
	if (!await(named)) {
		return;
	}
	if (!named->value->first) {
		std::fprintf(stderr, "serve: save %s: naming the sound: %s\n", saved.path.c_str(), named->value->second.c_str());
	}
	sound_.name = name;
	sound_.sourcePath = saved.path;
	std::fprintf(stderr, "serve: saved %s (%llu bytes)\n", saved.path.c_str(),
	             static_cast<unsigned long long>(saved.stamp.size));
	send(soundSaved(saved.path, true, ""));
	// The card image refreshes as a same-folder SetCard does: its CardStatus, Catalog and Genres come after SoundSaved.
	if (MessageSender* sender = sender_.load()) {
		proto::ToEngine refresh;
		refresh.mutable_set_card()->set_folder(liveCard_);
		next_.handle(refresh, *sender);
	}
}

bool LiveHandler::keepSoundForPiece(std::string* error) {
	keptSound_.reset();
	keptState_.reset();
	if (!sound_.open) {
		return true;
	}
	keptState_ = readSound();
	const std::optional<Written> w = writeEditorXml();
	if (!w) {
		error->clear(); // shutting down
		return false;
	}
	if (!w->ok) {
		*error = "the Editor sound couldn't be kept for after the Piece: " + w->error;
		return false;
	}
	recoveryDue_.reset();
	if (sound_.dirty) {
		sound_.dirty = false;
		send(soundXmlFrom(w->xml, sound_.lastSeq)); // the GUI's copy holds every edit while the sound is away
	}
	core::OpenSoundRequest kept;
	kept.xml = w->xml;
	kept.name = sound_.name;
	kept.sourcePath = sound_.sourcePath;
	keptSound_ = std::move(kept);
	return true;
}

void LiveHandler::reopenKeptSound() {
	if (!keptSound_) {
		return;
	}
	const core::OpenSoundRequest request = std::move(*keptSound_);
	keptSound_.reset();
	auto outcome = std::make_shared<Outcome<core::SoundState>>();
	firmware_.openSound(request, [outcome](core::SoundState s) { outcome->set(std::move(s)); });
	if (!await(outcome)) {
		return;
	}
	if (outcome->value->ok) {
		// The preset's values are the same: no SoundOpened, so the GUI's undo stays as it is. What the XML doesn't
		// hold came back as the Song and a new clip have it (spec-v2 §15): the GUI hears what moved.
		if (keptState_) {
			reportChangesWithoutEdit(*keptState_, *outcome->value);
		}
		keptState_.reset();
		return;
	}
	keptState_.reset();
	std::fprintf(stderr, "serve: editor: the sound didn't load again after the Piece: %s\n",
	             outcome->value->error.c_str());
	sound_ = EditorSound{};
	core::SoundState failed = *outcome->value;
	failed.error = "it didn't load again after the Piece: " + failed.error;
	proto::FromEngine dropped = soundOpenedFrom(failed, request);
	dropped.mutable_sound_opened()->set_engine_initiated(true); // answers no OpenSound (spec-v2 §10.3)
	send(dropped);
}

std::optional<core::SoundState> LiveHandler::readSound() {
	auto outcome = std::make_shared<Outcome<core::SoundState>>();
	firmware_.soundState([outcome](core::SoundState s) { outcome->set(std::move(s)); });
	if (!await(outcome) || !outcome->value->ok) {
		return std::nullopt;
	}
	return std::move(*outcome->value);
}

// With the reverb's ducking at Auto, the AudioEngine copies the sidechain's attack, release and sync from the sound
// sending the most reverb at its next reverb update (a render), so those three hidden values in `after` can be one
// update stale; the next report or Edit reply carries the move.
void LiveHandler::reportChangesWithoutEdit(const core::SoundState& before, const core::SoundState& after) {
	core::EditResult r;
	r.ok = true;
	r.seq = 0; // answers no Edit
	core::diffSound(before, after, &r);
	if (r.changes.empty() && r.cableChanges.empty() && !r.hiddenChanged && r.options.empty()) {
		return;
	}
	if (core::changesThePreset(r)) {
		sound_.dirty = true;
		recoveryDue_ = std::chrono::steady_clock::now() + config_.recoveryDelay;
	}
	send(soundChangedFrom(r));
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
