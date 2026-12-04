"""The FX song (E36, #131, spec §5): a Setup, or a single preset, plays under a song file's Song FX and tempo.

    DELUGE_ENGINE_BUILD=build/release python3 -m unittest tests/setup/test_fx_song.py

The card is a copy of CC0 firmware/pack/ with tests/fixtures/fx-song's SONGS/FX SONG.XML (hand-written, CC0: its
LICENSES.md lists its Song FX) and two songs written here: one with no song-level tag, one from before firmware 1.2.
Renders compare levels, not samples (spec §5), except a render against itself, which must repeat byte for byte.
"""

import math
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from tests.core.test_engine import make_cc0_card_with_kit
from tests.setup.test_setup import build_dir, engine_binary, read_wav24, write_midi

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "tests/fixtures/fx-song"
FX_SONG = "SONGS/FX SONG.XML"
SINE = "SYNTHS/GENERATIVE/GEN Sine Sub.XML"
DUB = "SYNTHS/GENERATIVE/GEN Dub Sub.XML"
SR = 44100
RENDER_TIMEOUT_S = 180
TEST_TIMEOUT_S = 300
START_SAMPLE = 22050

# A song file with no song-level tag at all: everything stays as the blank song has it (but the reverb model, which
# Song::readFromFile sets to Freeverb before it reads, for files from before the models).
EMPTY_SONG_XML = """<?xml version="1.0" encoding="UTF-8"?>
<song>
</song>
"""

# A song from firmware 1.1: no reverb model, and an open LPF with 50 % resonance, which Song::readFromFile puts back to
# 0 for files older than 1.2 (GlobalEffectable::compensateVolumeForResonance).
OLD_SONG_XML = """<?xml version="1.0" encoding="UTF-8"?>
<song
\tfirmwareVersion="1.1.0"
\ttimePerTimerTick="229"
\tinputTickMagnitude="2">
\t<reverb
\t\troomSize="1073741824"
\t\tdampening="1546188288"
\t\twidth="2147483647"
\t\tpan="0" />
\t<songParams
\t\treverbAmount="0x80000000"
\t\tvolume="0x00000000">
\t\t<lpf
\t\t\tfrequency="0x7FFFFFFF"
\t\t\tresonance="0x00000000" />
\t</songParams>
\t<instruments>
\t</instruments>
</song>
"""


def make_fx_song_card(dst: Path):
    """pack/ with the CC0 Kit (tests/core), the fixture FX song, and the empty and old songs."""
    make_cc0_card_with_kit(dst)
    songs = dst / "SONGS"
    songs.mkdir(exist_ok=True)
    shutil.copy(FIXTURE / FX_SONG, songs / "FX SONG.XML")
    (songs / "EMPTY.XML").write_text(EMPTY_SONG_XML, encoding="utf-8")
    (songs / "OLD.XML").write_text(OLD_SONG_XML, encoding="utf-8")


class EngineApiFxSongTests(unittest.TestCase):
    """tests/setup/test_setup.cpp --fx-song: the Song FX the Engine reads, and the blank defaults it puts back."""

    def test_engine_api(self):
        with tempfile.TemporaryDirectory(prefix="deluge-fx-song-api-") as tmp:
            card = Path(tmp) / "card"
            make_fx_song_card(card)
            r = subprocess.run([str(build_dir() / "test_setup"), "--fx-song", str(card), tmp], capture_output=True,
                               text=True, timeout=TEST_TIMEOUT_S)
            self.assertEqual(r.returncode, 0, r.stderr[-4000:])
