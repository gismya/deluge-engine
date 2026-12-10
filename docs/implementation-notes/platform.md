# The platform layer and 64-bit

Part of the [implementation notes](../implementation-notes.md): `engine/platform/` (startup, the host GMA, timers and
DMA) and what the firmware's 32-bit assumptions mean on arm64.

## Startup and timers

- **`cvEngine.init()` hangs on the host.** `deluge_main()` calls it (`processing/engines/cv_engine.cpp:63`), and it
  calls `delayMS(10)`, a busy-wait on `*TCNT[TIMER_SYSTEM_SLOW]` in host register RAM that never ticks.
  `bootFirmware()` (`engine/platform/host_startup.cpp`) skips it on purpose. (E2)
- **DMA base sync after boot.** `resetDma()` anchors `gDmaBaseTicks = host_virtual_ticks`, so
  `host_audio_tx_read_frame` starts at slot 0 (matching `AudioEngine::init()`'s `i2sTXBufferPos`) and the boot and
  preset-load ticks don't count as a DMA overrun when the scheduler starts. (E2)

## The host GMA (`engine/platform/host_gma.cpp`)

- **The `String` contract (seam F3, `DELUGE_HOST`).** `String::set(String const*)` (`d_string.cpp:143-149`) checks
  `GeneralMemoryAllocator::isNonAudioExternal(sm)` (S001) and `getAllocatedSize(sm) != 0` (S002, where `sm = alloc + 4`
  so `headerOf(sm)` reads the 4-byte refcount). `host_gma.cpp` returns `address != nullptr` for `isNonAudioExternal`,
  clamps 0-byte allocations to 4 bytes, and keeps the 4-byte header layout. `tests/platform/test_platform.cpp` covers
  live `String` copying and an S002 freeze exiting 70. (E2)
- **Eviction can destroy other queued nodes.** `Stealable::steal()` may delete siblings in the same list
  (`WaveTableBandData::steal()` deletes its `WaveTable` and every sibling `WaveTableBandData`). The eviction loop
  unlinks the node first, runs `steal()` + `~Stealable()` + `dealloc()`, and restarts the scan from `getFirst()`,
  marking skipped (`!mayBeStolen`) nodes with a per-pass traversal ID. `gEvicting` stops re-entrant eviction without
  failing a plain `malloc` inside `steal()`. (E2)
- **The allocator gives the same addresses, modulo 4 GiB, on every run, and the firmware depends on it.**
  `Kit::drumsWithRenderingActive` (`model/instrument/kit.h`) is an ordered array keyed by the drum pointer's low 32 bits
  as a signed `int32_t` (`SoundDrum::setSkippingRendering()`), and `Kit::renderGlobalEffectableForClip()` renders the
  drums in key order; `session.cpp`'s pointer hash tables key on addresses the same way. With `malloc` addresses (ASLR,
  malloc magazines) two drums sometimes swapped places, one voice started one audio routine later, and every frame
  after it differed (about 1 Piece render in 25 under load in release; ASan's allocator hid it). So `host_gma.cpp`
  reserves one 4 GiB arena aligned to 4 GiB, carves blocks in size classes (16-byte steps to 1 KiB, then four a power
  of two) from its start, and reuses a class's freed blocks first in, first out: the same calls give the same low 32
  bits, and no two live blocks share them. Firmware objects made with plain `new` still get `malloc` addresses (the
  host drops `operators.cpp`); none is known to be a key. Keep any new GMA change deterministic. (E22)
- **ASan on GMA blocks is weaker than on its own allocations.** The arena poisons each block's prefix and a 16-byte
  tail redzone, and the whole block once freed, so an overflow or a use-after-free is reported
  (`test_platform --gma-overflow`, `--gma-use-after-free`), but only until the block is handed out again: FIFO reuse
  has no quarantine. ASan's reports carry no allocation or free stacks for GMA blocks. (E22)
- **A double free aborts in release too.** `arenaFree()` writes a sentinel (`kFreedClass`) into the block's class word
  before it poisons the block, so a second free fails the class check (`test_platform --gma-double-free`). (E22, E32)
- **A big block gives its pages back from the page after its class word.** `arenaFree()` `madvise(MADV_FREE)`s a freed
  block of 1 MiB or more. When the range began at the block, the class word's page went too; once the kernel reclaimed
  it, the word read 0, a valid class, and a second free passed. The range starts at `block + kPrefix` rounded up to a
  page. `test_platform --gma-double-free-big` makes the reclaim certain with `plat::setGmaZeroReleasedPagesForTest()`,
  since MADV_FREE reclaims only under memory pressure. (E33)
- **Memory over many preset loads.** `host_gma.cpp` counts every live GMA byte and block (`gmaLiveBytes()`,
  `Engine::allocatorLiveBytes()`). `test_engine --load-many CARD CACHE 200` ends each pass on a zero-sample synth and
  requires stealable bytes at 0, live bytes no higher than after pass 1, and `arena_last <= arena_p1` (freed blocks go
  back only to their size class, so a regression there grows the arena while live bytes stay flat). On the CC0 card:
  29 presets, 7 passes, live bytes the same at every checkpoint, arena 2.3 MB. (E5, E32)

## The `long` and LP64 audit (spec §3.3, at firmware `e50ff0ea5`)

A one-off scan of all 502 compiled firmware TUs (`src/deluge`, `src/OSLikeStuff`, `src/fatfs`, `src/lib`, `src/NE10`;
not the drivers, `timers_interrupts.c`, `fault_handler/`, `general_memory_allocator.cpp`, `memory_region.cpp`) for
`long`, `L`/`UL` literals, `strtol`/`to_ulong`, `sizeof`, pointer-keyed containers, and compiler diagnostics. Re-run it
if the pin moves far. (E2)

- **Compiler check:** 0 warnings with `-Wformat -Wformat-security -Wsizeof-pointer-memaccess -Wsizeof-pointer-div
  -Wint-to-pointer-cast -Wpointer-to-int-cast`.
- **252 `long` hits (not `long long`, `long double`, comments), all safe:**
  - 216 `static_cast<long>` / `static_cast<unsigned long>` for `%ld`/`%lu` in `TEST_EVENT` / `event()` / `snprintf()`.
  - 15 `long` formatting helpers and counters in `generative/firmware/` (`adapter_timing.{h,cpp}`, `compose_job.cpp`,
    `output_sink.cpp`, `transitions.cpp`) and `io/midi/test_port.cpp:1016-1017`.
  - 9 in `src/lib/printf.c`: it adapts via `sizeof(ptrdiff_t/size_t/uintptr_t)` and a 32-byte
    `PRINTF_NTOA_BUFFER_SIZE`.
  - 4 in `src/fatfs/ff.{h,c}`: `ff.h:61` (`typedef unsigned long DWORD`) is inactive under C99/C++23 (line 52 defines
    `uint32_t DWORD`); `ff.c:7018-7030` matches `va_arg(..., long)` for `%l`.
  - 5 in `util/functions.cpp:1647-1658` (`ConvertFromIeeeExtended`, the AIFF sample rate): `UnsignedToFloat(u)` maps
    `[0, 2^32 - 1]` the same on LP64 and ILP32.
  - 1 in `storage/flash_storage.cpp:1119` (`defaultDisabledPresetScales.to_ulong()`): masks the bottom 16 bits (the
    bitsets in `iterance.cpp:59`, `song.cpp:1438`, `voice.cpp:806` are all under 32 bits).
  - 2 in `playback/playback_handler.h:126,129` (`timeVeryFirstInputTick`, `targetedTimePerInputTick`): the subtraction
    at `playback_handler.cpp:1901` truncates to `uint32_t`, and the shifts at `:1915` are bounded by `uint32_t
    expectedTimeSinceVeryFirst < 2^31`.
  - 12 `L`/`UL` literals (`pack.c:231,256`, `song.cpp:3337`, `playback_handler.cpp:1911`, `functions.cpp:1647`,
    `sound_editor.{h,cpp}`, `patch_cables.cpp:157`, `adapter_timing.cpp`, `capture_files.cpp`, `ff.h:46`): all fit in
    32 bits.
  - 2 `iodefine` headers (`rspi_iodefine.h:54`, `ssif_iodefine.h:43,58,64,79`): `unsigned long` union members in
    host-RAM register structs, unused.
- **Pointer-size checks:** `MODEL_STACK_MAX_SIZE` scales with `sizeof(ModelStackWithAutoParam)`; `AlignedBuf`
  (`dsp/dx/aligned_buf.h:26,29`) and `DxEngine` (`dsp/dx/engine.cpp:43`) use 64-bit `size_t` alignment masks.
  `Kit::drumsWithRenderingActive` (`kit.h:155`) and `session.cpp`'s pointer hash tables (`session.cpp:94,301,
  1663-1664`) key on the low 32 bits of pointers (the full `Drum*` is stored in the element, seam S1): safe unless two
  live allocations collide modulo 4 GiB, which the arena above rules out.
- **Minor, no seam needed:**
  - `hid/led/pad_leds.cpp:82`: `unsigned long greyoutChangeStartTime` is compared with the `uint32_t`
    `AudioEngine::audioSampleTimer` at `:1000`. If the timer wraps (after ~27 h) mid-fade, the 64-bit subtraction
    underflows and snaps the LED greyout to done. Cosmetic; the fix is `uint32_t`.
  - `gui/ui/browser/browser.cpp:111`, `browser.h:197`, `storage/storage_manager.cpp:331,441`: dormant `D_PRINTLN`
    calls pass a 32-bit `sclust` to `%lu`. Compiled out while `ENABLE_TEXT_OUTPUT` is 0; they need a
    `static_cast<unsigned long>` or `%u` if it is ever turned on.
