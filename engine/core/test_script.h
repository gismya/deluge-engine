// Parity test-port scripts for `deluge-engine render --script` (E5, spec §9.1).
// Pure C++ header: includes no firmware or protobuf headers.
#pragma once

#include <string>
#include <string_view>
#include <vector>

namespace deluge::engine::core {

// A script is test-port lines (seam S6), one per line; blank lines and lines starting with '#' are skipped.
// The setup is every line up to and including the last "load synth|kit PATH" or "edit open PATH" line: the renderer
// injects them one by one and waits for each load's preset_loaded event. The play lines are the rest: they go in at
// once, the firmware times them by its own "wait" lines, and the capture lasts as long as those waits
// (playMilliseconds).
//
// `edit` lines (E42, spec-v2 §5) aren't test-port lines: the renderer runs them on the host, through the Engine API's
// Editor sound. In the setup they run in turn; in the play part each runs at the sample its preceding "wait" lines add
// up to. Each prints what it did to stderr ("edit ..." lines). The grammar:
//
//   edit open PATH                 open the Editor sound from the card PATH (the rest of the line), through XML as
//                                  OpenSound does, named after the file. It enters Setup mode, which drops the preset a
//                                  "load" line put in the blank song's clip: a script uses one or the other. The
//                                  sound listens on channel 16 (Auto with an empty Setup): play it with "midi 9f ..."
//   edit close                     close it
//   edit save PATH                 the overlay writer (E44, spec-v2 §5.7): writes the sound with the firmware's writer
//                                  into the overlay at PATH (the rest of the line), any running ramp finished first,
//                                  and reads it back; prints "edit save PATH: N bytes". `render --edit-out DIR` keeps
//                                  the bytes at DIR/PATH. "edit open PATH" can open the written file again
//   edit [drag] [seq=N] ITEM...    one Edit, its ITEMs in order (the Engine applies Settings, then cables):
//     NAME=VALUE                   a Setting. VALUE is a number when it reads as one: decimal (a leading '-' for a
//                                  negative), or 0x hex in the file's 32-bit form (0x80000000 is INT32_MIN). Anything
//                                  else is text; "..." quotes text, keeping spaces and making digits text.
//     cable:SOURCE:DESTINATION[:DEPTH_OF]=AMOUNT[/POLARITY]
//                                  a cable by its protocol name (spec-v2 §5.3); 0 deletes it; POLARITY "bipolar" or
//                                  "unipolar", left out to keep the cable's own
//   edit note on NOTE [VELOCITY]   a note for "the editor" (Note on channel 0), not rewritten
//   edit note off NOTE
//   edit get NAME                  prints a param's live value (mid-ramp, the step it has reached) and the value the
//                                  Engine reports (a ramp's target)
//
// An edit's report prints as "edit change NAME OLD -> NEW", "edit cable CABLE AMOUNT/POLARITY -> AMOUNT/POLARITY" and
// "edit error NAME: WHY" lines. A refused item doesn't fail the render; an edit the Engine doesn't run at all does.
struct TestScript {
	std::vector<std::string> setupLines;
	std::vector<std::string> playLines;
	long long playMilliseconds = 0;
	size_t loadCount = 0;
};

bool parseTestScript(std::string_view text, TestScript* out, std::string* errorOut = nullptr);

} // namespace deluge::engine::core
