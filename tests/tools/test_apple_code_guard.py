"""Apple-only code stays in its backends (spec §3.5): the CoreAudio backend, the CoreMIDI backend (E9) and the card
image's newfs_msdos call. Everything else in engine/ must build as portable C++, so no other file may include an
Apple framework header."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

# Any `<Framework/...>` include (Apple frameworks are capitalised; portable and firmware headers here are not, or are
# quoted), the lowercase Apple system directories, and the Apple-only top-level headers.
APPLE_HEADER = re.compile(
    r'^\s*#\s*(?:include|import)\s*(?:<\s*[A-Z]\w*/[^>]*>'
    r'|[<"]\s*(?:(?:dispatch|mach|mach-o|os|objc|libkern|xpc|CoreFoundation|Foundation)/[^>"]*'
    r'|Block\.h|TargetConditionals\.h|Availability\w*\.h)[>"])', re.M)
# The files allowed to hold Apple code, relative to the repo root.
ALLOWED = {
    "engine/pump/coreaudio_output.cpp",  # the CoreAudio backend (E21)
}
ALLOWED_PATTERNS = (re.compile(r"^engine/.*/coremidi_[a-z_]+\.(cpp|mm)$"),)  # the CoreMIDI backend (E9)


def apple_includes(root):
    found = {}
    for path in sorted((root / "engine").rglob("*")):
        if path.suffix not in (".c", ".cc", ".cpp", ".h", ".hpp", ".m", ".mm"):
            continue
        hits = APPLE_HEADER.findall(path.read_text(errors="replace"))
        if hits:
            found[path.relative_to(root).as_posix()] = hits
    return found


def violations(found):
    return {p: h for p, h in found.items() if p not in ALLOWED and not any(r.match(p) for r in ALLOWED_PATTERNS)}


class AppleCodeGuardTests(unittest.TestCase):
    def test_apple_headers_only_in_the_backends(self):
        bad = violations(apple_includes(ROOT))
        self.assertEqual(bad, {}, "Apple framework headers outside the backends (spec §3.5)")

    def test_the_guard_sees_an_apple_include(self):
        found = {"engine/core/x.cpp": ["#include <CoreAudio/CoreAudio.h>"],
                 "engine/pump/coreaudio_output.cpp": ["#include <CoreAudio/CoreAudio.h>"],
                 "engine/midi/coremidi_input.cpp": ["#include <CoreMIDI/CoreMIDI.h>"]}
        self.assertEqual(list(violations(found)), ["engine/core/x.cpp"])
        self.assertTrue(APPLE_HEADER.search('#include <dispatch/dispatch.h>\n'))
        self.assertTrue(APPLE_HEADER.search('#import <Foundation/Foundation.h>\n'))
        self.assertTrue(APPLE_HEADER.search('#include <Block.h>\n'))
        for header in ("CoreServices/CoreServices.h", "AVFoundation/AVFoundation.h", "CoreGraphics/CoreGraphics.h",
                       "Accelerate/Accelerate.h", "objc/runtime.h", "libkern/OSAtomic.h", "TargetConditionals.h",
                       "Availability.h", "AvailabilityMacros.h", "mach/mach_time.h", "os/log.h"):
            self.assertTrue(APPLE_HEADER.search(f'#include <{header}>\n'), header)
        self.assertFalse(APPLE_HEADER.search('#include <cstdio>\n'))
        self.assertFalse(APPLE_HEADER.search('#include <sys/stat.h>\n'))
        self.assertFalse(APPLE_HEADER.search('#include <google/protobuf/message.h>\n'))
        self.assertFalse(APPLE_HEADER.search('#include "OSLikeStuff/scheduler_api.h"\n'))
        self.assertFalse(APPLE_HEADER.search('#include "os_like_stuff.h"\n'))

    def test_the_backend_really_is_where_the_apple_code_is(self):
        self.assertIn("engine/pump/coreaudio_output.cpp", apple_includes(ROOT))
        self.assertIn("engine/pump/coremidi_input.cpp", apple_includes(ROOT))


if __name__ == "__main__":
    unittest.main()
