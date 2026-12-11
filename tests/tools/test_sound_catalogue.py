"""The settings catalogue (E40, spec-v2 §4): tools/sound_catalogue.py's rules, the §4.3 gaps, the cable destinations
and their names (§5.3), the pads, and --check.

    python3 -m unittest tests/tools/test_sound_catalogue.py
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
TOOL = ROOT / "tools/sound_catalogue.py"
TIMEOUT_S = 120

sys.path.insert(0, str(ROOT / "tools"))
import sound_catalogue  # noqa: E402

_CAT = None


def catalogue():
    global _CAT
    if _CAT is None:
        _CAT = sound_catalogue.build(FIRMWARE)
    return _CAT


def setting(name):
    found = [e for e in catalogue()["settings"] if e["name"] == name]
    if not found:
        raise AssertionError(f"no Setting {name}")
    return found[0]


def names():
    return [e["name"] for e in catalogue()["settings"]]


def destination(name):
    return next(d for d in catalogue()["cable_destinations"] if d["name"] == name)


def cable_name(source, param):
    """The protocol name of the cable `source -> param`, from the destination list."""
    found = [d["name"] for d in catalogue()["cable_destinations"] for t in d["targets"]
             if t["param"] == param and source in t["sources"]]
    return found


def run_tool(*args):
    return subprocess.run([sys.executable, str(TOOL), *map(str, args)], capture_output=True, text=True,
                          timeout=TIMEOUT_S)


class Rules(unittest.TestCase):
    """§4.2: what a Setting is."""

    def test_each_transpose_is_two_settings_sharing_its_item(self):
        for transpose, cents in [("transpose", "cents"), ("osc1.transpose", "osc1.cents"),
                                 ("osc2.transpose", "osc2.cents"), ("modulator1.transpose", "modulator1.cents"),
                                 ("modulator2.transpose", "modulator2.cents")]:
            t, c = setting(transpose), setting(cents)
            self.assertEqual(t["menu_item"]["var"], c["menu_item"]["var"])
            self.assertEqual(t["value_type"], "number")
            self.assertEqual(t["range"], [-96, 96])
            self.assertEqual(c["range"], [-50, 49])

    def test_a_sync_is_one_text_setting(self):
        for prefix in ["arpeggiator", "delay", "sidechain", "lfo1", "lfo2", "lfo3", "lfo4"]:
            s = setting(f"{prefix}.sync")
            self.assertEqual(s["value_type"], "text")
            self.assertEqual(s["stores"], [f"{prefix}.syncType", f"{prefix}.syncLevel"])
        self.assertNotIn("lfo1.syncLevel", names())

    def test_stutter_direction_is_one_text_setting(self):
        s = setting("stutter.direction")
        self.assertEqual(s["stores"], ["stutter.reverse", "stutter.pingPong"])
        self.assertEqual([o["value"] for o in s["options"]], ["0:0", "1:0", "0:1", "1:1"])
        self.assertEqual(s["options"][0]["label"], "Forward")

    def test_the_arp_preset_and_the_actions_are_not_settings(self):
        setting_vars = {e["menu_item"]["var"] for e in catalogue()["settings"]}
        not_settings = {e["var"] for e in catalogue()["not_settings"]}
        actions = {"audioOutputNameEditMenu", "audioClipNameEditMenu", "sample0RecorderMenu", "sample1RecorderMenu"}
        for var in actions | {"arpPresetModeMenu"}:
            self.assertNotIn(var, setting_vars)
            self.assertIn(var, not_settings)
        for name in ["arpeggiator.arpMode", "arpeggiator.noteMode", "arpeggiator.octaveMode"]:
            setting(name)

    def test_vibrato_and_ducking_are_cable_rows(self):
        vibrato = next(e for e in catalogue()["settings"] if e["menu_item"]["var"] == "vibratoMenu")
        self.assertEqual(vibrato["cable"], {"source": "lfo1", "destination": "cable.pitch"})
        ducking = next(e for e in catalogue()["settings"] if e["menu_item"]["var"] == "sidechainVolumeShortcutMenu")
        self.assertEqual(ducking["cable"], {"source": "compressor", "destination": "defaultParams.volume"})
        for row in (vibrato, ducking):
            self.assertEqual(row["route"], "cable")
            self.assertEqual(row["display"], "cable")

    def test_max_voices_holds_the_stored_value(self):
        s = setting("maxVoices")
        self.assertEqual(s["display_map"], {"127": 0})
        self.assertEqual(s["range"][1], 127)

    def test_compressor_knobs_hold_the_stored_knob_position(self):
        # The file stores the knob position << 24 (compressor_values.h, RMSFeedbackCompressor::getAttack()).
        for x in ("attack", "release", "ratio", "compHPF", "compBlend"):
            s = setting(f"audioCompressor.{x}")
            self.assertEqual(s["range"], [0, 2**31 - 1], x)
            self.assertEqual(s["display"], "knob128", x)
            self.assertEqual(s["display_range"], [0, 128], x)

    def test_retrigger_phase_holds_the_stored_phase(self):
        # The field is a uint32_t (degrees * 11930464, off 0xFFFFFFFF), but the file holds it as a signed int32:
        # writeAttribute(int32_t) writes it, readTagOrAttributeValueInt() reads it. So off is -1 in the file, and
        # 270 degrees is 3221225280 - 2**32 = -1073742016.
        off, deg270 = -1, -1073742016
        for name in ("osc1.retrigPhase", "osc2.retrigPhase", "modulator1.retrigPhase", "modulator2.retrigPhase"):
            s = setting(name)
            self.assertEqual(s["range"], [-2**31, 2**31 - 1], name)
            for v in (off, deg270):
                self.assertTrue(s["range"][0] <= v <= s["range"][1], (name, v))
            self.assertEqual(s["display"], "phase", name)
            self.assertEqual(s["display_range"], [-1, 360], name)
            self.assertEqual(s["display_map"], {"-1": -1}, name)  # off
            self.assertIn("(uint32)", s["note"], name)

    def test_midi_channel_holds_the_stored_channel(self):
        # The file stores 0..15, 255 for off (sound.cpp, midi/sound/channel.h).
        s = setting("midiOutput.channel")
        self.assertEqual(s["range"], [0, 15])
        self.assertEqual(s["display"], "midi_channel")
        self.assertEqual(s["display_range"], [0, 16])
        self.assertEqual(s["display_map"], {"255": 0})

    def test_rate_table_settings_hold_the_table_values(self):
        # attackRateTable[i] << 2 and releaseRateTable[i] << 3 (sidechain/attack.h, release.h, lookuptables.cpp).
        self.assertEqual(setting("sidechain.attack")["range"], [64 << 2, 262144 << 2])
        self.assertEqual(setting("sidechain.release")["range"], [32 << 3, 32691 << 3])
        for name in ("sidechain.attack", "sidechain.release"):
            self.assertEqual(setting(name)["display_range"], [0, 50])

    def test_arp_rhythm_holds_the_stored_param_and_names_its_pattern(self):
        # arpeggiator/rhythm.h: an UnpatchedParam, so the menu's 0..50 is computeCurrentValueForStandardMenuItem of
        # the stored int32 (the arp reads it the same way, arpeggiator.cpp), and it shows
        # arpRhythmPatternNames[value] (arpeggiator_rhythms.h).
        s = setting("defaultParams.rhythm")
        self.assertEqual(s["range"], [-2**31, 2**31 - 1])
        self.assertEqual(s["display"], "std50_named")
        self.assertEqual(s["display_range"], [0, 50])
        self.assertEqual(s["value_type"], "number")
        opts = s["options"]
        self.assertEqual(len(opts), 51)
        # computeFinalValueForStandardMenuItem: 0 -> INT32_MIN, 50 -> INT32_MAX, else i * 85899345 - 2^31.
        self.assertEqual(opts[0], {"value": -2**31, "label": "None"})
        self.assertEqual(opts[1], {"value": 85899345 - 2**31, "label": "0--"})
        self.assertEqual(opts[3], {"value": 3 * 85899345 - 2**31, "label": "0-0"})
        self.assertEqual(opts[24]["label"], "0-----")
        self.assertEqual(opts[50]["value"], 2**31 - 1)
        self.assertEqual(len({o["label"] for o in opts}), 51)
        for i, o in enumerate(opts):  # each stored value shows as its own index
            self.assertEqual(((o["value"] + 2**31) * 50 + 2**31) >> 32, i, o)

    def test_a_param_setting_is_scaled_as_the_menu_scales_it(self):
        # A PatchedParam or UnpatchedParam menu item shows computeCurrentValueFor...MenuItem of the stored int32,
        # never the stored value itself: `int` would show raw int32s and store menu indexes (#210).
        for e in catalogue()["settings"]:
            if e["stored_in"] in ("patched", "unpatched"):
                self.assertIn(e["display"], ("std50", "half50", "pan25", "std50_named"), e["name"])

    def test_the_items_not_in_the_preset_hold_menu_values(self):
        out = [e for e in catalogue()["settings"] if e["not_in_preset"]]
        for e in out:
            self.assertNotIn("stores", e, e["name"])
            if e["display"] == "sync":  # text, as every sync (G30, E51)
                self.assertEqual(e["value_type"], "text", e["name"])
                self.assertNotIn("range", e, e["name"])
                continue
            self.assertEqual(e["value_type"], "number", e["name"])
            self.assertEqual(e["range"], e["display_range"], e["name"])
        self.assertEqual(setting("song.reverb.pan")["range"], [-25, 25])
        self.assertEqual(setting("song.reverb.compressor.attack")["range"], [0, 50])
        self.assertEqual(setting("song.reverb.compressor.sync")["value_type"], "text")
        # What shows the reverb's other items goes first in an edit (spec-v2 §5.4).
        self.assertTrue(setting("song.reverb.model")["changes_shown"])
        self.assertTrue(setting("song.reverb.compressor.volume")["changes_shown"])
        # A Synth clip never offers None (sequence/direction.h adds it for a note row only).
        self.assertEqual(setting("clip.sequenceDirection")["options"],
                         [{"value": 0, "label": "Forward"}, {"value": 1, "label": "Reversed"},
                          {"value": 2, "label": "Ping-Pong"}])

    def test_writer_names_are_checked_along_the_tag_path(self):
        spec = sound_catalogue.CLASSES["unison::Detune"]
        old = spec["names"]
        spec["names"] = ["lfo9.detune"]  # `detune` is written, but under `unison`, and nothing writes `lfo9`
        try:
            with self.assertRaises(SystemExit) as cm:
                sound_catalogue.build(FIRMWARE)
            self.assertIn("lfo9.detune", str(cm.exception))
        finally:
            spec["names"] = old

    def test_settings_are_named_by_their_place_in_the_preset(self):
        # Spec §5.3's examples.
        for name in ["osc1.type", "defaultParams.lpfFrequency", "defaultParams.envelope1.attack", "lpfMode",
                     "arpeggiator.arpMode"]:
            setting(name)

    def test_the_names_are_places_in_a_real_preset(self):
        # A CC0 preset from the firmware's pack/ (an older format, so only the names it has).
        preset = next((FIRMWARE / "pack/SYNTHS/GENERATIVE").glob("GEN Kyoto Phono Dry.XML"))
        sound = ET.fromstring(preset.read_text().split("?>", 1)[1].replace("<firmwareVersion>", "<root><firmwareVersion>", 1)
                              + "</root>").find("sound")
        for name in ["osc1.type", "osc2.transpose", "lfo1.type", "modulator2.toModulator1", "unison.num", "mode",
                     "lpfMode", "modFXType", "delay.pingPong", "defaultParams.oscAPulseWidth",
                     "defaultParams.envelope2.release", "defaultParams.equalizer.bass", "defaultParams.lfo1Rate",
                     "defaultParams.modulator1Amount", "polyphonic", "voicePriority", "transpose"]:
            node = sound
            for part in name.split("."):
                node = node.find(part) if node is not None else None
            self.assertIsNotNone(node, f"{name} isn't in {preset.name}")
            setting(name)

    def test_names_are_unique(self):
        self.assertEqual(len(names()), len(set(names())))

    def test_patch_cable_names_where_they_differ(self):
        self.assertEqual(setting("defaultParams.oscAPulseWidth")["patch_cable_name"], "oscAPhaseWidth")
        self.assertEqual(setting("defaultParams.envelope1.attack")["patch_cable_name"], "env1Attack")
        self.assertNotIn("patch_cable_name", setting("defaultParams.lpfFrequency"))
        # The menu reroutes a Volume cable to volume or volumePostReverbSend, never volumePostFX.
        self.assertNotIn("patch_cable_name", setting("defaultParams.volume"))
        self.assertIn("volumePostReverbSend", setting("defaultParams.volume")["note"])
        differ = [p for p in catalogue()["patched_params"]
                  if p["file_name"] and p["patch_cable_name"] != p["file_name"].split(".")[-1]]
        self.assertEqual(len(differ), 27)  # spec-v2 §5.3

    def test_cuts_voices_is_synth_mode_oscillator_type_and_file(self):
        cuts = sorted(e["name"] for e in catalogue()["settings"] if e["cuts_voices"])
        self.assertEqual(cuts, ["mode", "osc1.fileName", "osc1.type", "osc2.fileName", "osc2.type"])

    def test_shown_if_is_a_checked_expression(self):
        """E43: "shown when" as an expression tests/edit/test_menu_route.py holds against isRelevant()."""
        for e in catalogue()["settings"]:
            if e["not_in_preset"]:
                continue
            self.assertIsInstance(e["shown_if"], str, e["name"])
            compile(e["shown_if"], e["name"], "eval")
            if e["shown"] == "always":
                self.assertEqual(e["shown_if"], "True", e["name"])
        self.assertEqual(setting("osc1.type")["shown_if"], "mode != 'fm'")
        self.assertEqual(setting("stutter.quantized")["shown_if"], "not useSongStutter")

    def test_changes_shown_is_every_setting_a_shown_if_reads(self):
        first = sorted(e["name"] for e in catalogue()["settings"] if e["changes_shown"])
        self.assertEqual(first, sorted(["mode", "osc1.type", "osc2.type", "lpfMode", "hpfMode", "modFXType",
                                        "osc1.fileName", "osc2.fileName",  # `file` (E53)
                                        "arpeggiator.arpMode", "polyphonic", "stutter.direction",
                                        # the Song reverb's own isRelevant()s (§15)
                                        "song.reverb.model", "song.reverb.compressor.volume"]))

    def test_a_shown_if_may_read_only_the_known_state(self):
        builder = sound_catalogue.Builder
        settings = [dict(name="a", not_in_preset=False, shown_if="noSuchState == 1")]
        with self.assertRaises(SystemExit):
            builder.mark_changes_shown(settings)

    def test_source_and_entered_through(self):
        self.assertEqual(setting("osc2.retrigPhase")["source"], 1)
        self.assertEqual(setting("modulator2.transpose")["source"], 1)
        self.assertEqual(setting("defaultParams.oscBPulseWidth")["source"], 1)
        self.assertEqual(setting("osc1.type")["source"], 0)
        self.assertEqual(setting("lfo2.type")["source"], 0)
        self.assertEqual(setting("osc1.dx7patch.algorithm")["entered_through"], "osc0TypeMenu")
        self.assertEqual(setting("osc1.dx7enginemode")["entered_through"], "osc0TypeMenu")
        self.assertNotIn("entered_through", setting("osc1.type"))

    def test_roll_areas_are_the_five(self):
        areas = {e["roll_area"] for e in catalogue()["settings"]}
        self.assertLessEqual(areas, {None, "oscillators", "filter", "envelopes", "modulation", "fx"})
        self.assertEqual(setting("defaultParams.lpfFrequency")["roll_area"], "filter")
        self.assertEqual(setting("lfo2.type")["roll_area"], "modulation")
        self.assertEqual(setting("defaultParams.envelope3.attack")["roll_area"], "envelopes")
        self.assertEqual(setting("osc1.type")["roll_area"], "oscillators")
        self.assertEqual(setting("defaultParams.delayRate")["roll_area"], "fx")
        # §8.2: unison is timbre; §8.5: modulation is LFOs and cables, so the cable rows (ducking too).
        for name in ("unison.num", "unison.detune", "unison.spread"):
            self.assertEqual(setting(name)["roll_area"], "oscillators", name)
        for e in catalogue()["settings"]:
            if e["stored_in"] == "cable":
                self.assertEqual(e["roll_area"], "modulation", e["name"])
        # null: no area roll draws it; §8.2 fixes these.
        for name in ("defaultParams.volume", "mode", "polyphonic", "maxVoices", "arpeggiator.arpMode"):
            self.assertIsNone(setting(name)["roll_area"], name)

    def test_every_setting_has_a_route_and_menu_item(self):
        for e in catalogue()["settings"]:
            self.assertIn(e["route"], {"patched", "unpatched", "cable", "menu", "loop_point", "sample_file",
                                       "dx7"}, e["name"])
            self.assertTrue(e["menu_item"]["var"] and e["menu_item"]["class"], e["name"])
            if e["route"] in ("patched", "unpatched"):
                self.assertTrue(e["param"], e["name"])
            if e["shown"] != "always":
                self.assertTrue(e["hidden_reason"], e["name"])


class Samples(unittest.TestCase):
    """E53, spec-v2 §13.2: the four markers (LoopPoint items), the file and its range count."""

    def test_the_four_markers_are_loop_point_settings(self):
        for n in (1, 2):
            for name, var in (("startSamplePos", "Start"), ("startLoopPos", "Start"), ("endSamplePos", "End"),
                              ("endLoopPos", "End")):
                e = setting(f"osc{n}.zone.{name}")
                self.assertEqual((e["route"], e["value_type"], e["read_only"]), ("loop_point", "number", False))
                self.assertEqual(e["menu_item"]["var"], f"sample{n - 1}{var}Menu")
                self.assertEqual(e["range"], [0, sound_catalogue.INT32_MAX])
                self.assertEqual(e["shown_if"], "mode == 'subtractive' and osc == 'sample' and file")

    def test_the_file_is_a_setting_and_its_range_count_read_only(self):
        for n in (1, 2):
            f = setting(f"osc{n}.fileName")
            self.assertEqual((f["route"], f["value_type"], f["read_only"], f["cuts_voices"], f["changes_shown"]),
                             ("sample_file", "text", False, True, True))
            self.assertEqual(f["menu_item"]["var"], f"file{n - 1}SelectorMenu")
            r = setting(f"osc{n}.sampleRanges")
            self.assertEqual((r["route"], r["value_type"], r["read_only"], r["cuts_voices"], r["pad"]),
                             ("sample_file", "number", True, False, None))
            self.assertIn("multisample", r["read_only_reason"])
        self.assertIn('CATALOGUE_MENU("osc1.fileName", CATALOGUE_ROUTE_SAMPLE_FILE, '
                      'deluge::gui::menu_item::file0SelectorMenu,', (ROOT / sound_catalogue.OUT_INC).read_text())

    def test_a_drum_has_the_sample_settings(self):
        for name in ("osc1.fileName", "osc1.zone.startLoopPos", "osc1.sampleRanges"):
            self.assertNotEqual(setting(name).get("in_kit_drum"), False, name)


class Gaps(unittest.TestCase):
    """§4.3: the research catalogue's known gaps, fixed in the generator."""

    def test_mod_fx_type_options(self):
        opts = setting("modFXType")["options"]
        self.assertEqual(opts[0], {"value": "none", "label": "Disabled"})
        self.assertIn({"value": "flanger", "label": "Flanger"}, opts)
        self.assertIn("grainFX", [o["value"] for o in opts])

    def test_interpolation_options(self):
        # sound.cpp writes linearInterpolation="1" for Linear and leaves it out for Sinc (the reader's default).
        for osc in (1, 2):
            s = setting(f"osc{osc}.linearInterpolation")
            self.assertEqual(s["options"], [{"value": 1, "label": "Linear"}, {"value": 0, "label": "Sinc"}])
            self.assertIn("absent", s["note"])

    def test_filter_modes_in_their_own_order(self):
        lpf = setting("lpfMode")["options"]
        self.assertEqual([o["value"] for o in lpf], ["12dB", "24dB", "24dBDrive", "SVF_Band", "SVF_Notch", "Off"])
        self.assertEqual(lpf[0]["label"], "12dB Ladder")
        hpf = setting("hpfMode")["options"]
        self.assertEqual([o["value"] for o in hpf], ["SVF_Band", "SVF_Notch", "HPLadder", "Off"])

    def test_noise_and_dx7_are_not_repeated(self):
        noise = [e for e in catalogue()["settings"] if e["menu_item"]["var"] == "noiseMenu"]
        self.assertEqual(len(noise), 1)
        self.assertEqual(len(noise[0]["menu_paths"]), 2)
        dx = [e["name"] for e in catalogue()["settings"] if e["menu_item"]["var"].startswith("dx")]
        self.assertEqual(len(dx), len(set(dx)))
        self.assertTrue(all(name.startswith("osc1.") for name in dx), dx)  # only oscillator 1 can be DX7 (E54)

    def test_the_dx7_subtree(self):
        # E54 (spec-v2 §13.4): every parameter DxParam edits, named by the DX7's own parameter names, with its limit.
        dx = [e for e in catalogue()["settings"] if e["stored_in"] == "dx7"]
        names = [e["name"] for e in dx]
        ops = [f"osc1.dx7patch.op{k}.{p}" for k in range(1, 7) for p in sound_catalogue.DX7_OP_NAMES]
        voice = [f"osc1.dx7patch.{p}" for p in sound_catalogue.DX7_VOICE_NAMES]
        self.assertEqual(sorted(names), sorted(ops + voice + ["osc1.dx7patch.transpose", "osc1.dx7patch.name",
                                                                "osc1.dx7randomdetune", "osc1.dx7enginemode"]))
        self.assertEqual(names[:3], ["osc1.dx7patch.algorithm", "osc1.dx7patch.feedback", "osc1.dx7patch.oscKeySync"])
        for e in dx:
            self.assertEqual(e["route"], "dx7", e["name"])
            self.assertFalse(e["read_only"], e["name"])
            self.assertEqual(e["shown_if"], "osc == 'dx7'", e["name"])
            self.assertEqual(e["source"], 0, e["name"])
        self.assertEqual(setting("osc1.dx7patch.op3.outputLevel")["range"], [0, 99])
        self.assertEqual(setting("osc1.dx7patch.op3.outputLevel")["label"], "level")
        self.assertEqual(setting("osc1.dx7patch.op3.outputLevel")["menu_path"][-1], "operator 3")
        self.assertEqual(setting("osc1.dx7patch.op1.leftCurve")["options"][3], {"value": 3, "label": "lin+"})
        self.assertEqual(setting("osc1.dx7patch.op1.freqCoarse")["range"], [0, 31])
        self.assertEqual(setting("osc1.dx7patch.op1.detune")["display_map"]["0"], -7)
        self.assertEqual(setting("osc1.dx7patch.algorithm")["range"], [0, 31])
        self.assertEqual(setting("osc1.dx7patch.algorithm")["display_map"]["31"], 32)
        self.assertEqual(setting("osc1.dx7patch.feedback")["label"], "DX7 feedback")
        self.assertEqual(setting("osc1.dx7patch.lfoWaveform")["range"], [0, 15])  # what a bank voice can hold
        self.assertEqual(setting("osc1.dx7patch.name")["value_type"], "text")
        self.assertEqual(setting("osc1.dx7patch.op1.rate1")["stores"], ["osc1.dx7patch"])

    def test_pad_positions(self):
        # Places on the Deluge's grid (menus.cpp, sound_editor.cpp at the pin), x from the left, y from the bottom.
        self.assertEqual(setting("defaultParams.volume")["pad"], {"x": 6, "y": 0, "layer": 1})
        self.assertEqual(setting("defaultParams.lpfFrequency")["pad"], {"x": 8, "y": 7, "layer": 1})
        self.assertEqual(setting("defaultParams.envelope3.attack")["pad"], {"x": 8, "y": 3, "layer": 2})
        self.assertEqual(setting("maxVoices")["pad"], {"x": 7, "y": 1, "layer": 2})
        self.assertEqual(setting("transpose")["pad"], setting("cents")["pad"])
        self.assertIsNone(setting("arpeggiator.noteMode")["pad"])
        src = {s["name"]: s["pad"] for s in catalogue()["patch_sources"]}
        self.assertEqual(src["lfo1"], {"x": 14, "y": 5, "layer": 1})
        self.assertEqual(src["lfo3"], {"x": 14, "y": 5, "layer": 2})
        self.assertEqual(src["velocity"], {"x": 15, "y": 1, "layer": 1})

    def test_reverb_sidechain_items_are_the_songs(self):
        for var in ["reverbSidechainAttackMenu", "reverbSidechainReleaseMenu", "reverbSidechainSyncMenu"]:
            e = next(e for e in catalogue()["settings"] if e["menu_item"]["var"] == var)
            self.assertEqual(e["stored_in"], "song")
            self.assertTrue(e["not_in_preset"])
            self.assertTrue(e["name"].startswith("song.reverb."), e["name"])
        self.assertEqual(setting("sidechain.attack")["menu_item"]["var"], "sidechainAttackMenu")

    def test_fifteen_items_not_in_the_preset(self):
        out = sorted(e["name"] for e in catalogue()["settings"] if e["not_in_preset"])
        self.assertEqual(len(out), 15, out)
        self.assertEqual(len([n for n in out if n.startswith("song.reverb.")]), 12)
        self.assertEqual(sorted(n for n in out if n.startswith("clip.")),
                         ["clip.bendRange", "clip.bendRangeMPE", "clip.sequenceDirection"])
        self.assertFalse(setting("defaultParams.reverbAmount")["not_in_preset"])


class Cables(unittest.TestCase):
    """§5.3: cable destinations and their names."""

    def test_no_two_destinations_share_a_name(self):
        dnames = [d["name"] for d in catalogue()["cable_destinations"]]
        self.assertEqual(len(dnames), len(set(dnames)))

    def test_every_cable_has_one_name(self):
        sources = [s["name"] for s in catalogue()["patch_sources"]]
        for p in catalogue()["patched_params"]:
            for s in sources:
                found = cable_name(s, p["id"])
                if s == "x" and p["id"] == "LOCAL_PITCH_ADJUST":
                    self.assertEqual(found, [])  # dropped on read
                else:
                    self.assertEqual(len(found), 1, (s, p["id"], found))

    def test_the_cable_names_of_section_5_3(self):
        for name, param in [("cable.pitch", "LOCAL_PITCH_ADJUST"), ("cable.oscAPitch", "LOCAL_OSC_A_PITCH_ADJUST"),
                            ("cable.oscBPitch", "LOCAL_OSC_B_PITCH_ADJUST"),
                            ("cable.modulator1Pitch", "LOCAL_MODULATOR_0_PITCH_ADJUST"),
                            ("cable.modulator2Pitch", "LOCAL_MODULATOR_1_PITCH_ADJUST"),
                            ("cable.volumePostFX", "GLOBAL_VOLUME_POST_FX"),
                            ("cable.volumePostReverbSend", "GLOBAL_VOLUME_POST_REVERB_SEND"),
                            ("cable.localVolume", "LOCAL_VOLUME")]:
            self.assertEqual([t["param"] for t in destination(name)["targets"]], [param], name)
        cable_names = sorted(d["name"] for d in catalogue()["cable_destinations"] if d["name"].startswith("cable."))
        self.assertEqual(len(cable_names), 8, cable_names)
        self.assertEqual(destination("defaultParams.oscAPulseWidth")["targets"][0]["patch_cable_name"], "oscAPhaseWidth")

    def test_the_volume_names_split_by_source(self):
        self.assertEqual(cable_name("velocity", "LOCAL_VOLUME"), ["defaultParams.volume"])
        self.assertEqual(cable_name("lfo1", "LOCAL_VOLUME"), ["defaultParams.volume"])
        self.assertEqual(cable_name("compressor", "GLOBAL_VOLUME_POST_REVERB_SEND"), ["defaultParams.volume"])
        self.assertEqual(cable_name("compressor", "LOCAL_VOLUME"), ["cable.localVolume"])
        self.assertEqual(cable_name("velocity", "GLOBAL_VOLUME_POST_REVERB_SEND"), ["cable.volumePostReverbSend"])
        self.assertEqual(cable_name("compressor", "GLOBAL_VOLUME_POST_FX"), ["cable.volumePostFX"])
        # A name with the wrong source is unknown.
        self.assertEqual([t["sources"] for t in destination("cable.localVolume")["targets"]], [["compressor"]])
        self.assertNotIn("compressor", destination("cable.volumePostReverbSend")["targets"][0]["sources"])

    def test_the_refused_cables_come_from_the_firmware(self):
        rules = catalogue()["cable_rules"]

        def refused(source, param):
            return source in next(t for d in catalogue()["cable_destinations"] for t in d["targets"]
                                  if t["param"] == param and source in t["sources"])["refused"]

        self.assertTrue(refused("envelope1", "LOCAL_VOLUME"))
        self.assertTrue(refused("compressor", "LOCAL_VOLUME"))
        self.assertFalse(refused("velocity", "LOCAL_VOLUME"))
        self.assertTrue(refused("velocity", "GLOBAL_VOLUME_POST_FX"))
        self.assertTrue(refused("velocity", "GLOBAL_VOLUME_POST_REVERB_SEND"))
        self.assertFalse(refused("compressor", "GLOBAL_VOLUME_POST_REVERB_SEND"))
        self.assertTrue(refused("envelope2", "GLOBAL_DELAY_RATE"))  # a local source to a global param
        self.assertFalse(refused("lfo1", "GLOBAL_DELAY_RATE"))
        when = {w["when"]: w for w in rules["when"]}
        self.assertIn("LOCAL_LPF_FREQ", when["the LPF is off"]["params"])
        self.assertIn("GLOBAL_LFO_FREQ_1", when["LFO 1 is synced"]["params"])
        self.assertIn("LOCAL_OSC_A_VOLUME", when["the synth mode is Ringmod"]["params"])
        self.assertEqual(when["the sound is a Kit drum"]["sources"], ["note"])
        self.assertEqual(rules["dropped_on_read"][0]["source"], "x")
        self.assertIn("unpatched", rules["unpatched_destinations"]["finding"])


class Tables(unittest.TestCase):
    """The three committed files and --check (§4.1)."""

    def test_regenerating_a_clean_tree_changes_nothing(self):
        r = run_tool("--check", "--firmware-dir", FIRMWARE)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def generated_copy(self, tmp):
        """A copy of every firmware file the generator reads (and the menu-item classes), generated into tmp/out."""
        fw = Path(tmp) / "fw"
        shutil.copytree(FIRMWARE / "src/deluge/gui/menu_item", fw / "src/deluge/gui/menu_item")
        for rel in list(catalogue()["input_hashes"]):
            (fw / rel).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(FIRMWARE / rel, fw / rel)
        out = Path(tmp) / "out"
        r = run_tool("--firmware-dir", fw, "--out-dir", out)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(run_tool("--check", "--firmware-dir", fw, "--out-dir", out).returncode, 0)
        return fw, out

    def test_check_fails_when_a_firmware_input_changes(self):
        with tempfile.TemporaryDirectory() as tmp:
            fw, out = self.generated_copy(tmp)
            with open(fw / "src/deluge/modulation/params/param.h", "a") as f:
                f.write("\n// a pin move\n")
            r = run_tool("--check", "--firmware-dir", fw, "--out-dir", out)
            self.assertEqual(r.returncode, 1)
            self.assertIn("changed firmware input: src/deluge/modulation/params/param.h", r.stdout)

    def test_check_fails_when_a_class_changes(self):
        with tempfile.TemporaryDirectory() as tmp:
            fw, out = self.generated_copy(tmp)
            with open(fw / "src/deluge/gui/menu_item/voice/polyphony.h", "a") as f:
                f.write("\n// a pin move\n")
            r = run_tool("--check", "--firmware-dir", fw, "--out-dir", out)
            self.assertEqual(r.returncode, 1)
            self.assertIn("changed class: voice::VoiceCount", r.stdout)

    def test_check_fails_when_a_base_class_changes(self):
        with tempfile.TemporaryDirectory() as tmp:
            fw, out = self.generated_copy(tmp)
            with open(fw / "src/deluge/gui/menu_item/integer.h", "a") as f:
                f.write("\n// a pin move\n")
            r = run_tool("--check", "--firmware-dir", fw, "--out-dir", out)
            self.assertEqual(r.returncode, 1)
            self.assertIn("changed class: voice::VoiceCount", r.stdout)

    def test_a_pin_move_alone_leaves_the_tables_alone(self):
        # The firmware commit isn't written into the tables: only what was read counts.
        self.assertNotIn("firmware_commit", catalogue())
        for rel in (sound_catalogue.OUT_DART, sound_catalogue.OUT_INC, sound_catalogue.OUT_JSON):
            self.assertNotIn("from the firmware (", (ROOT / rel).read_text(), rel)

    def test_check_fails_when_a_generated_file_is_edited_by_hand(self):
        for rel in (sound_catalogue.OUT_DART, sound_catalogue.OUT_INC, sound_catalogue.OUT_JSON):
            with self.subTest(rel), tempfile.TemporaryDirectory() as tmp:
                fw, out = self.generated_copy(tmp)
                with open(out / rel, "a") as f:
                    f.write("\n")
                r = run_tool("--check", "--firmware-dir", fw, "--out-dir", out)
                self.assertEqual(r.returncode, 1)
                self.assertIn(f"stale or edited by hand: {rel}", r.stdout)

    def test_the_committed_json_is_the_catalogue(self):
        self.assertEqual(json.loads((ROOT / sound_catalogue.OUT_JSON).read_text())["settings"],
                         catalogue()["settings"])

    def test_the_cpp_table_names_every_setting(self):
        inc = (ROOT / sound_catalogue.OUT_INC).read_text()
        for e in catalogue()["settings"]:
            self.assertIn(json.dumps(e["name"]), inc)

    def test_the_cpp_table_has_one_item_row_per_setting_in_order(self):
        """E43: menu_route.cpp indexes the CATALOGUE_ITEM rows as editor.cpp indexes the route rows."""
        lines = (ROOT / sound_catalogue.OUT_INC).read_text().splitlines()
        routes = [ln.split('"')[1] for ln in lines if ln.startswith(("CATALOGUE_PATCHED(", "CATALOGUE_UNPATCHED(",
                                                                     "CATALOGUE_CABLE(", "CATALOGUE_MENU("))]
        items = [ln.split('"')[1] for ln in lines if ln.startswith("CATALOGUE_ITEM(")]
        self.assertEqual(routes, items)
        self.assertEqual(items, names())

    def test_the_cpp_table_has_one_kit_item_row_per_kit_setting_in_order(self):
        """E52: the Kit's rows, route then item, in the JSON's order, each with its scope."""
        lines = (ROOT / sound_catalogue.OUT_INC).read_text().splitlines()
        for scope, key in (("CATALOGUE_SCOPE_KIT_ROW", "kit_row_settings"),
                           ("CATALOGUE_SCOPE_KIT_FX", "kit_fx_settings")):
            want = [e["name"] for e in catalogue()[key]]
            routes = [ln.split('"')[1] for ln in lines
                      if ln.startswith((f"CATALOGUE_KIT_UNPATCHED({scope},", f"CATALOGUE_KIT_MENU({scope},"))]
            items = [ln.split('"')[1] for ln in lines if ln.startswith(f"CATALOGUE_KIT_ITEM({scope},")]
            self.assertEqual(routes, want, key)
            self.assertEqual(items, want, key)
        hidden = [ln.split('"')[1] for ln in lines if ln.startswith("CATALOGUE_NOT_IN_KIT_DRUM(")]
        self.assertEqual(hidden, [e["name"] for e in catalogue()["settings"] if e.get("in_kit_drum") is False])


def kit_row(name):
    return next(e for e in catalogue()["kit_row_settings"] if e["name"] == name)


def kit_fx(name):
    return next(e for e in catalogue()["kit_fx_settings"] if e["name"] == name)


class KitItems(unittest.TestCase):
    """E52, spec-v2 §13.1: the 5 Kit-row items, the drum's name, the Kit FX menu and the Kit arpeggiator."""

    def test_the_five_kit_row_items_and_the_name_are_kit_row_settings(self):
        got = {e["name"]: e["menu_item"]["var"] for e in catalogue()["kit_row_settings"]}
        self.assertEqual(got, {
            "name": "drumNameEditMenu",
            "arpeggiator.noteMode": "arpNoteModeMenuForDrums",
            "arpeggiator.chordType": "arpChordSimulatorMenuKit",
            "arpeggiator.kitArp": "arpIncludeInKitArpMenu",
            "sideChainSend": "sidechainSendMenu",
            "midiOutput.noteForDrum": "outputMidiNoteForDrumMenu",
        })
        self.assertEqual(kit_row("name")["route"], "drum_name")
        not_settings = {e["var"] for e in catalogue()["not_settings"]}
        self.assertFalse(not_settings & set(got.values()))

    def test_a_drum_note_mode_replaces_the_synths(self):
        drum, synth = kit_row("arpeggiator.noteMode"), setting("arpeggiator.noteMode")
        self.assertTrue(drum["replaces"])
        self.assertFalse(synth["in_kit_drum"])
        self.assertEqual([o["value"] for o in drum["options"]],
                         ["up", "down", "upDown", "random", "walk1", "walk2", "walk3"])
        self.assertFalse(kit_row("sideChainSend").get("replaces", False))

    def test_kit_row_values_are_the_stored_ones(self):
        self.assertEqual(kit_row("sideChainSend")["display"], "half50")
        self.assertEqual(kit_row("sideChainSend")["range"], [0, sound_catalogue.INT32_MAX])
        note = kit_row("midiOutput.noteForDrum")
        self.assertEqual((note["range"], note["display_map"]), ([0, 127], {"255": 60}))
        self.assertEqual([o["value"] for o in kit_row("arpeggiator.kitArp")["options"]], [0, 1])
        self.assertEqual([o["value"] for o in kit_row("arpeggiator.chordType")["options"]], list(range(9)))

    def test_synth_only_settings_hide_in_a_drum(self):
        self.assertEqual(sorted(e["name"] for e in catalogue()["settings"] if e.get("in_kit_drum") is False),
                         ["arpeggiator.noteMode", "defaultParams.chordPolyphony", "defaultParams.chordProbability"])
        self.assertEqual(sound_catalogue.KIT_DRUM_HIDDEN, "Not in a Kit drum")

    def test_kit_fx_params_have_the_kit_files_names(self):
        """GlobalEffectable's writer names the Kit's own unpatched params; the shared ones keep the Sound's."""
        for name, param in [("defaultParams.volume", "UNPATCHED_VOLUME"), ("defaultParams.pan", "UNPATCHED_PAN"),
                            ("defaultParams.pitchAdjust", "UNPATCHED_PITCH_ADJUST"),
                            ("defaultParams.lpf.frequency", "UNPATCHED_LPF_FREQ"),
                            ("defaultParams.hpf.resonance", "UNPATCHED_HPF_RES"),
                            ("defaultParams.delay.feedback", "UNPATCHED_DELAY_AMOUNT"),
                            ("defaultParams.reverbAmount", "UNPATCHED_REVERB_SEND_AMOUNT"),
                            ("defaultParams.modFXDepth", "UNPATCHED_MOD_FX_DEPTH"),
                            ("defaultParams.sidechainCompressorVolume", "UNPATCHED_SIDECHAIN_VOLUME"),
                            ("defaultParams.arpeggiatorRate", "UNPATCHED_ARP_RATE"),
                            ("defaultParams.equalizer.bass", "UNPATCHED_BASS"),
                            ("defaultParams.bitCrush", "UNPATCHED_BITCRUSHING")]:
            e = kit_fx(name)
            self.assertEqual((e["stored_in"], e["route"], e["param"]), ("unpatched", "unpatched", param), name)
        self.assertEqual(kit_fx("defaultParams.pan")["display"], "pan25")
        for name in ["lpfMode", "hpfMode", "modFXType", "delay.sync", "stutter.direction", "sidechain.attack",
                     "audioCompressor.ratio"]:
            self.assertEqual(kit_fx(name)["stored_in"], "mca", name)

    def test_kit_fx_has_no_patched_param_and_no_cable(self):
        for e in catalogue()["kit_fx_settings"]:
            self.assertNotIn(e["stored_in"], ("patched", "cable", "sound", "source"), e["name"])

    def test_the_kit_arpeggiator(self):
        """kitArpMenu: its unpatched params are the Kit file's; its ArpeggiatorSettings are the clip's, which a Kit
        file doesn't store (Kit::writeDataToFile), so they are not in the preset."""
        self.assertEqual(kit_fx("defaultParams.arpeggiatorRate")["menu_item"]["var"], "arpKitRateMenu")
        for name in ["defaultParams.arpeggiatorGate", "defaultParams.rhythm", "defaultParams.sequenceLength",
                     "defaultParams.spreadVelocity"]:
            self.assertFalse(kit_fx(name)["not_in_preset"], name)
        for name in ["clip.arpeggiator.arpMode", "clip.arpeggiator.sync", "clip.arpeggiator.noteMode",
                     "clip.arpeggiator.randomizerLock"]:
            e = kit_fx(name)
            self.assertTrue(e["not_in_preset"], name)
            self.assertEqual(e["stored_in"], "clip", name)
        # Not in the preset: the menu's own value, a number, as every not_in_preset Setting (the options' indexes).
        mode = kit_fx("clip.arpeggiator.arpMode")
        self.assertEqual((mode["value_type"], mode["range"]), ("number", [0, 1]))
        self.assertEqual([o["value"] for o in mode["options"]], [0, 1])
        self.assertNotIn("arpeggiator.chordType", [e["name"] for e in catalogue()["kit_fx_settings"]])

    def test_kit_fx_changes_shown_follows_its_own_shown_if(self):
        """The randomizer's items read the Kit arpeggiator's mode, which Kit FX names clip.arpeggiator.arpMode."""
        for name in ["lpfMode", "hpfMode", "modFXType", "stutter.direction", "clip.arpeggiator.arpMode",
                     "song.reverb.model", "song.reverb.compressor.volume"]:
            self.assertTrue(kit_fx(name)["changes_shown"], name)
        self.assertFalse(kit_fx("defaultParams.volume")["changes_shown"])
        self.assertEqual(kit_fx("defaultParams.spreadGate")["shown_if"],
                         setting("defaultParams.spreadGate")["shown_if"])

    def test_kit_fx_lists_only_what_its_menu_can_show(self):
        """The items whose isRelevant() is false under affect-entire (octaves.h, octave_mode.h: not
        editingKitAffectEntire(); the randomizer's sound-only and non-Kit items) aren't Kit FX Settings."""
        names = {e["name"] for e in catalogue()["kit_fx_settings"]}
        for name in ["clip.arpeggiator.numOctaves", "clip.arpeggiator.octaveMode", "defaultParams.spreadOctave",
                     "defaultParams.chordPolyphony", "defaultParams.chordProbability"]:
            self.assertNotIn(name, names)
        self.assertIn("clip.arpeggiator.stepRepeat", names)

    def test_the_kit_fx_note_mode_always_shows(self):
        e = kit_fx("clip.arpeggiator.noteMode")
        self.assertEqual((e["shown"], e["shown_if"], e.get("hidden_reason")), ("always", "True", None))

    def test_the_kit_lists_have_a_shown_if(self):
        """Every Kit Setting but the Song's reverb items has a "shown when" (those follow settings[]'s rule)."""
        for e in catalogue()["kit_row_settings"]:
            self.assertEqual(e["shown_if"], "True", e["name"])
        for e in catalogue()["kit_fx_settings"]:
            if e["stored_in"] != "song":
                self.assertIn("shown_if", e, e["name"])
        self.assertEqual(kit_fx("defaultParams.lpf.frequency")["shown_if"],
                         "(hpfMode if '.hpf' in name else lpfMode) != 'Off'")

    def test_a_kit_item_misread_against_is_relevant_fails_the_run(self):
        """The run reads each item's isRelevant() for the Kit terms it ANDs in, and fails when CLASSES disagrees."""
        for cls, key in [("arpeggiator::Octaves", "kit_fx"),
                         ("randomizer::RandomizerNonKitSoundUnpatchedParam", "kit_drum"),
                         ("randomizer::RandomizerNonKitSoundUnpatchedParam", "kit_fx")]:
            spec = {k: v for k, v in sound_catalogue.CLASSES[cls].items() if k != key}
            with mock.patch.dict(sound_catalogue.CLASSES, {cls: spec}):
                with self.assertRaises(SystemExit) as cm:
                    sound_catalogue.build(FIRMWARE)
            self.assertIn(cls, str(cm.exception))

    def test_kit_terms_of_reads_only_what_answers_for_the_whole_function(self):
        """A Kit term ANDs into isRelevant()'s answer only from the top level; anything else is None (E53)."""
        read = sound_catalogue.kit_terms_of
        self.assertEqual(read("return !soundEditor.editingKitRow() && x;"), {"!editingKitRow"})
        self.assertEqual(read("return !soundEditor.editingKit () && y;"), {"!editingKit"})
        self.assertEqual(read("return getCurrentOutputType() != OutputType::KIT && y;"), {"!editingKit"})
        self.assertEqual(read("if (getCurrentOutputType() == OutputType::KIT) return false; return y;"),
                         {"!editingKit"})
        self.assertEqual(read("if (soundEditor.editingKitRow() || z) { return false; } return y;"),
                         {"!editingKitRow"})
        self.assertEqual(read("return x || soundEditor.editingKit();"), set())
        self.assertIsNone(read("if (a) { return soundEditor.editingKitRow() && x; } return true;"))
        self.assertIsNone(read("if (a) { if (soundEditor.editingKit()) return false; } return x;"))
        self.assertIsNone(read("if (a) return true; return soundEditor.editingKit() && x;"))
        self.assertIsNone(read("return getCurrentKit() != nullptr && x;"))
        self.assertIsNone(read("return x ? soundEditor.editingKit() : y;"))

    def test_kit_terms_follow_a_base_class_in_the_same_file(self):
        """OctaveModeToNoteMode and NoteModeFromOctaveMode inherit isRelevant() from a class in their own header."""
        b = sound_catalogue.Builder(FIRMWARE)
        self.assertEqual(b.kit_terms("arpeggiator::OctaveModeToNoteMode"), b.kit_terms("arpeggiator::OctaveMode"))
        self.assertEqual(b.kit_terms("arpeggiator::NoteModeFromOctaveMode"), b.kit_terms("arpeggiator::NoteMode"))
        self.assertNotEqual(b.kit_terms("arpeggiator::NoteMode"), set())

    def test_a_class_is_found_in_its_own_folder_exactly(self):
        """sidechain::Shape is menu_item/sidechain/shape.h, not reverb/sidechain/shape.h (E53)."""
        b = sound_catalogue.Builder(FIRMWARE)
        self.assertEqual(b.class_info("sidechain::Shape")["files"][0], "src/deluge/gui/menu_item/sidechain/shape.h")
        self.assertEqual(b.class_info("reverb::sidechain::Shape")["files"][0],
                         "src/deluge/gui/menu_item/reverb/sidechain/shape.h")

    def test_the_kit_lists_have_no_pads_or_roll_areas(self):
        for e in catalogue()["kit_fx_settings"]:
            self.assertIsNone(e["pad"], e["name"])
        for e in catalogue()["kit_fx_settings"] + catalogue()["kit_row_settings"]:
            self.assertIsNone(e["roll_area"], e["name"])

    def test_the_committed_json_has_the_kit_lists(self):
        committed = json.loads((ROOT / sound_catalogue.OUT_JSON).read_text())
        self.assertEqual(committed["kit_row_settings"], catalogue()["kit_row_settings"])
        self.assertEqual(committed["kit_fx_settings"], catalogue()["kit_fx_settings"])

    def test_the_dart_table_has_the_kit_lists(self):
        dart = (ROOT / sound_catalogue.OUT_DART).read_text()
        self.assertIn("const catalogueKitRowSettings = <CatalogueSetting>[", dart)
        self.assertIn("const catalogueKitFxSettings = <CatalogueSetting>[", dart)
        self.assertIn("inKitDrum: false", dart)
        self.assertIn("replaces: true", dart)


if __name__ == "__main__":
    unittest.main()
