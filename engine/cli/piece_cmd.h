// `deluge-engine render --piece` (E14, spec §6.2) and `deluge-engine probe` (spec §3.7's DIN over UDP).
#pragma once

namespace deluge::engine::cli {

int cmdRenderPiece(int argc, char** argv);
void printPieceUsage();

int cmdProbe(int argc, char** argv);
void printProbeUsage();

// `deluge-engine list` (E15, spec §6.3): the card's Catalog and the genres with their Palettes as protocol frames.
int cmdList(int argc, char** argv);
void printListUsage();

// Protocol frames on stdout (a render worker, `list`): fd 1 goes to stderr, so the firmware's own prints can't corrupt
// them, and the returned copy of the old stdout (close-on-exec) takes the frames. -1 on failure.
int claimStdoutForFrames();

} // namespace deluge::engine::cli
