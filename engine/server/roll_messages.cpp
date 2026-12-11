// Starting sounds in the protocol (E49). See roll_messages.h.
#include "server/roll_messages.h"

#include "roll/templates.h"

namespace deluge::engine::server {

proto::FromEngine templatesMessage() {
	proto::FromEngine out;
	proto::Templates* list = out.mutable_templates();
	for (const roll::Template& t : roll::templates()) {
		proto::TemplateInfo* info = list->add_templates();
		info->set_id(t.id);
		info->set_name(t.name);
		for (const std::string& area : roll::templateAreas(t)) {
			info->add_areas(area);
		}
	}
	return out;
}

std::string rollRequestProblem(const proto::Roll& msg) {
	const roll::Template* t = roll::findTemplate(msg.template_id());
	if (t == nullptr) {
		return "unknown template '" + msg.template_id() + "'";
	}
	return msg.has_area() ? roll::areaProblem(*t, msg.area()) : std::string{};
}

bool rollWorkerArgs(const proto::Roll& msg, uint32_t rollNumber, const RollWorkerSetup& setup,
                    std::vector<std::string>* args, std::string* error) {
	*error = rollRequestProblem(msg);
	if (!error->empty()) {
		return false;
	}
	if (setup.worker.cardFolder.empty()) {
		*error = "no card: send SetCard first";
		return false;
	}
	if (msg.has_area() && setup.basePath.empty()) {
		*error = core::kNoSoundOpen;
		return false;
	}
	*args = {"roll", "--card", setup.worker.cardFolder, "--template", msg.template_id(),
	         "--roll", std::to_string(rollNumber), "--frames", msg.id()};
	if (msg.has_area()) {
		args->insert(args->end(), {"--area", msg.area(), "--base", setup.basePath});
	}
	if (!setup.worker.cardCacheDir.empty()) {
		args->insert(args->end(), {"--card-cache", setup.worker.cardCacheDir});
	}
	args->insert(args->end(), setup.worker.extraArgs.begin(), setup.worker.extraArgs.end());
	return true;
}

proto::FromEngine rollDoneMessage(const std::string& id, const std::string& templateId, uint32_t rollNumber,
                                  const std::string& xml, uint32_t draws, const roll::Metrics& metrics,
                                  const core::EditRequest* areaEdit) {
	proto::FromEngine out;
	proto::RollDone* done = out.mutable_roll_done();
	done->set_id(id);
	done->set_template_id(templateId);
	done->set_roll_number(rollNumber);
	done->set_xml(xml);
	done->set_draws(draws);
	proto::RollMetrics* m = done->mutable_metrics();
	m->set_peak_dbfs(metrics.peakDbfs);
	m->set_rms_dbfs(metrics.rmsDbfs);
	m->set_min_note_rms_dbfs(metrics.minNoteRmsDbfs);
	m->set_tail_rms_dbfs(metrics.tailRmsDbfs);
	if (areaEdit != nullptr) {
		proto::Edit* edit = done->mutable_area_edit();
		edit->set_drag(areaEdit->drag);
		for (const core::SettingValue& s : areaEdit->settings) {
			proto::SettingValue* v = edit->add_settings();
			v->set_name(s.name);
			if (s.value.isText) {
				v->mutable_value()->set_text(s.value.text);
			}
			else {
				v->mutable_value()->set_number(s.value.number);
			}
		}
		for (const core::CableValue& c : areaEdit->cables) {
			proto::PatchCable* cable = edit->add_cables();
			cable->mutable_cable()->set_source(c.cable.source);
			cable->mutable_cable()->set_destination(c.cable.destination);
			if (!c.cable.depthOf.empty()) {
				cable->set_depth_of(c.cable.depthOf);
			}
			cable->set_amount(c.amount);
			cable->set_polarity(c.polarity);
		}
	}
	return out;
}

proto::FromEngine rollFailedMessage(const std::string& id, const std::string& error, const std::string& freezeCode) {
	proto::FromEngine out;
	proto::RollFailed* failed = out.mutable_roll_failed();
	failed->set_id(id);
	failed->set_error(error);
	failed->set_freeze_code(freezeCode);
	return out;
}

proto::FromEngine rollAliveMessage() {
	proto::FromEngine out;
	out.mutable_heartbeat();
	return out;
}

} // namespace deluge::engine::server
