// serve's live firmware (E12). See serve_live.h.
#include "cli/serve_live.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <thread>
#include <unistd.h>
#include <utility>

namespace deluge::engine::cli {

namespace {

// The Perform entry's lines, as `render --piece` sends them (engine/cli/piece_entry.txt); the live Piece takes the ones
// from Song view (E19).
constexpr const char* kPieceEntryText =
#include "piece_entry.inc"
    ;

// The first `lines` lines of a backtrace, for Freeze.message (stderr has all of it).
std::string firstLines(std::string_view text, int lines) {
	size_t end = 0;
	for (int i = 0; i < lines && end != std::string_view::npos; ++i) {
		end = text.find('\n', end == 0 ? 0 : end + 1);
	}
	return std::string(text.substr(0, end == std::string_view::npos ? text.size() : end));
}

} // namespace

ServeLive::ServeLive(pump::Mixer& mixer, ServeLiveOptions options) : mixer_(mixer), options_(std::move(options)) {}

ServeLive::~ServeLive() {
	stop();
}

void ServeLive::setOnFreeze(std::function<void(const server::LiveFreeze&)> onFreeze) {
	std::lock_guard<std::mutex> lock(freezeMutex_);
	onFreeze_ = std::move(onFreeze);
}

server::BootResult ServeLive::boot(const std::string& cardFolder, std::string* err) {
	if (pump_ || engine_.isBooted()) {
		*err = "the firmware has already booted in this process";
		return server::BootResult::FailedForGood;
	}
	if (!options_.testBootGate.empty()) {
		std::fprintf(stderr, "serve: live Engine: boot waits for %s (test)\n", options_.testBootGate.c_str());
		std::fflush(stderr);
		// A limit, so a test that dies before opening the gate can't leave serve waiting for ever (stopping waits for
		// the boot).
		const auto giveUp = std::chrono::steady_clock::now() + std::chrono::seconds(60);
		while (::access(options_.testBootGate.c_str(), F_OK) != 0) {
			if (std::chrono::steady_clock::now() >= giveUp) {
				*err = "the test's boot gate never opened (60 s)";
				return server::BootResult::Failed;
			}
			std::this_thread::sleep_for(std::chrono::milliseconds(20));
		}
	}
	core::Config cfg;
	cfg.cardFolder = cardFolder;
	cfg.cardCacheDir = options_.cardCacheDir;
	cfg.callbacks.onError = [](std::string_view msg) {
		std::fprintf(stderr, "serve: live Engine: %.*s\n", static_cast<int>(msg.size()), msg.data());
	};
	cfg.callbacks.onVoiceCount = [this](int32_t voices) { voices_.store(voices, std::memory_order_relaxed); };
	cfg.callbacks.onTestEvent = [this](std::string_view event) { // engine thread
		// What each Part and lane of a live Piece loaded (a few lines at its entry): the log shows an XML pick's
		// SYNTHS/_EDITOR path (E47).
		if (event.find(" gen_sound ") != std::string_view::npos || event.rfind("gen_sound ", 0) == 0) {
			std::fprintf(stderr, "serve: live Piece: %.*s\n", static_cast<int>(event.size()), event.data());
		}
		piece_.onEvent(event);
	};
	cfg.callbacks.onFreeze = [this](std::string_view code, std::string_view loaded, std::string_view backtrace) {
		// The freezing thread, just before _Exit(70). No lock: a freeze inside setOnFreeze can't happen.
		if (!onFreeze_) {
			return;
		}
		server::LiveFreeze f;
		f.code = std::string(code);
		f.loaded = std::string(loaded);
		f.message = code == "HANG" ? "the engine thread made no audio for 2 s while the output wanted it"
		                           : "the firmware froze with " + f.code;
		f.message += "\n" + firstLines(backtrace, 12);
		onFreeze_(f);
	};
	live_ = std::make_unique<pump::LiveEngine>(engine_, [cfg](core::Engine& e, std::string* bootErr) {
		if (!e.boot(cfg, bootErr)) {
			return false;
		}
		// Setup mode from the start (spec §5): every channel ignored until SetSetup binds it.
		const core::SetupResult none = e.setSetup({});
		if (!none.ok) {
			*bootErr = none.error;
			return false;
		}
		return true;
	}, [this] {
		// Each host-task turn: the live Piece moves on, and a start or leave that finished is handed on.
		if (auto outcome = piece_.poll()) {
			if (auto done = std::exchange(pieceDone_, nullptr)) {
				done(outcome->ok, outcome->error);
			}
		}
	});
	pump::PumpOptions options;
	options.fifoTargetFrames = options_.fifoTargetFrames;
	options.onHang = [] { pump::LiveEngine::reportHang(); };
	pump_ = std::make_unique<pump::Pump>(*live_, mixer_, options);
	if (!pump_->start(err)) {
		// Nothing of this attempt stays, so the next SetCard can try again: core::Engine::boot fails before the
		// firmware starts (no card image) and then boots another time. Once the firmware has started it can't.
		pump_.reset();
		live_.reset();
		return engine_.isBooted() ? server::BootResult::FailedForGood : server::BootResult::Failed;
	}
	{
		std::lock_guard<std::mutex> lock(statsMutex_);
		statsAt_ = std::chrono::steady_clock::now();
		statsWaitNs_ = pump_->waitNanoseconds();
		bootedAt_ = statsAt_;
		bootedWaitNs_ = statsWaitNs_;
	}
	running_.store(pump_.get(), std::memory_order_release);
	return server::BootResult::Ok;
}

void ServeLive::setSetup(const server::LiveSetup& setup, std::function<void(server::LiveSetupResult)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		server::LiveSetupResult results;
		results.refused = true;
		for (const server::LiveBinding& b : setup.bindings) {
			results.bindings.push_back({b.channel, false, "the live Engine isn't running"});
		}
		results.fxSong = {setup.fxSong.empty(), setup.fxSong.empty() ? "" : "the live Engine isn't running"};
		done(std::move(results));
		return;
	}
	pump->post([this, setup, done = std::move(done)] {
		std::vector<core::SetupBinding> request;
		request.reserve(setup.bindings.size());
		for (const server::LiveBinding& b : setup.bindings) {
			request.push_back({static_cast<int32_t>(b.channel), b.path, core::PresetKind::Auto});
		}
		const core::SetupResult r =
		    engine_.setSetup(request, setup.fxSong, static_cast<int32_t>(setup.editorChannel));
		server::LiveSetupResult results;
		if (!r.ok) {
			// Nothing changed: the editor listens where it did, and the LiveHandler keeps the Setup it had (#227).
			results.refused = true;
			const core::SetupState now = engine_.setupState();
			results.editorChannel = static_cast<uint32_t>(std::max<int32_t>(now.editorChannel, 0));
			results.editorAllChannels = now.editorAllChannels;
			// Refused as a whole (a channel outside 1-16 or given twice, an empty path): nothing changed. None is always
			// ok (spec §7.4); a named FX song answers the refusal, since it wasn't read.
			for (const server::LiveBinding& b : setup.bindings) {
				results.bindings.push_back({b.channel, false, r.error});
			}
			results.fxSong = {setup.fxSong.empty(), setup.fxSong.empty() ? "" : r.error};
		}
		else {
			for (const core::BindingResult& b : r.bindings) {
				results.bindings.push_back(
				    {static_cast<uint32_t>(b.channel), b.status != core::BindingStatus::Failed, b.error});
			}
			results.fxSong = {r.fxSong.status != core::FxSongStatus::Failed, r.fxSong.error};
			results.editorChannel = static_cast<uint32_t>(std::max<int32_t>(r.editorChannel, 0));
			results.editorAllChannels = r.editorAllChannels;
		}
		done(std::move(results));
	});
}

void ServeLive::audition(const std::string& path, uint8_t note, uint8_t velocity, uint32_t ms,
                         std::function<void(bool, std::string, uint32_t)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		done(false, "the live Engine isn't running", 0);
		return;
	}
	pump->post([this, path, note, velocity, ms, done = std::move(done)] {
		const core::AuditionResult r = engine_.audition(path, note, velocity, ms);
		done(r.ok, r.error, static_cast<uint32_t>(std::max<int32_t>(r.channel, 0)));
	});
}

void ServeLive::openSound(const core::OpenSoundRequest& request, std::function<void(core::SoundState)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		core::SoundState s;
		s.error = "the live Engine isn't running";
		done(std::move(s));
		return;
	}
	pump->post([this, request, done = std::move(done)] { done(engine_.openSound(request)); });
}

void ServeLive::closeSound(std::function<void(bool, std::string)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		done(false, "the live Engine isn't running");
		return;
	}
	pump->post([this, done = std::move(done)] {
		std::string error;
		const bool ok = engine_.closeSound(&error);
		done(ok, error);
	});
}

void ServeLive::edit(const core::EditRequest& request, std::function<void(core::EditResult)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		core::EditResult r;
		r.seq = request.seq;
		r.error = "the live Engine isn't running";
		done(std::move(r));
		return;
	}
	pump->post([this, request, done = std::move(done)] { done(engine_.edit(request)); });
}

void ServeLive::editKit(const core::EditKitRequest& request, std::function<void(core::KitChangeResult)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		core::KitChangeResult r;
		r.error = "the live Engine isn't running";
		done(std::move(r));
		return;
	}
	pump->post([this, request, done = std::move(done)] { done(engine_.editKit(request)); });
}

void ServeLive::loadDx7Patch(const core::Dx7LoadRequest& request, std::function<void(core::EditResult)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		core::EditResult r;
		r.error = "the live Engine isn't running";
		done(std::move(r));
		return;
	}
	pump->post([this, request, done = std::move(done)] { done(engine_.loadDx7Patch(request)); });
}

void ServeLive::sliceSample(const core::SliceRequest& request, std::function<void(core::KitChangeResult)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		core::KitChangeResult r;
		r.error = "the live Engine isn't running";
		done(std::move(r));
		return;
	}
	pump->post([this, request, done = std::move(done)] { done(engine_.sliceSample(request)); });
}

void ServeLive::soundState(std::function<void(core::SoundState)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		core::SoundState s;
		s.error = "the live Engine isn't running";
		done(std::move(s));
		return;
	}
	pump->post([this, done = std::move(done)] { done(engine_.soundState()); });
}

void ServeLive::writeSound(const std::string& overlayPath, std::function<void(bool, std::string, std::string)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		done(false, "", "the live Engine isn't running");
		return;
	}
	pump->post([this, overlayPath, done = std::move(done)] {
		std::string xml;
		std::string error;
		const bool ok = engine_.writeSound(overlayPath, &xml, &error);
		done(ok, std::move(xml), std::move(error));
	});
}

std::vector<core::CardFile> ServeLive::bootedCardFiles() {
	return engine_.bootedCardFiles(); // set once at boot, before the live thread asks
}

void ServeLive::putCardFile(const std::string& path, std::string bytes, std::function<void(bool, std::string)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		done(false, "the live Engine isn't running");
		return;
	}
	pump->post([this, path, bytes = std::move(bytes), done = std::move(done)] {
		std::string error;
		const bool ok = engine_.writeCardFile(path, bytes, &error);
		done(ok, std::move(error));
	});
}

void ServeLive::nameSound(const std::string& name, const std::string& sourcePath,
                          std::function<void(bool, std::string)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		done(false, "the live Engine isn't running");
		return;
	}
	pump->post([this, name, sourcePath, done = std::move(done)] {
		std::string error;
		const bool ok = engine_.nameSound(name, sourcePath, &error);
		done(ok, std::move(error));
	});
}

bool ServeLive::editorNote(bool on, uint8_t note, uint8_t velocity) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		return false;
	}
	// On the engine thread (it reads the editor's channel there), straight to the pump's command queue: in order with
	// other channel-0 Notes, but not with the live thread's jobs, so it can overtake an OpenSound still queued there.
	// With no sound open the Engine plays nothing.
	pump->post([this, on, note, velocity] { engine_.editorNote(on, note, velocity); });
	return true;
}

void ServeLive::playPiece(const core::PieceRequest& piece, std::function<void(bool, std::string)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		done(false, "the live Engine isn't running");
		return;
	}
	pump->post([this, piece, done = std::move(done)]() mutable {
		core::PieceRequest request = piece;
		request.entryText = kPieceEntryText;
		std::string error;
		if (!piece_.start(request, &error)) {
			done(false, error);
			return;
		}
		pieceDone_ = std::move(done); // the next turns move it on
	});
}

void ServeLive::leavePiece(std::function<void(bool, std::string)> done) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		done(false, "the live Engine isn't running");
		return;
	}
	pump->post([this, done = std::move(done)]() mutable {
		std::string error;
		if (!piece_.leave(&error)) {
			done(false, error);
			return;
		}
		pieceDone_ = std::move(done);
	});
}

bool ServeLive::midiIn(const uint8_t* bytes, size_t len) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	return pump != nullptr && pump->pushMidi(bytes, len);
}

bool ServeLive::note(const uint8_t bytes[3]) {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		return false;
	}
	const bool on = (bytes[0] & 0xF0) == 0x90;
	if (on && bytes[1] == options_.testFreezeNote) {
		std::fprintf(stderr, "serve: freezing the firmware (test)\n");
		pump->post([] { core::Engine::freeze("TEST"); });
		return true;
	}
	if (on && bytes[1] == options_.testStallNote) {
		std::fprintf(stderr, "serve: stalling the engine thread (test)\n");
		pump->post([] {
			for (;;) {
				std::this_thread::sleep_for(std::chrono::seconds(1));
			}
		});
		return true;
	}
	return pump->postMidi(bytes, 3);
}

server::LiveStats ServeLive::stats() {
	pump::Pump* pump = running_.load(std::memory_order_acquire);
	if (pump == nullptr) {
		return {};
	}
	server::LiveStats s;
	s.voices = static_cast<uint32_t>(std::max<int32_t>(voices_.load(std::memory_order_relaxed), 0));
	s.underruns = pump->underruns();
	// Busy share of wall time since the last call: the rest the engine thread slept waiting for room in the FIFO.
	std::lock_guard<std::mutex> lock(statsMutex_);
	const auto now = std::chrono::steady_clock::now();
	const uint64_t waited = pump->waitNanoseconds();
	const double wall = std::chrono::duration<double, std::nano>(now - statsAt_).count();
	if (wall > 0) {
		const double busy = 1.0 - static_cast<double>(waited - statsWaitNs_) / wall;
		s.cpuLoad = static_cast<float>(std::clamp(busy, 0.0, 1.0));
	}
	statsAt_ = now;
	statsWaitNs_ = waited;
	return s;
}

std::string ServeLive::summary() const {
	if (!pump_ || !engine_.isBooted()) {
		return "";
	}
	const double wall = std::chrono::duration<double>(std::chrono::steady_clock::now() - bootedAt_).count();
	const double waited = static_cast<double>(pump_->waitNanoseconds() - bootedWaitNs_) * 1e-9;
	char line[256];
	std::snprintf(line, sizeof line,
	              "engine_load=%.2f max_wait_ms=%.1f underruns=%llu underrun_frames=%llu realtime=%d fifo=%zu",
	              wall > 0 ? 1.0 - waited / wall : 0.0, static_cast<double>(pump_->maxWaitNanoseconds()) * 1e-6,
	              static_cast<unsigned long long>(pump_->underruns()),
	              static_cast<unsigned long long>(pump_->underrunFrames()), pump_->realtime() ? 1 : 0,
	              options_.fifoTargetFrames);
	return line;
}

void ServeLive::stop() {
	running_.store(nullptr, std::memory_order_release);
	if (pump_) {
		pump_->stop(); // out of the mix; the engine thread ends
	}
}

} // namespace deluge::engine::cli
