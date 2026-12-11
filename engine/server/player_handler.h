// `serve`'s Render player and audio output (E16, spec §3.8, §6.5, §7.4, §7.5): Play, Seek, Stop, Audition of a .wav,
// the audio half of SetDevices, and Position and Devices back.
//
// - Play{wav_path, position_s} decodes the file into memory on the player's thread (the protocol thread keeps sending
//   Heartbeat meanwhile), then cues it: what played before plays on until then, and the switch happens between two
//   audio blocks, so A to B leaves no gap. The last few decoded files stay cached (checked against the file's size,
//   mtime and inode), so switching back and forth decodes nothing. Seek moves the playhead; Stop silences it.
// - Position{wav_path, time_s} about 10 times a second while a Render plays, once when it is cued or seeks, and a
//   last one at its end. An ended Render stays cued until Stop: a Seek plays it again.
// - A playing file that disappears (the GUI owns the files and may delete them, spec §6.5) stops the player with
//   ErrorReply{command: "play"}. The Engine never lists, keeps or deletes Renders.
// - Audition of a path ending in .wav plays that file from the card folder on a second player, for `ms` (0: to its
//   end; lane samples are one-shots), with a short fade at the cut. A newer .wav audition replaces it. It doesn't touch
//   the Render player, and it has its own one-file cache, so it never pushes A or B out. Preset auditions are the
//   LiveHandler's (E12), in front of this one. Its start_frame and end_frame (E58, spec-v2 §13.6: hearing a slice) pick
//   a range in the file's own frames, which `ms` still caps; a range outside the file is ErrorReply{audition}.
// - SetDevices.audio_output picks the output (empty: the system default) through the OutputSwitch; `--audio null`
//   pins the null backend. The outputs go into Devices through the DevicesReporter, which this handler starts when the
//   client connects (the LiveHandler has put the MIDI inputs in by then).
// - While a Play decodes a file, the player's thread sends no Position and doesn't check that the playing file is
//   still there (a 20-minute Render takes a few seconds to read); what plays keeps playing meanwhile.
//
// Commands this handler doesn't take go to `next` (the PiecesHandler), which also gives the capabilities.
#pragma once

#include "pump/audio_output.h"
#include "pump/mixer.h"
#include "pump/output_switch.h"
#include "pump/player.h"
#include "server/devices.h"
#include "server/handler.h"

#include <chrono>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <semaphore>
#include <string>
#include <thread>
#include <vector>

namespace deluge::engine::server {

struct PlayerConfig {
	// The card folder an Audition's path is relative to (the PiecesHandler's current card).
	std::function<std::string()> cardFolder;
	// Spec §6.5: about 10 times a second. Counted in frames the player has played (the audio clock), not on a timer.
	std::chrono::milliseconds positionInterval{100};
	uint32_t auditionFadeFrames = 441;               // 10 ms at the cut of an audition
	size_t cacheEntries = 3;                         // decoded Renders kept: A, B and one more (auditions: their own one)
	// The output list and its watch (production: pump::listOutputs and pump::watchOutputs).
	std::function<std::vector<pump::OutputDevice>()> listOutputs;
	std::function<std::unique_ptr<pump::OutputWatch>(std::function<void(const std::vector<pump::OutputDevice>&)>)>
	    watchOutputs;
	// Devices{audio_outputs, midi_inputs}: shared with the LiveHandler. Null: one of its own.
	std::shared_ptr<DevicesReporter> devices;
};

class PlayerHandler : public RequestHandler {
public:
	// Adds its two players to `mixer`; removes them in the destructor. `outputs` plays the mixer and outlives this.
	PlayerHandler(pump::Mixer& mixer, pump::OutputSwitch& outputs, PlayerConfig config, RequestHandler& next);
	~PlayerHandler() override;

	// Whether this handler takes `msg` (else it goes to `next`).
	static bool takes(const proto::ToEngine& msg);

	std::vector<std::string> capabilities() const override { return next_.capabilities(); }
	HeartbeatStats heartbeatStats() const override { return next_.heartbeatStats(); }
	void onConnect(MessageSender& sender) override;
	void handle(const proto::ToEngine& msg, MessageSender& sender) override;
	// Stops the player's thread and the output watch, then `next`'s onShutdown.
	void onShutdown() override;

private:
	struct Job {
		std::string path;     // the file to decode (an audition's, resolved against the card folder)
		std::string reported; // the path as the client gave it: Position's wav_path
		double position = 0.0;
		uint64_t frames = pump::PlayerSource::kToEnd;
		uint64_t generation = 0;
		uint64_t startFrame = 0; // an audition's range, in the file's own frames (E58); endFrame 0: the file's end
		uint64_t endFrame = 0;
	};
	struct CacheEntry {
		std::string path;
		uint64_t size = 0;
		int64_t mtimeNs = 0;
		uint64_t inode = 0;
		std::shared_ptr<const pump::Track> track;
	};

	void play(const proto::Play& msg, MessageSender& sender);
	void seek(const proto::Seek& msg, MessageSender& sender);
	void stop();
	void audition(const proto::Audition& msg, MessageSender& sender);
	void setDevices(const proto::SetDevices& msg, MessageSender& sender);

	void run();
	// Decodes `job.path` or takes it from `cache` (at most `entries` kept). Called without mutex_ held.
	std::shared_ptr<const pump::Track> load(const Job& job, std::vector<CacheEntry>& cache, size_t entries,
	                                        std::string* err);
	// An audition's range (E58) in `track`'s frames: where it starts and how many frames it plays (`frames` comes in
	// as the job's cap). False with why when the range is outside the file.
	static bool auditionRange(const Job& job, const pump::Track& track, uint64_t* from, uint64_t* frames,
	                          std::string* err);
	// The playing Render's file is gone (the GUI deleted it): stop, say so, and drop it from the cache. Holds mutex_.
	void playingFileGoneLocked(const std::shared_ptr<const pump::Track>& track);
	// The file the playing Render was decoded from. Holds mutex_.
	std::string playingFileLocked(const std::shared_ptr<const pump::Track>& track);
	// Sends Position when the frame has moved, and checks the file is still there. Holds mutex_.
	void tickLocked();
	void sendLocked(const proto::FromEngine& msg);
	void outputsChanged(const std::vector<pump::OutputDevice>& list);

	pump::Mixer& mixer_;
	pump::OutputSwitch& outputs_;
	PlayerConfig config_;
	RequestHandler& next_;
	pump::PlayerSource renders_;
	pump::PlayerSource auditions_;

	std::mutex mutex_;
	// Wakes the player's thread: a command that gives it work (Play, Seek, Audition, shutdown) or a tick from the audio
	// thread (PlayerSource::setTick). Stop doesn't: it stops the player itself, and the thread has nothing to do.
	// No timer: a low-priority thread's timed wait woke 100-250 ms late under load.
	std::counting_semaphore<> wake_{0};
	MessageSender* sender_ = nullptr;
	bool stopping_ = false;
	std::optional<Job> playJob_;
	std::optional<Job> auditionJob_;
	uint64_t generation_ = 0;
	std::string playing_; // the client's path of the cued Render; empty: none
	uint64_t lastSent_ = 0; // the frame of the last Position sent
	std::mutex cacheMutex_;
	std::vector<CacheEntry> cache_;         // Renders, most recent last
	std::vector<CacheEntry> auditionCache_; // the last auditioned sample
	std::atomic<bool> cancelDecode_{false}; // shutdown: a decode in progress gives up
	std::shared_ptr<DevicesReporter> devices_;
	std::unique_ptr<pump::OutputWatch> watch_;
	std::thread thread_;
};

} // namespace deluge::engine::server
