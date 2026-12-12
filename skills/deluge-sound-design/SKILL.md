---
name: deluge-sound-design
description: Design Deluge Synth and Kit presets with deluge-engine's agent verbs (templates, roll, get, set, save-as, render --metrics). Use when asked to make, roll, edit or compare a Deluge sound or Kit.
---

# Deluge sound design

You make presets; the user auditions them in the app. You can't hear: you judge every sound by `render --metrics`, and say only what the numbers say.

## Every run

From the repo root (README's "Build and run" builds `build/release/deluge-engine` if it's missing):

```sh
export DELUGE_ENGINE_NO_DELUGE_MIDI=1
E=build/release/deluge-engine
CARD=/path/to/card-folder
OUT=$(mktemp -d)
```

`CARD` is the user's card folder, the one the app uses. Ask for it if you don't know it. `OUT` holds your renders and JSON. Every command runs under `timeout 300` with `--audio null --json`. A firmware freeze can hang forever, and only a null device keeps sound off the speakers. `"$E" set --help` prints every verb's syntax.

## Rules

- **Only the verbs write to the card folder,** and they only add new files under `SYNTHS/AGENT/` and `KITS/AGENT/`. Read card files freely. Never create, edit, move or delete one yourself, and never write into a card image (`*.img`, `~/Library/Caches/deluge-engine/cards/`). The next Engine's boot refreshes the image.
- **Every write gets a new `--name`.** A name that exists, in any case, fails with `exists`. Number your versions: `Warm Pad`, `Warm Pad 2`, `Warm Pad 3`.
- **`render --out` goes into `$OUT`,** never into the card folder (the Engine refuses that too).
- **Report measures, never listening verdicts.** Say "the chord's bands above 2 kHz dropped 12 dB". Never claim two sounds are, or aren't, audibly different: the user listens.

## Steps

1. **Pick a start.** List the templates:

   ```sh
   timeout 300 "$E" templates --card "$CARD" --audio null --json > "$OUT/templates.json"
   ```

   Each has `kind` (`synth` or `kit`), `areas`, `ranges` (what a roll draws, in display values), `cables`, `caps`, `rms_db`, `release_s` (the targets for step 5) and `samples`. `files` counts the card's samples a pick can take, from folders under `SAMPLES/` whose names hold its `word`. At 0, the `wavetable` template can't roll, and the Kit leaves that drum out (`left_out` in the roll's JSON). You can also start from any preset on the card: skip to step 3.

2. **Roll** a Starting sound into `SYNTHS/AGENT/` (`KITS/AGENT/` for the `kit` template):

   ```sh
   timeout 300 "$E" roll --card "$CARD" --audio null --json --template pad --roll 7 --name "Warm Pad"
   timeout 300 "$E" roll --card "$CARD" --audio null --json --template kit --roll 1 --name "Agent Kit"
   ```

   The same `--roll N` always gives the same sound. Leave it out for a random one. The JSON has `path`, `draws`, the drawn `settings` and the four measures of step 5 under `metrics`. To redraw one area of a sound and keep the rest, use `--area A --from CARDPATH`. The area comes from the template's `areas`, and a Synth template can't take a Kit:

   ```sh
   timeout 300 "$E" roll --card "$CARD" --audio null --json --template pad --roll 3 --area filter --from "SYNTHS/AGENT/Warm Pad.XML" --name "Warm Pad Filter"
   ```

3. **Read** the sound. Name the Settings you want: a full `get` lists about 300 for a Synth and about 1000 for a Kit, so send it to a file.

   ```sh
   timeout 300 "$E" get --card "$CARD" --audio null --json --preset "SYNTHS/AGENT/Warm Pad.XML" defaultParams.lpfFrequency lpfMode osc1.type
   timeout 300 "$E" get --card "$CARD" --audio null --json --preset "SYNTHS/AGENT/Warm Pad.XML" > "$OUT/warm-pad.json"
   ```

4. **Edit** with `set` (see [Settings](#settings) and [Cables](#cables)). It reads any card preset and writes the result under the new name:

   ```sh
   timeout 300 "$E" set --card "$CARD" --audio null --json --preset "SYNTHS/AGENT/Warm Pad.XML" --name "Warm Pad 2" defaultParams.lpfFrequency=18 lpfMode="SVF Bandpass" "lfo1->cable.pitch=1.25" defaultParams.lpfResonance=raw:0 --cable lfo2:defaultParams.lpfFrequency=8.5
   ```

   The reply's `changes` give each Setting's old and new `{raw, display}`, and `cables` gives the cables that changed. `save-as` copies a preset unchanged into the matching `AGENT/` folder:

   ```sh
   timeout 300 "$E" save-as --card "$CARD" --audio null --json --preset "SYNTHS/GENERATIVE/GEN Sine Sub.XML" --name "Sine Sub Copy"
   ```

5. **Render and judge** the old and new files (see [Judging a render](#judging-a-render)):

   ```sh
   timeout 300 "$E" render --card "$CARD" --audio null --json --preset "SYNTHS/AGENT/Warm Pad.XML" --metrics > "$OUT/warm-pad.metrics.json"
   timeout 300 "$E" render --card "$CARD" --audio null --json --preset "SYNTHS/AGENT/Warm Pad 2.XML" --metrics --out "$OUT/warm-pad-2.wav" > "$OUT/warm-pad-2.metrics.json"
   ```

   Repeat steps 3 to 5 until the measures move the way the user asked and every file you hand over passes the four checks.

6. **Hand over.** For each file: its card path, what you changed (from `set`'s `changes`), and the measures before and after. The app lists the files under `SYNTHS/AGENT/` and `KITS/AGENT/`, so the user can audition them. Mention files that failed a check, and what failed.

## Settings

A Setting's name is its path in the preset file (`osc1.type`, `defaultParams.lpfFrequency`, `lpfMode`). `catalogue/sound-menu.json` lists them:

- `settings`: a Synth's, and each Kit drum's under `soundSources.<i>.`, where `<i>` is the drum's `index` in `get`'s `drums`;
- `kit_fx_settings`: a Kit's own (its FX), with other names than a Synth's (`defaultParams.lpf.frequency`, not `defaultParams.lpfFrequency`);
- `kit_row_settings`: a drum row's (its name, its sidechain send), also under `soundSources.<i>.`.

Find one by its place on the Deluge's menu. The search leaves out the values a preset doesn't save (`not_in_preset`, such as the Song's reverb) and the read-only ones:

```sh
python3 - reverb <<'EOF'
import json, sys
cat = json.load(open("catalogue/sound-menu.json"))
for group in ("settings", "kit_fx_settings", "kit_row_settings"):
    for s in cat[group]:
        if s["not_in_preset"] or s["read_only"]:
            continue
        if sys.argv[1].lower() in " > ".join(s["menu_path"]).lower():
            print(group, s["name"], "|", " > ".join(s["menu_path"]), "|", s["display"],
                  [o["label"] for o in s.get("options") or []] or s.get("display_range"))
EOF
```

What a Setting's catalogue entry tells you:

- `display_range` (a number's range as the Deluge shows it, hundredths for kind `cable`) and `options` (a choice's `value` and `label`);
- `shown` (when the menu shows it) and `hidden_reason`;
- `roll_area` (the area a roll draws it in) and `cuts_voices` (changing it cuts the notes that are playing);
- `note` (the firmware's own quirks);
- `not_in_preset`: the preset doesn't save it, so `set` refuses it.

Values in `set` are the text `get` shows:

- **A number as the Deluge shows it:** `defaultParams.lpfFrequency=18`, `defaultParams.pan=-10`. Outside the menu's range it's refused, not clamped.
- **A choice** by its label or stored value, in any case: `lpfMode="SVF Bandpass"`, `osc1.type=square`. `get` lists the `choices` the menu offers now.
- **`raw:N`** stores N as given. Raw numbers are signed 32-bit and centred on 0, so `defaultParams.lpfResonance=raw:0` shows as 25, not 0.
- **Quote any name with `->`** (`"lfo1->cable.pitch=1.25"`), or the shell reads `>` as a redirect.

`set` writes nothing unless every item applies. The error names every refused item. A value that shows as the current one keeps the stored value, so feeding `get`'s own text back changes nothing. Naming a Setting twice is a usage error.

**A hidden Setting** (`get`'s `hidden` holds the reason) is refused at any value but its current one. Set what shows it in the same call. For example, the arpeggiator's Settings hide while it's off:

```sh
timeout 300 "$E" set --card "$CARD" --audio null --json --preset "SYNTHS/AGENT/Warm Pad.XML" --name "Warm Pad Arp" arpeggiator.arpMode=On defaultParams.ratchetAmount=10
```

**A Kit** takes drum Settings under their prefix, and its own under the `kit_fx_settings` names:

```sh
timeout 300 "$E" set --card "$CARD" --audio null --json --preset "KITS/AGENT/Agent Kit.XML" --name "Agent Kit 2" soundSources.1.defaultParams.pan=-10 defaultParams.lpf.frequency=35 --cable velocity:soundSources.1.defaultParams.lpfFrequency=12
```

## Cables

`--cable SOURCE:DEST=AMOUNT[:unipolar|:bipolar]` makes, changes or (with amount 0) deletes a patch cable. It's repeatable.

- `SOURCE` is one of the catalogue's `patch_sources` (`lfo1`, `envelope2`, `velocity`, `note`, `random`, `x`, `y`, `aftertouch`, `compressor` for the sidechain, …).
- `DEST` is one of `cable_destinations`. It's the Setting's own name, or `cable.*` where no single Setting fits: `cable.pitch` (the whole sound's pitch), `cable.oscAPitch`, `cable.oscBPitch`, `cable.modulator1Pitch`, `cable.modulator2Pitch`. A Kit drum's destination takes its prefix (`soundSources.1.defaultParams.lpfFrequency`). A Kit's own FX take no cables.
- `AMOUNT` runs from -50 to +50, with up to two decimals, or `raw:N`. Without a polarity, the cable keeps its own.
- **`x` and `y` have no polarity:** the firmware keeps them bipolar whatever you pass. Read the reply's `cables` to see what was stored.
- **A depth cable** sets another cable's amount: `SOURCE:DEST:DEPTH_OF`, where `DEPTH_OF` is the source of the cable it controls. Here Y controls how far LFO 2 moves the filter, and the velocity cable on the filter is deleted:

  ```sh
  timeout 300 "$E" set --card "$CARD" --audio null --json --preset "SYNTHS/AGENT/Warm Pad 2.XML" --name "Warm Pad 3" --cable y:defaultParams.lpfFrequency:lfo2=10 --cable velocity:defaultParams.lpfFrequency=0
  ```

- **Two cables are also Settings,** of display kind `cable`: `lfo1->cable.pitch` (Vibrato) and `compressor->defaultParams.volume` (Sidechain's volume ducking). They take an amount like `--cable` does.
- **Volume cables:** `defaultParams.volume` from any source but `compressor` scales the voice (the usual `velocity` cable). From `compressor`, it's the ducking. A source the firmware won't patch to a destination is refused; `cable_rules` in the catalogue lists those pairs. A file may still hold such a cable: you can delete it, but not change it.

## Judging a render

`render --metrics` plays a fixed script. For a Synth, that's three held steps: C3 for 1 s, C5 for 1 s, then a C4–E4–G4 chord for 2 s. For a Kit, it's one hit per drum, in `drums` order. Then 1.5 s of tail. Its `metrics` hold the four checks a roll must pass. Hold your edits to them too, unless the user asks for something else (a quieter sound, a long tail):

| measure | passes when |
|---|---|
| `peak_dbfs` | ≤ -1 (no clipping) |
| `rms_dbfs` (over the held notes) | within ±3 dB of the template's `rms_db` (for a card preset, of where it started) |
| `min_note_rms_dbfs` (the quietest step) | > -40: every note sounds |
| `tail_rms_dbfs` (the last 100 ms) | < -60: the sound ends. render's tail is fixed at 1.5 s, but a roll checks over the template's `release_s` + 1 s. The rolled Warm Pad reads -78 in its roll and -48 here. For a release longer than 0.5 s, judge with each note's `release_s` |

Each entry in `notes` (one per step) adds:

- `level_dbfs` and `peak_dbfs`: the step's loudness. Compare steps to see one register drop out.
- `attack_s`: the time to come within 3 dB of the held part's loudest.
- `release_s`: the time to fall 20 dB after the note-off. It's null when the note had already decayed, or never fell that far.
- `bands`: 30 third-octave bands, `{hz, db}`, of the held part. Brightness is the energy above about 2 kHz against the bands around the fundamental. `db` is null where the hold is too short for the band.
- `envelope_dbfs`: the RMS of each 10 ms window from the note-on, which shows the shape of decay, swell or tremolo.

Compare two renders measure by measure, and describe the difference in those terms ("the C5 step is 14 dB quieter", "release 1.1 s → 0.4 s"). A failed check points at the cause. On the CC0 card, the bandpass edit of step 4 left C5 at -46 dBFS and the tail at -40. Lower the resonance, or move the filter, and render again.

## Exit status

| exit | means |
|---|---|
| 0 | done: one JSON object with `"ok": true` |
| 1 | failed (a refused edit, `exists`, a roll whose 20 draws all failed a check, the Engine failed): `"ok": false` and `"error"` (a roll also gives `failures`, per check) |
| 2 | a usage error: fix the command line |
| 70 | a firmware freeze: its JSON comes first. Try other values. If it repeats, tell the user what froze. |

stderr carries the firmware's own prints. Read it only when a run fails.
