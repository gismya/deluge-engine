// Starting sounds in the protocol (E49, spec-v2 §10.5): Templates, the roll worker's command line, RollDone and
// RollFailed. Portable: no firmware.
#pragma once

#include "proto/engine.pb.h"
#include "roll/metrics.h"

#include <cstdint>
#include <string>
#include <vector>

namespace deluge::engine::server {

// Templates{templates[]{id, name, areas[]}}: every built-in template, in spec-v2 §8.1's order. `areas` are the areas
// its ranges draw in (spec-v2 §8.5).
proto::FromEngine templatesMessage();

struct RollWorkerSetup {
	std::string cardFolder;
	std::string cardCacheDir;
	std::vector<std::string> extraArgs; // `serve --test-roll-arg`
};

// The roll worker's arguments: `roll --card FOLDER --template ID --roll N --frames ID [--card-cache DIR] [extra...]`.
// False with why for a Roll the Engine can't run: no card, an unknown template, an area roll (E50).
bool rollWorkerArgs(const proto::Roll& msg, uint32_t rollNumber, const RollWorkerSetup& setup,
                    std::vector<std::string>* args, std::string* error);

proto::FromEngine rollDoneMessage(const std::string& id, const std::string& templateId, uint32_t rollNumber,
                                  const std::string& xml, uint32_t draws, const roll::Metrics& metrics);
proto::FromEngine rollFailedMessage(const std::string& id, const std::string& error, const std::string& freezeCode);
// What a roll worker sends while it works, so serve doesn't take it for a hang: a Heartbeat, never passed on.
proto::FromEngine rollAliveMessage();

} // namespace deluge::engine::server
