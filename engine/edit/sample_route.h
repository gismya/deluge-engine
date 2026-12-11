// The sample routes (E53, spec-v2 §5.4, §13.2): an oscillator's file (the catalogue's `sample_file` route:
// `osc<n>.fileName`, and the read-only `osc<n>.sampleRanges`) and its four markers (`loop_point`:
// `osc<n>.zone.startSamplePos`, `startLoopPos`, `endLoopPos`, `endSamplePos`). Neither has a menu item the menu route
// can set (the file browser and the marker editor are UIs), so each follows the firmware's own code in a session on
// the Setting's item (withItemSession), under the small-copy rule (spec-v2 §2): tools/startup_guard.py's `sample-file`
// and `sample-markers` rows hash the functions they follow.
//
// Values are what the writer writes (Sound::writeSourceToFile): a Sample oscillator outside FM with one sample range
// has a file and markers; otherwise the file reads empty and the markers 0. A multisample (more than one range) is
// read-only here (§13.2): `sampleRanges` says how many.
//
// Engine thread only, like menu_route.h.
#pragma once

#include "core/engine.h"
#include "edit/menu_route.h"

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

class Source;

namespace deluge::engine::edit {

// The markers in MarkerType's order (START, LOOP_START, LOOP_END, END), as `zone` names under `osc<n>.`.
constexpr std::array<std::string_view, 4> kMarkerNames = {"zone.startSamplePos", "zone.startLoopPos",
                                                          "zone.endLoopPos", "zone.endSamplePos"};
// The marker a Setting name (`osc<n>.zone.…`, without a drum's prefix) names, or -1.
int32_t markerOf(std::string_view settingName);

// Setting i's value (a `sample_file` or `loop_point` row). False for a target with no Sound (Kit FX).
bool sampleRead(const MenuTarget& target, size_t i, core::EditValue* out);

// The refusal for an oscillator with more than one range (spec-v2 §13.2: read-only): a multisample's zones, or a
// wavetable's ranges, which a type change keeps.
std::string multisampleError(Source& source);

// In a session on an oscillator's file selector (withItemSession): the oscillator becomes a Sample, as the browser's
// claimCurrentFile makes it, with its one range as the session's, and the card file `path` is claimed into it as
// SampleBrowser::claimAudioFileForInstrument claims the browser's file. The error, or empty. Shared by the
// sample_file route and the slicer (E58), which claims the same way.
std::string claimAsSample(const std::string& path);

// Sets `osc<n>.fileName` (Setting i) to the card path `path`, loaded as the sample browser loads a file into a Synth
// or drum (SampleBrowser::claimCurrentFile): as a wavetable into a Wavetable oscillator (E54), as a Sample into any
// other; empty unloads it. The error, or empty. Refused: a multisample or multi-wavetable, a path the card image
// hasn't got, a file that doesn't load as a sample (or as a wavetable, into a Wavetable).
std::string sampleFileApply(const MenuTarget& target, size_t i, const std::string& path);

// Sets the markers of the oscillator Setting i belongs to: `want[m]` for MarkerType m, the others as they are. Each
// is clamped into the file as the marker editor's encoder clamps it, then the four must keep their order (start <
// end; a loop point is 0, for none, or inside them, loop start before loop end) or none is set. Each one that changes
// is written as SampleMarkerEditor::writeValue writes it. The error, or empty.
std::string markersApply(const MenuTarget& target, size_t i, const std::array<std::optional<int64_t>, 4>& want);

} // namespace deluge::engine::edit
