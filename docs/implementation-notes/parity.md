# Parity: the Reference driver and the preset tiers (`tools/parity`)

Part of the [implementation notes](../implementation-notes.md): delugemu References, the metrics, the stored
baselines and their gate, and what the preset, Kit, DX7 and Song FX tiers found. Piece Parity is in
[piece-parity.md](piece-parity.md). `parity/known-failures.json` and its siblings point here (by ticket: E7, E18, E20,
E23, E37) for what was tried on each known failure.

## The Reference driver and delugemu

- **The Reference cache key is the firmware commit,** so a firmware checkout with changes to tracked files, or
  non-ignored untracked files (the firmware's CMake globs its sources), is refused like a dirty one. The master card
  image is keyed by path, size and mtime, not a hash. (E5)
- **The parity build sets `DBT_TOOLCHAIN_PATH` and `DBT_NO_SYNC=1`:** `./dbt` in a submodule looks for a toolchain
  next to the superproject's git dir, and the submodule has none. (E5)
- **delugemu's `run.sh` runs in the delugemu checkout,** so every path handed to it must be absolute. A relative one
  fails as `cannot open DELUGEMU_SSIF_DUMP`, then `gen_emu.stop_group()`'s `PermissionError` hides it: read the boot log
  in the job's scratch folder. (E5)
- **Killing a timed-out worker leaves qemu paused for ever,** because `gen_emu.launch_with_midi()` starts it in its own
  session. `procs.run_bounded()` also kills every process naming the job's card clone; use it for anything that runs
  delugemu. (E5)
- **Every host-side wait must be on the VM's clock, never the wall clock** (wall-clock waits made References vary by
  21 ms and 4 dB). QEMU hands a reply to UDP up to ~27 ms after the step; a request is delivered only once delugemu's
  MIDI DMA write position moves (a QMP round trip is no barrier); and `deluge_probe.TestPort.state()` never returns
  under icount (step the VM, `reference.stepped_state()`). An exchange that took more than one link step is refused.
  (E6, E7)
- **Any new script must hold the test port's sample clock** (`hold sample_clock`). Without it a `wait` ends a few ms
  late, differently on the two sides, and a short release's note-off fails the release ratio. (E7, E23)
- **`noteIfLate()` checks only the first clocked line after a wait,** hence the `queued_by` check that refuses a
  Reference whose play lines were still going in at the stamp. (E23)
- **Play lines go in four to an exchange** (`reference.PLAY_BATCH`): one a step was too slow for a Kit's lead-in, and
  eight took two link steps. (E23)
- **The firmware takes 1 off `cpuDireness` only 125 ms after it last changed,** so a direness poll with a gap over
  125 ms can miss a rise: such a Reference is refused (`direness_gap_ms`). A Reference above 0 is saved as failed. (E5,
  E6)
- **A Reference must start from silence and a fresh boot:** one preset per boot. Some state outlives a preset (GEN
  Melodica rendered third in a boot was 7.4 dB off). Before suspecting the Engine's reverb on a pack synth, check its
  Reference was rendered alone in its boot. (E6)

## The Engine side of a Parity render

- **`--ticks-per-read` sets the Engine's render window size,** but 1000 makes the virtual clock outrun the audio
  routine: DMA overruns whose frames look like a huge window difference. The tier refuses any render with an overrun.
  (E6)
- **Matching delugemu's mean window size (`--ticks-per-read` 42 to 120) doesn't help:** on the timing-chaotic group as
  many got worse as better, and none passed. (E7, E23)
- **`--start-sample` can land 0 to 15 samples past the Reference's start,** within a render window; not made exact,
  since a few samples move a free LFO by nothing measurable. (E6, E23)

## The metrics (`tools/parity/metrics.py`, `dsp.py`)

- **`dsp.fft` and `stereo_fft_powers` must stay bit-identical** (the same operations on the same values) through any
  refactor, or stored References move. (E6, T1)
- **A plain 10 ms RMS follows a low note's phase** (±0.5 dB on a C2 sine): envelopes use a 20 ms Hann per window. (E6)
- **Align onsets by matching the Reference's attack envelope, not by a threshold;** a shorter or square window locks
  onto a low note's waveform. (E6)
- **A note's segment ends at the next note's onset on its own render,** or a late-matched onset takes the next attack
  into the last window. (E23)
- **The strongest spectral peak is the wrong pitch partial for FM and unison sounds:** both sides pick the lowest peak
  within 10 dB of the strongest (`metrics.pitch_partial`). A noisy drum can still pick different ones; a fix must not
  loosen the tolerance (spec §9.5). (E6, E23, E13)
- **Autocorrelation f0 needs each lag's sum divided by its overlap,** or the peak is pulled short (2.4 cents). (E11)

## Verdicts, baselines and the gate

- **Self-variation never turns a fail into a listen** (spec §9.5). A preset whose calibration Reference is missing, or
  whose second window size didn't render, never passes. (E6, E35)
- **The calibration twin's lead-in is 537 ms, not 500,** so it has its own cache entry and the aligner finds its onsets
  37 ms later. Make Song FX twins with `driver.twin(preset)`, or the twin gets the plain script and cache key. (E6, E7, E18)
- **One baseline serves ASan and release:** their renders differ by ~2e-6 of full scale and give identical metrics.
  (E6, E35)
- **`store` refuses to make a baseline worse** unless named with `--accept-worse PRESET`; "not stored before" counts as
  worse. A stored Reference is one draw, so a re-render (new script, commit or preset) can need `--accept-worse` with
  no Engine change. (E6, E7, E18)
- **The factory guard:** `tier.guard_repo_paths` refuses to write a report or stored Reference inside the repo for any
  preset not on the firmware's `pack/`. (E6)

## Why presets fail (what was tried)

- **Chords with free-running oscillator phases fail on envelope.** New voices take phases from the global RNG, which
  dithering also draws from per sample, so the two sides never agree; single notes match to 0.02 dB, chords are off by
  2 dB. A question about the method (spec §9.5), not an Engine bug; the presets stay failed. (E7)
- **The output dither differs per channel:** compare levels, not samples. (E1)
- **Most factory failures sit inside delugemu's own self-variation or are start-sample chaos** the single twin
  under-reads (`python3 -m tools.parity.groups RESULTS.json` sorts them). Rendering the Engine a few hundred samples
  later moves its metrics by as much as they are off. That is the user's open question 1 (spec §9.5); they stay
  failed. (E7, E23)
- **The Kit tier's failures aren't fixable in the Engine alone:** within self-variation or timing-chaotic, and the two
  note-edge Kits move more between the Engine's two window sizes than from the Reference. (E13, E23)
- **DX7 presets with key sync off fail** on random operator phases (see [firmware-in-host.md](firmware-in-host.md)).
  (E20)
- **Presets stored worse at v10 were a new draw:** script v10 re-drew every Reference and the Engine's sound code
  didn't change (GEN Fall's f0 moved 0.3 to 20 cents with the start sample alone). GEN Impact's release rise is not explained by
  the draw: it was outside self-variation and the window spread, a known failure since v8. (E23)

## Saved files (`tools/parity/saved.py`, spec-v2 §12)

- **No Engine load keeps a file's arp `notePattern`: the save writes the clip's own random one,** so a re-save of the
  saved file writes another (two fresh processes running the same script do agree). The re-save gate masks that one
  value and fails on any other byte. The spike's byte-identical re-saves (#143) went through
  `load synth`, not the Editor. Remove the mask once the firmware's `cloneFrom` copies the pattern (#237). (E46)
- **An `edit open` line always ends the script's setup,** so a `wait` can't move when it loads, and `--start-sample`
  moves only the notes. Padding the file before `<sound` with newlines does move the load: about 1 sample per 95
  newlines. (E46)
- **The writer leaves `retrigPhase` out for a sample oscillator,** so the session's retrigPhase edit doesn't show in
  the saves of the four sample-playing FX synths. (E46)
- **A roll's free-running oscillators (`retrigPhase` -1, most templates' bases) never match delugemu,** whose phases
  differ on every load (E7): `roll-fixtures` saves the smoke tier's rolls with both oscillators at phase 0 (Keys and
  Bell already have it), which took six of seven from fail to pass or listen. FX/Noise still fails on its sample-and-hold
  LFO and noise; a fixed seed wouldn't help, since dither draws from the same global RNG. (E50)
- **An LFO 1 → pitch cable makes f0 depend on start timing, not on the sound:** LFO 1 is global and free-running, so its
  phase at each note moves with the host window size (Lead 1: 5.88 cents between the Engine's two window sizes while
  free-running) and with the Reference started 37 ms late (6.9 cents of self-variation). (E50)

## Song FX Parity, presets (`tools/parity/songfx.py`, `python3 -m tools.parity songfx`)

- **The tail agrees within the Reference's own spread** on all 13 judged presets; the song FX are firmware code. (E18)
- **Under an FX song, delugemu's `load song` needs an empty clip to take `load synth`:** `Song::readFromFile` leaves
  `currentClip` null when `<sessionClips>` is empty, and `TestPort::loadPreset()` needs one. (E37)
- **A new reverb model's LFOs start at `setModel()`, not boot,** so applying `--fx-song` at boot put the Engine's tank
  ~5.5 s out of phase (±5 dB stereo swings). Apply it at the Reference's `fx_song_sample` (`--fx-song-sample N`). (E37)
- **The master compressor depends on the render window size** (`RMSFeedbackCompressor::calcRMS()` updates once per
  window): 2-4 dB between the two sizes, reported under "Render window", not a failure (spec §9.1). (E37)
- **The FX-song set's failures are self-variation, not the Engine:** three fail only on metrics that self-vary above
  half the tolerance, and GEN Ambient Drone 3 on one tail band brushing the −40 dB floor. No tolerance was loosened.
  (E37)
