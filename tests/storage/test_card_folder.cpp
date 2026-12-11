// Writing to the card folder (E45, spec-v2 §2, §6.1, §6.3): SaveSound's path rules, names found without case as FAT
// does, the `exists` guard, saving through a temporary file and a rename, and never touching a file that isn't the
// save's. Every test works in a temporary folder it makes itself.
//
//   test_card_folder TMP          TMP: a temporary folder on the usual volume
//   test_card_folder --fat DIR    DIR: an empty folder on a mounted FAT volume (an MS-DOS card: no RENAME_EXCL)
#include "server/card_folder.h"

#include <cerrno>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <set>
#include <string>
#include <sys/stat.h>
#include <unistd.h>

namespace cf = deluge::engine::server::card_folder;
namespace fs = std::filesystem;

namespace {

int gFailures = 0;

void check(bool cond, const char* expr, int line, const std::string& detail = {}) {
	if (!cond) {
		++gFailures;
		std::fprintf(stderr, "FAIL line %d: %s%s%s%s\n", line, expr, detail.empty() ? "" : " (", detail.c_str(),
		             detail.empty() ? "" : ")");
	}
}
#define CHECK(expr) check((expr), #expr, __LINE__)
#define CHECK_MSG(expr, msg) check((expr), #expr, __LINE__, (msg))

void writeFile(const fs::path& path, const std::string& text) {
	fs::create_directories(path.parent_path());
	std::ofstream out(path, std::ios::binary | std::ios::trunc);
	out << text;
}

std::string readFile(const fs::path& path) {
	std::ifstream in(path, std::ios::binary);
	return std::string(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
}

// Every file under `root`, relative, with its bytes.
std::set<std::pair<std::string, std::string>> snapshot(const fs::path& root) {
	std::set<std::pair<std::string, std::string>> out;
	for (const auto& e : fs::recursive_directory_iterator(root)) {
		if (e.is_regular_file()) {
			out.insert({fs::relative(e.path(), root).string(), readFile(e.path())});
		}
	}
	return out;
}

bool anyTempFile(const fs::path& root) {
	for (const auto& e : fs::recursive_directory_iterator(root)) {
		if (e.path().filename().string().rfind(cf::kTempPrefix, 0) == 0) {
			return true;
		}
	}
	return false;
}

// Whether the folder compares names with case (a case-sensitive APFS volume); most Macs' don't.
bool caseSensitive(const fs::path& dir) {
	writeFile(dir / "case-probe", "x");
	const bool sensitive = !fs::exists(dir / "CASE-PROBE");
	fs::remove(dir / "case-probe");
	return sensitive;
}

void testPathRules() {
	CHECK(cf::checkSavePath("SYNTHS/My Bass.XML").empty());
	CHECK(cf::checkSavePath("SYNTHS/AGENT/Deep/My Bass 2.XML").empty());
	CHECK(cf::checkSavePath("synths/lower.xml").empty()); // FAT ignores case
	CHECK(cf::checkSavePath("SYNTHS/Ünïcödé.XML").empty());
	CHECK(cf::checkSavePath(std::string("SYNTHS/") + std::string(96, 'a') + ".XML").empty()); // 100 characters
	// 100 characters of two bytes each: characters, not bytes, count.
	std::string twoByte;
	for (int i = 0; i < 96; ++i) {
		twoByte += "é";
	}
	CHECK(cf::checkSavePath("SYNTHS/" + twoByte + ".XML").empty());

	// Each rule refuses.
	CHECK(!cf::checkSavePath("").empty());
	CHECK(!cf::checkSavePath("KITS/A.XML").empty());
	// A Kit is saved under KITS/ (E52), with the same rules, and never under SYNTHS/.
	CHECK(cf::checkSavePath("KITS/A.XML", true).empty());
	CHECK(cf::checkSavePath("kits/Deep/My Kit 2.XML", true).empty());
	CHECK(!cf::checkSavePath("SYNTHS/A.XML", true).empty());
	CHECK(!cf::checkSavePath("KITS/../A.XML", true).empty());
	CHECK(!cf::checkSavePath("KITS/A.WAV", true).empty());
	CHECK(!cf::checkSavePath("SONGS/A.XML").empty());
	CHECK(!cf::checkSavePath("A.XML").empty());
	CHECK(!cf::checkSavePath("/SYNTHS/A.XML").empty());
	CHECK(!cf::checkSavePath("SYNTHS").empty());
	CHECK(!cf::checkSavePath("SYNTHS/").empty());
	CHECK(!cf::checkSavePath("SYNTHSX/A.XML").empty());
	CHECK(!cf::checkSavePath("SYNTHS/A.TXT").empty());
	CHECK(!cf::checkSavePath("SYNTHS/A").empty());
	CHECK(!cf::checkSavePath("SYNTHS/.XML").empty());
	CHECK(!cf::checkSavePath("SYNTHS/A.XML.BAK").empty());
	CHECK(!cf::checkSavePath("SYNTHS/../A.XML").empty());
	CHECK(!cf::checkSavePath("SYNTHS/X/../../A.XML").empty());
	CHECK(!cf::checkSavePath("SYNTHS/../../etc/A.XML").empty());
	CHECK(!cf::checkSavePath("SYNTHS//A.XML").empty());
	for (const char* bad : {"\\", ":", "*", "?", "\"", "<", ">", "|"}) {
		CHECK_MSG(!cf::checkSavePath(std::string("SYNTHS/A") + bad + "B.XML").empty(), bad);
		CHECK_MSG(!cf::checkSavePath(std::string("SYNTHS/F") + bad + "/A.XML").empty(), bad);
	}
	for (char c : {'\x01', '\t', '\n', '\x1f', '\x7f'}) {
		CHECK_MSG(!cf::checkSavePath(std::string("SYNTHS/A") + c + "B.XML").empty(), std::to_string(c));
	}
	CHECK(!cf::checkSavePath(std::string("SYNTHS/A") + '\0' + "B.XML").empty());
	CHECK(!cf::checkSavePath(std::string("SYNTHS/") + std::string(97, 'a') + ".XML").empty()); // 101 characters
	CHECK(!cf::checkSavePath("SYNTHS/" + twoByte + "é.XML").empty());
	CHECK(!cf::checkSavePath("SYNTHS/._engine-save-1.XML").empty()); // a dot name never reaches the card image
	CHECK(!cf::checkSavePath("SYNTHS/.hidden/A.XML").empty());
	CHECK(cf::checkSavePath("SYNTHS/A .XML").empty());           // a space inside is fine
	CHECK(!cf::checkSavePath("SYNTHS/A.XML ").empty());          // FAT drops a trailing space
	CHECK(!cf::checkSavePath("SYNTHS/F./A.XML").empty());        // ... and a trailing dot
}

void testResolve(const fs::path& tmp) {
	const fs::path card = tmp / "resolve";
	writeFile(card / "SYNTHS/Agent/Bass.XML", "bass");
	const std::string folder = card.string();

	cf::Resolved r = cf::resolve(folder, "synths/AGENT/bass.xml");
	CHECK(r.ok && r.exists && r.isFile);
	CHECK_MSG(r.path == "SYNTHS/Agent/Bass.XML", r.path);
	r = cf::resolve(folder, "/SYNTHS/agent/New/Lead.XML");
	CHECK(r.ok && !r.exists);
	CHECK_MSG(r.path == "SYNTHS/Agent/New/Lead.XML", r.path);
	r = cf::resolve(folder, "SYNTHS/AGENT");
	CHECK(r.ok && r.exists && !r.isFile);
	CHECK(!cf::resolve(folder, "SYNTHS/../x").ok);
	CHECK(!cf::resolve(folder, "../outside").ok);
	CHECK(!cf::resolve(folder, "SYNTHS/./Agent").ok);
	CHECK(!cf::resolve(folder, "").ok);
	CHECK(!cf::resolve(folder, "SYNTHS/Agent/Bass.XML/X.XML").ok); // a file isn't a folder

	cf::Stamp stamp;
	CHECK(cf::statFile(folder, "SYNTHS/Agent/Bass.XML", &stamp) && stamp.size == 4 && stamp.mtimeNs > 0);
	CHECK(!cf::statFile(folder, "SYNTHS/Agent", &stamp));
	std::string bytes;
	std::string error;
	CHECK(cf::readFile(folder, "SYNTHS/Agent/Bass.XML", 100, &bytes, &error) && bytes == "bass");
	CHECK(!cf::readFile(folder, "SYNTHS/Agent/Bass.XML", 3, &bytes, &error) && error.find("bigger") != std::string::npos);
}

void testSave(const fs::path& tmp) {
	const fs::path card = tmp / "save";
	writeFile(card / "SYNTHS/Theirs.XML", "theirs");
	writeFile(card / "SYNTHS/Folder.XML/inside.txt", "a folder named like a preset");
	writeFile(card / "SAMPLES/keep.wav", "keep");
	const std::string folder = card.string();

	// A new file, in a folder it makes.
	cf::Saved s = cf::save(folder, "SYNTHS/AGENT/Mine.XML", "<sound/>", false);
	CHECK_MSG(s.ok, s.error);
	CHECK(s.path == "SYNTHS/AGENT/Mine.XML");
	CHECK(readFile(card / "SYNTHS/AGENT/Mine.XML") == "<sound/>");
	cf::Stamp stamp;
	CHECK(cf::statFile(folder, s.path, &stamp) && stamp == s.stamp && stamp.size == 8);

	// Not the user's file: without overwrite it is refused, in any case, and nothing in the card changes.
	const auto before = snapshot(card);
	for (const char* path : {"SYNTHS/Theirs.XML", "SYNTHS/THEIRS.XML", "synths/theirs.xml", "SYNTHS/agent/MINE.xml"}) {
		s = cf::save(folder, path, "overwritten!", false);
		CHECK_MSG(!s.ok && s.error == "exists", std::string(path) + ": " + s.error);
	}
	CHECK(snapshot(card) == before);
	CHECK(!anyTempFile(card));

	// A folder is never replaced, with overwrite or without.
	s = cf::save(folder, "SYNTHS/folder.xml", "x", true);
	CHECK_MSG(!s.ok && s.error.find("isn't a file") != std::string::npos, s.error);
	CHECK(snapshot(card) == before);

	// With overwrite it replaces the file, keeping the name it has.
	s = cf::save(folder, "synths/THEIRS.xml", "<sound v=2/>", true);
	CHECK_MSG(s.ok, s.error);
	CHECK_MSG(s.path == "SYNTHS/Theirs.XML", s.path);
	CHECK(readFile(card / "SYNTHS/Theirs.XML") == "<sound v=2/>");
	size_t theirs = 0;
	for (const auto& e : fs::directory_iterator(card / "SYNTHS")) {
		theirs += cf::foldCase(e.path().filename().string()) == "THEIRS.XML" ? 1 : 0;
	}
	CHECK(theirs == 1);
	CHECK(readFile(card / "SAMPLES/keep.wav") == "keep");
	CHECK(!anyTempFile(card));

	// A second save of a new name without overwrite finds the first one's file.
	s = cf::save(folder, "SYNTHS/Race.XML", "first", false);
	CHECK(s.ok);
	s = cf::save(folder, "SYNTHS/Race.XML", "second", false);
	CHECK(!s.ok && s.error == "exists");
	CHECK(readFile(card / "SYNTHS/Race.XML") == "first");

	// A path that leaves the card is refused before anything is written.
	const auto beforeBad = snapshot(tmp);
	s = cf::save(folder, "SYNTHS/../../escaped.XML", "x", true);
	CHECK(!s.ok);
	CHECK(snapshot(tmp) == beforeBad);
	CHECK(!fs::exists(tmp / "escaped.XML"));

	// A save that can't write leaves no temporary file and the old file as it was.
	writeFile(card / "SYNTHS/RO/Locked.XML", "locked");
	fs::permissions(card / "SYNTHS/RO", fs::perms::owner_read | fs::perms::owner_exec);
	s = cf::save(folder, "SYNTHS/RO/Locked.XML", "new", true);
	if (::geteuid() != 0) {
		CHECK(!s.ok);
		CHECK(readFile(card / "SYNTHS/RO/Locked.XML") == "locked");
	}
	fs::permissions(card / "SYNTHS/RO", fs::perms::owner_all);
	CHECK(!anyTempFile(card));

	// Symlinks: a save never goes through one, folder or file, so nothing outside the card is written.
	writeFile(tmp / "elsewhere/keep.txt", "elsewhere");
	writeFile(tmp / "outside.XML", "outside");
	fs::create_directory_symlink(tmp / "elsewhere", card / "SYNTHS/Shared");
	fs::create_symlink(tmp / "outside.XML", card / "SYNTHS/Link.XML");
	const auto outsideBefore = snapshot(tmp / "elsewhere");
	CHECK(!cf::resolve(folder, "SYNTHS/Shared/X.XML").ok);
	CHECK(!cf::resolve(folder, "SYNTHS/shared").ok);
	CHECK(!cf::resolve(folder, "SYNTHS/Link.XML").ok);
	s = cf::save(folder, "SYNTHS/Shared/X.XML", "escape", true);
	CHECK_MSG(!s.ok && s.error.find("symlink") != std::string::npos, s.error);
	s = cf::save(folder, "SYNTHS/Link.XML", "escape", true);
	CHECK_MSG(!s.ok && s.error.find("symlink") != std::string::npos, s.error);
	CHECK(snapshot(tmp / "elsewhere") == outsideBefore);
	CHECK(readFile(tmp / "outside.XML") == "outside");
	CHECK(fs::is_symlink(card / "SYNTHS/Link.XML"));

	// The exclusive rename itself: a dangling symlink, a file or a folder in the way is `exists`; a free name takes it.
	writeFile(card / "SYNTHS/from-a", "a");
	fs::create_symlink(tmp / "no-such-target", card / "SYNTHS/Dangling.XML");
	errno = 0;
	CHECK(cf::detail::renameExclusive((card / "SYNTHS/from-a").string(), (card / "SYNTHS/Dangling.XML").string()) != 0
	      && errno == EEXIST);
	CHECK(cf::detail::renameExclusive((card / "SYNTHS/from-a").string(), (card / "SYNTHS/Race.XML").string()) != 0
	      && errno == EEXIST);
	CHECK(cf::detail::renameExclusive((card / "SYNTHS/from-a").string(), (card / "SYNTHS/AGENT").string()) != 0
	      && errno == EEXIST);
	CHECK(readFile(card / "SYNTHS/Race.XML") == "first" && fs::is_symlink(card / "SYNTHS/Dangling.XML"));
	CHECK(cf::detail::renameExclusive((card / "SYNTHS/from-a").string(), (card / "SYNTHS/Free.XML").string()) == 0);
	CHECK(readFile(card / "SYNTHS/Free.XML") == "a" && !fs::exists(card / "SYNTHS/from-a"));
	// A dangling symlink at a save's name is refused too (resolve sees it).
	s = cf::save(folder, "SYNTHS/Dangling.XML", "x", false);
	CHECK(!s.ok);
	CHECK(fs::is_symlink(card / "SYNTHS/Dangling.XML"));

	if (caseSensitive(card)) {
		// On a case-sensitive folder the file keeps its own name, and no second file in another case appears.
		s = cf::save(folder, "SYNTHS/theirs.XML", "<sound v=3/>", true);
		CHECK(s.ok && s.path == "SYNTHS/Theirs.XML");
		CHECK(!fs::exists(card / "SYNTHS/theirs.XML"));
	}
}

// On a FAT volume (no RENAME_EXCL, no hard links): Save as still works, `exists` still holds, without case.
void testFat(const fs::path& dir) {
	writeFile(dir / "SYNTHS/Theirs.XML", "theirs");
	const std::string folder = dir.string();
	cf::Saved s = cf::save(folder, "SYNTHS/AGENT/New.XML", "<sound new/>", false);
	CHECK_MSG(s.ok, s.error);
	CHECK(readFile(dir / "SYNTHS/AGENT/New.XML") == "<sound new/>");
	for (const char* path : {"SYNTHS/Theirs.XML", "SYNTHS/THEIRS.XML", "SYNTHS/agent/new.xml"}) {
		s = cf::save(folder, path, "overwritten!", false);
		CHECK_MSG(!s.ok && s.error == "exists", std::string(path) + ": " + s.error);
	}
	CHECK(readFile(dir / "SYNTHS/Theirs.XML") == "theirs");
	s = cf::save(folder, "synths/theirs.xml", "<sound mine/>", true);
	CHECK_MSG(s.ok && s.path == "SYNTHS/Theirs.XML", s.error + " " + s.path);
	CHECK(readFile(dir / "SYNTHS/Theirs.XML") == "<sound mine/>");
	// The placeholder claim catches the name in another case, which the folder's own compare treats as the same.
	writeFile(dir / "SYNTHS/from-b", "b");
	errno = 0;
	CHECK(cf::detail::renameExclusive((dir / "SYNTHS/from-b").string(), (dir / "SYNTHS/theirs.xml").string()) != 0
	      && errno == EEXIST);
	CHECK(readFile(dir / "SYNTHS/Theirs.XML") == "<sound mine/>");
	CHECK(cf::detail::renameExclusive((dir / "SYNTHS/from-b").string(), (dir / "SYNTHS/B.XML").string()) == 0);
	CHECK(readFile(dir / "SYNTHS/B.XML") == "b" && !fs::exists(dir / "SYNTHS/from-b"));
	CHECK(!anyTempFile(dir));
}

} // namespace

int main(int argc, char** argv) {
	if (argc == 3 && std::strcmp(argv[1], "--fat") == 0) {
		testFat(argv[2]);
		std::fprintf(stderr, "card folder tests on FAT: %d failure(s)\n", gFailures);
		return gFailures == 0 ? 0 : 1;
	}
	if (argc != 2) {
		std::fprintf(stderr, "usage: test_card_folder TMP | --fat DIR\n");
		return 2;
	}
	const fs::path tmp = argv[1];
	testPathRules();
	testResolve(tmp);
	testSave(tmp);
	std::fprintf(stderr, "card folder tests: %d failure(s)\n", gFailures);
	return gFailures == 0 ? 0 : 1;
}
