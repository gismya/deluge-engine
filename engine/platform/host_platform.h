// Host platform layer API (spec §3.4, §3.5): virtual clock, simulated SSI DMA, allocator budget/eviction,
// freeze handling, and headless firmware scheduler startup.
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

namespace deluge::hid {
class Display;
}

namespace deluge::engine::platform {

// ---- Virtual clock (spec §3.5)
// getTimerValue() advances the virtual clock by ticksPerRead (default 33 = ~1 us at 33.33 MHz) per read.
// Never change the default 33 without rerendering the goldens.
constexpr uint32_t kDefaultTicksPerRead = 33;

void resetClock();
void setTicksPerRead(uint32_t ticks);
uint32_t ticksPerRead();
uint64_t virtualTicks();
double virtualSeconds();

// Pacing (--pace F): holds virtual time to F * wall time; 0 (default) runs free.
void setPace(double pace);
double pace();

// Testability seam for pacing: override wall clock (nanoseconds) and sleep (nanoseconds).
// Passing nullptr restores std::chrono::steady_clock / std::this_thread::sleep_for.
using WallClockNsFn = uint64_t (*)();
using SleepNsFn = void (*)(uint64_t ns);
void setPaceHooks(WallClockNsFn clockFn, SleepNsFn sleepFn);

// ---- Simulated SSI DMA following the virtual clock (44.1 kHz)
using AudioSinkFn = void (*)(const int32_t* frame);

void resetDma();
void setDmaFollowsClock(bool enable);
bool dmaFollowsClock();
void setAudioSink(AudioSinkFn sink);
uint64_t dmaFrames();
uint64_t dmaOverruns();

// ---- DIN MIDI input stand-in (spec §3.7)
// Feeds raw MIDI bytes to uartGetCharWithTiming(TIMING_CAPTURE_ITEM_MIDI) so the firmware's own MIDI parser handles
// them. Single-threaded (engine thread).
bool injectDinMidi(const uint8_t* bytes, size_t len);
size_t pendingDinMidiBytes();
void clearDinMidi();

// DIN over UDP (spec §3.7, `--din-udp LISTEN:SEND`): raw MIDI bytes in UDP datagrams on 127.0.0.1, both ways, framed
// as delugemu's MIDI bridge frames them, for the firmware's deluge_probe.py --udp LISTEN:SEND. The probe binds LISTEN
// and sends to SEND, so the Engine binds SEND and sends to LISTEN. Incoming datagrams join the DIN ring above; what
// the firmware sends on DIN leaves in a datagram per flush. Engine thread.
bool openDinUdp(int probeListenPort, int probeSendPort, std::string* errorOut = nullptr);
void closeDinUdp();
bool dinUdpOpen();
uint64_t dinUdpBytesIn();
uint64_t dinUdpBytesOut();

// ---- Allocator: stealable byte budget and LRU eviction (spec §3.5)
constexpr size_t kDefaultStealableBudgetBytes = 1024ull * 1024 * 1024; // 1 GiB

void setStealableBudget(size_t bytes);
size_t stealableBudget();
size_t stealableBytesUsed();
uint64_t stealableEvictions();
// Every byte and block the allocator has handed out (stealable or not) and not taken back: a leak check's measure.
size_t gmaLiveBytes();
size_t gmaLiveBlocks();
// Bytes of the allocator's arena handed out so far, free or not (its high-water mark).
size_t gmaArenaBytes();
// Test only: a freed block of 1 MiB or more gets zero pages at once over the range it gives back, as if the kernel
// had reclaimed its MADV_FREE pages (which then read as zeros), instead of the madvise.
void setGmaZeroReleasedPagesForTest(bool on);

// ---- Freezes (spec §3.5)
// FREEZE_WITH_ERROR and display->freezeWithError report code, what was loaded, and a backtrace, then _Exit(70).
constexpr int kFreezeExitCode = 70;
using FreezeCallbackFn = void (*)(const char* code, const char* loaded, const char* backtrace);

// Engine thread. handleFreeze may read it from another thread (the pump's watchdog): it reads a published snapshot.
void setFreezeLoadedContext(const char* loaded);
const char* freezeLoadedContext();
void setFreezeCallback(FreezeCallbackFn cb);
[[noreturn]] void handleFreeze(const char* code);
deluge::hid::Display* createHostDisplay();

// ---- Startup & engine thread setup (spec §3.3, §3.4)
// Sets FPCR.FZ (flush denormals to zero) on the calling thread.
void enableFlushToZero();

// Runs the host init list (matching deluge_main's engine half, without PIC/OLED-DMA/USB/startup song),
// installs HostDisplay, sets FPCR.FZ, and calls registerTasks().
void bootFirmware();

// Runs the firmware's task scheduler: durationSeconds == 0 runs forever (startTaskManager());
// durationSeconds > 0 runs for that much virtual time and returns.
void runScheduler(double durationSeconds = 0.0);

} // namespace deluge::engine::platform
