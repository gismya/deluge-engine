// The Editor sound in `serve` (E44). See live_editor.h.
#include "server/live_editor.h"

#include "core/sound_diff.h"

#include "server/editor_messages.h"
#include "server/render_messages.h"
#include "server/roll_messages.h"
#include "server/sample_files.h"
#include "server/utf8_text.h"

#include <algorithm>
#include <cstdio>

namespace deluge::engine::server {

namespace {

constexpr const char* kEditorXml = "_ENGINE/EDITOR.XML"; // the recovery copy (spec-v2 §5.7, §5.8)
constexpr const char* kSaveXml = "_ENGINE/SAVE.XML";     // a save's bytes, before they reach the card folder (E45)
// Try in a Piece and an area roll take a Synth (E52 leaves them to later tickets for a Kit).
constexpr const char* kKitNotForSynthWork = "the open sound is a Kit: this takes a Synth";

bool hasEditorPick(const proto::ToEngine& msg) {
	if (!msg.has_render_piece()) {
		return false;
	}
	const auto& picks = msg.render_piece().recipe().picks();
	return std::any_of(picks.begin(), picks.end(), [](const proto::SoundPick& p) { return p.has_editor(); });
}

proto::FromEngine soundSaved(const std::string& path, bool ok, const std::string& error) {
	proto::FromEngine out;
	auto* saved = out.mutable_sound_saved();
	saved->set_path(path);
	saved->set_ok(ok);
	saved->set_error(error);
	return out;
}

} // namespace

LiveEditor::LiveEditor(LiveFirmware& firmware, LiveThread& live, RequestHandler& next, LiveEditorConfig config)
    : firmware_(firmware), live_(live), next_(next), config_(std::move(config)) {}

bool LiveEditor::takes(const proto::ToEngine& msg) {
	switch (msg.kind_case()) {
	case proto::ToEngine::kOpenSound:
	case proto::ToEngine::kCloseSound:
	case proto::ToEngine::kEdit:
	case proto::ToEngine::kEditKit:
	case proto::ToEngine::kSliceSample:
	case proto::ToEngine::kLoadDx7Patch:
	case proto::ToEngine::kGetSoundXml:
	case proto::ToEngine::kSaveSound:
	case proto::ToEngine::kImportSample:
		return true;
	case proto::ToEngine::kRenderPiece:
		return hasEditorPick(msg);
	default:
		return false;
	}
}

bool LiveEditor::handle(const proto::ToEngine& msg, MessageSender& sender) {
	switch (msg.kind_case()) {
	// The editor (E44): live-thread jobs in the queue's order, so every Edit's one reply comes in turn.
	case proto::ToEngine::kOpenSound:
		live_.enqueue([this, request = openSoundRequestFrom(msg.open_sound())] { runOpenSound(request); });
		return true;
	case proto::ToEngine::kCloseSound:
		live_.enqueue([this] { runCloseSound(); });
		return true;
	case proto::ToEngine::kEdit:
		live_.enqueue([this, request = editRequestFrom(msg.edit())] { runEdit(request); });
		return true;
	case proto::ToEngine::kEditKit:
		live_.enqueue([this, request = msg.edit_kit()] { runEditKit(request); });
		return true;
	case proto::ToEngine::kSliceSample:
		live_.enqueue([this, request = msg.slice_sample()] { runSliceSample(request); });
		return true;
	// A DX7 bank's voice (E54): an edit, in the queue with them.
	case proto::ToEngine::kLoadDx7Patch:
		live_.enqueue([this, request = msg.load_dx7_patch()] { runLoadDx7Patch(request); });
		return true;
	case proto::ToEngine::kGetSoundXml:
		live_.enqueue([this] { runGetSoundXml(); });
		return true;
	case proto::ToEngine::kSaveSound:
		live_.enqueue([this, path = msg.save_sound().path(), overwrite = msg.save_sound().overwrite()] {
			runSaveSound(path, overwrite);
		});
		return true;
	// Bringing a WAV in (E53): a job like a save, since it writes the card folder and the overlay.
	case proto::ToEngine::kImportSample:
		live_.enqueue([this, hostPath = msg.import_sample().host_path()] { runImportSample(hostPath); });
		return true;
	// Try in a Piece (E47): an editor pick becomes the Editor sound's XML when its turn comes in the queue, so it holds
	// every Edit sent before it. A render with none goes straight on to the PiecesHandler.
	case proto::ToEngine::kRenderPiece:
		if (hasEditorPick(msg)) {
			uint64_t ticket = 0;
			{
				std::lock_guard<std::mutex> lock(editorRendersMutex_);
				const std::string& id = msg.render_piece().id();
				if (editorRenders_.count(id) != 0) {
					// As the PiecesHandler refuses an id it already holds.
					sender.send(makeErrorReply("render_piece", "a render with id '" + id + "' is already running"));
					return true;
				}
				ticket = ++editorRenderTickets_;
				editorRenders_[id] = ticket;
			}
			live_.enqueue([this, request = msg.render_piece(), ticket] { runEditorRender(request, ticket); });
			return true;
		}
		return false;
	case proto::ToEngine::kCancelRender: {
		bool queued = false;
		{
			// Held by the job while it hands its render on: a cancel then finds it in the PiecesHandler.
			std::lock_guard<std::mutex> lock(editorRendersMutex_);
			queued = editorRenders_.erase(msg.cancel_render().id()) != 0;
		}
		if (queued) {
			// Answered now, not when its turn comes (that can be a card boot away); its job then ends with no reply.
			sender.send(renderFailedMessage(msg.cancel_render().id(), "cancelled", ""));
			return true;
		}
		return false;
	}
	case proto::ToEngine::kRoll: {
		// The newest Roll is the one the user wants (spec-v2 §10.5): an area roll still queued is cancelled now.
		const proto::Roll& roll = msg.roll();
		std::optional<QueuedRoll> cancelled;
		{
			std::lock_guard<std::mutex> lock(areaRollMutex_);
			cancelled.swap(areaRoll_);
			if (roll.has_area() && config_.roll && rollRequestProblem(roll).empty()) {
				areaRoll_ = QueuedRoll{roll.id(), ++areaRollTickets_};
				live_.enqueue([this, roll, ticket = areaRoll_->ticket] { runAreaRoll(roll, ticket); });
			}
		}
		if (cancelled) {
			sender.send(rollFailedMessage(cancelled->id, "cancelled", ""));
		}
		if (roll.has_area() && config_.roll && rollRequestProblem(roll).empty()) {
			return true;
		}
		return false;
	}
	default:
		return false;
	}
}

void LiveEditor::runRecoveryCopy() {
	recoveryDue_.reset();
	writeRecoveryCopy();
}

std::optional<core::SoundState> LiveEditor::readBeforeSetup() {
	if (!sound_.open || keptSound_) {
		return std::nullopt;
	}
	return readSound();
}

void LiveEditor::reportChangesSince(const core::SoundState& before) {
	const std::optional<core::SoundState> after = readSound();
	if (after) {
		reportChangesWithoutEdit(before, *after);
	}
}

void LiveEditor::runOpenSound(const core::OpenSoundRequest& request) {
	if (!live_.booted()) {
		send(makeErrorReply("open_sound", kNotRunning));
		return;
	}
	if (live_.piecePlaying()) {
		send(makeErrorReply("open_sound", "a Piece plays live: stop it to open a sound"));
		return;
	}
	if (request.xml.empty()) {
		// A preset's path, or the sample a new Kit plays (E53).
		const std::optional<std::string> late =
		    live_.bringInLateFile(request.kitFromSample.empty() ? request.path : request.kitFromSample);
		if (!late) {
			return;
		}
		if (!late->empty()) {
			core::SoundState failed;
			failed.error = *late;
			send(soundOpenedFrom(failed, request));
			return;
		}
	}
	auto outcome = std::make_shared<Outcome<core::SoundState>>();
	firmware_.openSound(request, [outcome](core::SoundState s) { outcome->set(std::move(s)); });
	if (!await(outcome)) {
		return;
	}
	if (outcome->value->ok) {
		// A new sound: nothing of the old one's recovery copy is due.
		sound_ = EditorSound{true, request.name, request.sourcePath, 0, false, outcome->value->kind == "kit"};
		recoveryDue_.reset();
	}
	else {
		std::fprintf(stderr, "serve: editor: open failed: %s\n", outcome->value->error.c_str());
	}
	send(soundOpenedFrom(*outcome->value, request));
}

void LiveEditor::runCloseSound() {
	if (!live_.booted()) {
		return; // nothing is open
	}
	recoveryDue_.reset();
	if (live_.piecePlaying()) {
		// Unloaded already: it doesn't come back after the Piece.
		keptSound_.reset();
		keptState_.reset();
		sound_ = EditorSound{};
		return;
	}
	auto outcome = std::make_shared<Outcome<std::pair<bool, std::string>>>();
	firmware_.closeSound([outcome](bool ok, std::string err) { outcome->set({ok, std::move(err)}); });
	if (!await(outcome)) {
		return;
	}
	if (outcome->value->first || !sound_.open) {
		sound_ = EditorSound{}; // closed, or nothing was open (no reply)
		return;
	}
	send(makeErrorReply("close_sound", outcome->value->second)); // still open (busy)
}

void LiveEditor::runEdit(const core::EditRequest& request) {
	// Whole-edit refusals are ErrorReply{edit}, here in the queue's order (spec-v2 §10.3).
	if (!live_.booted()) {
		send(makeErrorReply("edit", kNotRunning));
		return;
	}
	if (live_.piecePlaying()) {
		send(makeErrorReply("edit", "a Piece plays live: stop it to edit the sound"));
		return;
	}
	// A sample the edit assigns (spec-v2 §6.3, E53): a late file goes into the overlay first. One that can't is
	// logged, and the Engine then answers from the image (an unknown path: "no such file on the card").
	for (const core::SettingValue& v : request.settings) {
		if (v.value.isText && !v.value.text.empty() && std::string_view(v.name).ends_with(".fileName")
		    && !live_.bringInLateFile(v.value.text)) {
			return; // shutting down
		}
	}
	auto outcome = std::make_shared<Outcome<core::EditResult>>();
	firmware_.edit(request, [outcome](core::EditResult r) { outcome->set(std::move(r)); });
	if (!await(outcome)) {
		return;
	}
	const core::EditResult& r = *outcome->value;
	if (!r.ok) {
		send(makeErrorReply("edit", r.error));
		return;
	}
	sound_.lastSeq = r.seq;
	if (core::changesThePreset(r)) { // the values §15 lets the user try are never in the file
		sound_.dirty = true;
	}
	if (sound_.dirty) {
		recoveryDue_ = std::chrono::steady_clock::now() + config_.recoveryDelay;
	}
	send(soundChangedFrom(r));
}

void LiveEditor::runEditKit(const proto::EditKit& request) {
	// Exactly one reply, KitChanged or ErrorReply{edit_kit}, in the queue's order with Edits (spec-v2 §13.1).
	if (!live_.booted()) {
		send(makeErrorReply("edit_kit", kNotRunning));
		return;
	}
	if (live_.piecePlaying()) {
		send(makeErrorReply("edit_kit", "a Piece plays live: stop it to edit the sound"));
		return;
	}
	if (request.change_case() == proto::EditKit::CHANGE_NOT_SET) {
		send(makeErrorReply("edit_kit", "an EditKit names its change: add_drum, remove_drum, move_drum or set_drums"));
		return;
	}
	auto outcome = std::make_shared<Outcome<core::KitChangeResult>>();
	firmware_.editKit(editKitRequestFrom(request), [outcome](core::KitChangeResult r) { outcome->set(std::move(r)); });
	if (!await(outcome)) {
		return;
	}
	const core::KitChangeResult& r = *outcome->value;
	if (!r.ok) {
		send(makeErrorReply("edit_kit", r.error));
		return;
	}
	// Every list change is in the file: the recovery copy is due, as after a SoundChanged.
	sound_.dirty = true;
	recoveryDue_ = std::chrono::steady_clock::now() + config_.recoveryDelay;
	send(kitChangedFrom(r));
}

void LiveEditor::runSliceSample(const proto::SliceSample& request) {
	// Exactly one reply, KitChanged or ErrorReply{slice_sample}, in the queue's order with Edits (spec-v2 §13.1).
	if (!live_.booted()) {
		send(makeErrorReply("slice_sample", kNotRunning));
		return;
	}
	if (live_.piecePlaying()) {
		send(makeErrorReply("slice_sample", "a Piece plays live: stop it to edit the sound"));
		return;
	}
	// A late sample goes into the overlay first, as for an Edit's fileName (spec-v2 §6.3).
	if (!request.path().empty() && !live_.bringInLateFile(request.path())) {
		return; // shutting down
	}
	auto outcome = std::make_shared<Outcome<core::KitChangeResult>>();
	firmware_.sliceSample(sliceRequestFrom(request),
	                      [outcome](core::KitChangeResult r) { outcome->set(std::move(r)); });
	if (!await(outcome)) {
		return;
	}
	const core::KitChangeResult& r = *outcome->value;
	if (!r.ok) {
		send(makeErrorReply("slice_sample", r.error));
		return;
	}
	sound_.dirty = true;
	recoveryDue_ = std::chrono::steady_clock::now() + config_.recoveryDelay;
	send(kitChangedFrom(r));
}

void LiveEditor::runLoadDx7Patch(const proto::LoadDx7Patch& request) {
	// Exactly one reply, SoundChanged or ErrorReply{load_dx7_patch}, in the queue's order with Edits (spec-v2 §10.9).
	if (!live_.booted()) {
		send(makeErrorReply("load_dx7_patch", kNotRunning));
		return;
	}
	if (live_.piecePlaying()) {
		send(makeErrorReply("load_dx7_patch", "a Piece plays live: stop it to edit the sound"));
		return;
	}
	if (request.osc() != 1) {
		send(makeErrorReply("load_dx7_patch", "wrong oscillator: only oscillator 1 can be DX7"));
		return;
	}
	// From the live card's folder, as ListDx7Bank reads it (so a bank copied in after the image was built loads too).
	const sample_files::Dx7File file = sample_files::readDx7Bank(live_.liveCard(), request.path());
	if (!file.ok) {
		send(makeErrorReply("load_dx7_patch", utf8_text::valid(file.error)));
		return;
	}
	core::Dx7LoadRequest load;
	load.seq = request.seq();
	load.bank = file.bytes;
	load.index = static_cast<int32_t>(std::min<uint32_t>(request.index(), INT32_MAX));
	load.drum = request.has_drum() ? static_cast<int32_t>(std::min<uint32_t>(request.drum(), INT32_MAX)) : -1;
	auto outcome = std::make_shared<Outcome<core::EditResult>>();
	firmware_.loadDx7Patch(load, [outcome](core::EditResult r) { outcome->set(std::move(r)); });
	if (!await(outcome)) {
		return;
	}
	const core::EditResult& r = *outcome->value;
	if (!r.ok) {
		send(makeErrorReply("load_dx7_patch", utf8_text::valid(r.error)));
		return;
	}
	sound_.lastSeq = r.seq;
	if (!r.changes.empty()) {
		sound_.dirty = true;
	}
	if (sound_.dirty) {
		recoveryDue_ = std::chrono::steady_clock::now() + config_.recoveryDelay;
	}
	send(soundChangedFrom(r));
}

std::optional<LiveEditor::Written> LiveEditor::writeEditorXml() {
	auto outcome = std::make_shared<Outcome<Written>>();
	firmware_.writeSound(kEditorXml, [outcome](bool ok, std::string xml, std::string err) {
		outcome->set({ok, std::move(xml), std::move(err)});
	});
	if (!await(outcome)) {
		return std::nullopt;
	}
	return std::move(*outcome->value);
}

std::optional<LiveEditor::Written> LiveEditor::currentSoundXml() {
	if (live_.piecePlaying()) {
		// Unloaded for the Piece: the bytes it left with.
		return keptSound_ ? Written{true, keptSound_->xml, ""} : Written{};
	}
	if (!live_.booted() || !sound_.open) {
		return Written{};
	}
	return writeEditorXml();
}

void LiveEditor::runGetSoundXml() {
	if (!live_.booted()) {
		send(makeErrorReply("get_sound_xml", kNotRunning));
		return;
	}
	const std::optional<Written> now = currentSoundXml();
	if (!now) {
		return;
	}
	if (!now->ok) {
		send(makeErrorReply("get_sound_xml", now->error.empty() ? core::kNoSoundOpen : now->error));
		return;
	}
	if (!live_.piecePlaying()) { // the GUI has what the overlay holds: nothing is due for recovery
		sound_.dirty = false;
		recoveryDue_.reset();
	}
	send(soundXmlFrom(now->xml, sound_.lastSeq));
}

void LiveEditor::runEditorRender(proto::RenderPiece request, uint64_t ticket) {
	// Still this job's render: a CancelRender that answered it took it out (and a later render may reuse the id, with
	// its own ticket). Call with editorRendersMutex_ held.
	auto ours = [this, &request, ticket] {
		const auto it = editorRenders_.find(request.id());
		return it != editorRenders_.end() && it->second == ticket;
	};
	// Ends the render here (no sound, a failed write), unless a cancel has answered it already.
	auto finish = [this, &request, &ours](const std::string& error) {
		{
			std::lock_guard<std::mutex> lock(editorRendersMutex_);
			if (!ours()) {
				return;
			}
			editorRenders_.erase(request.id());
		}
		send(renderFailedMessage(request.id(), error, ""));
	};
	{
		std::lock_guard<std::mutex> lock(editorRendersMutex_);
		if (!ours()) {
			return; // cancelled while it waited: already answered
		}
	}
	const std::optional<Written> now = currentSoundXml();
	if (!now) {
		return; // shutting down
	}
	if (!now->ok) {
		finish(now->error.empty() ? core::kNoSoundOpen : "the Editor sound couldn't be written: " + now->error);
		return;
	}
	if (sound_.kit) {
		finish(kKitNotForSynthWork); // a Part plays a Synth (spec-v2 §9); Kits aren't in E52
		return;
	}
	const std::string& xml = now->xml;
	for (proto::SoundPick& pick : *request.mutable_recipe()->mutable_picks()) {
		if (pick.has_editor()) {
			pick.mutable_xml()->set_name(sound_.name);
			pick.mutable_xml()->set_xml(xml);
		}
	}
	MessageSender* sender = live_.sender();
	std::lock_guard<std::mutex> lock(editorRendersMutex_);
	if (!ours()) {
		return; // cancelled meanwhile: already answered
	}
	editorRenders_.erase(request.id());
	if (sender == nullptr) {
		return; // no client to render for
	}
	// Handed on with the lock held, so a CancelRender that no longer finds it here finds it in the PiecesHandler.
	proto::ToEngine msg;
	*msg.mutable_render_piece() = std::move(request);
	next_.handle(msg, *sender);
}

void LiveEditor::runAreaRoll(proto::Roll request, uint64_t ticket) {
	auto ours = [this, ticket] { return areaRoll_ && areaRoll_->ticket == ticket; };
	{
		std::lock_guard<std::mutex> lock(areaRollMutex_);
		if (!ours()) {
			return; // a newer Roll answered it
		}
	}
	// No sound open: no base, and the PiecesHandler refuses an area roll without one.
	const std::optional<Written> now = currentSoundXml();
	if (!now) {
		return; // shutting down
	}
	const std::string xml = now->ok ? now->xml : std::string();
	std::string error;
	if (!now->ok && !now->error.empty()) {
		error = "the Editor sound couldn't be written: " + now->error;
	}
	else if (now->ok && sound_.kit) {
		error = kKitNotForSynthWork; // the templates are Synths (spec-v2 §8; Kit templates are §13.7's)
	}
	MessageSender* sender = live_.sender();
	std::lock_guard<std::mutex> lock(areaRollMutex_);
	if (!ours()) {
		return; // cancelled meanwhile: already answered
	}
	areaRoll_.reset();
	if (sender == nullptr) {
		return; // no client to roll for
	}
	if (!error.empty()) {
		sender->send(rollFailedMessage(request.id(), error, ""));
		return;
	}
	// Handed on with the lock held, so a newer Roll that no longer finds it here finds it in the PiecesHandler.
	config_.roll(request, xml, *sender);
}

void LiveEditor::writeRecoveryCopy() {
	if (!sound_.open || !sound_.dirty || live_.piecePlaying() || !live_.booted()) {
		return;
	}
	const std::optional<Written> w = writeEditorXml();
	if (!w) {
		return;
	}
	if (!w->ok) {
		std::fprintf(stderr, "serve: editor: the recovery copy failed: %s\n", w->error.c_str());
		return;
	}
	sound_.dirty = false;
	send(soundXmlFrom(w->xml, sound_.lastSeq));
}

void LiveEditor::runSaveSound(const std::string& path, bool overwrite) {
	// Refusals of the whole save (spec-v2 §5.8 for the Piece) are ErrorReply{save_sound}; a save that was tried
	// answers SoundSaved.
	if (!live_.booted()) {
		send(makeErrorReply("save_sound", kNotRunning));
		return;
	}
	if (live_.piecePlaying()) {
		send(makeErrorReply("save_sound", "a Piece plays live: stop it to save"));
		return;
	}
	if (!sound_.open) {
		send(makeErrorReply("save_sound", core::kNoSoundOpen));
		return;
	}
	auto fail = [&](const std::string& why) {
		std::fprintf(stderr, "serve: save %s: %s\n", path.c_str(), why.c_str());
		send(soundSaved(path, false, why));
	};
	if (const std::string why = card_folder::checkSavePath(path, sound_.kit); !why.empty()) {
		fail(why);
		return;
	}
	const card_folder::Resolved r = card_folder::resolve(live_.liveCard(), path);
	if (!r.ok) {
		fail(r.error);
		return;
	}
	if (r.exists && !r.isFile) {
		fail(r.path + " isn't a file");
		return;
	}
	if (r.exists && !overwrite) {
		fail("exists");
		return;
	}
	// The firmware's writer, into the overlay at _ENGINE/SAVE.XML; its bytes reach the file's own overlay path only
	// once they are in the card folder, so a save that fails never leaves the live Engine playing bytes the folder,
	// the render workers and Send don't have.
	auto written = std::make_shared<Outcome<Written>>();
	firmware_.writeSound(kSaveXml, [written](bool ok, std::string xml, std::string err) {
		written->set({ok, std::move(xml), std::move(err)});
	});
	if (!await(written)) {
		return;
	}
	if (!written->value->ok) {
		fail(written->value->error);
		return;
	}
	const card_folder::Saved saved = card_folder::save(live_.liveCard(), r.path, written->value->xml, overwrite);
	if (!saved.ok) {
		fail(saved.error);
		return;
	}
	auto put = std::make_shared<Outcome<std::pair<bool, std::string>>>();
	firmware_.putCardFile(saved.path, written->value->xml,
	                      [put](bool ok, std::string err) { put->set({ok, std::move(err)}); });
	if (!await(put)) {
		live_.overlayHolds(saved.path, std::nullopt);
		return;
	}
	if (put->value->first) {
		live_.overlayHolds(saved.path, saved.stamp); // the overlay holds the folder's bytes
	}
	else {
		// Saved, but the overlay may hold part of it: the late-file check copies the folder's file when it's named.
		live_.overlayHolds(saved.path, std::nullopt);
		std::fprintf(stderr, "serve: save %s: into the overlay: %s\n", saved.path.c_str(), put->value->second.c_str());
	}
	const std::string file = saved.path.substr(saved.path.rfind('/') + 1);
	const std::string name = file.substr(0, file.size() - 4); // checkSavePath: it ends in .XML
	auto named = std::make_shared<Outcome<std::pair<bool, std::string>>>();
	firmware_.nameSound(name, saved.path, [named](bool ok, std::string err) { named->set({ok, std::move(err)}); });
	if (!await(named)) {
		return;
	}
	if (!named->value->first) {
		std::fprintf(stderr, "serve: save %s: naming the sound: %s\n", saved.path.c_str(), named->value->second.c_str());
	}
	sound_.name = name;
	sound_.sourcePath = saved.path;
	std::fprintf(stderr, "serve: saved %s (%llu bytes)\n", saved.path.c_str(),
	             static_cast<unsigned long long>(saved.stamp.size));
	send(soundSaved(saved.path, true, ""));
	// The card image refreshes as a same-folder SetCard does: its CardStatus, Catalog and Genres come after SoundSaved.
	if (MessageSender* sender = live_.sender()) {
		proto::ToEngine refresh;
		refresh.mutable_set_card()->set_folder(live_.liveCard());
		next_.handle(refresh, *sender);
	}
}

void LiveEditor::runImportSample(const std::string& hostPath) {
	// Spec-v2 §13.3: a refusal of the whole import (no card) is ErrorReply{import_sample}; an import that was tried
	// answers SampleImported, ok or not.
	if (!live_.booted()) {
		send(makeErrorReply("import_sample", kNotRunning));
		return;
	}
	const sample_files::Imported imported = sample_files::importSample(live_.liveCard(), hostPath);
	proto::FromEngine reply;
	auto* r = reply.mutable_sample_imported();
	r->set_host_path(hostPath);
	r->set_ok(imported.ok);
	r->set_error(utf8_text::valid(imported.error)); // card_folder's errors may name what's on the disk
	r->set_card_path(imported.cardPath);
	if (!imported.ok) {
		std::fprintf(stderr, "serve: import %s: %s\n", hostPath.c_str(), imported.error.c_str());
		send(reply);
		return;
	}
	// Into the live Engine's overlay (spec-v2 §6.3), so an edit can assign it at once.
	auto put = std::make_shared<Outcome<std::pair<bool, std::string>>>();
	firmware_.putCardFile(imported.cardPath, imported.bytes,
	                      [put](bool ok, std::string err) { put->set({ok, std::move(err)}); });
	if (!await(put)) {
		live_.overlayHolds(imported.cardPath, std::nullopt);
		return;
	}
	if (put->value->first) {
		live_.overlayHolds(imported.cardPath, card_folder::Stamp{imported.size, imported.mtimeNs});
	}
	else {
		// In the card folder: the late-file check copies it when an edit names it.
		live_.overlayHolds(imported.cardPath, std::nullopt);
		std::fprintf(stderr, "serve: import %s: into the overlay: %s\n", imported.cardPath.c_str(),
		             put->value->second.c_str());
	}
	std::fprintf(stderr, "serve: imported %s as %s (%llu bytes)\n", hostPath.c_str(), imported.cardPath.c_str(),
	             static_cast<unsigned long long>(imported.size));
	send(reply);
	// The card image refreshes as a save's does (spec-v2 §6.1 step 5): CardStatus, Catalog and Genres follow.
	if (MessageSender* sender = live_.sender()) {
		proto::ToEngine refresh;
		refresh.mutable_set_card()->set_folder(live_.liveCard());
		next_.handle(refresh, *sender);
	}
}

bool LiveEditor::keepSoundForPiece(std::string* error) {
	keptSound_.reset();
	keptState_.reset();
	if (!sound_.open) {
		return true;
	}
	keptState_ = readSound();
	const std::optional<Written> w = writeEditorXml();
	if (!w) {
		error->clear(); // shutting down
		return false;
	}
	if (!w->ok) {
		*error = "the Editor sound couldn't be kept for after the Piece: " + w->error;
		return false;
	}
	recoveryDue_.reset();
	if (sound_.dirty) {
		sound_.dirty = false;
		send(soundXmlFrom(w->xml, sound_.lastSeq)); // the GUI's copy holds every edit while the sound is away
	}
	core::OpenSoundRequest kept;
	kept.xml = w->xml;
	kept.name = sound_.name;
	kept.sourcePath = sound_.sourcePath;
	keptSound_ = std::move(kept);
	return true;
}

void LiveEditor::reopenKeptSound() {
	if (!keptSound_) {
		return;
	}
	const core::OpenSoundRequest request = std::move(*keptSound_);
	keptSound_.reset();
	auto outcome = std::make_shared<Outcome<core::SoundState>>();
	firmware_.openSound(request, [outcome](core::SoundState s) { outcome->set(std::move(s)); });
	if (!await(outcome)) {
		return;
	}
	if (outcome->value->ok) {
		// The preset's values are the same: no SoundOpened, so the GUI's undo stays as it is. What the XML doesn't
		// hold came back as the Song and a new clip have it (spec-v2 §15): the GUI hears what moved.
		if (keptState_) {
			reportChangesWithoutEdit(*keptState_, *outcome->value);
		}
		keptState_.reset();
		return;
	}
	keptState_.reset();
	std::fprintf(stderr, "serve: editor: the sound didn't load again after the Piece: %s\n",
	             outcome->value->error.c_str());
	sound_ = EditorSound{};
	core::SoundState failed = *outcome->value;
	failed.error = "it didn't load again after the Piece: " + failed.error;
	proto::FromEngine dropped = soundOpenedFrom(failed, request);
	dropped.mutable_sound_opened()->set_engine_initiated(true); // answers no OpenSound (spec-v2 §10.3)
	send(dropped);
}

std::optional<core::SoundState> LiveEditor::readSound() {
	auto outcome = std::make_shared<Outcome<core::SoundState>>();
	firmware_.soundState([outcome](core::SoundState s) { outcome->set(std::move(s)); });
	if (!await(outcome) || !outcome->value->ok) {
		return std::nullopt;
	}
	return std::move(*outcome->value);
}

// With the reverb's ducking at Auto, the AudioEngine copies the sidechain's attack, release and sync from the sound
// sending the most reverb at its next reverb update (a render), so those three hidden values in `after` can be one
// update stale; the next report or Edit reply carries the move.
void LiveEditor::reportChangesWithoutEdit(const core::SoundState& before, const core::SoundState& after) {
	core::EditResult r;
	r.ok = true;
	r.seq = 0; // answers no Edit
	core::diffSound(before, after, &r);
	if (r.changes.empty() && r.cableChanges.empty() && !r.hiddenChanged && r.options.empty()) {
		return;
	}
	if (core::changesThePreset(r)) {
		sound_.dirty = true;
		recoveryDue_ = std::chrono::steady_clock::now() + config_.recoveryDelay;
	}
	send(soundChangedFrom(r));
}

void LiveEditor::send(const proto::FromEngine& msg) {
	if (MessageSender* s = live_.sender()) {
		s->send(msg);
	}
}

} // namespace deluge::engine::server
