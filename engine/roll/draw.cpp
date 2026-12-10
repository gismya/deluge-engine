// Drawing a Starting sound (E49). See draw.h.
#include "roll/draw.h"

#include <algorithm>
#include <numeric>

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

} // namespace

Draw drawSound(const Template& t, SplitMix64& rng) {
	Draw out;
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

} // namespace deluge::engine::roll
