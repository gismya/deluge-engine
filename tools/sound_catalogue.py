#!/usr/bin/env python3
"""Generate the settings catalogue (spec-v2 §4) from the firmware source.

    python3 tools/sound_catalogue.py                  write the four tables
    python3 tools/sound_catalogue.py --check          exit 1 if a firmware input or a class changed, or the tables are stale
    python3 tools/sound_catalogue.py --firmware-dir DIR --out-dir DIR    read another checkout / write elsewhere (tests)

It writes, under --out-dir (the repo by default), four committed files:

- catalogue/sound-menu.json        the catalogue (schema below);
- gui/lib/catalogue/catalogue.g.dart  the GUI's table (G20);
- engine/edit/catalogue.g.inc      the Engine's table (E42, E43): each name with its route, the param ID or the
                                   menu-item global declared `extern` with its class, so the compiler checks both;
- engine/cli/display.g.inc         the agent CLI's display table (E59, spec-v2 §14.1): each Setting's display kind,
                                   ranges, display map and table, and options, so `get` and `set` show and take values
                                   as the Deluge shows them (gui/lib/catalogue/values.dart's scaling).

What it reads (under the firmware checkout; nothing is copied into this repo, the tables are data):

- the Sound menu from soundEditorRootMenu and the Kit FX menu from soundEditorRootMenuKitGlobalFX (E52); the Kit's
  param names from GlobalEffectable::writeParamAttributesToFile and writeParamTagsToFile;
- the menu items and their child lists: src/deluge/gui/ui/menus.cpp, src/deluge/gui/menu_item/generate/g_menus.inc,
  and the three DX7 items in gui/menu_item/dx/*.cpp; the shortcut pads: paramShortcutsForSounds and
  paramShortcutsForSoundsSecondLayer (menus.cpp), modSourceShortcuts and modSourceShortcutsSecondLayer
  (gui/ui/sound_editor.cpp);
- display names: src/deluge/gui/l10n/english.json; option labels: each class's getOptions();
- param IDs: the enums in modulation/params/param.h; `<patchCable>` names: paramNameForFileConst() in param.cpp;
  preset names of params: the writeParamAsAttribute() calls in Sound::writeParamsToFile and ModControllableAudio;
- stored strings of enums: the *ToString functions and EnumStringMaps (util/functions.cpp, filter_config.cpp,
  global_effectable.cpp getModNames);
- which cables the firmware refuses: Sound::maySourcePatchToParam (processing/sound/sound.cpp), the Volume reroute
  in gui/menu_item/patch_cable_strength/regular.cpp, and readPatchCablesFromFile (patch_cable_set.cpp);
- the preset writers (sound.cpp, mod_controllable_audio.cpp, arpeggiator.cpp), to check every field name is one the
  writer writes.

What is hand-kept: CLASSES below, one entry per menu-item class: where the class stores its value, the Setting names
it gives, range and display scaling, "shown when" (a reading of isRelevant(), checked against the firmware by E43),
and the hidden reason; for a Kit (E52), `scope` (`kit_row`: a drum's item only, `kit_fx`: Kit FX only), `kit_drum`
(False: a drum hides it) and `kit_fx` (False: Kit FX never shows it; a dict: what differs there). Every class the
Synth tree reaches must have an entry or the run fails. Each class's source is
hashed, as is every other file read, so --check fails after a pin move that touches any of them: re-read the classes
it names, update CLASSES, regenerate, review the diff. The cable rules are hand-read too (CABLE_RULE_TEXT): the run
fails when maySourcePatchToParam has a case or a condition the table doesn't know.

catalogue/sound-menu.json, the schema (schema 1):

- `settings[]`: every Setting (spec-v2 §4.2), one value the preset file stores, in menu order:
  - `name`: the Setting's name (§5.3): its path below `<sound>`, dot-separated. Compound Settings and the items not in
    the preset have names of their own (below).
  - `label`, `menu_path` (list of menu names from the root), `menu_paths` (all the paths, when the menu reaches the
    item twice), `menu_item` `{var, class, namespace, decl}`: the firmware global and its C++ class.
  - `stored_in`: `patched`, `unpatched` (params), `cable` (a fixed cable shown as a row), `sound`, `source`, `mca`
    (ModControllableAudio), `arp` (ArpeggiatorSettings), `dx7`, `song`, `clip` (the last two: not in the preset).
  - `param`: the param's enum name for params; `patch_cable_name`: the `<patchCable>` destination name where it
    differs from the name's last part; `cable`: `{source, destination}` for a cable row (destination is a protocol
    name from `cable_destinations`); `stores`: the file values a compound Setting stands for.
  - `value_type`: `number` (an integer, as the file stores it) or `text` (the file's string, or a compound text).
  - `range`: `[min, max]` of the stored value where it's a plain integer range (a `display_map` key is a stored
    value too, even outside it); `display_range`: `[min, max]` of the value the menu shows; `display_map`: stored
    value → shown value where the menu shows another (Max Voices: 127 → 0). `display`, the Deluge's scaling from
    stored to shown:
    - `std50`: int32 → 0..50; `std50_named`: std50, and the menu shows the name of option 0..50 (`options[i]`,
      whose `value` is the stored value the menu writes for i), not the number (the arp rhythm's patterns);
      `half50`: 0..INT32_MAX → 0..50; `pan25`: int32 → -25..25; `cable`: the cable amount
      → -5000..5000; `semitones`, `cents`, `int`: as stored; `enum`, `toggle`: an option; `text`: a string;
    - `knob128`: stored >> 24 (0..128; the menu writes its 128 as 127 << 24, Blend as ONE_Q31);
    - `phase`: (uint32)stored / 11930464 degrees, with -1 (off) shown as -1. The file holds the firmware's uint32_t
      as a signed int32, so past 180 degrees it's negative (270 degrees is -1073742016);
    - `midi_channel`: stored + 1, with 255 (off) shown as 0;
    - `rate_table`: the index of the table entry nearest the stored value; `display_table` lists the entries,
      shifted as the file stores them (entry i is what the menu's i stores);
    - `sync`: a compound text (below), or an index into the sync options the Engine reports.
  - `options`: `[{value, label}]` for choices: `value` is what the file stores. Missing where the firmware builds
    them at run time (syncs); the Engine reports the options of the moment anyway (§5.5).
  - `shown`, `hidden_reason`: when the item shows (a reading of isRelevant()) and why it's hidden otherwise.
    `shown_if`: the same as a Python expression (SHOWN_IF below has its names; null for the items not in the preset),
    which tests/edit/test_menu_route.py holds against the firmware's isRelevant() (E43, spec-v2 §4.3). The Engine
    reports visibility from the firmware at run time; these are documentation and that test.
  - `source`: the oscillator or modulator the item belongs to, 0 or 1 (isRelevant()'s whichThing and
    SoundEditor::setup()'s source index); `entered_through`: the item whose select press opens this one's menu, for
    the items reached only that way (the DX7 items, through the oscillator type).
  - `changes_shown`: another Setting's `shown_if` reads it, so an edit applies it first (spec-v2 §5.4's first pass).
  - `route`: `patched`, `unpatched`, `cable`, `menu`, `loop_point` (E53: a sample marker, set on the oscillator's
    SampleHolder as the marker editor does), `sample_file` (E53: the oscillator's file, loaded as the sample browser
    loads it; also its read-only range count) or `dx7` (E54: a DX7 voice parameter, set as the DX7 parameter
    editor sets it, or the engine mode as its menu sets it); `read_only` and `read_only_reason` for a Setting no
    route sets (yet). `per_name` in CLASSES: what differs for one of a class's names.
  - `roll_area`: `oscillators`, `filter`, `envelopes`, `modulation`, `fx` (§8.5), or null: no area roll draws it.
    The null ones are what §8.2 fixes (volume, synth mode, voice mode and polyphony, the arp), the rest of Master,
    Voice, Arpeggiator, Randomizer and MIDI, and the items not in the preset. `modulation` is the LFOs and every
    cable row (ducking too); unison is `oscillators`. `cuts_voices` (§4.2);
    `pad`: `{x, y, layer}` on the shortcut grid (x 0-15 from the left, y 0-7 from the bottom, layer 1 or 2);
    `not_in_preset`; `note`: why the item is odd, where it is.
  - The 15 items not in the preset (`song.*`, `clip.*`) are never saved, so they follow one rule: their value is the
    menu's own value, a number; `range` equals `display_range`, and options are the menu's indexes.
  - `in_kit_drum`: false for a Setting only a Synth shows; a Kit drum hides it with the reason KIT_DRUM_HIDDEN.
- `kit_row_settings[]` (E52, spec-v2 §13.1): the Settings only a Kit drum has, as `settings[]` holds them: the 5
  Kit-row items (`stored_in` `arp` or `sound`) and the drum's name (`name`, `stored_in` `drum`, `route`
  `drum_name`: the Engine sets Drum::drumName, which Drum::writeDrumTagsToFile writes, not the rename action). In a
  Kit a drum's Setting is `soundSources.<i>.<name>`, for these and `settings[]` alike. `replaces`: a kit-row Setting
  named like a sound Setting takes its place in a drum (the Note mode, whose drum item offers the drum modes only).
- `kit_fx_settings[]` (E52): the Kit's own Settings, from the Kit FX menu (soundEditorRootMenuKitGlobalFX), named as
  the Kit file names them: GlobalEffectable's writer for its unpatched params (`defaultParams.lpf.frequency`), the
  Sound's names for the shared ModControllableAudio ones. No patched params, no cables, no pads (the Kit FX grid is
  another table), no roll areas. A Kit file doesn't store the Kit arpeggiator's ArpeggiatorSettings (the clip holds
  them, as a song does): those are `clip.arpeggiator.*`, `stored_in` `clip`, `not_in_preset`. The Song's reverb items
  appear here too, `not_in_preset` as in `settings[]`. Not listed: the items the Kit FX menu never shows, whose
  isRelevant() ANDs in a Kit term false there (octaves and octave mode: not editingKitAffectEntire(); the
  randomizer's sound-only and non-Kit items), CLASSES `kit_fx=False`. `shown_if` reads the Kit's state
  (KIT_FX_SHOWN_IF_STATE: the Kit arpeggiator's mode is `clip.arpeggiator.arpMode`), and `changes_shown` follows it.
- Both Kit lists have a `shown_if` as `settings[]` does (every kit-row Setting shows always). The run reads each
  item's isRelevant() for the Kit terms it ANDs in (editingKit(), editingKitRow(), editingKitAffectEntire()) and fails
  when CLASSES' `scope`, `kit_drum` or `kit_fx` disagrees: the "shown when" test walks a Synth, where they're all
  false.
- `not_settings[]`: menu items that are not Settings, `{var, class, menu_path, reason}`.
- `cable_destinations[]`: every destination a cable can have, `{name, targets: [{param, patch_cable_name,
  sources, refused}], setting}`. A cable `source → name` means the target whose `sources` holds the source; `refused`
  are the sources the firmware never lets an edit patch there (`cable_rules.always`; a file may still hold such a
  cable). No two destinations share a name, and each (source, param) pair has one name. `setting`: the Setting whose
  menu item makes the cable, if one does.
- `cable_rules`: what the firmware refuses (§5.3): `always` (pairs refused whatever the sound's state), `when`
  (refused in some states), `dropped_on_read`, `menu_reroute`, and `unpatched_destinations` (the finding on
  fileStringToParam).
- `patch_sources[]`: `{name, id, scope, pad}`; `patched_params[]`, `unpatched_params[]`: every param with its file
  and cable names and the Settings that use it.
- `input_hashes`, `class_hashes`: what --check compares (a class's hash covers its base classes under
  gui/menu_item too). The firmware commit isn't written: a pin move that changes nothing the generator reads
  leaves the tables alone. `menus_includes`: the headers
  menus.cpp includes, in its order, which the C++ table's declarations include (the firmware's headers aren't
  self-contained).
"""

from __future__ import annotations

import argparse
import ast
import hashlib
import json
import os
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SCHEMA = 1
OUT_JSON = "catalogue/sound-menu.json"
OUT_DART = "gui/lib/catalogue/catalogue.g.dart"
OUT_INC = "engine/edit/catalogue.g.inc"
OUT_DISPLAY = "engine/cli/display.g.inc"
MENU_NS = "deluge::gui::menu_item"
PARAMS_NS = "deluge::modulation::params"

INT32_MIN, INT32_MAX = -(2**31), 2**31 - 1
CABLE_MAX = (5000 * 922337203685477) >> 32  # patch_cable_strength.cpp: menu 5000 -> the stored amount


def std50_stored(v: int) -> int:
    """computeFinalValueForStandardMenuItem (value_scaling.cpp): the stored int32 the menu writes for its 0..50."""
    if v == 50:
        return INT32_MAX
    if v == 0:
        return INT32_MIN
    return v * 85899345 - 2**31

# --------------------------------------------------------------------------------------------------------------
# Hand-kept class table.
#
# kind:     patched, unpatched (params: the name and ID come from the firmware), cable (a fixed cable shown as a row),
#           sound, source, mca, arp (fields), song, clip (not in the preset), dx7, action, other (MIDI/CV only)
# names:    the Setting names the item gives, with {n} for its index (osc/modulator/source 1-2, envelope/lfo 1-4).
#           Two names: two Settings sharing the item (§4.2). Fields only; params take theirs from the writer.
# compound: a text value made of several stored values; `stores` lists them.
# display:  see the module docstring. range: of the stored value. options/values: see `enum_*` below.
# shown:    when isRelevant() lets the item show for a Synth. hidden: the hidden_reason, for a Setting not always shown.
# not_setting: the item isn't a Setting, and why.
# --------------------------------------------------------------------------------------------------------------
P = "patched"
U = "unpatched"
SYNC_NOTE = ("one text Setting `<syncType>:<syncLevel>` with the file's values: syncType 0 even, 10 triplet, 19 dotted;"
             " syncLevel 0 off, else the file's absolute level (Song::convertSyncLevelFromInternalValueToFileValue)")


def sync(prefix, kind, *, stores=None, shown="always", hidden=None, note=SYNC_NOTE):
    return dict(kind=kind, names=[f"{prefix}.sync"], compound=True, value_type="text", display="sync",
                stores=stores or [f"{prefix}.syncType", f"{prefix}.syncLevel"], shown=shown, hidden=hidden, note=note)


CLASSES: dict[str, dict] = {
    # Master
    "SynthModeSelection": dict(kind="sound", names=["mode"], display="enum", enum_fn="synthModeToString",
                               enum_type="SynthMode", cuts_voices=True,
                               shown="both oscillators are Sine..Wavetable (not Sample, DX7 or Input)",
                               hidden="A Sample, DX7 or Input oscillator fixes the synth mode"),
    "patched_param::Integer": dict(kind=P, display="std50", shown="always"),
    "patched_param::IntegerNonFM": dict(kind=P, display="std50", shown="synthMode != FM",
                                        hidden="FM doesn't use noise"),
    "patched_param::Pan": dict(kind=P, display="pan25", shown="always"),
    "MasterTranspose": dict(kind="sound", names=["transpose", "cents"], display="cents", shown="always",
                            note="two Settings, transpose (semitones) and cents; patching it cables to cable.pitch"),
    "patch_cable_strength::Fixed": dict(kind="cable", display="cable", shown="always"),
    "sidechain::VolumeShortcut": dict(kind="cable", display="cable", shown="always"),
    # Arpeggiator
    "arpeggiator::Mode": dict(kind="arp", names=["arpeggiator.arpMode"], display="enum", enum_fn="arpModeToString",
                              enum_type="ArpMode", shown="always",
                              note="the file also writes arpeggiator.mode, an old-format copy the reader uses only "
                                   "when arpMode is missing"),
    "arpeggiator::PresetMode": dict(kind="arp", not_setting="the arp Preset: a shortcut that sets arpeggiator.arpMode, "
                                                            "noteMode and octaveMode, which are Settings (§4.2)"),
    "arpeggiator::ArpUnpatchedParam": dict(kind=U, display="std50", shown="always"),
    "arpeggiator::Sync": sync("arpeggiator", "arp"),
    "arpeggiator::Rate": dict(kind=P, display="std50", shown="always"),
    "arpeggiator::KitRate": dict(kind=U, display="std50", shown="always", scope="kit_fx",
                                 note="the Kit arpeggiator's rate: an unpatched param of the Kit (Kit FX only)"),
    "arpeggiator::Octaves": dict(kind="arp", names=["arpeggiator.numOctaves"], display="int", range=[1, 8],
                                 shown="always", kit_fx=False),
    "arpeggiator::StepRepeat": dict(kind="arp", names=["arpeggiator.stepRepeat"], display="int", range=[1, 8],
                                    shown="always"),
    "arpeggiator::OctaveMode": dict(kind="arp", names=["arpeggiator.octaveMode"], display="enum",
                                    enum_fn="arpOctaveModeToString", enum_type="ArpOctaveMode", shown="always",
                                    kit_fx=False),
    "arpeggiator::NoteMode": dict(kind="arp", names=["arpeggiator.noteMode"], display="enum",
                                  enum_fn="arpNoteModeToString", enum_type="ArpNoteMode", shown="not a Kit row",
                                  kit_drum=False, kit_fx=dict(shown="always")),
    "arpeggiator::NoteModeForDrums": dict(kind="arp", names=["arpeggiator.noteMode"], display="enum",
                                          enum_fn="arpNoteModeToString", enum_type="ArpNoteMode", scope="kit_row",
                                          shown="always",
                                          note="a Kit drum's Note mode: the Synth's item's Setting, with the drum "
                                               "modes only"),
    "arpeggiator::ChordType": dict(kind="arp", names=["arpeggiator.chordType"], display="enum",
                                   values_define=("src/deluge/util/lookuptables/lookuptables.h", "MAX_CHORD_TYPES"),
                                   scope="kit_row", shown="always",
                                   note="the chord simulator: the file stores the chord type's index"),
    "arpeggiator::Rhythm": dict(kind=U, display="std50_named", shown="always",
                                names_table=("src/deluge/modulation/arpeggiator_rhythms.h", "arpRhythmPatternNames"),
                                note="the menu's 0..50 (std50) picks a rhythm pattern; it shows the pattern's name "
                                     "(the OLED as `<index>: <name>`), from arpRhythmPatternNames"),
    "arpeggiator::SequenceLength": dict(kind=U, display="std50", shown="always"),
    "arpeggiator::ArpMpeVelocity": dict(kind="arp", names=["arpeggiator.mpeVelocity"], display="enum",
                                        enum_fn="arpMpeModSourceToString", enum_type="ArpMpeModSource",
                                        shown="always"),
    "arpeggiator::IncludeInKitArp": dict(kind="arp", names=["arpeggiator.kitArp"], display="enum", values=[0, 1],
                                         scope="kit_row", shown="always",
                                         note="the menu shows Off for a drum that allows no note tails, whatever the "
                                              "file holds, and sets only drums that allow them"),
    **{f"arpeggiator::midi_cv::{c}": dict(kind="other", not_setting="MIDI/CV clips and non-audio drums only")
       for c in ["Gate", "Rhythm", "SequenceLength", "Rate"]},
    # Randomizer
    "randomizer::RandomizerLock": dict(kind="arp", names=["arpeggiator.randomizerLock"], display="toggle",
                                       shown="always"),
    "randomizer::RandomizerUnpatchedParam": dict(kind=U, display="std50",
                                                 shown="Velocity spread, Note and Reverse probability: always; "
                                                       "the rest: arp on",
                                                 hidden="Only does something with the arpeggiator on"),
    "randomizer::RandomizerSoundOnlyUnpatchedParam": dict(kind=U, display="std50", shown="arp on",
                                                          hidden="Only does something with the arpeggiator on",
                                                          kit_fx=False),
    "randomizer::RandomizerNonKitSoundUnpatchedParam": dict(kind=U, display="std50", shown="arp on, not in a Kit",
                                                            hidden="Only does something with the arpeggiator on",
                                                            kit_drum=False, kit_fx=False),
    **{f"randomizer::midi_cv::{c}": dict(kind="other", not_setting="MIDI/CV clips and MIDI drum rows only")
       for c in ["SpreadGate", "SpreadOctave", "SpreadVelocity", "RatchetAmount", "RatchetProbability",
                 "ChordPolyphony", "ChordProbability", "NoteProbability", "SwapProbability", "BassProbability",
                 "GlideProbability"]},
    # Compressor
    "audio_compressor::CompParam": dict(kind=U, display="half50", shown="always"),
    **{f"audio_compressor::{c}": dict(kind="mca", names=[f"audioCompressor.{x}"], display="knob128",
                                      range=[0, INT32_MAX], display_range=[0, 128], shown="always",
                                      note="the knob position << 24; the menu shows stored >> 24 (0..128, "
                                           "kMaxKnobPos) as ms, ratio, Hz or %, and writes its 128 as 127 << 24 "
                                           "(Blend: as ONE_Q31)")
       for c, x in [("Attack", "attack"), ("Release", "release"), ("Ratio", "ratio"), ("SideHPF", "compHPF"),
                    ("Blend", "compBlend")]},
    # Filters
    "filter::FilterModeSelection": dict(kind="mca", names=["{slot}Mode"], display="enum", enum_fn="lpfTypeToString",
                                        enum_type="FilterMode", shown="always"),
    "filter::FilterParam": dict(kind=P, display="std50", shown="the filter's mode != Off",
                                hidden="The filter is off",
                                note=None),
    "FilterRouting": dict(kind="mca", names=["filterRoute"], display="enum", enum_fn="filterRouteToString",
                          enum_type="FilterRoute", shown="always"),
    # FX
    "eq::EqUnpatchedParam": dict(kind=U, display="std50", shown="always"),
    "delay::Amount": dict(kind=P, display="std50", shown="always"),
    "delay::PingPong": dict(kind="mca", names=["delay.pingPong"], display="toggle", shown="always"),
    "delay::Analog": dict(kind="mca", names=["delay.analog"], display="enum", shown="always"),
    "delay::Sync": sync("delay", "mca"),
    "reverb::Amount": dict(kind=P, display="std50", shown="always"),
    "reverb::RoomSize": dict(kind="song", names=["song.reverb.roomSize"], display="int", range=[0, 50],
                             shown="always"),
    "reverb::Damping": dict(kind="song", names=["song.reverb.dampening"], display="int", range=[0, 50],
                            shown="always"),
    "reverb::Width": dict(kind="song", names=["song.reverb.width"], display="int", range=[0, 50], shown="always",
                          note="labelled Diffusion for the Mutable and Digital models"),
    "reverb::Model": dict(kind="song", names=["song.reverb.model"], display="enum", shown="always"),
    "reverb::Pan": dict(kind="song", names=["song.reverb.pan"], display="pan25", range=[-25, 25], shown="always"),
    "reverb::HPF": dict(kind="song", names=["song.reverb.hpf"], display="int", range=[0, 50],
                        shown="reverb model is Mutable or Digital", hidden="Only the Mutable and Digital reverbs"),
    "reverb::LPF": dict(kind="song", names=["song.reverb.lpf"], display="int", range=[0, 50],
                        shown="reverb model is Mutable or Digital", hidden="Only the Mutable and Digital reverbs"),
    "reverb::sidechain::Volume": dict(kind="song", names=["song.reverb.compressor.volume"], display="int",
                                      range=[-1, 50], shown="always", note="-1 = Auto"),
    "reverb::sidechain::Shape": dict(kind="song", names=["song.reverb.compressor.shape"], display="int",
                                     range=[0, 50], shown="reverb sidechain volume is not Auto",
                                     hidden="The reverb's sidechain volume is Auto"),
    # The Sound's sidechain, and (constructed with forReverb) the Song reverb's: see REVERB_SIDECHAIN.
    "sidechain::Attack": dict(kind="mca", names=["sidechain.attack"], display="rate_table", shown="always",
                              note="the file stores attackRateTable[i] << 2; the menu shows i, 0..50, the table entry "
                                   "nearest the stored value"),
    "sidechain::Release": dict(kind="mca", names=["sidechain.release"], display="rate_table", shown="always",
                               note="the file stores releaseRateTable[i] << 3; the menu shows i, 0..50, the table "
                                    "entry nearest the stored value"),
    "sidechain::Sync": sync("sidechain", "mca", note=SYNC_NOTE + "; the sidechain offers the first 10 options only"),
    "sidechain::Shape": dict(kind=U, display="std50", shown="always"),
    "sidechain::Send": dict(kind="sound", names=["sideChainSend"], display="half50", range=[0, INT32_MAX],
                            scope="kit_row", shown="always",
                            note="the file leaves it out at 0; the menu writes its 50 as INT32_MAX"),
    "stutter::Rate": dict(kind=U, param="UNPATCHED_STUTTER_RATE", display="std50", shown="always",
                          note="shown as a note length when Quantize is on"),
    "stutter::StutterDirection": dict(kind="mca", names=["stutter.direction"], compound=True, value_type="text",
                                      display="enum", stores=["stutter.reverse", "stutter.pingPong"],
                                      values=["0:0", "1:0", "0:1", "1:1"], options_skip=1, shown="always",
                                      note="one text Setting `<reverse>:<pingPong>`; the menu's first option, Use "
                                           "Song Settings (useSongStutter), isn't in the preset file"),
    "stutter::QuantizedStutter": dict(kind="mca", names=["stutter.quantized"], display="toggle",
                                      shown="a stutter direction is chosen in the menu (not Use Song Settings)",
                                      hidden="The sound follows the song's stutter (Use Song Settings)",
                                      note="useSongStutter isn't in the preset: every load sets it (Use Song "
                                           "Settings), and choosing a direction in the menu clears it"),
    "mod_fx::Type": dict(kind="mca", names=["modFXType"], display="enum", enum_fn="fxTypeToString",
                         enum_type="ModFXType", options_fn="getModNames", shown="always"),
    "mod_fx::Depth_Patched": dict(kind=P, display="std50",
                                  shown="mod FX is Chorus, Stereo chorus, Grain, Phaser, Warble or Dimension",
                                  hidden="This Mod-FX type has no depth"),
    "mod_fx::Rate": dict(kind=P, display="std50", shown="mod FX != None", hidden="Mod-FX is off"),
    "mod_fx::Feedback": dict(kind=U, display="std50", shown="mod FX is Flanger, Phaser, Grain or Warble",
                             hidden="This Mod-FX type has no feedback"),
    "mod_fx::Offset": dict(kind=U, display="std50", shown="mod FX is Chorus, Stereo chorus, Grain, Warble or Dimension",
                           hidden="This Mod-FX type has no offset"),
    "fx::Clipping": dict(kind="mca", names=["clippingAmount"], display="int", range=[0, 15], shown="always",
                         note="0 = Off; the file leaves it out at 0"),
    "UnpatchedParam": dict(kind=U, display="std50", shown="always"),
    # Kit FX (E52): the Kit's own unpatched params (GlobalEffectable). Reached only from soundEditorRootMenuKitGlobalFX.
    "unpatched_param::Pan": dict(kind=U, display="pan25", shown="always"),
    "filter::UnpatchedFilterParam": dict(kind=U, display="std50", shown="the filter's mode != Off",
                                         hidden="The filter is off"),
    "delay::Amount_Unpatched": dict(kind=U, display="std50", shown="always"),
    "reverb::Amount_Unpatched": dict(kind=U, display="std50", shown="always"),
    "mod_fx::Depth_Unpatched": dict(kind=U, display="std50",
                                    shown="mod FX is Chorus, Stereo chorus, Grain, Phaser, Warble or Dimension",
                                    hidden="This Mod-FX type has no depth"),
    "mod_fx::Rate_Unpatched": dict(kind=U, display="std50", shown="mod FX != None", hidden="Mod-FX is off"),
    "sidechain::GlobalVolume": dict(kind=U, display="std50", shown="always"),
    "ToggleBool": dict(kind="action", not_setting="an export option (Actions > Export Audio), not in the preset"),
    "menu_item::stem_export::Start": dict(kind="action", not_setting="an action: exports the Kit's audio"),
    # Oscillators
    "osc::Type": dict(kind="source", names=["osc{n}.type"], display="enum", enum_fn="oscTypeToString",
                      enum_type="OscType", cuts_voices=True, shown="synthMode != FM", options_drop=["Input"],
                      hidden="FM doesn't use the oscillator type",
                      note="Ringmod offers Sine..Wavetable only; else also Sample, DX7 and Input. A change to or from "
                           "Sample, Wavetable, DX7 or Input kills the voices. With no input plugged in the menu shows one Input "
                           "option for the three"),
    "FileSelector": dict(kind="source", names=["osc{n}.fileName", "osc{n}.sampleRanges"], route="sample_file",
                         value_type="text", display="text", cuts_voices=True,
                         shown="Subtractive; Ringmod with a Wavetable oscillator",
                         hidden="FM loads no file (Ringmod only a Wavetable's)",
                         note="the file's card path; setting it loads the file as the sample browser does (E53: "
                              "the oscillator becomes a Sample, its markers the whole file, its repeat mode and "
                              "pitch the browser's). Empty: no file. Reads empty when the oscillator holds no "
                              "single sample (another type, or a multisample)",
                         per_name={"osc{n}.fileName": dict(pad=None),  # the File pad is the browser: an action
                                   "osc{n}.sampleRanges": dict(
                             value_type="number", display="int", range=[0, INT32_MAX], cuts_voices=False, pad=None,
                             read_only="the number of sample ranges: a multisample or multi-wavetable (more than 1) "
                                       "is edited on the Deluge, and its file and markers are read-only",
                             note="a Sample oscillator's sample ranges or a Wavetable's (sampleRanges or "
                                  "wavetableRanges in the file when more than 1), 0 for another type")}),
    "sample::Transpose": dict(kind="source", names=["osc{n}.transpose", "osc{n}.cents"], display="cents",
                              shown="always; a Sample or Wavetable needs a file loaded",
                              hidden="A Sample or Wavetable oscillator needs a file",
                              note="two Settings, transpose and cents. A Sample oscillator's item writes the selected "
                                   "multisample range's transpose and cents. Patching it cables to cable.osc{A}Pitch"),
    "osc::source::WaveIndex": dict(kind=P, display="std50", shown="not FM; Wavetable with a file loaded",
                                   hidden="Only a Wavetable oscillator with a file"),
    "osc::PulseWidth": dict(kind=P, display="half50", shown="not FM; not Sample or Input; a Wavetable needs a file",
                            hidden="This oscillator type has no pulse width"),
    "osc::source::Feedback": dict(kind=P, display="std50", shown="FM, or the oscillator is DX7",
                                  hidden="Only FM and DX7 oscillators have feedback"),
    "osc::RetriggerPhase": dict(kind="sound", names=["{part}{n}.retrigPhase"], display="phase", range=[INT32_MIN, INT32_MAX],
                                display_range=[-1, 360], display_map={"-1": -1},
                                shown="oscillator: not a Sample unless FM; a Wavetable needs a file. Modulator: FM only",
                                hidden="Not used by this oscillator",
                                note="the firmware's uint32_t degrees * 11930464 (off 0xFFFFFFFF), which the file "
                                     "holds as a signed int32 (writeAttribute(int32_t), readTagOrAttributeValueInt): "
                                     "off is -1, past 180 degrees is negative. The menu shows (uint32)stored / "
                                     "11930464, and off as -1"),
    "sample::Reverse": dict(kind="source", names=["osc{n}.reversed"], display="toggle",
                            shown="Subtractive, a Sample with a file loaded", hidden="Only a Sample oscillator"),
    "sample::Repeat": dict(kind="source", names=["osc{n}.loopMode"], display="enum", shown="Subtractive, a Sample with "
                                                                                          "a file loaded",
                           hidden="Only a Sample oscillator"),
    "sample::TimeStretch": dict(kind="source", names=["osc{n}.timeStretchAmount"], display="int", range=[-48, 48],
                                shown="Subtractive, a Sample with a file loaded", hidden="Only a Sample oscillator"),
    "sample::PitchSpeed": dict(kind="source", names=["osc{n}.timeStretchEnable"], display="enum",
                               shown="Subtractive, a Sample with a file loaded", hidden="Only a Sample oscillator"),
    "sample::Interpolation": dict(kind="source", names=["osc{n}.linearInterpolation"], display="enum",
                                  options_class="AudioInterpolation", values=[1, 0],
                                  shown="Subtractive, a Sample with a file loaded, or an Input",
                                  hidden="Only a Sample or Input oscillator",
                                  note="the file writes linearInterpolation=\"1\" for Linear and leaves it out for "
                                       "Sinc: 0 means the attribute is absent"),
    "sample::Start": dict(kind="source", names=["osc{n}.zone.startSamplePos", "osc{n}.zone.startLoopPos"],
                          route="loop_point", display="int", range=[0, INT32_MAX],
                          per_name={"osc{n}.zone.startLoopPos": dict(pad=None)},  # the pad opens the start marker
                          shown="Subtractive, a Sample with a file loaded", hidden="Only a Sample oscillator",
                          note="a marker in sample frames (MarkerType START, LOOP_START: the marker editor this item "
                               "opens sets both). The Engine sets it on the SampleHolder as the marker editor does "
                               "(E53); a loop point of 0 is none"),
    "sample::End": dict(kind="source", names=["osc{n}.zone.endSamplePos", "osc{n}.zone.endLoopPos"],
                        route="loop_point", display="int", range=[0, INT32_MAX],
                        per_name={"osc{n}.zone.endLoopPos": dict(pad=None)},  # the pad opens the end marker
                        shown="Subtractive, a Sample with a file loaded", hidden="Only a Sample oscillator",
                        note="a marker in sample frames (MarkerType END, LOOP_END: the marker editor this item "
                             "opens sets both). The Engine sets it on the SampleHolder as the marker editor does "
                             "(E53); a loop point of 0 is none"),
    "modulator::Transpose": dict(kind="sound", names=["modulator{n}.transpose", "modulator{n}.cents"], display="cents",
                                 shown="FM only", hidden="Only FM uses the modulators",
                                 note="two Settings, transpose and cents; patching it cables to cable.modulator{n}Pitch"),
    "source::patched_param::ModulatorFeedback": dict(kind=P, display="std50", shown="FM only",
                                                     hidden="Only FM uses the modulators"),
    "source::patched_param::ModulatorLevel": dict(kind=P, display="std50", shown="FM only",
                                                  hidden="Only FM uses the modulators"),
    "modulator::Destination": dict(kind="sound", names=["modulator2.toModulator1"], display="enum", shown="FM only",
                                   hidden="Only FM uses the modulators"),
    "osc::source::Volume": dict(kind=P, display="std50", shown="synthMode != Ringmod",
                                hidden="Ringmod doesn't use the oscillator levels"),
    "osc::Sync": dict(kind="sound", names=["osc2.oscillatorSync"], display="toggle",
                      shown="not FM, and neither oscillator is a Sample",
                      hidden="Not with FM or a Sample oscillator"),
    # Envelopes, LFOs
    "envelope::Segment": dict(kind=P, display="std50", shown="always"),
    "lfo::Type": dict(kind="sound", names=["lfo{n}.type"], display="enum", enum_fn="lfoTypeToString",
                      enum_type="LFOType", shown="always"),
    "lfo::Sync": sync("lfo{n}", "sound"),
    # Voice
    "voice::Priority": dict(kind="sound", names=["voicePriority"], display="enum", shown="always"),
    "voice::PolyphonyType": dict(kind="sound", names=["polyphonic"], display="enum", enum_fn="polyphonyModeToString",
                                 enum_type="PolyphonyMode", options_drop=["Choke"], shown="always",
                                 note="Choke is offered in Kits only"),
    "voice::VoiceCount": dict(kind="sound", names=["maxVoices"], display="int", range=[1, 127], display_range=[0, 16],
                              display_map={"127": 0}, shown="polyphony is Polyphonic",
                              hidden="Only for polyphonic voices",
                              note="the menu's 0 (Off, no limit) is stored as 127; 1..16 are stored as they are"),
    "voice::Portamento": dict(kind=U, param="UNPATCHED_PORTAMENTO", display="std50", shown="always"),
    "unison::CountToStereoSpread": dict(kind="sound", names=["unison.num"], display="int", range=[1, 8],
                                        shown="always"),
    "unison::Detune": dict(kind="sound", names=["unison.detune"], display="int", range=[0, 50], shown="always"),
    "unison::StereoSpread": dict(kind="sound", names=["unison.spread"], display="int", range=[0, 50], shown="always"),
    # Bend, mod matrix, misc
    "bend_range::Main": dict(kind="clip", names=["clip.bendRange"], display="int", range=[0, 96], shown="always"),
    "bend_range::PerFinger": dict(kind="clip", names=["clip.bendRangeMPE"], display="int", range=[0, 96],
                                  shown="always"),
    "PatchCables": dict(kind="cable", not_setting="the mod matrix: lists the sound's cables (the Patch cables module)"),
    "sequence::Direction": dict(kind="clip", names=["clip.sequenceDirection"], display="enum", options_drop=["None"],
                                shown="always", note="None is offered for a Kit's note row only"),
    "midi::sound::OutputMidiChannel": dict(kind="sound", names=["midiOutput.channel"], display="midi_channel",
                                           range=[0, 15], display_range=[0, 16], display_map={"255": 0},
                                           shown="always",
                                           note="the file stores 0..15, and 255 (MIDI_CHANNEL_NONE) for off; the "
                                                "menu shows stored + 1, and off as 0"),
    "midi::sound::OutputMidiNoteForDrum": dict(kind="sound", names=["midiOutput.noteForDrum"], display="int",
                                               range=[0, 127], display_range=[0, 127], display_map={"255": 60},
                                               scope="kit_row", shown="always",
                                               note="the note a drum sends on MIDI out; the file's 255 "
                                                    "(MIDI_NOTE_NONE) shows as 60 (kNoteForDrum)"),
    # Actions
    "menu_item::EditName": dict(kind="action", not_setting="an action: renames the track or clip"),
    "osc::AudioRecorder": dict(kind="action", not_setting="an action: records audio into the oscillator"),
    "DxBrowseMenu": dict(kind="dx7", not_setting="an action: loads a DX7 voice from a .syx file (E54)"),
    # The DX7 voice (E54, spec-v2 §13.4): one Setting per DX7 parameter, which Builder.dx7_entries makes from the
    # DX7 parameter editor (DxParam, gui/menu_item/dx/param.cpp), the item this one opens.
    "DxGlobalParams": dict(kind="dx7", dx7_params=True, route="dx7", display="int", shown="oscillator type DX7",
                           hidden="Only a DX7 oscillator"),
    "DxEngineSelect": dict(kind="dx7", names=["osc{n}.dx7enginemode"], route="dx7", display="enum",
                           labels=["auto", "modern", "vintage"],  # drawPixelsForOled's item names; no getOptions()
                           shown="oscillator type DX7", hidden="Only a DX7 oscillator",
                           note="set as the menu sets it (DxPatch::setEngineMode); auto picks the engine from the "
                                "algorithm and feedback only when the mode is set, as on the Deluge"),
}

# "Shown when" as a Python expression, per class whose `shown` isn't "always" (they show for every state). The test
# tests/edit/test_menu_route.py evaluates it against the Engine's isRelevant() in each synth mode, oscillator type and
# the other states below, and fails where they disagree (spec-v2 §4.3): a disagreement is fixed here. Its names:
#   mode, osc1, osc2, lpfMode, hpfMode, modFXType, arpMode, polyphonic: those Settings' stored values ("fm", "saw",
#     "Off", "none", "off", "poly", ...; arpMode is arpeggiator.arpMode);
#   osc: the type of the oscillator the item belongs to (its source: osc2.* and modulator2.* are the second);
#   file: that oscillator has a sample or wavetable file loaded; name: the Setting's name;
#   useSongStutter: the Sound follows the Song's stutter (StutterConfig::useSongStutter). Not in the preset: every load
#     sets it, and choosing a stutter direction in the menu clears it (stutter/direction.h).
# An item reached only by pressing select on another (the DX7 items, through the oscillator type: EXTRA_CHILDREN) also
# needs that press to open its menu; the Engine asks the other item's selectButtonPress() (`entered_through`).
# A Setting whose expression reads one of the Settings above makes that Setting `changes_shown` (spec-v2 §5.4's first
# pass); `osc` means both oscillator types.
_RINGMODDABLE = "('sine', 'triangle', 'square', 'analogSquare', 'saw', 'analogSaw', 'wavetable')"
_INPUTS = "('inLeft', 'inRight', 'inStereo')"
_SAMPLE_SHOWN = "mode == 'subtractive' and osc == 'sample' and file"
SHOWN_IF = {
    "SynthModeSelection": f"osc1 in {_RINGMODDABLE} and osc2 in {_RINGMODDABLE}",
    "patched_param::IntegerNonFM": "mode != 'fm'",
    "arpeggiator::NoteMode": "True",  # hidden in a Kit row only
    "stutter::Rate": "True",
    "stutter::QuantizedStutter": "not useSongStutter",
    "randomizer::RandomizerUnpatchedParam": "name in ('defaultParams.spreadVelocity', 'defaultParams.noteProbability', "
                                            "'defaultParams.reverseProbability') or arpMode != 'off'",
    "randomizer::RandomizerSoundOnlyUnpatchedParam": "arpMode != 'off'",
    "randomizer::RandomizerNonKitSoundUnpatchedParam": "arpMode != 'off'",
    "filter::FilterParam": "(hpfMode if '.hpf' in name else lpfMode) != 'Off'",
    "filter::UnpatchedFilterParam": "(hpfMode if '.hpf' in name else lpfMode) != 'Off'",
    "mod_fx::Depth_Patched": "modFXType in ('chorus', 'StereoChorus', 'grainFX', 'phaser', 'TapeWarble', 'dimension')",
    "mod_fx::Depth_Unpatched": "modFXType in ('chorus', 'StereoChorus', 'grainFX', 'phaser', 'TapeWarble', "
                               "'dimension')",
    "mod_fx::Rate": "modFXType != 'none'",
    "mod_fx::Rate_Unpatched": "modFXType != 'none'",
    "mod_fx::Feedback": "modFXType in ('flanger', 'phaser', 'grainFX', 'TapeWarble')",
    "mod_fx::Offset": "modFXType in ('chorus', 'StereoChorus', 'grainFX', 'TapeWarble', 'dimension')",
    "osc::Type": "mode != 'fm'",
    "sample::Transpose": "mode == 'fm' or osc not in ('sample', 'wavetable') or file",
    "osc::source::WaveIndex": "mode != 'fm' and osc == 'wavetable' and file",
    "osc::PulseWidth": f"mode != 'fm' and osc != 'sample' and osc not in {_INPUTS} and (osc != 'wavetable' or file)",
    "osc::source::Feedback": "mode == 'fm' or osc == 'dx7'",
    "osc::RetriggerPhase": "(mode == 'fm' or not name.startswith('modulator')) and ((osc == 'wavetable' and file) or "
                           "(osc != 'wavetable' and (osc != 'sample' or mode == 'fm')))",
    "sample::Reverse": _SAMPLE_SHOWN,
    "sample::Repeat": _SAMPLE_SHOWN,
    "sample::TimeStretch": _SAMPLE_SHOWN,
    "sample::PitchSpeed": _SAMPLE_SHOWN,
    "sample::Interpolation": f"mode == 'subtractive' and ((osc == 'sample' and file) or osc in {_INPUTS})",
    "sample::Start": _SAMPLE_SHOWN,
    "sample::End": _SAMPLE_SHOWN,
    "FileSelector": "mode == 'subtractive' or (mode == 'ringmod' and osc == 'wavetable')",
    "modulator::Transpose": "mode == 'fm'",
    "source::patched_param::ModulatorFeedback": "mode == 'fm'",
    "source::patched_param::ModulatorLevel": "mode == 'fm'",
    "modulator::Destination": "mode == 'fm'",
    "osc::source::Volume": "mode != 'ringmod'",
    "osc::Sync": "mode != 'fm' and osc1 != 'sample' and osc2 != 'sample'",
    "voice::VoiceCount": "polyphonic == 'poly'",
    "DxGlobalParams": "osc == 'dx7'",
    "DxEngineSelect": "osc == 'dx7'",
}
# The state names a "shown when" may read, and the Settings each stands for.
SHOWN_IF_STATE = {"mode": ["mode"], "osc1": ["osc1.type"], "osc2": ["osc2.type"], "osc": ["osc1.type", "osc2.type"],
                  "lpfMode": ["lpfMode"], "hpfMode": ["hpfMode"], "modFXType": ["modFXType"],
                  "arpMode": ["arpeggiator.arpMode"], "polyphonic": ["polyphonic"], "file": ["osc1.fileName", "osc2.fileName"], "name": [],
                  "useSongStutter": ["stutter.direction"]}
# The same for a Kit FX Setting (E52): the Kit's own state; the Kit arpeggiator's mode is the clip's.
KIT_FX_SHOWN_IF_STATE = {"lpfMode": ["lpfMode"], "hpfMode": ["hpfMode"], "modFXType": ["modFXType"],
                         "arpMode": ["clip.arpeggiator.arpMode"], "name": [], "useSongStutter": ["stutter.direction"]}
# The Kit terms an isRelevant() can AND into its answer (soundEditor.<term>()), and the lists each one hides an item
# from: Kit FX is editingKit() and editingKitAffectEntire(); a drum is editingKit() and editingKitRow().
KIT_FX_TRUE, DRUM_TRUE = {"editingKit", "editingKitAffectEntire"}, {"editingKit", "editingKitRow"}

# The Song reverb's sidechain items share their classes with the Sound's sidechain, built with forReverb (§4.3).
REVERB_SIDECHAIN = {
    "reverbSidechainAttackMenu": "song.reverb.compressor.attack",
    "reverbSidechainReleaseMenu": "song.reverb.compressor.release",
    "reverbSidechainSyncMenu": "song.reverb.compressor.sync",
}

CONTAINER_CLASSES = {
    "Submenu", "menu_item::Submenu", "HorizontalMenu", "HorizontalMenuGroup", "submenu::ActualSource",
    "submenu::Modulator", "submenu::Bend", "submenu::ModFxHorizontalMenu", "submenu::ArpMpeSubmenu", "eq::EqMenu",
    "envelope::EnvelopeMenu", "submenu::PolyMonoConversion", "midi::device_definition::DeviceDefinitionSubmenu",
}
# Items declared outside menus.cpp / g_menus.inc: var -> (class, file, namespace).
EXTRA_DECLS = {
    "dxBrowseMenu": ("DxBrowseMenu", "src/deluge/gui/menu_item/dx/browse.cpp", MENU_NS),
    "dxGlobalParams": ("DxGlobalParams", "src/deluge/gui/menu_item/dx/global_params.cpp", MENU_NS),
    "dxEngineSelect": ("DxEngineSelect", "src/deluge/gui/menu_item/dx/engine_select.cpp", MENU_NS),
}
# Navigation that isn't a child list: choosing DX7 as the oscillator type opens dxMenu (osc/type.h). Only oscillator
# 1's type offers DX7 (mayUseDx(): sourceId_ == 0), so only it reaches the DX7 menu (E54).
EXTRA_CHILDREN = {"osc0TypeMenu": ["dxMenu"]}
# The DX7 voice's Settings (E54, spec-v2 §13.4), named by the DX7's own parameter names in camelCase, never by byte:
# `osc1.dx7patch.<name>` for the voice, `osc1.dx7patch.op<k>.<name>` for operator k. Index i of DX7_OP_NAMES is byte
# i of an operator's 21 (DxPatch::params holds operator 6 first), index i of DX7_VOICE_NAMES byte 126 + i, as
# DxParam's desc_op_long and desc_global_long label them; the run fails when those lists change length.
DX7_OP_NAMES = ["rate1", "rate2", "rate3", "rate4", "level1", "level2", "level3", "level4", "breakPoint",
                "leftDepth", "rightDepth", "leftCurve", "rightCurve", "rateScaling", "ampModSensitivity",
                "velocitySensitivity", "outputLevel", "oscMode", "freqCoarse", "freqFine", "detune"]
DX7_VOICE_NAMES = ["pitchRate1", "pitchRate2", "pitchRate3", "pitchRate4", "pitchLevel1", "pitchLevel2",
                   "pitchLevel3", "pitchLevel4", "algorithm", "feedback", "oscKeySync", "lfoSpeed", "lfoDelay",
                   "lfoPitchModDepth", "lfoAmpModDepth", "lfoKeySync", "lfoWaveform", "pitchModSensitivity"]
# The LFO wave field's largest value the Engine takes (dx7_route.cpp kLfoWaveMax): 4 bits, as unpackProgram reads
# byte 116.
DX7_LFO_WAVE_MAX = 15
DX7_PARAM_CPP = "src/deluge/gui/menu_item/dx/param.cpp"
# Classes whose constructor's last integer is a source / envelope / modulator index added to the param id.
OFFSET_CLASSES = {
    "osc::source::Volume", "osc::source::WaveIndex", "osc::source::Feedback", "osc::PulseWidth", "sample::Transpose",
    "modulator::Transpose", "source::patched_param::ModulatorFeedback", "source::patched_param::ModulatorLevel",
    "envelope::Segment",
}
ROOT_MENU = "soundEditorRootMenu"
KIT_FX_ROOT_MENU = "soundEditorRootMenuKitGlobalFX"  # the Kit FX menu (affect entire), spec-v2 §13.1
KIT_DRUM_HIDDEN = "Not in a Kit drum"  # the hidden reason, in a drum, of a Setting only a Synth shows (§13.1)
DRUM_NAME_ITEM = "drumNameEditMenu"  # the drum's name: a kit-row Setting the Engine sets itself (route drum_name)

MENU_SECTIONS_AREA = {  # the menu's top-level section -> roll_area (§8.5); the rest has none
    "Oscillator 1": "oscillators", "Oscillator 2": "oscillators", "FM mod 1": "oscillators",
    "FM mod 2": "oscillators", "Osc mixer": "oscillators", "Filters": "filter", "Envelope 1": "envelopes",
    "Envelope 2": "envelopes", "Envelope 3": "envelopes", "Envelope 4": "envelopes", "LFO 1": "modulation",
    "LFO 2": "modulation", "LFO 3": "modulation", "LFO 4": "modulation", "FX": "fx", "Compressor": "fx",
    "Sidechain": "fx",
}
ROLL_AREAS = ("oscillators", "filter", "envelopes", "modulation", "fx")

# Every patched param that no single-Setting menu item makes a cable to gets a `cable.` name (§5.3):
# cable.<its patchCable name>, except LOCAL_VOLUME, whose file name `volume` would read as defaultParams.volume.
CABLE_NAME_OVERRIDES = {"LOCAL_VOLUME": "cable.localVolume"}
VOLUME_SETTING = "defaultParams.volume"

# The conditions in Sound::maySourcePatchToParam, as the firmware writes them (whitespace squashed), read by hand.
# `sources`: a static condition on the source, as the set of file names it refuses; `when`: a state condition.
CABLE_RULE_TEXT = {
    "s == PatchSource::NOTE && isDrum()": dict(when="the sound is a Kit drum", sources_only={"note"}),
    "p != 255 && s != PatchSource::NOT_AVAILABLE && s >= kFirstLocalSource && p >= params::FIRST_GLOBAL":
        dict(static="a local source (envelopes, LFO 2 and 4, MPE, velocity, note, random) to a global param"),
    "getSynthMode() == SynthMode::FM": dict(when="the synth mode is FM"),
    "synthMode == SynthMode::FM": dict(when="the synth mode is FM"),
    "getSynthMode() == SynthMode::RINGMOD": dict(when="the synth mode is Ringmod"),
    "synthMode != SynthMode::FM": dict(when="the synth mode isn't FM"),
    "lpfMode == FilterMode::OFF": dict(when="the LPF is off"),
    "hpfMode == FilterMode::OFF": dict(when="the HPF is off"),
    "lfoConfig[LFO1_ID].syncLevel == SYNC_LEVEL_NONE": dict(when="LFO 1 is synced", negated=True),
    "lfoConfig[LFO3_ID].syncLevel == SYNC_LEVEL_NONE": dict(when="LFO 3 is synced", negated=True),
    "s == PatchSource::X": dict(static_sources={"x"}),
    "s != PatchSource::SIDECHAIN": dict(static_sources="all but compressor"),
    "(s < PatchSource::ENVELOPE_0 || PatchSource::ENVELOPE_3 < s) && s != PatchSource::SIDECHAIN":
        dict(static_sources={"envelope1", "envelope2", "envelope3", "envelope4", "compressor"}, negated=True),
    "": dict(static_sources="all"),  # an unconditional `return DISALLOWED`
}


# --------------------------------------------------------------------------------------------------------------
class Firmware:
    """Reads the firmware checkout, remembering every file it read so --check can hash them."""

    def __init__(self, root: Path):
        self.root = Path(root)
        self.read_files: set[str] = set()
        self._cache: dict[str, str] = {}
        self._code: dict[str, str] = {}
        self._menu_headers: list[tuple[Path, str]] | None = None
        self._matches: dict[tuple[str, str], list[Path]] = {}

    def text(self, rel: str) -> str:
        if rel not in self._cache:
            self._cache[rel] = (self.root / rel).read_text(errors="replace")
            self.read_files.add(rel)
        return self._cache[rel]

    def code(self, rel: str) -> str:
        if rel not in self._code:
            self._code[rel] = strip_comments(self.text(rel))
        return self._code[rel]

    def menu_headers(self) -> list[tuple[Path, str]]:
        """Every header under gui/menu_item with its text, in path order, read once: the class searches scan them all
        for each class. Not added to read_files: a search reads them all, and what a class's files are is hashed."""
        if self._menu_headers is None:
            root = self.root / "src/deluge/gui/menu_item"
            self._menu_headers = [(p, p.read_text(errors="replace")) for p in sorted(root.rglob("*.h"))]
        return self._menu_headers

    def menu_headers_matching(self, name: str, pat: "re.Pattern") -> list[Path]:
        """The gui/menu_item headers `pat` finds a match in, in path order. `name` must be part of every match: a
        header without it can't match, so the regex only runs where it can."""
        key = (name, pat.pattern)
        if key not in self._matches:
            self._matches[key] = [p for p, text in self.menu_headers() if name in text and pat.search(text)]
        return self._matches[key]

    def sha(self, files) -> str:
        h = hashlib.sha256()
        for f in files:
            h.update((self.root / f).read_bytes())
        return h.hexdigest()[:16]


def strip_comments(text: str) -> str:
    """Blank comments, keeping offsets and newlines."""
    out = []
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif c == "'" and i + 2 < n and (text[i + 2] == "'" or text[i + 1] == "\\"):
            j = text.index("'", i + 2 if text[i + 1] != "\\" else i + 3)
            out.append(text[i:j + 1])
            i = j + 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            out.append(" " * (j - i))
            i = j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append(re.sub(r"[^\n]", " ", text[i:j]))
            i = j
        else:
            out.append(c)
            i += 1
    return "".join(out)


def balanced(text: str, start: int, open_c="{", close_c="}") -> int:
    """Index just past the bracket matching text[start]."""
    depth = 0
    for k in range(start, len(text)):
        if text[k] == open_c:
            depth += 1
        elif text[k] == close_c:
            depth -= 1
            if depth == 0:
                return k + 1
    raise ValueError("unbalanced")


def function_body(text: str, signature_re: str) -> str:
    m = re.search(signature_re + r"\s*\([^)]*\)\s*(?:const\s*)?(?:override\s*)?\{", text)
    if not m:
        raise SystemExit(f"function not found: {signature_re}")
    return text[m.end():balanced(text, m.end() - 1) - 1]


def class_body(text: str, name: str) -> str | None:
    m = re.search(r"\bclass\s+(?:\[\[[^\]]*\]\]\s*)?" + re.escape(name) + r"\b[^;{]*\{", text)
    return text[m.end():balanced(text, m.end() - 1) - 1] if m else None


KIT_TERM_RE = re.compile(r"(!?)\s*soundEditor\s*\.\s*(editingKit\w*)\s*\(\s*\)")
# `getCurrentOutputType() == OutputType::KIT` is editingKit(), `!=` its negation.
OUTPUT_KIT_RE = re.compile(r"getCurrentOutputType\s*\(\s*\)\s*(==|!=)\s*OutputType::KIT")
# Every token that asks whether a Kit is edited: kit_terms_of must read each one it meets, or give up.
KIT_TOKEN_RE = re.compile(r"\beditingKit\w*|\bgetCurrentKit\b|\bOutputType::KIT\b")


def split_top(expr: str, op: str) -> list[str]:
    """expr split at op where no bracket is open."""
    parts, depth, k, last = [], 0, 0, 0
    while k < len(expr):
        c = expr[k]
        depth += c in "([{"
        depth -= c in ")]}"
        if depth == 0 and expr.startswith(op, k):
            parts.append(expr[last:k])
            k += len(op)
            last = k
            continue
        k += 1
    return parts + [expr[last:]]


def strip_parens(expr: str) -> str:
    expr = expr.strip()
    while expr.startswith("(") and balanced(expr, 0, "(", ")") == len(expr):
        expr = expr[1:-1].strip()
    return expr


def kit_terms_of(body: str) -> set[str] | None:
    """The Kit terms an isRelevant() body ANDs into its answer (`editingKitRow`, `!editingKit`): each one hides the
    item wherever it's false. Reads `return a && b && ...;` and `if (a || b) return false;` at the body's top level,
    with `soundEditor.editingKit*()` and `getCurrentOutputType() ==/!= OutputType::KIT` as terms. A term under a `||`
    can only show the item in more places, so it adds nothing. None: a Kit token (KIT_TOKEN_RE) it didn't read, in a
    nested block, or in a return that isn't the only one that can answer true (it then doesn't AND into every
    answer)."""
    terms, read = set(), 0

    def term(part: str):
        m = KIT_TERM_RE.fullmatch(part)
        if m:
            return m.group(1) == "", m.group(2)  # (positive, name)
        m = OUTPUT_KIT_RE.fullmatch(part)
        if m:
            return m.group(1) == "==", "editingKit"
        return None

    def conjuncts(expr: str, negate: bool):
        nonlocal read
        for part in (split_top(expr, "||") if negate else split_top(expr, "&&")):
            part = strip_parens(part)
            t = term(part)
            if t:
                terms.add(("!" if t[0] == negate else "") + t[1])
                read += len(KIT_TOKEN_RE.findall(part))
            elif not negate and len(split_top(part, "||")) > 1:
                read += len(KIT_TOKEN_RE.findall(part))  # under a `||`: adds nothing

    depth, depths = 0, []
    for c in body:
        depths.append(depth)
        depth += (c == "{") - (c == "}")
    guards = list(re.finditer(r"\bif\s*\(([^{};]*)\)\s*\{?\s*return\s+false\s*;", body))
    in_guard = lambda pos: any(g.start() <= pos < g.end() for g in guards)
    for g in guards:
        if KIT_TOKEN_RE.search(g.group(1)):
            if depths[g.start()] != 0:
                return None  # a nested guard: it doesn't apply to every answer
            conjuncts(strip_parens(g.group(1)), negate=True)
    answers = [m for m in re.finditer(r"\breturn\s+([^;]*);", body)
               if not in_guard(m.start()) and strip_parens(m.group(1)) != "false"]
    for m in answers:
        if not KIT_TOKEN_RE.search(m.group(1)):
            continue
        if depths[m.start()] != 0 or len(answers) > 1 or "?" in m.group(1):
            return None
        conjuncts(strip_parens(m.group(1)), negate=False)
    return terms if read == len(KIT_TOKEN_RE.findall(body)) else None


DECL_RE = re.compile(
    r"^[ \t]*(?:PLACE_SDRAM_\w+\s+)?(?:const\s+)?(?P<cls>[A-Za-z_][\w:]*(?:<[^;{}>]*>)?)\s+(?P<var>[A-Za-z_][\w:]*)"
    r"\s*(?:=\s*)?\{", re.M)
SKIP_CLS = {"return", "else", "namespace", "class", "struct", "enum", "switch", "if", "for", "while", "case", "using",
            "static"}


def parse_decls(fw: Firmware, rel: str) -> dict[str, dict]:
    text = fw.code(rel)
    decls = {}
    for m in DECL_RE.finditer(text):
        cls, var = m.group("cls"), m.group("var")
        if cls in SKIP_CLS:
            continue
        brace = m.end() - 1
        try:
            end = balanced(text, brace)
        except ValueError:
            continue
        parts = var.removeprefix(MENU_NS + "::").split("::")  # g_menus.inc qualifies each var in full
        ns = MENU_NS + ("::" + "::".join(parts[:-1]) if len(parts) > 1 else "") if "::" in var else ""
        decls[parts[-1]] = dict(cls=cls, var=parts[-1], ns=ns, args=" ".join(text[brace + 1:end - 1].split()),
                                file=rel, line=text.count("\n", 0, m.start()) + 1)
    return decls


def parse_enum(text: str, name: str, values: dict[str, int]) -> list[str]:
    m = re.search(r"enum\s+(?:class\s+)?" + name + r"\b[^{;]*\{", text)
    if not m:
        raise SystemExit(f"enum not found: {name}")
    body = text[m.end():balanced(text, m.end() - 1) - 1]
    names, prev = [], -1
    for entry in body.split(","):
        entry = entry.strip()
        if not entry:
            continue
        if "=" in entry:
            k, v = (s.strip() for s in entry.split("=", 1))
            v = v.replace("util::to_underlying", "").strip("() ")
            val = int(v, 0) if re.fullmatch(r"-?(0x)?[\da-fA-F]+", v) else values[v.split("::")[-1]]
        else:
            k, val = entry, prev + 1
        values[k] = val
        names.append(k)
        prev = val
    return names


def parse_to_string(text: str, fn: str) -> dict[str, str]:
    """enum member -> the string a `char const* fn(...)` returns for it (a switch, or an EnumStringMap)."""
    m = re.search(r"char const\s*\*\s*" + fn + r"\s*\([^)]*\)\s*\{", text)
    if not m:
        return {}
    body = text[m.end():balanced(text, m.end() - 1) - 1]
    mm = re.search(r"return\s+[\w:]*?(\w+)\s*\(\s*\w+\s*\)\s*;", body)
    if mm and "case" not in body:  # e.g. `return deluge::dsp::filter::filterMap(mode);`
        mt = re.search(r"EnumStringMap<[^>]*>\s*" + mm.group(1) + r"\s*\(", text)
        if mt:
            table = text[mt.end():balanced(text, mt.end() - 1, "(", ")")]
            return {k.split("::")[-1]: v for k, v in re.findall(r"\{\s*([\w:]+)\s*,\s*\"([^\"]*)\"\s*\}", table)}
    out, pending = {}, []
    for tok in re.finditer(r"case\s+([\w:]+)\s*:|default\s*:|return\s+\"([^\"]*)\"", body):
        if tok.group(1):
            pending.append(tok.group(1).split("::")[-1])
        elif tok.group(0).startswith("default"):
            pending.append("(default)")
        else:
            for p in pending:
                out[p] = tok.group(2)
            pending = []
    return out


def find_class_files(fw: Firmware, cls: str) -> list[str]:
    """Header (and .cpp) that defines a menu-item class, picked by namespace path."""
    name = cls.split("::")[-1]
    ns = [p for p in cls.split("::")[:-1] if p != "menu_item"]
    root = fw.root / "src/deluge/gui/menu_item"
    pat = re.compile(r"\bclass\s+" + re.escape(name) + r"\b[^;{]*\{")
    cands = fw.menu_headers_matching(name, pat)
    if len(cands) > 1:
        want = "/".join(ns)
        scored = [p for p in cands if str(p.parent.relative_to(root)) == want] if want else \
            [p for p in cands if p.parent == root]
        cands = scored or cands
    files = []
    for h in cands[:1]:
        files.append(str(h.relative_to(fw.root)))
        cpp = h.with_suffix(".cpp")
        if cpp.exists():
            files.append(str(cpp.relative_to(fw.root)))
    for f in files:
        fw.text(f)
    return files


def base_class_files(fw: Firmware, cls: str, files: list[str], seen: set | None = None) -> list[str]:
    """The headers (and .cpp files) of a menu-item class's base classes under gui/menu_item, all the way up, so a
    change to a base class (Integer, Selection, ...) shows as a changed class."""
    seen = set() if seen is None else seen
    if not files:
        return []
    name = cls.split("::")[-1]
    m = re.search(r"\bclass\s+(?:\[\[[^\]]*\]\]\s*)?" + re.escape(name) + r"\b(?:\s+final)?\s*:([^{;]*)\{",
                  fw.code(files[0]))
    if not m:
        return []
    root = fw.root / "src/deluge/gui/menu_item"
    out = []
    for base in re.findall(r"(?:public|protected|private)\s+([\w:]+)", m.group(1)):
        simple = base.split("::")[-1]
        want = "/".join(p for p in base.split("::")[:-1] if p not in ("deluge", "gui", "menu_item"))
        pat = re.compile(r"\bclass\s+(?:\[\[[^\]]*\]\]\s*)?" + re.escape(simple) + r"\b[^;{]*\{")
        cands = [p for p in fw.menu_headers_matching(simple, pat)
                 if not (simple == name and str(p.relative_to(fw.root)) == files[0])]
        if not cands:
            continue  # not a menu item (a mixin from elsewhere)
        here = (fw.root / files[0]).parent
        pick = ([p for p in cands if want and str(p.parent.relative_to(root)) == want]
                or [p for p in cands if not want and p.parent == here]
                or [p for p in cands if p.parent == root] or cands)[0]
        rel = str(pick.relative_to(fw.root))
        if (rel, simple) in seen:
            continue
        seen.add((rel, simple))
        bfiles = [rel] + ([str(pick.with_suffix(".cpp").relative_to(fw.root))]
                          if pick.with_suffix(".cpp").exists() else [])
        for f in bfiles:
            fw.text(f)
        out += bfiles + base_class_files(fw, simple, bfiles, seen)
    return list(dict.fromkeys(out))


def class_namespace(fw: Firmware, header: str, cls: str) -> str:
    """The namespace the class is defined in, from the header's `namespace X {` lines before the class."""
    text = fw.code(header)
    m = re.search(r"\bclass\s+" + re.escape(cls.split("::")[-1]) + r"\b[^;{]*\{", text)
    stack: list[str] = []
    for tok in re.finditer(r"namespace\s+([\w:]+)\s*\{|\}\s*//\s*namespace", text[:m.start()]):
        if tok.group(1):
            stack.append(tok.group(1))
    # Count closes properly: brace depth of each namespace opening.
    depth_stack = []
    depth = 0
    k = 0
    pre = text[:m.start()]
    opens = {mm.end() - 1: mm.group(1) for mm in re.finditer(r"namespace\s+([\w:]+)\s*\{", pre)}
    while k < len(pre):
        ch = pre[k]
        if ch == "{":
            depth += 1
            if k in opens:
                depth_stack.append((depth, opens[k]))
        elif ch == "}":
            while depth_stack and depth_stack[-1][0] == depth:
                depth_stack.pop()
            depth -= 1
        k += 1
    return "::".join(n for _, n in depth_stack)


def drop_short_ternaries(body: str) -> str:
    """`shortOpt ? A : B` and `optType == OptType::SHORT ? A : B` -> `B`."""
    cond = re.compile(r"\(?\s*(?:shortOpt|optType\s*==\s*OptType::SHORT)\s*\)?\s*\?")
    while (m := cond.search(body)):
        k, depth = m.end(), 0
        while k < len(body):
            ch = body[k]
            if ch in "([{":
                depth += 1
            elif ch in ")]}":
                depth -= 1
            elif ch == ":" and depth == 0 and body[k - 1] != ":" and body[k + 1] != ":":
                break
            k += 1
        body = body[:m.start()] + body[k + 1:]
    return body


def options_blocks(text: str, strings: dict[str, str]) -> list[list[str]] | None:
    """The getOptions() labels in `text`, one list per `return {...}` block (push/emplace_back appended)."""
    m = re.search(r"getOptions\s*\([^)]*\)\s*(?:const\s*)?(?:override\s*)?(?:final\s*)?\{", text)
    if not m:
        return None
    body = text[m.end():balanced(text, m.end() - 1) - 1]
    body = re.sub(r"if\s*\(\s*(?:shortOpt|optType\s*==\s*OptType::SHORT)\s*\)\s*\{", "if_short{", body)
    while "if_short{" in body:
        i = body.index("if_short{")
        body = body[:i] + body[balanced(body, i + len("if_short")):]
    body = drop_short_ternaries(body)
    blocks, cur = [], None
    for tok in re.finditer(r"return\s*\{|return\s+\w+|(?:emplace_back|push_back)\s*\(|(STRING_FOR_\w+)", body):
        t = tok.group(0)
        if t.startswith("return"):
            cur = []
            blocks.append(cur)
        elif t.startswith(("emplace_back", "push_back")):
            if cur is None:
                cur = []
                blocks.append(cur)
        else:
            if cur is None:
                cur = []
                blocks.append(cur)
            cur.append(strings.get(t, t))
    return [b for b in blocks if b] or None


# --------------------------------------------------------------------------------------------------------------
class Builder:
    def __init__(self, fw_dir: Path):
        self.fw = Firmware(fw_dir)
        fw = self.fw
        self.strings = json.loads(fw.text("src/deluge/gui/l10n/english.json"))["strings"]
        self.decls: dict[str, dict] = {}
        for rel in ["src/deluge/gui/ui/menus.cpp", "src/deluge/gui/menu_item/generate/g_menus.inc"]:
            self.decls.update(parse_decls(fw, rel))
        for var, (cls, rel, ns) in EXTRA_DECLS.items():
            text = fw.code(rel)
            m = re.search(re.escape(cls) + r"\s+" + var + r"\s*\{([^}]*)\}", text)
            if not m:
                raise SystemExit(f"{var} not found in {rel}")
            self.decls[var] = dict(cls=cls, var=var, ns=ns, args=m.group(1), file=rel,
                                   line=text[:m.start()].count("\n") + 1)
        # Params.
        ptext = fw.code("src/deluge/modulation/params/param.h")
        self.pvals: dict[str, int] = {}
        local = parse_enum(ptext, "Local", self.pvals)
        glob = parse_enum(ptext, "Global", self.pvals)
        ushared = parse_enum(ptext, "UnpatchedShared", self.pvals)
        usound = parse_enum(ptext, "UnpatchedSound", self.pvals)
        uglobal = parse_enum(ptext, "UnpatchedGlobal", self.pvals)
        self.first_global = self.pvals["FIRST_GLOBAL"]
        self.patched_by_id = {self.pvals[n]: n for n in local + glob
                              if not n.startswith(("FIRST_", "LOCAL_LAST", "GLOBAL_NONE"))}
        self.patched_names = set(self.patched_by_id.values())
        self.unpatched_names = [n for n in ushared + usound if not n.startswith("UNPATCHED_FIRST")
                                and n not in ("UNPATCHED_LAST_ARP_PARAM", "UNPATCHED_NUM_SHARED",
                                              "UNPATCHED_SOUND_MAX_NUM")]
        self.unpatched_global_names = [n for n in uglobal if n != "UNPATCHED_GLOBAL_MAX_NUM"]
        pcpp = fw.code("src/deluge/modulation/params/param.cpp")
        body = function_body(pcpp, r"paramNameForFileConst")
        self.cable_name: dict[str, str] = {}
        for mm in re.finditer(r"case\s+(\w+)\s*:((?:(?!case\s).)*?)return\s+\"(\w+)\"", body, re.S):
            self.cable_name.setdefault(mm.group(1), mm.group(3))
        mca = ("src/deluge/model/mod_controllable/mod_controllable_audio.cpp",
               ["ModControllableAudio::writeParamAttributesToFile", "ModControllableAudio::writeParamTagsToFile"])
        # A Sound's params by the names Sound::writeParamsToFile gives them; a Kit's own (Kit FX, E52) by
        # GlobalEffectable's writer. Both write the shared ones through ModControllableAudio's.
        self.xml_name = self.param_file_names([("src/deluge/processing/sound/sound.cpp", ["Sound::writeParamsToFile"]),
                                               mca])
        self.kit_xml_name = self.param_file_names(
            [("src/deluge/model/global_effectable/global_effectable.cpp",
              ["GlobalEffectable::writeParamAttributesToFile", "GlobalEffectable::writeParamTagsToFile"]), mca])
        # Enums and their stored strings.
        self.ftext = (fw.code("src/deluge/util/functions.cpp")
                      + fw.code("src/deluge/model/mod_controllable/filters/filter_config.cpp"))
        dtext = fw.code("src/definitions_cxx.hpp")
        self.svals: dict[str, int] = {}
        self.sources = [s for s in parse_enum(dtext, "PatchSource", self.svals) if s not in ("NONE", "SOON",
                                                                                             "NOT_AVAILABLE")]
        self.src_name = parse_to_string(self.ftext, "sourceToString")
        self.local_sources = {self.src_name[s] for s in self.sources if self.svals[s] >= self.svals["ENVELOPE_0"]}
        self.all_sources = [self.src_name[s] for s in self.sources]
        self.enum_headers = dtext + fw.code("src/deluge/model/mod_controllable/filters/filter_config.h")
        self.class_files: dict[str, list[str]] = {}

    def param_file_names(self, writers) -> dict[str, str]:
        """param enum name -> its name in the file (`defaultParams.<tag>.<attr>`), from the writers' calls."""
        out: dict[str, str] = {}
        for rel, fns in writers:
            text = self.fw.code(rel)
            for fn in fns:
                b = function_body(text, r"void\s+" + re.escape(fn))
                tag = None
                for mm in re.finditer(r"writeOpeningTag(?:Beginning)?\(\"(\w+)\"|writeParamAsAttribute\(\s*writer\s*,"
                                      r"\s*\"(\w+)\"\s*,\s*params::(\w+)", b):
                    if mm.group(1):
                        tag = mm.group(1)
                    else:
                        path = ["defaultParams"] + ([tag] if tag and tag != "defaultParams" else []) + [mm.group(2)]
                        out.setdefault(mm.group(3), ".".join(path))
        return out

    # ---- the tree
    def walk(self, root=None):
        """Depth-first over the Synth menu (or the menu at `root`): (var, decl, path names, osc index for the shared
        DX7 menu)."""
        out = []
        missing_decls = []

        def rec(var, path, seen, osc, via=None):
            d = self.decls.get(var)
            if d is None:
                missing_decls.append(" > ".join(path + [var]))
                return
            args = d["args"]
            toks = re.findall(r"STRING_FOR_\w+", args)
            name = self.strings.get(toks[0], toks[0]) if toks else var
            if "*" in name:
                idx = re.findall(r"(?<![\w.])(\d)(?![\w.])", args)
                if idx:
                    name = name.replace("*", str(int(idx[-1]) + 1))
            here = path + [name]
            refs = re.findall(r"&([\w:]+)", args)
            for a in re.findall(r"\b(child\d+|dxMenuItems)\b", args):
                refs += re.findall(r"&([\w:]+)", self.decls[a]["args"])
            refs = [r.split("::")[-1] for r in refs]
            cls = d["cls"]
            if cls in CONTAINER_CLASSES or (refs and cls not in CLASSES):
                if var in seen:
                    return
                for r in refs:
                    rec(r, here, seen | {var}, osc, via)
                return
            out.append(dict(var=var, decl=d, path=here[1:], osc=osc, via=via))
            for r in EXTRA_CHILDREN.get(var, []):
                rec(r, here, seen | {var}, int(re.search(r"\d", var).group()) + 1, var)

        rec(root or ROOT_MENU, [], set(), None)
        if missing_decls:
            raise SystemExit("menu items whose declaration wasn't found (a static or an unnamed namespace? that is "
                             "seam S9, spec-v2 §4.4):\n  " + "\n  ".join(missing_decls))
        return out

    def class_info(self, cls: str) -> dict:
        if cls not in self.class_files:
            extra = [v for v in EXTRA_DECLS.values() if v[0] == cls]
            if extra:
                header = extra[0][1].replace(".cpp", ".h")
                self.fw.text(header)
                self.class_files[cls] = [header, extra[0][1]]
            else:
                self.class_files[cls] = find_class_files(self.fw, cls)
        files = self.class_files[cls]
        if not files:
            raise SystemExit(f"no header defines class {cls}")
        ns = class_namespace(self.fw, files[0], cls)
        return dict(files=files, ns=ns, qualified=f"{ns}::{cls.split('::')[-1]}" if ns else cls.split("::")[-1],
                    include=files[0].removeprefix("src/deluge/"))

    def kit_terms(self, cls: str) -> set[str]:
        """The Kit terms the class's isRelevant() ANDs in (kit_terms_of), its own or its nearest base class's under
        gui/menu_item; empty when it has none."""
        found = self.kit_terms_found(cls, self.class_info(cls)["files"], frozenset({cls}))
        return found if found is not None else set()

    def kit_terms_found(self, cls: str, files: list[str], seen: frozenset) -> set[str] | None:
        """kit_terms for `cls` defined in `files`; None when neither it nor a base class defines isRelevant(). Each
        base class is looked up in the class's own files first (a base declared beside it), then under
        gui/menu_item; the first base whose line defines isRelevant() answers. `seen` stops a cycle."""
        name = cls.split("::")[-1]
        for f in files:
            text = self.fw.code(f)
            body = class_body(text, name)
            defn = r"isRelevant\s*\([^)]*\)\s*(?:const\s*)?(?:override\s*)?\{"
            where = body if body is not None and re.search(r"\b" + defn, body) else \
                text if re.search(r"\b" + re.escape(name) + "::" + defn, text) else None
            if where is not None:
                fn = function_body(where, r"bool\s+(?:" + re.escape(name) + r"::)?isRelevant")
                terms = kit_terms_of(fn)
                if terms is None:
                    raise SystemExit(f"{cls}: its isRelevant() reads a Kit term in a shape the generator doesn't "
                                     f"read ({f}); read it and set CLASSES' scope, kit_drum and kit_fx by hand")
                return terms
            if body is None or re.search(r"\bisRelevant\s*\(", body):
                continue  # not here, or declared here and defined in the .cpp
            m = re.search(r"\bclass\s+(?:\[\[[^\]]*\]\]\s*)?" + re.escape(name)
                          + r"\b(?:\s+final)?\s*:([^{;]*)\{", text)
            for base in re.findall(r"(?:public|protected|private)\s+([\w:]+)", m.group(1)) if m else []:
                base = "::".join(p for p in base.split("::") if p not in ("deluge", "gui", "menu_item"))
                if base in seen:
                    continue
                simple = base.split("::")[-1]
                here = [g for g in files if simple != name and class_body(self.fw.code(g), simple) is not None]
                for bfiles in (here, [b for b in find_class_files(self.fw, base) if b not in files]):
                    found = self.kit_terms_found(base, bfiles, seen | {base}) if bfiles else None
                    if found is not None:
                        return found
            return None
        return None

    def check_kit_scope(self, cls: str, spec: dict, walk_scope: str):
        """CLASSES' Kit keys against isRelevant()'s Kit terms (E52): an item whose isRelevant() is false in Kit FX
        (a term false there) must be kit_row-scoped or kit_fx=False; one false in a drum must be kit_drum=False or a
        Kit FX item; one true only in a Kit row, a kit_row item. The "shown when" test walks a Synth only, where
        every Kit term is false, so this is what catches a misread Kit term."""
        terms = self.kit_terms(cls)
        false_in = lambda true: any((t[1:] in true) if t.startswith("!") else (t not in true) for t in terms)
        scope = spec.get("scope")
        if walk_scope == "kit_fx":
            hidden, listed_hidden = false_in(KIT_FX_TRUE), scope == "kit_row" or spec.get("kit_fx") is False
            if hidden != listed_hidden:
                raise SystemExit(f"{cls}: isRelevant() ANDs in {sorted(terms)}, so the Kit FX menu "
                                 f"{'never' if hidden else 'can'} show it, but CLASSES "
                                 f"{'lists' if not listed_hidden else 'skips'} it in Kit FX (scope / kit_fx)")
        else:
            hidden, listed_hidden = false_in(DRUM_TRUE), spec.get("kit_drum") is False or scope == "kit_fx"
            if hidden != listed_hidden:
                raise SystemExit(f"{cls}: isRelevant() ANDs in {sorted(terms)}, so a Kit drum "
                                 f"{'never' if hidden else 'can'} show it, but CLASSES says otherwise (kit_drum)")
            kit_row_only = any(t in ("editingKit", "editingKitRow") for t in terms)
            if kit_row_only != (scope == "kit_row"):
                raise SystemExit(f"{cls}: isRelevant() ANDs in {sorted(terms)}, so only a Kit "
                                 f"{'shows' if kit_row_only else 'need not show'} it, but its CLASSES scope is "
                                 f"{scope}")

    # ---- options
    def enum_members(self, enum_type: str) -> list[str]:
        vals: dict[str, int] = {}
        return parse_enum(self.enum_headers, enum_type, vals)

    def labels(self, cls: str, spec: dict) -> list[str] | None:
        info = self.class_info(cls)
        if spec.get("options_fn") == "getModNames":
            text = self.fw.code("src/deluge/model/global_effectable/global_effectable.cpp")
            body = function_body(text, r"vector<std::string_view>\s+getModNames")
            return [self.strings.get(t, t) for t in re.findall(r"STRING_FOR_\w+", drop_short_ternaries(body))]
        if spec.get("options_class"):
            files = find_class_files(self.fw, spec["options_class"])
            for f in files:
                blocks = options_blocks(self.fw.code(f), self.strings)
                if blocks:
                    return blocks[0]
            return None
        for f in info["files"]:
            blocks = options_blocks(self.fw.code(f), self.strings)
            if blocks:
                return blocks
        return None

    def options(self, item_var: str, cls: str, spec: dict) -> list[dict] | None:
        display = spec.get("display")
        if display == "toggle":
            return [dict(value=0, label="Off"), dict(value=1, label="On")]
        if display == "std50_named":
            return [dict(value=std50_stored(i), label=lab) for i, lab in enumerate(self.named_table(cls, spec))]
        if display != "enum":
            return None
        blocks = [spec["labels"]] if spec.get("labels") else self.labels(cls, spec)
        if blocks is None:
            raise SystemExit(f"{cls}: no getOptions() labels found")
        if cls == "filter::FilterModeSelection":
            # FilterInfo (filter/info.h): the HPF item lists HPF modes from kFirstHPFMode, the LPF item LPF modes
            # from 0; both end with Off.
            members = self.enum_members("FilterMode")
            stored = parse_to_string(self.ftext, "lpfTypeToString")
            hpf_first = members.index("SVF_BAND")
            if item_var.startswith("hpf"):
                labels, mem = blocks[0], members[hpf_first:]
            else:
                labels, mem = blocks[1], members[:members.index("SVF_NOTCH") + 1] + ["OFF"]
            if len(labels) != len(mem):
                raise SystemExit(f"{item_var}: {len(labels)} labels for {len(mem)} filter modes")
            return [dict(value=stored[m], label=lab) for m, lab in zip(mem, labels)]
        labels = [lab for b in (blocks if isinstance(blocks[0], list) else [blocks]) for lab in b]
        labels = [lab for lab in labels if lab not in spec.get("options_drop", [])]
        if spec.get("options_skip"):
            labels = labels[spec["options_skip"]:]
        if spec.get("values"):
            vals = spec["values"]
        elif spec.get("values_define"):
            # One value per index below a firmware #define (the chord types: MAX_CHORD_TYPES).
            rel, define = spec["values_define"]
            m = re.search(r"^#define\s+" + define + r"\s+(\d+)\s*$", self.fw.code(rel), re.M)
            if not m:
                raise SystemExit(f"{cls}: {rel} no longer #defines {define} as a number")
            vals = list(range(int(m.group(1))))
            if len(labels) != len(vals):
                raise SystemExit(f"{cls}: {len(labels)} labels for {define} = {len(vals)}")
        elif spec.get("enum_fn"):
            stored = parse_to_string(self.ftext, spec["enum_fn"])
            members = [m for m in self.enum_members(spec["enum_type"])
                       if not m.startswith(("NUM_", "kNum")) and m not in ("MAX", "NONE_", "LAST")]
            default = stored.get("(default)")
            vals = [stored.get(m, default) for m in members[:len(labels)]]
            if None in vals:
                raise SystemExit(f"{cls}: no stored string for some of {members[:len(labels)]}")
        else:
            vals = list(range(len(labels)))
        if len(vals) < len(labels):
            raise SystemExit(f"{cls}: {len(labels)} labels for {len(vals)} values")
        return [dict(value=v, label=lab) for v, lab in zip(vals, labels)]

    def named_table(self, cls: str, spec: dict) -> list[str]:
        """A std50_named item's names: the firmware's string table it shows at the menu's value, one per 0..50."""
        rel, table = spec["names_table"]
        text = "".join(self.fw.code(f) for f in self.class_info(cls)["files"])
        if not re.search(r"\b" + table + r"\s*\[\s*this->getValue\(\)\s*\]", text):
            raise SystemExit(f"{cls}: its drawValue() no longer shows {table}[getValue()]")
        m = re.search(r"\b" + table + r"\s*=\s*\{(.*?)\};", self.fw.code(rel), re.S)
        if not m:
            raise SystemExit(f"{cls}: no {table} table in {rel}")
        names = re.findall(r'"((?:[^"\\]|\\.)*)"', m.group(1))
        if len(names) != 51:
            raise SystemExit(f"{cls}: {table} has {len(names)} names, not one per menu value 0..50")
        return names

    # ---- pads
    def pads(self):
        fw = self.fw
        text = fw.code("src/deluge/gui/ui/menus.cpp")
        out: dict[str, dict] = {}
        for layer, arr in ((1, "paramShortcutsForSounds"), (2, "paramShortcutsForSoundsSecondLayer")):
            m = re.search(r"MenuItem\*\s*" + arr + r"\s*\[[^\]]*\]\s*\[[^\]]*\]\s*=\s*\{", text)
            body = text[m.end():balanced(text, m.end() - 1) - 1]
            cols = re.findall(r"\{([^{}]*)\}", body)
            if len(cols) != 16:
                raise SystemExit(f"{arr}: {len(cols)} columns, expected 16")
            for x, col in enumerate(cols):
                cells = [c.strip() for c in col.split(",") if c.strip()]
                if len(cells) != 8:
                    raise SystemExit(f"{arr}[{x}]: {len(cells)} pads, expected 8")
                for y, cell in enumerate(cells):
                    if cell.startswith("&"):
                        out.setdefault(cell[1:].split("::")[-1], dict(x=x, y=y, layer=layer))
        stext = fw.code("src/deluge/gui/ui/sound_editor.cpp")
        offset = int(re.search(r"modSourceX\s*=\s*x\s*-\s*(\d+)", stext).group(1))
        src_pads: dict[str, dict] = {}
        for layer, arr in ((1, "modSourceShortcuts"), (2, "modSourceShortcutsSecondLayer")):
            m = re.search(r"PatchSource\s+" + arr + r"\s*\[2\]\s*\[8\]\s*=\s*\{", stext)
            body = stext[m.end():balanced(stext, m.end() - 1) - 1]
            for i, col in enumerate(re.findall(r"\{([^{}]*)\}", body)):
                for y, cell in enumerate(re.findall(r"PatchSource::(\w+)", col)):
                    if cell in self.src_name:
                        src_pads.setdefault(self.src_name[cell], dict(x=offset + i, y=y, layer=layer))
        return out, src_pads

    # ---- cables
    def cable_rules(self):
        """Sound::maySourcePatchToParam's refusals, by param: {param: [(condition text, kind)]}."""
        text = self.fw.code("src/deluge/processing/sound/sound.cpp")
        body = function_body(text, r"PatchCableAcceptance\s+Sound::maySourcePatchToParam")
        squash = lambda s: re.sub(r"\s+", " ", s).strip()  # noqa: E731
        sw = body.index("switch (p)")
        pre = body[:sw]
        unknown = []
        always: list[dict] = []
        when: list[dict] = []
        for cond in re.findall(r"if\s*\((.*?)\)\s*\{\s*return\s+PatchCableAcceptance::DISALLOWED", pre, re.S):
            c = squash(cond)
            rule = CABLE_RULE_TEXT.get(c)
            if rule is None:
                unknown.append(c)
            elif "static" in rule:
                always.append(dict(sources=sorted(self.local_sources), params="global", why=rule["static"],
                                   firmware=c))
            else:
                when.append(dict(sources=sorted(rule["sources_only"]), params="all", when=rule["when"], firmware=c))
        sbody = body[body.index("{", sw) + 1:balanced(body, body.index("{", sw)) - 1]
        # Segments: each `case X:` label, and the code up to the next label. Code runs on through labels (fallthrough)
        # until a top-level return or break.
        parts = re.split(r"(case\s+params::\w+\s*:)", sbody)
        segs: list[tuple[list[str], str]] = []
        labels: list[str] = []
        for part in parts:
            m = re.fullmatch(r"case\s+params::(\w+)\s*:", part.strip())
            if m:
                labels.append(m.group(1))
                continue
            if labels:
                segs.append((labels, part))
                labels = []
        per_param: dict[str, list[dict]] = {}
        for i, (labs, _) in enumerate(segs):
            code = ""
            for _, seg in segs[i:]:
                code += seg
                if re.search(r"(^|\n)\s*(return\b[^;]*;|break\s*;)\s*$", seg.rstrip() + "\n", re.S) or \
                        re.search(r"^\s*(return|break)\b", seg.strip().splitlines()[-1] if seg.strip() else ""):
                    break
            found = []
            for cond in re.findall(r"if\s*\((.*?)\)\s*\{\s*return\s+PatchCableAcceptance::DISALLOWED", code, re.S):
                found.append((squash(cond), False))
            for cond, a, b in re.findall(r"return\s*\((.*?)\)\s*\?\s*PatchCableAcceptance::(\w+)\s*:\s*"
                                         r"PatchCableAcceptance::(\w+)\s*;", code, re.S):
                c = squash(cond)
                if b == "DISALLOWED":
                    found.append((c, True))
                elif a == "DISALLOWED":
                    found.append((c, False))
            # `return PatchCableAcceptance::DISALLOWED;` outside an if: unconditional.
            stripped = re.sub(r"if\s*\(.*?\)\s*\{[^{}]*\}", "", code, flags=re.S)
            if re.search(r"(?<![?:]\s)return\s+PatchCableAcceptance::DISALLOWED\s*;", stripped):
                found.append(("", False))
            for lab in labs:
                per_param.setdefault(lab, []).extend(dict(cond=c, negated=n) for c, n in found)
        for p, conds in sorted(per_param.items()):
            for c in conds:
                rule = CABLE_RULE_TEXT.get(c["cond"])
                if rule is None:
                    unknown.append(c["cond"])
                    continue
                if bool(rule.get("negated")) != c["negated"]:
                    unknown.append(f"{c['cond']} (with the result the other way round)")
                    continue
                if "static_sources" in rule:
                    srcs = rule["static_sources"]
                    srcs = set(self.all_sources) if srcs == "all" else \
                        set(self.all_sources) - {"compressor"} if srcs == "all but compressor" else srcs
                    always.append(dict(sources=sorted(srcs, key=self.all_sources.index), params=[p],
                                       firmware=c["cond"] or "return DISALLOWED"))
                elif "when" in rule:
                    when.append(dict(sources="all", params=[p], when=rule["when"], firmware=c["cond"]))
        if unknown:
            raise SystemExit("Sound::maySourcePatchToParam has conditions CABLE_RULE_TEXT doesn't know: "
                             + "; ".join(sorted(set(unknown))) + "\nRead them and add them to CABLE_RULE_TEXT.")
        # Merge the state rules that share a condition.
        merged: dict[str, dict] = {}
        for w in when:
            key = (w["when"], json.dumps(w["sources"]))
            if key in merged and w["params"] != "all":
                merged[key]["params"] += w["params"]
            else:
                merged[key] = dict(w)
        return always, list(merged.values())

    def statically_refused(self, always, source: str, param: str) -> bool:
        for r in always:
            ps = r["params"]
            if ps == "global":
                if self.pvals[param] >= self.first_global and source in r["sources"]:
                    return True
            elif param in ps and source in r["sources"]:
                return True
        return False

    # ---- the catalogue
    def build(self) -> dict:
        fw = self.fw
        # The Sound menu (a Synth, and each Kit drum), then the Kit FX menu (E52, spec-v2 §13.1).
        items = [dict(it, scope="sound") for it in self.walk()]
        items += [dict(it, scope="kit_fx") for it in self.walk(KIT_FX_ROOT_MENU)]
        pads, src_pads = self.pads()
        writer_text = (fw.code("src/deluge/processing/sound/sound.cpp")
                       + fw.code("src/deluge/model/global_effectable/global_effectable.cpp")
                       + fw.code("src/deluge/model/mod_controllable/mod_controllable_audio.cpp")
                       + fw.code("src/deluge/modulation/arpeggiator.cpp")
                       + fw.code("src/deluge/model/song/song.cpp")
                       + fw.code("src/deluge/model/clip/clip.cpp")
                       + fw.code("src/deluge/model/clip/instrument_clip.cpp"))
        missing_cls = sorted({i["decl"]["cls"] for i in items if i["decl"]["cls"] not in CLASSES})
        if missing_cls:
            raise SystemExit("CLASSES has no entry for: " + ", ".join(missing_cls)
                             + "\nRead each class under src/deluge/gui/menu_item and add it to CLASSES.")
        always, when = self.cable_rules()

        settings: dict[str, dict] = {}
        kit_row: dict[str, dict] = {}  # Settings only a Kit drum has (the Kit-row items, E52)
        kit_fx: dict[str, dict] = {}   # the Kit's own Settings (Kit FX, E52)
        not_settings: dict[str, dict] = {}
        param_setting: dict[str, str] = {}  # patched param -> the single Setting whose item cables to it
        bad_names = []
        for it in items:
            var, d = it["var"], it["decl"]
            cls = d["cls"]
            spec = CLASSES[cls]
            walk_scope, spec_scope = it["scope"], spec.get("scope")
            if not spec.get("not_setting"):
                self.check_kit_scope(cls, spec, walk_scope)
            if walk_scope == "kit_fx" and (spec_scope == "kit_row" or spec.get("kit_fx") is False):
                # The Kit FX menu lists the drum items too, and hides them there (editingKitRow()), and the items
                # a Kit can't use (octaves, octave mode: not editingKitAffectEntire(); the randomizer's sound-only
                # and non-Kit items, which Kit::renderGlobalEffectableForClip also zeroes).
                continue
            if walk_scope == "kit_fx" and isinstance(spec.get("kit_fx"), dict):
                spec = dict(spec, **spec["kit_fx"])  # what differs in Kit FX (the Note mode: no Kit row there)
            if walk_scope == "sound" and spec_scope == "kit_fx":
                spec = dict(spec, not_setting="Kit FX only (the Kit's own param)")
            into = kit_fx if walk_scope == "kit_fx" else kit_row if spec_scope == "kit_row" else settings
            info = self.class_info(cls)
            menu_item = dict(var=var, **{"class": info["qualified"]}, namespace=d["ns"], decl=f"{d['file']}:{d['line']}")
            if spec.get("not_setting"):
                not_settings.setdefault(var, dict(var=var, **{"class": info["qualified"]}, menu_path=it["path"],
                                                  reason=spec["not_setting"]))
                continue
            args = d["args"]
            idx = self.index_of(var, it["osc"])
            label = it["path"][-1]
            kind = spec["kind"]
            if walk_scope == "kit_fx":
                if kind in (P, "sound", "source", "cable", "dx7"):
                    raise SystemExit(f"{var} ({cls}): the Kit FX menu reaches a {kind} item, which a Kit can't hold")
                if kind == "arp":
                    # A Kit file doesn't store the Kit arpeggiator's ArpeggiatorSettings (Kit::writeDataToFile; only
                    # its unpatched params): the clip holds them, as a song file does.
                    kind = "clip"
            shown_if = SHOWN_IF.get(cls) or ("True" if spec["shown"] == "always" else None)
            if shown_if is None and spec["kind"] not in ("song", "clip"):
                raise SystemExit(f"{cls}: shown isn't \"always\" but SHOWN_IF has no expression for it")
            src_m = re.match(r"(osc|source|sample|file|modulator)(\d)", var)
            source = int(src_m.group(2)) if src_m else (it["osc"] - 1 if it["osc"] is not None else 0)
            base = dict(label=label, menu_path=it["path"], menu_item=menu_item, source=source,
                        entered_through=it["via"], shown=spec["shown"],
                        shown_if=shown_if, hidden_reason=None if spec["shown"] == "always" else spec.get("hidden") or
                        f"Shown when {spec['shown']}")
            # The param the item edits (params) or patches to (fields, cables).
            pm = re.findall(r"params::(\w+)", args) or ([spec["param"]] if spec.get("param") else [])
            param = None
            if pm:
                pname = pm[0]
                ints = re.findall(r"(?<![\w.])(\d+)(?![\w.])", args)
                off = int(ints[-1]) if cls in OFFSET_CLASSES and ints else 0
                if pname in self.patched_names:
                    pname = self.patched_by_id[self.pvals[pname] + off]
                param = pname
            entries = []
            if var in REVERB_SIDECHAIN:
                name = REVERB_SIDECHAIN[var]
                e = dict(base, name=name, stored_in="song", value_type="number", display=spec["display"])
                if name.endswith(".sync"):
                    e.update(note=f"one text value `<syncType>:<syncLevel>`, as every sync; the menu offers the "
                                  f"first {self.sync_menu_size(cls)} options (syncType 0), and the song file stores "
                                  f"only the syncLevel")
                else:
                    e.update(range=[0, 50], note="the menu's 0..50; the song file stores the rate table's value")
                e.update(shown="reverb sidechain volume is not Auto", shown_if=None,
                         hidden_reason="The reverb's sidechain volume is Auto")
                entries.append(e)
            elif kind in (P, U):
                if param is None:
                    raise SystemExit(f"{var}: a param item with no param")
                name = (self.kit_xml_name if walk_scope == "kit_fx" else self.xml_name).get(param)
                if not name:
                    raise SystemExit(f"{var}: {param} isn't written by the preset writer")
                e = dict(base, name=name, stored_in=kind, param=param, value_type="number", display=spec["display"])
                cn = self.cable_name.get(param)
                if name == VOLUME_SETTING:
                    # The menu never makes a cable to its own param: see reroute().
                    e["note"] = ("patching Volume makes a cable to volume (LOCAL_VOLUME) or, from the compressor, "
                                 "volumePostReverbSend: the menu's reroute; cable_destinations has both")
                elif kind == P and cn and cn != name.split(".")[-1]:
                    e["patch_cable_name"] = cn
                entries.append(e)
                if kind == P:
                    param_setting.setdefault(param, name)
            elif kind == "cable":
                src = re.findall(r"PatchSource::(\w+)", args)
                e = dict(base, name=None, stored_in="cable", value_type="number", display="cable",
                         cable=dict(source=self.src_name[src[0]] if src else "compressor", param=param))
                entries.append(e)
            elif spec.get("dx7_params"):
                entries.extend(self.dx7_entries(base, idx))
            else:
                names = spec["names"]
                for k, tmpl in enumerate(names):
                    name = tmpl.replace("{n}", str(idx)).replace("{part}", "modulator" if var.startswith("modulator")
                                                                 else "osc")
                    name = name.replace("{slot}", "hpf" if var.startswith("hpf") else "lpf")
                    if kind == "clip" and spec["kind"] == "arp":
                        name = "clip." + name
                    e = dict(base, name=name, stored_in=kind, value_type=spec.get("value_type", "number"),
                             display=spec["display"])
                    e.update(spec.get("per_name", {}).get(tmpl, {}))  # what differs for this name (E53)
                    if spec.get("stores"):
                        e["stores"] = [s.replace("{n}", str(idx)) for s in spec["stores"]]
                    if spec["display"] == "cents":
                        e["display"] = "semitones" if k == 0 else "cents"
                        e["range"] = [-96, 96] if k == 0 else [-50, 49]
                    entries.append(e)
            for e in entries:
                e.setdefault("route", spec.get("route") or {P: "patched", U: "unpatched", "cable": "cable"}.get(
                    e["stored_in"], "menu"))
                if isinstance(e.get("read_only"), str):  # a per_name reason
                    e["read_only_reason"] = e["read_only"]
                    e["read_only"] = True
                elif spec.get("read_only"):
                    e["read_only"] = True
                    e["read_only_reason"] = spec["read_only"]
                if spec.get("display") in ("enum", "toggle", "std50_named") and "options" not in e:
                    e["options"] = self.options(var, cls, spec)
                    if e["options"] and all(isinstance(o["value"], str) for o in e["options"]):
                        e["value_type"] = "text"
                for key in ("range", "display_range", "display_map"):
                    if spec.get(key) is not None and key not in e:
                        e[key] = spec[key]
                if e["display"] == "rate_table" and "range" not in e:
                    table = self.rate_table(cls)
                    e["range"], e["display_range"], e["display_table"] = [min(table), max(table)], [0, 50], table
                self.fill_range(e)
                if "note" in e and "{n}" in e["note"]:
                    e["note"] = e["note"].replace("{n}", str(idx))
                if spec.get("note") and "note" not in e:
                    note = spec["note"].replace("{n}", str(idx))
                    e["note"] = note.replace("{A}", "AB"[idx - 1]) if "{A}" in note else note
                e["not_in_preset"] = e["stored_in"] in ("song", "clip")
                if into is settings and spec.get("kit_drum") is False:
                    e["in_kit_drum"] = False
                if e["not_in_preset"]:
                    # Never saved, so the menu's own value: one rule for all of them, but a sync is text as every
                    # sync is (G30's GUI and E51's Engine).
                    e["value_type"] = "text" if e["display"] == "sync" else "number"
                    e.pop("stores", None)
                    if e.get("options") and any(isinstance(o["value"], str) for o in e["options"]):
                        # An item whose class stores a string (the Kit arpeggiator's, E52): the menu's index.
                        e["options"] = [dict(value=i, label=o["label"]) for i, o in enumerate(e["options"])]
                    if e.get("options"):
                        e["range"] = [e["options"][0]["value"], e["options"][-1]["value"]]
                    if e["value_type"] == "number":
                        e["display_range"] = e["range"]
                e["cuts_voices"] = bool(e.get("cuts_voices", spec.get("cuts_voices")))
                if "pad" not in e:  # (a per_name entry may have none)
                    e["pad"] = pads.get(var) if walk_scope == "sound" else None  # Kit FX has a grid of its own
                e["roll_area"] = self.roll_area(e) if into is settings else None
                if e["stored_in"] not in (P, U, "cable") and not e["not_in_preset"]:
                    # Every tag on the path and the attribute must be a string the writer writes.
                    for part in (e.get("stores") or [e["name"]]):
                        for tag in part.split("."):
                            if f'"{tag}"' not in writer_text:
                                bad_names.append(f"{e['name']} ({tag})")
                key = e["name"] or f"cable:{var}"
                if key in into:
                    into[key]["menu_paths"].append(it["path"])
                    continue
                e["menu_paths"] = [it["path"]]
                into[key] = e
        if bad_names:
            raise SystemExit("Setting names the preset writer never writes (fix CLASSES): " + ", ".join(bad_names))

        destinations = self.cable_destinations(param_setting)
        for d in destinations:
            for t in d["targets"]:
                t["refused"] = [src for src in t["sources"] if self.statically_refused(always, src, t["param"])]
        dest_by_param_source = {(t["param"], s): d["name"] for d in destinations for t in d["targets"]
                                for s in t["sources"]}
        out_settings = []
        for key, e in settings.items():
            if e["stored_in"] == "cable":
                c = e.pop("cable")
                dest = dest_by_param_source[(self.reroute(c["source"], c["param"]), c["source"])]
                e["cable"] = dict(source=c["source"], destination=dest)
                e["name"] = f"{c['source']}->{dest}"
                e["note"] = ("a patch cable shown as a row; its value is the cable's amount; the name is the cable "
                             "`source->destination`")
            if len(e["menu_paths"]) == 1:
                e.pop("menu_paths")
            out_settings.append(self.order(e))
        for p, name in param_setting.items():
            for e in out_settings:
                if e["name"] == name:
                    e["cable_destination"] = True

        names = [e["name"] for e in out_settings]
        dupes = sorted({n for n in names if names.count(n) > 1})
        if dupes:
            raise SystemExit("two Settings share a name: " + ", ".join(dupes))
        self.mark_changes_shown(out_settings)
        out_settings = [self.order(e) for e in out_settings]
        out_kit_row, out_kit_fx = self.kit_lists(kit_row, kit_fx, out_settings)

        rules = self.rules_section(always, when)
        patched = []
        for pid in sorted(self.patched_by_id):
            n = self.patched_by_id[pid]
            patched.append(dict(id=n, index=pid, scope="local" if pid < self.first_global else "global",
                                patch_cable_name=self.cable_name.get(n), file_name=self.xml_name.get(n),
                                settings=sorted(e["name"] for e in out_settings if e.get("param") == n)))
        unpatched = [dict(id=n, file_name=self.xml_name.get(n),
                          settings=sorted(e["name"] for e in out_settings if e.get("param") == n))
                     for n in self.unpatched_names]
        used = sorted({it["decl"]["cls"] for it in items} | {"AudioInterpolation"})
        class_hashes = {}
        for c in used:
            files = self.class_files.get(c) or find_class_files(fw, c)
            files = files + [f for f in base_class_files(fw, c, files) if f not in files]
            class_hashes[c] = dict(files=files, sha256=fw.sha(files))
        class_file_set = {f for h in class_hashes.values() for f in h["files"]}
        cat = dict(
            about="The settings catalogue (spec-v2 §4), generated by tools/sound_catalogue.py from the firmware; "
                  "its docstring has the schema. Do not edit by hand.",
            schema=SCHEMA,
            counts=dict(settings=len(out_settings), not_in_preset=sum(e["not_in_preset"] for e in out_settings),
                        read_only=sum(bool(e.get("read_only")) for e in out_settings),
                        kit_row_settings=len(out_kit_row), kit_fx_settings=len(out_kit_fx),
                        not_settings=len(not_settings), cable_destinations=len(destinations),
                        patched_params=len(patched), unpatched_params=len(unpatched),
                        patch_sources=len(self.sources)),
            settings=out_settings,
            kit_row_settings=out_kit_row,
            kit_fx_settings=out_kit_fx,
            not_settings=list(not_settings.values()),
            cable_destinations=destinations,
            cable_rules=rules,
            patch_sources=[dict(name=self.src_name[s], id=s,
                                scope="global" if self.svals[s] < self.svals["ENVELOPE_0"] else "local",
                                pad=src_pads.get(self.src_name[s])) for s in self.sources],
            patched_params=patched,
            unpatched_params=unpatched,
            class_hashes=class_hashes,
        )
        cat["menus_includes"] = []
        for h in re.findall(r'^#include\s+"([^"]+)"', fw.text("src/deluge/gui/ui/menus.cpp"), re.M):
            here = os.path.normpath(os.path.join("gui/ui", h))  # a quoted include looks beside menus.cpp first
            if (fw.root / "src/deluge" / here).exists():
                h = here
            if not h.endswith(".inc"):
                cat["menus_includes"].append(h)
        cat["input_hashes"] = {f: fw.sha([f]) for f in sorted(fw.read_files - class_file_set)}
        return cat

    def kit_lists(self, kit_row: dict[str, dict], kit_fx: dict[str, dict], sound: list[dict]):
        """The Kit's two lists (E52, spec-v2 §13.1), ordered like the sound's. A kit-row Setting named like a sound
        Setting replaces it in a drum (`replaces`: the Note mode, whose drum item offers the drum modes only). A Kit
        FX Setting shows or hides others as the sound's of the same name does (the filter modes, Mod-FX type,
        stutter direction)."""
        by_name = {e["name"]: e for e in sound}
        d = self.decls[DRUM_NAME_ITEM]
        info = self.class_info(d["cls"])
        name_row = dict(name="name", label="Name", menu_path=["Name"], source=0, stored_in="drum", value_type="text",
                        display="text", shown="always", shown_if="True", hidden_reason=None, route="drum_name",
                        menu_item=dict(var=DRUM_NAME_ITEM, **{"class": info["qualified"]}, namespace=d["ns"],
                                       decl=f"{d['file']}:{d['line']}"),
                        note="the drum's name (<name>), which its row shows; the Engine sets it (Drum::drumName), not "
                             "the rename action")
        out_row = [self.order(name_row)]
        for e in kit_row.values():
            e.pop("menu_paths") if len(e.get("menu_paths", [])) == 1 else None
            e["changes_shown"] = False
            if e["name"] in by_name:
                e["replaces"] = True
            out_row.append(self.order(e))
        out_fx = []
        for e in kit_fx.values():
            e.pop("menu_paths") if len(e.get("menu_paths", [])) == 1 else None
            out_fx.append(e)
        # From Kit FX's own "shown when", not by name: the Kit arpeggiator's mode is clip.arpeggiator.arpMode.
        self.mark_changes_shown(out_fx, KIT_FX_SHOWN_IF_STATE)
        out_fx = [self.order(e) for e in out_fx]
        for lst, what in ((out_row, "kit_row_settings"), (out_fx, "kit_fx_settings")):
            names = [e["name"] for e in lst]
            dupes = sorted({n for n in names if names.count(n) > 1})
            if dupes:
                raise SystemExit(f"two {what} share a name: " + ", ".join(dupes))
        return out_row, out_fx

    @staticmethod
    def index_of(var: str, osc: int | None) -> int | None:
        if osc is not None:
            return osc
        m = re.match(r"(osc|source|sample|file|modulator)(\d)", var)
        if m:
            return int(m.group(2)) + 1
        m = re.match(r"(env|lfo)(\d)", var)
        return int(m.group(2)) if m else None

    def dx7_entries(self, base: dict, osc: int) -> list[dict]:
        """The DX7 voice's Settings (E54): every parameter DxParam edits (bytes 0 to 143 of DxPatch::params, and the
        random detune it keeps beside them), with its limit and label from param.cpp, then the voice's transpose and
        name (bytes 144 to 154), which a bank load sets and the menu doesn't. Byte 155 (the operators' on/off, the
        keyboard's DX column) isn't a Setting."""
        text = self.fw.code(DX7_PARAM_CPP)

        def array(name: str) -> list[str]:
            m = re.search(r"\b" + name + r"\s*\[[^\]]*\]\s*=?\s*\{([^}]*)\}", text)
            if not m:
                raise SystemExit(f"{DX7_PARAM_CPP}: no array {name}")
            return [v.strip().strip('"') for v in m.group(1).split(",") if v.strip()]

        op_limits = [int(v) for v in array("upper_limit_op_param")]
        voice_limits = [int(v) for v in array("upper_limit_global_param")]
        op_labels, voice_labels = array("desc_op_long"), array("desc_global_long")
        curves, shapes = array("curves"), array("shapes_long")
        if not (len(op_limits) == len(op_labels) == len(DX7_OP_NAMES) == 21
                and len(voice_limits) == len(voice_labels) == len(DX7_VOICE_NAMES)):
            raise SystemExit(f"{DX7_PARAM_CPP}: the DX7 parameter lists changed length: update DX7_OP_NAMES and "
                             "DX7_VOICE_NAMES (E54)")
        prefix = f"osc{osc}.dx7patch"
        stores = [prefix]

        def entry(name, label, path, limit, **extra):
            e = dict(base, name=name, label=label, menu_path=base["menu_path"] + path, stored_in="dx7",
                     value_type="number", display="int", range=[0, limit], stores=stores)
            e.update(extra)  # (may replace the range)
            return e

        def shaped(param: str, limit: int) -> dict:
            if param in ("leftCurve", "rightCurve"):
                return dict(display="enum", options=[dict(value=v, label=curves[v]) for v in range(limit + 1)])
            if param == "oscMode":
                return dict(display="enum", options=[dict(value=0, label="ratio"), dict(value=1, label="fixed")])
            if param == "lfoWaveform":
                # The DX7 has six LFO waves; DxParam stops at five. The Engine takes up to DX7_LFO_WAVE_MAX, what the
                # firmware's bank reader can unpack, so an undo of a load puts the value back.
                return dict(display="enum", range=[0, DX7_LFO_WAVE_MAX],
                            options=[dict(value=v, label=shapes[v]) for v in range(len(shapes))],
                            note=f"the Deluge's menu goes up to {shapes[limit]} ({limit}); a bank voice may hold "
                                 f"{shapes[-1]} ({len(shapes) - 1}), or up to {DX7_LFO_WAVE_MAX} as the firmware's "
                                 f"bank reader unpacks the field. {len(shapes)} to {DX7_LFO_WAVE_MAX} have no name: "
                                 "show the number. The firmware's LFO plays 5 and over as a flat line (dx7note.cpp "
                                 "lfoPhaseToValue's default)")
            if param in ("oscKeySync", "lfoKeySync"):
                return dict(display="toggle", options=[dict(value=0, label="Off"), dict(value=1, label="On")])
            if param == "algorithm":
                return dict(display_range=[1, limit + 1], display_map={str(v): v + 1 for v in range(limit + 1)},
                            note="the DX7's algorithm 1 to 32, stored from 0")
            if param == "detune":
                return dict(display_range=[-7, 7], display_map={str(v): v - 7 for v in range(limit + 1)},
                            note="shown as stored - 7 (-7 to 7), as the menu shows it")
            return {}

        def voice(i: int) -> dict:
            group = "pitch envelope" if i < 8 else "lfo" if i >= 11 else None
            param = DX7_VOICE_NAMES[i]
            return entry(f"{prefix}.{param}", voice_labels[i], [group] if group else [], voice_limits[i],
                         **shaped(param, voice_limits[i]))

        # In DxGlobalParams' order: algorithm, feedback, sync, operators 1 to 6 (DxPatch::params holds operator 6
        # first: DxParam::getTitle's '6' - op), the pitch envelope, the LFO.
        out = [voice(i) for i in (8, 9, 10)]
        for op in range(1, 7):
            for i, param in enumerate(DX7_OP_NAMES):
                out.append(entry(f"{prefix}.op{op}.{param}", op_labels[i], [f"operator {op}"], op_limits[i],
                                 **shaped(param, op_limits[i])))
        out += [voice(i) for i in [*range(8), *range(11, 18)]]
        out.append(entry(f"osc{osc}.dx7randomdetune", "random detune", [], 99, stores=None,
                         note="DxParam's random detune (its param -1), kept beside the 156 bytes and written as "
                              "dx7randomdetune when it isn't 0"))
        out.append(entry(f"{prefix}.transpose", "transpose", [], 48,
                         note="the DX7 voice's transpose (24 is C3), which a bank load sets; the Deluge's menu "
                              "doesn't edit it and its DX7 engine doesn't read it"))
        out.append(entry(f"{prefix}.name", "voice name", [], 0, value_type="text", display="text", range=None,
                         note="the DX7 voice's 10 characters as the patch holds them (a bank load sets them; the "
                              "Deluge's menu doesn't edit them): ten characters, each byte as its Latin-1 "
                              "character; a shorter name is padded with spaces"))
        return out

    @staticmethod
    def fill_range(e: dict):
        d = e["display"]
        if "range" in e:
            return
        if d in ("std50", "std50_named", "pan25"):
            e["range"] = [INT32_MIN, INT32_MAX]
        elif d == "half50":
            e["range"] = [0, INT32_MAX]
        elif d == "cable":
            e["range"] = [-CABLE_MAX, CABLE_MAX]
        elif d == "int" and e["stored_in"] in (P, U):
            e["range"] = [INT32_MIN, INT32_MAX]
        if d in ("std50", "std50_named", "half50"):
            e.setdefault("display_range", [0, 50])
        elif d == "pan25":
            e.setdefault("display_range", [-25, 25])
        elif d == "cable":
            e.setdefault("display_range", [-5000, 5000])
        elif d == "toggle":
            e["range"] = [0, 1]

    @staticmethod
    def roll_area(e: dict) -> str | None:
        if e["not_in_preset"]:
            return None
        if e["stored_in"] == "cable":
            return "modulation"  # §8.5: modulation is the LFOs and the cables, so ducking too
        if e["name"] == "defaultParams.noiseVolume" or e["name"].startswith("unison."):
            return "oscillators"  # §8.2: unison and detune are timbre
        return MENU_SECTIONS_AREA.get(e["menu_path"][0])

    def rate_table(self, cls: str) -> list[int]:
        """A rate_table item's table, each entry shifted as the item writes it: entry i is what menu value i stores."""
        text = "".join(self.fw.code(f) for f in self.class_info(cls)["files"])
        m = re.search(r"(\w+RateTable)\[this->getValue\(\)\]\s*<<\s*(\d+)", text)
        if not m:
            raise SystemExit(f"{cls}: no rate table write found")
        tables = self.fw.code("src/deluge/util/lookuptables/lookuptables.cpp")
        t = re.search(r"\b" + m.group(1) + r"\s*\[\s*\d+\s*\]\s*=\s*\{([^}]*)\}", tables)
        vals = [int(v) for v in re.findall(r"-?\d+", t.group(1))]
        if len(vals) != 51:
            raise SystemExit(f"{cls}: {m.group(1)} has {len(vals)} entries, not the menu's 51")
        return [v << int(m.group(2)) for v in vals]

    def sync_menu_size(self, cls: str) -> int:
        text = "".join(self.fw.code(f) for f in self.class_info(cls)["files"])
        m = re.search(r"size_t\s+size\(\)\s*override\s*\{\s*return\s+(\d+)", text)
        if not m:
            raise SystemExit(f"{cls}: no size() found")
        return int(m.group(1))

    def reroute(self, source: str, param: str) -> str:
        """The menu's Volume reroute (patch_cable_strength/regular.cpp): a cable made on Volume goes to
        GLOBAL_VOLUME_POST_REVERB_SEND if allowed, else LOCAL_VOLUME."""
        if param != "GLOBAL_VOLUME_POST_FX":
            return param
        return "GLOBAL_VOLUME_POST_REVERB_SEND" if source == "compressor" else "LOCAL_VOLUME"

    def check_reroute(self):
        text = self.fw.code("src/deluge/gui/menu_item/patch_cable_strength/regular.cpp")
        body = function_body(text, r"MenuPermission\s+Regular::checkPermissionToBeginSession")
        order = re.findall(r"patchingParamSelected\s*(?:==|=)\s*deluge::modulation::params::(\w+)", body)
        if order != ["GLOBAL_VOLUME_POST_FX", "GLOBAL_VOLUME_POST_REVERB_SEND", "LOCAL_VOLUME"]:
            raise SystemExit("the Volume reroute in patch_cable_strength/regular.cpp changed: " + ", ".join(order))

    def cable_destinations(self, param_setting: dict[str, str]) -> list[dict]:
        self.check_reroute()
        srcs = self.all_sources
        dests: dict[str, dict] = {}

        def add(name, param, sources, setting=None):
            d = dests.setdefault(name, dict(name=name, targets=[], setting=setting))
            d["targets"].append(dict(param=param, patch_cable_name=self.cable_name[param], sources=sources))

        for pid in sorted(self.patched_by_id):
            p = self.patched_by_id[pid]
            if p == "GLOBAL_VOLUME_POST_FX":
                add("cable.volumePostFX", p, list(srcs))
            elif p == "LOCAL_VOLUME":
                add(VOLUME_SETTING, p, [s for s in srcs if s != "compressor"], setting=VOLUME_SETTING)
                add(CABLE_NAME_OVERRIDES[p], p, ["compressor"])
            elif p == "GLOBAL_VOLUME_POST_REVERB_SEND":
                add(VOLUME_SETTING, p, ["compressor"], setting=VOLUME_SETTING)
                add("cable.volumePostReverbSend", p, [s for s in srcs if s != "compressor"])
            elif p in param_setting and param_setting[p] != VOLUME_SETTING:
                add(param_setting[p], p, list(srcs), setting=param_setting[p])
            else:
                name = CABLE_NAME_OVERRIDES.get(p, "cable." + self.cable_name[p])
                # x -> pitch is dropped on read (readPatchCablesFromFile), so it has no name.
                add(name, p, [s for s in srcs if not (s == "x" and p == "LOCAL_PITCH_ADJUST")])
        self.check_dropped_on_read()
        return list(dests.values())

    def check_dropped_on_read(self):
        text = self.fw.code("src/deluge/modulation/patch/patch_cable_set.cpp")
        if not re.search(r"source\s*==\s*PatchSource::X\s*&&\s*destinationParamDescriptor\.isSetToParamWithNoSource"
                         r"\(\s*params::LOCAL_PITCH_ADJUST\s*\)\)\s*\{[^}]*goto\s+abandonThisCable", text, re.S):
            raise SystemExit("readPatchCablesFromFile no longer drops x -> pitch: re-read it (cable_destinations)")

    def rules_section(self, always, when) -> dict:
        return dict(
            note="From Sound::maySourcePatchToParam (processing/sound/sound.cpp): `always` pairs are refused whatever "
                 "the sound's state, `when` ones in the state named. A cable the firmware refuses may be kept from a "
                 "file and deleted (amount 0), never made or changed (spec-v2 §5.3, §5.4). EDITABLE (a source not "
                 "active yet) counts as allowed.",
            always=always,
            when=when,
            dropped_on_read=[dict(source="x", param="LOCAL_PITCH_ADJUST",
                                  firmware="readPatchCablesFromFile (modulation/patch/patch_cable_set.cpp): "
                                           "`goto abandonThisCable`")],
            menu_reroute=dict(
                setting=VOLUME_SETTING,
                firmware="gui/menu_item/patch_cable_strength/regular.cpp checkPermissionToBeginSession",
                rule="a cable made on Volume (GLOBAL_VOLUME_POST_FX, which nothing may patch to) goes to "
                     "GLOBAL_VOLUME_POST_REVERB_SEND where the source may patch there (only compressor), else to "
                     "LOCAL_VOLUME"),
            unpatched_destinations=dict(
                finding="fileStringToParam(UNPATCHED_SOUND, name, allowPatched=true) searches every param from 0 to "
                        "kUnpatchedAndPatchedMaximum, unpatched ones included, so `<patchCable destination=\"portamento\">` "
                        "reads as a cable to UNPATCHED_START + UNPATCHED_PORTAMENTO. readPatchCablesFromFile keeps it. "
                        "patchCableIsUsable asks maySourcePatchToParam, which refuses a local source (the param is "
                        "above FIRST_GLOBAL) but allows a global one (lfo1, lfo3, compressor): the patcher then treats "
                        "the cable as one to a global param past the end of the patched set. A likely firmware bug, "
                        "tracked in gismya/deluge-engine#205; its fix belongs in the firmware fork's "
                        "docs/upstream-candidates.md (gismya/deluge-generative).",
                sources_kept_usable=["lfo1", "lfo3", "compressor"],
                firmware=["modulation/params/param.cpp fileStringToParamConst",
                          "modulation/patch/patch_cable_set.cpp readPatchCablesFromFile, patchCableIsUsable"]),
        )

    @staticmethod
    def mark_changes_shown(settings: list[dict], state: dict[str, list[str]] = SHOWN_IF_STATE):
        """`changes_shown` for each Setting another's "shown when" reads (spec-v2 §5.4's first pass). state: the names
        a "shown when" may read and the Settings each stands for (KIT_FX_SHOWN_IF_STATE for Kit FX)."""
        by_name = {e["name"]: e for e in settings}
        for e in settings:
            e["changes_shown"] = False
        # The Song reverb's items (spec-v2 §15, not_in_preset, so no shown_if): HPF and LPF show for the Mutable and
        # Digital models (reverb/hpf.h, lpf.h), the sidechain's other items when its volume isn't Auto.
        for name in ("song.reverb.model", "song.reverb.compressor.volume"):
            if name in by_name:
                by_name[name]["changes_shown"] = True
        for e in settings:
            if e["not_in_preset"] or e.get("shown_if") is None:
                continue
            try:
                tree = ast.parse(e["shown_if"], mode="eval")
            except SyntaxError as err:
                raise SystemExit(f"{e['name']}: shown_if isn't an expression: {err}")
            for node in ast.walk(tree):
                if isinstance(node, ast.Name):
                    if node.id not in state:
                        raise SystemExit(f"{e['name']}: shown_if reads `{node.id}`, which this list's "
                                         f"\"shown when\" state (SHOWN_IF_STATE, KIT_FX_SHOWN_IF_STATE) doesn't know")
                    for target in state[node.id]:
                        if target not in by_name:
                            raise SystemExit(f"{e['name']}: shown_if reads `{node.id}`, which is {target}, not "
                                             f"in the same list")
                        by_name[target]["changes_shown"] = True

    @staticmethod
    def order(e: dict) -> dict:
        keys = ["name", "label", "menu_path", "menu_paths", "menu_item", "source", "entered_through", "stored_in", "param",
                "patch_cable_name", "cable", "stores", "value_type", "range", "display", "display_range", "display_map",
                "display_table", "options", "shown", "shown_if", "hidden_reason", "route", "read_only",
                "read_only_reason", "roll_area", "cuts_voices", "changes_shown", "cable_destination", "pad",
                "not_in_preset", "in_kit_drum", "replaces", "note"]
        out = {k: e[k] for k in keys if e.get(k) is not None and e.get(k) is not False}
        if e.get("in_kit_drum") is False:
            out["in_kit_drum"] = False  # only a Synth shows it; a drum hides it (KIT_DRUM_HIDDEN)
        out["source"] = e.get("source", 0)
        for k in ("cuts_voices", "changes_shown", "not_in_preset", "read_only", "cable_destination"):
            out.setdefault(k, bool(e.get(k)))
        out.setdefault("pad", None)
        out.setdefault("roll_area", None)
        out.setdefault("hidden_reason", None)
        return {k: out[k] for k in keys if k in out}


def build(firmware_dir: Path) -> dict:
    return Builder(Path(firmware_dir)).build()


# --------------------------------------------------------------------------------------------------------------
def dart_str(s: str) -> str:
    return "'" + s.replace("\\", "\\\\").replace("'", "\\'").replace("$", "\\$").replace("\n", "\\n") + "'"


def dart_val(v) -> str:
    if v is None:
        return "null"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, str):
        return dart_str(v)
    raise TypeError(v)


def render_dart(cat: dict) -> str:
    lines = [
        "// GENERATED by tools/sound_catalogue.py from the firmware. Do not edit by hand: regenerate.",
        "// The settings catalogue (spec-v2 §4); catalogue/sound-menu.json has the same data and the generator's",
        "// docstring its schema.",
        "// ignore_for_file: lines_longer_than_80_chars",
        "",
        "/// A choice's stored value (an int or the file's string) and its label.",
        "class CatalogueOption {",
        "  const CatalogueOption(this.value, this.label);",
        "  final Object value;",
        "  final String label;",
        "}",
        "",
        "/// A place on the 16 x 8 shortcut grid: x from the left, y from the bottom, layer 1 or 2.",
        "class CataloguePad {",
        "  const CataloguePad(this.x, this.y, this.layer);",
        "  final int x;",
        "  final int y;",
        "  final int layer;",
        "}",
        "",
        "/// One Setting: one value the preset file stores.",
        "class CatalogueSetting {",
        "  const CatalogueSetting({",
        "    required this.name,",
        "    required this.label,",
        "    required this.menuPath,",
        "    required this.storedIn,",
        "    required this.route,",
        "    required this.valueType,",
        "    required this.display,",
        "    this.param,",
        "    this.patchCableName,",
        "    this.cableSource,",
        "    this.cableDestination,",
        "    this.min,",
        "    this.max,",
        "    this.displayMin,",
        "    this.displayMax,",
        "    this.displayMap,",
        "    this.displayTable,",
        "    this.stores,",
        "    this.options,",
        "    this.shown = 'always',",
        "    this.hiddenReason,",
        "    this.readOnly = false,",
        "    this.rollArea,",
        "    this.cutsVoices = false,",
        "    this.changesShown = false,",
        "    this.isCableDestination = false,",
        "    this.pad,",
        "    this.notInPreset = false,",
        "    this.inKitDrum = true,",
        "    this.replaces = false,",
        "  });",
        "  final String name;",
        "  final String label;",
        "  final List<String> menuPath;",
        "  final String storedIn;",
        "  final String route;",
        "  final String valueType;",
        "  final String display;",
        "  final String? param;",
        "  final String? patchCableName;",
        "  final String? cableSource;",
        "  final String? cableDestination;",
        "  final int? min;",
        "  final int? max;",
        "  final int? displayMin;",
        "  final int? displayMax;",
        "  /// Stored value -> shown value where the menu shows another (Max Voices: 127 -> 0).",
        "  final Map<int, int>? displayMap;",
        "  /// A rate_table Setting's table: entry i is what the menu's value i stores.",
        "  final List<int>? displayTable;",
        "  /// The file values a compound Setting stands for (a sync: its syncType and syncLevel).",
        "  final List<String>? stores;",
        "  final List<CatalogueOption>? options;",
        "  final String shown;",
        "  final String? hiddenReason;",
        "  final bool readOnly;",
        "  final String? rollArea;",
        "  final bool cutsVoices;",
        "  /// Another Setting shows or hides with it: an edit applies it in the first pass (spec-v2 §5.4).",
        "  final bool changesShown;",
        "  final bool isCableDestination;",
        "  final CataloguePad? pad;",
        "  final bool notInPreset;",
        "  /// False for a Setting only a Synth shows: a Kit drum hides it with [kitDrumHiddenReason] (spec-v2 §13.1).",
        "  final bool inKitDrum;",
        "  /// A kit-row Setting that takes the place, in a drum, of the sound Setting of the same name.",
        "  final bool replaces;",
        "}",
        "",
        "/// One firmware param a cable destination name stands for, and the sources it stands for it from.",
        "class CableTarget {",
        "  const CableTarget(this.param, this.patchCableName, this.sources, {this.refused = const []});",
        "  final String param;",
        "  final String patchCableName;",
        "  final List<String> sources;",
        "",
        "  /// The sources the firmware refuses here whatever the sound's state (Sound::maySourcePatchToParam).",
        "  final List<String> refused;",
        "}",
        "",
        "/// A cable the firmware refuses only in some state of the sound (Sound::maySourcePatchToParam):",
        "/// [sources] to [params] (null: all) while [firmware]'s condition holds.",
        "class CableStateRule {",
        "  const CableStateRule(this.sources, this.params, this.when, this.firmware);",
        "  final List<String>? sources;",
        "  final List<String>? params;",
        "  final String when;",
        "  final String firmware;",
        "}",
        "",
        "/// A cable destination's protocol name (spec-v2 §5.3).",
        "class CableDestination {",
        "  const CableDestination(this.name, this.targets, {this.setting});",
        "  final String name;",
        "  final List<CableTarget> targets;",
        "  final String? setting;",
        "}",
        "",
        "/// A patch-cable source: its file name, whether it is global (one per sound), and its pad.",
        "class CatalogueSource {",
        "  const CatalogueSource(this.name, this.global, this.pad);",
        "  final String name;",
        "  final bool global;",
        "  final CataloguePad? pad;",
        "}",
        "",
        "/// Every Setting, in menu order.",
        "const catalogueSettings = <CatalogueSetting>[",
    ]

    def pad(p):
        return f"CataloguePad({p['x']}, {p['y']}, {p['layer']})" if p else None

    def setting_line(e):
        args = [f"name: {dart_str(e['name'])}", f"label: {dart_str(e['label'])}",
                "menuPath: [" + ", ".join(dart_str(p) for p in e["menu_path"]) + "]",
                f"storedIn: {dart_str(e['stored_in'])}", f"route: {dart_str(e['route'])}",
                f"valueType: {dart_str(e['value_type'])}", f"display: {dart_str(e['display'])}"]
        opt = {
            "param": e.get("param"), "patchCableName": e.get("patch_cable_name"),
            "cableSource": (e.get("cable") or {}).get("source"),
            "cableDestination": (e.get("cable") or {}).get("destination"),
            "min": (e.get("range") or [None, None])[0], "max": (e.get("range") or [None, None])[1],
            "displayMin": (e.get("display_range") or [None, None])[0],
            "displayMax": (e.get("display_range") or [None, None])[1],
        }
        args += [f"{k}: {dart_val(v)}" for k, v in opt.items() if v is not None]
        if e.get("display_map"):
            args.append("displayMap: {" + ", ".join(f"{int(k)}: {v}" for k, v in e["display_map"].items()) + "}")
        if e.get("display_table"):
            args.append("displayTable: [" + ", ".join(str(v) for v in e["display_table"]) + "]")
        if e.get("stores"):
            args.append("stores: [" + ", ".join(dart_str(x) for x in e["stores"]) + "]")
        if e.get("options"):
            args.append("options: [" + ", ".join(f"CatalogueOption({dart_val(o['value'])}, {dart_str(o['label'])})"
                                                 for o in e["options"]) + "]")
        if e["shown"] != "always":
            args.append(f"shown: {dart_str(e['shown'])}")
        if e["hidden_reason"]:
            args.append(f"hiddenReason: {dart_str(e['hidden_reason'])}")
        for k, dk in (("read_only", "readOnly"), ("cuts_voices", "cutsVoices"), ("changes_shown", "changesShown"),
                      ("cable_destination", "isCableDestination"), ("not_in_preset", "notInPreset")):
            if e.get(k):
                args.append(f"{dk}: true")
        if e["roll_area"]:
            args.append(f"rollArea: {dart_str(e['roll_area'])}")
        if e["pad"]:
            args.append(f"pad: {pad(e['pad'])}")
        if e.get("in_kit_drum") is False:
            args.append("inKitDrum: false")
        if e.get("replaces"):
            args.append("replaces: true")
        return "  CatalogueSetting(" + ", ".join(args) + "),"

    lines += [setting_line(e) for e in cat["settings"]]
    lines += ["];", "",
              "/// The Settings only a Kit drum has (the Kit-row items, spec-v2 §13.1), named under",
              "/// `soundSources.<i>.` in a Kit as every drum Setting is. One with [CatalogueSetting.replaces] takes the",
              "/// place of the sound Setting of its name.",
              "const catalogueKitRowSettings = <CatalogueSetting>["]
    lines += [setting_line(e) for e in cat["kit_row_settings"]]
    lines += ["];", "",
              "/// The Kit's own Settings (Kit FX, spec-v2 §13.1), named as the Kit file names them.",
              "const catalogueKitFxSettings = <CatalogueSetting>["]
    lines += [setting_line(e) for e in cat["kit_fx_settings"]]
    lines += ["];", "",
              f"/// Why a Kit drum hides a Setting only a Synth shows ([CatalogueSetting.inKitDrum] false).",
              f"const kitDrumHiddenReason = {dart_str(KIT_DRUM_HIDDEN)};"]
    lines += ["", "/// Every cable destination's protocol name.", "const cableDestinations = <CableDestination>["]
    for d in cat["cable_destinations"]:
        targets = ", ".join(f"CableTarget({dart_str(t['param'])}, {dart_str(t['patch_cable_name'])}, ["
                            + ", ".join(dart_str(s) for s in t["sources"]) + "]"
                            + (", refused: [" + ", ".join(dart_str(s) for s in t["refused"]) + "]"
                               if t["refused"] else "") + ")" for t in d["targets"])
        setting = f", setting: {dart_str(d['setting'])}" if d.get("setting") else ""
        lines.append(f"  CableDestination({dart_str(d['name'])}, [{targets}]{setting}),")
    def names(v):
        return "null" if v == "all" else "[" + ", ".join(dart_str(x) for x in v) + "]"

    lines += ["];", "", "/// The cables the firmware refuses in some states of the sound.",
              "const cableStateRules = <CableStateRule>["]
    for r in cat["cable_rules"]["when"]:
        lines.append(f"  CableStateRule({names(r['sources'])}, {names(r['params'])}, {dart_str(r['when'])}, "
                     f"{dart_str(r['firmware'])}),")
    lines += ["];", "", "/// The patch-cable sources, in the firmware's order.", "const patchSources = <CatalogueSource>["]
    for s in cat["patch_sources"]:
        lines.append(f"  CatalogueSource({dart_str(s['name'])}, {dart_val(s['scope'] == 'global')}, "
                     f"{pad(s['pad']) or 'null'}),")
    lines += ["];", ""]
    return "\n".join(lines)


KIT_MACROS = ("CATALOGUE_KIT_UNPATCHED", "CATALOGUE_KIT_MENU", "CATALOGUE_KIT_ITEM", "CATALOGUE_NOT_IN_KIT_DRUM")


def render_inc(cat: dict) -> str:
    headers = set()
    decls = {}
    table = []
    for e in cat["settings"]:
        mi = e["menu_item"]
        cls_q = mi["class"]
        ch = cat["class_hashes"]
        cls_key = next(k for k, v in ch.items() if v["files"] and
                       (k.split("::")[-1] == cls_q.split("::")[-1]) and
                       (cls_q.endswith(k) or cls_q.endswith("::" + k.split("::")[-1])))
        headers.add(ch[cls_key]["files"][0].removeprefix("src/deluge/"))
        var_q = f"{mi['namespace']}::{mi['var']}" if mi["namespace"] else mi["var"]
        decls[var_q] = (mi["namespace"], cls_q, mi["var"])
        name = json.dumps(e["name"])
        ro = "true" if e.get("read_only") else "false"
        if e["route"] in ("patched", "unpatched"):
            lo, hi = e["range"]
            table.append(f"CATALOGUE_{e['route'].upper()}({name}, {PARAMS_NS}::{e['param']}, {var_q}, {cls_q}, {lo}, {hi})")
        elif e["route"] == "cable":
            src = next(s["id"] for s in cat["patch_sources"] if s["name"] == e["cable"]["source"])
            dest = json.dumps(e["cable"]["destination"])
            lo, hi = e["range"]
            table.append(f"CATALOGUE_CABLE({name}, PatchSource::{src}, {dest}, {var_q}, {cls_q}, {lo}, {hi})")
        else:
            route = e["route"].upper()
            table.append(f"CATALOGUE_MENU({name}, CATALOGUE_ROUTE_{route}, {var_q}, {cls_q}, {ro})")
    for e in cat["settings"]:
        mi = e["menu_item"]
        var_q = f"{mi['namespace']}::{mi['var']}" if mi["namespace"] else mi["var"]
        flags = ", ".join("true" if e.get(k) else "false" for k in ("changes_shown", "cuts_voices", "not_in_preset"))
        reason = json.dumps(e["hidden_reason"]) if e.get("hidden_reason") else "nullptr"
        via = f"&{e['entered_through']}" if e.get("entered_through") else "nullptr"
        table.append(f"CATALOGUE_ITEM({json.dumps(e['name'])}, {var_q}, {mi['class']}, {e['source']}, {flags}, "
                     f"{reason}, {via})")
    # The Kit's lists (E52, spec-v2 §13.1): the drum-only Settings, then Kit FX, with a scope first.
    kit_table = []
    for scope, key in (("CATALOGUE_SCOPE_KIT_ROW", "kit_row_settings"), ("CATALOGUE_SCOPE_KIT_FX", "kit_fx_settings")):
        for e in cat[key]:
            mi = e["menu_item"]
            var_q = f"{mi['namespace']}::{mi['var']}" if mi["namespace"] else mi["var"]
            decls[var_q] = (mi["namespace"], mi["class"], mi["var"])
            name = json.dumps(e["name"])
            if e["route"] == "unpatched":
                lo, hi = e["range"]
                kit_table.append(f"CATALOGUE_KIT_UNPATCHED({scope}, {name}, {PARAMS_NS}::{e['param']}, {var_q}, "
                                 f"{mi['class']}, {lo}, {hi})")
            else:
                ro = "true" if e.get("read_only") else "false"
                kit_table.append(f"CATALOGUE_KIT_MENU({scope}, {name}, CATALOGUE_ROUTE_{e['route'].upper()}, {var_q}, "
                                 f"{mi['class']}, {ro})")
    for scope, key in (("CATALOGUE_SCOPE_KIT_ROW", "kit_row_settings"), ("CATALOGUE_SCOPE_KIT_FX", "kit_fx_settings")):
        for e in cat[key]:
            mi = e["menu_item"]
            var_q = f"{mi['namespace']}::{mi['var']}" if mi["namespace"] else mi["var"]
            flags = ", ".join("true" if e.get(k) else "false" for k in ("changes_shown", "cuts_voices",
                                                                         "not_in_preset", "replaces"))
            reason = json.dumps(e["hidden_reason"]) if e.get("hidden_reason") else "nullptr"
            kit_table.append(f"CATALOGUE_KIT_ITEM({scope}, {json.dumps(e['name'])}, {var_q}, {mi['class']}, "
                             f"{e['source']}, {flags}, {reason})")
    kit_table += [f"CATALOGUE_NOT_IN_KIT_DRUM({json.dumps(e['name'])})" for e in cat["settings"]
                  if e.get("in_kit_drum") is False]
    for m in KIT_MACROS:
        table.append(f"#ifndef {m}\n#define {m}(...)\n#define {m}_DEFAULTED\n#endif")
    table += kit_table
    for m in KIT_MACROS:
        table.append(f"#ifdef {m}_DEFAULTED\n#undef {m}\n#undef {m}_DEFAULTED\n#endif")
    src_id = {s["name"]: s["id"] for s in cat["patch_sources"]}
    for d in cat["cable_destinations"]:
        for t in d["targets"]:
            bits = " | ".join(f"CATALOGUE_SOURCE_BIT(PatchSource::{src_id[s]})" for s in t["sources"])
            table.append(f"CATALOGUE_CABLE_DESTINATION({json.dumps(d['name'])}, {PARAMS_NS}::{t['param']}, "
                         f"{json.dumps(t['patch_cable_name'])}, {bits})")
    out = [
        "// GENERATED by tools/sound_catalogue.py from the firmware. Do not edit by hand: regenerate.",
        "// The Engine's table of the settings catalogue (spec-v2 §4.1, §5.4). Two parts:",
        "//",
        "// - With CATALOGUE_DECLARATIONS defined: the class headers and an `extern` declaration of every menu-item",
        "//   global the table names, with its class, so the compiler checks both. Include it at global scope.",
        "// - Without: the table, one line per entry. The includer defines the macros it uses:",
        "//     CATALOGUE_PATCHED(name, param, menu_item, class, min, max)       min, max: the stored value's range",
        "//     CATALOGUE_UNPATCHED(name, param, menu_item, class, min, max)",
        "//     CATALOGUE_CABLE(name, source, destination, menu_item, class, min, max)   a cable shown as a row",
        "//     CATALOGUE_MENU(name, route, menu_item, class, read_only)         route: CATALOGUE_ROUTE_MENU, _LOOP_POINT, _SAMPLE_FILE, _DX7",
        "//     CATALOGUE_ITEM(name, menu_item, class, source, changes_shown, cuts_voices, not_in_preset, hidden_reason,",
        "//                    entered_through)",
        "//         every Setting again (E43): source is isRelevant()'s whichThing and SoundEditor::setup()'s source",
        "//         index; changes_shown marks spec-v2 §5.4's first pass; hidden_reason is a string or nullptr;",
        "//         entered_through: &item whose selectButtonPress() opens this item's menu, or nullptr",
        "//     CATALOGUE_CABLE_DESTINATION(name, param, patch_cable_name, sources)   sources: CATALOGUE_SOURCE_BIT(s) | ...",
        "//   and CATALOGUE_SOURCE_BIT(source) and the CATALOGUE_ROUTE_* names.",
        "//   The Kit's lists (E52, spec-v2 §13.1), each row with a scope, CATALOGUE_SCOPE_KIT_ROW (the Settings only a",
        "//   Kit drum has: a drum's are named `soundSources.<i>.<name>`) or CATALOGUE_SCOPE_KIT_FX (the Kit's own):",
        "//     CATALOGUE_KIT_UNPATCHED(scope, name, param, menu_item, class, min, max)",
        "//     CATALOGUE_KIT_MENU(scope, name, route, menu_item, class, read_only)   route also CATALOGUE_ROUTE_DRUM_NAME",
        "//     CATALOGUE_KIT_ITEM(scope, name, menu_item, class, source, changes_shown, cuts_voices, not_in_preset,",
        "//                        replaces, hidden_reason)   replaces: a kit-row Setting that takes the place of the",
        "//                                                   sound Setting of its name in a drum",
        "//     CATALOGUE_NOT_IN_KIT_DRUM(name)   a sound Setting a drum hides (only a Synth shows it)",
        "//   An includer that doesn't define one of these four gets it empty.",
        "// - With CATALOGUE_DX7_NAMES defined: kDx7OpNames and kDx7VoiceNames, the last part of a DX7 Setting's name",
        "//   (E54): index i of kDx7OpNames is byte i of an operator's 21, index i of kDx7VoiceNames byte 126 + i of",
        "//   DxPatch::params. The includer includes <array> and <string_view>.",
        "",
        "#if defined(CATALOGUE_DX7_NAMES)",
        "// clang-format off",
        f"inline constexpr std::array<std::string_view, {len(DX7_OP_NAMES)}> kDx7OpNames = {{"
        + ", ".join(json.dumps(n) for n in DX7_OP_NAMES) + "};",
        f"inline constexpr std::array<std::string_view, {len(DX7_VOICE_NAMES)}> kDx7VoiceNames = {{"
        + ", ".join(json.dumps(n) for n in DX7_VOICE_NAMES) + "};",
        "// clang-format on",
        "#elif defined(CATALOGUE_DECLARATIONS)",
        "// clang-format off",
    ]
    # The firmware's headers compile only in the order menus.cpp includes them, so take its list, then add any class
    # header it lacks.
    menus_includes = cat["menus_includes"]
    out += [f'#include "{h}"' for h in menus_includes]
    out += [f'#include "{h}"' for h in sorted(headers) if h not in menus_includes]
    out.append("")
    for var_q, (ns, cls_q, var) in sorted(decls.items()):
        if ns:
            out.append(f"namespace {ns} {{ extern {cls_q} {var}; }}")
        else:
            out.append(f"extern {cls_q} {var};")
    out += ["// clang-format on", "#else", "// clang-format off"]
    out += table
    out += ["// clang-format on", "#endif", ""]
    return "\n".join(out)


def render_display(cat: dict) -> str:
    """The agent CLI's display table (E59): one DisplaySetting per Setting of the three lists, with its options, map
    and table as arrays. The includer (engine/cli/agent_values.cpp) declares the types."""
    out = [
        "// GENERATED by tools/sound_catalogue.py from the firmware. Do not edit by hand: regenerate.",
        "// The agent CLI's display table (E59, spec-v2 §14.1): how the Deluge shows each Setting's value, from",
        "// catalogue/sound-menu.json (its `display`, `range`, `display_range`, `display_map`, `display_table` and",
        "// `options`). Included by engine/cli/agent_values.cpp, which declares DisplayScope, DisplayOption, DisplayPair",
        "// and DisplaySetting.",
        "// clang-format off",
    ]
    rows = []
    lists = (("Sound", "settings"), ("KitRow", "kit_row_settings"), ("KitFx", "kit_fx_settings"))
    for scope, key in lists:
        for s in cat[key]:
            i = len(rows)
            opts = s.get("options") or []
            dmap = s.get("display_map") or {}
            table = s.get("display_table") or []
            if opts:
                items = ", ".join(
                    f"{{true, 0, {json.dumps(o['value'])}, {json.dumps(o['label'])}}}" if isinstance(o["value"], str)
                    else f"{{false, {o['value']}LL, \"\", {json.dumps(o['label'])}}}" for o in opts)
                out.append(f"inline constexpr DisplayOption kOptions{i}[] = {{{items}}};")
            if dmap:
                items = ", ".join(f"{{{int(k)}LL, {v}LL}}" for k, v in dmap.items())
                out.append(f"inline constexpr DisplayPair kMap{i}[] = {{{items}}};")
            if table:
                out.append(f"inline constexpr int64_t kTable{i}[] = {{{', '.join(f'{v}LL' for v in table)}}};")
            rng, drng = s.get("range"), s.get("display_range")
            fields = [
                f"DisplayScope::{scope}", json.dumps(s["name"]), json.dumps(s["display"]),
                "true" if s["value_type"] == "text" else "false",
                "true" if s.get("not_in_preset") else "false",
                "true" if rng else "false", f"{rng[0]}LL" if rng else "0", f"{rng[1]}LL" if rng else "0",
                "true" if drng else "false", f"{drng[0]}LL" if drng else "0", f"{drng[1]}LL" if drng else "0",
                f"kOptions{i}" if opts else "{}", f"kMap{i}" if dmap else "{}", f"kTable{i}" if table else "{}",
            ]
            rows.append("\t{" + ", ".join(fields) + "},")
    out.append("inline constexpr DisplaySetting kDisplaySettings[] = {")
    out += rows
    out += ["};", "// clang-format on", ""]
    return "\n".join(out)


def render_all(cat: dict) -> dict[str, str]:
    return {OUT_JSON: json.dumps(cat, indent=1, ensure_ascii=False) + "\n", OUT_DART: render_dart(cat),
            OUT_INC: render_inc(cat), OUT_DISPLAY: render_display(cat)}


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--firmware-dir", default=str(REPO / "firmware"))
    ap.add_argument("--out-dir", default=str(REPO), help="where the four files go (the repo)")
    ap.add_argument("--check", action="store_true",
                    help="fail if a firmware input or class changed, or regenerating changes a file")
    a = ap.parse_args(argv)
    out_dir = Path(a.out_dir)
    if a.check:
        old_path = out_dir / OUT_JSON
        old = json.loads(old_path.read_text()) if old_path.exists() else {}
        problems = []
        try:
            cat = build(Path(a.firmware_dir))
        except SystemExit as e:
            print(f"catalogue generation failed: {e}")
            cat = None
        if cat is not None:
            for c, h in cat["class_hashes"].items():
                if old.get("class_hashes", {}).get(c, {}).get("sha256") != h["sha256"]:
                    problems.append(f"changed class: {c} ({', '.join(h['files'])}): re-read it and update CLASSES")
            for f, h in cat["input_hashes"].items():
                if old.get("input_hashes", {}).get(f) != h:
                    problems.append(f"changed firmware input: {f}")
            for rel, text in render_all(cat).items():
                p = out_dir / rel
                if not p.exists() or p.read_text() != text:
                    problems.append(f"stale or edited by hand: {rel}")
        else:
            problems.append("the generator fails on this firmware")
        if problems:
            print("\n".join(problems))
            print("the catalogue is stale: re-read what changed, update CLASSES, run tools/sound_catalogue.py, "
                  "review the diff")
            return 1
        print("catalogue is current")
        return 0
    cat = build(Path(a.firmware_dir))
    for rel, text in render_all(cat).items():
        p = out_dir / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text)
    print(f"wrote {OUT_JSON}, {OUT_DART}, {OUT_INC}, {OUT_DISPLAY} ({cat['counts']['settings']} settings, "
          f"{cat['counts']['cable_destinations']} cable destinations)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
