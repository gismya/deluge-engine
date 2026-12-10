# The platform layer and 64-bit

Part of the [implementation notes](../implementation-notes.md): `engine/platform/` (startup, the host GMA, timers and
DMA) and what the firmware's 32-bit assumptions mean on arm64.

## Startup and timers

- **`cvEngine.init()` hangs on the host:** its `delayMS(10)` busy-waits on a timer register that never ticks.
  `bootFirmware()` skips it on purpose. (E2)
- **`resetDma()` anchors the DMA base after boot,** or the boot's and the preset load's ticks count as a DMA overrun
  when the scheduler starts. (E2)

## The host GMA (`engine/platform/host_gma.cpp`)

- **`String` relies on GMA details:** `isNonAudioExternal` must return true for any allocation, 0-byte allocations
  are clamped to 4 bytes, and the 4-byte refcount header stays, or `String::set` freezes S001/S002. (E2)
- **`Stealable::steal()` can delete other nodes in the same queue** (`WaveTableBandData::steal()` deletes its
  siblings), so eviction unlinks first and restarts the scan from `getFirst()`. (E2)
- **The allocator must give the same addresses, modulo 4 GiB, on every run; the firmware depends on it.** Kits order
  their drums by the drum pointer's low 32 bits, and `session.cpp`'s hash tables key on addresses. With `malloc`
  addresses two drums sometimes swapped, and about 1 Piece render in 25 differed from then on (ASan's allocator hid
  it). Keep any GMA change deterministic. (E22)
- **ASan on GMA blocks is weaker than on its own allocations:** an overflow or use-after-free is caught only until the
  block is reused (FIFO, no quarantine), and reports carry no allocation or free stacks. (E22)
- **A freed big block's `madvise` range must start after its class word.** When it began at the block, a reclaimed
  page read the word as 0, a valid class, and a double free passed. (E32, E33)

## The `long` and LP64 audit (spec §3.3, at firmware `e50ff0ea5`)

- **The firmware is LP64-clean at that commit** (every `long`, literal, `sizeof` and pointer-keyed container in the
  compiled TUs checked); re-run the audit if the pin moves far. The only pointer truncation is the low-32-bit keys
  above, safe only while the arena rules out collisions. (E2)
- **Known minor issues, no seam needed:** `pad_leds.cpp`'s `unsigned long greyoutChangeStartTime` against the
  `uint32_t` sample timer snaps a greyout to done if the timer wraps mid-fade (~27 h); dormant `D_PRINTLN`s pass 32-bit
  values to `%lu` (`browser.cpp`, `storage_manager.cpp`) and need a cast if `ENABLE_TEXT_OUTPUT` is turned on. (E2)
