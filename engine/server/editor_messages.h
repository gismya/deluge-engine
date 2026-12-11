// The editor's messages (E44, spec-v2 §10.3) to and from the Engine API's types (core/engine.h). Pure: protobuf and
// the API's structs, no firmware.
#pragma once

#include "core/engine.h"
#include "proto/engine.pb.h"

namespace deluge::engine::server {

core::OpenSoundRequest openSoundRequestFrom(const proto::OpenSound& msg);
core::EditRequest editRequestFrom(const proto::Edit& msg);
// An EditKit with no change set reads as an AddDrum after -1 with no XML; the handler refuses it before (E52).
core::EditKitRequest editKitRequestFrom(const proto::EditKit& msg);
// SliceSample (E58): the request as the Engine API takes it; the Engine checks its rules.
core::SliceRequest sliceRequestFrom(const proto::SliceSample& msg);

// SoundOpened from what openSound() gave; a failed open echoes the request's name and source path.
proto::FromEngine soundOpenedFrom(const core::SoundState& state, const core::OpenSoundRequest& request);
// SoundChanged from an edit() that ran (ok). One that didn't run is an ErrorReply{edit} instead.
proto::FromEngine soundChangedFrom(const core::EditResult& result);
proto::FromEngine soundXmlFrom(const std::string& xml, uint64_t seq);
// KitChanged from an editKit() that ran (ok). One that didn't is an ErrorReply{edit_kit} instead (E52).
proto::FromEngine kitChangedFrom(const core::KitChangeResult& result);

} // namespace deluge::engine::server
