// The agent verbs (E59, spec-v2 §14). See agent_cmd.h.
#include "cli/agent_cmd.h"

#include "cli/agent_values.h"
#include "cli/cli_util.h"
#include "cli/piece_cmd.h"
#include "core/engine.h"
#include "core/wav.h"
#include "roll/draw.h"
#include "roll/metrics.h"
#include "roll/roll.h"
#include "roll/templates.h"
#include "server/card_folder.h"

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <set>
#include <string>
#include <unistd.h>
#include <vector>

namespace core = deluge::engine::core;
namespace roll = deluge::engine::roll;
namespace card_folder = deluge::engine::server::card_folder;
namespace fs = std::filesystem;

namespace deluge::engine::cli {

namespace {

// The script's last release: render --metrics plays v1 §9.1's script, whose tail is 1.5 s (the playability script's
// with release_s 0.5: max(1.5, 0.5 + 1)).
constexpr double kScriptReleaseS = 0.5;

const char* gVerb = "";
bool gJson = false;
int gOut = -1; // the real stdout: the firmware's prints go to stderr

void emit(const std::string& text) {
	const int fd = gOut >= 0 ? gOut : STDOUT_FILENO;
	size_t done = 0;
	while (done < text.size()) {
		const ssize_t n = ::write(fd, text.data() + done, text.size() - done);
		if (n <= 0) {
			return;
		}
		done += static_cast<size_t>(n);
	}
}

int fail(int status, const std::string& error) {
	std::fprintf(stderr, "%s: %s\n", gVerb, error.c_str());
	if (gJson) {
		emit("{\"ok\": false, \"error\": " + jsonString(error) + "}\n");
	}
	return status;
}

struct Args {
	std::string card;
	std::string cache;
	std::string preset;
	std::string name;
	std::string out;
	std::string audio = "null";
	bool json = false;
	bool metrics = false;
	bool help = false;
	std::vector<std::string> positional;
	std::vector<std::string> cables;
};

// Parses the options `valued` and `flags` (and positional words when `positional`). False with why.
bool parseArgs(int argc, char** argv, std::set<std::string> valued, std::set<std::string> flags, bool positional,
               Args* a, std::string* error) {
	valued.insert({"--card", "--card-cache", "--audio"});
	flags.insert({"--json", "--help", "-h"});
	for (int i = 0; i < argc; ++i) {
		const std::string arg = argv[i];
		if (valued.contains(arg)) {
			if (i + 1 >= argc) {
				*error = arg + " requires a value";
				return false;
			}
			const std::string v = argv[++i];
			if (arg == "--card") {
				a->card = v;
			}
			else if (arg == "--card-cache") {
				a->cache = v;
			}
			else if (arg == "--audio") {
				a->audio = v;
			}
			else if (arg == "--preset") {
				a->preset = v;
			}
			else if (arg == "--name") {
				a->name = v;
			}
			else if (arg == "--out") {
				a->out = v;
			}
			else if (arg == "--cable") {
				a->cables.push_back(v);
			}
		}
		else if (flags.contains(arg)) {
			a->json = a->json || arg == "--json";
			a->metrics = a->metrics || arg == "--metrics";
			a->help = a->help || arg == "--help" || arg == "-h";
		}
		else if (positional && !arg.starts_with("--")) {
			a->positional.push_back(arg);
		}
		else {
			*error = "unknown option " + arg + " (deluge-engine --help lists the verbs)";
			return false;
		}
	}
	return true;
}

// Starts a verb: --json is known before anything can fail, and stdout is claimed so the firmware's prints go to
// stderr. False when stdout can't be claimed.
bool start(const char* verb, int argc, char** argv) {
	gVerb = verb;
	for (int i = 0; i < argc; ++i) {
		gJson = gJson || std::strcmp(argv[i], "--json") == 0;
	}
	gOut = claimStdoutForFrames();
	if (gOut < 0) {
		std::fprintf(stderr, "%s: cannot set up stdout\n", verb);
		return false;
	}
	return true;
}

// The checks every verb shares: a card folder, no audio device. Empty when they pass.
std::string commonProblem(const Args& a, bool needPreset) {
	if (a.card.empty()) {
		return "--card FOLDER is required";
	}
	std::error_code ec;
	if (!fs::is_directory(a.card, ec)) {
		return "--card " + a.card + " isn't a folder";
	}
	if (a.audio != "null") {
		return "an agent verb plays to no device: only --audio null (got '" + a.audio + "')";
	}
	if (needPreset && a.preset.empty()) {
		return "--preset CARDPATH is required (a preset's path on the card, e.g. SYNTHS/AGENT/NAME.XML)";
	}
	return "";
}

bool isKitPath(std::string_view path) {
	return card_folder::foldCase(std::string(path.substr(0, 5))) == "KITS/";
}

bool boot(core::Engine& engine, const Args& a, std::string* error) {
	core::Config cfg;
	cfg.cardFolder = a.card;
	cfg.cardCacheDir = a.cache;
	cfg.callbacks.onFreeze = [](std::string_view code, std::string_view loaded, std::string_view) {
		fail(1, "firmware freeze " + std::string(code) + " (loaded: " + std::string(loaded) + ")");
	};
	cfg.callbacks.onError = [](std::string_view msg) {
		std::fprintf(stderr, "%s: %.*s\n", gVerb, static_cast<int>(msg.size()), msg.data());
	};
	return engine.boot(cfg, error);
}

bool openPreset(core::Engine& engine, const std::string& preset, core::SoundState* state, std::string* error) {
	core::OpenSoundRequest request;
	request.path = preset;
	request.name = fs::path(preset).stem().string();
	request.sourcePath = preset;
	*state = engine.openSound(request);
	if (!state->ok) {
		*error = "can't open " + preset + ": " + state->error;
		return false;
	}
	return true;
}

const std::vector<core::OptionChoice>* choicesOf(const core::SoundState& state, const std::string& name) {
	for (const core::SettingOptions& o : state.options) {
		if (o.name == name) {
			return &o.choices;
		}
	}
	return nullptr;
}

std::string rawJson(const core::EditValue& v) {
	return v.isText ? jsonString(v.text) : std::to_string(v.number);
}

std::string settingJson(const core::SoundState& state, const core::SettingValue& s) {
	const bool kit = state.kind == "kit";
	const auto* choices = choicesOf(state, s.name);
	std::string out = "{\"name\": " + jsonString(s.name) + ", \"raw\": " + rawJson(s.value)
	                  + ", \"display\": " + jsonString(agent::shownText(s.name, kit, s.value, choices));
	for (const core::HiddenSetting& h : state.hidden) {
		if (h.name == s.name) {
			out += ", \"hidden\": " + jsonString(h.reason);
		}
	}
	if (choices != nullptr) {
		out += ", \"choices\": [";
		for (size_t i = 0; i < choices->size(); ++i) {
			const core::OptionChoice& c = (*choices)[i];
			out += std::string(i == 0 ? "" : ", ") + "{\"value\": " + jsonString(c.value.isText ? c.value.text
			                                                                                    : std::to_string(c.value.number))
			       + ", \"label\": " + jsonString(c.label) + "}";
		}
		out += "]";
	}
	return out + "}";
}

std::string cableJson(const core::CableValue& c) {
	std::string out = "{\"source\": " + jsonString(c.cable.source) + ", \"destination\": " + jsonString(c.cable.destination);
	if (!c.cable.depthOf.empty()) {
		out += ", \"depth_of\": " + jsonString(c.cable.depthOf);
	}
	return out + ", \"raw\": " + std::to_string(c.amount) + ", \"display\": " + jsonString(agent::cableShown(c.amount))
	       + ", \"polarity\": " + jsonString(c.polarity) + "}";
}

std::string cableName(const core::CableId& c) {
	return c.source + ":" + c.destination + (c.depthOf.empty() ? "" : ":" + c.depthOf);
}

// The Settings `get` and `set` deal in: what the preset stores (§15's try-unsaved values aren't in a preset).
bool inPreset(const core::SettingValue& s) {
	return !core::isTryUnsavedSetting(s.name);
}

// A `--name` against spec-v2 §6.1's rules, as the card path it saves to. Empty with `error` when it breaks one.
std::string namePath(std::string_view name, bool kit, std::string* error) {
	std::string n(name);
	if (n.size() >= 4 && card_folder::foldCase(n.substr(n.size() - 4)) == ".XML") {
		n.resize(n.size() - 4);
	}
	if (n.empty()) {
		*error = "--name NAME is required (the new file is " + std::string(kit ? agent::kKitFolder : agent::kSynthFolder)
		         + "NAME.XML)";
		return "";
	}
	if (n.find('/') != std::string::npos) {
		*error = "--name takes a name, not a path ('/' isn't allowed)";
		return "";
	}
	if (n.find_first_not_of(' ') == std::string::npos || n.back() == '.' || n.back() == ' ') {
		*error = "--name can't be blank or end in a dot or a space";
		return "";
	}
	const std::string path = std::string(kit ? agent::kKitFolder : agent::kSynthFolder) + n + ".XML";
	const std::string problem = card_folder::checkSavePath(path, kit);
	if (!problem.empty()) {
		*error = "--name: " + problem;
		return "";
	}
	return path;
}

std::string existsProblem(const std::string& cardFolder, const std::string& path) {
	const card_folder::Resolved r = card_folder::resolve(cardFolder, path);
	if (!r.ok) {
		return "can't save " + path + ": " + r.error;
	}
	if (r.exists) {
		return "exists: " + r.path + " (an agent never overwrites a file: pick another --name)";
	}
	return "";
}

// Writes the open sound with the firmware's writer and copies it out to `path`. False with why.
bool writeOut(core::Engine& engine, const std::string& cardFolder, const std::string& path, std::string* error) {
	std::string xml;
	if (!engine.writeSound(agent::kOverlayPath, &xml, error)) {
		*error = "the writer failed: " + *error;
		return false;
	}
	if (!agent::saveNew(cardFolder, path, xml, error)) {
		return false;
	}
	std::fprintf(stderr, "%s: wrote %s (%zu bytes)\n", gVerb, path.c_str(), xml.size());
	return true;
}

// Parses `SOURCE:DEST[:DEPTH_OF]=AMOUNT[:unipolar|:bipolar]` up to the amount's value, which needs no sound. False
// with why.
bool parseCable(const std::string& text, core::CableValue* out, std::string* amountText, std::string* error) {
	const size_t eq = text.find('=');
	const std::string usage = "--cable takes SOURCE:DEST[:DEPTH_OF]=AMOUNT[:unipolar|:bipolar], not '" + text + "'";
	if (eq == std::string::npos) {
		*error = usage;
		return false;
	}
	const std::string id = text.substr(0, eq);
	std::string amount = text.substr(eq + 1);
	const size_t c1 = id.find(':');
	if (c1 == std::string::npos || c1 == 0 || c1 + 1 >= id.size()) {
		*error = usage;
		return false;
	}
	out->cable.source = id.substr(0, c1);
	const std::string rest = id.substr(c1 + 1);
	const size_t c2 = rest.find(':');
	out->cable.destination = rest.substr(0, c2);
	out->cable.depthOf = c2 == std::string::npos ? "" : rest.substr(c2 + 1);
	if (out->cable.destination.empty() || (c2 != std::string::npos && out->cable.depthOf.empty())) {
		*error = usage;
		return false;
	}
	for (const char* polarity : {"unipolar", "bipolar"}) {
		const std::string suffix = std::string(":") + polarity;
		if (amount.size() > suffix.size() && amount.ends_with(suffix)) {
			out->polarity = polarity;
			amount.resize(amount.size() - suffix.size());
		}
	}
	*amountText = amount;
	return true;
}

} // namespace

namespace agent {

std::string savePath(const std::string& cardFolder, std::string_view name, bool kit, std::string* error) {
	const std::string path = namePath(name, kit, error);
	if (path.empty()) {
		return "";
	}
	*error = existsProblem(cardFolder, path);
	return error->empty() ? path : "";
}

bool saveNew(const std::string& cardFolder, const std::string& path, const std::string& bytes, std::string* error) {
	const card_folder::Saved saved = card_folder::save(cardFolder, path, bytes, false);
	if (!saved.ok) {
		*error = saved.error == "exists" ? "exists: " + path + " (an agent never overwrites a file: pick another --name)"
		                                 : "can't write " + path + ": " + saved.error;
		return false;
	}
	return true;
}

} // namespace agent

void printAgentUsage() {
	std::fprintf(stderr,
	             "  Agent verbs (spec-v2 14): each boots on the card image, plays to no device (--audio null only),\n"
	             "  and writes only new files under SYNTHS/AGENT/ and KITS/AGENT/ (never an overwrite: a name that\n"
	             "  exists, in any case, fails). --json: one JSON object on stdout, \"ok\" true, or false with \"error\".\n"
	             "  Exit 0 done, 1 failed, 2 usage, 70 a firmware freeze (with --json, its JSON first). Each also\n"
	             "  takes --card-cache DIR.\n"
	             "  deluge-engine templates --card FOLDER [--json]\n"
	             "      the roll templates: id, name, kind, areas, ranges (display values), cables, caps, sample picks\n"
	             "  deluge-engine roll --card FOLDER --template ID [--roll N] [--area A --from CARDPATH] --name NAME\n"
	             "                     [--json]\n"
	             "      the agent form: rolls into SYNTHS/AGENT/NAME.XML (KITS/AGENT/ for the kit template)\n"
	             "  deluge-engine get --card FOLDER --preset CARDPATH [NAME ...] [--json]\n"
	             "      every Setting (or the named ones) and every cable: raw and display values, hidden, choices\n"
	             "  deluge-engine set --card FOLDER --preset CARDPATH --name NAME [SETTING=VALUE ...]\n"
	             "                    [--cable SOURCE:DEST[:DEPTH_OF]=AMOUNT[:unipolar|:bipolar] ...] [--json]\n"
	             "      the edits through the editor's code, saved as SYNTHS/AGENT/NAME.XML (KITS/AGENT/ for a Kit).\n"
	             "      VALUE as the Deluge shows it (a number, a choice's label or stored value, Off), or raw:N;\n"
	             "      AMOUNT -50 to 50 (two decimals), or raw:N; 0 deletes the cable. A refused item writes nothing.\n"
	             "  deluge-engine save-as --card FOLDER --preset CARDPATH --name NAME [--json]\n"
	             "      a copy by the firmware's writer into the matching AGENT/ folder\n"
	             "  deluge-engine render --card FOLDER --preset CARDPATH --metrics [--out WAV] [--json]\n"
	             "      plays v1 9.1's note script (a Kit: each drum) and prints level, peak, third-octave spectrum and\n"
	             "      envelope per note; a WAV only with --out, which must be outside the card folder\n");
}

int cmdTemplates(int argc, char** argv) {
	if (!start("templates", argc, argv)) {
		return 1;
	}
	Args a;
	std::string error;
	if (!parseArgs(argc, argv, {}, {}, false, &a, &error)) {
		return fail(2, error);
	}
	if (a.help) {
		printAgentUsage();
		return 0;
	}
	if (const std::string p = commonProblem(a, false); !p.empty()) {
		return fail(2, p);
	}
	const std::vector<std::string> files = roll::cardSampleFiles(a.card);
	auto shownSpan = [](std::span<const roll::Choice> c, bool span) {
		if (span && !c.empty()) {
			return "\"from\": " + jsonString(c.front().shown) + ", \"to\": " + jsonString(c.back().shown);
		}
		std::string out = "\"choices\": [";
		for (size_t i = 0; i < c.size(); ++i) {
			out += std::string(i == 0 ? "" : ", ") + jsonString(c[i].shown);
		}
		return out + "]";
	};
	std::string json = "{\"ok\": true, \"templates\": [";
	std::string text;
	bool firstTemplate = true;
	for (const roll::Template& t : roll::templates()) {
		const std::vector<std::string> areas = roll::templateAreas(t);
		json += std::string(firstTemplate ? "" : ", ") + "{\"id\": " + jsonString(t.id) + ", \"name\": "
		        + jsonString(t.name) + ", \"kind\": " + jsonString(t.kind) + ", \"areas\": [";
		std::string areaText;
		for (size_t i = 0; i < areas.size(); ++i) {
			json += std::string(i == 0 ? "" : ", ") + jsonString(areas[i]);
			areaText += (i == 0 ? "" : ", ") + areas[i];
		}
		json += "], \"rms_db\": " + jsonNumber(t.rmsDb) + ", \"release_s\": " + jsonNumber(t.releaseS) + ", \"ranges\": [";
		for (size_t i = 0; i < t.ranges.size(); ++i) {
			const roll::RangeEntry& r = t.ranges[i];
			json += std::string(i == 0 ? "" : ", ") + "{\"name\": " + jsonString(r.name) + ", \"area\": "
			        + jsonString(r.area) + ", " + shownSpan(r.choices, r.span) + "}";
		}
		json += "], \"cables\": {\"count\": [" + std::to_string(t.cableMin) + ", " + std::to_string(t.cableMax)
		        + "], \"from\": [";
		for (size_t i = 0; i < t.cables.size(); ++i) {
			const roll::CableEntry& c = t.cables[i];
			json += std::string(i == 0 ? "" : ", ") + "{\"source\": " + jsonString(c.source) + ", \"destination\": "
			        + jsonString(c.destination) + ", " + shownSpan(c.amounts, true) + "}";
		}
		json += "]}, \"caps\": [";
		for (size_t i = 0; i < t.caps.size(); ++i) {
			json += std::string(i == 0 ? "" : ", ") + "{\"name\": " + jsonString(t.caps[i].name)
			        + ", \"max\": " + jsonString(t.caps[i].shown) + "}";
		}
		json += "], \"samples\": [";
		const auto picks = roll::pickLists(t, files);
		for (size_t i = 0; i < t.samples.size(); ++i) {
			const size_t found = i < picks.size() ? picks[i].size() : 0;
			json += std::string(i == 0 ? "" : ", ") + "{\"name\": " + jsonString(t.samples[i].name) + ", \"word\": "
			        + jsonString(t.samples[i].word) + ", \"area\": " + jsonString(t.samples[i].area)
			        + ", \"files\": " + std::to_string(found) + "}";
		}
		json += "]}";
		firstTemplate = false;
		text += std::string(t.id) + "\t" + t.name + "\t" + t.kind + "\t" + std::to_string(t.ranges.size())
		        + " ranges\tareas: " + (areaText.empty() ? "none" : areaText) + "\n";
	}
	emit(a.json ? json + "]}\n" : text);
	return 0;
}

int cmdGet(int argc, char** argv) {
	if (!start("get", argc, argv)) {
		return 1;
	}
	Args a;
	std::string error;
	if (!parseArgs(argc, argv, {"--preset"}, {}, true, &a, &error)) {
		return fail(2, error);
	}
	if (a.help) {
		printAgentUsage();
		return 0;
	}
	if (const std::string p = commonProblem(a, true); !p.empty()) {
		return fail(2, p);
	}
	core::Engine engine;
	core::SoundState state;
	if (!boot(engine, a, &error) || !openPreset(engine, a.preset, &state, &error)) {
		return fail(1, error);
	}
	std::vector<const core::SettingValue*> chosen;
	for (const std::string& name : a.positional) {
		auto it = std::find_if(state.values.begin(), state.values.end(),
		                       [&](const core::SettingValue& s) { return s.name == name && inPreset(s); });
		if (it == state.values.end()) {
			return fail(1, name + ": not a Setting this sound stores (get without names lists them)");
		}
		chosen.push_back(&*it);
	}
	if (a.positional.empty()) {
		for (const core::SettingValue& s : state.values) {
			if (inPreset(s)) {
				chosen.push_back(&s);
			}
		}
	}
	const bool kit = state.kind == "kit";
	std::string json = "{\"ok\": true, \"path\": " + jsonString(a.preset) + ", \"name\": " + jsonString(state.name)
	                   + ", \"kind\": " + jsonString(state.kind) + ", \"drums\": [";
	std::string text = "# " + a.preset + " (" + state.kind + ")\n";
	for (size_t i = 0; i < state.drums.size(); ++i) {
		const core::DrumInfo& d = state.drums[i];
		json += std::string(i == 0 ? "" : ", ") + "{\"index\": " + std::to_string(i) + ", \"name\": " + jsonString(d.name)
		        + ", \"kind\": " + jsonString(d.kind) + ", \"sample\": " + jsonString(d.samplePath) + "}";
		text += "drum " + std::to_string(i) + " " + d.name + " (" + d.kind + ")"
		        + (d.samplePath.empty() ? "" : " " + d.samplePath) + "\n";
	}
	json += "], \"settings\": [";
	for (size_t i = 0; i < chosen.size(); ++i) {
		json += std::string(i == 0 ? "" : ", ") + settingJson(state, *chosen[i]);
		const core::SettingValue& s = *chosen[i];
		text += s.name + " = " + agent::shownText(s.name, kit, s.value, choicesOf(state, s.name)) + " (raw "
		        + (s.value.isText ? s.value.text : std::to_string(s.value.number)) + ")\n";
	}
	json += "], \"cables\": [";
	for (size_t i = 0; i < state.cables.size(); ++i) {
		const core::CableValue& c = state.cables[i];
		json += std::string(i == 0 ? "" : ", ") + cableJson(c);
		text += "cable " + cableName(c.cable) + " = " + agent::cableShown(c.amount) + " (raw " + std::to_string(c.amount)
		        + ", " + c.polarity + ")\n";
	}
	json += "], \"warnings\": [";
	for (size_t i = 0; i < state.warnings.size(); ++i) {
		json += std::string(i == 0 ? "" : ", ") + jsonString(state.warnings[i]);
	}
	emit(a.json ? json + "]}\n" : text);
	return 0;
}

int cmdSet(int argc, char** argv) {
	if (!start("set", argc, argv)) {
		return 1;
	}
	Args a;
	std::string error;
	if (!parseArgs(argc, argv, {"--preset", "--name", "--cable"}, {}, true, &a, &error)) {
		return fail(2, error);
	}
	if (a.help) {
		printAgentUsage();
		return 0;
	}
	if (const std::string p = commonProblem(a, true); !p.empty()) {
		return fail(2, p);
	}
	std::string path = namePath(a.name, isKitPath(a.preset), &error);
	if (path.empty()) {
		return fail(2, error);
	}
	std::vector<std::pair<std::string, std::string>> items;
	for (const std::string& item : a.positional) {
		const size_t eq = item.find('=');
		if (eq == std::string::npos || eq == 0) {
			return fail(2, "Setting edits are NAME=VALUE, not '" + item + "'");
		}
		const std::string name = item.substr(0, eq);
		if (std::any_of(items.begin(), items.end(), [&](const auto& i) { return i.first == name; })) {
			return fail(2, name + " is named twice: give each Setting once");
		}
		items.emplace_back(name, item.substr(eq + 1));
	}
	core::EditRequest request;
	request.drag = true; // at once: the writer would finish a ramp anyway
	std::vector<std::string> amounts;
	for (const std::string& text : a.cables) {
		core::CableValue cable;
		std::string amount;
		if (!parseCable(text, &cable, &amount, &error)) {
			return fail(2, error);
		}
		if (std::any_of(request.cables.begin(), request.cables.end(),
		                [&](const core::CableValue& c) { return c.cable == cable.cable; })) {
			return fail(2, "the cable " + cableName(cable.cable) + " is named twice: give each cable once");
		}
		request.cables.push_back(cable);
		amounts.push_back(amount);
	}
	if (const std::string p = existsProblem(a.card, path); !p.empty()) {
		return fail(1, p);
	}

	core::Engine engine;
	core::SoundState before;
	if (!boot(engine, a, &error) || !openPreset(engine, a.preset, &before, &error)) {
		return fail(1, error);
	}
	const bool kit = before.kind == "kit";
	if (kit != isKitPath(a.preset)) {
		path = agent::savePath(a.card, a.name, kit, &error);
		if (path.empty()) {
			return fail(1, error);
		}
	}
	// A display value that shows as the current one keeps the stored value (the menu's steps don't hold every stored
	// value), so get's own text sets nothing: get -> set round trips byte-identically. raw:N is always taken as given.
	std::vector<std::string> problems;
	for (const auto& [name, value] : items) {
		core::SettingValue s;
		s.name = name;
		const auto* choices = choicesOf(before, name);
		auto current = std::find_if(before.values.begin(), before.values.end(),
		                            [&](const core::SettingValue& v) { return v.name == name; });
		const bool raw = value.starts_with("raw:");
		const std::string currentShown =
		    current != before.values.end() ? agent::shownText(name, kit, current->value, choices) : "";
		if (!raw && current != before.values.end() && value == currentShown && agent::knownSetting(name, kit)
		    && !core::isTryUnsavedSetting(name)) {
			s.value = current->value;
		}
		else if (!agent::parseShown(name, kit, value, choices, &s.value, &error)) {
			problems.push_back(error);
			continue;
		}
		else if (!raw && current != before.values.end() && agent::shownText(name, kit, s.value, choices) == currentShown) {
			s.value = current->value;
		}
		request.settings.push_back(std::move(s));
	}
	for (size_t i = 0; i < request.cables.size(); ++i) {
		core::CableValue& c = request.cables[i];
		if (!agent::parseCableAmount(amounts[i], &c.amount, &error)) {
			problems.push_back(cableName(c.cable) + ": " + error);
			continue;
		}
		auto current = std::find_if(before.cables.begin(), before.cables.end(),
		                            [&](const core::CableValue& v) { return v.cable == c.cable; });
		if (!amounts[i].starts_with("raw:") && current != before.cables.end()
		    && agent::cableShown(c.amount) == agent::cableShown(current->amount)) {
			c.amount = current->amount;
		}
	}
	if (!problems.empty()) {
		std::string all;
		for (const std::string& p : problems) {
			all += (all.empty() ? "" : "; ") + p;
		}
		return fail(1, "nothing written: " + all);
	}
	const core::EditResult result = engine.edit(request);
	if (!result.ok) {
		return fail(1, "nothing written: the Engine didn't run the edit: " + result.error);
	}
	if (!result.errors.empty()) {
		std::string all;
		for (const core::EditError& e : result.errors) {
			all += (all.empty() ? "" : "; ") + e.name + ": " + e.message;
		}
		return fail(1, "nothing written: the editor refused " + all);
	}
	if (!writeOut(engine, a.card, path, &error)) {
		return fail(1, error);
	}
	const core::SoundState after = engine.soundState();
	std::string json = "{\"ok\": true, \"path\": " + jsonString(path) + ", \"from\": " + jsonString(a.preset)
	                   + ", \"changes\": [";
	std::string text = "wrote " + path + "\n";
	for (size_t i = 0; i < result.changes.size(); ++i) {
		const core::SettingChange& c = result.changes[i];
		const auto* choices = choicesOf(after, c.name);
		const std::string oldShown = agent::shownText(c.name, kit, c.oldValue, choices);
		const std::string newShown = agent::shownText(c.name, kit, c.newValue, choices);
		json += std::string(i == 0 ? "" : ", ") + "{\"name\": " + jsonString(c.name) + ", \"old\": {\"raw\": "
		        + rawJson(c.oldValue) + ", \"display\": " + jsonString(oldShown) + "}, \"new\": {\"raw\": "
		        + rawJson(c.newValue) + ", \"display\": " + jsonString(newShown) + "}}";
		text += c.name + ": " + oldShown + " -> " + newShown + "\n";
	}
	json += "], \"cables\": [";
	for (size_t i = 0; i < result.cableChanges.size(); ++i) {
		const core::CableId& id = result.cableChanges[i].cable;
		auto it = std::find_if(after.cables.begin(), after.cables.end(),
		                       [&](const core::CableValue& c) { return c.cable == id; });
		std::string one;
		if (it != after.cables.end()) {
			one = cableJson(*it);
			text += "cable " + cableName(id) + " = " + agent::cableShown(it->amount) + " (" + it->polarity + ")\n";
		}
		else {
			one = "{\"source\": " + jsonString(id.source) + ", \"destination\": " + jsonString(id.destination)
			      + (id.depthOf.empty() ? "" : ", \"depth_of\": " + jsonString(id.depthOf)) + ", \"deleted\": true}";
			text += "cable " + cableName(id) + " deleted\n";
		}
		json += std::string(i == 0 ? "" : ", ") + one;
	}
	emit(a.json ? json + "]}\n" : text);
	return 0;
}

int cmdSaveAs(int argc, char** argv) {
	if (!start("save-as", argc, argv)) {
		return 1;
	}
	Args a;
	std::string error;
	if (!parseArgs(argc, argv, {"--preset", "--name"}, {}, false, &a, &error)) {
		return fail(2, error);
	}
	if (a.help) {
		printAgentUsage();
		return 0;
	}
	if (const std::string p = commonProblem(a, true); !p.empty()) {
		return fail(2, p);
	}
	std::string path = namePath(a.name, isKitPath(a.preset), &error);
	if (path.empty()) {
		return fail(2, error);
	}
	if (const std::string p = existsProblem(a.card, path); !p.empty()) {
		return fail(1, p);
	}
	core::Engine engine;
	core::SoundState state;
	if (!boot(engine, a, &error) || !openPreset(engine, a.preset, &state, &error)) {
		return fail(1, error);
	}
	const bool kit = state.kind == "kit";
	if (kit != isKitPath(a.preset)) {
		path = agent::savePath(a.card, a.name, kit, &error);
		if (path.empty()) {
			return fail(1, error);
		}
	}
	if (!writeOut(engine, a.card, path, &error)) {
		return fail(1, error);
	}
	emit(a.json ? "{\"ok\": true, \"path\": " + jsonString(path) + ", \"from\": " + jsonString(a.preset) + "}\n"
	            : "wrote " + path + "\n");
	return 0;
}

int cmdRenderMetrics(int argc, char** argv) {
	if (!start("render", argc, argv)) {
		return 1;
	}
	Args a;
	std::string error;
	if (!parseArgs(argc, argv, {"--preset", "--out"}, {"--metrics"}, false, &a, &error)) {
		return fail(2, "--metrics: " + error + "; it plays the v1 9.1 note script itself");
	}
	if (a.help) {
		printAgentUsage();
		return 0;
	}
	if (const std::string p = commonProblem(a, true); !p.empty()) {
		return fail(2, p);
	}
	if (!a.out.empty()) {
		if (insideFolder(a.card, a.out, &error)) {
			return fail(2, "--out must be outside the card folder: " + a.out);
		}
		if (!error.empty()) {
			return fail(2, error);
		}
	}
	core::Engine engine;
	core::SoundState state;
	if (!boot(engine, a, &error) || !openPreset(engine, a.preset, &state, &error)) {
		return fail(1, error);
	}
	const bool kit = state.kind == "kit";
	const roll::PlayScript script =
	    kit ? roll::kitPlayabilityScript(state.drums.size(), kScriptReleaseS) : roll::playabilityScript(kScriptReleaseS);
	const std::vector<int32_t> audio = roll::playScript(engine, script, {});
	const roll::Metrics m = roll::measure(script, audio.data(), script.frames);
	const std::vector<roll::NoteMetrics> notes = roll::measureNotes(script, audio.data(), script.frames);
	if (!a.out.empty() && !core::writeWav24(a.out, audio.data(), script.frames, core::kSampleRate, &error)) {
		return fail(1, error);
	}
	const double rate = core::kSampleRate;
	std::string json = "{\"ok\": true, \"path\": " + jsonString(a.preset) + ", \"kind\": " + jsonString(state.kind)
	                   + ", \"seconds\": " + jsonNumber(static_cast<double>(script.frames) / rate, 3)
	                   + ", \"metrics\": {\"peak_dbfs\": " + jsonNumber(m.peakDbfs) + ", \"rms_dbfs\": "
	                   + jsonNumber(m.rmsDbfs) + ", \"min_note_rms_dbfs\": " + jsonNumber(m.minNoteRmsDbfs)
	                   + ", \"tail_rms_dbfs\": " + jsonNumber(m.tailRmsDbfs) + "}, \"notes\": [";
	char line[256];
	std::snprintf(line, sizeof line, "peak %.2f dBFS, rms %.2f dBFS, quietest note %.2f dBFS, tail %.2f dBFS\n",
	              m.peakDbfs, m.rmsDbfs, m.minNoteRmsDbfs, m.tailRmsDbfs);
	std::string text = line;
	for (size_t i = 0; i < notes.size(); ++i) {
		const roll::NoteMetrics& n = notes[i];
		std::string pitches;
		for (size_t p = 0; p < n.pitches.size(); ++p) {
			pitches += (p == 0 ? "" : ", ") + std::to_string(n.pitches[p]);
		}
		json += std::string(i == 0 ? "" : ", ") + "{\"pitches\": [" + pitches + "], \"on_s\": "
		        + jsonNumber(static_cast<double>(n.on) / rate, 4) + ", \"off_s\": "
		        + jsonNumber(static_cast<double>(n.off) / rate, 4) + ", \"on_frame\": " + std::to_string(n.on)
		        + ", \"off_frame\": " + std::to_string(n.off) + ", \"end_frame\": " + std::to_string(n.end)
		        + ", \"level_dbfs\": " + jsonNumber(n.levelDbfs) + ", \"peak_dbfs\": " + jsonNumber(n.peakDbfs)
		        + ", \"attack_s\": " + jsonNumber(n.attackS, 3) + ", \"release_s\": "
		        + (n.hasRelease ? jsonNumber(n.releaseS, 3) : "null") + ", \"bands\": [";
		std::string bandText;
		for (size_t b = 0; b < n.bands.size(); ++b) {
			json += std::string(b == 0 ? "" : ", ") + "{\"hz\": " + jsonNumber(n.bands[b].hz, 1) + ", \"db\": "
			        + (n.bands[b].judged ? jsonNumber(n.bands[b].db, 3) : "null") + "}";
			if (n.bands[b].judged) {
				bandText += " " + jsonNumber(n.bands[b].hz, 0) + ":" + jsonNumber(n.bands[b].db, 1);
			}
		}
		json += "], \"envelope_dbfs\": [";
		for (size_t e = 0; e < n.envelopeDbfs.size(); ++e) {
			json += std::string(e == 0 ? "" : ", ") + jsonNumber(n.envelopeDbfs[e], 2);
		}
		json += "]}";
		std::snprintf(line, sizeof line, "note [%s] at %.3f s: level %.2f dBFS, peak %.2f dBFS, attack %.3f s, ",
		              pitches.c_str(), static_cast<double>(n.on) / rate, n.levelDbfs, n.peakDbfs, n.attackS);
		text += line;
		text += n.hasRelease ? "release " + jsonNumber(n.releaseS, 3) + " s" : std::string("release n/a");
		text += "\n  third octaves (Hz:dB):" + bandText + "\n";
	}
	if (!a.out.empty()) {
		text += "wrote " + a.out + "\n";
	}
	emit(a.json ? json + "]}\n" : text);
	return 0;
}

} // namespace deluge::engine::cli
