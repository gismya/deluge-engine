"""Kit Parity (E57, spec-v2 §13.8) without an Engine: the generated CC0 Kits (tools/parity/kits.py), a Kit's padding
and script in the saved-file checks, the saved card's Kits taking pack/'s samples (sample roots), and the CLI's Kit
runs. CC0 pack/ paths and made-up bytes only."""

import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))  # run as a script too: `tests` and `tools` import from the repo root
from tools import cc0_card  # noqa: E402
from tools.parity import __main__ as cli  # noqa: E402
from tools.parity import driver, kits, saved, script, tier  # noqa: E402

FIRMWARE = Path(os.environ.get("DELUGE_FIRMWARE_DIR", ROOT / "firmware"))
PACK = FIRMWARE / "pack"


def cc0_paths():
    return {p.upper() for p in cc0_card.cc0_files((PACK / "LICENSES.md").read_text())}


class GeneratedKitsTest(unittest.TestCase):
    def test_the_drum_samples_are_pack_s_cc0_ones_only(self):
        samples = kits.drum_samples(PACK)
        self.assertGreaterEqual(len(samples), 8, "the Kit tier plays 8 drums")
        self.assertTrue(all(p.upper() in cc0_paths() for p in samples))
        self.assertTrue(all(p.startswith("SAMPLES/DRUMS/") and p.endswith(".wav") for p in samples))
        self.assertNotIn("SAMPLES/DRUMS/Snare/Dub/GEN DDD1 Snare wet.wav", samples, "derived from the factory")

    def test_every_kit_names_only_cc0_samples_and_is_the_same_each_time(self):
        made = kits.generated_kits(PACK)
        self.assertEqual(made, kits.generated_kits(PACK))
        self.assertEqual(sorted(made), sorted([kits.EVERY_DRUM, kits.SHAPED, kits.MIXED_KINDS]))
        for path, xml in made.items():
            with self.subTest(path):
                self.assertTrue(path.startswith("KITS/"))
                refs = script.referenced_files(xml)
                self.assertTrue(refs)
                self.assertFalse([r for r in refs if r.upper() not in cc0_paths()])

    def test_every_drum_kit_plays_each_sample_once(self):
        xml = kits.generated_kits(PACK)[kits.EVERY_DRUM]
        self.assertEqual(script.referenced_files(xml), kits.drum_samples(PACK))
        self.assertEqual(script.kit_drum_count(xml), len(kits.drum_samples(PACK)))

    def test_the_shaped_kit_fills_the_kit_tier(self):
        self.assertEqual(script.kit_drum_count(kits.generated_kits(PACK)[kits.SHAPED]), script.KIT_DRUMS)

    def test_the_mixed_kit_has_a_gate_and_a_midi_drum_among_sound_drums(self):
        xml = kits.generated_kits(PACK)[kits.MIXED_KINDS]
        self.assertEqual(script.kit_drum_count(xml), 5)
        self.assertIn(b"<gateOutput>", xml)
        self.assertIn(b"<midiOutput>", xml)
        self.assertIn(b"<selectedDrumIndex>2</selectedDrumIndex>", xml)

    def test_the_session_edits_the_first_drum_which_every_cc0_kit_has_as_a_sound(self):
        for line in kits.SESSION:
            for item in line.split():
                name = item.split("=", 1)[0].removeprefix("cable:velocity:")
                if name.startswith("soundSources."):
                    self.assertTrue(name.startswith("soundSources.0."), item)
        with tempfile.TemporaryDirectory() as tmp:
            card = kits.make_card(Path(tmp) / "card", PACK)
            for path in kits.cc0_kits(PACK):
                with self.subTest(path):
                    first = (card / path).read_bytes().split(b"<soundSources>", 1)[1].lstrip()
                    self.assertTrue(first.startswith(b"<sound>"), "drum 0 is a sound drum")

    def test_the_card_holds_the_fixture_the_generated_kits_and_their_samples(self):
        with tempfile.TemporaryDirectory() as tmp:
            card = kits.make_card(Path(tmp) / "card", PACK)
            paths = kits.cc0_kits(PACK)
            self.assertEqual(paths[0], "KITS/E52 CC0 KIT.XML")
            self.assertEqual(saved.card_kits(card), sorted(paths, key=str.lower))
            for path in paths:
                for ref in script.referenced_files((card / path).read_bytes()):
                    self.assertIsNotNone(script.find_on_card(card, ref), f"{path} names {ref}")


class KitSavedFileTest(unittest.TestCase):
    KIT = (b'<?xml version="1.0" encoding="UTF-8"?>\n<kit\n\tfirmwareVersion="c1.3.0">\n\t<soundSources>\n'
           b'\t\t<sound\n\t\t\tname="A" />\n\t</soundSources>\n</kit>\n')

    def test_a_kit_is_padded_before_its_kit_element_not_its_first_drum(self):
        out = saved.padded(self.KIT, 4000)
        self.assertEqual(out.replace(b"\n" * 4000 + b"<kit", b"<kit", 1), self.KIT)
        with self.assertRaises(ValueError):
            saved.padded(b"<song></song>", 10)

    def test_a_kit_plays_the_kit_script(self):
        self.assertEqual(saved.play_lines("kit", self.KIT), script.kit_lines(1))
        eight = kits.generated_kits(PACK)[kits.EVERY_DRUM]
        self.assertEqual(saved.play_lines("kit", eight), script.kit_lines(script.KIT_DRUMS))
        self.assertEqual(saved.play_lines("synth", b""), script.synth_lines())

    def test_the_kit_fixtures_are_saved_under_kits(self):
        self.assertEqual(saved.kit_fixture_paths(),
                         ["KITS/SAVED/CC0 EVERY DRUM EDITED.XML", "KITS/SAVED/CC0 SHAPED EDITED.XML"])


class SampleRootsTest(unittest.TestCase):
    """A saved Kit on the saved card plays pack/'s samples: both sides' cards get them from the preset's sample
    roots, and the Reference's key hashes them."""

    def card(self, tmp):
        card = Path(tmp, "card")
        (card / "KITS").mkdir(parents=True)
        (card / "KITS" / "K.XML").write_bytes(b'<kit><soundSources><sound><osc1><fileName>SAMPLES/DRUMS/Clap/GEN '
                                              b'Clap 1.wav</fileName></osc1></sound></soundSources></kit>')
        return card

    def test_without_roots_the_sample_is_missing(self):
        with tempfile.TemporaryDirectory() as tmp:
            card = self.card(tmp)
            preset = driver.make_preset(card / "KITS" / "K.XML", card)
            self.assertEqual(tier.missing_samples(preset), ["SAMPLES/DRUMS/Clap/GEN Clap 1.wav"])

    def test_with_pack_as_a_root_both_sides_get_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            card = self.card(tmp)
            preset = driver.make_preset(card / "KITS" / "K.XML", card, sample_roots=(PACK,))
            self.assertEqual(tier.missing_samples(preset), [])
            self.assertEqual(preset.files[1], ("SAMPLES/DRUMS/Clap/GEN Clap 1.wav",
                                               (PACK / "SAMPLES/DRUMS/Clap/GEN Clap 1.wav").resolve()))
            self.assertEqual(driver.twin(preset).sample_roots, preset.sample_roots)
            staged = driver.stage_card(preset, Path(tmp, "scratch"))
            self.assertNotEqual(staged, card)
            self.assertEqual((staged / "SAMPLES/DRUMS/Clap/GEN Clap 1.wav").read_bytes(),
                             (PACK / "SAMPLES/DRUMS/Clap/GEN Clap 1.wav").read_bytes())
            self.assertEqual(driver.stage_card(preset, Path(tmp, "scratch")), staged, "staged once")
            self.assertFalse((card / "SAMPLES").exists(), "the card folder itself is never written")

    def test_a_preset_whose_card_has_its_samples_is_not_staged(self):
        crack = PACK / "SYNTHS/GENERATIVE/FX/GEN Dub Impact Crack.XML"  # names a sample pack/ holds
        with tempfile.TemporaryDirectory() as tmp:
            preset = driver.make_preset(crack, PACK, sample_roots=(PACK,))
            self.assertGreater(len(preset.files), 1)
            self.assertEqual(driver.stage_card(preset, Path(tmp)), PACK.resolve())

    def test_a_sample_root_outside_the_cc0_cards_keeps_reports_out_of_the_repo(self):
        with tempfile.TemporaryDirectory() as tmp:
            other = Path(tmp, "other")
            (other / "SAMPLES/DRUMS/Clap").mkdir(parents=True)
            (other / "SAMPLES/DRUMS/Clap/GEN Clap 1.wav").write_bytes(b"RIFF")
            kit = tier.SAVED_CARD / saved.kit_fixture_paths()[0]
            if not kit.exists():
                self.skipTest("no saved Kit fixture yet")
            preset = driver.make_preset(kit, tier.SAVED_CARD, sample_roots=(other,))
            with self.assertRaises(RuntimeError):
                tier.guard_repo_paths([ROOT / "parity" / "x.md"], [preset])
            tier.guard_repo_paths([ROOT / "parity" / "x.md"],
                                  [driver.make_preset(kit, tier.SAVED_CARD, sample_roots=(PACK,))])


class SavedCardKitsTest(unittest.TestCase):
    def test_the_saved_card_holds_the_kit_fixtures_on_cc0_samples(self):
        self.assertEqual(saved.card_kits(tier.SAVED_CARD), saved.kit_fixture_paths())
        for path in saved.kit_fixture_paths():
            refs = script.referenced_files((tier.SAVED_CARD / path).read_bytes())
            self.assertTrue(refs)
            self.assertFalse([r for r in refs if r.upper() not in cc0_paths()], path)

    def test_the_smoke_tier_s_saved_set_has_them_with_pack_s_samples(self):
        presets = {p.card_path: p for p in cli.saved_presets()}
        for path in saved.kit_fixture_paths():
            with self.subTest(path):
                self.assertEqual(presets[path].kind, "kit")
                self.assertEqual(tier.missing_samples(presets[path]), [])
        self.assertIn(saved.FIXTURE_PATH, presets)
        stored = {p.stem for p in tier.SAVED_REFS.glob("*.json")}
        self.assertTrue({driver.safe_name(presets[p]) for p in saved.kit_fixture_paths()} <= stored,
                        "store --saved has stored their References")


CLEAN = {"level_db": 0.1, "envelope_db": 0.1, "f0_cents": 0.1, "spectrum_db": 0.1, "balance_db": 0.1,
         "release_ratio": 0.01}


class StoreOnlyTest(unittest.TestCase):
    """`store --saved --only` (E57): the new Kits are stored at today's firmware commit while the saved card's synths
    keep their References and known failures from an older one."""

    def test_storing_some_presets_keeps_the_others_references_and_known_failures(self):
        sine = driver.make_preset(PACK / "SYNTHS/GENERATIVE/GEN Sine Sub.XML")
        stab = driver.make_preset(PACK / "SYNTHS/GENERATIVE/GEN House Stab.XML")

        def result(preset, status, engine):
            return tier.Result(preset.card_path, "synth", "c", status=status, features={"notes": []},
                               calibration=CLEAN, engine=engine)

        fail = dict(CLEAN, spectrum_db=2.0)
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "refs"
            tier.store([result(sine, "fail", fail), result(stab, "pass", CLEAN)], [sine, stab], "old", folder,
                       accept=["GEN Sine Sub"], log=lambda _: None)
            before = tier.stored_path(sine, folder).read_text()
            tier.store([result(stab, "fail", fail)], [stab], "new", folder, accept=["GEN House Stab"],
                       keep_others=True, log=lambda _: None)
            self.assertEqual(tier.stored_path(sine, folder).read_text(), before, "the other stays as stored")
            self.assertIn('"new"', tier.stored_path(stab, folder).read_text())
            self.assertEqual(sorted(tier.load_known(folder / "known-failures.json")),
                             sorted([sine.card_path, stab.card_path]))
            tier.store([result(stab, "fail", fail)], [stab], "new", folder, log=lambda _: None)
            self.assertFalse(tier.stored_path(sine, folder).exists(), "without keep_others the set is only these")

    def test_only_goes_with_saved_and_names_a_saved_preset(self):
        with self.assertRaises(SystemExit):
            cli.main(["store", "--only", "CC0 SHAPED EDITED"])
        with mock.patch.object(cli, "store_set") as store, self.assertRaises(SystemExit):
            cli.main(["store", "--saved", "--only", "NO SUCH KIT"])
        store.assert_not_called()


class KitCliTest(unittest.TestCase):
    def test_resave_runs_the_cc0_kits_plain_and_after_the_kit_session_and_the_saved_card_s_kits(self):
        calls = []

        def fake(engine, card, presets, *, session=(), card_cache=None, **_):
            calls.append((Path(card).name, list(presets), session))
            return [saved.Resave(p, "identical") for p in presets]

        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(saved, "resave", side_effect=fake), \
                mock.patch.object(cli.tier, "REPORT_ROOT", Path(tmp)), mock.patch("builtins.print"):
            self.assertEqual(cli.main(["resave", "--engine", "/nonexistent"]), 0)
            report = Path(tmp, "resave", "report.md").read_text()
        kit_runs = [c for c in calls if c[1] == kits.cc0_kits()]
        self.assertEqual([c[2] for c in kit_runs], [(), kits.SESSION])
        self.assertIn("## Re-save after the Kit edit session, every CC0 Kit", report)
        saved_run = calls[-1]
        self.assertEqual(saved_run[1], saved.card_synths(tier.SAVED_CARD) + saved.card_kits(tier.SAVED_CARD))

    def test_resave_on_a_card_runs_its_synths_then_its_kits(self):
        calls = []

        def fake(engine, card, presets, *, session=(), card_cache=None, **_):
            calls.append(list(presets))
            return [saved.Resave(p, "identical") for p in presets]

        with tempfile.TemporaryDirectory() as tmp:
            card = Path(tmp, "card")
            for path in ("SYNTHS/A.XML", "KITS/B.XML", "KITS/C.XML"):
                (card / path).parent.mkdir(parents=True, exist_ok=True)
                (card / path).write_bytes(b"<x/>")
            with mock.patch.object(saved, "resave", side_effect=fake), mock.patch("builtins.print"):
                self.assertEqual(cli.main(["resave", "--engine", "/nonexistent", "--card", str(card),
                                           "--out", str(Path(tmp, "report"))]), 0)
            report = Path(tmp, "report", "report.md").read_text()
        self.assertEqual(calls, [["SYNTHS/A.XML"], ["KITS/B.XML", "KITS/C.XML"]])
        self.assertIn("## Re-save, 2 Kits on card", report)

    def test_saved_sound_kits_takes_cc0_kits_only(self):
        with self.assertRaises(SystemExit):
            cli.main(["saved-sound", "--kits", "--preset", "KITS/000 TR-808.XML"])

    def test_saved_sound_kits_reports_with_the_kit_session_and_never_fails_on_a_verdict(self):
        results = [saved.SoundResult(kits.EVERY_DRUM, "listening list"), saved.SoundResult(kits.SHAPED, "pass")]
        with tempfile.TemporaryDirectory() as tmp, \
                mock.patch.object(saved, "sound_check", return_value=results) as run, \
                mock.patch.object(cli.tier, "REPORT_ROOT", Path(tmp)), mock.patch("builtins.print"):
            self.assertEqual(cli.main(["saved-sound", "--kits", "--engine", "/nonexistent", "--no-listen"]), 0)
            self.assertEqual(run.call_args.args[2], kits.cc0_kits())
            report = Path(tmp, saved.KIT_SOUND_NAME, "report.md").read_text()
        self.assertIn("The edited Kit against its saved file", report)
        self.assertIn(kits.SESSION[0], report)


if __name__ == "__main__":
    unittest.main()
