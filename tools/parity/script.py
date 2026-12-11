"""The test-port script per preset (spec §9.1), and the preset files it needs.

A script is a list of test-port lines (seam S6): one "load synth|kit PATH" line, then the notes as "midi" lines on
MIDI follow's channel A (channel 16, under "hold midi_setup", which the driver sends once per session) with "wait"
lines between them. Both sides run the same text: delugemu through the DIN test port, the Engine through the inject
route (`deluge-engine render --script`). The audio starts when the first line after the load goes in and lasts as
long as the waits after it.

The session holds the test port's sample clock (seam S8, "hold sample_clock"): the audio routine takes the play
lines at the start of a render window, a "wait" lasts exactly ms * 44.1 samples (rounded half up, wait_samples()),
and the "report sample" after the lead-in sends "sample_timer sample=N", the sample the first note starts on (the
stamp). Both sides send theirs, so a capture knows its notes to the sample.

Note names follow the Deluge's display, where C3 is MIDI note 60 (as preset_emu.py's NOTE).
"""

import hashlib
import re
import xml.etree.ElementTree as ET
from pathlib import Path

# Bump when the script or the way either side captures it changes: it is part of the Reference cache key.
# 2: cpu_direness sampled every 100 ms of the capture, not every second (a Reference judged at 1 s may hide one).
# 3: sampled on a fixed 50 ms grid, with the longest request-to-reply span recorded and held to 125 ms.
# 4: the Reference waits for silence before each capture (the last preset's tail ran into the lead-in).
# 5: one delugemu boot per preset (state outlived a preset in a shared boot, even after silence).
# 6: the silence wait comes before the load (after it, it moved free-running LFOs' phase at the first note).
# 7: the Reference records the firmware's sample timer as its play lines go in (the Engine starts there).
# 8: the start sample's state request and the play lines' injects are inside the direness sampling (a request
#    between injects whenever 50 ms have passed), so no span from the capture's start goes unmeasured.
# 9: every exchange's reply read in its own step (a 5 ms read missed about half: References didn't repeat), the play
#    lines at a virtual time set by the load's ms=, and the start sample read with the first play line.
# 10: the sample clock (seam S8): "hold sample_clock" in the session, "report sample" after the lead-in, and the start
#    sample from that stamp (exact) rather than from a state read as the first play line was queued.
SCRIPT_VERSION = 10

FOLLOW_ON, FOLLOW_OFF = 0x9F, 0x8F  # MIDI follow's channel A under "hold midi_setup": channel 16
VELOCITY = 100
OFF_VELOCITY = 0x40
KIT_ROOT = 36  # the drum "hold midi_setup" puts on note 36 is the Kit's first
LEAD_IN_MS = 500  # silence before the first note: the onset aligner needs a quiet floor
CALIBRATION_SHIFT_MS = 37  # spec §9.1: the second Reference starts 37 ms later (its own cache entry)
RELEASE_MS = 1500
SONGFX_TAIL_MS = 4000  # E18 (song FX): the song FX tier's last wait, 4 s after the last note-off, for the FX tail
SESSION_LINES = ("hold midi_setup", "hold sample_clock")  # once per boot, before any script
REPORT_SAMPLE = "report sample"  # seam S8: "sample_timer sample=N", the sample the next midi line starts its note on
SAMPLE_RATE = 44100

NOTE_NAMES = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def note_number(name):
    """MIDI note of a Deluge note name: C3 = 60, C-2 = 0."""
    m = re.fullmatch(r"([A-G])([#b]?)(-?\d+)", name)
    if not m:
        raise ValueError(f"bad note name {name!r}")
    n = NOTE_NAMES[m.group(1)] + {"": 0, "#": 1, "b": -1}[m.group(2)] + 12 * (int(m.group(3)) + 2)
    if not 0 <= n <= 127:
        raise ValueError(f"note {name!r} out of range")
    return n


# Spec §9.1: C2 for 1 s, C4 for 1 s, then C3, E3 and G3 together for 2 s, each followed by 1.5 s of release.
SYNTH_STEPS = ((("C2",), 1000), (("C4",), 1000), (("C3", "E3", "G3"), 2000))
KIT_DRUMS = 8  # a Kit plays each of its first 8 drums once,
KIT_SPACING_MS = 500  # 0.5 s apart
KIT_HOLD_MS = 250  # of the 0.5 s, the note is held this long


def midi_line(status, note, velocity):
    return f"midi {status:02x} {note:02x} {velocity:02x}"


def synth_lines(lead_in_ms=LEAD_IN_MS, tail_ms=None):
    """`tail_ms`: the last release wait, after the last note-off (RELEASE_MS when None)."""
    lines = [f"wait {lead_in_ms}", REPORT_SAMPLE]
    for i, (names, held_ms) in enumerate(SYNTH_STEPS):
        notes = [note_number(n) for n in names]
        lines += [midi_line(FOLLOW_ON, n, VELOCITY) for n in notes]
        lines.append(f"wait {held_ms}")
        lines += [midi_line(FOLLOW_OFF, n, OFF_VELOCITY) for n in notes]
        last = i == len(SYNTH_STEPS) - 1
        lines.append(f"wait {tail_ms if last and tail_ms is not None else RELEASE_MS}")
    return lines


def kit_lines(drums, lead_in_ms=LEAD_IN_MS, tail_ms=None):
    lines = [f"wait {lead_in_ms}", REPORT_SAMPLE]
    for i in range(drums):
        note = KIT_ROOT + i
        lines += [midi_line(FOLLOW_ON, note, VELOCITY), f"wait {KIT_HOLD_MS}",
                  midi_line(FOLLOW_OFF, note, OFF_VELOCITY), f"wait {KIT_SPACING_MS - KIT_HOLD_MS}"]
    lines.append(f"wait {RELEASE_MS if tail_ms is None else tail_ms}")
    return lines


def kit_drum_count(xml_bytes):
    """How many drums the Kit file has (its soundSources' children), or None if it doesn't parse."""
    try:
        text = xml_bytes.decode("utf-8", errors="replace")
        # Deluge files can have several top-level elements (firmwareVersion, then kit): wrap them.
        text = re.sub(r"<\?xml[^>]*\?>", "", text, count=1)
        root = ET.fromstring("<r>" + text + "</r>")
    except ET.ParseError:
        return None
    sources = root.find("kit/soundSources")
    return None if sources is None else len(list(sources))


def preset_kind(card_path):
    return "kit" if card_path.replace("\\", "/").lstrip("/").upper().startswith("KITS/") else "synth"


def build(kind, card_path, preset_bytes=None, calibration=False, tail_ms=None, fx_song=None):
    """The script for one preset: its load line(s), then its notes. `calibration`: the second Reference's, whose notes
    start CALIBRATION_SHIFT_MS later (spec §9.1), so its free-running oscillators and LFOs meet them elsewhere.
    `tail_ms`: the wait after the last note-off (the song FX tier's SONGFX_TAIL_MS; RELEASE_MS when None).
    `fx_song`: card path of an FX song (E37); prepends "load song PATH" before the preset load."""
    lead_in = LEAD_IN_MS + (CALIBRATION_SHIFT_MS if calibration else 0)
    if kind == "kit":
        drums = kit_drum_count(preset_bytes) if preset_bytes is not None else None
        lines = kit_lines(min(KIT_DRUMS, drums) if drums else KIT_DRUMS, lead_in, tail_ms)
    else:
        lines = synth_lines(lead_in, tail_ms)
    loads = ([f"load song {fx_song}"] if fx_song else []) + [f"load {kind} {card_path}"]
    return loads + lines


def played_ms(lines):
    """Virtual milliseconds the lines after the load take: the length of the capture."""
    return sum(int(line.split()[1]) for line in lines if line.startswith("wait "))


def wait_samples(ms):
    """The samples a "wait MS" lasts under the sample clock: ms * 44.1, rounded half up (test_port.cpp,
    startSampleWait())."""
    return (ms * (SAMPLE_RATE // 100) + 5) // 10


def lead_in_samples(lines):
    """The samples from the first play line being taken to the stamp: the waits before "report sample"."""
    play = play_lines(lines)
    if REPORT_SAMPLE not in play:
        raise ValueError("the script has no \"report sample\" line")
    return sum(wait_samples(int(line.split()[1])) for line in play[:play.index(REPORT_SAMPLE)]
               if line.startswith("wait "))


EVENT_TIME = re.compile(r"^\d+(?:\.\d+)?: ")  # delugemu's events start with their time stamp
STAMP = re.compile(r"\bsample_timer sample=(\d+)\b")


def stamp(events):
    """The sample of the first "sample_timer sample=N" event in `events` (test-port event lines, with or without
    delugemu's time stamp), or None."""
    for line in events:
        m = STAMP.search(EVENT_TIME.sub("", line, count=1))
        if m:
            return int(m.group(1))
    return None


def late_lines(events):
    """The "sample_late due=N at=N" events in `events`: a clocked line ran after its wait's due sample."""
    return [EVENT_TIME.sub("", line, count=1) for line in events if "sample_late " in line]


def load_lines(script):
    """The leading load lines (an optional "load song PATH", then "load synth|kit PATH")."""
    last = max((i for i, line in enumerate(script) if line.startswith("load ")), default=-1)
    return script[:last + 1]


def engine_lines(script):
    """The script for the Engine: without "load song", which the Engine takes via --fx-song (E37)."""
    return [line for line in script if not line.startswith("load song ")]


def play_lines(script):
    """The lines after the last load line."""
    last = max((i for i, line in enumerate(script) if line.startswith("load ")), default=-1)
    return script[last + 1:]


def text(script):
    return "\n".join(script) + "\n"


def script_hash(script):
    """The Reference cache's script key: the script text, the session lines and SCRIPT_VERSION."""
    h = hashlib.sha256()
    h.update(f"v{SCRIPT_VERSION}\n".encode())
    h.update(text(list(SESSION_LINES)).encode())
    h.update(text(script).encode())
    return h.hexdigest()


SAMPLE_REF = re.compile(r"(?:<fileName>|fileName=\")([^<\"]+)")


def referenced_files(xml_bytes):
    """Card paths of the sample files a preset names (fileName elements and attributes), in file order."""
    seen = []
    for m in SAMPLE_REF.finditer(xml_bytes.decode("utf-8", errors="replace")):
        path = m.group(1).strip().lstrip("/")
        if path and path not in seen:
            seen.append(path)
    return seen


def find_on_card(card_root, card_path):
    """The file at `card_path` under `card_root`, matched without regard to case as FAT does, or None."""
    here = Path(card_root)
    for part in card_path.replace("\\", "/").split("/"):
        if not part:
            continue
        exact = here / part
        if exact.exists():
            here = exact
            continue
        if not here.is_dir():
            return None
        match = next((p for p in here.iterdir() if p.name.lower() == part.lower()), None)
        if match is None:
            return None
        here = match
    return here if here.is_file() else None


def preset_files(card_root, card_path, sample_roots=()):
    """[(card path, local file)] for the preset and every sample it names that the card folder has, or else the first
    of `sample_roots` (other card folders, such as pack/ for the saved card's Kits, E57) that has it."""
    preset = find_on_card(card_root, card_path)
    if preset is None:
        raise FileNotFoundError(f"{card_path} is not on the card {card_root}")
    files = [(card_path, preset)]
    for ref in referenced_files(preset.read_bytes()):
        local = next((f for f in (find_on_card(root, ref) for root in (card_root, *sample_roots)) if f is not None),
                     None)
        if local is not None:
            files.append((ref, local))
    return files


def preset_hash(files):
    """The Reference cache's preset key: the preset file and the samples it names, as (card path, local file)."""
    h = hashlib.sha256()
    for card_path, local in files:
        h.update(card_path.encode() + b"\0")
        h.update(hashlib.sha256(Path(local).read_bytes()).digest())
    return h.hexdigest()
