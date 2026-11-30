// Render worker messages (E15). See render_messages.h.
#include "server/render_messages.h"

#include <algorithm>
#include <cmath>
#include <cstdio>

namespace deluge::engine::server {

namespace {

std::string number(double v, int decimals) {
	char buf[64];
	std::snprintf(buf, sizeof(buf), "%.*f", decimals, v);
	return buf;
}

bool fail(std::string* error, const std::string& why) {
	*error = why;
	return false;
}

} // namespace

bool pieceRequestFromRecipe(const proto::Recipe& recipe, core::PieceRequest* out, std::string* error) {
	if (recipe.genre().empty()) {
		return fail(error, "the Recipe needs a genre");
	}
	core::PieceRequest r;
	r.genre = recipe.genre();
	r.seed = recipe.seed();
	if (recipe.has_entropy()) {
		r.entropy = recipe.entropy();
	}
	if (recipe.macros_size() != 0) {
		if (recipe.macros_size() != core::kNumMacros) {
			return fail(error, "macros takes 4 values (Energy, Density, Complexity, Motion) or none");
		}
		for (int32_t m = 0; m < core::kNumMacros; ++m) {
			const int32_t v = recipe.macros(m);
			if (v < 0 || v > core::kPieceMacroPoints) {
				return fail(error, "a macro takes 0 to 50");
			}
			r.macros[m] = v;
		}
	}
	if (recipe.has_tempo()) {
		const double hundredths = std::round(recipe.tempo() * 100.0);
		if (!std::isfinite(hundredths) || hundredths < core::kPieceMinTempo || hundredths > core::kPieceMaxTempo) {
			return fail(error, "tempo takes 10 to 999 BPM");
		}
		r.tempoHundredths = static_cast<int32_t>(hundredths);
	}
	if (recipe.has_key()) {
		if (recipe.key() > 11) {
			return fail(error, "key takes a pitch class, 0 to 11");
		}
		r.key = static_cast<int32_t>(recipe.key());
	}
	if (recipe.has_scale()) {
		if (recipe.scale() >= static_cast<uint32_t>(core::kPieceScales)) {
			return fail(error, "scale takes 0 to 11");
		}
		r.scale = static_cast<int32_t>(recipe.scale());
	}
	if (recipe.has_swing()) {
		if (recipe.swing() < -core::kPieceMaxSwing || recipe.swing() > core::kPieceMaxSwing) {
			return fail(error, "swing takes -49 to 49");
		}
		r.swing = recipe.swing();
	}
	for (const proto::SoundPick& pick : recipe.picks()) {
		core::PiecePick p;
		if (pick.has_part()) {
			if (pick.part() >= static_cast<uint32_t>(core::kPieceParts)) {
				return fail(error, "a pick's part takes a roster index, 0 to 6");
			}
			p.index = static_cast<int32_t>(pick.part());
		}
		else if (pick.has_lane()) {
			if (pick.lane() >= static_cast<uint32_t>(core::kPieceLanes)) {
				return fail(error, "a pick's lane takes 0 to 14");
			}
			p.lane = true;
			p.index = static_cast<int32_t>(pick.lane());
		}
		else {
			return fail(error, "a pick names neither a part nor a lane");
		}
		if (!pick.path().empty()) {
			p.path = pick.path();
			r.picks.push_back(std::move(p));
		}
	}
	*out = std::move(r);
	return true;
}

bool workerArgs(const proto::RenderPiece& request, const WorkerSetup& setup, std::vector<std::string>* args,
                std::string* error) {
	if (request.id().empty()) {
		return fail(error, "RenderPiece needs an id");
	}
	if (request.wav_path().empty()) {
		return fail(error, "RenderPiece needs a wav_path");
	}
	if (request.recipe().genre().empty()) {
		return fail(error, "the Recipe needs a genre");
	}
	double length = request.length_s();
	if (length == 0.0) {
		length = core::kDefaultPieceSeconds;
	}
	if (!std::isfinite(length) || length < 0.0 || length > core::kMaxPieceSeconds) {
		return fail(error, "length_s must be more than 0 and at most 1200 s");
	}
	if (setup.cardFolder.empty()) {
		return fail(error, "no card: send SetCard first");
	}
	core::PieceRequest piece;
	if (!pieceRequestFromRecipe(request.recipe(), &piece, error)) {
		return false;
	}

	std::vector<std::string> a = {"render", "--piece", "--frames", request.id(), "--audio", "null",
	                              "--card", setup.cardFolder};
	if (!setup.cardCacheDir.empty()) {
		a.insert(a.end(), {"--card-cache", setup.cardCacheDir});
	}
	a.insert(a.end(), {"--genre", piece.genre, "--seed", std::to_string(piece.seed)});
	if (piece.entropy) {
		a.insert(a.end(), {"--entropy", std::to_string(*piece.entropy)});
	}
	if (piece.macros[0]) {
		std::string list;
		for (int32_t m = 0; m < core::kNumMacros; ++m) {
			list += (m ? "," : "") + std::to_string(*piece.macros[m]);
		}
		a.insert(a.end(), {"--macros", list});
	}
	if (piece.tempoHundredths) {
		a.insert(a.end(), {"--tempo", number(*piece.tempoHundredths / 100.0, 2)});
	}
	if (piece.key) {
		a.insert(a.end(), {"--key", std::to_string(*piece.key)});
	}
	if (piece.scale) {
		a.insert(a.end(), {"--scale", std::to_string(*piece.scale)});
	}
	if (piece.swing) {
		a.insert(a.end(), {"--swing", std::to_string(*piece.swing)});
	}
	for (const core::PiecePick& pick : piece.picks) {
		a.insert(a.end(), {"--pick", std::string(pick.lane ? "lane:" : "part:") + std::to_string(pick.index) + "="
		                                 + pick.path});
	}
	a.insert(a.end(), {"--length", number(length, 6), "--out", request.wav_path()});
	a.insert(a.end(), setup.extraArgs.begin(), setup.extraArgs.end());
	*args = std::move(a);
	return true;
}

proto::FromEngine renderProgressMessage(const std::string& id, double doneSeconds, double totalSeconds) {
	proto::FromEngine msg;
	proto::RenderProgress* p = msg.mutable_render_progress();
	p->set_id(id);
	p->set_done_s(doneSeconds);
	p->set_total_s(totalSeconds);
	return msg;
}

proto::FromEngine renderFailedMessage(const std::string& id, const std::string& error, const std::string& freezeCode) {
	proto::FromEngine msg;
	proto::RenderFailed* f = msg.mutable_render_failed();
	f->set_id(id);
	f->set_error(error);
	f->set_freeze_code(freezeCode);
	return msg;
}

std::vector<std::string> renderWarnings(const core::PieceResult& result) {
	std::vector<std::string> out;
	for (const core::PieceSound& w : result.warnings) {
		std::string line = w.partName;
		if (w.lane >= 0) {
			line += " " + w.laneName;
		}
		line += ": " + w.source;
		if (!w.path.empty()) {
			line += " " + w.path;
		}
		out.push_back(std::move(line));
	}
	if (result.soundsMissing > 0) {
		out.push_back(std::to_string(result.soundsMissing) + " sound(s) missing on the card");
	}
	return out;
}

proto::FromEngine renderDoneMessage(const std::string& id, const std::string& wavPath,
                                    const core::PieceRequest& request, const core::PieceResult& result) {
	proto::FromEngine msg;
	proto::RenderDone* d = msg.mutable_render_done();
	d->set_id(id);
	d->set_wav_path(wavPath);
	d->set_duration_s(static_cast<double>(result.frames) / core::kSampleRate);

	const core::CurrentRecipeInfo& r = result.recipe;
	proto::Recipe* recipe = d->mutable_recipe();
	recipe->set_genre(r.genre);
	recipe->set_seed(r.seed);
	recipe->set_entropy(request.entropy.value_or(request.seed));
	for (int32_t m = 0; m < core::kNumMacros; ++m) {
		recipe->add_macros(r.macros[m]);
	}
	recipe->set_tempo(r.tempoHundredths / 100.0);
	recipe->set_key(static_cast<uint32_t>(r.keyRoot));
	recipe->set_scale(static_cast<uint32_t>(r.scale));
	recipe->set_swing(r.swing);
	recipe->set_scale_name(r.scaleName);
	for (const core::RecipePartPick& part : r.parts) {
		if (part.lanes.empty()) {
			proto::SoundPick* pick = recipe->add_picks();
			pick->set_part(static_cast<uint32_t>(part.index));
			pick->set_path(part.pick);
		}
		for (const core::RecipeLanePick& lane : part.lanes) {
			proto::SoundPick* pick = recipe->add_picks();
			pick->set_lane(static_cast<uint32_t>(lane.lane));
			pick->set_path(lane.pick);
		}
	}

	for (const core::PieceSection& s : result.sections) {
		proto::SectionMarker* marker = d->add_sections();
		marker->set_name(s.name);
		marker->set_time_s(s.seconds);
	}
	for (const auto& [lo, hi] : result.peaks) {
		proto::PeakPair* peak = d->add_peaks();
		peak->set_min(lo);
		peak->set_max(hi);
	}
	for (const core::PieceNote& n : result.notes) {
		proto::TimelineNote* note = d->add_notes();
		if (n.lane >= 0) {
			note->set_lane(static_cast<uint32_t>(n.lane));
		}
		else {
			note->set_part(static_cast<uint32_t>(n.part));
		}
		note->set_start_s(n.seconds);
		note->set_length_s(n.lengthSeconds);
		note->set_pitch(n.pitch);
		note->set_velocity(n.velocity);
	}
	for (std::string& w : renderWarnings(result)) {
		d->add_warnings(std::move(w));
	}
	d->set_peak_voices(static_cast<uint32_t>(std::max(0, result.peakVoices)));
	return msg;
}

} // namespace deluge::engine::server
