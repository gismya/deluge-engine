// `deluge-engine list` (E15, spec §6.3, §7.4): the short-lived helper `serve` starts for SetCard. It builds or
// refreshes the card image (CardStatus progress frames), boots the firmware on it, and writes the card's Catalog and
// the genres with their Parts, lanes and Palettes as protocol frames on stdout. On failure: a CardStatus error frame,
// exit 1.
#include "cli/piece_cmd.h"

#include "core/engine.h"
#include "proto/engine.pb.h"
#include "server/framing.h"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <string>
#include <system_error>
#include <vector>

namespace core = deluge::engine::core;
namespace server = deluge::engine::server;
namespace proto = deluge::engine::proto;
namespace fs = std::filesystem;

namespace deluge::engine::cli {

namespace {

std::string lower(std::string s) {
	std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
	return s;
}

// Every preset (or song) under the card's `top` folder (SYNTHS, KITS or SONGS, any case), subfolders too, as card
// paths in case-insensitive order. Hidden files and folders are skipped, as the card image skips them.
std::vector<proto::PresetEntry> presets(const fs::path& card, const std::string& top) {
	std::vector<proto::PresetEntry> out;
	std::error_code ec;
	for (const fs::directory_entry& entry : fs::directory_iterator(card, ec)) {
		const std::string name = entry.path().filename().string();
		if (lower(name) != lower(top) || !entry.is_directory(ec)) {
			continue;
		}
		auto it = fs::recursive_directory_iterator(entry.path(), fs::directory_options::skip_permission_denied, ec);
		for (; !ec && it != fs::recursive_directory_iterator(); it.increment(ec)) {
			const std::string file = it->path().filename().string();
			if (!file.empty() && file.front() == '.') {
				if (it->is_directory(ec)) {
					it.disable_recursion_pending();
				}
				continue;
			}
			if (!it->is_regular_file(ec) || lower(it->path().extension().string()) != ".xml") {
				continue;
			}
			proto::PresetEntry preset;
			preset.set_path(fs::relative(it->path(), card, ec).generic_string());
			preset.set_name(it->path().stem().string());
			out.push_back(std::move(preset));
		}
	}
	std::sort(out.begin(), out.end(), [](const proto::PresetEntry& a, const proto::PresetEntry& b) {
		return lower(a.path()) < lower(b.path());
	});
	return out;
}

void fill(proto::GenreInfo* info, const core::GenreListing& genre) {
	auto palette = [](auto* entries, const std::vector<core::PaletteSound>& sounds) {
		for (const core::PaletteSound& sound : sounds) {
			proto::PaletteEntry* e = entries->Add();
			e->set_path(sound.path);
			e->set_weight(sound.weight);
		}
	};
	info->set_id(genre.name);
	info->set_name(genre.displayName);
	for (const core::GenrePartListing& part : genre.parts) {
		proto::PartInfo* p = info->add_parts();
		p->set_index(static_cast<uint32_t>(part.index));
		p->set_name(part.name);
		p->set_role(part.role);
		palette(p->mutable_palette(), part.palette);
		for (const core::GenreLaneListing& lane : part.lanes) {
			proto::LaneInfo* l = p->add_lanes();
			l->set_index(static_cast<uint32_t>(lane.lane));
			l->set_name(lane.name);
			palette(l->mutable_palette(), lane.palette);
		}
	}
}

} // namespace

void printListUsage() {
	std::fprintf(stderr,
	             "  deluge-engine list --card FOLDER [--card-cache DIR] [--lane-rolls N] [--text]\n"
	             "      the card's Catalog and the genres with their Palettes (spec 6.3) as protocol frames on stdout\n"
	             "      (CardStatus progress while the image builds); --text prints them as protobuf text instead\n");
}

int cmdList(int argc, char** argv) {
	std::string cardFolder;
	std::string cardCacheDir;
	int32_t laneRolls = core::kDefaultLaneRolls;
	bool text = false;
	for (int i = 0; i < argc; ++i) {
		const std::string arg = argv[i];
		if (arg == "--text") {
			text = true;
			continue;
		}
		if (arg == "--help" || arg == "-h") {
			printListUsage();
			return 0;
		}
		if ((arg != "--card" && arg != "--card-cache" && arg != "--lane-rolls") || i + 1 >= argc) {
			std::fprintf(stderr, "list: unknown option or missing value: %s\n", arg.c_str());
			return 2;
		}
		const std::string v = argv[++i];
		if (arg == "--card") {
			cardFolder = v;
		}
		else if (arg == "--card-cache") {
			cardCacheDir = v;
		}
		else {
			char* end = nullptr;
			const long n = std::strtol(v.c_str(), &end, 10);
			if (*end != '\0' || n < 1 || n > 100000) {
				std::fprintf(stderr, "list: --lane-rolls takes 1 to 100000\n");
				return 2;
			}
			laneRolls = static_cast<int32_t>(n);
		}
	}
	if (cardFolder.empty()) {
		std::fprintf(stderr, "list: --card FOLDER is required\n");
		return 2;
	}

	const int out = text ? -1 : claimStdoutForFrames();
	if (!text && out < 0) {
		std::fprintf(stderr, "list: cannot set up the frame output: %s\n", std::strerror(errno));
		return 1;
	}
	auto send = [&](const proto::FromEngine& msg) {
		if (text) {
			std::printf("%s\n", server::formatTrace(msg).c_str());
		}
		else {
			server::writeProtoFrame(out, msg);
		}
	};
	auto fail = [&](const std::string& why) {
		std::fprintf(stderr, "list: %s\n", why.c_str());
		proto::FromEngine msg;
		msg.mutable_card_status()->mutable_error()->set_text(why);
		send(msg);
		return 1;
	};

	std::error_code ec;
	if (!fs::is_directory(cardFolder, ec)) {
		return fail("the card folder " + cardFolder + " isn't a folder");
	}
	core::Engine engine;
	core::Config cfg;
	cfg.cardFolder = cardFolder;
	cfg.cardCacheDir = cardCacheDir;
	std::chrono::steady_clock::time_point lastProgress{};
	cfg.onCardProgress = [&](uint32_t done, uint32_t total) {
		// At most 20 a second, and always the last.
		const auto now = std::chrono::steady_clock::now();
		if (done != total && now - lastProgress < std::chrono::milliseconds(50)) {
			return;
		}
		lastProgress = now;
		proto::FromEngine msg;
		proto::CardProgress* progress = msg.mutable_card_status()->mutable_progress();
		progress->set_done(done);
		progress->set_total(total);
		send(msg);
	};
	std::string error;
	if (!engine.boot(cfg, &error)) {
		return fail(error);
	}

	proto::FromEngine catalog;
	for (proto::PresetEntry& p : presets(cardFolder, "SYNTHS")) {
		*catalog.mutable_catalog()->add_synths() = std::move(p);
	}
	for (proto::PresetEntry& p : presets(cardFolder, "KITS")) {
		*catalog.mutable_catalog()->add_kits() = std::move(p);
	}
	for (proto::PresetEntry& p : presets(cardFolder, "SONGS")) { // the FX songs (E36)
		*catalog.mutable_catalog()->add_songs() = std::move(p);
	}

	std::vector<core::GenreListing> listings;
	if (!engine.genres(&listings, &error, laneRolls)) {
		return fail(error);
	}
	proto::FromEngine genres;
	for (const core::GenreListing& genre : listings) {
		fill(genres.mutable_genres()->add_genres(), genre);
	}
	send(catalog);
	send(genres);
	std::fprintf(stderr, "list: %d synths, %d kits, %d songs, %d genres\n", catalog.catalog().synths_size(),
	             catalog.catalog().kits_size(), catalog.catalog().songs_size(), genres.genres().genres_size());
	return 0;
}

} // namespace deluge::engine::cli
