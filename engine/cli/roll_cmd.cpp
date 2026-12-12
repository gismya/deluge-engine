// `deluge-engine roll`, the worker form (E49, spec-v2 §8.3): a Starting sound from a built-in template.
#include "cli/roll_cmd.h"

#include "cli/agent_cmd.h"
#include "cli/cli_util.h"
#include "cli/piece_cmd.h"
#include "cli/worker_frames.h"
#include "core/engine.h"
#include "roll/roll.h"
#include "server/card_folder.h"
#include "server/roll_messages.h"

#include <cerrno>
#include <chrono>
#include <cinttypes>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <random>
#include <string>
#include <thread>
#include <unistd.h>

namespace core = deluge::engine::core;
namespace roll = deluge::engine::roll;
namespace server = deluge::engine::server;
namespace fs = std::filesystem;

namespace deluge::engine::cli {

namespace {

// Worker mode (`--frames ID`): RollDone or RollFailed as a protocol frame on stdout, and a Heartbeat now and then so
// serve doesn't take a long roll for a hang.
WorkerFrames gFrames("roll", server::rollFailedMessage);
int gJsonFd = -1; // --json without --frames: the real stdout, for a freeze's JSON (the freeze handler then exits 70)

void alive() {
	gFrames.throttled(server::rollAliveMessage);
}

std::string jsonValue(const core::EditValue& v) {
	return v.isText ? jsonString(v.text) : std::to_string(v.number);
}

// --json (spec-v2 §8.3 step 5): the template, the Roll number, the draws it took, the drawn values and the metrics;
// for an area roll the area and its edit (`area_edit`, as RollDone's: Settings by name, cables with amount 0 deleted).
// The agent form (E59) adds `path`, the card path it wrote.
std::string resultJson(const roll::Template& t, uint32_t rollNumber, const std::string& area, const roll::RollResult& r,
                       const std::string& path) {
	std::string out = "{" + (path.empty() ? std::string() : "\"path\": " + jsonString(path) + ", ")
	                  + "\"template\": " + jsonString(t.id) + ", \"roll_number\": " + std::to_string(rollNumber)
	                  + ", \"ok\": " + (r.ok ? "true" : "false") + ", \"draws\": " + std::to_string(r.draws);
	if (!r.ok) {
		out += ", \"error\": " + jsonString(r.error);
		if (!r.mostFailed.empty()) {
			out += ", \"most_failed\": " + jsonString(r.mostFailed);
		}
	}
	out += ", \"metrics\": {\"peak_dbfs\": " + jsonNumber(r.metrics.peakDbfs)
	       + ", \"rms_dbfs\": " + jsonNumber(r.metrics.rmsDbfs)
	       + ", \"min_note_rms_dbfs\": " + jsonNumber(r.metrics.minNoteRmsDbfs)
	       + ", \"tail_rms_dbfs\": " + jsonNumber(r.metrics.tailRmsDbfs) + "}";
	out += ", \"failures\": {";
	bool first = true;
	for (const auto& [rule, n] : r.failures) {
		out += (first ? "" : ", ") + jsonString(rule) + ": " + std::to_string(n);
		first = false;
	}
	out += "}";
	if (!area.empty()) {
		out += ", \"area\": " + jsonString(area);
		if (r.ok) {
			out += ", \"area_edit\": {\"settings\": [";
			bool firstEdit = true;
			for (const core::SettingValue& s : r.areaEdit.settings) {
				out += std::string(firstEdit ? "" : ", ") + "{\"name\": " + jsonString(s.name)
				       + ", \"value\": " + jsonValue(s.value) + "}";
				firstEdit = false;
			}
			out += "], \"cables\": [";
			firstEdit = true;
			for (const core::CableValue& c : r.areaEdit.cables) {
				out += std::string(firstEdit ? "" : ", ") + "{\"source\": " + jsonString(c.cable.source)
				       + ", \"destination\": " + jsonString(c.cable.destination)
				       + ", \"amount\": " + std::to_string(c.amount) + "}";
				firstEdit = false;
			}
			out += "]}";
		}
	}
	if (t.isKit()) {
		out += ", \"left_out\": [";
		for (size_t i = 0; i < r.leftOut.size(); ++i) {
			out += (i == 0 ? "" : ", ") + jsonString(r.leftOut[i]);
		}
		out += "]";
	}
	out += ", \"settings\": [";
	first = true;
	for (const roll::DrawnSetting& s : r.draw.settings) {
		out += std::string(first ? "" : ", ") + "{\"name\": " + jsonString(s.name) + ", \"area\": "
		       + jsonString(s.area) + ", \"shown\": " + jsonString(s.shown) + ", \"value\": " + jsonValue(s.value)
		       + ", \"applied\": " + (s.applied ? "true" : "false") + "}";
		first = false;
	}
	out += "], \"cables\": [";
	first = true;
	for (const roll::DrawnCable& c : r.draw.cables) {
		out += std::string(first ? "" : ", ") + "{\"source\": " + jsonString(c.cable.source) + ", \"destination\": "
		       + jsonString(c.cable.destination) + ", \"shown\": " + jsonString(c.shown)
		       + ", \"amount\": " + std::to_string(c.amount) + "}";
		first = false;
	}
	return out + "]}\n";
}

bool writeFile(const std::string& path, const std::string& bytes, std::string* error) {
	const std::string part = path + ".part";
	std::FILE* f = std::fopen(part.c_str(), "wb");
	if (f == nullptr) {
		*error = "cannot write " + part + ": " + std::strerror(errno);
		return false;
	}
	const bool ok = std::fwrite(bytes.data(), 1, bytes.size(), f) == bytes.size();
	if (std::fclose(f) != 0 || !ok || std::rename(part.c_str(), path.c_str()) != 0) {
		*error = "cannot write " + path + ": " + std::strerror(errno);
		::unlink(part.c_str());
		return false;
	}
	return true;
}

bool readFile(const std::string& path, std::string* bytes, std::string* error) {
	std::FILE* f = std::fopen(path.c_str(), "rb");
	if (f == nullptr) {
		*error = "cannot read --base " + path + ": " + std::strerror(errno);
		return false;
	}
	char buf[65536];
	size_t n = 0;
	while ((n = std::fread(buf, 1, sizeof buf, f)) > 0) {
		bytes->append(buf, n);
	}
	const bool ok = std::ferror(f) == 0;
	std::fclose(f);
	if (!ok) {
		*error = "cannot read --base " + path;
	}
	return ok;
}

bool parseRollNumber(const char* s, uint32_t* out) {
	if (s == nullptr || *s == '\0' || *s == '-' || *s == '+') {
		return false;
	}
	char* end = nullptr;
	errno = 0;
	const unsigned long long v = std::strtoull(s, &end, 10);
	if (errno != 0 || *end != '\0' || v > 0xFFFFFFFFull) {
		return false;
	}
	*out = static_cast<uint32_t>(v);
	return true;
}

} // namespace

void printRollUsage() {
	std::fprintf(stderr,
	             "  deluge-engine roll --card FOLDER --template ID [--roll N] [--area A --base FILE] --out FILE.XML\n"
	             "                     [--json] [--card-cache DIR] [--frames ID] [--audio null]\n"
	             "  deluge-engine roll --card FOLDER --template ID [--roll N] [--area A --from CARDPATH] --name NAME\n"
	             "                     [--json] [--card-cache DIR] [--audio null]\n"
	             "      the agent form (E59, spec-v2 14): writes only the new file SYNTHS/AGENT/NAME.XML (KITS/AGENT/\n"
	             "      for a Kit template; a name that exists in any case fails); --from: the area roll's base, a\n"
	             "      preset on the card. A call uses one form.\n"
	             "      a Starting sound from a built-in template (spec-v2 8.3): its ranges drawn through the editor,\n"
	             "      the playability rules checked on a render, drawn again on a failure (at most 20 draws).\n"
	             "      --roll N: the Roll number (0..4294967295; without it a random one, reported). --out: a host\n"
	             "      path outside the card folder. --json: the template, Roll number, draws, values and metrics on\n"
	             "      stdout. --frames ID: a roll worker for serve (RollDone or RollFailed as a frame; --out optional).\n"
	             "      --area A --base FILE: an area roll (spec-v2 8.5): only area A (oscillators, filter, envelopes,\n"
	             "      modulation or fx) drawn again on the preset FILE, the rest kept; --json and RollDone give the edit\n"
	             "      that makes it from FILE (area_edit).\n"
	             "      Templates: ");
	bool first = true;
	for (const roll::Template& t : roll::templates()) {
		std::fprintf(stderr, "%s%s", first ? "" : ", ", t.id);
		first = false;
	}
	std::fprintf(stderr, ". Test options: --test-freeze-at S (freeze with code TEST at S virtual seconds),\n"
	             "      --test-stall-at S (stop making progress at S virtual seconds),\n"
	             "      --test-fail-rule RULE (every draw fails RULE: peak, rms, sound or silence)\n");
}

int cmdRoll(int argc, char** argv) {
	std::string cardFolder;
	std::string cardCacheDir;
	std::string templateId;
	std::string outPath;
	std::string frameId;
	std::string area;
	std::string basePath;
	std::string agentName;
	std::string fromPath;
	bool json = false;
	bool haveRoll = false;
	uint32_t rollNumber = 0;
	double freezeAt = -1.0;
	double stallAt = -1.0;
	std::string failRule;
	std::string audioDevice = "null";
	// --json known before anything can fail (as agent_cmd's start()), so an agent's usage error is a JSON object too.
	bool wantsJson = false;
	bool wantsFrames = false;
	for (int i = 0; i < argc; ++i) {
		wantsJson = wantsJson || std::strcmp(argv[i], "--json") == 0;
		wantsFrames = wantsFrames || std::strcmp(argv[i], "--frames") == 0;
	}
	auto early = [&](const std::string& error) {
		std::fprintf(stderr, "roll: %s\n", error.c_str());
		if (wantsJson && !wantsFrames) {
			std::printf("{\"ok\": false, \"error\": %s}\n", jsonString(error).c_str());
			std::fflush(stdout);
		}
		return 2;
	};

	for (int i = 0; i < argc; ++i) {
		const std::string arg = argv[i];
		auto value = [&]() -> const char* {
			if (i + 1 >= argc) {
				return nullptr;
			}
			return argv[++i];
		};
		const bool valued = arg == "--card" || arg == "--card-cache" || arg == "--template" || arg == "--out"
		                    || arg == "--frames" || arg == "--roll" || arg == "--test-freeze-at"
		                    || arg == "--test-stall-at" || arg == "--test-fail-rule" || arg == "--audio"
		                    || arg == "--area" || arg == "--base" || arg == "--name" || arg == "--from";
		const char* v = valued ? value() : nullptr;
		if (valued && v == nullptr) {
			return early(arg + " requires a value");
		}
		if (arg == "--card") {
			cardFolder = v;
		}
		else if (arg == "--card-cache") {
			cardCacheDir = v;
		}
		else if (arg == "--template") {
			templateId = v;
		}
		else if (arg == "--out") {
			outPath = v;
		}
		else if (arg == "--frames") {
			frameId = v;
		}
		else if (arg == "--area") {
			area = v;
		}
		else if (arg == "--base") {
			basePath = v;
		}
		else if (arg == "--name") {
			agentName = v;
		}
		else if (arg == "--from") {
			fromPath = v;
		}
		else if (arg == "--roll") {
			if (!parseRollNumber(v, &rollNumber)) {
				return early("--roll takes a whole number 0..4294967295");
			}
			haveRoll = true;
		}
		else if (arg == "--test-freeze-at" || arg == "--test-stall-at") {
			char* end = nullptr;
			double& at = arg == "--test-freeze-at" ? freezeAt : stallAt;
			at = std::strtod(v, &end);
			if (end == v || *end != '\0' || !std::isfinite(at) || at < 0.0) {
				return early("invalid " + arg + " value");
			}
		}
		else if (arg == "--test-fail-rule") {
			failRule = v;
			if (failRule != "peak" && failRule != "rms" && failRule != "sound" && failRule != "silence") {
				return early("--test-fail-rule takes peak, rms, sound or silence");
			}
		}
		else if (arg == "--audio") {
			audioDevice = v;
		}
		else if (arg == "--json") {
			json = true;
		}
		else if (arg == "--help" || arg == "-h") {
			printRollUsage();
			return 0;
		}
		else {
			return early("unknown option: " + arg);
		}
	}

	if (audioDevice != "null") {
		return early("a roll renders offline: only --audio null (got '" + audioDevice + "')");
	}
	const bool frames = !frameId.empty();
	// In worker mode every way out is a frame; open them before anything can fail.
	if (frames && !gFrames.open(frameId)) {
		std::fprintf(stderr, "roll: cannot set up the frames on stdout\n");
		return 1;
	}
	auto failWith = [&](int status, const std::string& error) {
		std::fprintf(stderr, "roll: %s\n", error.c_str());
		gFrames.failed(error);
		if (json && !frames) {
			std::printf("{\"ok\": false, \"error\": %s}\n", jsonString(error).c_str());
			std::fflush(stdout);
		}
		return status;
	};
	auto usage = [&](const std::string& error) { return failWith(2, error); };
	const bool agentForm = !agentName.empty() || !fromPath.empty();
	if (agentForm && (!outPath.empty() || !basePath.empty() || frames)) {
		return usage("a call uses one form: --name [--area A --from CARDPATH] (the agent form) or --out [--area A "
		             "--base FILE] (the worker form)");
	}
	if (cardFolder.empty()) {
		return usage("--card FOLDER is required");
	}
	const roll::Template* tmpl = roll::findTemplate(templateId);
	if (tmpl == nullptr) {
		return usage("unknown --template '" + templateId + "' (deluge-engine roll --help lists them)");
	}
	if (outPath.empty() && !frames && !agentForm) {
		return usage("--out FILE.XML (the worker form) or --name NAME (the agent form) is required");
	}
	if (!agentForm && area.empty() != basePath.empty()) {
		return usage("--area and --base go together: an area roll draws area A again on the preset FILE");
	}
	if (agentForm && area.empty() != fromPath.empty()) {
		return usage("--area and --from go together: an area roll draws area A again on the card's preset CARDPATH");
	}
	std::string agentPath;
	if (agentForm) {
		std::string error;
		agentPath = agent::savePath(cardFolder, agentName, tmpl->isKit(), &error);
		if (agentPath.empty()) {
			return failWith(error.starts_with("exists:") ? 1 : 2, error);
		}
	}
	std::string baseXml;
	if (!area.empty() && agentForm) {
		const std::string problem = roll::areaProblem(*tmpl, area);
		if (!problem.empty()) {
			return usage(problem);
		}
		const server::card_folder::Resolved from = server::card_folder::resolve(cardFolder, fromPath);
		if (!from.ok || !from.isFile) {
			return usage("--from " + fromPath + " isn't a preset on the card" + (from.ok ? "" : ": " + from.error));
		}
		std::string readError;
		if (!server::card_folder::readFile(cardFolder, from.path, 16u << 20, &baseXml, &readError) || baseXml.empty()) {
			return usage("can't read --from " + fromPath + (readError.empty() ? ": empty" : ": " + readError));
		}
	}
	else if (!area.empty()) {
		const std::string problem = roll::areaProblem(*tmpl, area);
		if (!problem.empty()) {
			return usage(problem);
		}
		std::string readError;
		if (!readFile(basePath, &baseXml, &readError)) {
			return usage(readError);
		}
		if (baseXml.empty()) {
			return usage("--base " + basePath + " is empty");
		}
	}
	if (!outPath.empty()) {
		std::string resolveError;
		if (insideFolder(cardFolder, outPath, &resolveError)) {
			return usage("--out must be outside the card folder: " + outPath);
		}
		if (!resolveError.empty()) {
			return usage(resolveError);
		}
	}
	if (!haveRoll) {
		rollNumber = std::random_device{}();
	}
	std::fprintf(stderr, "roll: template %s, Roll number %" PRIu32 "%s%s\n", tmpl->id, rollNumber,
	             area.empty() ? "" : ", area ", area.c_str());

	// JSON goes to the real stdout; the firmware's prints go to stderr from here on.
	int jsonFd = -1;
	if (json && !frames) {
		jsonFd = claimStdoutForFrames();
		if (jsonFd < 0) {
			std::fprintf(stderr, "roll: cannot set up stdout for --json\n");
			return 1;
		}
	}

	core::Engine engine;
	core::Config cfg;
	cfg.cardFolder = cardFolder;
	cfg.cardCacheDir = cardCacheDir;
	gJsonFd = jsonFd;
	cfg.callbacks.onFreeze = [](std::string_view code, std::string_view loaded, std::string_view) {
		const std::string error = "firmware freeze " + std::string(code) + " (loaded: " + std::string(loaded) + ")";
		gFrames.failed(error, std::string(code));
		if (gJsonFd >= 0) {
			const std::string text = "{\"ok\": false, \"error\": " + jsonString(error) + "}\n";
			if (::write(gJsonFd, text.data(), text.size()) < 0) {
				std::fprintf(stderr, "roll: writing the JSON failed\n");
			}
		}
	};
	cfg.callbacks.onError = [](std::string_view msg) {
		std::fprintf(stderr, "roll: %.*s\n", static_cast<int>(msg.size()), msg.data());
	};
	cfg.onCardProgress = [](uint32_t, uint32_t) { alive(); };
	std::string bootError;
	if (!engine.boot(cfg, &bootError)) {
		std::fprintf(stderr, "roll: %s\n", bootError.c_str());
		gFrames.failed(bootError);
		return 1;
	}

	roll::RollOptions options;
	options.tmpl = tmpl;
	options.rollNumber = rollNumber;
	options.testFailRule = failRule;
	options.area = area;
	options.baseXml = std::move(baseXml);
	if (!tmpl->samples.empty()) {
		options.cardFiles = roll::cardSampleFiles(cardFolder); // spec-v2 §13.7: the card's files to pick from
	}
	options.onProgress = [&engine, freezeAt, stallAt] {
		if (stallAt >= 0.0 && engine.virtualSeconds() >= stallAt) {
			std::fprintf(stderr, "roll: --test-stall-at: stalling at %.3f s virtual\n", engine.virtualSeconds());
			for (;;) {
				std::this_thread::sleep_for(std::chrono::seconds(1));
			}
		}
		alive();
		if (freezeAt >= 0.0 && engine.virtualSeconds() >= freezeAt) {
			core::Engine::freeze("TEST");
		}
	};
	const roll::RollResult result = roll::rollSound(engine, options);
	for (size_t i = 0; i < result.tries.size(); ++i) {
		const roll::DrawTry& d = result.tries[i];
		std::string failed;
		for (const std::string& rule : d.failed) {
			failed += " " + rule;
		}
		std::string values;
		for (const roll::DrawnSetting& s : d.draw.settings) {
			values += " " + s.name + "=" + s.shown + (s.applied ? "" : "(hidden)");
		}
		for (const roll::DrawnCable& c : d.draw.cables) {
			values += " " + c.cable.source + "->" + c.cable.destination + "=" + c.shown;
		}
		std::fprintf(stderr, "roll: draw %zu: peak %.2f, rms %.2f, quietest note %.2f, tail %.2f dBFS:%s\n", i + 1,
		             d.metrics.peakDbfs, d.metrics.rmsDbfs, d.metrics.minNoteRmsDbfs, d.metrics.tailRmsDbfs,
		             failed.empty() ? " passed" : failed.c_str());
		std::fprintf(stderr, "roll: draw %zu values:%s\n", i + 1, values.c_str());
	}
	std::fprintf(stderr,
	             "roll: %s after %u draw(s): peak %.2f dBFS, rms %.2f dBFS, quietest note %.2f dBFS, tail %.2f dBFS\n",
	             result.ok ? "passed" : "failed", result.draws, result.metrics.peakDbfs, result.metrics.rmsDbfs,
	             result.metrics.minNoteRmsDbfs, result.metrics.tailRmsDbfs);
	std::string saveError;
	if (result.ok && agentForm) {
		if (agent::saveNew(cardFolder, agentPath, result.xml, &saveError)) {
			std::fprintf(stderr, "roll: wrote %s (%zu bytes)\n", agentPath.c_str(), result.xml.size());
		}
	}
	if (jsonFd >= 0) {
		roll::RollResult shown = result;
		if (!saveError.empty()) {
			shown.ok = false;
			shown.error = saveError;
		}
		const std::string text = resultJson(*tmpl, rollNumber, area, shown, result.ok && saveError.empty() ? agentPath : "");
		if (::write(jsonFd, text.data(), text.size()) != static_cast<ssize_t>(text.size())) {
			std::fprintf(stderr, "roll: writing the JSON failed\n");
		}
	}
	if (!result.ok) {
		std::fprintf(stderr, "roll: %s\n", result.error.c_str());
		gFrames.failed(result.error);
		return 1;
	}
	if (!saveError.empty()) {
		std::fprintf(stderr, "roll: %s\n", saveError.c_str());
		return 1;
	}
	if (!outPath.empty()) {
		std::string error;
		if (!writeFile(outPath, result.xml, &error)) {
			std::fprintf(stderr, "roll: %s\n", error.c_str());
			gFrames.failed(error);
			return 1;
		}
		std::fprintf(stderr, "roll: wrote %s (%zu bytes)\n", outPath.c_str(), result.xml.size());
	}
	if (frames) {
		gFrames.send(server::rollDoneMessage(frameId, tmpl->id, rollNumber, result.xml, result.draws, result.metrics,
		                                     area.empty() ? nullptr : &result.areaEdit));
	}
	return 0;
}

} // namespace deluge::engine::cli
