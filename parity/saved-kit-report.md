# The edited Kit against its saved file

Engine against Engine (spec-v2 §12): the live-edited Editor sound (open, the edit session below, save) against the saved file reloaded, under the v1 §9.1 script, compared with the v1 §9.1 metrics at their v1 tolerances (never loosened), never sample by sample. Self-variation: the worst of 3 more loads of the saved file at different moments (padded with 4000, 40000 and 160000 newlines) against the first. Per metric: within tolerance, pass; over it but within the self-variation, listen; above the self-variation, the listening list. Not a gate: the byte-identical re-save is. Nothing here says two sounds are or aren't audibly different: the listening pack is for the user.

The edit session (`edit` lines, after the open): `soundSources.0.defaultParams.lpfFrequency=0x30000000 soundSources.0.defaultParams.lpfResonance=0x20000000`; `soundSources.0.defaultParams.envelope1.decay=0x10000000 cable:velocity:soundSources.0.defaultParams.lpfFrequency=0x20000000`; `soundSources.0.name="EDITED" defaultParams.lpf.frequency=0x50000000 defaultParams.pan=0x10000000`.

3 pass, 0 listen, 1 listening list, 0 not run.

| Preset | Verdict | level (dB) edited (self-var.) | envelope (dB) edited (self-var.) | f0 (cents) edited (self-var.) | 1/3 oct (dB) edited (self-var.) | balance (dB) edited (self-var.) | release (ratio) edited (self-var.) |
|---|---|---|---|---|---|---|---|
| KITS/E52 CC0 KIT.XML | pass | 0.011 (0.011) | 0.25 (0.12) | 0.00292 (0.00374) | 0.561 (0.525) | 0.016 (0.02) | 0.000735 (0.00191) |
| KITS/CC0/CC0 EVERY DRUM.XML | pass | 0.083 (0.009) | 0.198 (0.063) | 0.152 (0.273) | 0.099 (0.124) | 0.001 (0.001) | 0.000288 (0.00129) |
| KITS/CC0/CC0 MIXED KINDS.XML | pass | 0.024 (0.013) | 0.296 (0.121) | 0.0826 (0.171) | 0.174 (0.462) | 0.024 (0.01) | 0.00118 (0.0011) |
| KITS/CC0/CC0 SHAPED.XML | listening list | 1.13 (0.92) **list** | 3.03 (5.57) listen | 1.9 (29.2) | 3.01 (7.94) listen | 0.025 (0.082) | 0.000764 (0.00127) |
