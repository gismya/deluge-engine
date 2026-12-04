// C++ unit tests for serve's live firmware handler (E12, spec §5, §7.3, §7.4, §7.7), with a fake firmware and a fake
// MIDI input: SetCard boots once, SetSetup and Audition run one at a time in order, Note and MIDI in reach the
// firmware with MidiActivity throttled per channel, the MIDI half of SetDevices and Devices, Freeze, the card change.
// The real firmware behind it is tested end to end by tests/protocol/test_live.py.

#include "server/devices.h"
#include "server/live_handler.h"

#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <functional>
#include <mutex>
#include <string>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>
#include <vector>

namespace srv = deluge::engine::server;
namespace epb = deluge::engine::proto;
namespace pump = deluge::engine::pump;
using namespace std::chrono_literals;

namespace {

int gFailures = 0;

#define CHECK(cond)                                                                                                    \
	do {                                                                                                               \
		if (!(cond)) {                                                                                                 \
			std::fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);                                       \
			++gFailures;                                                                                               \
		}                                                                                                              \
	} while (0)

// Records what the handler sends; waits for a kind of message.
class RecordingSender final : public srv::MessageSender {
public:
	bool send(const epb::FromEngine& msg) override {
		std::lock_guard<std::mutex> lock(mutex_);
		sent_.push_back(msg);
		cv_.notify_all();
		return true;
	}
	// The first message of `kind` after index `from` (and its index), waiting up to `timeout`.
	bool waitFor(epb::FromEngine::KindCase kind, epb::FromEngine* out, size_t* from, std::chrono::milliseconds timeout = 10s,
	             const std::function<bool(const epb::FromEngine&)>& match = nullptr) {
		std::unique_lock<std::mutex> lock(mutex_);
		const auto deadline = std::chrono::steady_clock::now() + timeout;
		for (;;) {
			for (size_t i = *from; i < sent_.size(); ++i) {
				if (sent_[i].kind_case() == kind && (!match || match(sent_[i]))) {
					*out = sent_[i];
					*from = i + 1;
					return true;
				}
			}
			if (cv_.wait_until(lock, deadline) == std::cv_status::timeout) {
				return false;
			}
		}
	}
	size_t count(epb::FromEngine::KindCase kind, const std::function<bool(const epb::FromEngine&)>& match = nullptr) {
		std::lock_guard<std::mutex> lock(mutex_);
		return static_cast<size_t>(std::count_if(sent_.begin(), sent_.end(), [&](const epb::FromEngine& m) {
			return m.kind_case() == kind && (!match || match(m));
		}));
	}
	size_t size() {
		std::lock_guard<std::mutex> lock(mutex_);
		return sent_.size();
	}

private:
	std::mutex mutex_;
	std::condition_variable cv_;
	std::vector<epb::FromEngine> sent_;
};

// The next handler (the PlayerHandler and PiecesHandler in serve): records what reaches it.
class NextHandler final : public srv::RequestHandler {
public:
	std::vector<std::string> capabilities() const override { return {"pieces", "render"}; }
	srv::HeartbeatStats heartbeatStats() const override { return {0, 0.0f, 0}; }
	void onConnect(srv::MessageSender& sender) override {
		devices->setAudioOutputs({"Speakers"});
		devices->start(sender);
	}
	void handle(const epb::ToEngine& msg, srv::MessageSender&) override {
		std::lock_guard<std::mutex> lock(mutex);
		got.push_back(msg);
	}
	void onShutdown() override {
		devices->stop();
		++shutdowns;
	}
	size_t count(epb::ToEngine::KindCase kind) {
		std::lock_guard<std::mutex> lock(mutex);
		return static_cast<size_t>(
		    std::count_if(got.begin(), got.end(), [&](const epb::ToEngine& m) { return m.kind_case() == kind; }));
	}

	std::shared_ptr<srv::DevicesReporter> devices = std::make_shared<srv::DevicesReporter>();
	std::mutex mutex;
	std::vector<epb::ToEngine> got;
	int shutdowns = 0;
};

// The firmware: commands run on a thread of its own (its "engine thread"), one at a time; the test can hold them.
class FakeFirmware final : public srv::LiveFirmware {
public:
	FakeFirmware() : thread_([this] { run(); }) {}
	~FakeFirmware() override {
		{
			std::lock_guard<std::mutex> lock(mutex_);
			quit_ = true;
			hold_ = false;
		}
		cv_.notify_all();
		thread_.join();
	}

	void setOnFreeze(std::function<void(const srv::LiveFreeze&)> f) override { onFreeze = std::move(f); }
	srv::BootResult boot(const std::string& card, std::string* err) override {
		std::lock_guard<std::mutex> lock(mutex_);
		boots.push_back(card);
		if (failForGood) {
			*err = "failed after the firmware started";
			return srv::BootResult::FailedForGood;
		}
		if (failBoot) {
			*err = "no such card";
			return srv::BootResult::Failed;
		}
		return srv::BootResult::Ok;
	}
	void setSetup(const srv::LiveSetup& setup, std::function<void(srv::LiveSetupResult)> done) override {
		post("setup " + std::to_string(setup.bindings.size()) + (setup.fxSong.empty() ? "" : " fx " + setup.fxSong),
		     [setup, done = std::move(done)] {
			     srv::LiveSetupResult result;
			     for (const srv::LiveBinding& b : setup.bindings) {
				     const bool bad = b.path.find("BAD") != std::string::npos;
				     result.bindings.push_back({b.channel, !bad, bad ? "not found: " + b.path : ""});
			     }
			     if (setup.fxSong.find("BAD") != std::string::npos) {
				     result.fxSong = {false, "song not found: " + setup.fxSong};
			     }
			     done(std::move(result));
		     });
	}
	void audition(const std::string& path, uint8_t note, uint8_t velocity, uint32_t ms,
	              std::function<void(bool, std::string)> done) override {
		post("audition " + path + " " + std::to_string(note) + " " + std::to_string(velocity) + " " + std::to_string(ms),
		     [path, done = std::move(done)] {
			     const bool bad = path.find("BAD") != std::string::npos;
			     done(!bad, bad ? "not found: " + path : "");
		     });
	}
	void playPiece(const deluge::engine::core::PieceRequest& piece, std::function<void(bool, std::string)> done) override {
		post("play " + piece.genre + " " + std::to_string(piece.seed) + " picks " + std::to_string(piece.picks.size()),
		     [piece, done = std::move(done)] {
			     const bool bad = piece.genre == "no-such-genre";
			     done(!bad, bad ? "Perform never entered" : "");
		     });
	}
	void leavePiece(std::function<void(bool, std::string)> done) override {
		post("leave", [this, done = std::move(done)] {
			const bool fail = failLeave.load();
			done(!fail, fail ? "no gen_left" : "");
		});
	}
	bool midiIn(const uint8_t* bytes, size_t len) override {
		std::lock_guard<std::mutex> lock(mutex_);
		midi.insert(midi.end(), bytes, bytes + len);
		return true;
	}
	bool note(const uint8_t bytes[3]) override {
		std::lock_guard<std::mutex> lock(mutex_);
		notes.insert(notes.end(), bytes, bytes + 3);
		return true;
	}
	srv::LiveStats stats() override { return {5, 0.5f, 3}; }
	void stop() override {
		std::lock_guard<std::mutex> lock(mutex_);
		++stops;
	}

	void hold(bool on) {
		{
			std::lock_guard<std::mutex> lock(mutex_);
			hold_ = on;
		}
		cv_.notify_all();
	}
	std::vector<std::string> ran() {
		std::lock_guard<std::mutex> lock(mutex_);
		return ran_;
	}
	bool waitRan(size_t n, std::chrono::milliseconds timeout = 10s) {
		std::unique_lock<std::mutex> lock(mutex_);
		return cv_.wait_for(lock, timeout, [&] { return ran_.size() >= n; });
	}
	template <typename T>
	T get(T FakeFirmware::*member) {
		std::lock_guard<std::mutex> lock(mutex_);
		return this->*member;
	}

	std::function<void(const srv::LiveFreeze&)> onFreeze;
	std::atomic<bool> failBoot{false};
	std::atomic<bool> failForGood{false};
	std::atomic<bool> failLeave{false};
	std::vector<std::string> boots;
	std::vector<uint8_t> midi;
	std::vector<uint8_t> notes;
	int stops = 0;
	int maxInFlight = 0;

private:
	void post(std::string what, std::function<void()> fn) {
		std::lock_guard<std::mutex> lock(mutex_);
		queue_.push_back({std::move(what), std::move(fn)});
		maxInFlight = std::max<int>(maxInFlight, static_cast<int>(queue_.size()));
		cv_.notify_all();
	}
	void run() {
		std::unique_lock<std::mutex> lock(mutex_);
		for (;;) {
			cv_.wait(lock, [&] { return quit_ || (!hold_ && !queue_.empty()); });
			if (quit_) {
				return;
			}
			auto [what, fn] = std::move(queue_.front());
			queue_.erase(queue_.begin());
			lock.unlock();
			std::this_thread::sleep_for(5ms);
			fn();
			lock.lock();
			ran_.push_back(what);
			cv_.notify_all();
		}
	}

	std::mutex mutex_;
	std::condition_variable cv_;
	std::vector<std::pair<std::string, std::function<void()>>> queue_;
	std::vector<std::string> ran_;
	bool hold_ = false;
	bool quit_ = false;
	std::thread thread_;
};

class FakeMidiInput final : public pump::MidiInput {
public:
	FakeMidiInput(pump::MidiSink& sink, pump::MidiInputOptions options, std::vector<pump::MidiInputDevice>* inputs)
	    : sink(sink), options(std::move(options)), inputs_(inputs) {}
	std::vector<std::string> select(const pump::MidiInputSelection& sel) override {
		selections.push_back(sel);
		return pump::matchSelection(sel, *inputs_).missing;
	}
	std::vector<pump::MidiInputDevice> connected() const override { return {}; }
	std::string virtualName() const override { return options.virtualName; }
	uint64_t bytesReceived() const override { return 0; }
	uint64_t bytesDropped() const override { return 0; }

	pump::MidiSink& sink;
	pump::MidiInputOptions options;
	std::vector<pump::MidiInputSelection> selections;

private:
	std::vector<pump::MidiInputDevice>* inputs_;
};

struct Rig {
	FakeFirmware firmware;
	NextHandler next;
	RecordingSender sender;
	std::vector<pump::MidiInputDevice> inputs{{"Keys", 11}, {"Pads", 22}};
	FakeMidiInput* midi = nullptr;
	std::atomic<int> cardChanges{0};
	std::unique_ptr<srv::LiveHandler> handler;

	explicit Rig(bool withMidi = true) {
		srv::LiveConfig config;
		config.devices = next.devices;
		config.onRestart = [this] { ++cardChanges; };
		if (withMidi) {
			config.listMidi = [this](std::string*) { return inputs; };
			config.openMidi = [this](pump::MidiSink& sink, const pump::MidiInputOptions& o, std::string*) {
				auto in = std::make_unique<FakeMidiInput>(sink, o, &inputs);
				midi = in.get();
				return in;
			};
		}
		handler = std::make_unique<srv::LiveHandler>(firmware, std::move(config), next);
		handler->onConnect(sender);
	}
	~Rig() { handler->onShutdown(); }

	void send(const epb::ToEngine& msg) { handler->handle(msg, sender); }
	void setCard(const std::string& folder) {
		epb::ToEngine m;
		m.mutable_set_card()->set_folder(folder);
		send(m);
	}
	void setSetup(std::vector<std::pair<uint32_t, std::string>> bindings, const std::string& fxSong = {}) {
		epb::ToEngine m;
		m.mutable_set_setup()->set_fx_song(fxSong);
		for (auto& [ch, path] : bindings) {
			auto* b = m.mutable_set_setup()->add_bindings();
			b->set_channel(ch);
			b->set_path(path);
		}
		m.mutable_set_setup(); // an empty Setup too
		send(m);
	}
	void note(uint32_t channel, uint32_t note, bool on, uint32_t velocity = 100) {
		epb::ToEngine m;
		auto* n = m.mutable_note();
		n->set_channel(channel);
		n->set_note(note);
		n->set_velocity(velocity);
		n->set_on(on);
		send(m);
	}
	bool waitBooted() {
		for (int i = 0; i < 2000 && !handler->booted(); ++i) { // up to 10 s: a limit, not a speed
			std::this_thread::sleep_for(5ms);
		}
		return handler->booted();
	}
};

void testCapabilitiesAndBeforeTheCard() {
	Rig rig;
	const std::vector<std::string> caps = rig.handler->capabilities();
	CHECK((caps == std::vector<std::string>{"pieces", "render", "setups", "audition", "play_live"}));
	CHECK(rig.handler->heartbeatStats().voices == 0); // next's until the firmware runs

	// Devices at connect carries both lists.
	epb::FromEngine msg;
	size_t at = 0;
	CHECK(rig.sender.waitFor(epb::FromEngine::kDevices, &msg, &at));
	CHECK(msg.devices().audio_outputs_size() == 1 && msg.devices().audio_outputs(0) == "Speakers");
	CHECK(msg.devices().midi_inputs_size() == 2 && msg.devices().midi_inputs(0) == "Keys"
	      && msg.devices().midi_inputs(1) == "Pads");
	// Every input until SetDevices names some.
	CHECK(rig.midi != nullptr && rig.midi->selections.size() == 1 && rig.midi->selections[0].all);

	// No card yet: a Setup fails per binding, a Note says why, nothing reaches the firmware.
	rig.setSetup({{1, "SYNTHS/A.XML"}});
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(msg.setup_applied().results_size() == 1 && !msg.setup_applied().results(0).ok()
	      && msg.setup_applied().results(0).error().find("SetCard") != std::string::npos);
	CHECK(msg.setup_applied().fx_song_result().ok()); // None needs no firmware
	rig.setSetup({{1, "SYNTHS/A.XML"}}, "SONGS/S.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(!msg.setup_applied().fx_song_result().ok()
	      && msg.setup_applied().fx_song_result().error().find("SetCard") != std::string::npos);
	rig.note(1, 60, true);
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at));
	CHECK(msg.error().command() == "note");
	CHECK(rig.firmware.get(&FakeFirmware::notes).empty() && rig.firmware.ran().empty());
	// Nor a Piece.
	epb::ToEngine play;
	play.mutable_play_piece()->mutable_recipe()->set_genre("techno-dub");
	rig.send(play);
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at));
	CHECK(msg.error().command() == "play_piece" && msg.error().message().find("SetCard") != std::string::npos);
	CHECK(rig.firmware.ran().empty());
	// MidiActivity says MIDI reached the firmware: nothing before it runs, from a Note or from an input.
	const uint8_t on[3] = {0x90, 60, 100};
	CHECK(!rig.midi->sink.push(on, 3));
	std::this_thread::sleep_for(250ms);
	CHECK(rig.sender.count(epb::FromEngine::kMidiActivity) == 0);
	CHECK(rig.firmware.get(&FakeFirmware::midi).empty());
}

void testSetupAndAuditionOneAtATimeInOrder() {
	Rig rig;
	rig.setCard("/cards/pack");
	CHECK(rig.next.count(epb::ToEngine::kSetCard) == 1); // the helper still sends CardStatus, Catalog, Genres
	CHECK(rig.waitBooted());
	CHECK((rig.firmware.get(&FakeFirmware::boots) == std::vector<std::string>{"/cards/pack"}));
	CHECK(rig.handler->heartbeatStats().voices == 5 && rig.handler->heartbeatStats().underruns == 3);

	rig.firmware.hold(true);
	rig.setSetup({{1, "SYNTHS/A.XML"}, {2, "SYNTHS/BAD.XML"}, {10, "KITS/K.XML"}});
	epb::ToEngine audition;
	audition.mutable_audition()->set_path("SYNTHS/C.XML");
	audition.mutable_audition()->set_note(60);
	audition.mutable_audition()->set_velocity(90);
	audition.mutable_audition()->set_ms(0); // a preset's default length
	rig.send(audition);
	rig.setSetup({{1, "SYNTHS/A.XML"}});
	std::this_thread::sleep_for(30ms);
	rig.firmware.hold(false);
	CHECK(rig.firmware.waitRan(3));
	CHECK((rig.firmware.ran() == std::vector<std::string>{"setup 3", "audition SYNTHS/C.XML 60 90 1000", "setup 1"}));
	CHECK(rig.firmware.get(&FakeFirmware::maxInFlight) == 1); // never posted before the one before had finished

	epb::FromEngine msg;
	size_t at = 0;
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	const auto& r = msg.setup_applied();
	CHECK(r.results_size() == 3);
	CHECK(r.results(0).channel() == 1 && r.results(0).ok());
	CHECK(r.results(1).channel() == 2 && !r.results(1).ok() && r.results(1).error() == "not found: SYNTHS/BAD.XML");
	CHECK(r.results(2).channel() == 10 && r.results(2).ok());
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(msg.setup_applied().results_size() == 1);

	// A failed preset audition answers ErrorReply{audition}; a .wav one goes on to the player.
	audition.mutable_audition()->set_path("SYNTHS/BAD.XML");
	rig.send(audition);
	at = 0;
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at));
	CHECK(msg.error().command() == "audition" && msg.error().message() == "not found: SYNTHS/BAD.XML");
	audition.mutable_audition()->set_path("SAMPLES/DRUMS/k.WAV");
	rig.send(audition);
	CHECK(rig.next.count(epb::ToEngine::kAudition) == 1);
	CHECK(rig.firmware.waitRan(4) && rig.firmware.ran().size() == 4);

	// The same card again: passed on, no second boot.
	rig.setCard("/cards/pack");
	CHECK(rig.next.count(epb::ToEngine::kSetCard) == 2 && rig.cardChanges == 0);
	CHECK(rig.firmware.get(&FakeFirmware::boots).size() == 1);
	// Another card once booted: the firmware can't follow, so serve restarts.
	rig.setCard("/cards/other");
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s,
	                         [](const epb::FromEngine& m) { return m.error().command() == "set_card"; }));
	CHECK(rig.cardChanges == 1 && rig.next.count(epb::ToEngine::kSetCard) == 2);
	// The GUI knows this reply by its reason, not its text (G10).
	CHECK(msg.error().reason() == epb::ErrorReply::REASON_CARD_RESTART);
	CHECK(msg.error().message().find("/cards/other") != std::string::npos);

	rig.handler->onShutdown();
	CHECK(rig.firmware.get(&FakeFirmware::stops) == 1 && rig.next.shutdowns == 1);
}

void testBootFailureAndRetry() {
	Rig rig;
	rig.firmware.failBoot = true;
	rig.setCard("/cards/missing");
	epb::FromEngine msg;
	size_t at = 0;
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at));
	CHECK(msg.error().command() == "set_card" && msg.error().message().find("no such card") != std::string::npos);
	CHECK(msg.error().reason() == epb::ErrorReply::REASON_UNSPECIFIED); // an error the GUI shows
	rig.setSetup({{1, "SYNTHS/A.XML"}});
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(!msg.setup_applied().results(0).ok()
	      && msg.setup_applied().results(0).error().find("no such card") != std::string::npos);
	CHECK(!rig.handler->booted() && rig.cardChanges == 0);
	rig.firmware.failBoot = false; // the next SetCard tries again
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());
}

// Review round 1: a boot that fails once the firmware has started can't be tried again in this process: the handler
// says so and asks for a restart, as for a card change.
void testBootFailureForGoodRestarts() {
	Rig rig;
	rig.firmware.failForGood = true;
	rig.setCard("/cards/pack");
	epb::FromEngine msg;
	size_t at = 0;
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at));
	CHECK(msg.error().command() == "set_card" && msg.error().message().find("restarts") != std::string::npos);
	// serve exits 75 here too, but the card failed: the GUI shows it, so it isn't a CARD_RESTART.
	CHECK(msg.error().reason() == epb::ErrorReply::REASON_UNSPECIFIED);
	for (int i = 0; i < 2000 && rig.cardChanges == 0; ++i) {
		std::this_thread::sleep_for(5ms);
	}
	CHECK(rig.cardChanges == 1 && !rig.handler->booted());
}

// Review round 1: the same folder written another way (a trailing slash, a symlink) is the same card, not a change.
void testSameCardByAnotherPath() {
	char dirTemplate[] = "/tmp/deluge-live-unit-XXXXXX";
	const char* dir = ::mkdtemp(dirTemplate);
	CHECK(dir != nullptr);
	const std::string card = std::string(dir) + "/card";
	const std::string link = std::string(dir) + "/link";
	CHECK(::mkdir(card.c_str(), 0700) == 0 && ::symlink(card.c_str(), link.c_str()) == 0);
	{
		Rig rig;
		rig.setCard(card);
		CHECK(rig.waitBooted());
		rig.setCard(card + "/");
		rig.setCard(link);
		CHECK(rig.cardChanges == 0 && rig.next.count(epb::ToEngine::kSetCard) == 3);
	}
	::unlink(link.c_str());
	::rmdir(card.c_str());
	::rmdir(dir);
}

void testNotesMidiInAndActivity() {
	Rig rig;
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());

	rig.note(3, 60, true, 90);
	rig.note(3, 60, false, 0);
	rig.note(16, 127, true, 0); // a note on at velocity 0 would be a note off: it plays at 1
	CHECK((rig.firmware.get(&FakeFirmware::notes)
	       == std::vector<uint8_t>{0x92, 60, 90, 0x82, 60, 64, 0x9F, 127, 1}));
	epb::FromEngine msg;
	size_t at = 0;
	CHECK(rig.sender.waitFor(epb::FromEngine::kMidiActivity, &msg, &at));
	CHECK(msg.midi_activity().channel() == 3);
	CHECK(rig.sender.waitFor(epb::FromEngine::kMidiActivity, &msg, &at));
	CHECK(msg.midi_activity().channel() == 16);

	// Out of range: refused.
	rig.note(0, 60, true);
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at));
	CHECK(msg.error().command() == "note");
	rig.note(1, 128, true);
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at));

	// MIDI in through the input's sink reaches the firmware and shows as MidiActivity, at most once per 100 ms per
	// channel. The throttle's exact behaviour is testActivityThrottle's (made-up times); here, with real threads on a
	// machine that may wake them late, only what holds whatever the scheduling: some activity, and no more than one per
	// interval over the time measured from the first push to the count.
	CHECK(rig.sender.count(epb::FromEngine::kMidiActivity,
	                       [](const epb::FromEngine& m) { return m.midi_activity().channel() == 5; })
	      == 0);
	const auto t0 = std::chrono::steady_clock::now();
	while (std::chrono::steady_clock::now() - t0 < 500ms) {
		const uint8_t on[3] = {0x94, 64, 100};
		CHECK(rig.midi->sink.push(on, 3));
		std::this_thread::sleep_for(2ms);
	}
	CHECK(rig.sender.waitFor(epb::FromEngine::kMidiActivity, &msg, &at, 10s,
	                         [](const epb::FromEngine& m) { return m.midi_activity().channel() == 5; }));
	std::this_thread::sleep_for(300ms); // a last one may still be pending
	const size_t ch5 = rig.sender.count(epb::FromEngine::kMidiActivity,
	                                    [](const epb::FromEngine& m) { return m.midi_activity().channel() == 5; });
	const auto elapsed = std::chrono::steady_clock::now() - t0;
	const size_t most = static_cast<size_t>(elapsed / 100ms) + 1;
	std::fprintf(stderr, "MidiActivity for channel 5: %zu in %.2f s (at most %zu)\n", ch5,
	             std::chrono::duration<double>(elapsed).count(), most);
	CHECK(ch5 >= 1 && ch5 <= most);
	const std::vector<uint8_t> midi = rig.firmware.get(&FakeFirmware::midi);
	CHECK(midi.size() >= 3 && midi.size() % 3 == 0 && midi[0] == 0x94);
}

// The rate limit with made-up times (spec §7.4: at most 10 a second per channel), exactly.
void testActivityThrottle() {
	using T = srv::ActivityThrottle::Clock::time_point;
	srv::ActivityThrottle throttle(100ms);
	const T t0{};
	const uint32_t ch5 = 1u << 4;
	const uint32_t ch3 = 1u << 2;
	CHECK(throttle.take(ch5, t0) == ch5);            // the first: at once
	CHECK(throttle.take(ch5, t0 + 10ms) == 0);       // too soon: waits
	CHECK(throttle.take(ch3, t0 + 50ms) == ch3);     // another channel has its own limit
	CHECK(throttle.take(0, t0 + 99ms) == 0);
	CHECK(throttle.take(0, t0 + 100ms) == ch5);      // the waiting one, once its interval is up
	CHECK(throttle.take(0, t0 + 300ms) == 0);        // nothing new: nothing
	CHECK(throttle.take(ch5 | ch3, t0 + 300ms) == (ch5 | ch3));
	// MIDI every 2 ms for a second, a call every 100 ms (a late wake now and then): never two within 100 ms.
	srv::ActivityThrottle steady(100ms);
	int sent = 0;
	T last{};
	bool spaced = true;
	for (int ms = 0; ms <= 1000; ms += 2) {
		const bool call = ms % 100 == 0 || ms == 530 || ms == 550; // two extra early wakes
		if (!call) {
			continue;
		}
		const T now = t0 + std::chrono::milliseconds(ms);
		if (steady.take(ch5, now) != 0) {
			spaced = spaced && (sent == 0 || now - last >= 100ms);
			last = now;
			++sent;
		}
	}
	CHECK(spaced && sent == 11);
}

void testMidiDevices() {
	Rig rig;
	epb::FromEngine msg;
	size_t at = 0;
	CHECK(rig.sender.waitFor(epb::FromEngine::kDevices, &msg, &at));

	// The named ones, and one that isn't there: an error (it connects when it appears); the audio half goes on.
	epb::ToEngine set;
	set.mutable_set_devices()->set_audio_output("Speakers");
	set.mutable_set_devices()->add_midi_inputs("Pads");
	set.mutable_set_devices()->add_midi_inputs("Later");
	rig.send(set);
	CHECK(rig.midi->selections.size() == 2 && !rig.midi->selections[1].all
	      && (rig.midi->selections[1].names == std::vector<std::string>{"Pads", "Later"}));
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at));
	CHECK(msg.error().command() == "set_devices" && msg.error().message().find("'Later'") != std::string::npos);
	CHECK(rig.next.count(epb::ToEngine::kSetDevices) == 1);
	// Empty: every input.
	epb::ToEngine all;
	all.mutable_set_devices();
	rig.send(all);
	CHECK(rig.midi->selections.size() == 3 && rig.midi->selections[2].all);

	// The input list changes (from CoreMIDI's thread, its locks held): Devices with the new MIDI list and the outputs.
	rig.inputs.push_back({"Later", 33});
	std::thread([&] {
		std::vector<pump::MidiInputDevice> list = rig.inputs;
		rig.midi->options.onInputsChanged(list);
	}).join();
	CHECK(rig.sender.waitFor(epb::FromEngine::kDevices, &msg, &at));
	CHECK(msg.devices().midi_inputs_size() == 3 && msg.devices().midi_inputs(2) == "Later");
	CHECK(msg.devices().audio_outputs_size() == 1);
}

void testNoMidiBackend() {
	Rig rig(false);
	epb::FromEngine msg;
	size_t at = 0;
	CHECK(rig.sender.waitFor(epb::FromEngine::kDevices, &msg, &at));
	CHECK(msg.devices().midi_inputs_size() == 0);
	epb::ToEngine all;
	all.mutable_set_devices(); // every input: nothing to say
	rig.send(all);
	epb::ToEngine named;
	named.mutable_set_devices()->add_midi_inputs("Keys");
	rig.send(named);
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at));
	CHECK(msg.error().command() == "set_devices");
	CHECK(rig.sender.count(epb::FromEngine::kError) == 1);
}

void testFreeze() {
	Rig rig;
	CHECK(static_cast<bool>(rig.firmware.onFreeze));
	rig.firmware.onFreeze({"E380", "the firmware froze", "setup 1=SYNTHS/A.XML"});
	epb::FromEngine msg;
	size_t at = 0;
	CHECK(rig.sender.waitFor(epb::FromEngine::kFreeze, &msg, &at));
	CHECK(msg.freeze().code() == "E380" && msg.freeze().loaded() == "setup 1=SYNTHS/A.XML");
}

void testDevicesReporter() {
	srv::DevicesReporter reporter;
	RecordingSender sender;
	reporter.setMidiInputs({"Keys"}); // before start: kept, nothing sent
	CHECK(sender.size() == 0);
	reporter.start(sender);
	CHECK(sender.count(epb::FromEngine::kDevices) == 1);
	reporter.setAudioOutputs({"Speakers"});
	reporter.setAudioOutputs({"Speakers"}); // unchanged: nothing
	CHECK(sender.count(epb::FromEngine::kDevices) == 2);
	reporter.stop();
	reporter.setMidiInputs({});
	CHECK(sender.count(epb::FromEngine::kDevices) == 2);
}

epb::ToEngine playPiece(const std::string& genre, uint32_t seed) {
	epb::ToEngine m;
	auto* recipe = m.mutable_play_piece()->mutable_recipe();
	recipe->set_genre(genre);
	recipe->set_seed(seed);
	auto* pick = recipe->add_picks();
	pick->set_part(1);
	pick->set_path("SYNTHS/P.XML");
	pick = recipe->add_picks();
	pick->set_lane(0);
	pick->set_path(""); // no pick: the lane rolls
	return m;
}

epb::ToEngine stopPiece() {
	epb::ToEngine m;
	m.mutable_stop_piece();
	return m;
}

// E19 (spec §6.6): PlayPiece unloads the Setup into a Piece, StopPiece leaves it and loads the Setup again; both run on
// the live thread in order with the rest, and while a Piece plays a SetSetup waits for its end and an Audition of a
// preset is refused.
void testPieceLive() {
	Rig rig;
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	size_t at = 0;
	auto isError = [](const std::string& command) {
		return [command](const epb::FromEngine& m) { return m.error().command() == command; };
	};

	// A Recipe that can't be: refused at once, nothing runs.
	epb::ToEngine bad = playPiece("", 1);
	rig.send(bad);
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s, isError("play_piece")));
	CHECK(msg.error().message() == "the Recipe needs a genre");
	bad = playPiece("techno-dub", 1);
	bad.mutable_play_piece()->mutable_recipe()->mutable_picks(0)->set_part(7);
	rig.send(bad);
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s, isError("play_piece")));
	CHECK(msg.error().message() == "a pick's part takes a roster index, 0 to 6");

	rig.setSetup({{1, "SYNTHS/A.XML"}});
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	rig.send(playPiece("techno-dub", 7));
	CHECK(rig.firmware.waitRan(2));
	CHECK((rig.firmware.ran() == std::vector<std::string>{"setup 1", "play techno-dub 7 picks 1"}));

	// While it plays: the Setup changes for later, a preset audition is refused, a Note still reaches the firmware.
	rig.setSetup({{1, "SYNTHS/A.XML"}, {2, "SYNTHS/B.XML"}});
	epb::ToEngine audition;
	audition.mutable_audition()->set_path("SYNTHS/C.XML");
	audition.mutable_audition()->set_note(60);
	rig.send(audition);
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s, isError("audition")));
	CHECK(msg.error().message().find("Piece") != std::string::npos);
	rig.note(3, 60, true);
	CHECK(rig.firmware.get(&FakeFirmware::notes).size() == 3);
	CHECK(rig.sender.count(epb::FromEngine::kSetupApplied) == 1 && rig.firmware.ran().size() == 2);

	// Another Piece: the one playing leaves first, the Setup stays unloaded.
	rig.send(playPiece("techno-acid", 8));
	CHECK(rig.firmware.waitRan(4));
	CHECK(rig.firmware.ran()[2] == "leave" && rig.firmware.ran()[3] == "play techno-acid 8 picks 1");

	// StopPiece: leave, then the latest Setup loads and answers.
	rig.send(stopPiece());
	CHECK(rig.firmware.waitRan(6));
	CHECK(rig.firmware.ran()[4] == "leave" && rig.firmware.ran()[5] == "setup 2");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(msg.setup_applied().results_size() == 2 && msg.setup_applied().results(1).channel() == 2);
	// Nothing plays: StopPiece does nothing, and the Setup changes at once again.
	rig.send(stopPiece());
	rig.setSetup({{1, "SYNTHS/A.XML"}});
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(rig.firmware.ran().size() == 7 && rig.firmware.ran()[6] == "setup 1");

	// A Piece that doesn't start: ErrorReply{play_piece}, then the Setup comes back.
	rig.send(playPiece("no-such-genre", 9));
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s, isError("play_piece")));
	CHECK(msg.error().message() == "Perform never entered");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(rig.firmware.waitRan(10));
	CHECK(rig.firmware.ran()[8] == "leave" && rig.firmware.ran()[9] == "setup 1");

	// A leave that fails keeps the Setup out of the Piece's song; the next StopPiece tries again.
	rig.send(playPiece("techno-dub", 10));
	rig.firmware.failLeave = true;
	rig.send(stopPiece());
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s, isError("stop_piece")));
	CHECK(rig.firmware.waitRan(12) && rig.firmware.ran().size() == 12);
	// Another Piece while the old one fails to leave (the GUI's Stop live, then Play live within the 10-15 s a failed
	// leave takes): ErrorReply{play_piece}, then ErrorReply{stop_piece}, so the GUI shows "Stop live" again while the
	// old Piece plays on.
	rig.send(playPiece("techno-acid", 11));
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s, isError("play_piece")));
	CHECK(msg.error().message().find("couldn't leave") != std::string::npos);
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s, isError("stop_piece")));
	CHECK(msg.error().message().find("no gen_left") != std::string::npos);
	CHECK(rig.firmware.waitRan(13) && rig.firmware.ran().size() == 13 && rig.firmware.ran()[12] == "leave");
	rig.firmware.failLeave = false;
	rig.send(stopPiece());
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(rig.firmware.waitRan(15));
	CHECK(rig.firmware.ran()[13] == "leave" && rig.firmware.ran()[14] == "setup 1");
	CHECK(rig.firmware.get(&FakeFirmware::maxInFlight) == 1);
}

// E36 (spec §5): the Setup's FX song goes to the firmware with its bindings, SetupApplied says how it went, and it
// comes back with the Setup after a live Piece.
void testFxSong() {
	Rig rig;
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	size_t at = 0;
	rig.setSetup({{1, "SYNTHS/A.XML"}}, "SONGS/S.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(msg.setup_applied().results_size() == 1 && msg.setup_applied().results(0).ok());
	CHECK(msg.setup_applied().has_fx_song_result() && msg.setup_applied().fx_song_result().ok()
	      && msg.setup_applied().fx_song_result().error().empty());
	// A song that doesn't read: its error, and the bindings as usual.
	rig.setSetup({{1, "SYNTHS/A.XML"}, {2, "SYNTHS/B.XML"}}, "SONGS/BAD.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(!msg.setup_applied().fx_song_result().ok()
	      && msg.setup_applied().fx_song_result().error() == "song not found: SONGS/BAD.XML");
	CHECK(msg.setup_applied().results_size() == 2 && msg.setup_applied().results(1).ok());
	// A live Piece unloads the Setup, FX song and all; StopPiece brings it back with its FX song.
	rig.setSetup({{1, "SYNTHS/A.XML"}}, "SONGS/S.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	rig.send(playPiece("techno-dub", 7));
	rig.send(stopPiece());
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(msg.setup_applied().fx_song_result().ok());
	CHECK(rig.firmware.waitRan(6));
	const std::vector<std::string> expected = {"setup 1 fx SONGS/S.XML", "setup 2 fx SONGS/BAD.XML",
	                                           "setup 1 fx SONGS/S.XML", "play techno-dub 7 picks 1",
	                                           "leave",                  "setup 1 fx SONGS/S.XML"};
	CHECK(rig.firmware.ran() == expected);
}

} // namespace

int main() {
	testDevicesReporter();
	testActivityThrottle();
	testCapabilitiesAndBeforeTheCard();
	testSetupAndAuditionOneAtATimeInOrder();
	testBootFailureAndRetry();
	testBootFailureForGoodRestarts();
	testSameCardByAnotherPath();
	testNotesMidiInAndActivity();
	testMidiDevices();
	testNoMidiBackend();
	testFreeze();
	testPieceLive();
	testFxSong();
	if (gFailures != 0) {
		std::fprintf(stderr, "test_live_unit: %d failure(s)\n", gFailures);
		return 1;
	}
	std::fprintf(stderr, "test_live_unit: PASS\n");
	return 0;
}
