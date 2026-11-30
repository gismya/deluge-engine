// `deluge-engine render --piece` (E14, spec §6.2) and `deluge-engine probe` (spec §3.7's DIN over UDP).
#pragma once

namespace deluge::engine::cli {

int cmdRenderPiece(int argc, char** argv);
void printPieceUsage();

int cmdProbe(int argc, char** argv);
void printProbeUsage();

} // namespace deluge::engine::cli
