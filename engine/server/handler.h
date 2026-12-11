// Extension seam for protocol command handlers (E10, extended by E12, E15, E16, E19).
#pragma once

#include "proto/engine.pb.h"
#include <cstdint>
#include <string>
#include <vector>

namespace deluge::engine::server {

// Capability strings advertised in Hello.capabilities (v1 spec §7.2, v2 spec-v2 §10.1).
// Each v2 capability is advertised only from the ticket that implements it (E41 advertises none of the v2 ones; E61's
// SendHandler advertises kSendToDeluge).
namespace capabilities {
inline constexpr const char* kSetups = "setups";
inline constexpr const char* kAudition = "audition";
inline constexpr const char* kPieces = "pieces";
inline constexpr const char* kRender = "render";
inline constexpr const char* kPlayLive = "play_live";

inline constexpr const char* kEditor = "editor";
inline constexpr const char* kSave = "save";
inline constexpr const char* kSendToDeluge = "send_to_deluge";
inline constexpr const char* kRoll = "roll";
inline constexpr const char* kTryInPiece = "try_in_piece";
inline constexpr const char* kTryUnsaved = "try_unsaved";
inline constexpr const char* kKits = "kits";
inline constexpr const char* kSamples = "samples"; // E53: ListFolder, GetWaveform, ImportSample, kit_from_sample
inline constexpr const char* kDx7Banks = "dx7_banks"; // E54: ListDx7Bank, LoadDx7Patch
} // namespace capabilities

struct HeartbeatStats {
	uint32_t voices = 0;
	float cpuLoad = 0.0f;
	uint64_t underruns = 0;
};

// Thread-safe outbound frame sink passed to RequestHandler and async producers (workers, pump, freeze callback).
class MessageSender {
public:
	virtual ~MessageSender() = default;
	virtual bool send(const proto::FromEngine& msg) = 0;
};

// Returns the proto field name of `msg`'s active oneof kind (e.g. "set_card"), or "unknown" if unset.
const char* commandName(const proto::ToEngine& msg);

// Builds a FromEngine envelope holding an ErrorReply.
proto::FromEngine makeErrorReply(const std::string& command, const std::string& message);

// Base handler for `deluge-engine serve`.
// E10 uses this directly (empty capabilities, zeroed heartbeats, ErrorReply for every command other than Shutdown).
// E15 overrides SetCard/RenderPiece/CancelRender + capabilities {"pieces", "render"}.
// E16 (PlayerHandler, in front of the PiecesHandler) takes Play/Seek/Stop/Audition(.wav)/SetDevices(audio).
// E12 overrides SetCard(live boot)/SetSetup/Note/Audition(preset)/SetDevices(midi)/Freeze + {"setups", "audition"}.
// E19 overrides PlayPiece/StopPiece + "play_live".
// E44 (LiveHandler) takes OpenSound/CloseSound/Edit/GetSoundXml + "editor"; its LiveEditor (E64) runs them.
// E49 (PiecesHandler) takes Roll + "roll", and sends Templates after Genres.
class RequestHandler {
public:
	virtual ~RequestHandler() = default;

	virtual std::vector<std::string> capabilities() const { return {}; }
	virtual HeartbeatStats heartbeatStats() const { return {}; }

	// Called once a client has connected and Hello has gone out, before any command: a handler may send what the
	// spec says goes out at start (E16: Devices). `sender` stays valid until onShutdown().
	virtual void onConnect(MessageSender& sender) { (void)sender; }

	// Handle any ToEngine message other than Shutdown (which the server handles directly).
	virtual void handle(const proto::ToEngine& msg, MessageSender& sender);

	// Called once when Shutdown arrives or the client disconnects.
	virtual void onShutdown() {}
};

} // namespace deluge::engine::server
