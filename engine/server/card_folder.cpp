// Writing to the card folder and reading late files from it (E45). See card_folder.h.
#include "server/card_folder.h"

#include <cerrno>
#include <cstdio>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <random>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

namespace deluge::engine::server::card_folder {

namespace {

int64_t mtimeNs(const struct stat& st) {
#if defined(__APPLE__)
	return static_cast<int64_t>(st.st_mtimespec.tv_sec) * 1'000'000'000LL + st.st_mtimespec.tv_nsec;
#else
	return static_cast<int64_t>(st.st_mtim.tv_sec) * 1'000'000'000LL + st.st_mtim.tv_nsec;
#endif
}

std::vector<std::string> split(std::string_view path) {
	std::vector<std::string> parts;
	size_t start = 0;
	for (;;) {
		const size_t slash = path.find('/', start);
		parts.emplace_back(path.substr(start, slash == std::string_view::npos ? std::string_view::npos : slash - start));
		if (slash == std::string_view::npos) {
			return parts;
		}
		start = slash + 1;
	}
}

std::string_view withoutLeadingSlashes(std::string_view path) {
	while (!path.empty() && path.front() == '/') {
		path.remove_prefix(1);
	}
	return path;
}

// UTF-8 characters (code points): continuation bytes don't count.
size_t characters(std::string_view text) {
	size_t n = 0;
	for (unsigned char c : text) {
		n += (c & 0xC0) != 0x80 ? 1 : 0;
	}
	return n;
}

bool endsWithXml(std::string_view name) {
	return name.size() >= 4 && foldCase(name.substr(name.size() - 4)) == ".XML";
}

// The entry of `dir` whose name is `part` without case; an exact match first. Empty when there is none.
std::string findEntry(const std::string& dir, const std::string& part) {
	DIR* d = ::opendir(dir.c_str());
	if (d == nullptr) {
		return {};
	}
	const std::string want = foldCase(part);
	std::string found;
	while (const dirent* e = ::readdir(d)) {
		const std::string name = e->d_name;
		if (name == part) {
			found = name;
			break;
		}
		if (found.empty() && foldCase(name) == want) {
			found = name;
		}
	}
	::closedir(d);
	return found;
}

std::string join(const std::string& folder, const std::string& cardPath) {
	return cardPath.empty() ? folder : folder + "/" + cardPath;
}

std::string parentOf(const std::string& cardPath) {
	const size_t slash = cardPath.rfind('/');
	return slash == std::string::npos ? std::string() : cardPath.substr(0, slash);
}

std::string errnoText(const std::string& what) {
	return what + ": " + std::strerror(errno);
}

std::string tempName() {
	std::random_device random;
	char buffer[17];
	std::snprintf(buffer, sizeof buffer, "%08x%08x", random(), random());
	return std::string(kTempPrefix) + buffer;
}

bool writeAll(int fd, std::string_view bytes) {
	while (!bytes.empty()) {
		const ssize_t n = ::write(fd, bytes.data(), bytes.size());
		if (n < 0) {
			if (errno == EINTR) {
				continue;
			}
			return false;
		}
		bytes.remove_prefix(static_cast<size_t>(n));
	}
	return true;
}

// To the disk itself where the volume can (F_FULLFSYNC on macOS: fsync alone leaves it in the drive's cache).
int fullSync(int fd) {
#if defined(__APPLE__)
	if (::fcntl(fd, F_FULLFSYNC) == 0) {
		return 0;
	}
#endif
	return ::fsync(fd);
}

void syncFolder(const std::string& dir) {
	const int fd = ::open(dir.c_str(), O_RDONLY | O_CLOEXEC);
	if (fd >= 0) {
		fullSync(fd);
		::close(fd);
	}
}

} // namespace

namespace detail {

int renameExclusive(const std::string& from, const std::string& to) {
#if defined(__APPLE__)
	if (::renamex_np(from.c_str(), to.c_str(), RENAME_EXCL) == 0) {
		return 0;
	}
	if (errno != ENOTSUP && errno != EINVAL) {
		return -1; // EEXIST among them
	}
#endif
	// The volume can't rename exclusively (an MS-DOS or exFAT card, which has no hard links either): claim the name
	// with an empty file made O_EXCL, which also fails for the name in another case on a volume that ignores case,
	// then rename over that placeholder. A crash between the two leaves the empty placeholder at the name.
	const int fd = ::open(to.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
	if (fd < 0) {
		return -1;
	}
	::close(fd);
	if (::rename(from.c_str(), to.c_str()) != 0) {
		const int why = errno;
		::unlink(to.c_str()); // the placeholder this call just made, never a file of the card's
		errno = why;
		return -1;
	}
	return 0;
}

} // namespace detail

std::string foldCase(std::string_view text) {
	std::string out(text);
	for (char& c : out) {
		if (c >= 'a' && c <= 'z') {
			c = static_cast<char>(c - 'a' + 'A');
		}
	}
	return out;
}

std::string checkSavePath(std::string_view path, bool kit) {
	if (path.empty()) {
		return "a save needs a path";
	}
	const std::vector<std::string> parts = split(path);
	if (parts.size() < 2 || foldCase(parts.front()) != (kit ? "KITS" : "SYNTHS")) {
		return kit ? "a Kit is saved under KITS/: " + std::string(path)
		           : "a Synth is saved under SYNTHS/: " + std::string(path);
	}
	for (const std::string& part : parts) {
		if (part.empty()) {
			return "a path has no empty part: " + std::string(path);
		}
		if (part == "..") {
			return "a path has no `..`: " + std::string(path);
		}
		for (unsigned char c : part) {
			if (c < 0x20 || c == 0x7F) {
				return "a name holds no control character: " + std::string(path);
			}
			if (std::strchr("\\:*?\"<>|", c) != nullptr) {
				return std::string("a name holds none of \\ : * ? \" < > |: ") + std::string(path);
			}
		}
		if (part.front() == '.') {
			return "a name doesn't start with a dot: " + std::string(path);
		}
		if (part.back() == '.' || part.back() == ' ') {
			return "a name doesn't end in a dot or a space: " + std::string(path);
		}
	}
	const std::string& name = parts.back();
	if (!endsWithXml(name) || name.size() == 4) {
		return "a preset's name ends in .XML: " + std::string(path);
	}
	if (characters(name) > kMaxNameChars) {
		return "a name has at most " + std::to_string(kMaxNameChars) + " characters: " + std::string(path);
	}
	return {};
}

Resolved resolve(const std::string& folder, std::string_view cardPath) {
	Resolved r;
	const std::string_view relative = withoutLeadingSlashes(cardPath);
	if (relative.empty()) {
		r.error = "an empty card path";
		return r;
	}
	const std::vector<std::string> parts = split(relative);
	std::string dir = folder;
	bool present = true; // every part so far exists
	for (size_t i = 0; i < parts.size(); ++i) {
		const std::string& part = parts[i];
		if (part.empty() || part == "." || part == "..") {
			r.error = "a card path has no empty part, `.` or `..`: " + std::string(cardPath);
			return r;
		}
		std::string name = part;
		struct stat st {};
		bool here = false;
		if (present) {
			const std::string found = findEntry(dir, part);
			if (!found.empty()) {
				name = found;
			}
			// The folder's own compare (APFS's ignores case beyond ASCII) finds what FAT's would. lstat: a symlink is
			// refused below, so no path leads out of the card folder.
			here = ::lstat((dir + "/" + name).c_str(), &st) == 0;
		}
		r.path += (i == 0 ? "" : "/") + name;
		dir += "/" + name;
		if (!here) {
			present = false;
			continue;
		}
		const bool last = i + 1 == parts.size();
		if (S_ISLNK(st.st_mode)) {
			r.error = r.path + " is a symlink: the Engine reads and writes only inside the card folder";
			return r;
		}
		if (!last && !S_ISDIR(st.st_mode)) {
			r.error = r.path + " is a file, not a folder";
			return r;
		}
		if (last) {
			r.exists = true;
			r.isFile = S_ISREG(st.st_mode);
		}
	}
	r.ok = true;
	return r;
}

bool statFile(const std::string& folder, const std::string& cardPath, Stamp* stamp) {
	struct stat st {};
	if (::stat(join(folder, cardPath).c_str(), &st) != 0 || !S_ISREG(st.st_mode)) {
		return false;
	}
	stamp->size = static_cast<uint64_t>(st.st_size);
	stamp->mtimeNs = mtimeNs(st);
	return true;
}

bool readFile(const std::string& folder, const std::string& cardPath, size_t limit, std::string* bytes,
              std::string* error) {
	const std::string full = join(folder, cardPath);
	const int fd = ::open(full.c_str(), O_RDONLY | O_CLOEXEC);
	if (fd < 0) {
		*error = errnoText("opening " + cardPath + " in the card folder");
		return false;
	}
	bytes->clear();
	char buffer[16384];
	for (;;) {
		const ssize_t n = ::read(fd, buffer, sizeof buffer);
		if (n < 0) {
			if (errno == EINTR) {
				continue;
			}
			*error = errnoText("reading " + cardPath + " in the card folder");
			::close(fd);
			return false;
		}
		if (n == 0) {
			break;
		}
		if (bytes->size() + static_cast<size_t>(n) > limit) {
			*error = cardPath + " is bigger than " + std::to_string(limit) + " bytes";
			::close(fd);
			return false;
		}
		bytes->append(buffer, static_cast<size_t>(n));
	}
	::close(fd);
	return true;
}

Saved save(const std::string& folder, std::string_view cardPath, std::string_view bytes, bool overwrite) {
	Saved s;
	const Resolved r = resolve(folder, cardPath);
	if (!r.ok) {
		s.error = r.error;
		return s;
	}
	s.path = r.path;
	if (r.exists && !r.isFile) {
		s.error = r.path + " isn't a file";
		return s;
	}
	if (r.exists && !overwrite) {
		s.error = "exists";
		return s;
	}
	// The folders it lacks (each part keeps the case resolve found or the request gave). A save that fails later
	// leaves them behind: empty folders, which change nothing the card holds.
	const std::string parent = parentOf(r.path);
	std::string made;
	for (const std::string& part : split(parent)) {
		if (part.empty()) {
			break;
		}
		made += (made.empty() ? "" : "/") + part;
		if (::mkdir(join(folder, made).c_str(), 0755) != 0 && errno != EEXIST) {
			s.error = errnoText("making the folder " + made);
			return s;
		}
	}
	const std::string dir = join(folder, parent);
	const std::string temp = dir + "/" + tempName();
	const int fd = ::open(temp.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
	if (fd < 0) {
		s.error = errnoText("making a temporary file in " + (parent.empty() ? std::string("the card") : parent));
		return s;
	}
	const bool written = writeAll(fd, bytes) && fullSync(fd) == 0;
	const int writeErrno = errno;
	const bool closed = ::close(fd) == 0;
	if (!written || !closed) {
		errno = written ? errno : writeErrno;
		s.error = errnoText("writing the temporary file for " + r.path);
		::unlink(temp.c_str()); // the save's own temporary file, never a file of the card's
		return s;
	}
	const std::string dest = join(folder, r.path);
	const int renamed = overwrite ? ::rename(temp.c_str(), dest.c_str()) : detail::renameExclusive(temp, dest);
	if (renamed != 0) {
		const int why = errno;
		::unlink(temp.c_str()); // the save's own temporary file
		errno = why;
		s.error = why == EEXIST ? "exists" : errnoText("renaming the temporary file to " + r.path);
		return s;
	}
	syncFolder(dir);
	if (!statFile(folder, r.path, &s.stamp)) {
		s.error = errnoText("reading back " + r.path);
		return s;
	}
	s.ok = true;
	return s;
}

} // namespace deluge::engine::server::card_folder
