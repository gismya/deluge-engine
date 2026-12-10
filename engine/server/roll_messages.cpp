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

bool rollWorkerArgs(const proto::Roll& msg, uint32_t rollNumber, const RollWorkerSetup& setup,
                    std::vector<std::string>* args, std::string* error) {
	if (msg.has_area()) {
		*error = "area rolls aren't built yet (E50): roll the whole sound";
		return false;
	}
	if (roll::findTemplate(msg.template_id()) == nullptr) {
		*error = "unknown template '" + msg.template_id() + "'";
		return false;
	}
	if (setup.cardFolder.empty()) {
		*error = "no card: send SetCard first";
		return false;
	}
	*args = {"roll", "--card", setup.cardFolder, "--template", msg.template_id(), "--roll", std::to_string(rollNumber),
	         "--frames", msg.id()};
	if (!setup.cardCacheDir.empty()) {
		args->insert(args->end(), {"--card-cache", setup.cardCacheDir});
	}
	args->insert(args->end(), setup.extraArgs.begin(), setup.extraArgs.end());
	return true;
}

proto::FromEngine rollDoneMessage(const std::string& id, const std::string& templateId, uint32_t rollNumber,
                                  const std::string& xml, uint32_t draws, const roll::Metrics& metrics) {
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
