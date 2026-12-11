// What changed between two readings of the Editor sound (spec-v2 §5.5): every value with its old and new value, every
// cable, the whole hidden list when it changed, and the options that changed. Header only and firmware-free: the
// editor reports an Edit's changes with it (edit/editor.cpp), and serve the changes no Edit made (E51: the Song's
// reverb going back at an FX song change, the values a Piece reset), from two core::SoundState readings.
#pragma once

#include "core/engine.h"

#include <algorithm>
#include <vector>

namespace deluge::engine::core {

// `S` holds `values`, `cables`, `hidden` and `options` as core::SoundState does.
template <class S>
void diffSound(const S& before, const S& after, EditResult* out) {
	for (const SettingValue& a : after.values) {
		for (const SettingValue& b : before.values) {
			if (b.name == a.name) {
				if (b.value != a.value) {
					out->changes.push_back({a.name, b.value, a.value});
				}
				break;
			}
		}
	}
	auto find = [](const std::vector<CableValue>& list, const CableId& id) -> const CableValue* {
		for (const CableValue& v : list) {
			if (v.cable == id) {
				return &v;
			}
		}
		return nullptr;
	};
	for (const CableValue& b : before.cables) {
		const CableValue* a = find(after.cables, b.cable);
		if (a == nullptr) {
			out->cableChanges.push_back({b.cable, b.amount, 0, b.polarity, ""});
		}
		else if (a->amount != b.amount || a->polarity != b.polarity) {
			out->cableChanges.push_back({b.cable, b.amount, a->amount, b.polarity, a->polarity});
		}
	}
	for (const CableValue& a : after.cables) {
		if (find(before.cables, a.cable) == nullptr) {
			out->cableChanges.push_back({a.cable, 0, a.amount, "", a.polarity});
		}
	}
	if (after.hidden != before.hidden) {
		out->hiddenChanged = true;
		out->hidden = after.hidden;
	}
	for (const SettingOptions& a : after.options) {
		const auto b = std::find_if(before.options.begin(), before.options.end(),
		                            [&](const SettingOptions& o) { return o.name == a.name; });
		if (b == before.options.end() || *b != a) {
			out->options.push_back(a);
		}
	}
}

// Whether a change report touches what the preset file holds: a cable, or a value other than those §15 lets the user
// try (isTryUnsavedSetting). Only those make a new recovery copy worth writing.
inline bool changesThePreset(const EditResult& r) {
	return !r.cableChanges.empty() || std::any_of(r.changes.begin(), r.changes.end(), [](const SettingChange& c) {
		       return !isTryUnsavedSetting(c.name);
	       });
}

} // namespace deluge::engine::core
