# Build and toolchain

Part of the [implementation notes](../implementation-notes.md): the CMake build, the compiler, the firmware compiled
on the host, and building against a firmware other than the pin.

## Toolchain

- **The firmware needs Apple clang 21 or newer.** `enum_to_string_map.hpp` static_asserts on `std::size()` of a
  reference parameter, which needs P2280; Apple clang 17 (Xcode 16.x) fails deep in `gui/ui/ui.cpp`. `CMakeLists.txt`
  probes the construct at configure time and names the minimum. (E1, T1)
- **CMake regex alternation takes the first match, not the longest.** `\.(c|cpp)` matched `foo.c` in `foo.cpp`: put
  the longer alternative first. (E1)
- **Editing a header while ninja builds leaves a mixed build.** Objects with the old layout crashed `render --piece`
  freeing a vector; rebuild after any header edit made during a build. (E17)

## The firmware compiled on the host

- **The firmware's own `cpu_specific.h` and `iodefine` headers must never be read.** `engine/platform/host_prefix.h`
  is force-included and pulls in the generated `cpu_specific.h` first, so the firmware's copy is a guarded no-op;
  ninja's dependency log still lists it for ~420 TUs, which is fine. `-Werror=macro-redefined` and `tools/check.py`'s
  include check fail if one is read. (E1)
- **The firmware's global destructors must not run.** At exit `FileReader::~FileReader` frees a pointer that is
  `CACHE_LINE_SIZE` past its block and malloc aborts. Every front end ends with `std::fflush(nullptr);
  std::_Exit(status);` (`engine/cli/main.cpp`). (E1, E4)
- **`memory/operators.cpp` is excluded on the host,** so plain `new`/`delete` use the system (or ASan) allocator.
  Its GMA-backed `operator new` broke libc++'s `std::stable_sort` and Homebrew's `libprotobuf.dylib` (an ASan
  `bad-free` before `main()`). Firmware code that allocates through `GeneralMemoryAllocator` (placement `new`) must
  free through it too, never with plain `delete` (seam F7 fixed the two known sites). (E4)
- **The firmware's `printf.h` turns `printf` and `snprintf` into macros** in any TU that includes `io/debug/log.h`
  (most firmware headers do), so `std::snprintf` fails to compile. Call unqualified `snprintf` or `std::fprintf(stdout,
  …)`, or keep host helpers in their own TU. Its `%d` of `INT_MIN` is a signed overflow UBSan stops on: format numbers
  with `std::to_string` (as `fx_song.cpp` does). (E2, E36, E40)

## Sanitizers

- **UBSan exemptions are per file and per check** (`engine/platform/ubsan_ignorelist.txt`); every other check stays
  on everywhere with `-fno-sanitize-recover`. Each entry is a place where the firmware relies on what both the
  Deluge's Cortex-A9 and arm64 do; add a new one with its reason here and in the ignorelist. (E1)
  - `freeverb.cpp`, `float-cast-overflow`: `Freeverb::update` converts `INT32_MAX`-scaled floats to `int32`; both CPUs
    saturate. It fires at reverb width 0 (the menu's minimum, `reverb/width.h`): `wet2 = 1.0f * (float)INT32_MAX`
    is 2^31. F11 doesn't change that, so the entry stays until the firmware clamps `wet2`.
  - `fatfs/ff.c`, `alignment`: `ld_word` and siblings load `WORD`/`DWORD` at any byte offset.
  - `auto_param.cpp`, `alignment`: compares an XML value's first two chars with "0x" through a `uint16_t*`.
  - `sample_low_level_reader.cpp`, `alignment` and `pointer-overflow`: `readSamplesNative` loads 16/24-bit PCM
    through `*(int32_t*)`; `bufferZeroForInterpolation` uses a null `currentPlayPos` as a counter, never dereferenced.
  - `wave_table.cpp`, `alignment`: `WaveTable::setup` misaligns its source on purpose and loads 16/24-bit samples
    through `*(int32_t*)` while it reads a wavetable file's cycles. (E54)
  - `NE10_fft_int32.neonintrinsic.c`, `shift-base`: the int32 FFT that makes a wavetable's bands left-shifts negative
    samples to scale them; both compilers emit a plain shift. (E54)
  - `Sample::determinePitch` alone (a `fun:` entry, by its mangled name: a signature change at a pin move drops the
    exemption and the asan step fails again), `pointer-overflow`: the browser's pitch detection, run by a sample's
    assignment, reads a cluster's first frame at `data[-2]`, into `Cluster::dummy`, kept before `data` for that. (E53)
  - `fm_core.cpp`, `EngineMkI.cpp`, `fm_op_kernel.cpp`, `signed-integer-overflow`: the DX7 phases wrap modulo 2^32 by
    design. They are also built with `-fwrapv`, but UBSan still checks under it, so the exemptions stay. (E20, E25)
  - Likely next, not exempt until one fires: the other `charsToIntegerConstant` compares through `uint16_t*` or
    `uint32_t*` (`audio_file.cpp`, `note_row.cpp`, `output.cpp`, `song.cpp`, `instrument_clip_view.cpp`).
- **Protobuf under ASan has two ABI traps with Homebrew's non-ASan `libprotobuf.dylib`.** Protobuf 36 turns on
  `PROTOBUF_MESSAGE_GLOBALS` under ASan (a `SIGBUS` on the first serialize), so `engine_proto` sets
  `PROTOBUF_MESSAGE_GLOBALS_TEMPORARY_OPTOUT=1` as a `PUBLIC` definition. `TextFormat::Printer`'s inline members differ
  in layout between an ASan caller and the dylib: call `TextFormat::PrintToString`, never make a `Printer`. (E10)

## Target boundaries

- **Keep `engine_proto` and `engine_server` off the `firmware` CMake target.** It exports `-fno-rtti`, `-ffast-math`,
  the prefix header and the `snprintf` macro as `PUBLIC`. A new bridge between the two sides goes behind a plain C++
  PIMPL header like `engine/core/engine.h` (no firmware or protobuf headers); `test_protocol_unit` proves
  `engine_server` links no firmware. (E4, E10)
- **`engine_server` links none of `engine/core/`'s code either,** though it includes `core/piece_render.h`: a helper
  of that header it calls must be inline there (`pieceXmlPickPath`), or `test_protocol_unit` fails to link. (E47)

## Building against another firmware (the generative tip)

- **The pin and `generative`'s tip can differ in a range or a signature the Engine uses,** and the Engine must build
  against both without `#if` on firmware versions. Read the value from the firmware instead: `kNumScales` (12 on the
  pin, 13 on the tip) is parsed from `generative/core/types.h` into `build/*/gen/ranges/firmware_ranges.h`, and tests
  take scale counts and names from the firmware, never a copy; `SongWriter::base`'s parameter type comes from
  `decltype`. (#123)
- **Checking against the tip** (`python3 tools/check.py --firmware-dir <worktree of origin/generative>`) reuses
  `build/asan` and `build/release`, so the next run on the pin rebuilds them. (#123)
