// Small helpers the CLI's commands share (E59). See cli_util.h.
#include "cli/cli_util.h"

#include "server/card_folder.h"

#include <cstdio>
#include <filesystem>

namespace fs = std::filesystem;

namespace deluge::engine::cli {

std::string jsonString(const std::string& s) {
	std::string out = "\"";
	for (const unsigned char c : s) {
		if (c == '"' || c == '\\') {
			out += '\\';
			out += static_cast<char>(c);
		}
		else if (c < 0x20) {
			char buf[8];
			std::snprintf(buf, sizeof buf, "\\u%04x", c);
			out += buf;
		}
		else {
			out += static_cast<char>(c);
		}
	}
	return out + "\"";
}

std::string jsonNumber(double d, int decimals) {
	char buf[48];
	std::snprintf(buf, sizeof buf, "%.*f", decimals, d);
	return buf;
}

bool insideFolder(const std::string& folder, const std::string& path, std::string* error) {
	std::error_code ec;
	const fs::path f = fs::weakly_canonical(fs::absolute(folder, ec), ec);
	if (ec) {
		*error = "can't resolve the card folder " + folder + ": " + ec.message();
		return false;
	}
	const fs::path p = fs::weakly_canonical(fs::absolute(path, ec), ec);
	if (ec) {
		*error = "can't resolve --out " + path + ": " + ec.message();
		return false;
	}
	auto fi = f.begin();
	auto pi = p.begin();
	for (; fi != f.end(); ++fi, ++pi) {
		if (fi->empty() && std::next(fi) == f.end()) {
			break; // a trailing separator
		}
		if (pi == p.end()
		    || server::card_folder::foldCase(fi->string()) != server::card_folder::foldCase(pi->string())) {
			return false;
		}
	}
	return true;
}

} // namespace deluge::engine::cli
