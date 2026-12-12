// Small helpers the CLI's commands share (E59): JSON text and the "outside the card folder" check.
#pragma once

#include <string>

namespace deluge::engine::cli {

// `s` as a JSON string, quotes included.
std::string jsonString(const std::string& s);
// `d` with `decimals` places, as JSON writes a number.
std::string jsonNumber(double d, int decimals = 2);

// Whether `path` is `folder` or inside it, symlinks resolved as far as the path exists, compared without case as the
// card's FAT does. False with `error` set when either can't be resolved: the caller refuses then too.
bool insideFolder(const std::string& folder, const std::string& path, std::string* error);

} // namespace deluge::engine::cli
