// The editor's messages (E44, spec-v2 §10.3) to and from the Engine API's types (core/engine.h). Pure: protobuf and
// the API's structs, no firmware.
#pragma once

#include "core/engine.h"
#include "proto/engine.pb.h"

namespace deluge::engine::server {

core::OpenSoundRequest openSoundRequestFrom(const proto::OpenSound& msg);
core::EditRequest editRequestFrom(const proto::Edit& msg);

// SoundOpened from what openSound() gave; a failed open keeps the name the GUI asked for.
proto::FromEngine soundOpenedFrom(const core::SoundState& state, const std::string& requestedName);
// SoundChanged from an edit() that ran (ok). One that didn't run is an ErrorReply{edit} instead.
proto::FromEngine soundChangedFrom(const core::EditResult& result);
proto::FromEngine soundXmlFrom(const std::string& xml, uint64_t seq);

} // namespace deluge::engine::server
