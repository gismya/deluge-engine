# deluge-engine: the Deluge firmware's own code built for macOS arm64 (spec §3.3).
#
#   cmake -S . -B build/release -G Ninja -DCMAKE_BUILD_TYPE=Release                    (-O2)
#   cmake -S . -B build/asan    -G Ninja -DCMAKE_BUILD_TYPE=Debug -DDELUGE_SANITIZE=ON  (-O1, ASan + UBSan)
#
# tools/check.py runs both. Build output goes under build/, which is never tracked.
cmake_minimum_required(VERSION 3.25)
cmake_policy(SET CMP0135 NEW)
project(deluge_engine LANGUAGES C CXX)

# Spec §11: release at -O2 (CMake's default is -O3 -DNDEBUG; the firmware never sets NDEBUG either).
set(CMAKE_C_FLAGS_RELEASE "-O2 -g" CACHE STRING "" FORCE)
set(CMAKE_CXX_FLAGS_RELEASE "-O2 -g" CACHE STRING "" FORCE)

set(DELUGE_FIRMWARE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/firmware" CACHE PATH
    "The firmware checkout to build: the submodule, or a worktree with unmerged Generative work")
option(DELUGE_SANITIZE "Build with AddressSanitizer and UndefinedBehaviorSanitizer" OFF)

if(NOT EXISTS "${DELUGE_FIRMWARE_DIR}/src/deluge/deluge.cpp")
  message(FATAL_ERROR "No firmware at ${DELUGE_FIRMWARE_DIR}: run `git submodule update --init firmware`")
endif()
if(NOT APPLE OR NOT CMAKE_SYSTEM_PROCESSOR STREQUAL "arm64")
  message(WARNING "deluge-engine targets macOS arm64; ${CMAKE_SYSTEM_NAME} ${CMAKE_SYSTEM_PROCESSOR} is untested")
endif()

find_package(Python3 REQUIRED COMPONENTS Interpreter)
find_package(Git REQUIRED)

# The firmware needs a compiler that implements P2280 (references with unknown values in constant expressions):
# enum_to_string_map.hpp static_asserts on std::size() of a reference parameter. Apple clang 21 builds it; Apple
# clang 17 (Xcode 16.x and early 26.x) doesn't (docs/implementation-notes.md). Probe the construct itself, so an old
# compiler fails here with this message instead of deep in gui/ui/ui.cpp.
include(CheckCXXSourceCompiles)
set(CMAKE_REQUIRED_FLAGS "-std=gnu++23")
check_cxx_source_compiles([=[
#include <array>
#include <cstddef>
template <std::size_t N> struct Probe {
  constexpr Probe(const std::array<int, N>& init) { static_assert(N == std::size(init)); }
};
int main() { constexpr std::array<int, 2> a{1, 2}; Probe<2> p(a); (void)p; }
]=] DELUGE_COMPILER_HAS_P2280)
unset(CMAKE_REQUIRED_FLAGS)
if(NOT DELUGE_COMPILER_HAS_P2280)
  message(FATAL_ERROR "${CMAKE_CXX_COMPILER_ID} ${CMAKE_CXX_COMPILER_VERSION} is too old for the firmware: it doesn't "
    "implement P2280 (unknown references in constant expressions). Use Apple clang 21 or newer (Xcode 26.6 has it); "
    "see docs/implementation-notes.md.")
endif()

find_package(protobuf CONFIG QUIET)
if(NOT protobuf_FOUND)
  message(FATAL_ERROR "protobuf (C++ library and protoc) not found. On macOS, run `brew install protobuf`.")
endif()

# The argon and etl pins come from the firmware's own list (spec §3.3), not repeated here. Both build configurations
# share one download folder.
include(FetchContent)
if(NOT FETCHCONTENT_BASE_DIR OR FETCHCONTENT_BASE_DIR STREQUAL "${CMAKE_BINARY_DIR}/_deps")
  set(FETCHCONTENT_BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/build/_deps" CACHE PATH "" FORCE)
endif()
include("${DELUGE_FIRMWARE_DIR}/lib/CMakeLists.txt")

set(FW "${DELUGE_FIRMWARE_DIR}")
set(GEN "${CMAKE_BINARY_DIR}/gen")

# ---- Generated files: the host register headers and the firmware's version files, all under build/.
set(GEN_HOST_HEADERS "${CMAKE_CURRENT_SOURCE_DIR}/engine/platform/gen_host_headers.py")
file(GLOB FW_IODEFINES CONFIGURE_DEPENDS "${FW}/src/RZA1/system/iodefines/*.h")
add_custom_command(
  OUTPUT "${GEN}/host/RZA1/cpu_specific.h" "${GEN}/host/RZA1/system/iodefine.h"
  COMMAND "${Python3_EXECUTABLE}" "${GEN_HOST_HEADERS}" "${FW}/src" "${GEN}/host"
  DEPENDS "${GEN_HOST_HEADERS}" "${FW}/src/RZA1/cpu_specific.h" "${FW}/src/RZA1/system/iodefine.h" ${FW_IODEFINES}
  COMMENT "Generating host RZ/A1 headers"
  VERBATIM)
add_custom_target(host_headers DEPENDS "${GEN}/host/RZA1/cpu_specific.h" "${GEN}/host/RZA1/system/iodefine.h")
# Configure-time run too, so a fresh configure fails at once on a raw peripheral address.
execute_process(COMMAND "${Python3_EXECUTABLE}" "${GEN_HOST_HEADERS}" "${FW}/src" "${GEN}/host"
  RESULT_VARIABLE gen_result)
if(NOT gen_result EQUAL 0)
  message(FATAL_ERROR "gen_host_headers.py failed")
endif()

file(READ "${FW}/CMakeLists.txt" fw_cmake)
string(REGEX MATCH "VERSION ([0-9]+)\\.([0-9]+)\\.([0-9]+)" _ "${fw_cmake}")
set(PROJECT_VERSION_MAJOR ${CMAKE_MATCH_1})
set(PROJECT_VERSION_MINOR ${CMAKE_MATCH_2})
set(PROJECT_VERSION_PATCH ${CMAKE_MATCH_3})
set(PROJECT_VERSION "${CMAKE_MATCH_1}.${CMAKE_MATCH_2}.${CMAKE_MATCH_3}")
execute_process(COMMAND "${GIT_EXECUTABLE}" rev-parse --short HEAD WORKING_DIRECTORY "${FW}"
  OUTPUT_VARIABLE GIT_COMMIT_SHORT OUTPUT_STRIP_TRAILING_WHITESPACE)
execute_process(COMMAND "${GIT_EXECUTABLE}" rev-parse HEAD WORKING_DIRECTORY "${FW}"
  OUTPUT_VARIABLE GIT_COMMIT_FULL OUTPUT_STRIP_TRAILING_WHITESPACE)
set(BUILD_VERSION_STRING "${PROJECT_VERSION}-engine-${GIT_COMMIT_SHORT}")
set(BUILD_VERSION_STRING_SHORT "c${PROJECT_VERSION}")
configure_file("${FW}/src/deluge/version/version.h.in" "${GEN}/version.h" @ONLY)
configure_file("${FW}/src/deluge/version/version.cpp.in" "${GEN}/version.cpp.gen" @ONLY)
configure_file("${FW}/src/deluge/util/firmware_version.h.in" "${GEN}/util/firmware_version.h" @ONLY)
# Written only when it changes, so a configure doesn't rebuild everything that includes it.
file(WRITE "${GEN}/engine_version.h.tmp"
  "#pragma once\n"
  "#define DELUGE_ENGINE_VERSION \"${BUILD_VERSION_STRING}\"\n"
  "#define DELUGE_FIRMWARE_COMMIT \"${GIT_COMMIT_FULL}\"\n")
file(COPY_FILE "${GEN}/engine_version.h.tmp" "${GEN}/engine_version.h" ONLY_IF_DIFFERENT)
# The firmware's Scale count (kNumScales), for the Engine's code that links no firmware (engine_server): read from
# types.h here, so the Engine builds against the pin and against generative's tip when they differ (#123).
# perform_state.cpp static_asserts it against the firmware's own constant.
set(FW_TYPES_H "${FW}/src/deluge/generative/core/types.h")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${FW_TYPES_H}")
file(STRINGS "${FW_TYPES_H}" fw_num_scales REGEX "^constexpr int32_t kNumScales = [0-9]+;$")
list(LENGTH fw_num_scales fw_num_scales_count)
if(NOT fw_num_scales_count EQUAL 1)
  message(FATAL_ERROR "No single `constexpr int32_t kNumScales = N;` line in ${FW_TYPES_H}: "
                      "update the parse in CMakeLists.txt")
endif()
# file(STRINGS) keeps the line's `;` escaped, so the match stops before it.
string(REGEX MATCH "= ([0-9]+)" _ "${fw_num_scales}")
set(FW_NUM_SCALES "${CMAKE_MATCH_1}")
# In a folder of its own: engine_core and engine_server take it without the rest of gen/.
file(WRITE "${GEN}/ranges/firmware_ranges.h.tmp"
  "#pragma once\n"
  "#define DELUGE_FIRMWARE_NUM_SCALES ${FW_NUM_SCALES}\n")
file(COPY_FILE "${GEN}/ranges/firmware_ranges.h.tmp" "${GEN}/ranges/firmware_ranges.h" ONLY_IF_DIFFERENT)
add_library(firmware_ranges INTERFACE)
target_include_directories(firmware_ranges INTERFACE "${GEN}/ranges")
# The Piece entry lines (E14, spec §6.2), built into the binary so a render worker needs no file beside it.
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/engine/cli/piece_entry.txt")
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/engine/cli/piece_entry.txt" PIECE_ENTRY_TEXT)
file(WRITE "${GEN}/piece_entry.inc.tmp" "R\"PIECE_ENTRY(${PIECE_ENTRY_TEXT})PIECE_ENTRY\"\n")
file(COPY_FILE "${GEN}/piece_entry.inc.tmp" "${GEN}/piece_entry.inc" ONLY_IF_DIFFERENT)

# ---- Firmware sources: compiled in place from the checkout, never copied (spec §2, §3.2).
file(GLOB_RECURSE FW_SOURCES CONFIGURE_DEPENDS
  "${FW}/src/deluge/*.c" "${FW}/src/deluge/*.cpp"
  "${FW}/src/OSLikeStuff/*.c" "${FW}/src/OSLikeStuff/*.cpp"
  "${FW}/src/fatfs/*.c" "${FW}/src/fatfs/*.cpp"
  "${FW}/src/lib/*.c")
# Hardware drivers and code the host replaces (engine/platform). The allocator stays 32-bit on purpose (spec §3.5).
list(FILTER FW_SOURCES EXCLUDE REGEX "/src/deluge/drivers/")
list(FILTER FW_SOURCES EXCLUDE REGEX "/src/OSLikeStuff/timers_interrupts/timers_interrupts\\.c$")
list(FILTER FW_SOURCES EXCLUDE REGEX "/src/OSLikeStuff/fault_handler/")
list(FILTER FW_SOURCES EXCLUDE REGEX "/src/deluge/memory/(general_memory_allocator|memory_region|operators)\\.cpp$")
# NE10: the C sources its own CMakeLists lists (its .s files are ARMv7-only headers).
file(READ "${FW}/src/NE10/CMakeLists.txt" ne10_cmake)
string(REGEX MATCHALL "[A-Za-z0-9_/.]+\\.(cpp|c)" NE10_REL "${ne10_cmake}")
set(NE10_SOURCES "")
foreach(f ${NE10_REL})
  list(APPEND NE10_SOURCES "${FW}/src/NE10/${f}")
endforeach()

set(PLATFORM_SOURCES
  engine/platform/host_memory.c
  engine/platform/host_gma.cpp
  engine/platform/host_freeze.cpp
  engine/platform/host_startup.cpp
  engine/platform/hw_stubs.cpp
  engine/platform/usb_stubs.c
  engine/platform/host_diskio.cpp
  engine/platform/card_image.cpp
  engine/platform/host_fm_kernel.c
  engine/platform/host_testport.cpp)

# ---- Flags. The firmware's own (src/CMakeLists.txt's add_compile_options), plus the Engine's (spec §3.3):
# the test port in every build, no fused multiply-add, and DELUGE_HOST for the host seams (S4). Everything that
# includes firmware headers (firmware, engine/platform, front ends) gets these through the firmware target.
set(FW_DEFINES ENABLE_SYSEX_TEST=1 DELUGE_HOST=1 USE_TASK_MANAGER _GNU_SOURCE)
set(FW_FLAGS
  -ffast-math -fsigned-char -ffp-contract=off
  "$<$<COMPILE_LANGUAGE:CXX>:-fno-rtti;-fno-threadsafe-statics>"
  -include "${CMAKE_CURRENT_SOURCE_DIR}/engine/platform/host_prefix.h")
# A pointer truncation must fail the build (seam S1; no -fms-extensions). In C++ clang already makes those errors;
# these make the C ones errors too.
set(CAST_ERRORS -Werror=pointer-to-int-cast -Werror=int-to-pointer-cast
  -Werror=void-pointer-to-int-cast -Werror=int-to-void-pointer-cast)
# The firmware's own cpu_specific.h must stay a no-op behind the host one (host_prefix.h): if its body were ever
# read, its UNCACHED_MIRROR_OFFSET would redefine the host's. Clang applies warning flags in order, so this must come
# after -Wno-everything to survive it.
set(GUARD_ERRORS -Werror=macro-redefined)
# Warnings in firmware sources aren't ours to fix here: off for the firmware target only, except the guard and cast
# errors, which come after -Wno-everything.
set(FW_PRIVATE_FLAGS -Wno-everything ${GUARD_ERRORS} ${CAST_ERRORS})
# The Engine's own code keeps its warnings. Firmware headers count as system headers there (firmware's SYSTEM).
set(ENGINE_WARNINGS -Wall -Wextra -Wno-unused-parameter -Wno-overriding-option ${GUARD_ERRORS} ${CAST_ERRORS})
set(FW_INCLUDES
  "${GEN}/host"             # generated RZ/A1 headers win over the firmware's
  "${CMAKE_CURRENT_SOURCE_DIR}/engine/platform"
  "${GEN}"                  # version.h, util/firmware_version.h, version.cpp.gen
  "${FW}/src/OSLikeStuff"
  "${FW}/src"
  "${FW}/src/deluge"
  "${FW}/src/fatfs"
  "${FW}/src/NE10/inc"
  "${FW}/src/NE10/common"
  "${FW}/src/NE10/modules"
  "${FW}/src/lib")

if(DELUGE_SANITIZE)
  # Spec §11: the sanitizer build is -O1, with every ASan and UBSan check on everywhere; a UB report stops the run
  # instead of scrolling past. ubsan_ignorelist.txt exempts single firmware files from single checks, each with its
  # reason there and in docs/implementation-notes.md.
  set(SAN_FLAGS -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined
      "-fsanitize-ignorelist=${CMAKE_CURRENT_SOURCE_DIR}/engine/platform/ubsan_ignorelist.txt")
endif()

add_library(firmware OBJECT ${FW_SOURCES} ${NE10_SOURCES})
add_dependencies(firmware host_headers)
set_target_properties(firmware PROPERTIES C_STANDARD 23 C_EXTENSIONS ON CXX_STANDARD 23 CXX_EXTENSIONS ON
  SYSTEM ON)
target_compile_definitions(firmware PUBLIC ${FW_DEFINES})
target_compile_options(firmware PUBLIC ${FW_FLAGS} ${SAN_FLAGS} PRIVATE ${FW_PRIVATE_FLAGS})
target_include_directories(firmware PUBLIC ${FW_INCLUDES})
target_link_libraries(firmware PUBLIC argon etl::etl)
# The DX7 engine's operator phases are int32_t accumulators that wrap a full turn modulo 2^32 by design (MSFA, from
# Dexed). -fwrapv makes that wrap defined here instead of UB the optimiser may use (E25). Clang's UBSan still checks
# signed overflow under -fwrapv, so ubsan_ignorelist.txt keeps its exemptions for the same three files.
set_source_files_properties("${FW}/src/deluge/dsp/dx/fm_core.cpp" "${FW}/src/deluge/dsp/dx/EngineMkI.cpp"
  "${FW}/src/deluge/dsp/dx/fm_op_kernel.cpp" PROPERTIES COMPILE_OPTIONS -fwrapv)

# The hardware stand-ins (spec §3.5).
add_library(engine_platform OBJECT ${PLATFORM_SOURCES})
set_target_properties(engine_platform PROPERTIES C_STANDARD 23 C_EXTENSIONS ON CXX_STANDARD 23 CXX_EXTENSIONS ON)
target_include_directories(engine_platform PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/engine")
target_link_libraries(engine_platform PUBLIC firmware)
target_compile_options(engine_platform PRIVATE ${ENGINE_WARNINGS})

# ---- Engine core API (E4, spec §3.7 & §3.9).
# engine_core_obj compiles against firmware/platform headers (-fno-rtti, host_prefix.h); engine_core exposes a plain
# C++ header boundary (engine/core/engine.h, wav.h, midi_input.h) so front ends linking protobuf/RTTI never inherit
# firmware compile flags or macros.
add_library(engine_core_obj OBJECT engine/core/engine.cpp engine/core/perform_state.cpp
  engine/core/piece_notes.cpp engine/core/setup.cpp
  engine/core/fx_song.cpp engine/edit/editor.cpp engine/edit/menu_route.cpp
  engine/edit/sample_route.cpp engine/edit/dx7_route.cpp engine/edit/slicer.cpp)
set_target_properties(engine_core_obj PROPERTIES CXX_STANDARD 23 CXX_EXTENSIONS ON)
target_include_directories(engine_core_obj PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/engine")
target_link_libraries(engine_core_obj PRIVATE engine_platform firmware firmware_ranges)
target_compile_options(engine_core_obj PRIVATE ${ENGINE_WARNINGS})

# ---- Starting sounds (E49, spec-v2 §8): the templates built in (engine/roll/templates.g.inc, tools/templates.py),
# drawing, the playability measurements. Pure C++ (no firmware): serve's Templates and the roll worker share it.
add_library(engine_roll STATIC
  engine/roll/templates.cpp
  engine/roll/draw.cpp
  engine/roll/metrics.cpp)
set_target_properties(engine_roll PROPERTIES CXX_STANDARD 23)
target_include_directories(engine_roll PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/engine")
target_compile_options(engine_roll PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})

add_executable(test_roll_unit tests/roll/test_roll_unit.cpp)
set_target_properties(test_roll_unit PROPERTIES CXX_STANDARD 23)
target_compile_options(test_roll_unit PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_roll_unit PRIVATE engine_roll)
target_link_options(test_roll_unit PRIVATE ${SAN_FLAGS})

add_library(engine_core STATIC
  engine/roll/roll.cpp
  engine/core/wav.cpp
  engine/core/midi_input.cpp
  engine/core/test_script.cpp
  engine/edit/edit_line.cpp
  engine/edit/kit_xml.cpp
  engine/core/setup_spec.cpp
  engine/core/piece_render.cpp
  engine/core/live_piece.cpp)
set_target_properties(engine_core PROPERTIES CXX_STANDARD 23)
target_include_directories(engine_core PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/engine")
target_compile_options(engine_core PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(engine_core PUBLIC firmware_ranges engine_roll)
target_link_libraries(engine_core INTERFACE
  $<TARGET_OBJECTS:engine_core_obj>
  $<TARGET_OBJECTS:engine_platform>
  $<TARGET_OBJECTS:firmware>
  $<LINK_ONLY:argon>)

# ---- Engine core unit & integration tests (E4, spec §3.7 & §3.9).
add_executable(test_engine tests/core/test_engine.cpp)
set_target_properties(test_engine PROPERTIES CXX_STANDARD 23)
target_compile_options(test_engine PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_engine PRIVATE engine_core)
target_link_options(test_engine PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

# ---- Platform-layer unit tests (E2, spec §3.4 & §3.5).
add_executable(test_platform tests/platform/test_platform.cpp)
set_target_properties(test_platform PROPERTIES CXX_STANDARD 23 CXX_EXTENSIONS ON)
target_link_libraries(test_platform PRIVATE engine_platform firmware)
target_compile_options(test_platform PRIVATE ${ENGINE_WARNINGS})
target_link_options(test_platform PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

# The DX7 operator kernel's host port (E20): linked from engine_platform, so it is built with the Engine's flags.
add_executable(test_fm_kernel tests/platform/test_fm_kernel.cpp)
set_target_properties(test_fm_kernel PROPERTIES CXX_STANDARD 23)
target_link_libraries(test_fm_kernel PRIVATE engine_platform firmware)
target_compile_options(test_fm_kernel PRIVATE ${ENGINE_WARNINGS})
target_link_options(test_fm_kernel PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

# ---- The settings catalogue's C++ table (E40, spec-v2 §4.1): engine/edit/catalogue.g.inc compiled and linked
# against the firmware, so a pin that renames a param or a menu item fails the build.
add_executable(test_catalogue tests/edit/test_catalogue.cpp)
set_target_properties(test_catalogue PROPERTIES CXX_STANDARD 23 CXX_EXTENSIONS ON)
target_link_libraries(test_catalogue PRIVATE engine_platform firmware)
target_compile_options(test_catalogue PRIVATE ${ENGINE_WARNINGS})
target_link_options(test_catalogue PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

# ---- Card-image & storage unit tests (E3, spec §3.6).
add_executable(test_storage tests/storage/test_storage.cpp)
set_target_properties(test_storage PROPERTIES CXX_STANDARD 23 CXX_EXTENSIONS ON)
target_link_libraries(test_storage PRIVATE engine_platform firmware)
target_compile_options(test_storage PRIVATE ${ENGINE_WARNINGS})
target_link_options(test_storage PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

# ---- Protocol schema and server (E10, spec §7).
# C++ protobuf code is generated at build time (never committed); Python and Dart come from tools/gen_proto.py.
# Kept separate from the `firmware` target so it builds with RTTI enabled and without firmware macros/host_prefix.h.
set(PROTO_FILE "${CMAKE_CURRENT_SOURCE_DIR}/proto/engine.proto")
set(PROTO_GEN_DIR "${GEN}/proto")
set(PROTO_PB_H "${PROTO_GEN_DIR}/engine.pb.h")
set(PROTO_PB_CC "${PROTO_GEN_DIR}/engine.pb.cc")
add_custom_command(
  OUTPUT "${PROTO_PB_H}" "${PROTO_PB_CC}"
  COMMAND "${CMAKE_COMMAND}" -E make_directory "${PROTO_GEN_DIR}"
  COMMAND $<TARGET_FILE:protobuf::protoc>
          "--proto_path=${CMAKE_CURRENT_SOURCE_DIR}/proto"
          "--cpp_out=${PROTO_GEN_DIR}"
          "${PROTO_FILE}"
  DEPENDS "${PROTO_FILE}" protobuf::protoc
  COMMENT "Generating C++ protobuf bindings from proto/engine.proto"
  VERBATIM)

add_library(engine_proto STATIC "${PROTO_PB_CC}")
set_target_properties(engine_proto PROPERTIES CXX_STANDARD 23 SYSTEM ON)
# Protobuf 36+ turns on PROTOBUF_MESSAGE_GLOBALS under ASan, which changes global table layout vs Homebrew's
# prebuilt libprotobuf.dylib; opt out so every TU still compiles under full ASan + UBSan (docs/implementation-notes.md).
target_compile_definitions(engine_proto PUBLIC PROTOBUF_MESSAGE_GLOBALS_TEMPORARY_OPTOUT=1)
target_compile_options(engine_proto PRIVATE -Wno-everything ${SAN_FLAGS})
target_include_directories(engine_proto PUBLIC "${GEN}")
target_link_libraries(engine_proto PUBLIC protobuf::libprotobuf)

add_library(engine_server STATIC
  engine/server/framing.cpp
  engine/server/handler.cpp
  engine/server/server.cpp
  engine/server/render_messages.cpp
  engine/server/pieces_handler.cpp
  engine/server/player_handler.cpp
  engine/server/devices.cpp
  engine/server/editor_messages.cpp
  engine/server/live_editor.cpp
  engine/server/live_handler.cpp
  engine/server/card_folder.cpp
  engine/server/sample_files.cpp
  engine/server/sample_handler.cpp
  engine/server/send_handler.cpp
  engine/server/roll_messages.cpp)
set_target_properties(engine_server PROPERTIES CXX_STANDARD 23)
target_include_directories(engine_server PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/engine" "${GEN}")
target_compile_options(engine_server PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(engine_server PUBLIC engine_proto engine_pump engine_send engine_roll firmware_ranges)

# ---- Audio output (E21, spec §3.8): the mixer, the FIFO, the null and CoreAudio backends; MIDI input (E9); the
# Deluge's MIDI port (E61). Portable C++ except coreaudio_output.cpp and coremidi_*.cpp, the files with Apple code
# (spec §3.5). No firmware flags: it never calls the firmware.
add_library(engine_pump STATIC
  engine/pump/mixer.cpp
  engine/pump/frame_fifo.cpp
  engine/pump/wav_capture.cpp
  engine/pump/audio_output.cpp
  engine/pump/coreaudio_output.cpp
  engine/pump/pump.cpp
  engine/pump/wav_reader.cpp
  engine/pump/player.cpp
  engine/pump/output_switch.cpp
  engine/pump/midi_in.cpp
  engine/pump/coremidi_hub.cpp
  engine/pump/coremidi_input.cpp
  engine/pump/deluge_midi.cpp
  engine/pump/coremidi_deluge.cpp)
set_target_properties(engine_pump PROPERTIES CXX_STANDARD 23)
target_include_directories(engine_pump PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/engine")
target_compile_options(engine_pump PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(engine_pump PUBLIC
  "-framework AudioToolbox" "-framework CoreAudio" "-framework CoreFoundation" "-framework CoreMIDI")

add_executable(test_pump tests/pump/test_pump.cpp)
set_target_properties(test_pump PROPERTIES CXX_STANDARD 23)
target_compile_options(test_pump PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_pump PRIVATE engine_pump)
target_link_options(test_pump PRIVATE ${SAN_FLAGS})

# E9: the MIDI input's unit tests and the CoreMIDI loopbacks. The test sends through CoreMIDI itself.
add_executable(test_midi_in tests/pump/test_midi_in.cpp)
set_target_properties(test_midi_in PROPERTIES CXX_STANDARD 23)
target_compile_options(test_midi_in PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_midi_in PRIVATE engine_pump)
target_link_options(test_midi_in PRIVATE ${SAN_FLAGS})

# E61: the Deluge's MIDI port (port picking, SysEx <-> UMP) and the CoreMIDI link through virtual endpoints.
add_executable(test_deluge_midi tests/pump/test_deluge_midi.cpp)
set_target_properties(test_deluge_midi PROPERTIES CXX_STANDARD 23)
target_compile_options(test_deluge_midi PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_deluge_midi PRIVATE engine_pump)
target_link_options(test_deluge_midi PRIVATE ${SAN_FLAGS})

add_executable(test_player tests/pump/test_player.cpp)
set_target_properties(test_player PROPERTIES CXX_STANDARD 23)
target_compile_options(test_player PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_player PRIVATE engine_pump)
target_link_options(test_player PRIVATE ${SAN_FLAGS})

# The Editor sound (E42): the Engine API's editor, and the `edit` line grammar.
add_executable(test_editor tests/edit/test_editor.cpp)
set_target_properties(test_editor PROPERTIES CXX_STANDARD 23)
target_compile_options(test_editor PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_editor PRIVATE engine_core)
target_link_options(test_editor PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

# Kits in the editor (E52): open, edit, EditKit, notes, the Kit XML helpers.
add_executable(test_kit tests/edit/test_kit.cpp)
set_target_properties(test_kit PROPERTIES CXX_STANDARD 23)
target_compile_options(test_kit PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_kit PRIVATE engine_core)
target_link_options(test_kit PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

# Samples in the editor (E53): an oscillator's file and its markers, in a Synth and a Kit drum.
add_executable(test_sample tests/edit/test_sample.cpp)
set_target_properties(test_sample PROPERTIES CXX_STANDARD 23)
target_compile_options(test_sample PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_sample PRIVATE engine_core)
target_link_options(test_sample PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

add_executable(test_slice tests/edit/test_slice.cpp)
set_target_properties(test_slice PROPERTIES CXX_STANDARD 23)
target_compile_options(test_slice PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_slice PRIVATE engine_core)
target_link_options(test_slice PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

# Wavetable and DX7 oscillators (E54): a Wavetable's file, the DX7 voice's Settings, a voice from a .syx bank.
add_executable(test_wavetable_dx7 tests/edit/test_wavetable_dx7.cpp)
set_target_properties(test_wavetable_dx7 PROPERTIES CXX_STANDARD 23)
target_compile_options(test_wavetable_dx7 PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_wavetable_dx7 PRIVATE engine_core)
target_link_options(test_wavetable_dx7 PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

# The menu route (E43): Settings that aren't params, the first pass, hidden Settings and options from the firmware.
add_executable(test_menu_route tests/edit/test_menu_route.cpp)
set_target_properties(test_menu_route PROPERTIES CXX_STANDARD 23)
target_compile_options(test_menu_route PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_menu_route PRIVATE engine_core)
target_link_options(test_menu_route PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

# Setups (E11): the Engine API with the pump's command queue.
add_executable(test_setup tests/setup/test_setup.cpp)
set_target_properties(test_setup PROPERTIES CXX_STANDARD 23)
target_compile_options(test_setup PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_setup PRIVATE engine_core engine_pump)
target_link_options(test_setup PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

# ---- The live Engine behind the pump (E8): core::Engine as a PumpEngine. Kept apart so engine_pump and test_pump
# never link the firmware.
add_library(engine_live STATIC engine/pump/live_engine.cpp)
set_target_properties(engine_live PROPERTIES CXX_STANDARD 23)
target_compile_options(engine_live PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(engine_live PUBLIC engine_pump engine_core)

# ---- Deluge smSysex file sender (E48, spec-v2 §7): portable C++, calls no firmware code.
add_library(engine_send STATIC
  engine/send/udp_link.cpp
  engine/send/smsysex.cpp
  engine/send/sender.cpp
  engine/send/with_samples.cpp)
set_target_properties(engine_send PROPERTIES CXX_STANDARD 23)
target_include_directories(engine_send PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/engine")
target_compile_options(engine_send PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})

add_executable(test_send_unit tests/send/test_send_unit.cpp)
set_target_properties(test_send_unit PROPERTIES CXX_STANDARD 23)
target_compile_options(test_send_unit PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_send_unit PRIVATE engine_send)
target_link_options(test_send_unit PRIVATE ${SAN_FLAGS})

add_executable(deluge-engine
  engine/cli/main.cpp
  engine/cli/render_cmd.cpp
  engine/cli/piece_cmd.cpp
  engine/cli/list_cmd.cpp
  engine/cli/probe_cmd.cpp
  engine/cli/send_cmd.cpp
  engine/cli/audio_cmd.cpp
  engine/cli/play_cmd.cpp
  engine/cli/serve_live.cpp
  engine/cli/roll_cmd.cpp
  engine/cli/agent_cmd.cpp
  engine/cli/agent_values.cpp
  engine/cli/cli_util.cpp
  engine/cli/worker_frames.cpp
  engine/cli/setup_cli.cpp)
set_target_properties(deluge-engine PROPERTIES CXX_STANDARD 23)
target_include_directories(deluge-engine PRIVATE "${GEN}")
target_compile_options(deluge-engine PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(deluge-engine PRIVATE engine_server engine_live engine_send) # engine_live brings engine_core and engine_pump
target_link_options(deluge-engine PRIVATE -Wl,-dead_strip ${SAN_FLAGS})

add_executable(test_protocol_unit tests/protocol/test_protocol_unit.cpp)
set_target_properties(test_protocol_unit PROPERTIES CXX_STANDARD 23)
target_compile_options(test_protocol_unit PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_protocol_unit PRIVATE engine_server)
target_link_options(test_protocol_unit PRIVATE ${SAN_FLAGS})

# Writing to the card folder (E45, spec-v2 §6): portable, against temporary folders.
add_executable(test_card_folder tests/storage/test_card_folder.cpp)
set_target_properties(test_card_folder PROPERTIES CXX_STANDARD 23)
target_compile_options(test_card_folder PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_card_folder PRIVATE engine_server)
target_link_options(test_card_folder PRIVATE ${SAN_FLAGS})

add_executable(test_sample_files tests/storage/test_sample_files.cpp)
set_target_properties(test_sample_files PROPERTIES CXX_STANDARD 23)
target_compile_options(test_sample_files PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_sample_files PRIVATE engine_server)
target_link_options(test_sample_files PRIVATE ${SAN_FLAGS})

add_executable(test_live_unit tests/protocol/test_live_unit.cpp)
set_target_properties(test_live_unit PROPERTIES CXX_STANDARD 23)
target_compile_options(test_live_unit PRIVATE ${ENGINE_WARNINGS} ${SAN_FLAGS})
target_link_libraries(test_live_unit PRIVATE engine_server)
target_link_options(test_live_unit PRIVATE ${SAN_FLAGS})
