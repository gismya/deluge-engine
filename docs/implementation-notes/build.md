# Build and toolchain

Part of the [implementation notes](../implementation-notes.md): the CMake build, the compiler, the firmware compiled
on the host, and building against a firmware other than the pin.

## Toolchain

- **The firmware needs Apple clang 21 or newer.** `util/container/enum_to_string_map.hpp:23` static_asserts on
  `std::size()` of a reference parameter, which compiles only with P2280 (unknown references in constant expressions).
  Apple clang 21.0.0 (Xcode 26.6 and 27.x) builds it; Apple clang 17.0.0 (Xcode 16.4) fails in `gui/ui/ui.cpp:494`.
  `CMakeLists.txt` probes the construct at configure time and stops with a message naming the minimum. `tools/check.py`
  logs the compiler's version to `build/check/<suite>-compiler.log`. (E1, T1)
- **cmake and ninja aren't on an agent's PATH on the build Mac.** `tools/check.py` falls back to the firmware's dbt
  toolchain (`~/source/deluge-generative/toolchain/current/{cmake,ninja-build}/bin`). To build by hand, put those two
  `bin` folders on PATH first. (E1, E21)
- **CMake regex alternation takes the first match, not the longest.** `\.(c|cpp)` matched `foo.c` in `foo.cpp`. Put
  the longer alternative first. (E1)
- **Editing a header while ninja builds leaves a mixed build.** `PieceResult` gained a field mid-build; some objects
  had the old layout and `render --piece` crashed freeing a vector. Rebuild after any header edit made during a
  build. (E17)

## The firmware compiled on the host

- **Compile in place works with the prefix header.** `engine/platform/host_prefix.h` is force-included first and
  includes the generated `RZA1/cpu_specific.h`, so the firmware's own copy, which `src/definitions.h` finds as a
  sibling before any `-I`, hits its include guard and is a no-op. ninja's dependency log still shows the firmware's
  `cpu_specific.h` opened by about 420 TUs: that's the guarded no-op. `-Werror=macro-redefined` fails the build if its
  body is ever read. The generated `iodefine` headers win by being first on the include path; `tools/check.py` fails
  if any TU reads the firmware's own `RZA1/system/iodefine*.h`. (E1)
- **The firmware's global destructors must not run.** The Deluge never exits. At exit, `FileReader::~FileReader` frees
  `fileClusterBuffer`, which points `CACHE_LINE_SIZE` past the block it allocated, and malloc aborts. Every front end
  ends with `std::fflush(nullptr); std::_Exit(status);` (`engine/cli/main.cpp`, after `dispatch()` has destroyed its
  RAII guards, such as serve's socket unlink). (E1, E4)
- **`firmware/src/deluge/memory/operators.cpp` is excluded on the host** (with `general_memory_allocator.cpp` and
  `memory_region.cpp`: `CMakeLists.txt`'s `FW_SOURCES` filter). It overrides global `operator new`/`delete` to call
  `GeneralMemoryAllocator::allocExternal` / `delugeDealloc`, which put a 16-byte prefix before the pointer. That breaks
  libc++'s `std::stable_sort` (`operator new(n, std::nothrow)` goes to system malloc, freed through the overridden
  `operator delete`) and Homebrew's `libprotobuf.dylib` (dyld interposes `operator new` with GMA's `+16` pointer, while
  ASan routes libprotobuf's `operator delete` to its own runtime: an ASan `bad-free` in `AddDescriptors()` before
  `main()`). So plain `new`/`delete` stay on the system (or ASan) allocator, and firmware code that allocates through
  `GeneralMemoryAllocator` (`allocMaxSpeed`/`allocStealable` + placement `new`) must free through it too, not with plain
  `delete`. Seam F7 (#62, firmware #569) fixed the two known sites (`~ModControllableAudio()`'s `delete grainFX` and
  `AudioFileManager::removeReasonFromCluster()`'s `delete &cluster`) under `#if DELUGE_HOST`. (E4)
- **The firmware's `printf.h` turns `printf` and `snprintf` into macros** (`printf_`, `snprintf_`) in any TU that
  includes `io/debug/log.h` (through `model/song/song.h` and most firmware headers) or is built with the firmware's
  flags. `std::snprintf` and `std::printf` then fail to compile. Call unqualified `snprintf`, or `std::fprintf(stdout,
  …)`, or keep host-only helpers in a TU of their own. The firmware's own `printf.c` then does the formatting, and its
  `%d` of `INT_MIN` is a signed overflow that UBSan stops on: format numbers with `std::to_string` or a helper of your
  own (`engine/core/fx_song.cpp` does). (E2, E36, E40)

## Sanitizers

- **UBSan exemptions are per file and per check** (`engine/platform/ubsan_ignorelist.txt`, passed with
  `-fsanitize-ignorelist`). Every other check stays on everywhere, with `-fno-sanitize-recover`. Each entry is a place
  where the firmware relies on what both the Deluge's Cortex-A9 and arm64 do. Add each new one with its line, here and
  in the ignorelist. (E1)
  - `dsp/reverb/freeverb/freeverb.cpp`, `float-cast-overflow`: `Freeverb::update` (line 90 on) converts
    `INT32_MAX`-scaled floats to `int32`; `(float)INT32_MAX` is 2^31, out of range. `vcvt` and `fcvtzs` both saturate.
  - `fatfs/ff.c`, `alignment`: `ld_word` (line 617) and its siblings load through `WORD*`/`DWORD*` at any byte offset
    of a sector buffer. Both CPUs allow unaligned plain loads.
  - `modulation/automation/auto_param.cpp`, `alignment`: line 2097 compares an XML value's first two chars with "0x"
    through a `uint16_t*`.
  - `model/sample/sample_low_level_reader.cpp`, `alignment` and `pointer-overflow`: lines 1125 and 1133
    (`readSamplesNative`) load 16-bit and 24-bit PCM samples through `*(int32_t*)` at 2- and 3-byte steps and mask
    with `bitMask`; lines 435, 690 and 875 (`bufferZeroForInterpolation`) reuse `currentPlayPos = nullptr` as a
    zero-sample counter (`currentPlayPos++`, checked via `(uintptr_t)currentPlayPos >= interpolationBufferSize`, never
    dereferenced while `clusters[0] == nullptr`).
  - `dsp/dx/fm_core.cpp`, `dsp/dx/EngineMkI.cpp`, `dsp/dx/fm_op_kernel.cpp`, `signed-integer-overflow`: the DX7
    engine's `int32_t` operator phases wrap a full turn modulo 2^32 by design, at every phase add (`FmCore::render`
    line 117, `EngineMkI.cpp` lines 109-314, `fm_op_kernel.cpp` lines 54-128). `CMakeLists.txt` also builds the three
    files with `-fwrapv`, so the wrap is defined rather than UB the optimiser may use; clang's UBSan still checks
    signed overflow under `-fwrapv`, so the exemptions stay. (E20, E25)
  - Likely next, same pattern, not exempt until one fires: the other `*(uint16_t*)`/`*(uint32_t*)` compares with
    `charsToIntegerConstant` in `audio_file.cpp`, `note_row.cpp`, `output.cpp`, `song.cpp` and
    `instrument_clip_view.cpp`.
- **Protobuf under ASan: two ABI traps with Homebrew's non-ASan `libprotobuf.dylib`.** Protobuf 36's `port_def.inc`
  defines `PROTOBUF_MESSAGE_GLOBALS` when `ABSL_HAVE_ADDRESS_SANITIZER` is set, which changes global table layouts and
  gives a `SIGBUS` in `TcParser::VerifyHasBitConsistency` on the first serialize. `engine_proto` sets
  `PROTOBUF_MESSAGE_GLOBALS_TEMPORARY_OPTOUT=1` as a `PUBLIC` compile definition, so every Engine TU stays under full
  ASan + UBSan. `google::protobuf::TextFormat::Printer` embeds `absl::flat_hash_map` members whose layout differs
  between an ASan caller (running `~Printer()` inline) and the dylib (running `Printer()`): call the out-of-line
  `TextFormat::PrintToString` instead of making a `Printer`. (E10)

## Target boundaries

- **Keep `engine_proto` and `engine_server` off the `firmware` CMake target.** `firmware` exports `-fno-rtti`,
  `-ffast-math` and `-include engine/platform/host_prefix.h` as `PUBLIC` compile options, and its headers redefine
  `snprintf`. `engine_core_obj` compiles with the firmware's flags; `engine/core/engine.h` is a plain C++ PIMPL
  interface with no virtual classes and no firmware or protobuf headers, and `deluge-engine` links both sides through
  it. A new bridge between the two goes behind such a header too. `test_protocol_unit` proves `engine_server` links no
  firmware. (E4, E10)

## Building against another firmware (the generative tip)

- **The pin and `generative`'s tip can differ in a range or a signature the Engine uses.** The Engine must build
  against both until the pin moves, without `#if` on firmware versions. Two cases so far: (#123)
  - **`kNumScales`** (firmware #458 made Phrygian Dominant the 13th scale on `generative`; the pin has 12).
    `engine_server` links no firmware, so `CMakeLists.txt` reads the single `constexpr int32_t kNumScales = N;`
    line from `${DELUGE_FIRMWARE_DIR}/src/deluge/generative/core/types.h` into `build/*/gen/ranges/firmware_ranges.h`
    (`DELUGE_FIRMWARE_NUM_SCALES`, `core::kPieceScales`). Configure fails if the line isn't there exactly once;
    `types.h` is a configure dependency; `perform_state.cpp` asserts `kPieceScales == gen::kNumScales`, so a parse that
    drifts fails the build. `kScaleNames` names all 13 and asserts `>= gen::kNumScales`; a scale added past the table
    fails the build until it is named. Tests take the count from the firmware too: `test_protocol_unit` uses
    `core::kPieceScales`, and `tests/piece/test_piece.py` takes the names from the firmware's `gen_emu.scale_names()`
    (through `tools.parity.piece.scale_names(fw)`, never a copy). Refusal texts print the count, not "0 to 11".
  - **`SongWriter::base`** takes `int16_t` on `generative` (firmware #542) and `int8_t` on the pin.
    `engine/core/piece_notes.cpp`'s `NoteRecorder` overrides it, so `BaseValue` takes the parameter type from
    `decltype(&compose::SongWriter::base)`. When the pin moves past #542 this can go back to the plain type.
- **Checking against the tip locally:** `git -C ~/source/deluge-generative worktree add --detach <dir>
  origin/generative`, then `python3 tools/check.py --firmware-dir <dir>`. It needs no submodules. It reuses
  `build/asan` and `build/release`, so the next run on the pin rebuilds them. The firmware's own tests (pointer-keys,
  piece-parity) build in `build/firmware-tests-<hash>` for any checkout but the submodule
  (`check.firmware_tests_dir()`): a CMake cache belongs to one source folder. (#123)
