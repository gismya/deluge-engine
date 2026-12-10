// Render worker messages (E15). See render_messages.h.
#include "server/render_messages.h"

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <map>

namespace deluge::engine::server {

namespace {

std::string fixed(double v, int decimals) {
	char buf[64];
	std::snprintf(buf, sizeof(buf), "%.*f", decimals, v);
	return buf;
}

bool fail(std::string* error, const std::string& why) {
	*error = why;
	return false;
}

// Out-of-range values stay out of range, so validatePieceRequest refuses them: no wrap into range.
int32_t saturate(double v) {
	if (std::isnan(v)) {
		return std::numeric_limits<int32_t>::min();
	}
	return static_cast<int32_t>(std::clamp(v, double(std::numeric_limits<int32_t>::min()),
	                                       double(std::numeric_limits<int32_t>::max())));
}
int32_t saturate(uint32_t v) {
	return static_cast<int32_t>(std::min<uint32_t>(v, std::numeric_limits<int32_t>::max()));
}

// The refusals in flag terms (`render --piece`, E14's wording).
constexpr const char* kNeedsFlags = "--piece needs --genre NAME, --seed N and --out WAV";
constexpr const char* kMacrosFlag = "--macros takes four values of 0 to 50: Energy,Density,Complexity,Motion";
constexpr const char* kMacrosRecipe = "macros takes 4 values (Energy, Density, Complexity, Motion) or none";
constexpr const char* kTempoFlag = "--tempo takes 10 to 999 BPM";
constexpr const char* kKeyFlag = "--key takes a pitch class, 0 (C) to 11";
constexpr const char* kSwingFlag = "--swing takes -49 to 49";
// The firmware's count, read at configure time: the pin and generative's tip may differ (#123).
const std::string kLastScale = std::to_string(core::kPieceScales - 1);
const std::string kScaleRecipe = "scale takes 0 to " + kLastScale;
const std::string kScaleFlag = "--scale takes the firmware's Scale, 0 to " + kLastScale;
constexpr const char* kPickFlag = "--pick takes part:P=PATH (P 0 to 6) or lane:L=PATH (L 0 to 14)";
constexpr const char* kPickXmlFlag = "--pick-xml takes part:P=XML (P 0 to 6): only a Synth Part takes an XML pick";
constexpr const char* kLengthFlag = "--length takes at least one sample (1/44100 s) and at most 1200 seconds";

bool parseDouble(const std::string& s, double* out) {
	if (s.empty()) {
		return false;
	}
	char* end = nullptr;
	errno = 0;
	const double v = std::strtod(s.c_str(), &end);
	if (errno != 0 || *end != '\0' || !std::isfinite(v)) {
		return false;
	}
	*out = v;
	return true;
}

bool parseUint32(const std::string& s, uint32_t* out) {
	if (s.empty() || s[0] < '0' || s[0] > '9') {
		return false;
	}
	char* end = nullptr;
	errno = 0;
	const unsigned long long v = std::strtoull(s.c_str(), &end, 10);
	if (errno != 0 || *end != '\0' || v > 0xFFFFFFFFull) {
		return false;
	}
	*out = static_cast<uint32_t>(v);
	return true;
}

bool parseInt32(const std::string& s, int32_t* out) {
	if (s.empty()) {
		return false;
	}
	char* end = nullptr;
	errno = 0;
	const long long v = std::strtoll(s.c_str(), &end, 10);
	if (errno != 0 || *end != '\0' || v < std::numeric_limits<int32_t>::min()
	    || v > std::numeric_limits<int32_t>::max()) {
		return false;
	}
	*out = static_cast<int32_t>(v);
	return true;
}

// part:P=PATH or lane:L=PATH, with a path. The index's range is validatePieceRequest's.
bool parsePick(const std::string& text, core::PiecePick* out) {
	const size_t colon = text.find(':');
	const size_t eq = text.find('=');
	if (colon == std::string::npos || eq == std::string::npos || eq < colon + 2 || eq + 1 >= text.size()) {
		return false;
	}
	const std::string kind = text.substr(0, colon);
	uint32_t index = 0;
	if ((kind != "part" && kind != "lane") || !parseUint32(text.substr(colon + 1, eq - colon - 1), &index)) {
		return false;
	}
	out->lane = kind == "lane";
	out->index = saturate(index);
	out->path = text.substr(eq + 1);
	return true;
}

// E,D,C,M: four whole numbers. Their range is validatePieceRequest's.
bool parseMacros(const std::string& text, core::PieceRequest* request) {
	size_t from = 0;
	for (int32_t m = 0; m < core::kNumMacros; ++m) {
		const size_t comma = text.find(',', from);
		if ((m < core::kNumMacros - 1) != (comma != std::string::npos)) {
			return false;
		}
		int32_t v = 0;
		if (!parseInt32(text.substr(from, comma - from), &v)) {
			return false;
		}
		request->macros[m] = v;
		from = comma + 1;
	}
	return true;
}

} // namespace

bool validatePieceRequest(const core::PieceRequest& r, PieceNames names, std::string* error) {
	const bool flags = names == PieceNames::Flags;
	auto refuse = [&](const char* recipeWhy, const char* flagWhy) { return fail(error, flags ? flagWhy : recipeWhy); };
	if (r.genre.empty()) {
		return refuse("the Recipe needs a genre", kNeedsFlags);
	}
	int32_t macros = 0;
	for (int32_t m = 0; m < core::kNumMacros; ++m) {
		if (r.macros[m]) {
			++macros;
			if (*r.macros[m] < 0 || *r.macros[m] > core::kPieceMacroPoints) {
				return refuse("a macro takes 0 to 50", kMacrosFlag);
			}
		}
	}
	if (macros != 0 && macros != core::kNumMacros) {
		return refuse(kMacrosRecipe, kMacrosFlag);
	}
	if (r.tempoHundredths && (*r.tempoHundredths < core::kPieceMinTempo || *r.tempoHundredths > core::kPieceMaxTempo)) {
		return refuse("tempo takes 10 to 999 BPM", kTempoFlag);
	}
	if (r.key && (*r.key < 0 || *r.key > 11)) {
		return refuse("key takes a pitch class, 0 to 11", kKeyFlag);
	}
	if (r.scale && (*r.scale < 0 || *r.scale >= core::kPieceScales)) {
		return refuse(kScaleRecipe.c_str(), kScaleFlag.c_str());
	}
	if (r.swing && (*r.swing < -core::kPieceMaxSwing || *r.swing > core::kPieceMaxSwing)) {
		return refuse("swing takes -49 to 49", kSwingFlag);
	}
	for (const core::PiecePick& p : r.picks) {
		if (p.index < 0 || p.index >= (p.lane ? core::kPieceLanes : core::kPieceParts)) {
			return refuse(p.lane ? "a pick's lane takes 0 to 14" : "a pick's part takes a roster index, 0 to 6",
			              kPickFlag);
		}
		if (!p.xml.empty() && p.lane) {
			return refuse("an XML pick takes a Part (only a Synth Part takes one), not a lane", kPickXmlFlag);
		}
		// A command line ends a string at a NUL: the worker would get other XML than serve was sent.
		if (p.xml.find('\0') != std::string::npos) {
			return refuse("an XML pick can't hold a NUL byte", "--pick-xml can't hold a NUL byte");
		}
	}
	// The renderer plays llround(seconds * rate) frames and refuses none: so must this (E34).
	if (!std::isfinite(r.seconds) || r.seconds > core::kMaxPieceSeconds
	    || std::llround(r.seconds * core::kSampleRate) < 1) {
		return refuse("length_s must be at least one sample (1/44100 s) and at most 1200 s", kLengthFlag);
	}
	return true;
}

bool pieceRequestFromRecipe(const proto::Recipe& recipe, core::PieceRequest* out, std::string* error) {
	if (recipe.macros_size() > core::kNumMacros) {
		return fail(error, kMacrosRecipe);
	}
	core::PieceRequest r;
	r.genre = recipe.genre();
	r.seed = recipe.seed();
	if (recipe.has_entropy()) {
		r.entropy = recipe.entropy();
	}
	for (int32_t m = 0; m < recipe.macros_size(); ++m) {
		r.macros[m] = recipe.macros(m);
	}
	if (recipe.has_tempo()) {
		r.tempoHundredths = saturate(std::round(recipe.tempo() * 100.0));
	}
	if (recipe.has_key()) {
		r.key = saturate(recipe.key());
	}
	if (recipe.has_scale()) {
		r.scale = saturate(recipe.scale());
	}
	if (recipe.has_swing()) {
		r.swing = recipe.swing();
	}
	for (const proto::SoundPick& pick : recipe.picks()) {
		core::PiecePick p;
		if (pick.has_part()) {
			p.index = saturate(pick.part());
		}
		else if (pick.has_lane()) {
			p.lane = true;
			p.index = saturate(pick.lane());
		}
		else {
			return fail(error, "a pick names neither a part nor a lane");
		}
		if (pick.has_editor()) {
			return fail(error, "an editor pick plays only in a RenderPiece, where the live Engine replaces it with the "
			                   "Editor sound's XML (a PlayPiece unloads the Editor sound)");
		}
		if (pick.has_xml()) {
			if (pick.xml().xml().empty()) {
				return fail(error, "an XML pick needs its preset's XML");
			}
			p.xml = pick.xml().xml();
		}
		else {
			p.path = pick.path();
		}
		r.picks.push_back(std::move(p));
	}
	if (!validatePieceRequest(r, PieceNames::Recipe, error)) {
		return false;
	}
	// A pick with no path (and no XML) is checked like the others, then left to the roll.
	std::erase_if(r.picks, [](const core::PiecePick& p) { return p.path.empty() && p.xml.empty(); });
	*out = std::move(r);
	return true;
}

std::vector<std::string> encodePieceArgs(const PieceArgs& args) {
	const core::PieceRequest& piece = args.request;
	std::vector<std::string> a = {"render", "--piece"};
	if (args.frames) {
		a.insert(a.end(), {"--frames", args.frameId});
	}
	a.insert(a.end(), {"--audio", "null"});
	if (!args.cardFolder.empty()) {
		a.insert(a.end(), {"--card", args.cardFolder});
	}
	if (!args.cardCacheDir.empty()) {
		a.insert(a.end(), {"--card-cache", args.cardCacheDir});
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
		a.insert(a.end(), {"--tempo", fixed(*piece.tempoHundredths / 100.0, 2)});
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
		a.insert(a.end(), {pick.xml.empty() ? "--pick" : "--pick-xml",
		                   std::string(pick.lane ? "lane:" : "part:") + std::to_string(pick.index) + "="
		                       + (pick.xml.empty() ? pick.path : pick.xml)});
	}
	// %.17g reads back as the same double: a length the validator took is the length the worker gets.
	char length[64];
	std::snprintf(length, sizeof(length), "%.17g", piece.seconds);
	a.insert(a.end(), {"--length", length, "--out", args.outPath});
	return a;
}

bool parsePieceArgs(const std::vector<std::string>& args, const std::vector<std::string>& otherValued,
                    PieceArgs* out, std::vector<std::string>* rest, std::string* error) {
	static const char* const kValued[] = {"--frames", "--audio",  "--card",   "--card-cache", "--genre",
	                                      "--seed",   "--entropy", "--macros", "--tempo",      "--key",
	                                      "--scale",  "--swing",  "--pick",   "--pick-xml",   "--length",
	                                      "--out"};
	auto in = [](const auto& list, const std::string& arg) {
		return std::find(std::begin(list), std::end(list), arg) != std::end(list);
	};
	PieceArgs a;
	std::vector<std::string> others;
	bool haveSeed = false;
	bool haveOut = false;
	for (size_t i = 0; i < args.size(); ++i) {
		const std::string& arg = args[i];
		if (arg == "--piece") {
			continue;
		}
		const bool ours = in(kValued, arg);
		if (!ours && !in(otherValued, arg)) {
			others.push_back(arg);
			continue;
		}
		if (i + 1 >= args.size()) {
			return fail(error, arg + " requires a value");
		}
		const std::string& v = args[++i];
		if (!ours) {
			others.insert(others.end(), {arg, v});
			continue;
		}
		core::PieceRequest& r = a.request;
		int32_t n = 0;
		double d = 0.0;
		if (arg == "--frames") {
			a.frames = true;
			a.frameId = v;
		}
		else if (arg == "--audio") {
			if (v != "null") {
				return fail(error, "offline rendering only supports --audio null (got '" + v + "')");
			}
		}
		else if (arg == "--card") {
			a.cardFolder = v;
		}
		else if (arg == "--card-cache") {
			a.cardCacheDir = v;
		}
		else if (arg == "--genre") {
			r.genre = v;
		}
		else if (arg == "--seed") {
			if (!parseUint32(v, &r.seed)) {
				return fail(error, "--seed takes 0 to 4294967295");
			}
			haveSeed = true;
		}
		else if (arg == "--entropy") {
			uint32_t entropy = 0;
			if (!parseUint32(v, &entropy)) {
				return fail(error, "--entropy takes 0 to 4294967295");
			}
			r.entropy = entropy;
		}
		else if (arg == "--macros") {
			if (!parseMacros(v, &r)) {
				return fail(error, kMacrosFlag);
			}
		}
		else if (arg == "--tempo") {
			if (!parseDouble(v, &d)) {
				return fail(error, kTempoFlag);
			}
			r.tempoHundredths = saturate(std::round(d * 100.0));
		}
		else if (arg == "--key" || arg == "--scale" || arg == "--swing") {
			if (!parseInt32(v, &n)) {
				return fail(error, arg == "--key" ? kKeyFlag : arg == "--scale" ? kScaleFlag.c_str() : kSwingFlag);
			}
			(arg == "--key" ? r.key : arg == "--scale" ? r.scale : r.swing) = n;
		}
		else if (arg == "--pick") {
			core::PiecePick pick;
			if (!parsePick(v, &pick)) {
				return fail(error, std::string(kPickFlag) + " (got '" + v + "')");
			}
			r.picks.push_back(std::move(pick));
		}
		else if (arg == "--pick-xml") {
			core::PiecePick pick;
			if (!parsePick(v, &pick)) {
				return fail(error, kPickXmlFlag);
			}
			pick.xml = std::move(pick.path);
			pick.path.clear();
			r.picks.push_back(std::move(pick));
		}
		else if (arg == "--length") {
			if (!parseDouble(v, &r.seconds)) {
				return fail(error, kLengthFlag);
			}
		}
		else if (arg == "--out") {
			a.outPath = v;
			haveOut = !v.empty();
		}
	}
	if (a.request.genre.empty() || !haveSeed || !haveOut) {
		return fail(error, kNeedsFlags);
	}
	if (!validatePieceRequest(a.request, PieceNames::Flags, error)) {
		return false;
	}
	*out = std::move(a);
	*rest = std::move(others);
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
	if (setup.cardFolder.empty()) {
		return fail(error, "no card: send SetCard first");
	}
	PieceArgs a;
	if (!pieceRequestFromRecipe(request.recipe(), &a.request, error)) {
		return false;
	}
	size_t xmlBytes = 0;
	for (const core::PiecePick& p : a.request.picks) {
		xmlBytes += p.xml.size();
	}
	if (xmlBytes > kMaxXmlPickBytes) {
		return fail(error, "the XML picks hold " + std::to_string(xmlBytes) + " bytes; a render takes at most "
		                       + std::to_string(kMaxXmlPickBytes));
	}
	a.request.seconds = request.length_s() == 0.0 ? core::kDefaultPieceSeconds : request.length_s();
	if (!validatePieceRequest(a.request, PieceNames::Recipe, error)) {
		return false;
	}
	a.frames = true;
	a.frameId = request.id();
	a.cardFolder = setup.cardFolder;
	a.cardCacheDir = setup.cardCacheDir;
	a.outPath = request.wav_path();
	std::vector<std::string> line = encodePieceArgs(a);
	line.insert(line.end(), setup.extraArgs.begin(), setup.extraArgs.end());
	*args = std::move(line);
	return true;
}

void restoreXmlPicks(const proto::Recipe& sent, proto::RenderDone* done) {
	// Each Part's last pick wins, as the recipe lines' order makes it in the firmware.
	std::map<uint32_t, const proto::SoundPick*> last;
	for (const proto::SoundPick& pick : sent.picks()) {
		if (pick.has_part()) {
			last[pick.part()] = &pick;
		}
	}
	for (const auto& [part, pick] : last) {
		if (!pick->has_xml()) {
			continue;
		}
		const std::string fixed = core::pieceXmlPickPath(static_cast<int32_t>(part));
		bool synthPart = false;
		for (proto::SoundPick& played : *done->mutable_recipe()->mutable_picks()) {
			if (played.has_part() && played.part() == part) {
				synthPart = true;
				if (played.path() == fixed) {
					*played.mutable_xml() = pick->xml();
				}
			}
		}
		if (!synthPart) {
			done->add_warnings("part " + std::to_string(part) + ": only a Synth Part (one with no lanes) takes an XML "
			                   "pick, so \"" + pick->xml().name() + "\" didn't play");
		}
	}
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
