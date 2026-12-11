// C++ unit tests for protocol framing, RequestHandler dispatch, and serveClientFd (E10, spec §7.1, §7.2).

#include "server/framing.h"
#include "server/handler.h"
#include "server/pieces_handler.h"
#include "server/render_messages.h"
#include "server/send_handler.h"
#include "server/server.h"

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <optional>
#include <sstream>
#include <poll.h>
#include <string>
#include <sys/socket.h>
#include <sys/wait.h>
#include <thread>
#include <unistd.h>
#include <vector>

namespace srv = deluge::engine::server;
namespace epb = deluge::engine::proto;

namespace {

int gFailures = 0;

#define CHECK(cond)                                                                                                    \
	do {                                                                                                               \
		if (!(cond)) {                                                                                                 \
			std::fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);                                       \
			++gFailures;                                                                                               \
		}                                                                                                              \
	} while (0)

void testLengthEncoding() {
	uint8_t buf[4];
	srv::encodeLengthLE(0x12345678u, buf);
	CHECK(buf[0] == 0x78 && buf[1] == 0x56 && buf[2] == 0x34 && buf[3] == 0x12);
	CHECK(srv::decodeLengthLE(buf) == 0x12345678u);

	srv::encodeLengthLE(0u, buf);
	CHECK(srv::decodeLengthLE(buf) == 0u);
	srv::encodeLengthLE(srv::kMaxFrameBytes, buf);
	CHECK(srv::decodeLengthLE(buf) == srv::kMaxFrameBytes);
}

void testFrameBufferChunkedAndOversized() {
	srv::FrameBuffer fb;
	std::string out;
	CHECK(fb.next(out) == srv::FrameBuffer::Status::NeedMore);

	// Feed a 5-byte frame 1 byte at a time.
	uint8_t raw[9] = {5, 0, 0, 0, 'h', 'e', 'l', 'l', 'o'};
	for (int i = 0; i < 8; ++i) {
		fb.append(&raw[i], 1);
		CHECK(fb.next(out) == srv::FrameBuffer::Status::NeedMore);
	}
	fb.append(&raw[8], 1);
	CHECK(fb.next(out) == srv::FrameBuffer::Status::Frame);
	CHECK(out == "hello");
	CHECK(fb.bufferedBytes() == 0);

	// Zero-length frame works.
	uint8_t zero[4] = {0, 0, 0, 0};
	fb.append(zero, 4);
	CHECK(fb.next(out) == srv::FrameBuffer::Status::Frame);
	CHECK(out.empty());

	// Frame exceeding 16 MiB is rejected cleanly without waiting for payload bytes.
	uint8_t tooBig[4];
	srv::encodeLengthLE(srv::kMaxFrameBytes + 1u, tooBig);
	fb.append(tooBig, 4);
	CHECK(fb.next(out) == srv::FrameBuffer::Status::FrameTooLarge);
}

void testSocketpairProtoRoundTrip() {
	int fds[2];
	CHECK(::socketpair(AF_UNIX, SOCK_STREAM, 0, fds) == 0);

	epb::ToEngine sent;
	sent.mutable_set_card()->set_folder("/cards/cc0");
	CHECK(srv::writeProtoFrame(fds[0], sent));

	epb::ToEngine got;
	CHECK(srv::readProtoFrame(fds[1], got) == srv::ReadStatus::Ok);
	CHECK(got.kind_case() == epb::ToEngine::kSetCard);
	CHECK(got.set_card().folder() == "/cards/cc0");

	::close(fds[0]);
	CHECK(srv::readProtoFrame(fds[1], got) == srv::ReadStatus::Eof);
	::close(fds[1]);
}

class CustomHandler final : public srv::RequestHandler {
public:
	std::vector<std::string> capabilities() const override { return {"pieces", "render"}; }
	srv::HeartbeatStats heartbeatStats() const override { return {7, 0.25f, 2}; }

	void handle(const epb::ToEngine& msg, srv::MessageSender& sender) override {
		if (msg.kind_case() == epb::ToEngine::kSetCard) {
			epb::FromEngine reply;
			reply.mutable_card_status()->mutable_ready();
			sender.send(reply);
			return;
		}
		srv::RequestHandler::handle(msg, sender);
	}

	void onShutdown() override { ++shutdownCount; }

	int shutdownCount = 0;
};

void testServeLoopAndExtensionSeam() {
	int fds[2];
	CHECK(::socketpair(AF_UNIX, SOCK_STREAM, 0, fds) == 0);

	srv::ServerConfig cfg;
	cfg.engineVersion = "1.3.0-engine-test";
	cfg.firmwareCommit = "deadbeef";
	cfg.heartbeatInterval = std::chrono::milliseconds(25);
	CustomHandler handler;

	int serverRc = -1;
	std::thread serverThread([&]() { serverRc = srv::serveClientFd(fds[0], cfg, handler); });

	// 1. First message is Hello with custom capabilities.
	epb::FromEngine msg;
	CHECK(srv::readProtoFrame(fds[1], msg) == srv::ReadStatus::Ok);
	CHECK(msg.kind_case() == epb::FromEngine::kHello);
	CHECK(msg.hello().protocol_version() == epb::PROTOCOL_VERSION_CURRENT);
	CHECK(msg.hello().engine_version() == "1.3.0-engine-test");
	CHECK(msg.hello().firmware_commit() == "deadbeef");
	CHECK(msg.hello().capabilities_size() == 2);
	CHECK(msg.hello().capabilities(0) == "pieces");

	// 2. Heartbeat reflects handler.heartbeatStats().
	CHECK(srv::readProtoFrame(fds[1], msg) == srv::ReadStatus::Ok);
	CHECK(msg.kind_case() == epb::FromEngine::kHeartbeat);
	CHECK(msg.heartbeat().voices() == 7);
	CHECK(msg.heartbeat().underruns() == 2);

	// 3. Handled message (SetCard) routes to CustomHandler -> CardStatus.ready.
	epb::ToEngine setCard;
	setCard.mutable_set_card()->set_folder("/tmp/card");
	CHECK(srv::writeProtoFrame(fds[1], setCard));
	do {
		CHECK(srv::readProtoFrame(fds[1], msg) == srv::ReadStatus::Ok);
	} while (msg.kind_case() == epb::FromEngine::kHeartbeat);
	CHECK(msg.kind_case() == epb::FromEngine::kCardStatus);
	CHECK(msg.card_status().state_case() == epb::CardStatus::kReady);

	// 4. Unhandled message falls back to ErrorReply naming the command.
	epb::ToEngine play;
	play.mutable_play()->set_wav_path("/tmp/a.wav");
	CHECK(srv::writeProtoFrame(fds[1], play));
	do {
		CHECK(srv::readProtoFrame(fds[1], msg) == srv::ReadStatus::Ok);
	} while (msg.kind_case() == epb::FromEngine::kHeartbeat);
	CHECK(msg.kind_case() == epb::FromEngine::kError);
	CHECK(msg.error().command() == "play");

	// 5. Malformed protobuf bytes get an ErrorReply and keep the connection alive.
	CHECK(srv::writeFrame(fds[1], std::string("\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff", 11)));
	do {
		CHECK(srv::readProtoFrame(fds[1], msg) == srv::ReadStatus::Ok);
	} while (msg.kind_case() == epb::FromEngine::kHeartbeat);
	CHECK(msg.kind_case() == epb::FromEngine::kError);
	CHECK(msg.error().command() == "parse");

	// 5b. Empty ToEngine (unset oneof) gets an ErrorReply naming "unknown".
	epb::ToEngine empty;
	CHECK(srv::writeProtoFrame(fds[1], empty));
	do {
		CHECK(srv::readProtoFrame(fds[1], msg) == srv::ReadStatus::Ok);
	} while (msg.kind_case() == epb::FromEngine::kHeartbeat);
	CHECK(msg.kind_case() == epb::FromEngine::kError);
	CHECK(msg.error().command() == "unknown");

	// 6. Shutdown cleanly terminates serveClientFd and calls onShutdown().
	epb::ToEngine shutdown;
	shutdown.mutable_shutdown();
	CHECK(srv::writeProtoFrame(fds[1], shutdown));

	serverThread.join();
	::close(fds[0]);
	::close(fds[1]);

	CHECK(serverRc == 0);
	CHECK(handler.shutdownCount == 1);
}

// Reads one frame if one starts within `waitMs` (a limit for a broken build, not a speed): false when none does.
bool readWithin(int fd, epb::FromEngine& msg, int waitMs) {
	struct pollfd pfd {};
	pfd.fd = fd;
	pfd.events = POLLIN;
	if (::poll(&pfd, 1, waitMs) <= 0) {
		return false;
	}
	return srv::readProtoFrame(fd, msg) == srv::ReadStatus::Ok;
}

// onShutdown blocks until the test lets it go, as LiveHandler's does while a first boot builds the card image.
class SlowShutdownHandler final : public srv::RequestHandler {
public:
	srv::HeartbeatStats heartbeatStats() const override { return {5, 0.5f, 1}; }
	void handle(const epb::ToEngine& msg, srv::MessageSender& sender) override {
		if (msg.kind_case() == epb::ToEngine::kSetCard && stopOnSetCard) {
			srv::requestServerStop(); // what LiveHandler's onRestart does on a card change
			return;
		}
		srv::RequestHandler::handle(msg, sender);
	}
	void onShutdown() override {
		std::unique_lock<std::mutex> lock(mutex);
		inside = true;
		cv.wait(lock, [&] { return released; });
		++shutdownCount;
	}
	void release() {
		{
			std::lock_guard<std::mutex> lock(mutex);
			released = true;
		}
		cv.notify_all();
	}
	bool stopOnSetCard = false;
	std::atomic<bool> inside{false};
	std::atomic<int> shutdownCount{0};

private:
	std::mutex mutex;
	std::condition_variable cv;
	bool released = false;
};

// E24 (spec §7.7): Heartbeats go on while onShutdown waits, until it returns; then the socket closes. Without them a
// card change during the first card build looked like a HANG to the app instead of a planned restart. No timing: the
// handler is held until the test has seen the Heartbeats, and each read has a 10 s limit.
void testHeartbeatsWhileShuttingDown(bool byStop) {
	int fds[2];
	CHECK(::socketpair(AF_UNIX, SOCK_STREAM, 0, fds) == 0);
	srv::ServerConfig cfg;
	cfg.heartbeatInterval = std::chrono::milliseconds(25);
	SlowShutdownHandler handler;
	handler.stopOnSetCard = byStop;
	int serverRc = -1;
	std::thread serverThread([&]() { serverRc = srv::serveClientFd(fds[0], cfg, handler); });

	epb::FromEngine msg;
	CHECK(readWithin(fds[1], msg, 10000) && msg.kind_case() == epb::FromEngine::kHello);
	epb::ToEngine stop;
	if (byStop) {
		stop.mutable_set_card()->set_folder("/cards/other");
	}
	else {
		stop.mutable_shutdown();
	}
	CHECK(srv::writeProtoFrame(fds[1], stop));
	// Heartbeats sent before the stop may still be unread (one or two: this thread reads as they come), so count only
	// those read after onShutdown was inside, and want more than could have been waiting.
	int duringShutdown = 0;
	while (duringShutdown < 5) {
		const bool wasInside = handler.inside.load();
		if (!readWithin(fds[1], msg, 10000)) {
			std::fprintf(stderr, "no Heartbeat while onShutdown waits (inside=%d)\n", handler.inside.load() ? 1 : 0);
			CHECK(false);
			break;
		}
		CHECK(msg.kind_case() == epb::FromEngine::kHeartbeat);
		CHECK(msg.heartbeat().voices() == 5);
		if (wasInside) {
			++duringShutdown;
		}
	}
	CHECK(handler.shutdownCount.load() == 0);
	handler.release();
	serverThread.join(); // returns once onShutdown has; runServer then closes the socket
	::close(fds[0]);
	// Nothing after the Heartbeats already on their way.
	srv::ReadStatus st;
	do {
		st = srv::readProtoFrame(fds[1], msg);
	} while (st == srv::ReadStatus::Ok && msg.kind_case() == epb::FromEngine::kHeartbeat);
	CHECK(st == srv::ReadStatus::Eof);
	::close(fds[1]);
	CHECK(serverRc == 0);
	CHECK(handler.shutdownCount.load() == 1);
}

void testFormatTrace() {
	epb::FromEngine msg;
	msg.mutable_hello()->set_protocol_version(epb::PROTOCOL_VERSION_CURRENT);
	msg.mutable_hello()->set_engine_version("v2");
	std::string text = srv::formatTrace(msg);
	CHECK(text.find("hello") != std::string::npos);
	CHECK(text.find("protocol_version: 6") != std::string::npos);
	CHECK(text.find('\n') == std::string::npos);
}

// E41 (spec-v2 §10.1, §10.3-§10.6): round-trip every v2 message, Value oneof, SoundPick oneof, and verify
// RequestHandler answers every new command with ErrorReply naming it.
void testProtocolV2MessagesAndUnimplemented() {
	CHECK(epb::PROTOCOL_VERSION_CURRENT == 6); // 3: E52's Kits; 4: E53's samples; 5: E54's DX7 banks; 6: E58's slicer
	CHECK(std::string(srv::capabilities::kSamples) == "samples");
	CHECK(std::string(srv::capabilities::kDx7Banks) == "dx7_banks");
	CHECK(std::string(srv::capabilities::kEditor) == "editor");
	CHECK(std::string(srv::capabilities::kSave) == "save");
	CHECK(std::string(srv::capabilities::kSendToDeluge) == "send_to_deluge");
	CHECK(std::string(srv::capabilities::kRoll) == "roll");
	CHECK(std::string(srv::capabilities::kTryInPiece) == "try_in_piece");
	CHECK(std::string(srv::capabilities::kTryUnsaved) == "try_unsaved");
	CHECK(std::string(srv::capabilities::kKits) == "kits");

	// Value oneof (number and text)
	{
		epb::Value num;
		num.set_number(-2147483648LL);
		std::string bytes;
		CHECK(num.SerializeToString(&bytes));
		epb::Value got;
		CHECK(got.ParseFromString(bytes));
		CHECK(got.kind_case() == epb::Value::kNumber && got.number() == -2147483648LL);

		epb::Value txt;
		txt.set_text("analogSaw");
		CHECK(txt.SerializeToString(&bytes));
		CHECK(got.ParseFromString(bytes));
		CHECK(got.kind_case() == epb::Value::kText && got.text() == "analogSaw");
	}

	// SoundPick oneof (path, xml, editor)
	{
		epb::SoundPick p1;
		p1.set_part(1);
		p1.set_path("SYNTHS/A.XML");
		epb::SoundPick p2;
		p2.set_part(2);
		p2.mutable_xml()->set_name("My Bass");
		p2.mutable_xml()->set_xml("<sound/>");
		epb::SoundPick p3;
		p3.set_part(3);
		p3.mutable_editor();

		std::string b1, b2, b3;
		CHECK(p1.SerializeToString(&b1) && p2.SerializeToString(&b2) && p3.SerializeToString(&b3));
		epb::SoundPick g1, g2, g3;
		CHECK(g1.ParseFromString(b1) && g2.ParseFromString(b2) && g3.ParseFromString(b3));
		CHECK(g1.sound_case() == epb::SoundPick::kPath && g1.path() == "SYNTHS/A.XML");
		CHECK(g2.sound_case() == epb::SoundPick::kXml && g2.xml().name() == "My Bass" && g2.xml().xml() == "<sound/>");
		CHECK(g3.sound_case() == epb::SoundPick::kEditor && g3.has_editor());
	}

	// E47: an XML pick is kept with its XML (spec-v2 §9); an editor pick reaching it (no live Engine replaced it, or a
	// PlayPiece) is refused by name.
	{
		epb::Recipe r;
		r.set_genre("techno-dub");
		auto* p = r.add_picks();
		p->set_part(1);
		p->mutable_xml()->set_name("Bass");
		p->mutable_xml()->set_xml("<sound/>");
		deluge::engine::core::PieceRequest out;
		std::string err;
		CHECK(srv::pieceRequestFromRecipe(r, &out, &err));
		CHECK(out.picks.size() == 1 && out.picks[0].index == 1 && !out.picks[0].lane && out.picks[0].path.empty()
		      && out.picks[0].xml == "<sound/>");

		r.mutable_picks(0)->mutable_editor();
		err.clear();
		CHECK(!srv::pieceRequestFromRecipe(r, &out, &err) && err.find("editor pick") != std::string::npos);
	}

	// Round-trip every new ToEngine and FromEngine message over a socketpair.
	int fds[2];
	CHECK(::socketpair(AF_UNIX, SOCK_STREAM, 0, fds) == 0);

	auto roundTripTo = [&](const epb::ToEngine& sent, epb::ToEngine& got) {
		CHECK(srv::writeProtoFrame(fds[0], sent));
		CHECK(srv::readProtoFrame(fds[1], got) == srv::ReadStatus::Ok);
		CHECK(got.kind_case() == sent.kind_case());
	};
	auto roundTripFrom = [&](const epb::FromEngine& sent, epb::FromEngine& got) {
		CHECK(srv::writeProtoFrame(fds[0], sent));
		CHECK(srv::readProtoFrame(fds[1], got) == srv::ReadStatus::Ok);
		CHECK(got.kind_case() == sent.kind_case());
	};

	// SetSetup editor_channel & SetupApplied editor fields
	{
		epb::ToEngine sent, got;
		sent.mutable_set_setup()->set_editor_channel(16);
		roundTripTo(sent, got);
		CHECK(got.set_setup().editor_channel() == 16);

		epb::FromEngine fsent, fgot;
		fsent.mutable_setup_applied()->set_editor_channel(16);
		fsent.mutable_setup_applied()->set_editor_all_channels(true);
		roundTripFrom(fsent, fgot);
		CHECK(fgot.setup_applied().editor_channel() == 16 && fgot.setup_applied().editor_all_channels());
	}

	// OpenSound (path and xml), CloseSound, Edit, GetSoundXml
	{
		epb::ToEngine sent, got;
		auto* os = sent.mutable_open_sound();
		os->set_path("SYNTHS/A.XML");
		os->set_name("A");
		os->set_source_path("SYNTHS/A.XML");
		roundTripTo(sent, got);
		CHECK(got.open_sound().source_case() == epb::OpenSound::kPath && got.open_sound().path() == "SYNTHS/A.XML");

		os->set_xml("<sound/>");
		os->set_name("Roll 1");
		os->clear_source_path();
		roundTripTo(sent, got);
		CHECK(got.open_sound().source_case() == epb::OpenSound::kXml && got.open_sound().xml() == "<sound/>");

		sent.mutable_close_sound();
		roundTripTo(sent, got);

		auto* ed = sent.mutable_edit();
		ed->set_seq(99);
		ed->set_drag(true);
		auto* sv = ed->add_settings();
		sv->set_name("defaultParams.lpfFrequency");
		sv->mutable_value()->set_number(0x40000000);
		auto* cb = ed->add_cables();
		cb->mutable_cable()->set_source("lfo1");
		cb->mutable_cable()->set_destination("cable.pitch");
		cb->set_depth_of("velocity");
		cb->set_amount(0x08000000);
		cb->set_polarity("bipolar");
		roundTripTo(sent, got);
		CHECK(got.edit().seq() == 99 && got.edit().drag() && got.edit().settings_size() == 1
		      && got.edit().settings(0).value().number() == 0x40000000 && got.edit().cables_size() == 1
		      && got.edit().cables(0).has_depth_of() && got.edit().cables(0).depth_of() == "velocity"
		      && got.edit().cables(0).amount() == 0x08000000 && got.edit().cables(0).polarity() == "bipolar");

		sent.mutable_get_sound_xml();
		roundTripTo(sent, got);
	}

	// SoundOpened, SoundChanged, SoundXml
	{
		epb::FromEngine sent, got;
		auto* so = sent.mutable_sound_opened();
		so->set_ok(true);
		so->set_name("A");
		so->set_source_path("SYNTHS/A.XML");
		so->set_kind("synth");
		auto* v = so->add_values();
		v->set_name("osc1.type");
		v->mutable_value()->set_text("saw");
		auto* c = so->add_cables();
		c->mutable_cable()->set_source("velocity");
		c->mutable_cable()->set_destination("defaultParams.volume");
		c->set_amount(0x3FFFFFFF);
		c->set_polarity("bipolar");
		auto* h = so->add_hidden();
		h->set_name("osc1.pulseWidth");
		h->set_reason("saw doesn't use pulse width");
		auto* opt = so->add_options();
		opt->set_name("osc1.type");
		auto* ch = opt->add_choices();
		ch->set_value("saw");
		ch->set_label("Saw");
		so->add_warnings("kept cable with unknown destination");
		roundTripFrom(sent, got);
		CHECK(got.sound_opened().ok() && got.sound_opened().kind() == "synth" && got.sound_opened().values_size() == 1
		      && got.sound_opened().cables_size() == 1 && got.sound_opened().hidden_size() == 1
		      && got.sound_opened().options_size() == 1 && got.sound_opened().warnings_size() == 1);

		auto* sc = sent.mutable_sound_changed();
		sc->set_seq(99);
		auto* chg = sc->add_changes();
		chg->set_name("osc1.type");
		chg->mutable_old_value()->set_text("square");
		chg->mutable_new_value()->set_text("saw");
		auto* cc = sc->add_cable_changes();
		cc->mutable_cable()->set_source("lfo1");
		cc->mutable_cable()->set_destination("cable.pitch");
		cc->set_old_amount(0);
		cc->set_new_amount(0x08000000);
		cc->set_new_polarity("bipolar");
		sc->set_hidden_changed(true);
		sc->set_voices_released(true);
		auto* ee = sc->add_errors();
		ee->set_name("bad");
		ee->set_message("unknown");
		roundTripFrom(sent, got);
		CHECK(got.sound_changed().seq() == 99 && got.sound_changed().changes(0).old_value().text() == "square"
		      && got.sound_changed().changes(0).new_value().text() == "saw"
		      && got.sound_changed().cable_changes(0).new_amount() == 0x08000000
		      && got.sound_changed().hidden_changed() && got.sound_changed().voices_released()
		      && got.sound_changed().errors(0).name() == "bad");

		auto* sx = sent.mutable_sound_xml();
		sx->set_xml("<sound/>");
		sx->set_seq(99);
		roundTripFrom(sent, got);
		CHECK(got.sound_xml().xml() == "<sound/>" && got.sound_xml().seq() == 99);
	}

	// SaveSound, SendToDeluge, CancelSend, SetDevices.deluge_port; SoundSaved, SendProgress, SendClash, SendDone,
	// Devices.deluge_ports
	{
		epb::ToEngine sent, got;
		sent.mutable_save_sound()->set_path("SYNTHS/Out.XML");
		sent.mutable_save_sound()->set_overwrite(true);
		roundTripTo(sent, got);
		CHECK(got.save_sound().path() == "SYNTHS/Out.XML" && got.save_sound().overwrite());

		sent.mutable_send_to_deluge()->set_id("s1");
		sent.mutable_send_to_deluge()->set_path("SYNTHS/Out.XML");
		sent.mutable_send_to_deluge()->set_on_clash(epb::SendToDeluge::KEEP_BOTH);
		roundTripTo(sent, got);
		CHECK(got.send_to_deluge().on_clash() == epb::SendToDeluge::KEEP_BOTH);

		sent.mutable_cancel_send()->set_id("s1");
		roundTripTo(sent, got);
		CHECK(got.cancel_send().id() == "s1");

		sent.mutable_set_devices()->set_deluge_port("Deluge Port 1");
		roundTripTo(sent, got);
		CHECK(got.set_devices().deluge_port() == "Deluge Port 1");

		epb::FromEngine fsent, fgot;
		fsent.mutable_sound_saved()->set_path("SYNTHS/Out.XML");
		fsent.mutable_sound_saved()->set_ok(false);
		fsent.mutable_sound_saved()->set_error("exists");
		roundTripFrom(fsent, fgot);
		CHECK(!fgot.sound_saved().ok() && fgot.sound_saved().error() == "exists");

		fsent.mutable_send_progress()->set_id("s1");
		fsent.mutable_send_progress()->set_done_bytes(512);
		fsent.mutable_send_progress()->set_total_bytes(2048);
		roundTripFrom(fsent, fgot);
		CHECK(fgot.send_progress().done_bytes() == 512 && fgot.send_progress().total_bytes() == 2048);

		fsent.mutable_send_clash()->set_id("s1");
		fsent.mutable_send_clash()->set_path("SYNTHS/Out.XML");
		roundTripFrom(fsent, fgot);
		CHECK(fgot.send_clash().path() == "SYNTHS/Out.XML");

		fsent.mutable_send_done()->set_id("s1");
		fsent.mutable_send_done()->set_ok(true);
		fsent.mutable_send_done()->set_deluge_path("SYNTHS/Out 2.XML");
		roundTripFrom(fsent, fgot);
		CHECK(fgot.send_done().ok() && fgot.send_done().deluge_path() == "SYNTHS/Out 2.XML");

		fsent.mutable_devices()->add_deluge_ports("Deluge Port 1");
		roundTripFrom(fsent, fgot);
		CHECK(fgot.devices().deluge_ports_size() == 1 && fgot.devices().deluge_ports(0) == "Deluge Port 1");
	}

	// Roll, Templates, RollDone, RollFailed
	{
		epb::ToEngine sent, got;
		auto* rl = sent.mutable_roll();
		rl->set_id("r1");
		rl->set_template_id("pad");
		rl->set_roll_number(42);
		rl->set_area("filter");
		roundTripTo(sent, got);
		CHECK(got.roll().template_id() == "pad" && got.roll().has_roll_number() && got.roll().roll_number() == 42
		      && got.roll().has_area() && got.roll().area() == "filter");

		epb::FromEngine fsent, fgot;
		auto* ti = fsent.mutable_templates()->add_templates();
		ti->set_id("pad");
		ti->set_name("Pad");
		ti->add_areas("oscillators");
		ti->add_areas("filter");
		roundTripFrom(fsent, fgot);
		CHECK(fgot.templates().templates_size() == 1 && fgot.templates().templates(0).areas_size() == 2);

		auto* rd = fsent.mutable_roll_done();
		rd->set_id("r1");
		rd->set_template_id("pad");
		rd->set_roll_number(42);
		rd->set_xml("<sound/>");
		rd->mutable_area_edit()->set_seq(1);
		rd->set_draws(3);
		rd->mutable_metrics()->set_peak_dbfs(-2.5);
		rd->mutable_metrics()->set_rms_dbfs(-18.0);
		rd->mutable_metrics()->set_min_note_rms_dbfs(-21.0);
		rd->mutable_metrics()->set_tail_rms_dbfs(-70.0);
		roundTripFrom(fsent, fgot);
		CHECK(fgot.roll_done().has_area_edit() && fgot.roll_done().draws() == 3
		      && fgot.roll_done().metrics().peak_dbfs() == -2.5);

		auto* rf = fsent.mutable_roll_failed();
		rf->set_id("r1");
		rf->set_error("cancelled");
		rf->set_freeze_code("");
		roundTripFrom(fsent, fgot);
		CHECK(fgot.roll_failed().error() == "cancelled");
	}

	::close(fds[0]);
	::close(fds[1]);

	// RequestHandler answers every new v2 command with ErrorReply naming it.
	struct CaptureSender final : public srv::MessageSender {
		bool send(const epb::FromEngine& m) override {
			sent.push_back(m);
			return true;
		}
		std::vector<epb::FromEngine> sent;
	};
	srv::RequestHandler base;
	auto checkUnimplemented = [&](const epb::ToEngine& msg, const char* expectedName) {
		CaptureSender cap;
		base.handle(msg, cap);
		CHECK(std::string(srv::commandName(msg)) == expectedName);
		CHECK(cap.sent.size() == 1 && cap.sent[0].has_error());
		CHECK(cap.sent[0].error().command() == expectedName);
		CHECK(cap.sent[0].error().message().find("not implemented") != std::string::npos);
	};
	{
		epb::ToEngine m;
		m.mutable_open_sound();
		checkUnimplemented(m, "open_sound");
		m.mutable_close_sound();
		checkUnimplemented(m, "close_sound");
		m.mutable_edit();
		checkUnimplemented(m, "edit");
		m.mutable_get_sound_xml();
		checkUnimplemented(m, "get_sound_xml");
		m.mutable_save_sound();
		checkUnimplemented(m, "save_sound");
		m.mutable_send_to_deluge();
		checkUnimplemented(m, "send_to_deluge");
		m.mutable_cancel_send();
		checkUnimplemented(m, "cancel_send");
		m.mutable_roll();
		checkUnimplemented(m, "roll");
	}
	{
		epb::ToEngine m;
		m.mutable_edit_kit()->mutable_move_drum()->set_from_index(2);
		m.mutable_edit_kit()->mutable_move_drum()->set_to_index(0);
		checkUnimplemented(m, "edit_kit"); // the base handler; the LiveHandler takes it (E52)
	}
}

// E15: a RenderPiece as the render worker's command line (spec §6.4, §7.5).
void testWorkerArgs() {
	srv::WorkerSetup setup{"/cards/cc0", "/tmp/cache", {"--test-freeze-at", "6"}};
	epb::RenderPiece req;
	req.set_id("A");
	req.set_wav_path("/r/a b.wav");
	epb::Recipe* r = req.mutable_recipe();
	r->set_genre("techno-dub");
	r->set_seed(42);
	epb::SoundPick* part = r->add_picks();
	part->set_part(6);
	part->set_path("SYNTHS/a=b c.XML");
	epb::SoundPick* lane = r->add_picks();
	lane->set_lane(14);
	lane->set_path("SAMPLES/x.wav");
	r->add_picks()->set_lane(3); // no path: left to the roll
	std::vector<std::string> args;
	std::string error;
	CHECK(srv::workerArgs(req, setup, &args, &error));
	const std::vector<std::string> want = {
	    "render", "--piece", "--frames", "A", "--audio", "null", "--card", "/cards/cc0", "--card-cache", "/tmp/cache",
	    "--genre", "techno-dub", "--seed", "42", "--pick", "part:6=SYNTHS/a=b c.XML", "--pick", "lane:14=SAMPLES/x.wav",
	    "--length", "60", "--out", "/r/a b.wav", "--test-freeze-at", "6"};
	CHECK(args == want);

	r->set_entropy(7);
	r->add_macros(0);
	r->add_macros(10);
	r->add_macros(20);
	r->add_macros(50);
	r->set_tempo(124.5);
	r->set_key(11);
	r->set_scale(1);
	r->set_swing(-49);
	req.set_length_s(2.5);
	CHECK(srv::workerArgs(req, setup, &args, &error));
	auto has = [&](const std::string& flag, const std::string& value) {
		for (size_t i = 0; i + 1 < args.size(); ++i) {
			if (args[i] == flag && args[i + 1] == value) {
				return true;
			}
		}
		return false;
	};
	CHECK(has("--entropy", "7") && has("--macros", "0,10,20,50") && has("--tempo", "124.50") && has("--key", "11")
	      && has("--scale", "1") && has("--swing", "-49") && has("--length", "2.5"));

	auto refused = [&](auto edit) {
		epb::RenderPiece bad = req;
		edit(bad);
		std::vector<std::string> out;
		std::string why;
		return !srv::workerArgs(bad, setup, &out, &why) && !why.empty();
	};
	CHECK(refused([](epb::RenderPiece& b) { b.clear_id(); }));
	CHECK(refused([](epb::RenderPiece& b) { b.clear_wav_path(); }));
	CHECK(refused([](epb::RenderPiece& b) { b.mutable_recipe()->clear_genre(); }));
	CHECK(refused([](epb::RenderPiece& b) { b.set_length_s(1200.5); }));
	CHECK(refused([](epb::RenderPiece& b) { b.set_length_s(-1); }));
	CHECK(refused([](epb::RenderPiece& b) { b.mutable_recipe()->add_macros(1); }));
	CHECK(refused([](epb::RenderPiece& b) { b.mutable_recipe()->set_macros(0, 51); }));
	CHECK(refused([](epb::RenderPiece& b) { b.mutable_recipe()->set_tempo(9.99); }));
	CHECK(refused([](epb::RenderPiece& b) { b.mutable_recipe()->set_key(12); }));
	// The firmware's count, whatever it is (#123: the pin and generative's tip may differ).
	CHECK(refused([](epb::RenderPiece& b) { b.mutable_recipe()->set_scale(deluge::engine::core::kPieceScales); }));
	CHECK(refused([](epb::RenderPiece& b) { b.mutable_recipe()->set_swing(50); }));
	CHECK(refused([](epb::RenderPiece& b) { b.mutable_recipe()->mutable_picks(0)->set_part(7); }));
	CHECK(refused([](epb::RenderPiece& b) { b.mutable_recipe()->mutable_picks(1)->set_lane(15); }));
	CHECK(refused([](epb::RenderPiece& b) { b.mutable_recipe()->add_picks()->set_path("X"); }));
	std::vector<std::string> out;
	CHECK(!srv::workerArgs(req, srv::WorkerSetup{}, &out, &error) && error.find("SetCard") != std::string::npos);
}

// E34: the fields a render worker's command line carries, compared one by one (PieceRequest has no operator==).
bool samePiece(const deluge::engine::core::PieceRequest& a, const deluge::engine::core::PieceRequest& b) {
	bool same = a.genre == b.genre && a.seed == b.seed && a.entropy == b.entropy
	            && a.tempoHundredths == b.tempoHundredths && a.key == b.key && a.scale == b.scale
	            && a.swing == b.swing && a.seconds == b.seconds && a.picks.size() == b.picks.size();
	for (int32_t m = 0; m < deluge::engine::core::kNumMacros; ++m) {
		same = same && a.macros[m] == b.macros[m];
	}
	for (size_t i = 0; same && i < a.picks.size(); ++i) {
		same = a.picks[i].lane == b.picks[i].lane && a.picks[i].index == b.picks[i].index
		       && a.picks[i].path == b.picks[i].path && a.picks[i].xml == b.picks[i].xml;
	}
	return same;
}

// workerArgs() as the worker reads it: parsePieceArgs() on the arguments after "render".
bool roundTrip(const epb::RenderPiece& req, const srv::WorkerSetup& setup, srv::PieceArgs* got,
               std::vector<std::string>* rest) {
	std::vector<std::string> args;
	std::string error;
	if (!srv::workerArgs(req, setup, &args, &error) || args.empty() || args[0] != "render") {
		std::fprintf(stderr, "workerArgs: %s\n", error.c_str());
		return false;
	}
	args.erase(args.begin());
	if (!srv::parsePieceArgs(args, {"--test-freeze-at"}, got, rest, &error)) {
		std::fprintf(stderr, "parsePieceArgs: %s\n", error.c_str());
		return false;
	}
	return true;
}

// E34: RenderPiece -> workerArgs -> parsePieceArgs gives the PieceRequest pieceRequestFromRecipe makes of it, every
// field, so serve and `render --piece` can't drift apart.
void testPieceArgsRoundTrip() {
	namespace core = deluge::engine::core;
	const srv::WorkerSetup setup{"/cards/cc0", "/tmp/cache", {"--test-freeze-at", "6", "--test-no-recipe"}};
	epb::RenderPiece req;
	req.set_id("job 1");
	req.set_wav_path("/r/a b.wav");
	epb::Recipe* r = req.mutable_recipe();
	r->set_genre("techno-dub");
	r->set_seed(4294967295u);

	// The defaults: no optional field, length_s 0 (60 s).
	srv::PieceArgs got;
	std::vector<std::string> rest;
	CHECK(roundTrip(req, setup, &got, &rest));
	core::PieceRequest want;
	std::string error;
	CHECK(srv::pieceRequestFromRecipe(*r, &want, &error));
	CHECK(want.seconds == core::kDefaultPieceSeconds);
	CHECK(samePiece(got.request, want));
	CHECK(!got.request.entropy && !got.request.tempoHundredths && !got.request.key && !got.request.scale
	      && !got.request.swing && !got.request.macros[0] && got.request.picks.empty());
	CHECK(got.frames && got.frameId == "job 1" && got.cardFolder == "/cards/cc0" && got.cardCacheDir == "/tmp/cache"
	      && got.outPath == "/r/a b.wav");
	CHECK((rest == std::vector<std::string>{"--test-freeze-at", "6", "--test-no-recipe"}));

	// Every optional field, picks of both kinds (one with no path, left to the roll), an odd length.
	r->set_entropy(0);
	for (int32_t v : {0, 10, 50, 25}) {
		r->add_macros(v);
	}
	r->set_tempo(124.57);
	r->set_key(0);
	r->set_scale(core::kPieceScales - 1); // the firmware's last scale, whatever its count (#123)
	r->set_swing(-49);
	auto pick = [&](bool lane, uint32_t index, const char* path) {
		epb::SoundPick* p = r->add_picks();
		lane ? p->set_lane(index) : p->set_part(index);
		p->set_path(path);
	};
	pick(false, 6, "SYNTHS/a=b c.XML");
	pick(true, 14, "SAMPLES/x.wav");
	pick(true, 3, "");
	pick(false, 0, "SYNTHS/--genre.XML");
	pick(true, 0, "SAMPLES/k.wav");
	req.set_length_s(1.0 / 3.0);
	CHECK(roundTrip(req, srv::WorkerSetup{"/c", "", {}}, &got, &rest));
	CHECK(srv::pieceRequestFromRecipe(*r, &want, &error));
	want.seconds = 1.0 / 3.0;
	CHECK(samePiece(got.request, want));
	CHECK(got.request.entropy == 0u && got.request.tempoHundredths == 12457 && got.request.key == 0
	      && got.request.scale == core::kPieceScales - 1 && got.request.swing == -49 && got.request.macros[3] == 25
	      && got.request.picks.size() == 4 && got.request.picks[3].lane && got.request.picks[3].index == 0);
	CHECK(got.cardCacheDir.empty() && rest.empty());

	// The shortest length the renderer plays (one sample) round-trips; one that rounds to no sample, or that "%.6f"
	// would print as 0.000000, is refused here rather than by the worker.
	const double oneSample = 1.0 / core::kSampleRate;
	for (double length : {oneSample, 0.6 / core::kSampleRate, 1200.0}) {
		req.set_length_s(length);
		CHECK(roundTrip(req, setup, &got, &rest) && got.request.seconds == length);
	}
	for (double length : {4e-7, 1e-9, 0.49 / core::kSampleRate, -1e-9, 1200.000001}) {
		req.set_length_s(length);
		std::vector<std::string> args;
		CHECK(!srv::workerArgs(req, setup, &args, &error) && error.find("length_s") != std::string::npos);
	}
}

// E34: the worker side refuses what workerArgs would: each with the flag in its message.
void testParsePieceArgsRefuses() {
	const std::vector<std::string> base = {"--piece", "--genre", "techno-dub", "--seed", "1", "--out", "/o.wav"};
	auto refused = [&](std::vector<std::string> extra, const std::string& text) {
		std::vector<std::string> args = base;
		args.insert(args.end(), extra.begin(), extra.end());
		srv::PieceArgs got;
		std::vector<std::string> rest;
		std::string error;
		const bool ok = srv::parsePieceArgs(args, {"--result"}, &got, &rest, &error);
		if (ok || error.find(text) == std::string::npos) {
			std::fprintf(stderr, "parsePieceArgs(%s ...): ok %d, error '%s'\n", extra.empty() ? "" : extra[0].c_str(),
			             ok, error.c_str());
		}
		return !ok && error.find(text) != std::string::npos;
	};
	CHECK(refused({"--length", "0"}, "--length"));
	CHECK(refused({"--length", "0.000000"}, "--length"));
	CHECK(refused({"--length", "1e-6"}, "--length"));
	CHECK(refused({"--length", "1200.5"}, "--length"));
	CHECK(refused({"--length", "nan"}, "--length"));
	CHECK(refused({"--seed", "-1"}, "--seed"));
	CHECK(refused({"--entropy", "4294967296"}, "--entropy"));
	CHECK(refused({"--macros", "1,2,3"}, "--macros"));
	CHECK(refused({"--macros", "1,2,3,51"}, "--macros"));
	CHECK(refused({"--tempo", "9.99"}, "--tempo"));
	CHECK(refused({"--key", "12"}, "--key"));
	CHECK(refused({"--scale", "-1"}, "--scale"));
	// The firmware's count bounds --scale, and the refusal names its last scale (#123: pin and tip may differ).
	constexpr int32_t kScales = deluge::engine::core::kPieceScales;
	CHECK(refused({"--scale", std::to_string(kScales)},
	              "--scale takes the firmware's Scale, 0 to " + std::to_string(kScales - 1)));
	CHECK(refused({"--swing", "50"}, "--swing"));
	CHECK(refused({"--pick", "part:7=Y"}, "--pick takes"));
	CHECK(refused({"--pick", "lane:15=Y"}, "--pick takes"));
	CHECK(refused({"--pick", "slot:1=Y"}, "--pick takes"));
	CHECK(refused({"--pick", "lane:1="}, "--pick takes"));
	CHECK(refused({"--audio", "default"}, "--audio null"));
	CHECK(refused({"--genre", ""}, "--genre"));
	CHECK(refused({"--result"}, "--result requires a value"));
	CHECK(refused({"--seed"}, "--seed requires a value"));

	// No --out: the CLI's own flags are left in `rest`, a valued one's value too, even one that looks like a flag.
	srv::PieceArgs got;
	std::vector<std::string> rest;
	std::string error;
	CHECK(!srv::parsePieceArgs({"--genre", "g", "--seed", "1"}, {}, &got, &rest, &error)
	      && error.find("--out") != std::string::npos);
	CHECK(srv::parsePieceArgs({"--events", "--genre", "g", "--result", "--seed", "--seed", "3", "--out", "o", "--x"},
	                          {"--result"}, &got, &rest, &error));
	CHECK((rest == std::vector<std::string>{"--events", "--result", "--seed", "--x"}));
	CHECK(got.request.seed == 3u && !got.frames && got.outPath == "o");
}

// E47 (spec-v2 §9): an XML pick on the worker's command line and back, its refusals, and RenderDone's recipe giving
// the pick back as sent.
void testXmlPicks() {
	namespace core = deluge::engine::core;
	CHECK(core::pieceXmlPickPath(0) == "SYNTHS/_EDITOR/PART_0.XML");
	CHECK(core::pieceXmlPickPath(6) == "SYNTHS/_EDITOR/PART_6.XML");

	// XML that looks like flags, holds '=', ':', quotes, newlines and non-ASCII: exactly the same bytes come back.
	const std::string xml = "<?xml version=\"1.0\"?>\n<sound name=\"a=b: --genre\">\r\n\t<osc1 type=\"saw\"/>é</sound>\n";
	epb::RenderPiece req;
	req.set_id("T");
	req.set_wav_path("/r/t.wav");
	epb::Recipe* r = req.mutable_recipe();
	r->set_genre("techno-dub");
	r->set_seed(3);
	epb::SoundPick* path = r->add_picks();
	path->set_part(1);
	path->set_path("SYNTHS/GEN Sub.XML");
	epb::SoundPick* xmlPick = r->add_picks();
	xmlPick->set_part(2);
	xmlPick->mutable_xml()->set_name("My Pad");
	xmlPick->mutable_xml()->set_xml(xml);
	const srv::WorkerSetup setup{"/c", "", {}};
	std::vector<std::string> args;
	std::string error;
	CHECK(srv::workerArgs(req, setup, &args, &error));
	const std::vector<std::string> picks = {"--pick", "part:1=SYNTHS/GEN Sub.XML", "--pick-xml", "part:2=" + xml};
	CHECK(std::search(args.begin(), args.end(), picks.begin(), picks.end()) != args.end());
	// No user text reaches a card path: the name isn't on the worker's command line at all.
	CHECK(std::none_of(args.begin(), args.end(), [](const std::string& a) { return a.find("My Pad") != std::string::npos; }));
	srv::PieceArgs got;
	std::vector<std::string> rest;
	CHECK(roundTrip(req, setup, &got, &rest));
	core::PieceRequest want;
	CHECK(srv::pieceRequestFromRecipe(*r, &want, &error));
	want.seconds = core::kDefaultPieceSeconds;
	CHECK(samePiece(got.request, want));
	CHECK(got.request.picks.size() == 2 && got.request.picks[1].xml == xml && got.request.picks[1].path.empty());
	// (The recipe line naming the fixed path is tests/core/test_engine.cpp's testLivePieceXmlPicks.)

	// Refused: on a lane (only Synth Parts take one), empty XML, a NUL byte (the command line would cut it), and
	// more XML than a command line holds.
	auto refused = [&](auto edit, const char* text) {
		epb::RenderPiece bad = req;
		edit(*bad.mutable_recipe()->mutable_picks(1));
		std::vector<std::string> out;
		std::string why;
		const bool ok = srv::workerArgs(bad, setup, &out, &why);
		if (ok || why.find(text) == std::string::npos) {
			std::fprintf(stderr, "workerArgs: ok %d, error '%s'\n", ok, why.c_str());
		}
		return !ok && why.find(text) != std::string::npos;
	};
	CHECK(refused([](epb::SoundPick& p) { p.set_lane(3); }, "XML pick"));
	CHECK(refused([](epb::SoundPick& p) { p.mutable_xml()->clear_xml(); }, "XML pick"));
	CHECK(refused([](epb::SoundPick& p) { p.mutable_xml()->set_xml(std::string("<a>\0</a>", 8)); }, "NUL"));
	CHECK(refused([](epb::SoundPick& p) { p.mutable_xml()->set_xml(std::string(srv::kMaxXmlPickBytes + 1, 'x')); },
	              "XML"));
	{
		epb::RenderPiece big = req;
		big.mutable_recipe()->mutable_picks(1)->mutable_xml()->set_xml(std::string(srv::kMaxXmlPickBytes, 'x'));
		CHECK(srv::workerArgs(big, setup, &args, &error));
	}

	// The worker side: --pick-xml takes a Part, and refuses a lane or no XML, each by its flag.
	const std::vector<std::string> base = {"--piece", "--genre", "techno-dub", "--seed", "1", "--out", "/o.wav"};
	for (const auto& [value, text] : std::vector<std::pair<std::string, std::string>>{
	         {"lane:1=<a/>", "--pick-xml"}, {"part:1=", "--pick-xml"}, {"part:7=<a/>", "--pick"}}) {
		std::vector<std::string> a = base;
		a.insert(a.end(), {"--pick-xml", value});
		CHECK(!srv::parsePieceArgs(a, {}, &got, &rest, &error) && error.find(text) != std::string::npos);
	}

	// RenderDone's recipe: the Part whose pick played from the fixed path gets the XML pick back, byte for byte, with
	// the request's name. A Part that played another file (the XML didn't load: a fallback) keeps that path, and a
	// path pick that happens to name the fixed path stays a path.
	epb::RenderDone done;
	epb::Recipe* played = done.mutable_recipe();
	auto add = [&](uint32_t part, const std::string& p) {
		epb::SoundPick* s = played->add_picks();
		s->set_part(part);
		s->set_path(p);
	};
	add(1, "SYNTHS/GEN Sub.XML");
	add(2, "SYNTHS/_EDITOR/PART_2.XML");
	add(3, "SYNTHS/Fallback.XML");
	add(4, "SYNTHS/_EDITOR/PART_4.XML");
	played->add_picks()->set_lane(0);
	epb::Recipe sent = *r;
	epb::SoundPick* failed = sent.add_picks();
	failed->set_part(3);
	failed->mutable_xml()->set_name("Broken");
	failed->mutable_xml()->set_xml("<nope");
	epb::SoundPick* pathToFixed = sent.add_picks();
	pathToFixed->set_part(4);
	pathToFixed->set_path("SYNTHS/_EDITOR/PART_4.XML");
	srv::restoreXmlPicks(sent, &done);
	CHECK(played->picks_size() == 5);
	CHECK(played->picks(0).path() == "SYNTHS/GEN Sub.XML");
	CHECK(played->picks(1).has_xml() && played->picks(1).part() == 2 && played->picks(1).xml().name() == "My Pad"
	      && played->picks(1).xml().xml() == xml);
	CHECK(played->picks(2).path() == "SYNTHS/Fallback.XML");
	CHECK(played->picks(3).path() == "SYNTHS/_EDITOR/PART_4.XML" && !played->picks(3).has_xml());
	CHECK(done.warnings_size() == 0);

	// An XML pick for a Part that took no Synth pick (a Part with lanes, or none of the genre's): a warning says so.
	epb::RenderDone lanes;
	lanes.mutable_recipe()->add_picks()->set_lane(0);
	epb::Recipe onDrums;
	epb::SoundPick* drums = onDrums.add_picks();
	drums->set_part(0);
	drums->mutable_xml()->set_name("Kit?");
	drums->mutable_xml()->set_xml("<sound/>");
	srv::restoreXmlPicks(onDrums, &lanes);
	CHECK(lanes.warnings_size() == 1 && lanes.warnings(0).find("part 0") != std::string::npos);
}

// E15: a finished render as RenderDone (spec §7.5).
void testRenderDone() {
	deluge::engine::core::PieceRequest request;
	request.seed = 5;
	deluge::engine::core::PieceResult result;
	result.frames = 44100 * 3;
	result.recipe.genre = "techno-dub";
	result.recipe.seed = 5;
	result.recipe.tempoHundredths = 12250;
	result.recipe.scaleName = "minor";
	result.recipe.scale = 1;
	result.recipe.macros[2] = 30;
	deluge::engine::core::RecipePartPick drums;
	drums.index = 0;
	drums.name = "DRUMS";
	drums.lanes = {{0, "KICK", "SAMPLES/k.wav"}, {4, "CLOSED HAT", ""}};
	deluge::engine::core::RecipePartPick sub;
	sub.index = 1;
	sub.name = "SUB";
	sub.pick = "SYNTHS/s.XML";
	result.recipe.parts = {drums, sub};
	result.sections = {{"INTRO", 0, 0, 0.0}, {"GROOVE", 0, 8, 15.5}};
	result.peaks = {{-0.5f, 0.25f}};
	result.notes = {{0, 0, 0, 24, 0.0, 0.125, 36, 100}, {1, -1, 96, 48, 0.5, 0.25, 40, 90}};
	result.warnings = {{0, "DRUMS", 4, "CLOSED HAT", "silent", ""}, {1, "SUB", -1, "", "fallback", "SYNTHS/f.XML"}};
	result.soundsMissing = 2;
	result.peakVoices = 9;
	const epb::FromEngine msg = srv::renderDoneMessage("A", "/r/a.wav", request, result);
	CHECK(msg.has_render_done());
	const epb::RenderDone& d = msg.render_done();
	CHECK(d.id() == "A" && d.wav_path() == "/r/a.wav" && d.duration_s() == 3.0 && d.peak_voices() == 9);
	CHECK(d.recipe().genre() == "techno-dub" && d.recipe().seed() == 5 && d.recipe().entropy() == 5);
	CHECK(d.recipe().tempo() == 122.5 && d.recipe().scale() == 1 && d.recipe().scale_name() == "minor");
	CHECK(d.recipe().macros_size() == 4 && d.recipe().macros(2) == 30);
	CHECK(d.recipe().picks_size() == 3 && d.recipe().picks(0).lane() == 0 && d.recipe().picks(0).path() == "SAMPLES/k.wav"
	      && d.recipe().picks(1).lane() == 4 && d.recipe().picks(1).path().empty() && d.recipe().picks(2).has_part()
	      && d.recipe().picks(2).part() == 1 && d.recipe().picks(2).path() == "SYNTHS/s.XML");
	CHECK(d.sections_size() == 2 && d.sections(1).name() == "GROOVE" && d.sections(1).time_s() == 15.5);
	CHECK(d.peaks_size() == 1 && d.peaks(0).min() == -0.5f && d.peaks(0).max() == 0.25f);
	CHECK(d.notes_size() == 2 && d.notes(0).has_lane() && d.notes(0).lane() == 0 && d.notes(0).length_s() == 0.125
	      && d.notes(0).pitch() == 36 && d.notes(1).has_part() && d.notes(1).part() == 1 && d.notes(1).start_s() == 0.5
	      && d.notes(1).velocity() == 90);
	CHECK(d.warnings_size() == 3 && d.warnings(0) == "DRUMS CLOSED HAT: silent"
	      && d.warnings(1) == "SUB: fallback SYNTHS/f.XML" && d.warnings(2) == "2 sound(s) missing on the card");
}

// E33: a render worker (or the list helper) gets stdin, stdout and stderr and no other fd. A pipe another thread has
// just made, before its fcntl(FD_CLOEXEC), must not leak into it (it would hold that pipe open as long as the worker
// lives). fds 200/201 stand for that pipe: dup2 leaves them without the flag.
void testSpawnChildPassesNoOtherFds() {
	int p[2];
	CHECK(::pipe(p) == 0);
	CHECK(::dup2(p[0], 200) == 200 && ::dup2(p[1], 201) == 201);
	::close(p[0]);
	::close(p[1]);
	pid_t pid = -1;
	int fd = -1;
	std::string error;
	CHECK(srv::detail::spawnChild("/bin/ls", {"/dev/fd"}, &pid, &fd, &error));
	std::string out;
	if (fd >= 0) {
		char buf[4096];
		for (ssize_t n; (n = ::read(fd, buf, sizeof buf)) != 0;) {
			if (n < 0 && errno == EINTR) {
				continue;
			}
			if (n < 0) {
				break;
			}
			out.append(buf, static_cast<size_t>(n));
		}
		::close(fd);
		int status = 0;
		while (::waitpid(pid, &status, 0) < 0 && errno == EINTR) {
		}
		CHECK(WIFEXITED(status) && WEXITSTATUS(status) == 0);
	}
	std::vector<std::string> fds;
	std::istringstream in(out);
	for (std::string name; in >> name;) {
		fds.push_back(name);
	}
	auto has = [&](const char* name) { return std::find(fds.begin(), fds.end(), name) != fds.end(); };
	CHECK(has("0") && has("1") && has("2")); // stdin /dev/null, stdout the pipe, stderr serve's
	CHECK(!has("200") && !has("201"));
	if (has("200") || !has("2")) {
		std::fprintf(stderr, "child's fds: %s\n", out.c_str());
	}
	::close(200);
	::close(201);
}

// E61: the SendHandler's seams without a Deluge: capability, Devices.deluge_ports at connect and on a change, the
// port SetDevices names reaching openLink (and SetDevices passed on), no card, no port, no route.
void testSendHandler() {
	struct Sink final : public srv::MessageSender {
		bool send(const epb::FromEngine& m) override {
			std::lock_guard<std::mutex> lock(mutex);
			sent.push_back(m);
			cv.notify_all();
			return true;
		}
		// Waits for a message `pred` takes (up to 5 s).
		std::optional<epb::FromEngine> waitFor(const std::function<bool(const epb::FromEngine&)>& pred) {
			std::unique_lock<std::mutex> lock(mutex);
			std::optional<epb::FromEngine> found;
			cv.wait_for(lock, std::chrono::seconds(5), [&] {
				for (const epb::FromEngine& m : sent) {
					if (pred(m)) {
						found = m;
						return true;
					}
				}
				return false;
			});
			return found;
		}
		std::mutex mutex;
		std::condition_variable cv;
		std::vector<epb::FromEngine> sent;
	};
	struct Next final : public srv::RequestHandler {
		std::vector<std::string> capabilities() const override { return {"pieces"}; }
		void onConnect(srv::MessageSender& sender) override { devices->start(sender); }
		void handle(const epb::ToEngine& msg, srv::MessageSender&) override { passed.push_back(msg.kind_case()); }
		std::shared_ptr<srv::DevicesReporter> devices;
		std::vector<epb::ToEngine::KindCase> passed;
	};

	// No route: no capability, and SendToDeluge / CancelSend answer ErrorReply.
	{
		Next next;
		next.devices = std::make_shared<srv::DevicesReporter>();
		srv::SendConfig config;
		config.devices = next.devices;
		srv::SendHandler h(std::move(config), next);
		CHECK((h.capabilities() == std::vector<std::string>{"pieces"}));
		Sink sink;
		epb::ToEngine m;
		m.mutable_send_to_deluge()->set_id("a");
		h.handle(m, sink);
		m.mutable_cancel_send()->set_id("a");
		h.handle(m, sink);
		CHECK(sink.sent.size() == 2 && sink.sent[0].error().command() == "send_to_deluge"
		      && sink.sent[1].error().command() == "cancel_send");
		h.onShutdown();
	}

	Next next;
	next.devices = std::make_shared<srv::DevicesReporter>();
	std::mutex portsMutex;
	std::vector<std::string> ports = {"Deluge Port 1"};
	std::function<void()> changed;
	std::vector<std::string> wantedSeen;
	std::string card;
	srv::SendConfig config;
	config.devices = next.devices;
	config.cardFolder = [&] { return card; };
	config.listPorts = [&] {
		std::lock_guard<std::mutex> lock(portsMutex);
		return ports;
	};
	config.watchPorts = [&](std::function<void()> onChange) {
		changed = std::move(onChange);
		return std::shared_ptr<void>(nullptr, [&](void*) { changed = nullptr; });
	};
	config.openLink = [&](const std::string& wanted, std::string*, std::string* err)
	    -> std::unique_ptr<deluge::engine::send::SysexLink> {
		wantedSeen.push_back(wanted); // the sender thread; read after the SendDone it precedes
		*err = "no Deluge found (test)";
		return nullptr;
	};
	srv::SendHandler h(std::move(config), next);
	CHECK((h.capabilities() == std::vector<std::string>{"pieces", "send_to_deluge"}));
	Sink sink;
	h.onConnect(sink);
	CHECK(!sink.sent.empty() && sink.sent[0].has_devices() && sink.sent[0].devices().deluge_ports_size() == 1
	      && sink.sent[0].devices().deluge_ports(0) == "Deluge Port 1");
	// A change: listed again on the ports thread, and Devices goes out with the new list.
	{
		std::lock_guard<std::mutex> lock(portsMutex);
		ports = {"Deluge Port 1", "Deluge Port 2"};
	}
	CHECK(changed != nullptr);
	changed();
	CHECK(sink.waitFor([](const epb::FromEngine& m) { return m.has_devices() && m.devices().deluge_ports_size() == 2; }));

	// No card yet: SendDone says so, and no link is opened.
	epb::ToEngine send;
	send.mutable_send_to_deluge()->set_id("s1");
	send.mutable_send_to_deluge()->set_path("SYNTHS/A.XML");
	h.handle(send, sink);
	auto done = sink.waitFor([](const epb::FromEngine& m) { return m.has_send_done() && m.send_done().id() == "s1"; });
	CHECK(done && !done->send_done().ok() && done->send_done().error().find("SetCard") != std::string::npos);
	CHECK(wantedSeen.empty());

	// A card folder that isn't there: SendDone says so, and still no link is opened (the file loads first).
	card = "/nonexistent-card";
	send.mutable_send_to_deluge()->set_id("s1b");
	h.handle(send, sink);
	done = sink.waitFor([](const epb::FromEngine& m) { return m.has_send_done() && m.send_done().id() == "s1b"; });
	CHECK(done && !done->send_done().ok() && done->send_done().error().find("card folder not found") != std::string::npos);
	CHECK(wantedSeen.empty());

	// SetDevices: its deluge_port is the one the next send asks for, and it goes on to `next` too.
	const std::filesystem::path cardDir =
	    std::filesystem::temp_directory_path() / ("e61-handler-" + std::to_string(static_cast<long>(::getpid())));
	std::filesystem::create_directories(cardDir / "SYNTHS");
	std::ofstream(cardDir / "SYNTHS" / "A.XML") << "<sound/>";
	card = cardDir.string();
	epb::ToEngine set;
	set.mutable_set_devices()->set_deluge_port("Deluge Port 2");
	h.handle(set, sink);
	CHECK(next.passed.size() == 1 && next.passed[0] == epb::ToEngine::kSetDevices);
	send.mutable_send_to_deluge()->set_id("s2");
	h.handle(send, sink);
	done = sink.waitFor([](const epb::FromEngine& m) { return m.has_send_done() && m.send_done().id() == "s2"; });
	CHECK(done && !done->send_done().ok() && done->send_done().error() == "no Deluge found (test)");
	CHECK((wantedSeen == std::vector<std::string>{"Deluge Port 2"}));
	// Other commands go on to `next`.
	epb::ToEngine note;
	note.mutable_note()->set_channel(1);
	h.handle(note, sink);
	CHECK(next.passed.size() == 2 && next.passed[1] == epb::ToEngine::kNote);
	h.onShutdown();
	CHECK(changed == nullptr); // the watch ended
	std::filesystem::remove_all(cardDir);
}

} // namespace

int main() {
	testLengthEncoding();
	testFrameBufferChunkedAndOversized();
	testSocketpairProtoRoundTrip();
	testServeLoopAndExtensionSeam();
	testFormatTrace();
	testProtocolV2MessagesAndUnimplemented();
	testWorkerArgs();
	testPieceArgsRoundTrip();
	testParsePieceArgsRefuses();
	testSpawnChildPassesNoOtherFds();
	testXmlPicks();
	testRenderDone();
	testSendHandler();
	testHeartbeatsWhileShuttingDown(false);
	// Last: requestServerStop() stays set for the process.
	testHeartbeatsWhileShuttingDown(true);
	if (gFailures != 0) {
		std::fprintf(stderr, "test_protocol_unit: %d failure(s)\n", gFailures);
		return 1;
	}
	std::fprintf(stderr, "test_protocol_unit: PASS\n");
	return 0;
}
