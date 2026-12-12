# Implementation notes

Traps an agent needs before working on deluge-engine: what goes wrong, why, and what to do, with the file or function
it concerns. They are split by topic under [implementation-notes/](implementation-notes/): read the files for the area
you are about to touch. The spikes' traps are in [spike-findings.md](spike-findings.md) (host build),
[perform-findings.md](perform-findings.md), [setup-findings.md](setup-findings.md) and
[edit-findings.md](edit-findings.md).

**Adding a trap:** add only a gotcha the code doesn't show, something an agent working there would likely get wrong or
lose time on: non-obvious firmware behaviour, a host/ARM difference, a timing or threading trap, a flake's real cause,
a constraint whose reason isn't visible at the call site. State the trap, its cause and what to do in one to three
sentences, naming the file or function, with the ticket in brackets at the end, e.g. "(E22)". Leave out what the code
does, history and restatements of the spec or AGENTS.md. Put it under the matching topic in the file below that covers
the code; don't start a section per ticket. A trap that fits no topic gets a new topic file, with a line for it in
the index below. If a later change makes a note wrong, fix or remove it in the same PR.

**Finding a ticket's notes:** each note ends with the tickets it came from, so code comments that cite this file by
ticket ("docs/implementation-notes.md, E26") are found by searching the folder for `E26`. The tickets each file holds
are listed after it.

## Topics

- [Build and toolchain](implementation-notes/build.md): the compiler, the firmware compiled on the host (prefix
  header, `operators.cpp`, global destructors, `printf` macros), UBSan exemptions, protobuf under ASan, target
  boundaries, building against the firmware's `generative` tip. E1, E2, E4, E10, E17, E20, E25, E36, E40, E47, T1, #123.
- [The platform layer and 64-bit](implementation-notes/platform.md): startup and timers, the host GMA arena
  (deterministic addresses, double frees, ASan), the LP64 audit. E2, E22, E32, E33.
- [The card, the image and storage](implementation-notes/storage.md): `pack/` licences, the card image, FatFS and the
  sector device, the write overlay, spawning child processes. E1, E3, E12, E15, E33, E44, E45, E59, G5, G12, G15.
- [The firmware in the host](implementation-notes/firmware-in-host.md): boot and presets, Setup mode, Kits, the FX
  song, the DX7 kernel. E4, E5, E6, E11, E13, E20, E36, E37, E57, G12, spike #143.
- [Pieces, offline and live](implementation-notes/pieces.md): `render --piece`, test events, Perform's log, the
  worker's flags, genres and Palettes, the live Piece's entry and leave. E14, E15, E19, E27, E31, E34.
- [The real-time pump and audio output](implementation-notes/realtime-audio.md): the mixer, the null and CoreAudio
  backends, pacing, the engine thread, `play`'s stats, the Render player. E8, E12, E16, E21, E25.
- [MIDI input](implementation-notes/midi.md): CoreMIDI (the hub, UMP, sources), the pump's two MIDI queues and SysEx
  cuts, MIDI in Setup mode. E8, E9, E12, E24, E32, E33, E44, E61, T1, #123.
- [The protocol and serve](implementation-notes/protocol-serve.md): codegen and naming, render workers and the `list`
  helper, the live firmware in serve, Devices, shutdown. E10, E12, E15, E16, E24, E41, E44, E45, E47, E49, E61, G1, G7,
  G10.
- [Parity: the Reference driver and the preset tiers](implementation-notes/parity.md): delugemu References, the
  sample clock, the metrics, baselines and the gate, why presets fail, saved files, Song FX presets. E1, E5, E6, E7,
  E11, E13, E18, E20, E23, E35, E37, E46, E50, E57, T1.
- [Piece Parity](implementation-notes/piece-parity.md): Piece References, delugemu's lost dump frames, the checks, the
  pack Piece, Song FX Pieces. E17, E18, E26, E28, E29.
- [Sending to a Deluge](implementation-notes/send.md): the guard against a real Deluge, smSysex quirks, retries and
  late replies, the fake Deluge. E48, E61, T1.
- [The sound editor (Engine side)](implementation-notes/editor.md): params and cables, the Editor sound, the menu
  route, the settings catalogue, Starting sounds. E40, E42, E43, E44, E49, E50, E53, E54, E56, E59, G20, spike #143.
- [The GUI](implementation-notes/gui.md): conventions, fonts and goldens, layout and `FillOrScroll`, widget-test traps,
  the fake Backend, `AppModel`, Engine restarts, the editor GUI and undo, the app bundle and the integration test. G1,
  G2, G3, G4, G5, G6, G7, G8, G9, G10, G12, G14, G15, G20, G21, G22, G23, G24, G27, G28, G29, G30, G31, G32, G34, T1.
- [Tests and checks](implementation-notes/checks.md): `tools/check.py` (test folders, `alone`, `--changed`),
  real-time tests, MIDI test flakes, writing sound tests, finding a nondeterminism. E8, E11, E12, E16, E22, E24, E25,
  E27, E36, E61, G12, T1.
