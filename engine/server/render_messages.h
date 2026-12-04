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

// Which names a refusal uses: a Recipe's fields (ErrorReply, RenderFailed) or `render --piece`'s flags.
enum class PieceNames { Recipe, Flags };

// The firmware's ranges for a Piece, shared by serve and `render --piece` (E34): a genre, macros all 4 of 0 to 50 or
// none, tempo 10 to 999 BPM, key 0 to 11, scale 0 to kPieceScales - 1, swing -49 to 49, picks' Parts 0 to 6 and lanes
// 0 to 14, and a length of at most 1200 s that the renderer rounds to at least one sample. False with why, named as
// `names` asks.
bool validatePieceRequest(const core::PieceRequest& request, PieceNames names, std::string* error);

// `recipe` (spec §7.5) as the Piece it asks for, or false with why (validatePieceRequest's, or a pick with no Part or
// lane, or more than 4 macros). A pick with an empty path is left out (the Part or lane rolls). The length and the
// entry text are the caller's.
bool pieceRequestFromRecipe(const proto::Recipe& recipe, core::PieceRequest* out, std::string* error);

// A render worker's command line, `render --piece ...` (spec §6.4): what workerArgs writes and the worker reads.
// `render --piece`'s other flags (--result, --recipe-file, --events, --card-image, --test-*) aren't part of it: the
// CLI reads them from parsePieceArgs's `rest`.
struct PieceArgs {
	core::PieceRequest request; // --genre --seed [--entropy --macros --tempo --key --scale --swing] [--pick]... --length
	bool frames = false;        // --frames ID: a render worker
	std::string frameId;
	std::string cardFolder;   // --card
	std::string cardCacheDir; // --card-cache
	std::string outPath;      // --out
};

// The arguments after the binary's name for `args` ("render", "--piece", ...), which must be valid. Numbers are
// written so that parsePieceArgs reads back the same values exactly.
std::vector<std::string> encodePieceArgs(const PieceArgs& args);

// `render --piece`'s arguments (after "render"): the flags above, `--piece` and `--audio null` (the only device an
// offline render takes). Other arguments go to `rest` in order, each of `otherValued` with its value. False with why
// (named by flag): a malformed or missing value, no --genre, --seed or --out, or validatePieceRequest's refusal.
bool parsePieceArgs(const std::vector<std::string>& args, const std::vector<std::string>& otherValued,
                    PieceArgs* out, std::vector<std::string>* rest, std::string* error);

// The arguments after the binary's name for `request`, or false with why (an empty id or wav_path, no card, a length
// outside validatePieceRequest's, or pieceRequestFromRecipe's refusal). A length of 0 means the default 60 s.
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
