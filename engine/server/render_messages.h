// Render worker messages (E15, spec §6.4, §7.5): a RenderPiece request as the worker's command line, and the
// worker's result as RenderProgress, RenderDone and RenderFailed. Portable C++: no firmware headers (core/piece_render.h
// is plain C++).
#pragma once

#include "core/piece_render.h"
#include "proto/engine.pb.h"

#include <string>
#include <vector>

namespace deluge::engine::server {

// How `serve` starts a render worker: the same binary, `render --piece --frames ID`, on the card it was given.
struct WorkerSetup {
	std::string cardFolder;
	std::string cardCacheDir;           // empty: the Engine's default cache
	std::vector<std::string> extraArgs; // `serve --test-worker-arg`: test options appended to every worker
};

// `recipe` (spec §7.5) as the Piece it asks for, or false with why: no genre, macros that aren't 4 values of 0 to 50, a
// pick with no Part or lane, one out of range, or a field outside the firmware's range. A pick with an empty path is
// left out (the Part or lane rolls). The length and the entry text are the caller's.
bool pieceRequestFromRecipe(const proto::Recipe& recipe, core::PieceRequest* out, std::string* error);

// The arguments after the binary's name for `request`, or false with why (an empty id, genre or wav_path, a length
// outside 0 to 1200 s, macros that aren't 4 values of 0 to 50, a pick with no Part or lane, one out of range, or a
// field outside the firmware's range). A length of 0 means the default 60 s; a pick with an empty path is left out.
bool workerArgs(const proto::RenderPiece& request, const WorkerSetup& setup, std::vector<std::string>* args,
                std::string* error);

proto::FromEngine renderProgressMessage(const std::string& id, double doneSeconds, double totalSeconds);
proto::FromEngine renderFailedMessage(const std::string& id, const std::string& error, const std::string& freezeCode);
// RenderDone from a finished render: the Recipe as played (every Part's and lane's pick, rolled ones too), Sections,
// peaks, notes per Part and lane (none when the notes couldn't be read), warnings and the peak voice count.
proto::FromEngine renderDoneMessage(const std::string& id, const std::string& wavPath,
                                    const core::PieceRequest& request, const core::PieceResult& result);
// One warning line per sound that didn't load its pick ("DRUMS KICK: silent", "BASS: fallback SYNTHS/X.XML"), then
// the firmware's missing-sound count.
std::vector<std::string> renderWarnings(const core::PieceResult& result);

} // namespace deluge::engine::server
