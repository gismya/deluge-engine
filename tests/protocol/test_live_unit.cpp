// C++ unit tests for serve's live firmware handler (E12, spec §5, §7.3, §7.4, §7.7), with a fake firmware and a fake
// MIDI input: SetCard boots once, SetSetup and Audition run one at a time in order, Note and MIDI in reach the
// firmware with MidiActivity throttled per channel, the MIDI half of SetDevices and Devices, Freeze, the card change.
// E44 (spec-v2 §5, §10.3): the editor's commands, one reply per Edit in order, the recovery copy, and the Editor sound
// kept across a live Piece. E45 (spec-v2 §6): SaveSound in the queue's order, its path checks and `exists`, the copy
// into a temporary card folder, the refresh after SoundSaved, and late files copied into the overlay. E64: the
// LiveEditor on its own, through the LiveThread seam, with a fake live thread whose jobs run when the test says.
// The real firmware behind it is tested end to end by tests/protocol/test_live.py.

#include "server/card_folder.h"
#include "server/devices.h"
#include "server/editor_messages.h"
#include "server/live_editor.h"
#include "server/live_handler.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <filesystem>
#include <fstream>
#include <functional>
#include <mutex>
#include <optional>
#include <string>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>
#include <vector>

namespace srv = deluge::engine::server;
namespace epb = deluge::engine::proto;
namespace pump = deluge::engine::pump;
namespace core = deluge::engine::core;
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
				// KIND_NOT_SET: any kind `match` takes.
				if ((sent_[i].kind_case() == kind || kind == epb::FromEngine::KIND_NOT_SET) && (!match || match(sent_[i]))) {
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
	std::vector<epb::FromEngine> all() {
		std::lock_guard<std::mutex> lock(mutex_);
		return sent_;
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
	void handle(const epb::ToEngine& msg, srv::MessageSender& sender) override {
		std::lock_guard<std::mutex> lock(mutex);
		got.push_back(msg);
		if (msg.kind_case() == epb::ToEngine::kSetCard) {
			// How many SoundSaved had gone out when each SetCard came (the refresh follows its save's reply).
			savedBeforeSetCard.push_back(static_cast<RecordingSender&>(sender).count(epb::FromEngine::kSoundSaved));
		}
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
	std::vector<size_t> savedBeforeSetCard;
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
		post("setup " + std::to_string(setup.bindings.size()) + (setup.fxSong.empty() ? "" : " fx " + setup.fxSong)
		         + (setup.editorChannel == 0 ? "" : " editor " + std::to_string(setup.editorChannel)),
		     [this, setup, done = std::move(done)] {
			     srv::LiveSetupResult result;
			     // Refused as a whole, as the Engine's setSetup is (a channel given twice, a binding on the editor's
			     // channel): nothing changes, the editor stays where it was.
			     std::string refusal;
			     for (size_t i = 0; i < setup.bindings.size() && refusal.empty(); ++i) {
				     const uint32_t ch = setup.bindings[i].channel;
				     for (size_t j = 0; j < i; ++j) {
					     if (setup.bindings[j].channel == ch) {
						     refusal = "channel " + std::to_string(ch) + " is bound twice";
					     }
				     }
				     if (ch == setup.editorChannel) {
					     refusal = "channel " + std::to_string(ch) + " is the editor's";
				     }
			     }
			     if (!refusal.empty()) {
				     std::lock_guard<std::mutex> lock(mutex_);
				     result.refused = true;
				     result.editorChannel = editorAt;
				     for (const srv::LiveBinding& b : setup.bindings) {
					     result.bindings.push_back({b.channel, false, refusal});
				     }
				     result.fxSong = {setup.fxSong.empty(), setup.fxSong.empty() ? "" : refusal};
				     done(std::move(result));
				     return;
			     }
			     // An FX song change puts the Song's reverb in (spec-v2 §15).
			     if (setup.fxSong != fxApplied) {
				     fxApplied = setup.fxSong;
				     reverb = songReverb();
			     }
			     // Auto is 16 here; with no bindings it takes every channel.
			     result.editorChannel = setup.editorChannel == 0 ? 16 : setup.editorChannel;
			     result.editorAllChannels = setup.editorChannel == 0 && setup.bindings.empty();
			     for (const srv::LiveBinding& b : setup.bindings) {
				     const bool bad = b.path.find("BAD") != std::string::npos;
				     result.bindings.push_back({b.channel, !bad, bad ? "not found: " + b.path : ""});
			     }
			     {
				     std::lock_guard<std::mutex> lock(mutex_);
				     bound.clear();
				     for (const srv::LiveBinding& b : setup.bindings) {
					     bound.push_back(std::to_string(b.channel) + " " + b.path);
				     }
				     editorAt = result.editorChannel;
			     }
			     if (setup.fxSong.find("BAD") != std::string::npos) {
				     result.fxSong = {false, "song not found: " + setup.fxSong};
			     }
			     done(std::move(result));
		     });
	}
	void audition(const std::string& path, uint8_t note, uint8_t velocity, uint32_t ms,
	              std::function<void(bool, std::string, uint32_t)> done) override {
		post("audition " + path + " " + std::to_string(note) + " " + std::to_string(velocity) + " " + std::to_string(ms),
		     [path, done = std::move(done)] {
			     const bool bad = path.find("BAD") != std::string::npos;
			     done(!bad, bad ? "not found: " + path : "", 15);
		     });
	}
	void playPiece(const deluge::engine::core::PieceRequest& piece, std::function<void(bool, std::string)> done) override {
		std::string xmlPicks; // E47: XML picks reach the firmware with their XML
		for (const core::PiecePick& p : piece.picks) {
			if (!p.xml.empty()) {
				xmlPicks += " xml " + std::to_string(p.index) + " " + p.xml;
			}
		}
		post("play " + piece.genre + " " + std::to_string(piece.seed) + " picks " + std::to_string(piece.picks.size())
		         + xmlPicks,
		     [this, piece, done = std::move(done)] {
			     soundOpen = false; // the Setup's unload frees the Editor sound too, and its reverb goes back
			     {
				     std::lock_guard<std::mutex> lock(mutex_);
				     bound.clear(); // the Setup is unloaded for the Piece
			     }
			     reverb = songReverb();
			     fxApplied = "(none: read again after the Piece)";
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
	// The Editor sound: one value, "v", which an edit's settings set (a setting named "refuse" is refused whole, as
	// the Engine's "no sound is open" or "busy" are). The overlay writer writes "<sound v=N/>". E51: the Song's reverb
	// room size, "song.reverb.roomSize", which edits set too and the file never holds: 30 under no FX song, 45 under
	// one, back at an FX song change and when the sound closes; reading it (soundState) isn't logged in ran().
	void openSound(const core::OpenSoundRequest& request, std::function<void(core::SoundState)> done) override {
		post("open " + (request.xml.empty() ? request.path : "xml " + request.xml),
		     [this, request, done = std::move(done)] {
			     core::SoundState s;
			     if (request.path.find("BAD") != std::string::npos) {
				     s.error = "preset not found on card image: " + request.path;
				     done(std::move(s));
				     return;
			     }
			     if (failReopen && !request.xml.empty()) {
				     s.error = "out of memory";
				     done(std::move(s));
				     return;
			     }
			     if (!request.xml.empty()) {
				     soundValue = std::stoll(request.xml.substr(request.xml.find('=') + 1));
			     }
			     else {
				     soundValue = 1;
			     }
			     soundOpen = true;
			     reverb = songReverb();
			     s = state();
			     s.name = request.name;
			     s.sourcePath = request.sourcePath;
			     s.warnings.push_back("kept cable");
			     done(std::move(s));
		     });
	}
	void soundState(std::function<void(core::SoundState)> done) override {
		post({}, [this, done = std::move(done)] { done(soundOpen ? state() : core::SoundState{}); });
	}
	void closeSound(std::function<void(bool, std::string)> done) override {
		post("close", [this, done = std::move(done)] {
			const bool was = soundOpen;
			soundOpen = false;
			reverb = songReverb();
			done(was, was ? "" : "no sound is open");
		});
	}
	void editKit(const core::EditKitRequest& request, std::function<void(core::KitChangeResult)> done) override {
		post("edit_kit", [this, request, done = std::move(done)] {
			core::KitChangeResult r;
			if (!soundOpen) {
				r.error = "no sound is open";
			}
			else if (request.op == core::EditKitRequest::Op::RemoveDrum && request.index == 99) {
				r.error = "index out of range";
			}
			else {
				r.ok = true;
				r.state = state();
				r.state.kind = "kit";
				r.state.drums.push_back({"KICK", "sound", "SAMPLES/K.wav"});
				if (request.op == core::EditKitRequest::Op::RemoveDrum) {
					r.removedXml.push_back("<sound><name>SNARE</name></sound>");
				}
			}
			done(std::move(r));
		});
	}
	void sliceSample(const core::SliceRequest& request, std::function<void(core::KitChangeResult)> done) override {
		post("slice " + request.path + " " + std::to_string(request.count) + " " + std::to_string(request.points.size()),
		     [this, request, done = std::move(done)] {
			     core::KitChangeResult r;
			     if (!soundOpen) {
				     r.error = "no sound is open";
			     }
			     else if (request.count == 0 && request.points.empty()) {
				     r.error = "a SliceSample names a count or points, not both";
			     }
			     else {
				     r.ok = true;
				     r.state = state();
				     r.state.kind = "kit";
				     r.state.drums.push_back({"1", "sound", request.path});
				     r.state.drums.push_back({"2", "sound", request.path});
				     r.removedXml.push_back("<sound><name>ONE</name></sound>");
				     r.removedSelected.push_back(true);
			     }
			     done(std::move(r));
		     });
	}
	void loadDx7Patch(const core::Dx7LoadRequest& request, std::function<void(core::EditResult)> done) override {
		post("load_dx7 " + std::to_string(request.index) + " " + request.bank + " " + std::to_string(request.drum),
		     [this, request, done = std::move(done)] {
			     core::EditResult r;
			     r.seq = request.seq;
			     if (!soundOpen) {
				     r.error = "no sound is open";
			     }
			     else {
				     r.ok = true;
				     r.changes.push_back({"osc1.dx7patch.algorithm", core::EditValue::ofNumber(0),
				                          core::EditValue::ofNumber(request.index)});
			     }
			     done(std::move(r));
		     });
	}
	void edit(const core::EditRequest& request, std::function<void(core::EditResult)> done) override {
		post("edit " + std::to_string(request.seq), [this, request, done = std::move(done)] {
			core::EditResult r;
			r.seq = request.seq;
			if (!soundOpen) {
				r.error = "no sound is open";
				done(std::move(r));
				return;
			}
			for (const core::SettingValue& v : request.settings) {
				if (v.name == "refuse") {
					r.error = "busy: a Setup change or audition is running";
					done(std::move(r));
					return;
				}
			}
			r.ok = true;
			for (const core::SettingValue& v : request.settings) {
				if (v.name == "v" && v.value.number != soundValue) {
					r.changes.push_back({"v", core::EditValue::ofNumber(soundValue), v.value});
					soundValue = v.value.number;
				}
				else if (v.name == "song.reverb.roomSize" && v.value.number != reverb) {
					r.changes.push_back({v.name, core::EditValue::ofNumber(reverb), v.value});
					reverb = v.value.number;
				}
				else if (v.name != "v" && v.name != "song.reverb.roomSize") {
					r.errors.push_back({v.name, "unknown name"});
				}
			}
			for (const core::CableValue& c : request.cables) {
				r.cableChanges.push_back({c.cable, 5, c.amount, "bipolar", "bipolar"});
			}
			if (request.drag) {
				r.voicesReleased = true;
				r.hiddenChanged = true;
				r.options.push_back({"osc1.type", {{core::EditValue::ofNumber(3), "Three"}}});
			}
			done(std::move(r));
		});
	}
	void writeSound(const std::string& path, std::function<void(bool, std::string, std::string)> done) override {
		post("write " + path, [this, done = std::move(done)] {
			if (!soundOpen) {
				done(false, "", "no sound is open");
				return;
			}
			done(true, "<sound v=" + std::to_string(soundValue) + "/>", "");
		});
	}
	std::vector<core::CardFile> bootedCardFiles() override {
		std::lock_guard<std::mutex> lock(mutex_);
		return bootFiles;
	}
	void putCardFile(const std::string& path, std::string bytes, std::function<void(bool, std::string)> done) override {
		post("put " + path + " " + bytes, [done = std::move(done)] { done(true, ""); });
	}
	void nameSound(const std::string& name, const std::string& sourcePath,
	               std::function<void(bool, std::string)> done) override {
		post("name " + name + " " + sourcePath, [this, done = std::move(done)] {
			done(soundOpen, soundOpen ? "" : "no sound is open");
		});
	}
	bool editorNote(bool on, uint8_t note, uint8_t velocity) override {
		std::lock_guard<std::mutex> lock(mutex_);
		editorNotes.push_back({on ? uint8_t{1} : uint8_t{0}, note, velocity});
		return true;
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
	std::atomic<bool> failReopen{false}; // an open from XML (the sound kept across a Piece) fails
	std::vector<std::string> boots;
	std::vector<core::CardFile> bootFiles; // what bootedCardFiles() reports
	std::vector<uint8_t> midi;
	std::vector<uint8_t> notes;
	std::vector<std::array<uint8_t, 3>> editorNotes; // on (1/0), note, velocity
	std::vector<std::string> bound; // what the last Setup applied bound, "channel path" (empty while a Piece plays)
	uint32_t editorAt = 0;          // where the last Setup applied put the editor
	// The engine thread's (the fake's thread) only.
	bool soundOpen = false;
	int64_t soundValue = 0;
	int64_t reverb = 30;
	std::string fxApplied;
	int64_t songReverb() const { return fxApplied.empty() || fxApplied.starts_with("(") ? 30 : 45; }
	// The Editor sound as soundState() reads it.
	core::SoundState state() const {
		core::SoundState s;
		s.ok = true;
		s.kind = "synth";
		s.values.push_back({"v", core::EditValue::ofNumber(soundValue)});
		s.values.push_back({"song.reverb.roomSize", core::EditValue::ofNumber(reverb)});
		s.cables.push_back({{"lfo1", "defaultParams.pan", ""}, 5, "bipolar"});
		s.hidden.push_back({"osc2.type", "ring mod"});
		s.options.push_back({"osc1.type", {{core::EditValue::ofText("saw"), "Saw"}}});
		return s;
	}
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
			if (!what.empty()) {
				ran_.push_back(what);
			}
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

	explicit Rig(bool withMidi = true, std::chrono::milliseconds recoveryDelay = 1000ms) {
		srv::LiveConfig config;
		config.devices = next.devices;
		config.recoveryDelay = recoveryDelay;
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
	void openSound(const std::string& path, const std::string& xml = {}) {
		epb::ToEngine m;
		if (xml.empty()) {
			m.mutable_open_sound()->set_path(path);
		}
		else {
			m.mutable_open_sound()->set_xml(xml);
		}
		m.mutable_open_sound()->set_name("Sound");
		m.mutable_open_sound()->set_source_path(path);
		send(m);
	}
	void edit(uint64_t seq, const std::string& name, int64_t value, bool drag = false) {
		epb::ToEngine m;
		m.mutable_edit()->set_seq(seq);
		m.mutable_edit()->set_drag(drag);
		auto* v = m.mutable_edit()->add_settings();
		v->set_name(name);
		v->mutable_value()->set_number(value);
		send(m);
	}
	void getSoundXml() {
		epb::ToEngine m;
		m.mutable_get_sound_xml();
		send(m);
	}
	// The replies to Edits (SoundChanged, ErrorReply{edit}) from `from` on, as "seq" or "error".
	std::vector<std::string> editReplies(size_t want, size_t from = 0) {
		std::vector<std::string> out;
		epb::FromEngine msg;
		size_t at = from;
		while (out.size() < want) {
			const bool got = sender.waitFor(epb::FromEngine::KIND_NOT_SET, &msg, &at, 10s, [](const epb::FromEngine& m) {
				return m.kind_case() == epb::FromEngine::kSoundChanged
				       || (m.kind_case() == epb::FromEngine::kError && m.error().command() == "edit");
			});
			if (!got) {
				break;
			}
			out.push_back(msg.kind_case() == epb::FromEngine::kSoundChanged ? std::to_string(msg.sound_changed().seq())
			                                                                : "error");
		}
		return out;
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
	CHECK((caps
	       == std::vector<std::string>{"pieces", "render", "setups", "audition", "play_live", "editor", "kits",
	                                   "dx7_banks", "save", "try_in_piece", "try_unsaved"}));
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

	// Out of range: refused. (Channel 0 is the editor's since E44.)
	rig.note(17, 60, true);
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

// A RenderPiece with a path pick on Part 1 and an `editor` pick on Part 2 (E47, spec-v2 §9).
epb::ToEngine editorRender(const std::string& id) {
	epb::ToEngine m;
	m.mutable_render_piece()->set_id(id);
	m.mutable_render_piece()->set_wav_path("/r/" + id + ".wav");
	auto* recipe = m.mutable_render_piece()->mutable_recipe();
	recipe->set_genre("techno-dub");
	recipe->set_seed(1);
	auto* pick = recipe->add_picks();
	pick->set_part(1);
	pick->set_path("SYNTHS/P.XML");
	pick = recipe->add_picks();
	pick->set_part(2);
	pick->mutable_editor();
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
// E51 (spec-v2 §10.3, §15): what moves the sound with no Edit behind it (the Song's reverb at an FX song change, the
// values a Piece's reload reset) reaches the GUI as a SoundChanged with seq 0, in queue order, answering no Edit. A
// change to a value only tried (never in the file) makes no recovery copy.
void testChangesWithoutAnEdit() {
	Rig rig(true, 100ms);
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	size_t at = 0;
	auto isSeq0 = [](const epb::FromEngine& m) { return m.sound_changed().seq() == 0; };
	rig.setSetup({});
	rig.openSound("SYNTHS/B.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	rig.edit(1, "song.reverb.roomSize", 40);
	CHECK((rig.editReplies(1) == std::vector<std::string>{"1"}));
	std::this_thread::sleep_for(400ms); // four recovery delays
	CHECK(rig.sender.count(epb::FromEngine::kSoundXml) == 0);

	// An FX song: its reverb comes in, and the GUI hears it after SetupApplied, before the next Edit's reply.
	rig.setSetup({}, "SONGS/S.XML");
	rig.edit(2, "v", 7);
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	size_t changedAt = at;
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundChanged, &msg, &changedAt));
	CHECK(isSeq0(msg) && msg.sound_changed().changes_size() == 1);
	CHECK(msg.sound_changed().changes(0).name() == "song.reverb.roomSize"
	      && msg.sound_changed().changes(0).old_value().number() == 40
	      && msg.sound_changed().changes(0).new_value().number() == 45);
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundChanged, &msg, &changedAt));
	CHECK(msg.sound_changed().seq() == 2);
	std::this_thread::sleep_for(400ms);
	CHECK(rig.sender.count(epb::FromEngine::kSoundXml) == 1); // edit 2's, not the reverb's
	// The same FX song: nothing moves, nothing is said.
	rig.setSetup({}, "SONGS/S.XML");
	rig.edit(3, "song.reverb.roomSize", 20);
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	changedAt = at;
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundChanged, &msg, &changedAt));
	CHECK(msg.sound_changed().seq() == 3);

	// A Piece: the sound comes back from its XML, the tried reverb as the Song has it.
	rig.send(playPiece("techno-dub", 7));
	rig.send(stopPiece());
	rig.edit(4, "v", 8);
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	changedAt = at;
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundChanged, &msg, &changedAt));
	CHECK(isSeq0(msg) && msg.sound_changed().changes_size() == 1
	      && msg.sound_changed().changes(0).old_value().number() == 20
	      && msg.sound_changed().changes(0).new_value().number() == 45);
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundChanged, &msg, &changedAt));
	CHECK(msg.sound_changed().seq() == 4);
	CHECK(rig.sender.count(epb::FromEngine::kSoundOpened) == 1);
	// Every Edit still has its one reply, in order; the seq-0 messages answer none.
	CHECK((rig.editReplies(6) == std::vector<std::string>{"1", "0", "2", "3", "0", "4"}));
	CHECK(rig.sender.count(epb::FromEngine::kSoundChanged, isSeq0) == 2);
}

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

// E44 (spec-v2 §10.3): every Edit gets exactly one reply, SoundChanged{seq} or ErrorReply{edit}, in the order the Edits
// came, decided in queue order (never early, on the reader thread), and none is dropped however many wait.
void testEditRepliesOnePerEditInOrder() {
	Rig rig;
	epb::FromEngine msg;
	size_t at = 0;
	// Before the card: refused, in order, through the live thread.
	rig.edit(1, "v", 2);
	rig.edit(2, "v", 3);
	CHECK((rig.editReplies(2) == std::vector<std::string>{"error", "error"}));
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());

	// No sound open yet: refused by the Engine, as ErrorReply{edit}.
	const size_t beforeNoSound = rig.sender.size();
	rig.edit(3, "v", 4);
	CHECK((rig.editReplies(1, beforeNoSound) == std::vector<std::string>{"error"}));

	// A burst queued behind the open while the firmware is held, a whole-edit refusal in the middle: one reply each,
	// in order. The open's SoundOpened comes first.
	rig.firmware.hold(true);
	const size_t from = rig.sender.size();
	rig.openSound("SYNTHS/A.XML");
	rig.edit(10, "v", 11);
	rig.edit(11, "v", 12);
	rig.edit(12, "refuse", 1);
	rig.edit(13, "v", 13);
	rig.edit(14, "v", 14, true);
	std::this_thread::sleep_for(30ms);
	CHECK(rig.sender.count(epb::FromEngine::kError) == 3); // nothing decided early
	rig.firmware.hold(false);
	CHECK((rig.editReplies(5, from) == std::vector<std::string>{"10", "11", "error", "13", "14"}));
	size_t openedAt = from;
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &openedAt));
	size_t firstChanged = from;
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundChanged, &msg, &firstChanged));
	CHECK(openedAt < firstChanged);
	auto busy = [](const epb::FromEngine& m) { return m.error().message().find("busy") != std::string::npos; };
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s, busy));
	CHECK(msg.error().command() == "edit");

	// Hundreds waiting at once: none dropped.
	rig.firmware.hold(true);
	const size_t burst = rig.sender.size();
	std::vector<std::string> want;
	for (uint64_t seq = 100; seq < 600; ++seq) {
		rig.edit(seq, seq % 50 == 0 ? "refuse" : "v", static_cast<int64_t>(seq), seq % 2 == 0);
		want.push_back(seq % 50 == 0 ? "error" : std::to_string(seq));
	}
	rig.firmware.hold(false);
	CHECK(rig.editReplies(want.size(), burst) == want);
}

// E52: every EditKit gets one reply, KitChanged or ErrorReply{edit_kit}, in queue order with Edits; KitChanged carries
// the drums, the removed XML and the whole sound; it makes the recovery copy due.
void testEditKitRepliesInOrderWithEdits() {
	Rig rig;
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	auto editKit = [&rig](uint32_t removeIndex) {
		epb::ToEngine m;
		m.mutable_edit_kit()->mutable_remove_drum()->set_index(removeIndex);
		rig.send(m);
	};
	// No sound open: refused by the Engine.
	size_t at = rig.sender.size();
	editKit(0);
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at));
	CHECK(msg.error().command() == "edit_kit" && msg.error().message() == "no sound is open");
	// No change named: refused before the Engine.
	at = rig.sender.size();
	rig.send([] {
		epb::ToEngine m;
		m.mutable_edit_kit();
		return m;
	}());
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at));
	CHECK(msg.error().command() == "edit_kit");

	rig.firmware.hold(true);
	const size_t from = rig.sender.size();
	rig.openSound("KITS/A.XML");
	rig.edit(1, "v", 2);
	editKit(0);
	rig.edit(2, "v", 3);
	editKit(99);
	rig.edit(3, "v", 4);
	rig.firmware.hold(false);
	std::vector<std::string> order;
	size_t scan = from;
	while (order.size() < 6) {
		if (!rig.sender.waitFor(epb::FromEngine::KIND_NOT_SET, &msg, &scan, 10s, [](const epb::FromEngine& m) {
			    return m.kind_case() == epb::FromEngine::kSoundOpened || m.kind_case() == epb::FromEngine::kSoundChanged
			           || m.kind_case() == epb::FromEngine::kKitChanged || m.kind_case() == epb::FromEngine::kError;
		    })) {
			break;
		}
		switch (msg.kind_case()) {
		case epb::FromEngine::kSoundOpened:
			order.push_back("opened");
			break;
		case epb::FromEngine::kSoundChanged:
			order.push_back(std::to_string(msg.sound_changed().seq()));
			break;
		case epb::FromEngine::kKitChanged: {
			const epb::KitChanged& k = msg.kit_changed();
			CHECK(k.drums_size() == 1 && k.drums(0).name() == "KICK" && k.drums(0).kind() == "sound"
			      && k.drums(0).sample_path() == "SAMPLES/K.wav");
			CHECK(k.removed_xml_size() == 1 && k.removed_xml(0) == "<sound><name>SNARE</name></sound>");
			CHECK(k.values_size() == 2 && k.cables_size() == 1 && k.hidden_size() == 1 && k.options_size() == 1);
			order.push_back("kit");
			break;
		}
		default:
			order.push_back(msg.error().command());
		}
	}
	CHECK((order == std::vector<std::string>{"opened", "1", "kit", "2", "edit_kit", "3"}));
	// A KitChanged makes the recovery copy due, as a SoundChanged does.
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundXml, &msg, &scan));
}

// SoundOpened and SoundChanged carry what the Engine reported; OpenSound, CloseSound, GetSoundXml; Note channel 0.
void testEditorMessages() {
	Rig rig;
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	size_t at = 0;
	rig.openSound("SYNTHS/BAD.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	CHECK(!msg.sound_opened().ok() && msg.sound_opened().error().find("not found") != std::string::npos
	      && msg.sound_opened().name() == "Sound" && msg.sound_opened().source_path() == "SYNTHS/BAD.XML");
	rig.openSound("SYNTHS/A.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	const epb::SoundOpened& o = msg.sound_opened();
	CHECK(o.ok() && o.name() == "Sound" && o.source_path() == "SYNTHS/A.XML" && o.kind() == "synth");
	CHECK(o.values_size() == 2 && o.values(0).name() == "v" && o.values(0).value().number() == 1
	      && o.values(1).name() == "song.reverb.roomSize");
	CHECK(o.cables_size() == 1 && o.cables(0).cable().source() == "lfo1" && !o.cables(0).has_depth_of()
	      && o.cables(0).amount() == 5 && o.cables(0).polarity() == "bipolar");
	CHECK(o.hidden_size() == 1 && o.hidden(0).name() == "osc2.type" && o.hidden(0).reason() == "ring mod");
	CHECK(o.options_size() == 1 && o.options(0).choices(0).value() == "saw" && o.options(0).choices(0).label() == "Saw");
	CHECK(o.warnings_size() == 1);

	epb::ToEngine e;
	e.mutable_edit()->set_seq(4);
	e.mutable_edit()->set_drag(true);
	auto* sv = e.mutable_edit()->add_settings();
	sv->set_name("v");
	sv->mutable_value()->set_number(9);
	auto* bad = e.mutable_edit()->add_settings();
	bad->set_name("nope");
	bad->mutable_value()->set_text("x");
	auto* c = e.mutable_edit()->add_cables();
	c->mutable_cable()->set_source("velocity");
	c->mutable_cable()->set_destination("defaultParams.lpfFrequency");
	c->set_depth_of("lfo1");
	c->set_amount(77);
	rig.send(e);
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundChanged, &msg, &at));
	const epb::SoundChanged& ch = msg.sound_changed();
	CHECK(ch.seq() == 4 && ch.changes_size() == 1 && ch.changes(0).name() == "v"
	      && ch.changes(0).old_value().number() == 1 && ch.changes(0).new_value().number() == 9);
	CHECK(ch.cable_changes_size() == 1 && ch.cable_changes(0).depth_of() == "lfo1"
	      && ch.cable_changes(0).cable().destination() == "defaultParams.lpfFrequency"
	      && ch.cable_changes(0).old_amount() == 5 && ch.cable_changes(0).new_amount() == 77);
	CHECK(ch.errors_size() == 1 && ch.errors(0).name() == "nope");
	CHECK(ch.voices_released() && ch.hidden_changed() && ch.hidden_size() == 0);
	CHECK(ch.options_size() == 1 && ch.options(0).choices(0).value() == "3"); // numbers as decimal

	// GetSoundXml: the overlay writer's bytes now, with the last edit's seq.
	rig.getSoundXml();
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundXml, &msg, &at));
	CHECK(msg.sound_xml().xml() == "<sound v=9/>" && msg.sound_xml().seq() == 4);
	const std::vector<std::string> ran = rig.firmware.ran();
	CHECK(!ran.empty() && ran.back() == "write _ENGINE/EDITOR.XML");

	// Note on channel 0 plays the Editor sound; 17 is refused.
	rig.note(0, 61, true, 90);
	CHECK(rig.firmware.get(&FakeFirmware::editorNotes).size() == 1
	      && rig.firmware.get(&FakeFirmware::editorNotes)[0] == (std::array<uint8_t, 3>{1, 61, 90}));
	CHECK(rig.firmware.get(&FakeFirmware::notes).empty());
	rig.note(17, 61, true);
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s,
	                         [](const epb::FromEngine& m) { return m.error().command() == "note"; }));

	// CloseSound: gone; GetSoundXml and Edit now answer ErrorReply. A second CloseSound answers nothing.
	epb::ToEngine close;
	close.mutable_close_sound();
	rig.send(close);
	rig.send(close);
	rig.getSoundXml();
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s,
	                         [](const epb::FromEngine& m) { return m.error().command() == "get_sound_xml"; }));
	CHECK(rig.sender.count(epb::FromEngine::kError,
	                       [](const epb::FromEngine& m) { return m.error().command() == "close_sound"; })
	      == 0);
}

// The Setup's editor channel goes to the firmware; SetupApplied says where the editor listens.
void testEditorChannel() {
	Rig rig;
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	size_t at = 0;
	rig.setSetup({});
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(msg.setup_applied().editor_channel() == 16 && msg.setup_applied().editor_all_channels());
	epb::ToEngine m;
	auto* b = m.mutable_set_setup()->add_bindings();
	b->set_channel(1);
	b->set_path("SYNTHS/A.XML");
	m.mutable_set_setup()->set_editor_channel(5);
	rig.send(m);
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(msg.setup_applied().editor_channel() == 5 && !msg.setup_applied().editor_all_channels());
	CHECK(rig.firmware.waitRan(2) && rig.firmware.ran()[1] == "setup 1 editor 5");
}

// #227: a Setup refused as a whole (a channel given twice, a binding on the editor's channel) changes nothing, not
// even the Setup a Piece's end loads again: the last one applied comes back. One sent while a Piece plays and refused
// when it ends answers its refusal, and the last one applied loads instead.
void testRefusedSetupIsNotKept() {
	Rig rig;
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	size_t at = 0;
	const std::vector<std::string> dub{"1 SYNTHS/DUB.XML"};
	rig.setSetup({{1, "SYNTHS/DUB.XML"}});
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(msg.setup_applied().results_size() == 1 && msg.setup_applied().results(0).ok());

	// The editor on a Binding's channel, then a channel given twice: refused, DUB plays on.
	epb::ToEngine onEditor;
	auto* b = onEditor.mutable_set_setup()->add_bindings();
	b->set_channel(1);
	b->set_path("SYNTHS/DUB.XML");
	onEditor.mutable_set_setup()->set_editor_channel(1);
	rig.send(onEditor);
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(msg.setup_applied().results_size() == 1 && !msg.setup_applied().results(0).ok());
	CHECK(msg.setup_applied().results(0).error() == "channel 1 is the editor's");
	CHECK(msg.setup_applied().editor_channel() == 16);
	rig.setSetup({{2, "SYNTHS/A.XML"}, {2, "SYNTHS/B.XML"}});
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(msg.setup_applied().results_size() == 2 && !msg.setup_applied().results(1).ok());
	CHECK(rig.firmware.get(&FakeFirmware::bound) == dub);

	// A Piece, then StopPiece: DUB comes back, not a refused Setup.
	rig.send(playPiece("techno-dub", 7));
	rig.send(stopPiece());
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(msg.setup_applied().results_size() == 1 && msg.setup_applied().results(0).ok());
	CHECK(rig.firmware.waitRan(6) && rig.firmware.ran()[5] == "setup 1");
	CHECK(rig.firmware.get(&FakeFirmware::bound) == dub);

	// Refused at the Piece's end: its refusal answers it (one SetupApplied), and DUB loads again.
	rig.send(playPiece("techno-dub", 8));
	rig.setSetup({{3, "SYNTHS/A.XML"}, {3, "SYNTHS/B.XML"}});
	rig.send(stopPiece());
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(msg.setup_applied().results_size() == 2 && !msg.setup_applied().results(0).ok());
	CHECK(msg.setup_applied().results(0).error() == "channel 3 is bound twice");
	CHECK(msg.setup_applied().editor_channel() == 16); // where the editor listens: DUB's
	CHECK(rig.firmware.waitRan(10));
	const std::vector<std::string> ran = rig.firmware.ran();
	const std::vector<std::string> tail(ran.end() - 4, ran.end());
	CHECK((tail == std::vector<std::string>{"play techno-dub 8 picks 1", "leave", "setup 2", "setup 1"}));
	CHECK(rig.firmware.get(&FakeFirmware::bound) == dub);
	CHECK(!rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at, 200ms)); // the reload sends none of its own

	// A Piece after that: still DUB.
	rig.send(playPiece("techno-dub", 9));
	rig.send(stopPiece());
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	CHECK(rig.firmware.waitRan(13) && rig.firmware.ran()[12] == "setup 1");
	CHECK(rig.firmware.get(&FakeFirmware::bound) == dub);
}

// About recoveryDelay after the last edit that changed something: SoundXml from _ENGINE/EDITOR.XML (spec-v2 §5.7).
void testRecoveryCopy() {
	Rig rig(true, 150ms);
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	size_t at = 0;
	rig.openSound("SYNTHS/A.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	// An edit that changes nothing, or none at all: no copy.
	rig.edit(1, "v", 1);
	CHECK(!rig.sender.waitFor(epb::FromEngine::kSoundXml, &msg, &at, 400ms));
	// A run of edits closer together than the delay: one copy after the last, holding it.
	const auto t0 = std::chrono::steady_clock::now();
	for (int i = 2; i <= 6; ++i) {
		rig.edit(static_cast<uint64_t>(i), "v", i * 10);
		std::this_thread::sleep_for(50ms);
	}
	const auto lastEdit = std::chrono::steady_clock::now() - 50ms;
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundXml, &msg, &at));
	const auto copied = std::chrono::steady_clock::now();
	CHECK(msg.sound_xml().xml() == "<sound v=60/>" && msg.sound_xml().seq() == 6);
	CHECK(copied - lastEdit >= 140ms && copied - t0 >= 300ms);
	CHECK(!rig.sender.waitFor(epb::FromEngine::kSoundXml, &msg, &at, 400ms)); // once
	const std::vector<std::string> ran = rig.firmware.ran();
	CHECK(std::count(ran.begin(), ran.end(), "write _ENGINE/EDITOR.XML") == 1);
	// Closing the sound drops a copy still to come.
	rig.edit(7, "v", 70);
	epb::ToEngine close;
	close.mutable_close_sound();
	rig.send(close);
	CHECK(!rig.sender.waitFor(epb::FromEngine::kSoundXml, &msg, &at, 400ms));
}

// PlayPiece unloads the Editor sound with the Setup and keeps it (spec-v2 §5.8): written to _ENGINE/EDITOR.XML first,
// Edit and OpenSound refused while the Piece plays, opened again from those bytes after StopPiece, with no SoundOpened.
void testPieceKeepsTheSound() {
	Rig rig(true, 10s); // no recovery copy by the timer in this test
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	size_t at = 0;
	rig.setSetup({{1, "SYNTHS/A.XML"}});
	rig.openSound("SYNTHS/B.XML");
	rig.edit(1, "v", 42);
	rig.send(playPiece("techno-dub", 7));
	rig.edit(2, "v", 43);
	rig.openSound("SYNTHS/C.XML");
	rig.getSoundXml();
	CHECK((rig.editReplies(2) == std::vector<std::string>{"1", "error"}));
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s,
	                         [](const epb::FromEngine& m) { return m.error().command() == "open_sound"; }));
	CHECK(msg.error().message().find("Piece") != std::string::npos);
	// The edited sound went out as a recovery copy when it left; GetSoundXml gives the same bytes meanwhile.
	size_t xmlAt = 0;
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundXml, &msg, &xmlAt));
	CHECK(msg.sound_xml().xml() == "<sound v=42/>" && msg.sound_xml().seq() == 1);
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundXml, &msg, &xmlAt));
	CHECK(msg.sound_xml().xml() == "<sound v=42/>" && msg.sound_xml().seq() == 1);
	rig.send(stopPiece());
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	rig.edit(3, "v", 44);
	CHECK((rig.editReplies(3) == std::vector<std::string>{"1", "error", "3"}));
	size_t changed = 0;
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundChanged, &msg, &changed, 10s,
	                         [](const epb::FromEngine& m) { return m.sound_changed().seq() == 3; }));
	CHECK(msg.sound_changed().changes(0).old_value().number() == 42); // the same value as before the Piece
	CHECK(rig.sender.count(epb::FromEngine::kSoundOpened) == 1);
	const std::vector<std::string> expected = {"setup 1",
	                                           "open SYNTHS/B.XML",
	                                           "edit 1",
	                                           "write _ENGINE/EDITOR.XML",
	                                           "play techno-dub 7 picks 1",
	                                           "leave",
	                                           "setup 1",
	                                           "open xml <sound v=42/>",
	                                           "edit 3"};
	CHECK(rig.firmware.ran() == expected);

	// CloseSound while a Piece plays: nothing comes back after it.
	rig.send(playPiece("techno-dub", 8));
	epb::ToEngine close;
	close.mutable_close_sound();
	rig.send(close);
	rig.send(stopPiece());
	rig.edit(4, "v", 45);
	CHECK((rig.editReplies(4) == std::vector<std::string>{"1", "error", "3", "error"}));
	const std::vector<std::string> ran = rig.firmware.ran();
	CHECK(ran.size() == 14 && ran[13] == "edit 4" && ran[12] == "setup 1");
}

// A kept sound that doesn't load again after the Piece answers SoundOpened{ok false, engine_initiated}: it answers no
// OpenSound, so the GUI can't take it for the reply to an open of the same file sent right after (E62, spec-v2 §10.3).
// Every reply to an OpenSound, failed or not, has engine_initiated false.
void testFailedReloadIsEngineInitiated() {
	Rig rig(true, 10s);
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	size_t at = 0;
	rig.openSound("SYNTHS/BAD.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	CHECK(!msg.sound_opened().ok() && !msg.sound_opened().engine_initiated());
	rig.openSound("SYNTHS/B.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	CHECK(msg.sound_opened().ok() && !msg.sound_opened().engine_initiated());
	rig.send(playPiece("techno-dub", 7));
	rig.firmware.failReopen = true;
	rig.send(stopPiece());
	rig.openSound("SYNTHS/B.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	CHECK(!msg.sound_opened().ok() && msg.sound_opened().engine_initiated());
	CHECK(msg.sound_opened().name() == "Sound" && msg.sound_opened().source_path() == "SYNTHS/B.XML");
	CHECK(msg.sound_opened().error().find("out of memory") != std::string::npos);
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	CHECK(msg.sound_opened().ok() && !msg.sound_opened().engine_initiated());
	CHECK(msg.sound_opened().source_path() == "SYNTHS/B.XML");
}

namespace fs = std::filesystem;
namespace cf = deluge::engine::server::card_folder;

void writeFile(const fs::path& path, const std::string& text) {
	fs::create_directories(path.parent_path());
	std::ofstream out(path, std::ios::binary | std::ios::trunc);
	out << text;
}

std::string readFile(const fs::path& path) {
	std::ifstream in(path, std::ios::binary);
	return std::string(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
}

epb::ToEngine saveSound(const std::string& path, bool overwrite) {
	epb::ToEngine m;
	m.mutable_save_sound()->set_path(path);
	m.mutable_save_sound()->set_overwrite(overwrite);
	return m;
}

// A temporary card folder, removed at the end.
struct TempCard {
	fs::path dir;
	TempCard() {
		std::string pattern = (fs::temp_directory_path() / "deluge-e45-unit-XXXXXX").string();
		dir = ::mkdtemp(pattern.data());
	}
	~TempCard() {
		std::error_code ec;
		fs::remove_all(dir, ec);
	}
	core::CardFile file(const std::string& path) const {
		cf::Stamp s;
		cf::statFile(dir.string(), path, &s);
		return {path, s.size, s.mtimeNs};
	}
};

size_t countRan(const std::vector<std::string>& ran, const std::string& prefix) {
	return static_cast<size_t>(
	    std::count_if(ran.begin(), ran.end(), [&](const std::string& r) { return r.rfind(prefix, 0) == 0; }));
}

void testSaveSound() {
	TempCard card;
	writeFile(card.dir / "SYNTHS/Theirs.XML", "<sound theirs/>");
	writeFile(card.dir / "SYNTHS/A.XML", "<sound a/>");
	writeFile(card.dir / "SYNTHS/RO/Locked.XML", "<sound locked/>");
	Rig rig;
	rig.firmware.bootFiles = {card.file("SYNTHS/Theirs.XML"), card.file("SYNTHS/A.XML"),
	                          card.file("SYNTHS/RO/Locked.XML")};
	rig.setCard(card.dir.string());
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	size_t at = 0;
	auto saved = [&](epb::FromEngine* out) {
		return rig.sender.waitFor(epb::FromEngine::kSoundSaved, out, &at);
	};
	auto refusal = [&](epb::FromEngine* out) {
		return rig.sender.waitFor(epb::FromEngine::kError, out, &at, 10s,
		                          [](const epb::FromEngine& m) { return m.error().command() == "save_sound"; });
	};

	// No sound open: refused whole, nothing written.
	rig.send(saveSound("SYNTHS/Mine.XML", false));
	CHECK(refusal(&msg) && msg.error().message() == "no sound is open");

	rig.openSound("SYNTHS/A.XML");
	rig.edit(1, "v", 7);
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundChanged, &msg, &at));
	const auto before = rig.firmware.ran().size();

	// The path checks and `exists` answer SoundSaved{ok false} before anything is written; the card stays as it was.
	for (const char* bad : {"SYNTHS/Bad?.XML", "KITS/K.XML", "SYNTHS/../X.XML", "SYNTHS/X.TXT"}) {
		rig.send(saveSound(bad, true));
		CHECK(saved(&msg));
		CHECK(msg.sound_saved().path() == bad && !msg.sound_saved().ok() && !msg.sound_saved().error().empty());
	}
	for (const char* theirs : {"SYNTHS/Theirs.XML", "synths/THEIRS.xml"}) {
		rig.send(saveSound(theirs, false));
		CHECK(saved(&msg));
		CHECK(msg.sound_saved().path() == theirs && !msg.sound_saved().ok() && msg.sound_saved().error() == "exists");
	}
	CHECK(readFile(card.dir / "SYNTHS/Theirs.XML") == "<sound theirs/>");
	CHECK(rig.firmware.ran().size() == before); // no write, no name
	CHECK(rig.next.count(epb::ToEngine::kSetCard) == 1); // no refresh

	// A new file: the edit before it is in it, the sound takes its name, then the card refreshes after SoundSaved.
	rig.edit(2, "v", 8);
	rig.send(saveSound("SYNTHS/MINE/Mine.XML", false));
	CHECK(saved(&msg));
	CHECK(msg.sound_saved().ok() && msg.sound_saved().path() == "SYNTHS/MINE/Mine.XML");
	CHECK(readFile(card.dir / "SYNTHS/MINE/Mine.XML") == "<sound v=8/>");
	const std::vector<std::string> ran = rig.firmware.ran();
	// The writer's bytes reach the file's overlay path only after the card folder has them.
	CHECK(ran.size() == before + 4 && ran[before] == "edit 2" && ran[before + 1] == "write _ENGINE/SAVE.XML"
	      && ran[before + 2] == "put SYNTHS/MINE/Mine.XML <sound v=8/>"
	      && ran[before + 3] == "name Mine SYNTHS/MINE/Mine.XML");
	for (int i = 0; i < 200 && rig.next.count(epb::ToEngine::kSetCard) < 2; ++i) {
		std::this_thread::sleep_for(5ms);
	}
	CHECK(rig.next.count(epb::ToEngine::kSetCard) == 2);
	{
		std::lock_guard<std::mutex> lock(rig.next.mutex);
		CHECK(rig.next.got.back().set_card().folder() == card.dir.string());
		CHECK(rig.next.savedBeforeSetCard.size() == 2 && rig.next.savedBeforeSetCard[1] > 0);
	}

	// Overwriting needs overwrite; the file keeps its own name and SoundSaved names it so.
	rig.edit(3, "v", 9);
	rig.send(saveSound("SYNTHS/theirs.xml", true));
	CHECK(saved(&msg));
	CHECK(msg.sound_saved().ok() && msg.sound_saved().path() == "SYNTHS/Theirs.XML");
	CHECK(readFile(card.dir / "SYNTHS/Theirs.XML") == "<sound v=9/>");
	CHECK(rig.firmware.ran().back() == "name Theirs SYNTHS/Theirs.XML");

	// GetSoundXml after the save answers in order with the sound's bytes.
	rig.getSoundXml();
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundXml, &msg, &at));
	CHECK(msg.sound_xml().xml() == "<sound v=9/>" && msg.sound_xml().seq() == 3);

	// Opening its own save again copies nothing more in: the overlay has it.
	const size_t putsAfterSaves = countRan(rig.firmware.ran(), "put ");
	CHECK(putsAfterSaves == 2);
	rig.openSound("SYNTHS/MINE/Mine.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	CHECK(countRan(rig.firmware.ran(), "put ") == putsAfterSaves);

	// A save that fails after the writer ran (the folder can't be written): the overlay never gets its bytes, for the
	// file it would replace or a new name, so the live Engine plays what the folder has.
	if (::geteuid() != 0) {
		fs::permissions(card.dir / "SYNTHS/RO", fs::perms::owner_read | fs::perms::owner_exec);
		rig.edit(4, "v", 10);
		for (const char* path : {"SYNTHS/RO/Locked.XML", "SYNTHS/RO/New.XML"}) {
			rig.send(saveSound(path, true));
			CHECK(saved(&msg));
			CHECK(!msg.sound_saved().ok() && msg.sound_saved().path() == path);
		}
		fs::permissions(card.dir / "SYNTHS/RO", fs::perms::owner_all);
		CHECK(countRan(rig.firmware.ran(), "write _ENGINE/SAVE.XML") == 4);
		CHECK(countRan(rig.firmware.ran(), "put ") == putsAfterSaves);
		rig.openSound("SYNTHS/RO/Locked.XML");
		CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
		CHECK(countRan(rig.firmware.ran(), "put ") == putsAfterSaves); // the overlay holds the folder's bytes already
		CHECK(readFile(card.dir / "SYNTHS/RO/Locked.XML") == "<sound locked/>");
		CHECK(!fs::exists(card.dir / "SYNTHS/RO/New.XML"));
	}

	// While a Piece plays: refused whole.
	rig.send(playPiece("techno-dub", 1));
	rig.send(saveSound("SYNTHS/Later.XML", false));
	CHECK(refusal(&msg) && msg.error().message().find("Piece") != std::string::npos);
	CHECK(!fs::exists(card.dir / "SYNTHS/Later.XML"));
	rig.send(stopPiece());
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	// No temporary file is left in the card.
	for (const auto& e : fs::recursive_directory_iterator(card.dir)) {
		CHECK(e.path().filename().string().rfind(cf::kTempPrefix, 0) != 0);
	}
}

void testLateFiles() {
	TempCard card;
	writeFile(card.dir / "SYNTHS/Old.XML", "<sound old/>");
	writeFile(card.dir / "SONGS/S.XML", "<song/>");
	Rig rig;
	rig.firmware.bootFiles = {card.file("SYNTHS/Old.XML"), card.file("SONGS/S.XML")};
	rig.setCard(card.dir.string());
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	size_t at = 0;

	// A file the booted image has, unchanged: nothing to copy.
	rig.openSound("SYNTHS/Old.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	CHECK(countRan(rig.firmware.ran(), "put ") == 0);

	// A file added after boot, named in another case: copied in (under its own name) before the open reads it, once.
	writeFile(card.dir / "SYNTHS/Late.XML", "<sound late/>");
	rig.openSound("synths/late.xml");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	std::vector<std::string> ran = rig.firmware.ran();
	CHECK(ran.size() >= 2 && ran[ran.size() - 2] == "put SYNTHS/Late.XML <sound late/>"
	      && ran.back() == "open synths/late.xml");
	rig.openSound("SYNTHS/Late.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	CHECK(countRan(rig.firmware.ran(), "put ") == 1);

	// A file changed after boot: its new bytes go in, for an open, a Setup's binding and FX song, and an Audition.
	writeFile(card.dir / "SYNTHS/Old.XML", "<sound old, changed/>");
	writeFile(card.dir / "SONGS/S.XML", "<song changed/>");
	rig.setSetup({{1, "SYNTHS/Old.XML"}}, "SONGS/S.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));
	ran = rig.firmware.ran();
	CHECK(countRan(ran, "put SYNTHS/Old.XML <sound old, changed/>") == 1);
	CHECK(countRan(ran, "put SONGS/S.XML <song changed/>") == 1);
	CHECK(ran.back().rfind("setup 1", 0) == 0);
	writeFile(card.dir / "SYNTHS/Aud.XML", "<sound aud/>");
	epb::ToEngine audition;
	audition.mutable_audition()->set_path("SYNTHS/Aud.XML");
	audition.mutable_audition()->set_note(60);
	const size_t ranBefore = rig.firmware.ran().size();
	rig.send(audition);
	CHECK(rig.firmware.waitRan(ranBefore + 2));
	ran = rig.firmware.ran();
	CHECK(ran[ran.size() - 2] == "put SYNTHS/Aud.XML <sound aud/>" && ran.back().rfind("audition SYNTHS/Aud.XML", 0) == 0);

	// A Piece's pick: copied in before the Piece plays.
	writeFile(card.dir / "SYNTHS/P.XML", "<sound pick/>");
	rig.send(playPiece("techno-dub", 2));
	for (int i = 0; i < 200 && countRan(rig.firmware.ran(), "play ") == 0; ++i) {
		std::this_thread::sleep_for(5ms);
	}
	ran = rig.firmware.ran();
	const auto pickPut = std::find(ran.begin(), ran.end(), "put SYNTHS/P.XML <sound pick/>");
	const auto played = std::find_if(ran.begin(), ran.end(), [](const std::string& r) { return r.rfind("play ", 0) == 0; });
	CHECK(pickPut != ran.end() && played != ran.end() && pickPut < played);
	rig.send(stopPiece());
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));

	// A path that isn't a file of the card folder, leaves it, or goes through a symlink copies nothing.
	writeFile(card.dir.parent_path() / (card.dir.filename().string() + "-outside.XML"), "<sound outside/>");
	fs::create_symlink(card.dir.parent_path() / (card.dir.filename().string() + "-outside.XML"),
	                   card.dir / "SYNTHS/Link.XML");
	const size_t puts = countRan(rig.firmware.ran(), "put ");
	CHECK(puts == 5);
	rig.openSound("SYNTHS/Nowhere.XML");
	rig.openSound("../outside.XML");
	rig.openSound("SYNTHS/Link.XML");
	for (int i = 0; i < 3; ++i) {
		CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	}
	CHECK(countRan(rig.firmware.ran(), "put ") == puts);
	fs::remove(card.dir.parent_path() / (card.dir.filename().string() + "-outside.XML"));

	// E53: an Edit that assigns a sample (an `osc<n>.fileName`, a drum's too) copies the file in before it runs.
	rig.openSound("SYNTHS/Old.XML");
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundOpened, &msg, &at));
	writeFile(card.dir / "SAMPLES/Late.wav", "RIFF late");
	epb::ToEngine assign;
	assign.mutable_edit()->set_seq(7);
	auto* file = assign.mutable_edit()->add_settings();
	file->set_name("soundSources.2.osc1.fileName");
	file->mutable_value()->set_text("SAMPLES/Late.wav");
	auto* other = assign.mutable_edit()->add_settings();
	other->set_name("name");
	other->mutable_value()->set_text("SAMPLES/Other.wav"); // not a file Setting: nothing copied
	writeFile(card.dir / "SAMPLES/Other.wav", "RIFF other");
	rig.send(assign);
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundChanged, &msg, &at));
	ran = rig.firmware.ran();
	CHECK(ran.size() >= 2 && ran[ran.size() - 2] == "put SAMPLES/Late.wav RIFF late" && ran.back() == "edit 7");
	CHECK(countRan(ran, "put SAMPLES/Other.wav RIFF other") == 0);
}

// E58: every SliceSample gets one reply, KitChanged or ErrorReply{slice_sample}, in queue order with Edits; the
// request reaches the Engine as sent (points, transposes); a late sample is copied in first; set_drums carries its
// drums and selection.
void testSliceSampleRepliesInOrderWithEdits() {
	TempCard card;
	Rig rig;
	rig.setCard(card.dir.string());
	CHECK(rig.waitBooted());
	epb::FromEngine msg;
	auto slice = [&rig](uint32_t count) {
		epb::ToEngine m;
		m.mutable_slice_sample()->set_path("SAMPLES/Late.wav");
		m.mutable_slice_sample()->set_count(count);
		rig.send(m);
	};
	size_t at = rig.sender.size();
	slice(4); // no sound open
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at));
	CHECK(msg.error().command() == "slice_sample" && msg.error().message() == "no sound is open");

	writeFile(card.dir / "SAMPLES/Late.wav", "RIFF late");
	rig.firmware.hold(true);
	const size_t from = rig.sender.size();
	rig.openSound("KITS/A.XML");
	rig.edit(1, "v", 2);
	slice(4);
	rig.edit(2, "v", 3);
	slice(0);
	rig.edit(3, "v", 4);
	rig.firmware.hold(false);
	std::vector<std::string> order;
	size_t scan = from;
	while (order.size() < 6) {
		if (!rig.sender.waitFor(epb::FromEngine::KIND_NOT_SET, &msg, &scan, 10s, [](const epb::FromEngine& m) {
			    return m.kind_case() == epb::FromEngine::kSoundOpened || m.kind_case() == epb::FromEngine::kSoundChanged
			           || m.kind_case() == epb::FromEngine::kKitChanged || m.kind_case() == epb::FromEngine::kError;
		    })) {
			break;
		}
		switch (msg.kind_case()) {
		case epb::FromEngine::kSoundOpened:
			order.push_back("opened");
			break;
		case epb::FromEngine::kSoundChanged:
			order.push_back(std::to_string(msg.sound_changed().seq()));
			break;
		case epb::FromEngine::kKitChanged: {
			const epb::KitChanged& k = msg.kit_changed();
			CHECK(k.drums_size() == 2 && k.drums(1).sample_path() == "SAMPLES/Late.wav");
			CHECK(k.removed_xml_size() == 1 && k.removed_selected_size() == 1 && k.removed_selected(0));
			order.push_back("kit");
			break;
		}
		default:
			order.push_back(msg.error().command());
		}
	}
	CHECK((order == std::vector<std::string>{"opened", "1", "kit", "2", "slice_sample", "3"}));
	const std::vector<std::string> ran = rig.firmware.ran();
	const auto sliced = std::find(ran.rbegin(), ran.rend(), "slice SAMPLES/Late.wav 4 0"); // the second one's
	CHECK(sliced != ran.rend() && sliced + 1 != ran.rend() && *(sliced + 1) == "put SAMPLES/Late.wav RIFF late");
	// A KitChanged makes the recovery copy due, as a SoundChanged does.
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundXml, &msg, &scan));

	// The request's fields reach the Engine API as sent.
	epb::SliceSample s;
	s.set_path("SAMPLES/X.wav");
	auto* p = s.add_points();
	p->set_start(1000);
	p->set_transpose(-30);
	const core::SliceRequest r = srv::sliceRequestFrom(s);
	CHECK(r.path == "SAMPLES/X.wav" && r.count == 0 && r.points.size() == 1 && r.points[0].start == 1000
	      && r.points[0].transpose == -30);
	epb::EditKit k;
	k.mutable_set_drums()->add_xml("<sound/>");
	k.mutable_set_drums()->add_xml("<midiOutput/>");
	core::EditKitRequest e = srv::editKitRequestFrom(k);
	CHECK(e.op == core::EditKitRequest::Op::SetDrums && e.drums.size() == 2 && e.drums[1] == "<midiOutput/>"
	      && e.drumsSelected == -1);
	k.mutable_set_drums()->set_selected(1);
	CHECK(srv::editKitRequestFrom(k).drumsSelected == 1);
	k.mutable_set_drums()->set_selected(-1);
	CHECK(srv::editKitRequestFrom(k).drumsSelected == -2); // a sent negative index is out of range
}

} // namespace

// E47 (spec-v2 §9): an `editor` pick is the Editor sound's XML as it is when its turn comes in the live queue (after
// every Edit before it), named by the sound's name, passed on to the PiecesHandler as an XML pick. With no sound open
// it is RenderFailed (it has an id; an ErrorReply would leave the render pending). A CancelRender that finds it still
// queued ends it. A Piece playing live gives the bytes the sound left with. PlayPiece takes XML picks to the firmware
// and refuses an editor pick.
void testTryInPiece() {
	Rig rig(true, 10s);
	epb::FromEngine msg;
	size_t at = 0;
	auto renderPassedOn = [&](const std::string& id, epb::RenderPiece* out) {
		for (int i = 0; i < 2000; ++i) { // up to 10 s: a limit, not a speed
			{
				std::lock_guard<std::mutex> lock(rig.next.mutex);
				for (const epb::ToEngine& m : rig.next.got) {
					if (m.has_render_piece() && m.render_piece().id() == id) {
						*out = m.render_piece();
						return true;
					}
				}
			}
			std::this_thread::sleep_for(5ms);
		}
		return false;
	};
	auto failed = [&](const std::string& id, const std::string& error) {
		const bool got = rig.sender.waitFor(epb::FromEngine::kRenderFailed, &msg, &at, 10s,
		                                    [&](const epb::FromEngine& m) { return m.render_failed().id() == id; });
		return got && msg.render_failed().error() == error;
	};
	epb::RenderPiece passed;

	// Before the card, and with no sound open: RenderFailed with the GUI's wording, nothing passed on.
	rig.send(editorRender("R0"));
	CHECK(failed("R0", "no sound is open"));
	rig.setCard("/cards/pack");
	CHECK(rig.waitBooted());
	rig.send(editorRender("R1"));
	CHECK(failed("R1", "no sound is open"));
	CHECK(rig.next.count(epb::ToEngine::kRenderPiece) == 0);

	// The sound as it is at the request: Edit 1 is in it, Edit 2 (after it) isn't.
	rig.openSound("SYNTHS/B.XML");
	rig.edit(1, "v", 42);
	rig.send(editorRender("R2"));
	rig.edit(2, "v", 43);
	CHECK((rig.editReplies(2) == std::vector<std::string>{"1", "2"}));
	CHECK(renderPassedOn("R2", &passed));
	CHECK(passed.wav_path() == "/r/R2.wav" && passed.recipe().genre() == "techno-dub"
	      && passed.recipe().picks_size() == 2);
	CHECK(passed.recipe().picks(0).part() == 1 && passed.recipe().picks(0).path() == "SYNTHS/P.XML");
	CHECK(passed.recipe().picks(1).part() == 2 && passed.recipe().picks(1).has_xml()
	      && passed.recipe().picks(1).xml().name() == "Sound" && passed.recipe().picks(1).xml().xml() == "<sound v=42/>");
	// A RenderPiece with no editor pick goes straight on.
	epb::ToEngine plain = editorRender("R3");
	plain.mutable_render_piece()->mutable_recipe()->mutable_picks()->RemoveLast();
	rig.send(plain);
	CHECK(renderPassedOn("R3", &passed) && passed.recipe().picks_size() == 1);

	// Cancelled while it waits in the live queue: RenderFailed{cancelled} at once, while the queue is still held (a card
	// boot can hold it for minutes), and it never reaches the PiecesHandler. A second RenderPiece with the id of one
	// still queued is refused; after its cancel the id can be used again, and only the new one renders.
	rig.firmware.hold(true);
	rig.edit(3, "v", 44);
	rig.send(editorRender("R4"));
	rig.send(editorRender("R4"));
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s,
	                         [](const epb::FromEngine& m) { return m.error().command() == "render_piece"; }));
	CHECK(msg.error().message().find("R4") != std::string::npos);
	epb::ToEngine cancel;
	cancel.mutable_cancel_render()->set_id("R4");
	rig.send(cancel);
	CHECK(failed("R4", "cancelled"));
	CHECK(rig.next.count(epb::ToEngine::kCancelRender) == 0); // answered here, not passed on
	epb::ToEngine reused = editorRender("R4");
	reused.mutable_render_piece()->set_wav_path("/r/R4-again.wav");
	rig.send(reused);
	rig.firmware.hold(false);
	CHECK((rig.editReplies(3) == std::vector<std::string>{"1", "2", "3"}));
	CHECK(renderPassedOn("R4", &passed) && passed.wav_path() == "/r/R4-again.wav");
	rig.getSoundXml(); // the queue has run past both R4 jobs
	size_t xmlAt = 0;
	CHECK(rig.sender.waitFor(epb::FromEngine::kSoundXml, &msg, &xmlAt));
	{
		std::lock_guard<std::mutex> lock(rig.next.mutex);
		CHECK(std::count_if(rig.next.got.begin(), rig.next.got.end(), [](const epb::ToEngine& m) {
			      return m.has_render_piece() && m.render_piece().id() == "R4";
		      })
		      == 1);
	}
	// One reply each: the cancelled job ended silently.
	CHECK(rig.sender.count(epb::FromEngine::kRenderFailed,
	                       [](const epb::FromEngine& m) { return m.render_failed().id() == "R4"; })
	      == 1);

	// PlayPiece: an editor pick is refused at once; an XML pick reaches the firmware with its XML.
	epb::ToEngine withEditor = playPiece("techno-dub", 7);
	withEditor.mutable_play_piece()->mutable_recipe()->mutable_picks(0)->mutable_editor();
	rig.send(withEditor);
	CHECK(rig.sender.waitFor(epb::FromEngine::kError, &msg, &at, 10s,
	                         [](const epb::FromEngine& m) { return m.error().command() == "play_piece"; }));
	CHECK(msg.error().message().find("editor pick") != std::string::npos);
	epb::ToEngine withXml = playPiece("techno-dub", 8);
	withXml.mutable_play_piece()->mutable_recipe()->mutable_picks(0)->mutable_xml()->set_name("Mine");
	withXml.mutable_play_piece()->mutable_recipe()->mutable_picks(0)->mutable_xml()->set_xml("<sound v=7/>");
	rig.send(withXml);
	// While it plays, an editor pick is the bytes the sound left with.
	rig.send(editorRender("R5"));
	CHECK(renderPassedOn("R5", &passed));
	CHECK(passed.recipe().picks(1).xml().xml() == "<sound v=44/>" && passed.recipe().picks(1).xml().name() == "Sound");
	const std::vector<std::string> ran = rig.firmware.ran();
	CHECK(std::find(ran.begin(), ran.end(), "play techno-dub 8 picks 1 xml 1 <sound v=7/>") != ran.end());
	CHECK(std::none_of(ran.begin(), ran.end(), [](const std::string& r) { return r.rfind("play techno-dub 7", 0) == 0; }));
	rig.send(stopPiece());
	CHECK(rig.sender.waitFor(epb::FromEngine::kSetupApplied, &msg, &at));

	// CloseSound: no sound again.
	epb::ToEngine close;
	close.mutable_close_sound();
	rig.send(close);
	rig.send(editorRender("R6"));
	CHECK(failed("R6", "no sound is open"));
}

// ---- E64: the LiveEditor on its own, through the LiveThread seam.

// The live thread for a LiveEditor without a LiveHandler: queued jobs wait until the test runs them, on its own
// thread, so a job's place in the queue, a cancel that finds it still queued and the recovery copy's due time are
// tested without holding the firmware or waiting out a delay.
class FakeLiveThread final : public srv::LiveThread {
public:
	void enqueue(std::function<void()> job) override {
		std::lock_guard<std::mutex> lock(mutex_);
		jobs_.push_back(std::move(job));
	}
	bool stopping() override { return stop.load(); }
	bool booted() const override { return isBooted.load(); }
	bool piecePlaying() const override { return piece; }
	srv::MessageSender* sender() const override { return client; }
	std::optional<std::string> bringInLateFile(const std::string& cardPath) override {
		lateAsked.push_back(cardPath);
		return lateAnswer;
	}
	std::string liveCard() const override { return card; }
	void overlayHolds(const std::string& path, std::optional<cf::Stamp> stamp) override { held.emplace_back(path, stamp); }

	size_t queued() {
		std::lock_guard<std::mutex> lock(mutex_);
		return jobs_.size();
	}
	// Runs the jobs queued so far, in order. Returns how many ran.
	size_t run() {
		std::deque<std::function<void()>> now;
		{
			std::lock_guard<std::mutex> lock(mutex_);
			now.swap(jobs_);
		}
		for (std::function<void()>& job : now) {
			job();
		}
		return now.size();
	}

	std::atomic<bool> stop{false};
	std::atomic<bool> isBooted{true};
	bool piece = false;
	srv::MessageSender* client = nullptr;
	std::optional<std::string> lateAnswer = std::string(); // what bringInLateFile answers: nothing to copy
	std::vector<std::string> lateAsked;
	std::string card;
	std::vector<std::pair<std::string, std::optional<cf::Stamp>>> held; // overlayHolds' calls

private:
	std::mutex mutex_;
	std::deque<std::function<void()>> jobs_;
};

// What went out, one word or two each: "opened ok", "changed 3", "xml <sound v=1/> 3", "error edit", ...
std::string describe(const epb::FromEngine& m) {
	switch (m.kind_case()) {
	case epb::FromEngine::kSoundOpened:
		return std::string("opened ") + (m.sound_opened().ok() ? "ok" : "failed")
		       + (m.sound_opened().engine_initiated() ? " engine" : "");
	case epb::FromEngine::kSoundChanged:
		return "changed " + std::to_string(m.sound_changed().seq());
	case epb::FromEngine::kSoundXml:
		return "xml " + m.sound_xml().xml() + " " + std::to_string(m.sound_xml().seq());
	case epb::FromEngine::kError:
		return "error " + m.error().command();
	case epb::FromEngine::kRenderFailed:
		return "render failed " + m.render_failed().id() + " " + m.render_failed().error();
	case epb::FromEngine::kRollFailed:
		return "roll failed " + m.roll_failed().id() + " " + m.roll_failed().error();
	case epb::FromEngine::kSoundSaved:
		return "saved " + m.sound_saved().path() + (m.sound_saved().ok() ? "" : " " + m.sound_saved().error());
	default:
		return "other";
	}
}

struct EditorRig {
	FakeFirmware firmware;
	NextHandler next;
	RecordingSender sender;
	FakeLiveThread live;
	std::vector<std::pair<std::string, std::string>> rolls; // config.roll's calls: the Roll's id, the base XML
	std::unique_ptr<srv::LiveEditor> editor;

	EditorRig() {
		live.client = &sender;
		srv::LiveEditorConfig config;
		config.roll = [this](const epb::Roll& roll, const std::string& base, srv::MessageSender&) {
			rolls.emplace_back(roll.id(), base);
		};
		editor = std::make_unique<srv::LiveEditor>(firmware, live, next, std::move(config));
	}

	bool send(const epb::ToEngine& msg) { return editor->handle(msg, sender); }
	// What went out from `from` on.
	std::vector<std::string> sent(size_t from = 0) {
		std::vector<std::string> out;
		const std::vector<epb::FromEngine> all = sender.all();
		for (size_t i = from; i < all.size(); ++i) {
			out.push_back(describe(all[i]));
		}
		return out;
	}
	bool openSound(const std::string& path = "SYNTHS/A.XML") {
		epb::ToEngine m;
		m.mutable_open_sound()->set_path(path);
		m.mutable_open_sound()->set_name("A");
		m.mutable_open_sound()->set_source_path(path);
		return send(m);
	}
	bool edit(uint64_t seq, const std::string& name, int64_t value) {
		epb::ToEngine m;
		m.mutable_edit()->set_seq(seq);
		auto* v = m.mutable_edit()->add_settings();
		v->set_name(name);
		v->mutable_value()->set_number(value);
		return send(m);
	}
	bool getSoundXml() {
		epb::ToEngine m;
		m.mutable_get_sound_xml();
		return send(m);
	}
	bool closeSound() {
		epb::ToEngine m;
		m.mutable_close_sound();
		return send(m);
	}
	bool roll(const std::string& id, const std::string& area = {}) {
		epb::ToEngine m;
		m.mutable_roll()->set_id(id);
		m.mutable_roll()->set_template_id("pad");
		if (!area.empty()) {
			m.mutable_roll()->set_area(area);
		}
		return send(m);
	}
	bool cancelRender(const std::string& id) {
		epb::ToEngine m;
		m.mutable_cancel_render()->set_id(id);
		return send(m);
	}
	bool loadDx7Patch(uint64_t seq, const std::string& path, uint32_t index, uint32_t osc = 1) {
		epb::ToEngine m;
		m.mutable_load_dx7_patch()->set_seq(seq);
		m.mutable_load_dx7_patch()->set_osc(osc);
		m.mutable_load_dx7_patch()->set_path(path);
		m.mutable_load_dx7_patch()->set_index(index);
		return send(m);
	}
};

// LoadDx7Patch (E54): a job in the editor's queue, answered by SoundChanged with its seq in turn with Edits; the bank's
// bytes come from the live card's folder. A path outside DX7/, a missing file or another oscillator than 1 is
// ErrorReply{load_dx7_patch} and asks the firmware nothing.
void testEditorLoadDx7Patch() {
	EditorRig rig;
	char tmpl[] = "/tmp/e54-live-XXXXXX";
	CHECK(mkdtemp(tmpl) != nullptr);
	rig.live.card = tmpl;
	CHECK(mkdir((rig.live.card + "/DX7").c_str(), 0755) == 0);
	{
		std::FILE* f = std::fopen((rig.live.card + "/DX7/BANK.SYX").c_str(), "wb");
		CHECK(f != nullptr);
		if (f != nullptr) {
			std::fputs("SYX", f);
			std::fclose(f);
		}
	}
	CHECK(srv::LiveEditor::takes([] {
		epb::ToEngine m;
		m.mutable_load_dx7_patch();
		return m;
	}()));
	CHECK(rig.openSound() && rig.edit(1, "v", 2) && rig.loadDx7Patch(2, "dx7/bank.syx", 3)
	      && rig.loadDx7Patch(3, "SAMPLES/BANK.SYX", 0) && rig.loadDx7Patch(4, "DX7/NONE.SYX", 0)
	      && rig.loadDx7Patch(5, "DX7/BANK.SYX", 0, 2) && rig.edit(6, "v", 3));
	CHECK(rig.live.run() == 7);
	CHECK((rig.sent() == std::vector<std::string>{"opened ok", "changed 1", "changed 2", "error load_dx7_patch",
	                                              "error load_dx7_patch", "error load_dx7_patch", "changed 6"}));
	CHECK(rig.firmware.waitRan(4));
	CHECK((rig.firmware.ran() == std::vector<std::string>{"open SYNTHS/A.XML", "edit 1", "load_dx7 3 SYX -1",
	                                                      "edit 6"}));
	std::filesystem::remove_all(rig.live.card);
}

// What the editor takes, and what it hands back to the LiveHandler to pass on: a RenderPiece with no editor pick, a
// CancelRender of none queued, a whole roll and a wrong area roll. Its own messages wait in the queue: nothing goes out
// before their turn.
void testEditorTakesAndPassesOn() {
	EditorRig rig;
	epb::ToEngine plain = editorRender("P");
	plain.mutable_render_piece()->mutable_recipe()->mutable_picks()->RemoveLast();
	CHECK(srv::LiveEditor::takes(editorRender("E")));
	CHECK(!srv::LiveEditor::takes(plain));
	epb::ToEngine msg;
	msg.mutable_roll()->set_id("r");
	CHECK(!srv::LiveEditor::takes(msg));
	msg.mutable_cancel_render()->set_id("r");
	CHECK(!srv::LiveEditor::takes(msg));
	msg.mutable_save_sound()->set_path("SYNTHS/S.XML");
	CHECK(srv::LiveEditor::takes(msg));
	msg.mutable_note();
	CHECK(!srv::LiveEditor::takes(msg) && !rig.send(msg));

	CHECK(!rig.send(plain));
	CHECK(!rig.cancelRender("nothing-queued"));
	CHECK(!rig.roll("whole"));
	CHECK(!rig.roll("lfo", "lfo")); // no such area: the PiecesHandler says why
	CHECK(rig.live.queued() == 0 && rig.sender.size() == 0);

	CHECK(rig.openSound() && rig.edit(1, "v", 2) && rig.getSoundXml() && rig.closeSound());
	CHECK(rig.live.queued() == 4 && rig.sender.size() == 0 && rig.firmware.ran().empty());
	CHECK(rig.live.run() == 4);
	CHECK((rig.sent() == std::vector<std::string>{"opened ok", "changed 1", "xml <sound v=2/> 1"}));
	// The fake logs a job after its done() returns, so the last one can still be on its way: wait for it.
	CHECK(rig.firmware.waitRan(4));
	CHECK((rig.firmware.ran() == std::vector<std::string>{"open SYNTHS/A.XML", "edit 1", "write _ENGINE/EDITOR.XML",
	                                                      "close"}));
}

// Before the firmware runs, each job refuses when its turn comes, with the LiveHandler's words; CloseSound says
// nothing. The firmware is never asked.
void testEditorBeforeBoot() {
	EditorRig rig;
	rig.live.isBooted = false;
	rig.openSound();
	rig.edit(1, "v", 2);
	rig.getSoundXml();
	rig.send(saveSound("SYNTHS/S.XML", false));
	rig.closeSound();
	rig.live.run();
	CHECK((rig.sent()
	       == std::vector<std::string>{"error open_sound", "error edit", "error get_sound_xml", "error save_sound"}));
	for (const epb::FromEngine& m : rig.sender.all()) {
		CHECK(m.error().message() == srv::kNotRunning);
	}
	CHECK(rig.firmware.ran().empty());
}

// OpenSound by path asks the live thread for a late file first: a file it couldn't copy answers SoundOpened{ok false}
// with why, without the firmware; shutting down meanwhile answers nothing. An open from XML names no card file.
void testEditorLateFileBeforeOpen() {
	EditorRig rig;
	rig.live.lateAnswer = "the card folder's SYNTHS/A.XML couldn't be read: denied";
	rig.openSound();
	rig.live.run();
	CHECK((rig.live.lateAsked == std::vector<std::string>{"SYNTHS/A.XML"}));
	CHECK((rig.sent() == std::vector<std::string>{"opened failed"}));
	CHECK(rig.sender.all()[0].sound_opened().error() == *rig.live.lateAnswer);
	rig.live.lateAnswer.reset();
	rig.openSound();
	rig.live.run();
	CHECK(rig.sender.size() == 1 && rig.firmware.ran().empty());
	epb::ToEngine fromXml;
	fromXml.mutable_open_sound()->set_xml("<sound v=7/>");
	rig.send(fromXml);
	rig.live.run();
	CHECK(rig.live.lateAsked.size() == 2);
	CHECK((rig.sent(1) == std::vector<std::string>{"opened ok"}));
}

// The recovery copy's due time (spec-v2 §5.7), read by the live thread's wait: none until an edit changes the preset
// (a try-unsaved value never does); a copy then clears it, and so do GetSoundXml and CloseSound.
void testEditorRecoveryDue() {
	EditorRig rig;
	rig.openSound();
	rig.live.run();
	CHECK(!rig.editor->recoveryDue());
	rig.edit(1, "v", 1);                      // changes nothing
	rig.edit(2, "song.reverb.roomSize", 50); // not in the file
	rig.live.run();
	CHECK(!rig.editor->recoveryDue());
	const auto before = std::chrono::steady_clock::now();
	rig.edit(3, "v", 5);
	rig.live.run();
	CHECK(rig.editor->recoveryDue() && *rig.editor->recoveryDue() >= before + 1000ms);
	const size_t at = rig.sender.size();
	rig.editor->runRecoveryCopy();
	CHECK(!rig.editor->recoveryDue());
	CHECK((rig.sent(at) == std::vector<std::string>{"xml <sound v=5/> 3"}));
	rig.editor->runRecoveryCopy(); // nothing changed since: no copy
	CHECK(rig.sender.size() == at + 1);
	rig.edit(4, "v", 6);
	rig.live.run();
	CHECK(rig.editor->recoveryDue());
	rig.getSoundXml();
	rig.live.run();
	CHECK(!rig.editor->recoveryDue());
	rig.edit(5, "v", 7);
	rig.closeSound();
	rig.live.run();
	CHECK(!rig.editor->recoveryDue());
	rig.editor->runRecoveryCopy();
	CHECK((rig.sent(at + 1) == std::vector<std::string>{"changed 4", "xml <sound v=6/> 4", "changed 5"}));
}

// A RenderPiece with an editor pick and an area roll wait in the queue: a CancelRender, or any newer Roll, answers
// one still there at once, and its job then ends with no reply and hands nothing on.
void testEditorQueuedRenderAndRoll() {
	EditorRig rig;
	rig.openSound();
	rig.live.run();
	const size_t at = rig.sender.size();
	CHECK(rig.send(editorRender("R1")));
	CHECK(rig.send(editorRender("R1"))); // the same id while it waits
	CHECK(rig.cancelRender("R1"));
	CHECK(rig.send(editorRender("R1"))); // free again
	CHECK(rig.roll("A1", "filter"));
	CHECK(rig.roll("A2", "filter"));
	CHECK(!rig.roll("W")); // a whole roll goes on, after it has cancelled A2
	CHECK(rig.roll("A3", "filter"));
	CHECK((rig.sent(at)
	       == std::vector<std::string>{"error render_piece", "render failed R1 cancelled", "roll failed A1 cancelled",
	                                   "roll failed A2 cancelled"}));
	CHECK(rig.live.run() == 5); // R1, R1 again, A1, A2, A3
	CHECK(rig.sender.size() == at + 4);
	CHECK(rig.next.count(epb::ToEngine::kRenderPiece) == 1);
	const epb::SoundPick& pick = rig.next.got.back().render_piece().recipe().picks(1);
	CHECK(pick.has_xml() && pick.xml().name() == "A" && pick.xml().xml() == "<sound v=1/>");
	CHECK((rig.rolls == std::vector<std::pair<std::string, std::string>>{{"A3", "<sound v=1/>"}}));
	// With no sound open: the render fails here, the roll goes on with no base.
	rig.closeSound();
	rig.send(editorRender("R2"));
	rig.roll("A4", "filter");
	rig.live.run();
	CHECK((rig.sent(at + 4) == std::vector<std::string>{"render failed R2 no sound is open"}));
	CHECK(rig.rolls.size() == 2 && rig.rolls.back() == std::make_pair(std::string("A4"), std::string()));
}

// Across a Piece (spec-v2 §5.8), through the LiveHandler's hooks: keepSoundForPiece sends the edits the GUI lacks;
// while the Piece plays, GetSoundXml, renders and rolls get the kept bytes without the firmware, and Edit is refused;
// reopenKeptSound opens them again with no SoundOpened. Then CloseSound during a Piece drops them.
void testEditorAcrossAPiece() {
	EditorRig rig;
	rig.openSound();
	rig.edit(1, "v", 4);
	rig.live.run();
	std::string why;
	CHECK(rig.editor->keepSoundForPiece(&why) && why.empty());
	CHECK(!rig.editor->recoveryDue());
	CHECK((rig.sent(2) == std::vector<std::string>{"xml <sound v=4/> 1"}));
	CHECK(!rig.editor->readBeforeSetup()); // away: a Setup's load reports nothing for it
	rig.live.piece = true;
	CHECK(rig.firmware.waitRan(3)); // open, edit, the kept sound's write: the last can still be on its way
	const size_t writes = countRan(rig.firmware.ran(), "write ");
	rig.getSoundXml();
	rig.edit(2, "v", 9);
	rig.roll("A", "filter");
	rig.live.run();
	CHECK(countRan(rig.firmware.ran(), "write ") == writes);
	CHECK((rig.sent(3) == std::vector<std::string>{"xml <sound v=4/> 1", "error edit"}));
	CHECK((rig.rolls == std::vector<std::pair<std::string, std::string>>{{"A", "<sound v=4/>"}}));
	rig.live.piece = false;
	rig.editor->reopenKeptSound();
	CHECK(rig.firmware.waitRan(4) && rig.firmware.ran().back() == "open xml <sound v=4/>");
	CHECK(rig.sender.size() == 5); // no SoundOpened
	CHECK(rig.editor->readBeforeSetup().has_value());

	CHECK(rig.editor->keepSoundForPiece(&why));
	CHECK(rig.sender.size() == 5); // nothing new to send
	rig.live.piece = true;
	rig.closeSound();
	rig.getSoundXml();
	rig.live.run();
	CHECK((rig.sent(5) == std::vector<std::string>{"error get_sound_xml"}));
	const size_t ran = rig.firmware.ran().size();
	rig.live.piece = false;
	rig.editor->reopenKeptSound();
	CHECK(rig.firmware.ran().size() == ran);
}

// A save tells the live thread what the overlay holds: the saved file's stamp once its bytes are in, and the card
// refresh names the live card.
void testEditorSaveTellsTheOverlay() {
	TempCard card;
	EditorRig rig;
	rig.live.card = card.dir.string();
	rig.openSound();
	rig.live.run();
	rig.send(saveSound("SYNTHS/NEW.XML", false));
	rig.live.run();
	CHECK((rig.sent(1) == std::vector<std::string>{"saved SYNTHS/NEW.XML"}));
	CHECK(rig.live.held.size() == 1 && rig.live.held[0].first == "SYNTHS/NEW.XML");
	const core::CardFile saved = card.file("SYNTHS/NEW.XML");
	CHECK(rig.live.held[0].second && rig.live.held[0].second->size == saved.size && saved.size > 0
	      && rig.live.held[0].second->mtimeNs == saved.mtimeNs);
	CHECK(rig.next.count(epb::ToEngine::kSetCard) == 1 && rig.next.got.back().set_card().folder() == card.dir.string());
}

// A job waiting on the firmware gives up when the live thread stops, and says nothing.
void testEditorStopsWaiting() {
	EditorRig rig;
	rig.openSound();
	rig.live.run();
	rig.firmware.hold(true);
	rig.edit(1, "v", 2);
	rig.live.stop = true;
	rig.live.run();
	CHECK(rig.sender.size() == 1);
	rig.firmware.hold(false);
}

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
	testEditRepliesOnePerEditInOrder();
	testEditKitRepliesInOrderWithEdits();
	testSliceSampleRepliesInOrderWithEdits();
	testEditorMessages();
	testEditorChannel();
	testRefusedSetupIsNotKept();
	testRecoveryCopy();
	testPieceKeepsTheSound();
	testFailedReloadIsEngineInitiated();
	testSaveSound();
	testLateFiles();
	testTryInPiece();
	testChangesWithoutAnEdit();
	testEditorTakesAndPassesOn();
	testEditorBeforeBoot();
	testEditorLateFileBeforeOpen();
	testEditorRecoveryDue();
	testEditorQueuedRenderAndRoll();
	testEditorAcrossAPiece();
	testEditorSaveTellsTheOverlay();
	testEditorStopsWaiting();
	testEditorLoadDx7Patch();
	if (gFailures != 0) {
		std::fprintf(stderr, "test_live_unit: %d failure(s)\n", gFailures);
		return 1;
	}
	std::fprintf(stderr, "test_live_unit: PASS\n");
	return 0;
}
