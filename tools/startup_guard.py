#!/usr/bin/env python3
"""The startup guard (spec §3.4): fails when the firmware's deluge_main or registerTasks text changes.

The Engine doesn't call deluge_main(); it runs its own init list, a copy of the engine half of deluge_main, then the
firmware's registerTasks() and scheduler. A pin move that changes either function must get the host list checked
against the new text. This stores a hash of each function's text and fails on any change.

    tools/startup_guard.py            check the firmware against engine/platform/startup_hashes.json
    tools/startup_guard.py --update   after checking the host init list against the new text, store the new hashes

The host init list lives in engine/platform/host_startup.cpp (bootFirmware).
Seam S5 (splitting deluge_main) removes the list and this guard.

The same guard covers the small host copies (spec-v2 §2), listed in COPIES below: each names the firmware code it
follows and keeps its own hashes file beside the host code. check.py's guards step runs each.

    tools/startup_guard.py --copy fx-song [--firmware-dir PATH]            check one copy (default: the pinned firmware)
    tools/startup_guard.py --copy fx-song --update                         after checking the copy against the new text
    tools/startup_guard.py --source FILE --hashes JSON --function NAME ... --host PATH   the same for one ad-hoc file

A function is NAME, Class::NAME, NAME(params) for one overload (the parameter list as written), NAME:TAG for one
branch of a tag reader (the `if (!strcmp(tagName, "TAG")) {...}` in NAME, from its line to its closing brace), or
NAME:case LABEL for one case of its tag switch (from the `case LABEL:` line to the `break;` that ends it).
"""

import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "firmware/src/deluge/deluge.cpp"
HASHES = ROOT / "engine/platform/startup_hashes.json"
FUNCTIONS = ("deluge_main", "registerTasks")
HOST_INIT = "engine/platform/host_startup.cpp"
FIRMWARE = ROOT / "firmware"
SONG_CPP = "src/deluge/model/song/song.cpp"
# The small host copies (spec-v2 §2): the host code, its hashes file, a note the hashes file keeps (what is hashed, when
# not a whole function), and the firmware code it follows as (source under the firmware, function).
COPIES = {
    # Blank's new synth (E50).
    "blank-synth": {"host": "engine/core/setup.cpp (newBlankSynth)", "hashes": "engine/roll/blank_synth_hashes.json",
                    "follows": [("src/deluge/model/clip/instrument_clip_minder.cpp", "createNewInstrument")]},
    # The FX song reader (E36, #224). Song::readFromFile is long and changes often: only the parts the copies follow are
    # hashed (the note says what isn't).
    "fx-song": {"host": "engine/core/fx_song.cpp (readSongFxInto, readReverb, readLegacyCompressor, bpmOf, pushReverb)",
                "hashes": "engine/core/fx_song_hashes.json",
                "note": "Song::readFromFile is hashed by part, not whole (it is long and changes often): its `case "
                        "0x65766572` (\"reve\": the reverb branch and the exitTag after it) and the songCompressor, "
                        "timePerTimerTick, timerTickFraction, inputTickMagnitude and songParams branches. Not hashed:"
                        " what readSongFxInto follows outside the tag loop, the (uint64_t)1 << 32 starting tempo and "
                        "the model = FREEVERB fallback before it, the pre-1.2 compensateVolumeForResonance and the "
                        "closing setTimePerTimerTick / setBPM(calculateBPM()) after it; and inside the loop, the "
                        "unknownTag branch's firmwareVersion / earliestCompatibleFirmware "
                        "(tryReadingFirmwareTagFromFile(tag, false), then exitTag) and the closing "
                        "globalEffectable.readTagFromFile fallback (the host passes readAutomationUpToPos 0 where the"
                        " firmware passes 2147483647, on purpose).",
                "follows": [*[(SONG_CPP, f"Song::readFromFile:{part}")
                              for part in ("case 0x65766572", "songCompressor", "timePerTimerTick", "timerTickFraction",
                                           "inputTickMagnitude", "songParams")],
                            ("src/deluge/model/song/song.h", "calculateBPM(float timePerTimerTick)"),
                            ("src/deluge/processing/engines/audio_engine.cpp", "getReverbParamsFromSong")]},
    # The Editor's save (E44's overlay writer, E45's naming).
    "save-preset": {"host": "engine/edit/editor.cpp (Engine::writeSound, Engine::nameSound)",
                    "hashes": "engine/edit/save_preset_hashes.json",
                    "follows": [("src/deluge/gui/ui/save/save_instrument_preset_ui.cpp",
                                 "SaveInstrumentPresetUI::performSave")]},
}
# What follows a case's own break;: comments and whitespace, then the next case, default or the switch's end.
CASE_END = re.compile(r"(?:\s+|//[^\n]*|/\*.*?\*/)*(?:\bcase\b|\bdefault\b|\})", re.S)
TOKEN = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'|[{}]|\bbreak\s*;', re.S)


class GuardError(Exception):
    pass


def function_text(text, name):
    """The definition of `name`, from the start of its line to its closing brace (braces in comments, strings and
    character literals don't count). `name` may be Class::NAME, NAME(params), NAME:TAG or NAME:case LABEL (see
    the docstring)."""
    if ":" in name.replace("::", ""):
        function, tag = name.rsplit(":", 1)
        if tag.startswith("case "):
            return case_block(function_text(text, function), tag[len("case "):], name)
        return tag_branch(function_text(text, function), tag, name)
    base, paren, params = name.partition("(")
    params = re.escape(paren + params) if paren else r"\([^;{]*\)"
    m = re.search(rf"^[^\n;{{}}]*\b{re.escape(base)}\s*{params}\s*\{{", text, re.M)
    if not m:
        raise GuardError(f"no definition of {name}")
    return block(text, m.start(), m.end() - 1, name)


def tag_branch(text, tag, name):
    """The `if (!strcmp(x, "TAG")) {...}` branch of a tag reader's text (an `else if` with its `else`)."""
    found = list(re.finditer(rf'^[^\n]*\bif\s*\(\s*!\s*strcmp\s*\(\s*\w+\s*,\s*"{re.escape(tag)}"\s*\)\s*\)\s*\{{',
                             text, re.M))
    if len(found) != 1:
        raise GuardError(f"{name}: {len(found)} branches for the tag (one expected)")
    return block(text, found[0].start(), found[0].end() - 1, name)


def case_block(text, label, name):
    """`case LABEL:` up to the `break;` that ends it, at the case's own brace depth (not one in a nested block). That
    break; must be followed by the next case, default or the switch's closing brace: one of an unbraced loop or `if`
    (`while (a) if (b) break;`) is refused, not taken for the case's end."""
    found = list(re.finditer(rf"^[^\n]*\bcase\s+{re.escape(label)}\s*:", text, re.M))
    if len(found) != 1:
        raise GuardError(f"{name}: {len(found)} such cases (one expected)")
    depth, i = 0, found[0].end()
    while True:
        t = TOKEN.search(text, i)
        if not t or depth < 0:
            raise GuardError(f"{name}: no break; ends the case")
        if t.group() == "{":
            depth += 1
        elif t.group() == "}":
            depth -= 1
        elif depth == 0 and t.group().startswith("break"):
            if not CASE_END.match(text, t.end()):
                raise GuardError(f"{name}: a break; at the case's depth is followed by more code (an unbraced loop or "
                                 "if's break?)")
            return text[found[0].start():t.end()]
        i = t.end()


def block(text, start, brace, name):
    """text[start:] up to the brace closing the one at `brace`."""
    depth, i = 0, brace
    while True:
        t = TOKEN.search(text, i)
        if not t:
            raise GuardError(f"{name} never closes")
        if t.group() == "{":
            depth += 1
        elif t.group() == "}":
            depth -= 1
            if depth == 0:
                return text[start:t.end()]
        i = t.end()


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def firmware_commit(directory):
    r = subprocess.run(["git", "-C", str(directory), "rev-parse", "--short=9", "HEAD"], capture_output=True, text=True)
    return r.stdout.strip() or "unknown"


def check_copy(name, firmware, update):
    """Check one of COPIES against the firmware at `firmware` (or store its hashes)."""
    copy = COPIES[name]
    hashes = ROOT / copy["hashes"]
    try:
        texts = {source: (firmware / source).read_text() for source in {s for s, _ in copy["follows"]}}
        now = {function: digest(function_text(texts[source], function)) for source, function in copy["follows"]}
    except (OSError, GuardError) as e:
        print(f"startup_guard: {name}: {e}", file=sys.stderr)
        return 1
    if update:
        note = {"note": copy["note"]} if "note" in copy else {}
        hashes.write_text(json.dumps({**now, "checked_at_firmware": firmware_commit(firmware), **note}, indent=2)
                          + "\n")
        print(f"startup_guard: stored hashes in {hashes}")
        return 0
    stored = json.loads(hashes.read_text()) if hashes.exists() else {}
    changed = [f"{function} ({source})" for source, function in copy["follows"]
               if stored.get(function) != now[function]]
    if changed:
        print(f"startup_guard: {', '.join(changed)} changed since the host copy was checked (at firmware "
              f"{stored.get('checked_at_firmware', '?')}). Compare the host copy ({copy['host']}) with the new text, "
              f"fix it, then run tools/startup_guard.py --copy {name} --update"
              + (f" --firmware-dir {firmware}" if firmware != FIRMWARE else "") + ".", file=sys.stderr)
        return 1
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--source", type=Path, default=SOURCE)
    ap.add_argument("--hashes", type=Path, default=HASHES)
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--function", action="append", help="a function the copy follows (default: the startup ones)")
    ap.add_argument("--host", default=HOST_INIT, help="the host copy, for the message")
    ap.add_argument("--copy", choices=sorted(COPIES), help="check one of the small host copies (COPIES)")
    ap.add_argument("--firmware-dir", type=Path, default=FIRMWARE, help="the firmware checkout, for --copy")
    a = ap.parse_args(argv)
    if a.copy:
        return check_copy(a.copy, a.firmware_dir, a.update)
    functions = a.function or FUNCTIONS
    try:
        text = a.source.read_text()
        now = {name: digest(function_text(text, name)) for name in functions}
    except (OSError, GuardError) as e:
        print(f"startup_guard: {e}", file=sys.stderr)
        return 1
    if a.update:
        a.hashes.write_text(json.dumps({**now, "checked_at_firmware": firmware_commit(a.source.parent)}, indent=2)
                            + "\n")
        print(f"startup_guard: stored hashes in {a.hashes}")
        return 0
    stored = json.loads(a.hashes.read_text()) if a.hashes.exists() else {}
    changed = [name for name in functions if stored.get(name) != now[name]]
    if changed:
        update = "tools/startup_guard.py --update" if a.function is None else \
            f"tools/startup_guard.py --source {a.source} --hashes {a.hashes} " + \
            " ".join(f"--function {f}" for f in functions) + f" --host '{a.host}' --update"
        print(f"startup_guard: {', '.join(changed)} changed in {a.source} since the host copy was checked "
              f"(at firmware {stored.get('checked_at_firmware', '?')}). Compare the host copy ({a.host}) "
              f"with the new text, fix it, then run {update}.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
