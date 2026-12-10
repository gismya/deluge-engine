// Starting sounds in the protocol (E49, spec-v2 §10.5): Templates, the roll worker's command line, RollDone and
// RollFailed. Portable: no firmware.
#pragma once

#include "proto/engine.pb.h"
#include "core/engine.h"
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
	std::string basePath;               // an area roll's base: the Editor sound's XML in a file; empty: none
};

// The roll worker's arguments: `roll --card FOLDER --template ID --roll N --frames ID [--area A --base FILE]
// [--card-cache DIR] [extra...]`. False with why for a Roll the Engine can't run: an unknown template, an area that
// isn't one or that the template draws nothing in, no card, an area roll with no Editor sound (`basePath` empty).
bool rollWorkerArgs(const proto::Roll& msg, uint32_t rollNumber, const RollWorkerSetup& setup,
                    std::vector<std::string>* args, std::string* error);
// Why a Roll can't run before any base is written (the template and area checks of rollWorkerArgs): empty when it can.
std::string rollRequestProblem(const proto::Roll& msg);
// The GUI's wording (G26, spec-v2 §10.5): an area roll with no Editor sound.
inline constexpr const char* kNoEditorSound = "no sound is open in the editor";

// `areaEdit`: an area roll's edit (RollDone.area_edit, spec-v2 §8.5), a non-drag Edit; null for a whole roll.
proto::FromEngine rollDoneMessage(const std::string& id, const std::string& templateId, uint32_t rollNumber,
                                  const std::string& xml, uint32_t draws, const roll::Metrics& metrics,
                                  const core::EditRequest* areaEdit = nullptr);
proto::FromEngine rollFailedMessage(const std::string& id, const std::string& error, const std::string& freezeCode);
// What a roll worker sends while it works, so serve doesn't take it for a hang: a Heartbeat, never passed on.
proto::FromEngine rollAliveMessage();

} // namespace deluge::engine::server
