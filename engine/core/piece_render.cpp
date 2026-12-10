// Rendering a Piece offline (E14, spec §6.2). See piece_render.h.
#include "core/piece_render.h"

#include <algorithm>
#include <cinttypes>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>

namespace deluge::engine::core {

namespace {

constexpr size_t kChunkFrames = kSampleRate / 100; // 10 ms: how often events are looked at
constexpr double kEntryLimitSeconds = 60.0;        // virtual time the entry may take to send gen_perform_entered
constexpr double kSettleSeconds = 0.5;             // after gen_perform_entered, before PLAY
constexpr double kStartLimitSeconds = 10.0;        // virtual time from PLAY to gen_start
// After the length: events stamped inside it (a gen_section) can arrive a buttons-task turn later. Not recorded.
constexpr double kTailEventsSeconds = 0.5;
constexpr int kQueueFullRetries = 6000;            // 60 s of 10 ms steps

constexpr const char* kKeyNames[12] = {"C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"};
constexpr const char* kMacroNames[kNumMacros] = {"energy", "density", "complexity", "motion"};

bool startsWith(std::string_view s, std::string_view prefix) {
	return s.substr(0, prefix.size()) == prefix;
}

std::string_view trim(std::string_view s) {
	while (!s.empty() && (s.front() == ' ' || s.front() == '\t' || s.front() == '\r')) {
		s.remove_prefix(1);
	}
	while (!s.empty() && (s.back() == ' ' || s.back() == '\t' || s.back() == '\r')) {
		s.remove_suffix(1);
	}
	return s;
}

void jsonString(std::string& out, std::string_view s) {
	out += '"';
	for (const char c : s) {
		switch (c) {
		case '"':
			out += "\\\"";
			break;
		case '\\':
			out += "\\\\";
			break;
		case '\n':
			out += "\\n";
			break;
		case '\t':
			out += "\\t";
			break;
		default:
			if (static_cast<unsigned char>(c) < 0x20) {
				char buf[8];
				std::snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned>(static_cast<unsigned char>(c)));
				out += buf;
			}
			else {
				out += c;
			}
		}
	}
	out += '"';
}

std::string fixed(double v, int decimals) {
	char buf[64];
	std::snprintf(buf, sizeof(buf), "%.*f", decimals, v);
	std::string s(buf);
	if (!s.empty() && s.front() == '-' && s.find_first_not_of("0.", 1) == std::string::npos) {
		s.erase(0, 1); // -0.0000 prints as 0.0000: the same value, the same bytes
	}
	return s;
}

class PieceRun {
public:
	PieceRun(Engine& engine, const PieceRequest& request, const PieceCallbacks& callbacks)
	    : engine_(engine), request_(request), cb_(callbacks) {}

	PieceResult run() {
		Callbacks hooks;
		hooks.onTestEvent = [this](std::string_view event) { onEvent(event); };
		hooks.onError = [this](std::string_view message) { log("engine: " + std::string(message)); };
		hooks.onFreeze = cb_.onFreeze;
		engine_.setCallbacks(std::move(hooks));
		chunk_.resize(kChunkFrames * kChannels);

		if (request_.seconds <= 0.0 || request_.seconds > kMaxPieceSeconds) {
			return fail("the Piece's length must be more than 0 and at most 1200 s");
		}
		targetFrames_ = static_cast<uint64_t>(std::llround(request_.seconds * kSampleRate));
		bucketFrames_ = std::max<uint64_t>(1, (targetFrames_ + kPeakPairs - 1) / kPeakPairs);

		// 2. The Recipe, one field a line (spec §6.1), after its XML picks are in the overlay (spec-v2 §9).
		std::string written;
		if (!writePieceXmlPicks(
		        request_,
		        [this](std::string_view path, std::string_view xml, std::string* why) {
			        return engine_.writeCardFile(path, xml, why);
		        },
		        &written)) {
			return fail(written);
		}
		if (!request_.skipRecipeLines) {
			for (const std::string& line : pieceRecipeLines(request_)) {
				if (!inject(line)) {
					return take();
				}
			}
		}
		// 3. Enter Perform and wait for the entry, then for the Recipe to be the one that plays.
		const double entryFrom = engine_.virtualSeconds();
		for (const std::string& line : pieceEntryLines(request_.entryText)) {
			if (!inject(line)) {
				return take();
			}
		}
		while (!entered_) {
			if (engine_.virtualSeconds() - entryFrom > kEntryLimitSeconds) {
				return fail("Perform never entered (no gen_perform_entered in 60 s of virtual time)");
			}
			step();
		}
		const double enteredAt = engine_.virtualSeconds();
		while (engine_.virtualSeconds() - enteredAt < kSettleSeconds) {
			step();
		}
		if (!result_.sawRecipeTaken) {
			return fail("the entry's roll never took the Piece's Recipe (no gen_next_recipe taken)");
		}
		// 4. PLAY, and the audio from gen_start.
		const double playFrom = engine_.virtualSeconds();
		recording_ = true;
		recordFrom_ = engine_.totalFramesRendered();
		for (const char* line : {"button PLAY down", "wait 50", "button PLAY up"}) {
			if (!inject(line)) {
				return take();
			}
		}
		while (!started_) {
			if (engine_.virtualSeconds() - playFrom > kStartLimitSeconds) {
				return fail("PLAY never started the Piece (no gen_start in 10 s of virtual time)");
			}
			step();
		}
		while (result_.frames < targetFrames_ && !failed_) {
			step();
		}
		if (failed_) {
			return take();
		}
		flushBucket();
		const double tailFrom = engine_.virtualSeconds();
		while (engine_.virtualSeconds() - tailFrom < kTailEventsSeconds && !failed_) {
			step(); // the audio is complete: emitFrom() takes nothing more
		}
		finishResult();
		// The Recipe as it played, taken while it still plays: where delugemu's Piece Parity Reference quick-saves
		// its own (E17).
		result_.recipeFile = engine_.currentRecipeFile();
		readNotes();
		result_.ok = true;
		return take();
	}

private:
	void log(const std::string& line) {
		if (cb_.onLog) {
			cb_.onLog(line);
		}
	}

	PieceResult fail(const std::string& why) {
		failed_ = true;
		result_.ok = false;
		result_.error = why;
		return take();
	}

	void setFailed(const std::string& why) {
		failed_ = true;
		result_.ok = false;
		result_.error = why;
	}

	// After a failure inject() reports, the result as it stands.
	PieceResult take() { return std::move(result_); }

	// Test events arrive "S.SSSS: text", stamped with the scheduler's clock when the firmware wrote them. The queue
	// sends one a buttons-task turn, so a burst arrives hundreds of ms late: the stamp, not the arrival, says when.
	void onEvent(std::string_view raw) {
		const double arrival = engine_.virtualSeconds();
		const uint64_t arrivalFrame = engine_.totalFramesRendered();
		std::string_view event = raw;
		double sent = arrival;
		const size_t colon = raw.find(": ");
		if (colon != std::string_view::npos && colon > 0 && colon < 16
		    && raw.substr(0, colon).find_first_not_of("0123456789.") == std::string_view::npos) {
			sent = std::strtod(std::string(raw.substr(0, colon)).c_str(), nullptr) - engine_.schedulerClockOffset();
			event = raw.substr(colon + 2);
		}
		// The DMA plays kSampleRate frames a virtual second, so the frame playing when it was sent is this many back.
		const double back = std::max(0.0, arrival - sent) * kSampleRate;
		const uint64_t backFrames = static_cast<uint64_t>(std::llround(back));
		const uint64_t frame = arrivalFrame > backFrames ? arrivalFrame - backFrames : 0;
		events_.emplace_back(frame, std::string(event));
		if (cb_.onEvent) {
			cb_.onEvent(sent, event);
		}
		if (event == "gen_next_recipe taken") {
			result_.sawRecipeTaken = true;
		}
		else if (startsWith(event, "gen_perform_entered")) {
			entered_ = true;
		}
		else if (startsWith(event, "gen_start ") && !started_ && recording_) {
			started_ = true;
			startFrame_ = std::max(frame, recordFrom_);
			result_.playVirtualSeconds = sent;
			engine_.resetPeakVoiceCount();
			overrunsAtStart_ = engine_.dmaOverruns();
			log("gen_start at " + fixed(sent, 4) + " s virtual: " + std::string(event));
		}
	}

	// Injects one line now, rendering 10 ms at a time while the test port's queue is full.
	bool inject(const std::string& line) {
		for (int attempt = 0; attempt < kQueueFullRetries; ++attempt) {
			const TestLineStatus status = engine_.testLine(line);
			if (status == TestLineStatus::Queued) {
				return true;
			}
			if (status != TestLineStatus::QueueFull) {
				setFailed("the test port refused \"" + line + "\"");
				return false;
			}
			step();
			if (failed_) {
				return false;
			}
		}
		setFailed("the test port's queue stayed full for \"" + line + "\"");
		return false;
	}

	// Renders 10 ms. From PLAY the audio is kept until gen_start's frame is known; from that frame on it goes to the
	// caller and the peaks.
	void step() {
		const uint64_t first = engine_.totalFramesRendered();
		engine_.render(chunk_.data(), kChunkFrames);
		if (cb_.onTick) {
			cb_.onTick(engine_.virtualSeconds());
		}
		if (!recording_) {
			return;
		}
		if (!started_) {
			pending_.insert(pending_.end(), chunk_.begin(), chunk_.end());
			return;
		}
		if (!pending_.empty()) {
			emitFrom(pending_.data(), recordFrom_, pending_.size() / kChannels);
			pending_.clear();
			pending_.shrink_to_fit();
		}
		emitFrom(chunk_.data(), first, kChunkFrames);
	}

	// `frames` frames whose first is global frame `firstFrame`: the ones from startFrame_ on, up to the length.
	void emitFrom(const int32_t* audio, uint64_t firstFrame, uint64_t frames) {
		if (failed_ || firstFrame + frames <= startFrame_) {
			return;
		}
		const uint64_t skip = startFrame_ > firstFrame ? startFrame_ - firstFrame : 0;
		const uint64_t take = std::min<uint64_t>(frames - skip, targetFrames_ - result_.frames);
		if (take == 0) {
			return;
		}
		audio += skip * kChannels;
		if (cb_.onAudio && !cb_.onAudio(audio, take)) {
			setFailed("writing the audio failed");
			return;
		}
		for (uint64_t i = 0; i < take * kChannels; ++i) {
			const float v = static_cast<float>(audio[i]) / 2147483648.0f;
			bucketMin_ = std::min(bucketMin_, v);
			bucketMax_ = std::max(bucketMax_, v);
			if (i % kChannels == kChannels - 1 && ++bucketFill_ == bucketFrames_) {
				flushBucket();
			}
		}
		result_.frames += take;
	}

	// After the audio: PLAY again stops the Piece, and its log is replayed into notes. Nothing here reaches the WAV.
	void readNotes() {
		recording_ = false;
		for (const char* line : {"button PLAY down", "wait 50", "button PLAY up"}) {
			if (!inject(line)) {
				failed_ = false; // the render stands; only the notes are missing
				result_.notesError = result_.error;
				result_.error.clear();
				return;
			}
		}
		const double stopFrom = engine_.virtualSeconds();
		while (engine_.transportPlaying() && engine_.virtualSeconds() - stopFrom < kStartLimitSeconds) {
			step();
		}
		const double stoppedAt = engine_.virtualSeconds();
		while (engine_.virtualSeconds() - stoppedAt < kSettleSeconds) {
			step();
		}
		const PieceNotesInfo notes = engine_.pieceNotes();
		if (!notes.ok) {
			result_.notesError = notes.error;
			log("no notes: " + notes.error);
			return;
		}
		result_.notesSource = "perform_log";
		for (const PieceNote& note : notes.notes) {
			if (note.seconds < request_.seconds) {
				result_.notes.push_back(note);
			}
		}
	}

	void flushBucket() {
		if (bucketFill_ == 0) {
			return;
		}
		result_.peaks.emplace_back(bucketMin_, bucketMax_);
		bucketMin_ = 1.0f;
		bucketMax_ = -1.0f;
		bucketFill_ = 0;
	}

	void finishResult() {
		result_.recipe = engine_.currentRecipe();
		result_.peakVoices = engine_.peakVoiceCount();
		result_.dmaOverruns = engine_.dmaOverruns() - overrunsAtStart_;
		for (const auto& [frame, event] : events_) {
			PieceSound sound;
			if (frame <= startFrame_ && parsePieceSound(event, result_.recipe, &sound)) {
				result_.sounds.push_back(sound);
				if (sound.source != "pick") {
					result_.warnings.push_back(sound);
				}
			}
			else if (frame <= startFrame_ && startsWith(event, "gen_sound_missing sounds=")) {
				result_.soundsMissing = std::atoi(event.c_str() + std::string_view("gen_sound_missing sounds=").size());
			}
			else if (startsWith(event, "gen_section ")) {
				// gen_section NAME OCCURRENCE clip_pos=N bar=N
				PieceSection section;
				char name[32] = {};
				int occurrence = 0;
				long clipPos = 0;
				long bar = 0;
				if (std::sscanf(event.c_str(), "gen_section %31s %d clip_pos=%ld bar=%ld", name, &occurrence, &clipPos,
				                &bar)
				    == 4) {
					section.name = name;
					section.occurrence = occurrence;
					section.bar = static_cast<int32_t>(bar);
					section.seconds = frame > startFrame_
					                      ? static_cast<double>(frame - startFrame_) / static_cast<double>(kSampleRate)
					                      : 0.0;
					if (section.seconds < request_.seconds) {
						result_.sections.push_back(section);
					}
				}
			}
		}
	}

	Engine& engine_;
	const PieceRequest& request_;
	const PieceCallbacks& cb_;
	PieceResult result_;
	std::vector<int32_t> chunk_;
	std::vector<std::pair<uint64_t, std::string>> events_; // frame the event arrived at, the event
	bool failed_ = false;
	bool entered_ = false;
	bool started_ = false;
	bool recording_ = false;          // from PLAY
	uint64_t recordFrom_ = 0;         // the global frame `pending_` starts at
	std::vector<int32_t> pending_;    // audio from PLAY until gen_start's frame is known
	uint64_t startFrame_ = 0;
	uint64_t overrunsAtStart_ = 0;
	uint64_t targetFrames_ = 0;
	uint64_t bucketFrames_ = 1;
	uint64_t bucketFill_ = 0;
	float bucketMin_ = 1.0f;
	float bucketMax_ = -1.0f;
};

void soundJson(std::string& out, const PieceSound* sound) {
	if (sound == nullptr) {
		out += "null";
		return;
	}
	out += "{\"source\": ";
	jsonString(out, sound->source);
	out += ", \"path\": ";
	jsonString(out, sound->path);
	out += "}";
}

} // namespace

std::vector<std::string> pieceEntryLines(std::string_view text) {
	std::vector<std::string> lines;
	while (!text.empty()) {
		const size_t nl = text.find('\n');
		const std::string_view line = trim(text.substr(0, nl));
		text = nl == std::string_view::npos ? std::string_view() : text.substr(nl + 1);
		if (!line.empty() && line.front() != '#') {
			lines.emplace_back(line);
		}
	}
	return lines;
}

bool writePieceXmlPicks(const PieceRequest& request,
                        const std::function<bool(std::string_view path, std::string_view xml, std::string* error)>& write,
                        std::string* error) {
	for (const PiecePick& pick : request.picks) {
		if (pick.xml.empty()) {
			continue;
		}
		const std::string path = pieceXmlPickPath(pick.index);
		std::string why;
		if (!write(path, pick.xml, &why)) {
			*error = "the XML pick for part " + std::to_string(pick.index) + " couldn't be written to " + path + ": " + why;
			return false;
		}
	}
	return true;
}

std::vector<std::string> pieceRecipeLines(const PieceRequest& request) {
	std::vector<std::string> lines;
	lines.push_back("next recipe genre " + request.genre);
	lines.push_back("next recipe seed " + std::to_string(request.seed));
	lines.push_back("next recipe entropy " + std::to_string(request.entropy.value_or(request.seed)));
	for (int32_t m = 0; m < kNumMacros; ++m) {
		if (request.macros[m]) {
			lines.push_back("next recipe macro " + std::to_string(m) + " " + std::to_string(*request.macros[m]));
		}
	}
	const std::pair<const char*, const std::optional<int32_t>*> numbers[] = {
	    {"tempo", &request.tempoHundredths}, {"key", &request.key}, {"scale", &request.scale}, {"swing", &request.swing}};
	for (const auto& [name, value] : numbers) {
		if (value->has_value()) {
			lines.push_back(std::string("next recipe ") + name + " " + std::to_string(**value));
		}
	}
	for (const PiecePick& pick : request.picks) {
		lines.push_back(std::string("next recipe ") + (pick.lane ? "lane " : "part ") + std::to_string(pick.index) + " "
		                + (pick.xml.empty() ? pick.path : pieceXmlPickPath(pick.index)));
	}
	return lines;
}

bool parsePieceSound(std::string_view event, const CurrentRecipeInfo& recipe, PieceSound* out) {
	constexpr std::string_view kPrefix = "gen_sound ";
	if (!startsWith(event, kPrefix)) {
		return false;
	}
	event.remove_prefix(kPrefix.size());
	for (const RecipePartPick& part : recipe.parts) {
		if (!startsWith(event, part.name) || event.size() <= part.name.size() || event[part.name.size()] != ' ') {
			continue;
		}
		std::string_view rest = event.substr(part.name.size() + 1);
		PieceSound sound;
		sound.part = part.index;
		sound.partName = part.name;
		if (part.lanes.empty()) {
			// gen_sound PART - SOURCE mode=M prio=P arp=A PATH porta=N vol=N
			if (!startsWith(rest, "- ")) {
				return false;
			}
			rest.remove_prefix(2);
		}
		else {
			// gen_sound PART LANE SOURCE mode=M prio=P PATH
			bool found = false;
			for (const RecipeLanePick& lane : part.lanes) {
				if (startsWith(rest, lane.name) && rest.size() > lane.name.size() && rest[lane.name.size()] == ' ') {
					sound.lane = lane.lane;
					sound.laneName = lane.name;
					rest.remove_prefix(lane.name.size() + 1);
					found = true;
					break;
				}
			}
			if (!found) {
				return false;
			}
		}
		const size_t sp = rest.find(' ');
		if (sp == std::string_view::npos) {
			return false;
		}
		sound.source = std::string(rest.substr(0, sp));
		rest.remove_prefix(sp + 1);
		// Skip the key=value fields before the path: mode, prio and (synths) arp.
		for (int fields = part.lanes.empty() ? 3 : 2; fields > 0; --fields) {
			const size_t next = rest.find(' ');
			if (next == std::string_view::npos || rest.substr(0, next).find('=') == std::string_view::npos) {
				return false;
			}
			rest.remove_prefix(next + 1);
		}
		if (part.lanes.empty()) {
			const size_t porta = rest.rfind(" porta=");
			if (porta == std::string_view::npos) {
				return false;
			}
			rest = rest.substr(0, porta);
		}
		sound.path = rest == "-" ? std::string() : std::string(rest);
		*out = std::move(sound);
		return true;
	}
	return false;
}

std::string pieceResultJson(const PieceRequest& request, const PieceResult& result) {
	auto playedFor = [&](int32_t part, int32_t lane) -> const PieceSound* {
		const PieceSound* found = nullptr;
		for (const PieceSound& s : result.sounds) {
			if (s.part == part && s.lane == lane) {
				found = &s; // the last one before gen_start
			}
		}
		return found;
	};
	const CurrentRecipeInfo& r = result.recipe;
	std::string o;
	o += "{\n  \"format\": 1,\n";
	o += "  \"request\": {\"genre\": ";
	jsonString(o, request.genre);
	o += ", \"seed\": " + std::to_string(request.seed);
	o += ", \"entropy\": " + std::to_string(request.entropy.value_or(request.seed));
	for (int32_t m = 0; m < kNumMacros; ++m) {
		if (request.macros[m]) {
			o += std::string(", \"") + kMacroNames[m] + "\": " + std::to_string(*request.macros[m]);
		}
	}
	if (request.tempoHundredths) {
		o += ", \"tempo\": " + fixed(*request.tempoHundredths / 100.0, 2);
	}
	const std::pair<const char*, const std::optional<int32_t>*> numbers[] = {
	    {"key", &request.key}, {"scale", &request.scale}, {"swing", &request.swing}};
	for (const auto& [name, value] : numbers) {
		if (value->has_value()) {
			o += std::string(", \"") + name + "\": " + std::to_string(**value);
		}
	}
	o += ", \"seconds\": " + fixed(request.seconds, 3) + ", \"picks\": [";
	for (size_t i = 0; i < request.picks.size(); ++i) {
		const PiecePick& p = request.picks[i];
		o += i ? ", " : "";
		o += std::string("{\"") + (p.lane ? "lane" : "part") + "\": " + std::to_string(p.index) + ", \"path\": ";
		jsonString(o, p.xml.empty() ? p.path : pieceXmlPickPath(p.index)); // an XML pick: where it was written
		o += "}";
	}
	o += "]},\n";

	o += "  \"recipe\": {\n    \"genre\": ";
	jsonString(o, r.genre);
	o += ",\n    \"seed\": " + std::to_string(r.seed);
	o += ",\n    \"tempo\": " + fixed(r.tempoHundredths / 100.0, 2);
	o += ",\n    \"key\": " + std::to_string(r.keyRoot) + ", \"key_name\": ";
	jsonString(o, r.keyRoot >= 0 && r.keyRoot < 12 ? kKeyNames[r.keyRoot] : "?");
	o += ",\n    \"scale\": " + std::to_string(r.scale) + ", \"scale_name\": ";
	jsonString(o, r.scaleName);
	o += ",\n    \"swing\": " + std::to_string(r.swing) + ", \"swing_interval\": " + std::to_string(r.swingInterval);
	o += ",\n    \"macros\": {";
	for (int32_t m = 0; m < kNumMacros; ++m) {
		o += m ? ", " : "";
		o += std::string("\"") + kMacroNames[m] + "\": " + std::to_string(r.macros[m]);
	}
	o += "},\n    \"parts\": [";
	for (size_t i = 0; i < r.parts.size(); ++i) {
		const RecipePartPick& part = r.parts[i];
		o += i ? ",\n      " : "\n      ";
		o += "{\"index\": " + std::to_string(part.index) + ", \"name\": ";
		jsonString(o, part.name);
		o += ", \"role\": ";
		jsonString(o, part.role);
		if (part.lanes.empty()) {
			o += ", \"pick\": ";
			jsonString(o, part.pick);
			o += ", \"played\": ";
			soundJson(o, playedFor(part.index, -1));
			o += "}";
			continue;
		}
		o += ", \"lanes\": [";
		for (size_t j = 0; j < part.lanes.size(); ++j) {
			const RecipeLanePick& lane = part.lanes[j];
			o += j ? ",\n        " : "\n        ";
			o += "{\"lane\": " + std::to_string(lane.lane) + ", \"name\": ";
			jsonString(o, lane.name);
			o += ", \"pick\": ";
			jsonString(o, lane.pick);
			o += ", \"played\": ";
			soundJson(o, playedFor(part.index, lane.lane));
			o += "}";
		}
		o += "]}";
	}
	o += "]\n  },\n";

	o += "  \"sections\": [";
	for (size_t i = 0; i < result.sections.size(); ++i) {
		const PieceSection& s = result.sections[i];
		o += i ? ",\n    " : "\n    ";
		o += "{\"name\": ";
		jsonString(o, s.name);
		o += ", \"occurrence\": " + std::to_string(s.occurrence) + ", \"bar\": " + std::to_string(s.bar)
		     + ", \"time_s\": " + fixed(s.seconds, 6) + "}";
	}
	o += result.sections.empty() ? "],\n" : "\n  ],\n";

	o += "  \"warnings\": [";
	for (size_t i = 0; i < result.warnings.size(); ++i) {
		const PieceSound& w = result.warnings[i];
		o += i ? ",\n    " : "\n    ";
		o += "{\"part\": " + std::to_string(w.part) + ", \"part_name\": ";
		jsonString(o, w.partName);
		if (w.lane >= 0) {
			o += ", \"lane\": " + std::to_string(w.lane) + ", \"lane_name\": ";
			jsonString(o, w.laneName);
		}
		o += ", \"source\": ";
		jsonString(o, w.source);
		o += ", \"path\": ";
		jsonString(o, w.path);
		o += "}";
	}
	o += result.warnings.empty() ? "],\n" : "\n  ],\n";
	o += "  \"sounds_missing\": " + std::to_string(result.soundsMissing) + ",\n";
	// Notes per Part and lane (spec §6.2), grouped by Part and lane: [seconds, length, pitch, velocity, tick, ticks].
	o += "  \"notes\": {\"source\": ";
	jsonString(o, result.notesSource);
	if (!result.notesError.empty()) {
		o += ", \"error\": ";
		jsonString(o, result.notesError);
	}
	o += ", \"ticks_per_beat\": " + std::to_string(kTicksPerBeat) + ", \"tracks\": [";
	for (size_t i = 0; i < result.notes.size();) {
		const int32_t part = result.notes[i].part;
		const int32_t lane = result.notes[i].lane;
		o += i ? ",\n    " : "\n    ";
		o += "{\"part\": " + std::to_string(part);
		if (lane >= 0) {
			o += ", \"lane\": " + std::to_string(lane);
		}
		o += ", \"notes\": [";
		for (bool first = true; i < result.notes.size() && result.notes[i].part == part && result.notes[i].lane == lane;
		     ++i, first = false) {
			const PieceNote& n = result.notes[i];
			o += first ? "[" : ", [";
			o += fixed(n.seconds, 6) + ", " + fixed(n.lengthSeconds, 6) + ", " + std::to_string(n.pitch) + ", "
			     + std::to_string(n.velocity) + ", " + std::to_string(n.tick) + ", " + std::to_string(n.lengthTicks) + "]";
		}
		o += "]}";
	}
	o += result.notes.empty() ? "]},\n" : "\n  ]},\n";
	o += "  \"peak_voices\": " + std::to_string(result.peakVoices) + ",\n";
	o += "  \"dma_overruns\": " + std::to_string(result.dmaOverruns) + ",\n";
	o += "  \"sample_rate\": " + std::to_string(kSampleRate) + ",\n";
	o += "  \"frames\": " + std::to_string(result.frames) + ",\n";
	o += "  \"duration_s\": " + fixed(static_cast<double>(result.frames) / kSampleRate, 6) + ",\n";
	o += "  \"play_virtual_seconds\": " + fixed(result.playVirtualSeconds, 6) + ",\n";
	o += "  \"peaks\": [";
	for (size_t i = 0; i < result.peaks.size(); ++i) {
		o += i % 8 ? ", " : (i ? ",\n    " : "\n    ");
		o += "[" + fixed(result.peaks[i].first, 4) + ", " + fixed(result.peaks[i].second, 4) + "]";
	}
	o += result.peaks.empty() ? "]\n" : "\n  ]\n";
	o += "}\n";
	return o;
}

PieceResult renderPiece(Engine& engine, const PieceRequest& request, const PieceCallbacks& callbacks) {
	PieceRun run(engine, request, callbacks);
	return run.run();
}

} // namespace deluge::engine::core
