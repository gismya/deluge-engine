// The Starting-sound templates (E49). See templates.h.
#include "roll/templates.h"

#include <algorithm>
#include <cinttypes>
#include <iterator>

namespace deluge::engine::roll {

namespace {
#include "roll/templates.g.inc"
} // namespace

std::span<const Template> templates() {
	return kTemplates;
}

const Template* findTemplate(std::string_view id) {
	for (const Template& t : kTemplates) {
		if (id == t.id) {
			return &t;
		}
	}
	return nullptr;
}

std::vector<std::string> templateAreas(const Template& t) {
	std::vector<std::string> out;
	if (t.isKit()) {
		return out;
	}
	for (std::string_view area : kAreas) {
		const bool used = std::any_of(t.ranges.begin(), t.ranges.end(), [&](const RangeEntry& r) { return area == r.area; })
		                  || (area == kCableArea && !t.cables.empty());
		if (used) {
			out.emplace_back(area);
		}
	}
	return out;
}

std::string areaProblem(const Template& t, std::string_view area) {
	if (std::find(std::begin(kAreas), std::end(kAreas), area) == std::end(kAreas)) {
		return "unknown area '" + std::string(area) + "': oscillators, filter, envelopes, modulation or fx";
	}
	const std::vector<std::string> areas = templateAreas(t);
	if (std::find(areas.begin(), areas.end(), area) == areas.end()) {
		return "the template '" + std::string(t.id) + "' draws nothing in the " + std::string(area) + " area";
	}
	return {};
}

} // namespace deluge::engine::roll
