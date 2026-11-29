// Single-threaded, deterministic Engine API (E4, spec §3.7 & §3.9).
//
// Pure C++ header: includes neither firmware headers nor protobuf headers, so front ends that link protobuf/RTTI
// (e.g. `deluge-engine`) can call Engine without inheriting the firmware target's `-fno-rtti`, `-ffast-math`, or
// `host_prefix.h` macros.
#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <initializer_list>
#include <memory>
#include <string>
#include <string_view>

namespace deluge::engine::core {

constexpr uint32_t kSampleRate = 44100;
constexpr uint32_t kChannels = 2;

enum class PresetKind {
	Auto, // inferred from path ("KITS/..." case-insensitively -> Kit, else Synth)
	Synth,
	Kit,
};

struct Callbacks {
	// Called on firmware freeze right before _Exit(70).
	std::function<void(std::string_view code, std::string_view loaded, std::string_view backtrace)> onFreeze;
	// Called on recoverable Engine errors (preset load failure, test-port parse/queue error, etc.).
	std::function<void(std::string_view message)> onError;
	// Called when the firmware emits a TestPort event line (trailing newline stripped).
	std::function<void(std::string_view event)> onTestEvent;
	// Called during render() whenever the active voice count changes.
	std::function<void(int32_t voices)> onVoiceCount;
};

struct Config {
	std::string cardFolder;    // Card folder to build/refresh into a cached FAT32 image (if non-empty)
	std::string cardImagePath; // Pre-built FAT32 card image (used if cardFolder is empty; else DELUGE_SD_IMAGE)
	std::string cardCacheDir;  // Optional cache directory override for buildOrRefreshCardImage()
	double pace = 0.0;         // Virtual clock pace (0 = offline free-running, 1 = real time)
	size_t stealableBudgetBytes = 0; // 0 = platform default (1 GiB)
	bool cardReadModel = true;       // true = 300 us + 40 us/sector (spec §3.6); false = instant
	// Virtual clock ticks per timer read (0 = platform default, 33 = ~1 us). A bigger step moves more virtual time
	// between audio routine calls, so the firmware renders bigger windows (up to 128 samples): the Parity
	// render-window check (spec §9.1) renders at two sizes.
	uint32_t ticksPerRead = 0;
	Callbacks callbacks;
	std::function<void(uint32_t done, uint32_t total)> onCardProgress;
};

// The audio routine's renders since boot (the firmware's TestPort::renderTiming): how many, and how many samples.
struct RenderWindows {
	uint64_t renders = 0;
	uint64_t samples = 0;
};

struct PresetLoadResult {
	bool ok = false;
	std::string error;
	PresetKind kind = PresetKind::Synth;
	std::string path;
	int32_t drumCount = 0; // for Kits: number of drums in the loaded Kit
};

enum class TestLineStatus {
	Queued,
	QueueFull,
	ParseError,
	BadKey,
	NotBooted,
};

class Engine {
public:
	Engine();
	~Engine();

	Engine(const Engine&) = delete;
	Engine& operator=(const Engine&) = delete;

	// Builds/refreshes the card image on a dedicated thread (if cardFolder is set), opens it read-only,
	// boots the firmware headless, configures MIDI follow for single-preset routing, and attaches the
	// TestPort event sink and freeze callback.
	// Only one booted Engine may exist per process (the firmware is all globals).
	bool boot(const Config& config, std::string* errorOut = nullptr);
	bool isBooted() const;

	// Loads a Synth or Kit preset from the card image, swapping cleanly if another preset is already loaded.
	// On failure, invokes callbacks.onError and leaves any previously loaded preset intact.
	PresetLoadResult loadPreset(std::string_view cardPath, PresetKind kind = PresetKind::Auto);

	// Feeds raw MIDI bytes into the DIN UART stand-in so the firmware's own MIDI parser handles them (spec §3.7).
	// When midiFollowAnyChannel() is true (default for single-preset mode), channel voice status bytes are routed
	// to the MIDI follow channel so any MIDI channel 1..16 plays the loaded preset (spec §5).
	bool midi(const uint8_t* bytes, size_t len);
	bool midi(std::initializer_list<uint8_t> bytes);

	void setMidiFollowAnyChannel(bool enable);
	bool midiFollowAnyChannel() const;

	// Injects one text line directly into TestPort::injectReceived() immediately (spec §3.7).
	TestLineStatus testLine(std::string_view line);

	// Schedules a test-port line to be injected deterministically during render() once virtualSeconds() >= atVirtualSeconds.
	void scheduleTestLine(double atVirtualSeconds, std::string line);
	void clearScheduledTestLines();

	// Advances the firmware scheduler until `frames` stereo int32 frames (2 * frames int32_t samples) have been
	// produced into `interleavedOut` (or discarded when `interleavedOut == nullptr`).
	size_t render(int32_t* interleavedOut, size_t frames);

	void setCallbacks(Callbacks callbacks);

	// ---- Real time (E8, spec §3.8). The pump (engine/pump) drives these from the engine thread.

	// Every frame the simulated DMA plays goes to `sink` as it plays, wherever the firmware is: inside render(), or
	// inside a preset load that yields to the scheduler. A sink that blocks holds the virtual clock (it advances
	// only as the firmware reads it), which is how the pump paces the firmware on the audio backend. With a sink,
	// render() keeps no frames past its target for the next call. Empty: frames only go to render()'s buffer.
	void setFrameSink(std::function<void(const int32_t* frame)> sink);

	// Registers `task` with the firmware's scheduler as a repeating host task (the pump's command queue). The
	// scheduler never starts it while sdRoutineLock is set or while a card read is in progress, and it is never
	// re-entered: while it runs (a preset load yields to the scheduler) its turns are skipped. Registered on the
	// first call only (an offline render never has it, so its scheduling stays as it was); later calls replace the
	// function. Engine thread.
	void setHostTask(std::function<void()> task);

	// Reports a freeze with `code` (as FREEZE_WITH_ERROR does: code, what was loaded, a backtrace of the calling
	// thread, then the onFreeze callback) and exits the process with status 70. Any thread: the pump's watchdog
	// calls it with "HANG" while the engine thread is stuck.
	[[noreturn]] static void freeze(std::string_view code);

	// Inspection & metrics
	double virtualSeconds() const;
	uint64_t totalFramesRendered() const;
	uint64_t dmaOverruns() const;
	int32_t voiceCount() const;
	int32_t peakVoiceCount() const;
	void resetPeakVoiceCount();
	size_t stealableBytesUsed() const;
	size_t allocatorLiveBytes() const;  // every live GeneralMemoryAllocator byte, stealable or not
	size_t allocatorLiveBlocks() const;
	size_t clusterLoadQueueDepth() const; // sample Clusters queued for loading from the card, not yet loaded
	RenderWindows renderWindows() const;  // the audio routine's renders since boot (spec §9.1, the render window)
	// The firmware's AudioEngine::audioSampleTimer: samples rendered since boot. A free-running global LFO's phase at a
	// new Sound's first note follows it (Sound::stopSkippingRendering), so Parity starts the Engine's play lines at
	// the Reference's value (render --start-sample).
	uint32_t audioSampleTimer() const;
	std::string loadedPresetPath() const;
	std::string cardImagePath() const;

private:
	struct Impl;
	std::unique_ptr<Impl> impl_;
};

} // namespace deluge::engine::core
