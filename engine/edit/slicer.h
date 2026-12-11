// The slicer (E58, spec-v2 §13.6): a WAV cut into the drums of the one-drum Editor Kit, as the firmware's slicer cuts
// it. Slicer::doSlice is private and tied to the sample browser, so this follows its calls on the Kit under the
// small-copy rule (spec-v2 §2): tools/startup_guard.py's `slicer` row hashes the functions it follows.
//
// Engine thread only, like menu_route.h.
#pragma once

#include "core/engine.h"
#include "edit/menu_route.h"

#include <cstddef>
#include <string>
#include <vector>

namespace deluge::engine::edit {

// Slices the file at the card path `path` into `numClips` drums of the Kit whose one drum `drum0` is, in a session on
// that drum's `osc1.fileName` item (Setting i), as the slicer runs in the sample browser opened from it. With `manual`
// (numClips of them, ascending, each start inside the file, transposes within ±24), each drum's start, end and
// transpose then come from the points. The caller checks the Kit, the file and the points first. The error, or empty;
// after an error the Kit may be half changed, so the caller reloads it.
std::string sliceIntoKit(const MenuTarget& drum0, size_t i, const std::string& path, int32_t numClips,
                         const std::vector<core::SlicePoint>* manual);

} // namespace deluge::engine::edit
