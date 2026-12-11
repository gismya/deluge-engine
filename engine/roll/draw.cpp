// Drawing a Starting sound (E49). See draw.h.
#include "roll/draw.h"

#include <algorithm>
#include <cctype>
#include <charconv>
#include <filesystem>
#include <numeric>
#include <system_error>

namespace deluge::engine::roll {

namespace {

const Choice& weighted(std::span<const Choice> choices, SplitMix64& rng) {
	uint64_t total = 0;
	for (const Choice& c : choices) {
		total += c.weight;
	}
	uint64_t r = rng.below(total);
	for (const Choice& c : choices) {
		if (r < c.weight) {
			return c;
		}
		r -= c.weight;
	}
	return choices.back();
}

core::EditValue editValue(const StoredValue& v) {
	return v.isText ? core::EditValue::ofText(v.text) : core::EditValue::ofNumber(v.number);
}

core::CableId cableId(const CableEntry& c) {
	return core::CableId{c.source, c.destination, ""};
}

std::string upper(std::string_view text) {
	std::string out(text);
	for (char& c : out) {
		c = static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
	}
	return out;
}

constexpr std::string_view kSamplesFolder = "SAMPLES";
constexpr std::string_view kDrumPrefix = "soundSources.";

} // namespace

Draw drawSound(const Template& t, SplitMix64& rng, const std::vector<std::vector<std::string>>& picks) {
	Draw out;
	for (size_t i = 0; i < t.samples.size() && i < picks.size(); ++i) {
		if (picks[i].empty()) {
			continue;
		}
		const std::string& file = picks[i][static_cast<size_t>(rng.below(picks[i].size()))];
		DrawnSetting pick{t.samples[i].name, t.samples[i].area, file, core::EditValue::ofText(file)};
		pick.pick = true;
		out.settings.push_back(std::move(pick));
	}
	for (const RangeEntry& r : t.ranges) {
		const Choice& c = weighted(r.choices, rng);
		out.settings.push_back(DrawnSetting{r.name, r.area, c.shown, editValue(c.value)});
	}
	const uint32_t count = t.cableMin + static_cast<uint32_t>(rng.below(t.cableMax - t.cableMin + 1));
	// The first `count` of a partial Fisher-Yates shuffle, kept in the table's order.
	std::vector<size_t> order(t.cables.size());
	std::iota(order.begin(), order.end(), size_t{0});
	for (size_t i = 0; i < count; ++i) {
		std::swap(order[i], order[i + static_cast<size_t>(rng.below(order.size() - i))]);
	}
	std::vector<bool> picked(t.cables.size(), false);
	for (size_t i = 0; i < count; ++i) {
		picked[order[i]] = true;
	}
	for (size_t i = 0; i < t.cables.size(); ++i) {
		if (!picked[i]) {
			out.notPicked.push_back(cableId(t.cables[i]));
			continue;
		}
		const Choice& c = weighted(t.cables[i].amounts, rng);
		out.cables.push_back(DrawnCable{cableId(t.cables[i]), c.shown, c.value.number});
	}
	return out;
}

core::EditRequest editFor(const Draw& draw, const std::vector<core::CableValue>& current) {
	core::EditRequest e;
	e.drag = true;
	for (const DrawnSetting& s : draw.settings) {
		e.settings.push_back(core::SettingValue{s.name, s.value});
	}
	for (const DrawnCable& c : draw.cables) {
		e.cables.push_back(core::CableValue{c.cable, c.amount, ""});
	}
	for (const core::CableId& id : draw.notPicked) {
		const bool has = std::any_of(current.begin(), current.end(),
		                             [&](const core::CableValue& v) { return v.cable == id && v.amount != 0; });
		if (has) {
			e.cables.push_back(core::CableValue{id, 0, ""});
		}
	}
	return e;
}

Draw onlyArea(const Draw& draw, std::string_view area) {
	Draw out;
	for (const DrawnSetting& s : draw.settings) {
		if (s.area == area) {
			out.settings.push_back(s);
		}
	}
	if (area == kCableArea) {
		out.cables = draw.cables;
		out.notPicked = draw.notPicked;
	}
	return out;
}

core::EditRequest areaEdit(const Draw& draw, const std::vector<core::CableValue>& current) {
	core::EditRequest e = editFor(draw, current);
	e.drag = false;
	e.settings.clear();
	for (const DrawnSetting& s : draw.settings) {
		if (s.applied) {
			e.settings.push_back(core::SettingValue{s.name, s.value});
		}
	}
	return e;
}

std::vector<std::string> cardSampleFiles(const std::string& cardFolder) {
	namespace fs = std::filesystem;
	std::vector<std::string> out;
	std::error_code ec;
	for (const fs::directory_entry& top : fs::directory_iterator(cardFolder, ec)) {
		const std::string name = top.path().filename().string();
		if (upper(name) != kSamplesFolder || !top.is_directory(ec)) {
			continue;
		}
		// A folder the walk can't open is skipped, not the end of the walk (a card folder on a local disk can hold
		// one); the type checks get their own error code, so one bad entry doesn't stop the loop either.
		fs::recursive_directory_iterator it(top.path(), fs::directory_options::skip_permission_denied, ec), end;
		for (; !ec && it != end; it.increment(ec)) {
			std::error_code typeEc;
			if (it->path().filename().string().starts_with('.')) {
				if (it->is_directory(typeEc)) {
					it.disable_recursion_pending();
				}
				continue;
			}
			if (it->is_regular_file(typeEc)) {
				out.push_back(it->path().lexically_relative(fs::path(cardFolder)).generic_string());
			}
		}
	}
	std::sort(out.begin(), out.end());
	return out;
}

std::vector<std::string> filesUnder(const std::vector<std::string>& files, std::string_view word) {
	const std::string want = upper(word);
	std::vector<std::string> out;
	for (const std::string& file : files) {
		const std::string path = upper(file);
		const size_t slash = path.find('/');
		const size_t last = path.rfind('/');
		if (slash == std::string::npos || path.substr(0, slash) != kSamplesFolder || !path.ends_with(".WAV")) {
			continue;
		}
		// The folders below SAMPLES/ (the file's own name isn't one).
		if (last > slash && path.substr(slash + 1, last - slash - 1).find(want) != std::string::npos) {
			out.push_back(file);
		}
	}
	return out;
}

std::vector<std::vector<std::string>> pickLists(const Template& t, const std::vector<std::string>& files) {
	std::vector<std::vector<std::string>> out;
	for (const SamplePick& p : t.samples) {
		out.push_back(filesUnder(files, p.word));
	}
	return out;
}

std::string pickProblem(const Template& t, const std::vector<std::vector<std::string>>& picks) {
	if (t.samples.empty()) {
		return {};
	}
	const bool none = std::all_of(picks.begin(), picks.end(), [](const auto& l) { return l.empty(); });
	if (t.isKit()) {
		return none || picks.size() < t.samples.size() ? "no drum samples under SAMPLES/" : "";
	}
	for (size_t i = 0; i < t.samples.size(); ++i) {
		if (i >= picks.size() || picks[i].empty()) {
			const std::string word = t.samples[i].word;
			return word == "WAVETABLE" ? "no wavetables under SAMPLES/"
			                           : "no samples under SAMPLES/ in a folder named like " + word;
		}
	}
	return {};
}

std::vector<int32_t> drumsLeftOut(const Template& t, const std::vector<std::vector<std::string>>& picks) {
	std::vector<int32_t> out;
	if (!t.isKit()) {
		return out;
	}
	for (size_t i = 0; i < t.samples.size() && i < picks.size(); ++i) {
		const int32_t drum = drumOf(t.samples[i].name);
		if (picks[i].empty() && drum >= 0) {
			out.push_back(drum);
		}
	}
	std::sort(out.begin(), out.end());
	out.erase(std::unique(out.begin(), out.end()), out.end());
	return out;
}

int32_t drumOf(std::string_view name) {
	if (!name.starts_with(kDrumPrefix)) {
		return -1;
	}
	const std::string_view rest = name.substr(kDrumPrefix.size());
	int32_t i = -1;
	const auto [end, ec] = std::from_chars(rest.data(), rest.data() + rest.size(), i);
	if (ec != std::errc() || end == rest.data() || end == rest.data() + rest.size() || *end != '.' || i < 0) {
		return -1;
	}
	return i;
}

Draw withoutDrums(const Draw& draw, const std::vector<int32_t>& removed) {
	Draw out = draw;
	out.settings.clear();
	for (const DrawnSetting& s : draw.settings) {
		const int32_t drum = drumOf(s.name);
		if (drum < 0) {
			out.settings.push_back(s);
			continue;
		}
		if (std::binary_search(removed.begin(), removed.end(), drum)) {
			continue;
		}
		const auto before = std::lower_bound(removed.begin(), removed.end(), drum) - removed.begin();
		DrawnSetting renamed = s;
		const size_t dot = s.name.find('.', kDrumPrefix.size());
		renamed.name = std::string(kDrumPrefix) + std::to_string(drum - before) + s.name.substr(dot);
		out.settings.push_back(std::move(renamed));
	}
	return out;
}

std::vector<std::string> baseOutOfRange(const Template& t, const std::vector<core::SettingValue>& values) {
	std::vector<std::string> out;
	auto find = [&](std::string_view name) -> const core::EditValue* {
		for (const core::SettingValue& v : values) {
			if (v.name == name) {
				return &v.value;
			}
		}
		return nullptr;
	};
	for (const RangeEntry& r : t.ranges) {
		const core::EditValue* have = find(r.name);
		bool ok = false;
		if (have != nullptr && !r.choices.empty()) {
			if (have->isText || r.choices.front().value.isText) {
				ok = std::any_of(r.choices.begin(), r.choices.end(),
				                 [&](const Choice& c) { return editValue(c.value) == *have; });
			}
			else {
				// A choice list holds exact values; a display range every stored value between its ends (the menu
				// shows a value between two steps as one of them).
				const auto [lo, hi] = std::minmax_element(r.choices.begin(), r.choices.end(), [](const Choice& a, const Choice& b) {
					return a.value.number < b.value.number;
				});
				ok = std::any_of(r.choices.begin(), r.choices.end(),
				                 [&](const Choice& c) { return c.value.number == have->number; })
				     || (r.span && have->number >= lo->value.number && have->number <= hi->value.number);
			}
		}
		if (!ok) {
			out.emplace_back(r.name);
		}
	}
	const core::EditValue* arp = find("arpeggiator.arpMode");
	if (arp == nullptr || *arp != core::EditValue::ofText("off")) {
		out.emplace_back("arpeggiator.arpMode");
	}
	return out;
}

} // namespace deluge::engine::roll
