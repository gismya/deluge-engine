# The edited sound against its saved file

Engine against Engine (spec-v2 §12): the live-edited Editor sound (open, the edit session below, save) against the saved file reloaded, under the v1 §9.1 script, compared with the v1 §9.1 metrics at their v1 tolerances (never loosened), never sample by sample. Self-variation: the worst of 3 more loads of the saved file at different moments (padded with 4000, 40000 and 160000 newlines) against the first. Per metric: within tolerance, pass; over it but within the self-variation, listen; above the self-variation, the listening list. Not a gate: the byte-identical re-save is. Nothing here says two sounds are or aren't audibly different: the listening pack is for the user.

The edit session (`edit` lines, after the open): `osc1.retrigPhase=0 osc2.retrigPhase=0`; `defaultParams.lpfFrequency=0x30000000 defaultParams.lpfResonance=0x20000000`; `defaultParams.envelope1.release=0x10000000 cable:velocity:defaultParams.lpfFrequency=0x20000000`.

10 pass, 3 listen, 4 listening list, 0 not run.

| Preset | Verdict | level (dB) edited (self-var.) | envelope (dB) edited (self-var.) | f0 (cents) edited (self-var.) | 1/3 oct (dB) edited (self-var.) | balance (dB) edited (self-var.) | release (ratio) edited (self-var.) |
|---|---|---|---|---|---|---|---|
| SYNTHS/GENERATIVE/FX/GEN Riser.XML | listening list | 0.065 (0.067) | 5.25 (7.38) listen | inf (inf) **list** | 5.19 (4.77) **list** | 0.004 (0.008) | 0.0279 (0.0253) |
| SYNTHS/GENERATIVE/FX/GEN Fall.XML | listen | 0.052 (0.08) | 3.64 (6.3) listen | 3.03 (11.2) listen | 1.84 (2.39) listen | 0.001 (0.002) | 0.0647 (0.045) |
| SYNTHS/GENERATIVE/FX/GEN Impact.XML | listen | 0.08 (0.164) | 4.24 (6.15) listen | 7.45 (16.7) listen | 3.12 (6.04) listen | 0.005 (0.006) | 0.074 (0.114) |
| SYNTHS/GENERATIVE/FX/GEN Impact Wash.XML | listening list | 0.095 (0.183) | 2.53 (3.21) listen | inf (inf) **list** | 8.48 (7.56) **list** | 0.097 (0.12) | 0 (0) |
| SYNTHS/GENERATIVE/FX/GEN Siren.XML | listen | 0.497 (0.589) | 2.99 (6.51) listen | 1.53 (inf) | 1.24 (7.15) | 0.044 (0.053) | 0.0138 (0.0651) |
| SYNTHS/GENERATIVE/GEN Sine Sub.XML | pass | 0.003 (0.002) | 0.105 (1.4) | 0.00132 (0.00132) | 0.001 (0) | 0 (0) | 0.00051 (0.000967) |
| SYNTHS/GENERATIVE/GEN Ambient Drone 1.XML | pass | 0.027 (0.052) | 1.28 (1.9) | 0.0726 (2.1) | 0.677 (4.67) | 0.018 (0.214) | 0.00117 (0.0178) |
| SYNTHS/GENERATIVE/GEN Ambient Drone 2.XML | pass | 0.009 (0.012) | 0.805 (0.809) | 0.043 (0.0427) | 0.429 (0.593) | 0.016 (0.017) | 0.000249 (0.000506) |
| SYNTHS/GENERATIVE/GEN Ambient Drone 3.XML | pass | 0.004 (0.003) | 0.247 (0.436) | 0.00265 (0.00596) | 0.006 (0.079) | 0.001 (0.001) | 0.000184 (0.000472) |
| SYNTHS/GENERATIVE/GEN Ambient Bass 2.XML | pass | 0.003 (0.004) | 0.488 (1.89) | 0.00132 (0.00132) | 0.019 (0.105) | 0 (0) | 0.000703 (0.0216) |
| SYNTHS/GENERATIVE/GEN Ambient Bass 3.XML | pass | 0.012 (0.012) | 0.74 (0.943) | 0.00132 (0.000662) | 0.389 (0.622) | 0 (0) | 0.0014 (0.0125) |
| SYNTHS/GENERATIVE/GEN Ambient Bass 4.XML | listening list | 0.006 (0.007) | 1.97 (1.94) **list** | 0.036 (0.359) | 0.36 (0.672) | 0.001 (0.002) | 0.0473 (0.0472) |
| SYNTHS/GENERATIVE/GEN Psy Bass.XML | pass | 0.008 (0.008) | 0.517 (0.865) | 0.00794 (0.00619) | 0.89 (5.12) | 0 (0) | 0.00225 (0.0161) |
| SYNTHS/GENERATIVE/GEN Psy Roll Bass.XML | pass | 0.07 (0.046) | 0.781 (0.551) | 0.00132 (0.00397) | 0.405 (0.637) | 0 (0) | 0.000293 (0.00367) |
| SYNTHS/GENERATIVE/GEN Dub Sub.XML | pass | 0.001 (0.001) | 0.722 (0.372) | 0.000662 (0.000662) | 0.005 (0.006) | 0 (0) | 0.000745 (0.000334) |
| SYNTHS/GENERATIVE/GEN Melodica.XML | listening list | 0.007 (0.005) | 2.3 (2.28) **list** | 0.00662 (0.00529) | 0.291 (0.193) | 0.002 (0.002) | 0.0452 (0.0504) |
| SYNTHS/GENERATIVE/GEN House Stab.XML | pass | 0.014 (0.007) | 1.04 (1.23) | 0.00429 (0.00176) | 0.913 (0.781) | 0.002 (0.001) | 0 (0) |
