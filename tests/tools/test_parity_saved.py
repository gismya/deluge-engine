"""Parity for saved files (E46, spec-v2 §12, tools/parity/saved.py) without an Engine: the re-save gate's byte
comparison, the edited-sound verdicts, the padding for loads at other moments, and the CLI's exit codes. Made-up
bytes and CC0 pack/ paths only."""

import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from tools.parity import __main__ as cli
from tools.parity import metrics, saved

ROOT = Path(__file__).resolve().parents[2]
FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))

SAVE = (b'<?xml version="1.0" encoding="UTF-8"?>\n<sound\n\tfirmwareVersion="c1.3.0"\n\tpolyphonic="auto">\n'
        b'\t<arpeggiator\n\t\tmode="off"\n\t\tnotePattern="000101030104060103040A0A0C030703" />\n'
        b'\t<defaultParams\n\t\tlpfFrequency="0x30000000" />\n</sound>\n')


class CompareSavesTest(unittest.TestCase):
    def test_the_same_bytes_are_identical(self):
        self.assertEqual(saved.compare_saves(SAVE, bytes(SAVE)), ("identical", ""))

    def test_a_new_note_pattern_alone_passes_and_is_named(self):
        other = SAVE.replace(b"000101030104060103040A0A0C030703", b"0001020203050206070209010A0D0E08")
        status, detail = saved.compare_saves(SAVE, other)
        self.assertEqual(status, "notePattern only")
        self.assertEqual(detail, "")
        self.assertTrue(saved.Resave("SYNTHS/X.XML", status).ok)

    def test_one_changed_byte_anywhere_else_fails(self):
        for at in (SAVE.index(b"0x30000000") + 3, SAVE.index(b"auto"), len(SAVE) - 2):
            changed = bytearray(SAVE)
            changed[at] ^= 0x01
            with self.subTest(at=at):
                status, detail = saved.compare_saves(SAVE, bytes(changed))
                self.assertEqual(status, "differs")
                line = SAVE[:at].count(b"\n") + 1
                self.assertEqual(detail, f"first difference on line {line}")
                self.assertFalse(saved.Resave("SYNTHS/X.XML", status, detail).ok)

    def test_a_changed_byte_beside_a_new_note_pattern_still_fails(self):
        other = SAVE.replace(b"000101030104060103040A0A0C030703", b"0001020203050206070209010A0D0E08")
        other = other.replace(b'mode="off"', b'mode="arp"')
        self.assertEqual(saved.compare_saves(SAVE, other)[0], "differs")

    def test_a_note_pattern_of_another_length_is_masked_but_the_attribute_must_stay(self):
        self.assertEqual(saved.compare_saves(SAVE, SAVE.replace(b'"000101030104060103040A0A0C030703"', b'"00"'))[0],
                         "notePattern only")
        self.assertEqual(saved.compare_saves(SAVE, SAVE.replace(b'notePattern=', b'notePatterX='))[0], "differs")
        self.assertEqual(saved.compare_saves(SAVE, SAVE.replace(b'"000101030104060103040A0A0C030703"', b'"00 01"'))[0],
                         "differs", "only hex digits are a pattern")

    def test_a_shorter_save_fails_with_both_sizes_and_no_content(self):
        status, detail = saved.compare_saves(SAVE, SAVE[:-10])
        self.assertEqual(status, "differs")
        self.assertIn(f"({len(SAVE)} and {len(SAVE) - 10} bytes)", detail)
        self.assertNotIn("sound", detail, "a line number and sizes only: safe in a factory card's report")

    def test_an_edit_error_fails_a_save_that_matches(self):
        self.assertFalse(saved.Resave("SYNTHS/X.XML", "identical", edit_errors=["edit error x: unknown Setting"]).ok)


class ResaveScriptTest(unittest.TestCase):
    def test_open_save_open_the_save_save_again_per_preset(self):
        lines = saved.resave_script(["SYNTHS/A.XML", "SYNTHS/B/C.XML"], session=("x=1",))
        self.assertEqual(lines[:2], ["hold midi_setup", "hold sample_clock"])
        self.assertEqual(lines[2:7], ["edit open SYNTHS/A.XML", "edit seq=1 x=1",
                                      "edit save _ENGINE/RESAVE/A/0000/A.XML", "edit open _ENGINE/RESAVE/A/0000/A.XML",
                                      "edit save _ENGINE/RESAVE/B/0000/A.XML"])
        self.assertEqual(lines[7], "edit open SYNTHS/B/C.XML")
        self.assertEqual(lines[-1], "wait 10", "the last save runs in the play part, which needs a length")
        self.assertNotIn("edit seq=1 x=1", saved.resave_script(["SYNTHS/A.XML"]), "no session: plain re-save")

    def test_edit_errors_belong_to_the_open_before_them(self):
        log = "\n".join(["edit open: A (1 values)", "edit error x: unknown Setting", "edit open: A (1 values)",
                         "edit open: B (1 values)", "edit open: B (1 values)", "edit error y: wrong value type"])
        self.assertEqual(saved._edit_errors(log), [["edit error x: unknown Setting"], [], [],
                                                   ["edit error y: wrong value type"]])

    def test_a_preset_gets_the_edit_errors_of_both_its_opens(self):
        log = "\n".join(["edit open: A", "edit error x: one", "edit open: A", "edit error y: two", "edit open: B",
                         "edit open: B"])
        out = Path(tempfile.mkdtemp())
        for i, p in enumerate(("SYNTHS/A.XML", "SYNTHS/B.XML")):
            for f in saved._save_paths(i, p):
                (out / f).parent.mkdir(parents=True, exist_ok=True)
                (out / f).write_bytes(SAVE)
        with mock.patch.object(saved, "_run_resave", return_value=(0, log, out)):
            got, _ = saved._resave_chunk("engine", "card", ["SYNTHS/A.XML", "SYNTHS/B.XML"], (), "scratch", None)
        self.assertEqual([r.edit_errors for r in got], [["edit error x: one", "edit error y: two"], []])

    def test_the_session_turns_retrig_phase_on_for_both_oscillators_first(self):
        self.assertTrue(saved.SESSION[0].startswith("osc1.retrigPhase=0 osc2.retrigPhase=0"))


class CC0SetTest(unittest.TestCase):
    def test_every_cc0_synth_and_only_those(self):
        synths = saved.cc0_synths(FIRMWARE / "pack")
        self.assertIn("SYNTHS/GENERATIVE/GEN Sine Sub.XML", synths)
        self.assertNotIn("SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML", synths, "derived from the factory: not CC0")
        self.assertTrue(all(p.startswith("SYNTHS/") for p in synths))

    def test_the_sound_report_skips_synths_naming_samples_the_cc0_card_lacks(self):
        synths = saved.sound_synths(FIRMWARE / "pack")
        self.assertIn("SYNTHS/GENERATIVE/FX/GEN Riser.XML", synths)
        self.assertNotIn("SYNTHS/GENERATIVE/FX/GEN Impact Boom.XML", synths, "names a factory sample")
        self.assertNotIn("SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML", synths, "names a derived sample")


class PaddingTest(unittest.TestCase):
    def test_newlines_go_before_the_sound_element_only(self):
        out = saved.padded(SAVE, 4000)
        self.assertEqual(out.replace(b"\n" * 4000 + b"<sound", b"<sound", 1), SAVE)
        self.assertNotIn(b"<!--", out, "never a comment: the reader freezes on a long one (E365)")
        with self.assertRaises(ValueError):
            saved.padded(b"<kit></kit>", 10)

    def test_at_least_three_loads_besides_the_first(self):
        self.assertGreaterEqual(len(saved.PADDINGS), 3)
        self.assertEqual(len(set(saved.PADDINGS)), len(saved.PADDINGS))


class VerdictTest(unittest.TestCase):
    def test_within_tolerance_passes_whatever_the_self_variation(self):
        self.assertEqual(saved.judge_metric(1.5, 0.0, 1.5), "pass")
        self.assertEqual(saved.judge_metric(0.2, None, 1.5), "pass")

    def test_over_tolerance_within_self_variation_is_listen(self):
        self.assertEqual(saved.judge_metric(2.0, 2.0, 1.5), "listen")
        self.assertEqual(saved.judge_metric(2.0, 3.1, 1.5), "listen")

    def test_above_self_variation_is_the_listening_list(self):
        self.assertEqual(saved.judge_metric(2.0, 1.9, 1.5), "listening list")
        self.assertEqual(saved.judge_metric(2.0, None, 1.5), "listening list", "unknown self-variation")
        self.assertEqual(saved.judge_metric(float("inf"), float("inf"), 3.0), "listening list",
                         "an unmeasurable value is never within an unmeasurable self-variation")

    def test_the_tolerances_are_v1s(self):
        self.assertEqual(metrics.TOLERANCES, {"level_db": 0.5, "envelope_db": 1.5, "f0_cents": 3.0,
                                              "spectrum_db": 1.5, "balance_db": 0.5, "release_ratio": 0.10})

    def test_the_worst_metric_decides(self):
        edited = {m: 0.0 for m in metrics.METRICS}
        edited.update(envelope_db=2.0, spectrum_db=1.7)
        sv = {m: 0.0 for m in metrics.METRICS}
        sv.update(envelope_db=2.5, spectrum_db=1.0)
        status, verdicts = saved.judge_saved(edited, sv)
        self.assertEqual(status, "listening list")
        self.assertEqual(verdicts["envelope_db"], "listen")
        self.assertEqual(verdicts["spectrum_db"], "listening list")
        self.assertEqual(saved.judge_saved({m: 0.0 for m in metrics.METRICS}, sv)[0], "pass")


def result(status):
    return saved.SoundResult("SYNTHS/GENERATIVE/GEN Sine Sub.XML", status)


class CliTest(unittest.TestCase):
    def test_resave_exits_1_on_a_changed_byte(self):
        changed = bytearray(SAVE)
        changed[SAVE.index(b"auto")] ^= 1
        bad = saved.Resave("SYNTHS/GENERATIVE/GEN Sine Sub.XML", *saved.compare_saves(SAVE, bytes(changed)))
        good = saved.Resave("SYNTHS/GENERATIVE/GEN Dub Sub.XML", "notePattern only")
        for results, code in (([good], 0), ([good, bad], 1)):
            with self.subTest(code=code), tempfile.TemporaryDirectory() as tmp, \
                    mock.patch.object(saved, "resave", return_value=results), \
                    mock.patch.object(cli.tier, "REPORT_ROOT", Path(tmp)), mock.patch("builtins.print"):
                self.assertEqual(cli.main(["resave", "--engine", "/nonexistent"]), code)
                report = Path(tmp, "resave", "report.md").read_text()
                self.assertIn("first difference on line 4" if code else "notePattern only", report)

    def test_saved_sound_never_fails_on_a_verdict(self):
        for statuses, code in ((["pass", "listen", "listening list"], 0), (["pass", "not run"], 1)):
            with self.subTest(statuses=statuses), tempfile.TemporaryDirectory() as tmp, \
                    mock.patch.object(saved, "sound_check", return_value=[result(s) for s in statuses]), \
                    mock.patch.object(cli.tier, "REPORT_ROOT", Path(tmp)), mock.patch("builtins.print"):
                self.assertEqual(cli.main(["saved-sound", "--engine", "/nonexistent", "--no-listen"]), code)
                self.assertIn("listening list", Path(tmp, "saved-sound", "report.md").read_text())

    def test_saved_sound_takes_cc0_synths_only(self):
        with self.assertRaises(SystemExit):
            cli.main(["saved-sound", "--preset", "SYNTHS/GENERATIVE/GEN Echo Chord Dry.XML"])

    def test_a_card_report_never_goes_inside_the_repo(self):
        with mock.patch.object(saved, "resave") as run, self.assertRaises(SystemExit) as refused:
            cli.main(["resave", "--card", "/nonexistent/sdcard", "--out", str(ROOT / "parity" / "x")])
        run.assert_not_called()
        self.assertIn("inside the repo", str(refused.exception))

    def test_store_takes_one_card(self):
        with mock.patch("sys.stderr"), self.assertRaises(SystemExit):
            cli.main(["store", "--saved", "--dx7"])

    def test_preset_and_save_card_need_card(self):
        with self.assertRaises(SystemExit):
            cli.main(["resave", "--save-card", "/tmp/x"])


class SaveCardTest(unittest.TestCase):
    def test_a_clone_with_each_first_save_and_the_source_untouched(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp, "card")
            (src / "SYNTHS").mkdir(parents=True)
            (src / "SYNTHS" / "A.XML").write_bytes(b"original")
            (src / "SAMPLES").mkdir()
            (src / "SAMPLES" / "s.wav").write_bytes(b"RIFF")
            n = saved.save_card(src, Path(tmp, "saved"), [saved.Resave("SYNTHS/A.XML", "identical", first=b"saved")])
            self.assertEqual(n, 1)
            self.assertEqual(Path(tmp, "saved", "SYNTHS", "A.XML").read_bytes(), b"saved")
            self.assertEqual(Path(tmp, "saved", "SAMPLES", "s.wav").read_bytes(), b"RIFF")
            self.assertEqual((src / "SYNTHS" / "A.XML").read_bytes(), b"original")
            with self.assertRaises(SystemExit):
                saved.save_card(src, Path(tmp, "saved"), [])
            with self.assertRaises(SystemExit):
                saved.save_card(src, ROOT / "build" / "saved-card", [])


if __name__ == "__main__":
    unittest.main()
