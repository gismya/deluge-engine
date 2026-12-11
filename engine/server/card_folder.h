// Writing to the card folder and reading late files from it (E45, spec-v2 §2, §6.1, §6.3).
//
// The card folder holds the user's work: the Engine writes there only to save (and later to bring a sample in, E53,
// and for agents, E59). It writes a new file, or replaces one only when the caller says so; it never deletes a file
// there and never writes into a card image (images change only by the v1 §3.6 refresh).
//
// - Names are compared without case, as FAT does (ASCII letters), so `SYNTHS/bass.xml` is the file `SYNTHS/BASS.XML`
//   and a save keeps the name the file already has.
// - A save writes `._engine-save-<random>` in the file's own folder, syncs it, and renames it into place: a crash
//   leaves either the old file or the new one, and at worst a `._engine-` file, which the card image builder and so
//   the Catalog skip (they skip every name starting with a dot). The only file it ever removes is that temporary
//   file, which it created itself (O_EXCL), when the save fails. On a volume with no exclusive rename (a FAT or exFAT
//   card mounted as the card folder) the name is claimed with an empty O_EXCL file first.
// - A path through a symlink is refused, for reading and writing: nothing outside the card folder is touched.
//
// Portable (POSIX): no firmware or Apple headers.
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>

namespace deluge::engine::server::card_folder {

inline constexpr const char* kTempPrefix = "._engine-save-";
inline constexpr size_t kMaxNameChars = 100; // a saved file's name, `.XML` included (spec-v2 §6.1)

// A file's size and mtime, as the card image's manifest keeps them.
struct Stamp {
	uint64_t size = 0;
	int64_t mtimeNs = 0;
	bool operator==(const Stamp&) const = default;
};

// `text` with ASCII letters upper-cased: FAT's compare for the names a card holds.
std::string foldCase(std::string_view text);

// SaveSound's path rules (spec-v2 §6.1): under `SYNTHS/` (a Kit: `KITS/`, E52), ends in `.XML`, no `..`, and no part holding
// `\ : * ? " < > |` or a control character, starting with a dot (the card image skips those) or ending in a dot or a
// space (FAT drops those); the name, `.XML` included, at most kMaxNameChars characters. Empty when it passes, else
// why not.
std::string checkSavePath(std::string_view path, bool kit = false);

// A card path inside `folder`, each part that exists found without case.
struct Resolved {
	bool ok = false;
	std::string error; // a path that can't be inside the card (`.`, `..`, an empty part, a symlink, a file as a folder)
	std::string path;  // the card path with each existing part's own name and the rest as asked
	bool exists = false; // the whole path names something
	bool isFile = false; // ... and it is a regular file
};
Resolved resolve(const std::string& folder, std::string_view cardPath);

// The stamp of the regular file at `folder`/`cardPath` (a resolved path). False when there is none.
bool statFile(const std::string& folder, const std::string& cardPath, Stamp* stamp);

// Reads the regular file at `folder`/`cardPath` (a resolved path), at most `limit` bytes.
bool readFile(const std::string& folder, const std::string& cardPath, size_t limit, std::string* bytes,
              std::string* error);

struct Saved {
	bool ok = false;
	std::string error; // "exists" when a file of that name is there and `overwrite` is false
	std::string path;  // the card path written, in the case of the file it replaced
	Stamp stamp;       // the written file's
};
// Writes `bytes` to `folder`/`cardPath` through a temporary file and a rename, making the folders it lacks. Without
// `overwrite` it never replaces a file, even one that appears meanwhile. Never replaces anything but a regular file.
Saved save(const std::string& folder, std::string_view cardPath, std::string_view bytes, bool overwrite);

namespace detail {
// Renames `from` to `to` only when nothing (a file, a folder, a dangling symlink) is at `to`, else -1 with errno
// EEXIST: RENAME_EXCL where the volume has it, else an O_EXCL placeholder and a rename over it (FAT, exFAT).
int renameExclusive(const std::string& from, const std::string& to);
} // namespace detail

} // namespace deluge::engine::server::card_folder
