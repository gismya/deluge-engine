"""Kit Parity (spec-v2 §13.8, E57): the generated CC0 Kits the re-save gate runs on, and the Kit edit session.

pack/ has no Kits, so the gate runs on Kits this module writes (the orchestrator's amendment to #178): every one plays
only pack/'s generated (CC0) drum samples, written here from scratch, never from a factory Kit. With the hand-written
E52 Kit (tests/fixtures/cc0-kit) they go on the card tools/cc0_card.py makes, under GENERATED_FOLDER:

- CC0 EVERY DRUM: one sample drum per CC0 drum sample, in path order, each with the same plain settings.
- CC0 SHAPED: sample drums with a setting each a Kit drum can change (cut, once and loop, reversed, a zone in
  samples (a file from 2.1 on ignores one in milliseconds, SampleHolderForVoice), transpose and cents, mono and
  choke, filters, a sidechain send, an LFO and cables), a two-oscillator synth drum, and Kit FX (filters, EQ, delay,
  reverb, Mod-FX, bitcrush).
- CC0 MIXED KINDS: sound drums with a gate drum and a MIDI drum between them, a selected drum, and the Kit
  arpeggiator's stored params (spec-v2 §13.1: i counts every drum, whatever its kind).

The writer (the firmware's, through the Engine's Editor) rewrites them in its own form, so a generated Kit is only
the gate's input: the gate compares the Engine's first save with its second. `expected_in_first_save` lists what
each Kit sets that a first save must still hold, so a tag the reader ignores shows up as a failure, not as a pass on
a plainer Kit.
"""

from pathlib import Path

from tools import cc0_card
from tools.parity import driver, firmware

ROOT = driver.ROOT
KIT_FIXTURE = ROOT / "tests" / "fixtures" / "cc0-kit"  # E52's hand-written CC0 Kit (KITS/E52 CC0 KIT.XML)
GENERATED_FOLDER = "KITS/CC0"
EVERY_DRUM = f"{GENERATED_FOLDER}/CC0 EVERY DRUM.XML"
SHAPED = f"{GENERATED_FOLDER}/CC0 SHAPED.XML"
MIXED_KINDS = f"{GENERATED_FOLDER}/CC0 MIXED KINDS.XML"

# The Kit edit session (E57): Settings every CC0 Kit's first drum has (a sound drum in each), a drum cable, the drum's
# name and Kit FX, through the Editor's `edit` lines, as saved.SESSION does for a Synth.
SESSION = (
    "soundSources.0.defaultParams.lpfFrequency=0x30000000 soundSources.0.defaultParams.lpfResonance=0x20000000",
    "soundSources.0.defaultParams.envelope1.decay=0x10000000 "
    "cable:velocity:soundSources.0.defaultParams.lpfFrequency=0x20000000",
    'soundSources.0.name="EDITED" defaultParams.lpf.frequency=0x50000000 defaultParams.pan=0x10000000',
)
# What SESSION leaves in a save, as the writer writes it (attributes on the drum's and the Kit's elements).
SESSION_MARKS = (
    rb'name="EDITED"',
    rb'lpfFrequency="0x30000000"',
    rb'lpfResonance="0x20000000"',
    rb'<envelope1\b[^>]*\bdecay="0x10000000"',
    rb'<patchCable\s+source="velocity"\s+destination="lpfFrequency"[^>]*\bamount="0x20000000"',
)

# A sample drum's plain settings: E52's fixture's (poly, the low-pass open, a long decay, full sustain).
PLAIN_PARAMS = (
    ("oscAVolume", "0x7FFFFFFF"), ("oscBVolume", "0x80000000"), ("noiseVolume", "0x80000000"),
    ("volume", "0x3851EB64"), ("lpfFrequency", "0x7FFFFFFF"), ("lpfResonance", "0x80000000"),
    ("hpfFrequency", "0x80000000"),
)
PLAIN_ENVELOPE = (("attack", "0x80000000"), ("decay", "0xE6666654"), ("sustain", "0x7FFFFFFF"),
                  ("release", "0x80000000"))


def drum_samples(pack=None):
    """pack/'s CC0 drum samples (LICENSES.md's "Generated files" under SAMPLES/DRUMS/), in path order."""
    pack = Path(pack) if pack else firmware.firmware_dir() / "pack"
    return sorted(p for p in cc0_card.cc0_files((pack / "LICENSES.md").read_text())
                  if p.upper().startswith("SAMPLES/DRUMS/") and p.lower().endswith(".wav"))


def _tags(pairs, indent):
    out = []
    for name, value in pairs:
        if isinstance(value, (tuple, list)):
            out += [f"{indent}<{name}>", *_tags(value, indent + "\t"), f"{indent}</{name}>"]
        else:
            out.append(f"{indent}<{name}>{value}</{name}>")
    return out


def sample_osc(path, *extra):
    return (("type", "sample"), ("fileName", path), *extra)


def sound_drum(name, osc1, *, osc2=(), polyphonic="poly", params=(), envelope=(), cables=(), extra=()):
    """A `<sound>` drum: `params` and `envelope` override PLAIN_PARAMS and PLAIN_ENVELOPE by name (and add more);
    `cables` are (source, destination, amount); `extra` are more tags of the drum, after its mode."""
    merged = dict(PLAIN_PARAMS)
    merged.update(params)
    env = dict(PLAIN_ENVELOPE)
    env.update(envelope)
    default = list(merged.items()) + [("envelope1", tuple(env.items()))]
    if cables:
        default.append(("patchCables", tuple(("patchCable", (("source", s), ("destination", d), ("amount", a)))
                                             for s, d, a in cables)))
    body = [("name", name), ("osc1", tuple(osc1))] + ([("osc2", tuple(osc2))] if osc2 else [])
    body += [("polyphonic", polyphonic), ("mode", "subtractive"), ("lpfMode", "24dB"), *extra,
             ("defaultParams", tuple(default))]
    return ("sound", tuple(body))


def kit_xml(drums, *, kit_tags=(), kit_params=(("volume", "0x3851EB64"),), after=()):
    """A Kit file: `kit_tags` before its defaultParams (the Kit FX's own settings), `kit_params` its unpatched params,
    the drums, then `after` (such as selectedDrumIndex)."""
    body = [*kit_tags, ("defaultParams", tuple(kit_params)), ("soundSources", tuple(drums)), *after]
    lines = ['<?xml version="1.0" encoding="UTF-8"?>', "<firmwareVersion>c1.3.0</firmwareVersion>",
             *_tags([("kit", tuple(body))], "")]
    return ("\n".join(lines) + "\n").encode()


def drum_name(path):
    return Path(path).stem.removeprefix("GEN ").upper()


def every_drum(samples):
    return kit_xml([sound_drum(drum_name(p), sample_osc(p, ("loopMode", 1))) for p in samples])


def _pick(samples, stem):
    found = [p for p in samples if Path(p).stem == stem]
    if not found:
        raise SystemExit(f"pack/ has no CC0 drum sample {stem!r}: tools/parity/kits.py needs it")
    return found[0]


def shaped(samples):
    s = lambda stem: _pick(samples, stem)  # noqa: E731
    drums = [
        sound_drum("THUD", sample_osc(s("GEN Mallet 3"), ("transpose", -5), ("loopMode", 0)),
                   params=(("lpfFrequency", "0x20000000"), ("lpfResonance", "0x10000000")),
                   envelope=(("decay", "0x00000000"), ("sustain", "0x80000000"))),
        sound_drum("BRUSH REV", sample_osc(s("GEN Brush 1"), ("loopMode", 1), ("reversed", 1)),
                   params=(("hpfFrequency", "0xC0000000"), ("hpfResonance", "0x20000000"), ("pan", "0x20000000"))),
        sound_drum("CLAP CUT", sample_osc(s("GEN Clap 2"), ("loopMode", 1),
                                         ("zone", (("startSamplePos", 529), ("endSamplePos", 10584)))),
                   polyphonic="mono", extra=(("sideChainSend", 1073741824),)),
        sound_drum("RIDE CHOKE", sample_osc(s("GEN Ride 2"), ("cents", 30), ("loopMode", 1)), polyphonic="choke",
                   cables=(("velocity", "volume", "0x3FFFFFE8"), ("note", "lpfFrequency", "0x20000000"))),
        sound_drum("SYNTH TOM", (("type", "sine"), ("transpose", 0), ("retrigPhase", 0)),
                   osc2=(("type", "triangle"), ("transpose", 12), ("retrigPhase", 0)),
                   params=(("oscBVolume", "0x00000000"), ("lpfFrequency", "0x40000000")),
                   envelope=(("decay", "0xF0000000"), ("sustain", "0x80000000"), ("release", "0xD0000000")),
                   cables=(("envelope2", "pitch", "0x08000000"),)),
        sound_drum("PING LOOP", sample_osc(s("GEN Ping 1"), ("loopMode", 2)),
                   params=(("delayRate", "0x00000000"), ("delayFeedback", "0xC0000000"),
                           ("reverbAmount", "0xA0000000")),
                   envelope=(("release", "0xE0000000"),)),
        sound_drum("WOOD CHORUS", sample_osc(s("GEN Wood 2"), ("loopMode", 1)),
                   params=(("modFXRate", "0x10000000"), ("modFXDepth", "0x20000000")),
                   extra=(("modFXType", "chorus"),)),
        sound_drum("PING LFO", sample_osc(s("GEN Ping 2"), ("loopMode", 1)),
                   extra=(("lfo1", (("type", "triangle"), ("syncLevel", 0))),),
                   params=(("lfo1Rate", "0x10000000"),), cables=(("lfo1", "pan", "0x20000000"),)),
    ]
    kit_tags = (("lpfMode", "12dB"), ("modFXType", "flanger"))
    kit_params = (("volume", "0x3851EB64"), ("pan", "0xF0000000"), ("reverbAmount", "0x90000000"),
                  ("delay", (("rate", "0x00000000"), ("feedback", "0xB0000000"))),
                  ("lpf", (("frequency", "0x40000000"), ("resonance", "0x10000000"))),
                  ("hpf", (("frequency", "0x90000000"), ("resonance", "0x80000000"))),
                  ("modFXDepth", "0x10000000"), ("modFXRate", "0xE0000000"), ("bitCrush", "0x90000000"),
                  ("equalizer", (("bass", "0x10000000"), ("treble", "0xF0000000"), ("bassFrequency", "0x00000000"),
                                 ("trebleFrequency", "0x00000000"))))
    return kit_xml(drums, kit_tags=kit_tags, kit_params=kit_params)


def mixed_kinds(samples):
    s = lambda stem: _pick(samples, stem)  # noqa: E731
    drums = [
        sound_drum("CLAP", sample_osc(s("GEN Clap 1"), ("loopMode", 1))),
        ("gateOutput", (("channel", 2),)),
        sound_drum("WOOD", sample_osc(s("GEN Wood 1"), ("loopMode", 1))),
        ("midiOutput", (("name", "MIDI"), ("channel", 3), ("note", 60))),
        sound_drum("MALLET", sample_osc(s("GEN Mallet 1"), ("loopMode", 1))),
    ]
    kit_params = (("volume", "0x3851EB64"), ("arpeggiatorRate", "0x10000000"), ("arpeggiatorGate", "0xE0000000"))
    return kit_xml(drums, kit_params=kit_params, after=(("selectedDrumIndex", 2),))


def generated_kits(pack=None):
    """{card path: bytes} of the generated CC0 Kits."""
    samples = drum_samples(pack)
    return {EVERY_DRUM: every_drum(samples), SHAPED: shaped(samples), MIXED_KINDS: mixed_kinds(samples)}


# What each generated Kit sets that the Engine's first save must still hold (regexes over the writer's form), so a tag
# the reader drops fails the gate's test rather than passing on a plainer Kit.
def expected_in_first_save():
    return {
        EVERY_DRUM: (rb'fileName="SAMPLES/DRUMS/Other/GEN Ping 2\.wav"',),
        SHAPED: (rb'reversed="1"', rb'loopMode="0"', rb'loopMode="2"', rb'transpose="-5"', rb'cents="30"',
                 rb'polyphonic="mono"', rb'polyphonic="choke"', rb'sideChainSend="1073741824"',
                 rb'startSamplePos="529"', rb'endSamplePos="10584"', rb'type="triangle"', rb'retrigPhase="0"',
                 rb'source="envelope2"', rb'source="lfo1"', rb'modFXType="chorus"', rb'modFXType="flanger"',
                 rb'bitCrush="0x90000000"', rb'<delay\b[^>]*\bfeedback="0xB0000000"'),
        MIXED_KINDS: (rb'<gateOutput\b[^>]*\bchannel="2"', rb'<midiOutput\b[^>]*\bchannel="3"',
                      rb'<selectedDrumIndex>2</selectedDrumIndex>', rb'arpeggiatorGate="0xE0000000"'),
    }


def fixture_kits():
    """The hand-written CC0 Kit(s) of tests/fixtures/cc0-kit, as card paths."""
    return sorted(p.relative_to(KIT_FIXTURE).as_posix() for p in (KIT_FIXTURE / "KITS").rglob("*")
                  if p.suffix.upper() == ".XML")


def cc0_kits(pack=None):
    """Every CC0 Kit the gate runs on in CI: the hand-written fixture's, then the generated ones (card paths)."""
    return fixture_kits() + sorted(generated_kits(pack))


def make_card(out, pack=None):
    """A card folder of pack/'s CC0 files (tools/cc0_card.py), the E52 Kit fixture and the generated Kits."""
    pack = Path(pack) if pack else firmware.firmware_dir() / "pack"
    cc0_card.make_card(pack, out, extras=[KIT_FIXTURE])
    for card_path, data in generated_kits(pack).items():
        dest = Path(out) / card_path
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data)
    return Path(out)
