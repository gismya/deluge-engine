// The editor's messages (E44). See editor_messages.h.
#include "server/editor_messages.h"

#include "server/sample_files.h"

#include <algorithm>
#include <cstdint>
#include <string>

namespace deluge::engine::server {

namespace {

core::EditValue valueFrom(const proto::Value& v) {
	return v.kind_case() == proto::Value::kText ? core::EditValue::ofText(v.text())
	                                            : core::EditValue::ofNumber(v.number());
}

void setValue(proto::Value* out, const core::EditValue& v) {
	if (v.isText) {
		out->set_text(v.text);
	}
	else {
		out->set_number(v.number);
	}
}

// OptionChoice.value is a string on the wire: numbers as decimal (E43).
std::string optionText(const core::EditValue& v) {
	return v.isText ? v.text : std::to_string(v.number);
}

void setCable(proto::Cable* out, std::string* depthOf, const core::CableId& id) {
	out->set_source(id.source);
	out->set_destination(id.destination);
	*depthOf = id.depthOf;
}

void addHidden(google::protobuf::RepeatedPtrField<proto::HiddenSetting>* out,
               const std::vector<core::HiddenSetting>& hidden) {
	for (const core::HiddenSetting& h : hidden) {
		auto* item = out->Add();
		item->set_name(h.name);
		item->set_reason(h.reason);
	}
}

void addOptions(google::protobuf::RepeatedPtrField<proto::SettingOptions>* out,
                const std::vector<core::SettingOptions>& options) {
	for (const core::SettingOptions& o : options) {
		auto* item = out->Add();
		item->set_name(o.name);
		for (const core::OptionChoice& c : o.choices) {
			auto* choice = item->add_choices();
			choice->set_value(optionText(c.value));
			choice->set_label(c.label);
		}
	}
}

} // namespace

core::OpenSoundRequest openSoundRequestFrom(const proto::OpenSound& msg) {
	core::OpenSoundRequest r;
	r.path = msg.path();
	r.xml = msg.xml();
	r.name = msg.name();
	r.sourcePath = msg.source_path();
	if (msg.source_case() == proto::OpenSound::kKitFromSample) {
		// Spec-v2 §13.3: an unsaved Kit named after the sample ("GEN Clap 1 Kit"); the GUI's name and path aren't used.
		r.kitFromSample = msg.kit_from_sample();
		r.name = sample_files::kitNameFromSample(r.kitFromSample);
		r.sourcePath.clear();
	}
	return r;
}

core::EditRequest editRequestFrom(const proto::Edit& msg) {
	core::EditRequest r;
	r.seq = msg.seq();
	r.drag = msg.drag();
	for (const proto::SettingValue& s : msg.settings()) {
		r.settings.push_back({s.name(), valueFrom(s.value())});
	}
	for (const proto::PatchCable& c : msg.cables()) {
		r.cables.push_back({{c.cable().source(), c.cable().destination(), c.depth_of()}, c.amount(), c.polarity()});
	}
	return r;
}

namespace {

// The whole sound's values, cables, hidden Settings and options, and a Kit's drums: SoundOpened's and KitChanged's.
template <class M>
void addWholeSound(M* o, const core::SoundState& state) {
	for (const core::SettingValue& v : state.values) {
		auto* item = o->add_values();
		item->set_name(v.name);
		setValue(item->mutable_value(), v.value);
	}
	for (const core::CableValue& c : state.cables) {
		auto* item = o->add_cables();
		std::string depthOf;
		setCable(item->mutable_cable(), &depthOf, c.cable);
		if (!depthOf.empty()) {
			item->set_depth_of(depthOf);
		}
		item->set_amount(c.amount);
		item->set_polarity(c.polarity);
	}
	addHidden(o->mutable_hidden(), state.hidden);
	addOptions(o->mutable_options(), state.options);
	for (const core::DrumInfo& d : state.drums) {
		auto* item = o->add_drums();
		item->set_name(d.name);
		item->set_kind(d.kind);
		item->set_sample_path(d.samplePath);
	}
}

} // namespace

proto::FromEngine soundOpenedFrom(const core::SoundState& state, const core::OpenSoundRequest& request) {
	proto::FromEngine out;
	auto* o = out.mutable_sound_opened();
	o->set_ok(state.ok);
	o->set_error(state.error);
	o->set_name(state.ok ? state.name : request.name);
	o->set_source_path(state.ok ? state.sourcePath : request.sourcePath);
	o->set_kind(state.kind);
	addWholeSound(o, state);
	for (const std::string& w : state.warnings) {
		o->add_warnings(w);
	}
	return out;
}

core::EditKitRequest editKitRequestFrom(const proto::EditKit& msg) {
	core::EditKitRequest r;
	switch (msg.change_case()) {
	case proto::EditKit::kAddDrum:
		r.op = core::EditKitRequest::Op::AddDrum;
		r.after = msg.add_drum().after();
		r.hasXml = msg.add_drum().has_xml();
		r.xml = msg.add_drum().xml();
		r.selected = msg.add_drum().selected();
		break;
	case proto::EditKit::kRemoveDrum:
		r.op = core::EditKitRequest::Op::RemoveDrum;
		r.index = static_cast<int32_t>(std::min<uint32_t>(msg.remove_drum().index(), INT32_MAX));
		break;
	case proto::EditKit::kMoveDrum:
		r.op = core::EditKitRequest::Op::MoveDrum;
		r.from = static_cast<int32_t>(std::min<uint32_t>(msg.move_drum().from_index(), INT32_MAX));
		r.to = static_cast<int32_t>(std::min<uint32_t>(msg.move_drum().to_index(), INT32_MAX));
		break;
	case proto::EditKit::kSetDrums:
		r.op = core::EditKitRequest::Op::SetDrums;
		r.drums.assign(msg.set_drums().xml().begin(), msg.set_drums().xml().end());
		// Absent: none selected. A negative index is out of range (the Engine refuses below -1).
		r.drumsSelected = !msg.set_drums().has_selected() ? -1 : std::min(msg.set_drums().selected(), INT32_MAX);
		if (msg.set_drums().has_selected() && r.drumsSelected < 0) {
			r.drumsSelected = -2;
		}
		break;
	case proto::EditKit::CHANGE_NOT_SET:
		break;
	}
	return r;
}

core::SliceRequest sliceRequestFrom(const proto::SliceSample& msg) {
	core::SliceRequest r;
	r.path = msg.path();
	r.count = static_cast<int32_t>(std::min<uint32_t>(msg.count(), INT32_MAX));
	for (const proto::SlicePoint& p : msg.points()) {
		r.points.push_back({static_cast<int64_t>(p.start()), p.transpose()});
	}
	return r;
}

proto::FromEngine kitChangedFrom(const core::KitChangeResult& result) {
	proto::FromEngine out;
	auto* k = out.mutable_kit_changed();
	addWholeSound(k, result.state);
	for (const std::string& xml : result.removedXml) {
		k->add_removed_xml(xml);
	}
	for (const bool selected : result.removedSelected) {
		k->add_removed_selected(selected);
	}
	return out;
}

proto::FromEngine soundChangedFrom(const core::EditResult& result) {
	proto::FromEngine out;
	auto* c = out.mutable_sound_changed();
	c->set_seq(result.seq);
	for (const core::SettingChange& ch : result.changes) {
		auto* item = c->add_changes();
		item->set_name(ch.name);
		setValue(item->mutable_old_value(), ch.oldValue);
		setValue(item->mutable_new_value(), ch.newValue);
	}
	for (const core::CableChange& ch : result.cableChanges) {
		auto* item = c->add_cable_changes();
		std::string depthOf;
		setCable(item->mutable_cable(), &depthOf, ch.cable);
		if (!depthOf.empty()) {
			item->set_depth_of(depthOf);
		}
		item->set_old_amount(ch.oldAmount);
		item->set_new_amount(ch.newAmount);
		item->set_old_polarity(ch.oldPolarity);
		item->set_new_polarity(ch.newPolarity);
	}
	c->set_hidden_changed(result.hiddenChanged);
	if (result.hiddenChanged) {
		addHidden(c->mutable_hidden(), result.hidden);
	}
	addOptions(c->mutable_options(), result.options);
	c->set_voices_released(result.voicesReleased);
	for (const core::EditError& e : result.errors) {
		auto* item = c->add_errors();
		item->set_name(e.name);
		item->set_message(e.message);
	}
	return out;
}

proto::FromEngine soundXmlFrom(const std::string& xml, uint64_t seq) {
	proto::FromEngine out;
	out.mutable_sound_xml()->set_xml(xml);
	out.mutable_sound_xml()->set_seq(seq);
	return out;
}

} // namespace deluge::engine::server
