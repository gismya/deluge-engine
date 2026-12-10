# Parity: the Reference driver and the preset tiers (`tools/parity`)

Part of the [implementation notes](../implementation-notes.md): delugemu References, the metrics, the stored
baselines and their gate, and what the preset, Kit, DX7 and Song FX tiers found. Piece Parity is in
[piece-parity.md](piece-parity.md). `parity/known-failures.json` and its siblings point here (by ticket: E7, E18, E23,
E37) for what was tried on each known failure.

## The Reference driver and delugemu

- **The Reference cache key** is the firmware commit, the master card image (path, size, mtime: hashing 4 GB each run
  costs more than it guards), the preset hash (the file and the samples it names) and the script hash (with
  `SCRIPT_VERSION`). A firmware checkout with changes to tracked files, or untracked files that aren't ignored, is
  refused like a dirty one: the cache key is the commit, and the firmware's CMake globs its sources. (E5)
- **`tools.parity` builds its own test-port ELF, keyed by firmware commit**, in
  `~/.cache/deluge-engine/references/<commit>/build` (about 2 minutes the first time). The submodule has no dbt
  toolchain of its own, and `./dbt` in a submodule looks for one next to the superproject's git dir, so the build sets
  `DBT_TOOLCHAIN_PATH` to `~/source/deluge-generative` and `DBT_NO_SYNC=1`. The ELF stays in the main cache whatever
  `--cache` says, or every scratch cache rebuilds it. (E5)
- **delugemu's `run.sh` runs in the delugemu checkout**, so every path the worker hands it (card clone, SSIF dump,
  logs) must be absolute. A relative one fails as `cannot open DELUGEMU_SSIF_DUMP`, and `gen_emu.stop_group()` then
  raises `PermissionError` from `killpg` on the dead group, which hides the real error: read the boot log in the job's
  scratch folder. (E5)
- **A timed-out worker must not leave delugemu running.** `gen_emu.launch_with_midi()` starts run.sh and qemu in a
  session of their own, so killing only the worker left qemu paused for ever. `procs.run_bounded()` starts the worker
  in its own process group, sends SIGTERM, then SIGKILL after a grace period, then kills every process whose command
  line holds the job's card clone (`job0/card.img`) and the group of each one that leads its group (not the job folder:
  a user's `tail -f job0/worker.log` names it too). The worker also has its own deadline (SIGALRM); SIGALRM and SIGTERM
  raise `JobAbort`, which no per-preset handler catches, so `emu.close()` runs. The Engine render and the firmware
  build use `run_bounded()` too. (E5)
- **delugemu instances across runs:** the driver holds a slot from `~/.cache/deluge-engine/parity-slots/` (4 slots,
  the firmware's `emu_slots.take()` flock pool) around each worker (`driver.run_held()`), so two parity runs never run
  more than 4, and a worker's deadlines start only once it holds one. The firmware's real-time pool
  (`~/.cache/deluge-generative/emu-slots/`, sized by `DELUGE_EMU_SLOTS`) is separate: icount runs don't take from it
  (spec §9.2). `driver.slot_message()` rewrites the firmware's "real-time emulator slot" wording. (E5)
- **The host side of the test-port link runs on the wall clock; the VM's clock is what counts.** Every wait on the wall
  clock made References vary from run to run (start samples up to 21 ms apart, levels by 4 dB). Script v9 removed
  them, and References now repeat to the byte (GEN Short Sharp Dry: 12 renders, 4 alone, 8 with 4 instances at once,
  one WAV): (E6, E7)
  - **Replies:** after each 10 ms link step the worker read the socket for 5 ms of wall clock, but QEMU hands a reply to
    its UDP socket about 8 ms after the step (up to 27 ms with 4 instances). `reference.exchange()` waits up to
    `REPLY_WALL_S` (0.5 s), returning as soon as the reply arrives.
  - **Requests:** `gen_emu.IcountLink.send()` sleeps 0.1 s and hopes QEMU has pushed the bytes into the UART; under
    load a request sometimes landed in the next step. A QMP round trip is no barrier. `reference.deliver()` reads the
    write position of delugemu's MIDI receive DMA ring (DMAC channel 13's CRDA, `0xE820055C`, over HMP `xp`) and
    returns once it moves (QEMU pushes a whole datagram at once). A Reference takes about 5 s of wall time, not 29 s.
  - **`deluge_probe.TestPort.state()` waits on the wall clock,** which never moves a VM stopped under icount. The
    worker sends the request and steps the VM (`reference.stepped_state()`), as `inject_stepped()` does for lines.
  - **Every exchange's link steps are counted** (`reference.Exchanges`). A Reference where one took more than
    `REPLY_STEPS` (1) is refused ("may not repeat") and rendered once more in a fresh boot.
  - **The play lines go in at a time set by the load itself.** The worker steps 20 ms at a time until it sees
    `preset_loaded`; the event's `ms=` is the load's length in firmware time, so `load()` runs on to `LOAD_MARGIN_MS`
    (200 ms) past the load's end on the 20 ms grid, however late the host read the event.
- **The sample clock (script v10, v1 seam S8 / ticket F8, `firmware/src/deluge/io/midi/test_port.cpp`).** The session
  holds the test port's sample clock (`script.SESSION_LINES`: `hold sample_clock`). The audio routine then takes
  `wait`, `midi` and `report sample` lines at the start of a render window, a wait lasts exactly `(ms * 441 + 5) / 10`
  samples (`script.wait_samples()`), and the `report sample` after the lead-in sends `sample_timer sample=N`, the
  sample the first note starts on. delugemu's stamp less the lead-in's samples is the Reference's start sample, exact.
  `render --script` prints the play lines' events (`play event: sample_timer sample=N`), so the Engine's stamp comes out
  too; `tier` records both (`results.json`: `stamps`). (This S8 is v1's, unrelated to v2's dropped slicer seam.) (E23)
- **Without the sample clock, a test-port `wait` ends a few ms late, differently on the two sides.** The queue starts a
  wait when it takes the line and takes the next line only when the scheduler next calls `takeHidEvent()`, so overruns
  add up (GEN Psy Bass: notes 2511/2512 ms apart in delugemu, 2509/2510 in the Engine, for 2500), and a short
  release's note-off then fails the release ratio. Any new script must hold the sample clock. (E7)
- **Refusals.** A Reference with a `sample_late` event, no stamp, or play lines still going in at the stamp (the
  state's sample timer after the last line, `queued_by`, must be before it) is refused and rendered once more. An
  Engine render with `sample_late` is refused. `noteIfLate()` checks only the first clocked line after a wait (F8
  review), hence `queued_by`. (E23)
- **Play lines go in four to an exchange** (`reference.PLAY_BATCH`). One a step, a Kit's 35 lines took ~460 ms of the
  500 ms lead-in; eight took two link steps, which the exchange counter refuses. With four, a Kit's lines are in ~120
  ms after the first. (E23)
- **CPU direness.** The worker asks for the test-port state every 50 ms of virtual time from the first request (a slow
  reply doesn't push the next back), and between play-line injects whenever 50 ms have passed; the start sample's own
  request counts (`StateSampler`). It keeps the highest `cpu_direness`; a Reference above 0 is saved as failed and
  never becomes a cache hit. The firmware takes 1 off `cpuDireness` only 125 ms of audio after it last changed
  (`audio_engine.cpp`, `kSampleRate >> 3`), so the worker also records the longest span from one request to the next
  reply (`direness_gap_ms`) and refuses a Reference over 125 ms. (E5, E6)
- **A Reference must start from what the Engine starts from: silence and a fresh boot.** In one boot the last preset's
  tail ran into the next capture's lead-in, and some state outlives a preset (GEN Melodica rendered third in a boot was
  7.4 dB off in envelope; alone, 0.12 dB). Each Reference gets a boot of its own (`reference.PRESETS_PER_BOOT = 1`),
  and the worker runs until 100 ms of output is silent before the load (`reference.settle()`). Before you suspect the
  Engine's reverb on a pack synth with a reverb send, check its Reference was rendered alone in its boot. (E6)
- **delugemu's render window is measured.** `TestPort::renderTiming` sits in RAM at its ELF symbol's address
  (`arm-none-eabi-nm`); its `samples` and render-time histogram are read over QMP before and after the capture: a mean
  of about 10 samples (GEN Sine Sub: 406,598 samples in 40,580 renders). `results.json` keeps both sides
  (`render_windows`). (E7)

## The Engine side of a Parity render

- **The two host window sizes come from `--ticks-per-read`.** The virtual clock moves by that many ticks per timer
  read, so more of it passes between audio routine calls and the firmware renders bigger windows. On GEN Sine Sub, 33
  (the default) gives a mean of 8.5 samples and 330 gives 59. At 1000 the virtual clock outruns the audio routine: the
  DMA overruns and the capture holds frames no window rendered, which looks like a huge window-size difference. At
  3300 a load no longer finishes in 30 s. The tier refuses any Engine render that reports an overrun. `render
  --script` prints `render windows: N renders, mean M samples` (from `TestPort::renderTiming`). (E6)
- **Matching delugemu's mean window doesn't help.** `--ticks-per-read 42` gives 8.8 (9.2 at E23's pin), 48 to 80 give
  9.4 to 9.6, 100 gives 10.4, 120 gives 11.5. At 100, on the timing-chaotic group 14 of 25 got better, 11 worse, none
  passed. (E7, E23)
- **The Engine starts at the Reference's start sample, within a render window.** `--start-sample` renders and drops
  until the Engine's timer reaches it (see [firmware-in-host.md](firmware-in-host.md) on LFO phase), but a window can
  carry it 0 to 15 samples past (median 3). Making it exact would need dozens of clocked `wait`s; not done, since a few
  samples move a free LFO by nothing measurable. (E6, E23)
- **`tools.parity render` and `check` share one rule for a usable Engine render** (`driver.engine_problem()`): start
  at the Reference's start sample; refuse DMA overruns, a line late on the sample clock, or a "report sample" stamp
  missing or more than one render window (`driver.STAMP_GAP_MAX`, `stamp_problem()`) from the Reference's. (E35)

## The metrics (`tools/parity/metrics.py`, `dsp.py`)

- **No numpy.** The metrics are pure Python, as the firmware's `wav_levels.py` is: an iterative radix-2 FFT (`dsp.fft`)
  and prefix sums of power, so any window's energy, plain or under a Hann, costs O(1) (`dsp.prefix_rotated`,
  `dsp.hann_energy`). One render analyses in about 0.5 s. `dsp.fft` loops each stage by block or by position,
  whichever is fewer, and `stereo_fft_powers` builds its lists in one pass: any change there must stay bit-identical
  (the same `w * v`, `p + q`, `p - q` on the same values), or stored References move. (E6, T1)
- **A plain 10 ms RMS follows a low note's phase** (±0.5 dB on a steady C2 sine). Each 10 ms envelope value is the RMS
  under a 20 ms Hann centred on its window, clipped to the note's segment. Beating in a chord and near-coincident
  partials are real and still move with phase. (E6)
- **Onsets: match the Reference's attack, don't threshold each render.** Each note is moved, within ±20 ms of where the
  script puts it, to where its attack envelope (10 ms Hann, every 0.5 ms, −20 to +100 ms) best matches the
  Reference's; a shorter or square window locks onto a low note's waveform. Stored References keep their attack
  envelopes, so the tier aligns without the Reference's audio. (E6)
- **A note's segment ends at the next note's onset on its own render** (`metrics.segment_ends()`), or a matched onset a
  few ms late takes the next note's attack into the last window (it read 100 dB on GEN Psy Bass). (E23)
- **Pitch is judged on a chosen partial, by the same rule on both sides.** The strongest spectral peak is the wrong
  partial for FM and unison sounds (a cluster a few cents apart), so the Reference's pitch partial is its lowest peak
  within 10 dB of its strongest (`metrics.pitch_partial`), and both sides pick theirs by that rule (`metrics._f0`; the
  old rule is the fallback when the other side's pick is more than 50 cents away). A noisy drum with near-equal peaks
  can still pick different ones; a fix must not loosen the tolerance (spec §9.5). (E6, E23, E13)
- **Autocorrelation f0 (in the Setup tests) needs each lag's sum divided by its overlap,** or the peak is pulled short
  (2.4 cents on a pure sine). (E11)

## Verdicts, baselines and the gate

- **Self-variation never turns a fail into a listen.** A metric over its tolerance fails the preset however much it
  varies by itself; the self-variation adds "listen too" (spec §9.5). Under tolerance, self-variation above half of it
  makes the preset "listen". A preset whose calibration Reference is missing never passes (`metrics.judge()`, as
  `piece.judge()`; the reason goes last); nor does one whose second window size didn't render. (E6, E35)
- **The calibration twin is its own Reference.** Its lead-in is 537 ms rather than 500 (`script.build(...,
  calibration=True)`), so it has its own cache entry, and the aligner finds its onsets 37 ms later. The twin is one more
  draw and can under-read chaotic presets. (E6, E7)
- **The gate is per metric, against `parity/known-failures.json`** (and its DX7 and Song FX siblings; `tier.KNOWN_SETS`
  names each set, `known_beside()` and `known_about()` read it). `tier.gate()` fails a preset when its verdict is worse
  than stored, when a metric is over tolerance and the list doesn't name it, or when a named one is larger (rounded to
  4 significant digits, `tier.SIGNIFICANT`). ASan (-O1) and release (-O2) renders differ by at most about 2e-6 of full
  scale and give identical metrics, so one baseline serves both. The smoke tier runs in the asan and release suites
  (`tests/smoke/test_parity_smoke.py`). (E6, E35)
- **`store` can't make a baseline worse by itself.** It refuses, writing nothing, when any preset would be stored with
  a worse verdict, a metric newly over tolerance, a listed one larger, or would be dropped while still on `pack/`;
  `--accept-worse PRESET` (repeatable) accepts one. "Not stored before" counts as worse. It writes the pack report only
  after a successful store. The JSON is one key per line so a diff shows what changed. (E6, E18)
- **A stored Reference is one draw.** Re-rendering it (a new script version, firmware commit or preset) moves the
  stored numbers, and `store` then needs `--accept-worse` for each preset that got worse. The checks are unaffected:
  they compare the deterministic Engine with the fixed stored numbers. (E6, E7)
- **Stored References are numbers only** (`parity/references/pack/*.json`: features, self-variation, preset and script
  hashes, firmware commit). A changed preset or script makes one stale, reported as "not run" until `python3 -m
  tools.parity store` runs again. A different firmware commit is noted but isn't a failure. (E6)
- **The factory guard.** `tier.guard_repo_paths` refuses to write a report or a stored Reference inside the repo for
  any preset not on the firmware's `pack/`, and the listening pack refuses any folder inside the repo. Factory reports
  go to `~/.cache/deluge-engine/parity/<name>/`. (E6)
- **Pack synths that name factory samples are "not judged here"** (GEN Impact Boom, GEN Impact Boom Acid, GEN Impact
  KickCrash Dub, GEN Dub Impact Crack name `SAMPLES/DRUMS/...` files pack/ lacks): `tier.missing_samples`; no Reference
  is rendered and nothing stored. (E6)
- **One splice for `parity/report.md`'s sections,** `tier.update_section()`. `songfx.update_repo_report()` writes the
  "not judged here" lines when `excluded` is left out (`songfx.pack_excluded()`); only an explicit `excluded=()` drops
  them. (E35)

## Why presets fail (what was tried)

- **Chords with free-running oscillator phases fail on envelope.** Unless a preset sets phase retrigger, each new voice
  takes its phases from the firmware's global RNG (`Voice::randomizeOscPhases()`, `CONG`), which the output stage also
  draws from twice per sample for dithering (`audio_engine.cpp`). The phases at a note-on depend on how many samples
  were rendered before it, and the two sides never agree to the sample. GEN Sine Sub and GEN Ambient Bass 3: single
  notes match to 0.02 dB, the chord is 2 dB off; the Engine against itself at its two window sizes, 2.8 to 6.6 dB. A
  question about the method (spec §9.5), not an Engine bug; the presets stay failed. (E7)
- **The output dither differs per channel.** A mono preset's L and R aren't sample-equal (±256 in the low bits).
  Compare levels, not samples. (E1)
- **Factory failures mostly sit inside delugemu's own self-variation.** `tools/parity/groups.py` (`python3 -m
  tools.parity.groups RESULTS.json`) sorts failures into within self-variation, note-edge timing, timing-chaotic and
  unexplained. Factory synths at v10: 23 pass, 130 fail, 18 listen; groups 86 / 4 / 25 / 15 (at v9: 79 / 18 / 39 / 7).
  The 4 note-edge ones are release ratios on a chord note or an LFO-wobbled note. The unexplained group is mostly
  start-sample chaos the one twin under-reads: rendering the Engine at its start sample + 441, 1633 and 4410 moves its
  metrics by as much as they are off, and 6 of the 15 have a draw within tolerance. That is the user's open question 1
  (spec §9.5); they stay failed. Local reports: `~/.cache/deluge-engine/parity/full/` (v9's in `full-v9/`). (E7, E23)
- **The Kit tier** (43 factory kits, `~/.cache/deluge-engine/parity/kits/`): 16 pass, 16 fail, 10 listen, 1 not
  judged. Failures: 9 within self-variation (5 of them f0 on drum spectra where delugemu's own twin reads the same), 2
  note-edge, 5 timing-chaotic, none unexplained. Both note-edge Kits move more between the Engine's two window sizes
  than from the Reference. The Engine's stamp a few samples off the Reference's points at `noteIfLate()`'s hole as a
  likely, unproven cause. None is fixable in the Engine alone. (E13, E23)
- **DX7 presets** have their own list (`parity/dx7-known-failures.json`); random operator phases with key sync off are
  the known cause (see [firmware-in-host.md](firmware-in-host.md)). (E20)
- **Two presets left `known-failures.json` in E7 only because the v9 store re-drew their References** (GEN Ambient Bass
  4, GEN Psy Bass); nothing in the Engine changed for them. At v10 GEN Psy Bass fails again and is listed. (E7)
- **Why each pack preset was stored worse at v10 (`store --accept-worse`).** Script v10 re-drew every Reference and the
  Engine's sound code didn't change, so each preset's worse values are a new draw. Per preset, the stored Engine values
  that rose (v9 → v10), with the v10 self-variation (twin) and the Engine's window spread (its two window sizes against
  each other). "Within" means the *increase* fits inside it, not always the value: (E23)
  - GEN Fall: f0 4.19 → 20.16 cents (self 0.31, window 12.6), level 0.012 → 0.183 dB (self 0.18). Not within either:
    a start-sample draw. The Engine alone reads 20.16 cents at the stored start sample and 11.6, 0.66, 0.27 and 11.1
    cents at start + 441, 1633, 4410 and 7777 samples.
  - GEN Impact Wash: f0 0.080 → 0.215 cents (self 0.35), 1/3 oct 5.86 → 5.98 dB (self 4.29): within self-variation.
  - GEN Impact: release 0.322 → 0.373 (self 0.001, window 0.039): not within either; a known failure since v8. f0 6.2
    cents → inf (self 20.9, inf on the window: no stable partial on either side), 1/3 oct 2.97 → 3.21 dB (self 3.33),
    level and balance by thousandths: within self-variation.
  - GEN Riser: envelope 12.1 → 15.9 dB (self 13.8, window 16.2: the increase fits, the value is over tolerance on its
    own), release 0.056 → 0.107 (self 0.16), 1/3 oct 2.90 → 4.79 dB (self 4.96).
  - GEN Ambient Bass 2: envelope 1.33 → 1.99 dB (self 0.44, window 4.13): within the window spread. 1/3 oct 0.011 →
    0.020 dB.
  - GEN Dark FM Pad High: f0 2.31 → 7.14 cents (self 4.83: the increase fits), 1/3 oct 0.97 → 1.29 dB (self 0.92).
  - GEN Echo Chord Dry: envelope 4.51 → 5.73 dB (self 3.26), 1/3 oct 1.49 → 3.05 dB (self 1.56), release 0.016 → 0.028
    (self 0.016).
  - GEN FM Lead Soft: release 0.015 → 0.027 (self 0.020): within self-variation, and under tolerance.
  - GEN Psy Bass: 1/3 oct 0.81 → 1.60 dB (self 1.89, window 8.0).
  - GEN Short Sharp Dry: envelope 27.6 → 30.2 dB (self 8.6, window 5.1): the increase fits, the value is far over
    tolerance on its own (a known failure since E6).

## Song FX Parity, presets (`tools/parity/songfx.py`, `python3 -m tools.parity songfx`)

- **The song FX tier is the preset tier with a longer last wait.** `scripts.build(..., tail_ms=4000)` changes only the
  wait after the last note-off (1.5 s to 4 s), so the last note's level, envelope and release take in the reverb and
  delay tail. Make the twin with `driver.twin(preset)`, not `make_preset(..., calibration=True)`, or its script (and
  cache key) is the plain one. (E18)
- **Which presets.** pack/: every synth with `reverbAmount` or `delayFeedback` at least 14 on the Deluge's 0-50 scale
  (`songfx.send_levels()`: the stored int32 + 2^31, over 2^32, times 50; 0x80000000 is no send). Factory (local): the 3
  largest reverb sends among `SYNTHS/*.XML`, then the 3 largest delay sends of the rest, picked at run time, so no
  factory name is committed. (E18)
- **The tail agrees within the Reference's own spread** on all 13 judged presets (9 within 0.3 dB; the other 4 differ
  by about as much as their own twin does). Nothing pointed at the Engine; the song FX are firmware code. E18 accepted
  GEN Impact Wash, GEN Siren and GEN Ambient Drone 1 at its first store. (E18)
- **Under an FX song, delugemu's `load song` needs an empty clip to take `load synth`.** `TestPort::loadPreset()`
  replaces `getCurrentInstrumentClip()`'s instrument (`why=clip` without one), and `Song::readFromFile` leaves
  `currentClip` null when `<sessionClips>` is empty. The fixture song carries one empty `<instrumentClip>`
  (`beingEdited="1"`, `<noteRows />`, a `<sound presetName="NOT PLAYED">`). No seam was needed. (E37)
- **Switching reverb models starts the new tank's LFOs at `setModel()`, not boot.** The fixture switches to the Digital
  model (a Dattorro tank with 0.5 and 0.3 Hz LFOs), and `renderReverb()` runs on silence for 12 s after boot, so
  applying `--fx-song` at boot put the Engine's tank ~5.5 s out of phase with delugemu's (stereo swings of ±5 dB). The
  Reference records `fx_song_sample` (when `load song` finished), and `render --script --fx-song PATH --fx-song-sample
  N` advances to N before `setFxSong()`. (E37)
- **The master compressor's feedback depends on the render window size.** `RMSFeedbackCompressor::calcRMS()`
  (`dsp/compressor/rms_feedback.cpp:155-161`) weights the new window by `2 * buffer.size()` and updates gain once per
  window, so under the fixture the Engine at `--ticks-per-read 330` differs from 33 by 2-4 dB. Reported under "Render
  window", not a failure (spec §9.1). (E37)
- **The Engine stages the fixture song onto a copy of `pack/` per run** (`driver.stage_card()`, once per `(card,
  song)`), while `Preset.card_root` stays `firmware/pack` for the guards; `Preset.files` includes the song, so the
  cache key hashes its bytes. (E37)
- **The FX-song set** (7 judged, 2 excluded for missing samples): 1 pass, 2 listen, 4 fail, all listed in
  `parity/songfx-fx-known-failures.json`. Three fail only on metrics that self-vary above half tolerance; GEN Ambient
  Drone 3 fails on one tail band at ~101 Hz brushing past the −40 dB floor. No tolerance was loosened. The blind pairs
  are in `~/.cache/deluge-engine/listening/songfx-fx/`. (E37)
