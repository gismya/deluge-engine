// Engine core unit and integration tests (E4, spec §3.7 & §3.9).
//
// Modes:
//   --unit-pure                                 WAV24, --notes, SMF, --script, Piece helper and live Piece unit tests
//                                               (no boot)
//   --unit-engine PACK_DIR KIT_CARD_DIR TMP     Engine API, MIDI follow, preset swap, Kit, TestPort inject/sink
//   --test-freeze PACK_DIR TMP                  Freeze callback invocation + exit code 70
//   --load-all-twice CARD_DIR CACHE_DIR         Boot once, load every Synth & Kit preset twice and render a note
//   --load-many CARD_DIR CACHE_DIR N            The same, with as many passes as N loads take; memory must not grow
#include "core/engine.h"
#include "core/live_piece.h"
#include "core/midi_input.h"
#include "core/piece_render.h"
#include "core/test_script.h"
#include "core/wav.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace core = deluge::engine::core;
namespace fs = std::filesystem;

namespace {

int gFailures = 0;

void check(bool cond, const char* expr, int line, const std::string& detail = {}) {
	if (!cond) {
		++gFailures;
		if (detail.empty()) {
			std::fprintf(stderr, "FAIL line %d: %s\n", line, expr);
		}
		else {
			std::fprintf(stderr, "FAIL line %d: %s (%s)\n", line, expr, detail.c_str());
		}
	}
}

#define CHECK(expr) check((expr), #expr, __LINE__)
#define CHECK_MSG(expr, msg) check((expr), #expr, __LINE__, (msg))

double channelRms(const std::vector<int32_t>& stereo, size_t startFrame, size_t endFrame, int ch) {
	const size_t totalFrames = stereo.size() / 2;
	startFrame = std::min(startFrame, totalFrames);
	endFrame = std::min(endFrame, totalFrames);
	if (endFrame <= startFrame) {
		return 0.0;
	}
	double sum = 0.0;
	for (size_t i = startFrame; i < endFrame; ++i) {
		const double s = static_cast<double>(stereo[i * 2 + static_cast<size_t>(ch)]) / 2147483648.0;
		sum += s * s;
	}
	return std::sqrt(sum / static_cast<double>(endFrame - startFrame));
}

double zeroCrossingHz(const std::vector<int32_t>& stereo, size_t startFrame, size_t endFrame) {
	std::vector<double> crossings;
	for (size_t i = startFrame; i + 1 < endFrame; ++i) {
		const double a = static_cast<double>(stereo[i * 2]);
		const double b = static_cast<double>(stereo[(i + 1) * 2]);
		if (a < 0.0 && b >= 0.0) {
			crossings.push_back(static_cast<double>(i) + a / (a - b));
		}
	}
	if (crossings.size() < 2) {
		return 0.0;
	}
	return static_cast<double>(crossings.size() - 1) * core::kSampleRate / (crossings.back() - crossings.front());
}

void pushU32BE(std::vector<uint8_t>& out, uint32_t v) {
	out.push_back(static_cast<uint8_t>((v >> 24) & 0xFF));
	out.push_back(static_cast<uint8_t>((v >> 16) & 0xFF));
	out.push_back(static_cast<uint8_t>((v >> 8) & 0xFF));
	out.push_back(static_cast<uint8_t>(v & 0xFF));
}

void pushU16BE(std::vector<uint8_t>& out, uint16_t v) {
	out.push_back(static_cast<uint8_t>((v >> 8) & 0xFF));
	out.push_back(static_cast<uint8_t>(v & 0xFF));
}

void pushChunk(std::vector<uint8_t>& out, const char tag[4], const std::vector<uint8_t>& body) {
	out.insert(out.end(), tag, tag + 4);
	pushU32BE(out, static_cast<uint32_t>(body.size()));
	out.insert(out.end(), body.begin(), body.end());
}

int32_t decodeS24LE(const uint8_t* p) {
	uint32_t u = static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) | (static_cast<uint32_t>(p[2]) << 16);
	if (u & 0x800000u) {
		u |= 0xFF000000u;
	}
	return static_cast<int32_t>(u);
}

void testWav24(const std::string& tmpDir) {
	const std::string wavPath = tmpDir + "/test24.wav";
	const std::vector<int32_t> frames = {
	    0,
	    INT32_MAX,
	    INT32_MIN,
	    -256,
	    0x12345600,
	    -0x12345600,
	};
	std::string err;
	CHECK_MSG(core::writeWav24(wavPath, frames.data(), frames.size() / 2, 44100, &err), err);

	std::ifstream in(wavPath, std::ios::binary);
	std::vector<uint8_t> bytes((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
	const size_t expectedDataBytes = (frames.size() / 2) * 6;
	CHECK(bytes.size() == 44 + expectedDataBytes);
	if (bytes.size() == 44 + expectedDataBytes) {
		CHECK(std::memcmp(bytes.data(), "RIFF", 4) == 0);
		CHECK(std::memcmp(bytes.data() + 8, "WAVEfmt ", 8) == 0);
		CHECK(std::memcmp(bytes.data() + 36, "data", 4) == 0);
		uint16_t format = 0, channels = 0, blockAlign = 0, bits = 0;
		uint32_t sampleRate = 0, byteRate = 0, dataSize = 0;
		std::memcpy(&format, bytes.data() + 20, 2);
		std::memcpy(&channels, bytes.data() + 22, 2);
		std::memcpy(&sampleRate, bytes.data() + 24, 4);
		std::memcpy(&byteRate, bytes.data() + 28, 4);
		std::memcpy(&blockAlign, bytes.data() + 32, 2);
		std::memcpy(&bits, bytes.data() + 34, 2);
		std::memcpy(&dataSize, bytes.data() + 40, 4);
		CHECK(format == 1);
		CHECK(channels == 2);
		CHECK(sampleRate == 44100);
		CHECK(byteRate == 44100 * 6);
		CHECK(blockAlign == 6);
		CHECK(bits == 24);
		CHECK(dataSize == expectedDataBytes);

		CHECK(decodeS24LE(bytes.data() + 44 + 0) == 0);
		CHECK(decodeS24LE(bytes.data() + 44 + 3) == 8388607);
		CHECK(decodeS24LE(bytes.data() + 44 + 6) == -8388608);
		CHECK(decodeS24LE(bytes.data() + 44 + 9) == -1);
		CHECK(decodeS24LE(bytes.data() + 44 + 12) == 0x123456);
		CHECK(decodeS24LE(bytes.data() + 44 + 15) == -0x123456);
	}

	// Unwritable path fails cleanly.
	CHECK(!core::writeWav24(tmpDir + "/no-such-dir/out.wav", frames.data(), 1, 44100, &err));
	CHECK(!err.empty());
}

void testNotesParser() {
	core::MidiSequence seq;
	std::string err;

	// Single numeric note with default dur=1.0, vel=100.
	CHECK_MSG(core::parseNotesList("60", &seq, &err), err);
	CHECK(seq.events.size() == 2);
	if (seq.events.size() == 2) {
		CHECK(std::abs(seq.events[0].timeSeconds - 0.0) < 1e-9);
		CHECK(seq.events[0].bytes == (std::vector<uint8_t>{0x90, 60, 100}));
		CHECK(std::abs(seq.events[1].timeSeconds - 1.0) < 1e-9);
		CHECK(seq.events[1].bytes == (std::vector<uint8_t>{0x80, 60, 0x40}));
	}
	CHECK(std::abs(seq.durationSeconds - 1.0) < 1e-9);

	// Note names, accidentals, chords, explicit start/dur/vel.
	CHECK_MSG(core::parseNotesList("C2:1.0, C#4:0.5:80, Eb3+G3+Bb3@2.0:1.5:90", &seq, &err), err);
	CHECK(seq.events.size() == 10); // 1+1+3 notes -> 10 on/off events
	CHECK(std::abs(seq.durationSeconds - 3.5) < 1e-9);
	if (seq.events.size() == 10) {
		CHECK(seq.events[0].bytes == (std::vector<uint8_t>{0x90, 36, 100})); // C2 = 36
		CHECK(std::abs(seq.events[0].timeSeconds - 0.0) < 1e-9);
		CHECK(seq.events[2].bytes == (std::vector<uint8_t>{0x90, 61, 80})); // C#4 = 61
		CHECK(std::abs(seq.events[2].timeSeconds - 1.0) < 1e-9);
		CHECK(seq.events[4].bytes == (std::vector<uint8_t>{0x90, 51, 90})); // Eb3 = 51
		CHECK(seq.events[5].bytes == (std::vector<uint8_t>{0x90, 55, 90})); // G3 = 55
		CHECK(seq.events[6].bytes == (std::vector<uint8_t>{0x90, 58, 90})); // Bb3 = 58
		CHECK(std::abs(seq.events[4].timeSeconds - 2.0) < 1e-9);
	}

	// At equal timestamps, note-off must precede note-on even when the later note appears earlier in the list.
	CHECK_MSG(core::parseNotesList("60@0.5:0.5, 60@0.0:0.5", &seq, &err), err);
	CHECK(seq.events.size() == 4);
	if (seq.events.size() == 4) {
		CHECK(std::abs(seq.events[0].timeSeconds - 0.0) < 1e-9);
		CHECK(seq.events[0].bytes == (std::vector<uint8_t>{0x90, 60, 100}));
		CHECK(std::abs(seq.events[1].timeSeconds - 0.5) < 1e-9);
		CHECK(seq.events[1].bytes == (std::vector<uint8_t>{0x80, 60, 0x40})); // note-off first
		CHECK(std::abs(seq.events[2].timeSeconds - 0.5) < 1e-9);
		CHECK(seq.events[2].bytes == (std::vector<uint8_t>{0x90, 60, 100})); // note-on second
		CHECK(std::abs(seq.events[3].timeSeconds - 1.0) < 1e-9);
		CHECK(seq.events[3].bytes == (std::vector<uint8_t>{0x80, 60, 0x40}));
	}

	// Reject invalid inputs.
	CHECK(!core::parseNotesList("", &seq, &err));
	CHECK(!core::parseNotesList("128", &seq, &err));
	CHECK(!core::parseNotesList("H4", &seq, &err));
	CHECK(!core::parseNotesList("60:-1", &seq, &err));
	CHECK(!core::parseNotesList("60:1:0", &seq, &err));
	CHECK(!core::parseNotesList("60:1:128", &seq, &err));
	CHECK(!core::parseNotesList("60@-0.5:1", &seq, &err));
}

void testMidiParser() {
	// Build a Format 1 SMF with 2 tracks:
	// Track 0: tempo 120 BPM (500,000 us/qn) at tick 0, then 60 BPM (1,000,000 us/qn) at tick 480 (0.5 s).
	// Track 1: Note On ch 1 note 60 vel 100 at tick 0, running-status Note On vel 0 (note off) at tick 480 (0.5 s),
	//          Note On ch 10 note 36 vel 110 at tick 960 (1.5 s), Note Off at tick 1440 (2.5 s).
	std::vector<uint8_t> smf;
	std::vector<uint8_t> hdr;
	pushU16BE(hdr, 1);   // format 1
	pushU16BE(hdr, 2);   // 2 tracks
	pushU16BE(hdr, 480); // 480 ticks/quarter
	pushChunk(smf, "MThd", hdr);

	std::vector<uint8_t> trk0 = {
	    0x00, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20, // tick 0: 500000 us/qn (120 BPM)
	    0x83, 0x60,                               // delta 480 (VLQ: 0x83 0x60)
	    0xFF, 0x51, 0x03, 0x0F, 0x42, 0x40,       // tick 480: 1000000 us/qn (60 BPM)
	    0x00, 0xFF, 0x2F, 0x00,                   // end of track
	};
	pushChunk(smf, "MTrk", trk0);

	std::vector<uint8_t> trk1 = {
	    0x00, 0x90, 60, 100,          // tick 0: note on ch 0
	    0x83, 0x60, 60, 0,            // delta 480: running status note on vel 0
	    0x83, 0x60, 0x99, 36, 110,    // delta 480 (tick 960): note on ch 9
	    0x83, 0x60, 0x89, 36, 0x40,   // delta 480 (tick 1440): note off ch 9
	    0x00, 0xFF, 0x2F, 0x00,       // end of track
	};
	pushChunk(smf, "MTrk", trk1);

	core::MidiSequence seq;
	std::string err;
	CHECK_MSG(core::parseMidiBytes(smf.data(), smf.size(), &seq, &err), err);
	CHECK(seq.events.size() == 4);
	if (seq.events.size() == 4) {
		CHECK(std::abs(seq.events[0].timeSeconds - 0.0) < 1e-6);
		CHECK(seq.events[0].bytes == (std::vector<uint8_t>{0x90, 60, 100}));
		CHECK(std::abs(seq.events[1].timeSeconds - 0.5) < 1e-6);
		CHECK(seq.events[1].bytes == (std::vector<uint8_t>{0x90, 60, 0}));
		CHECK(std::abs(seq.events[2].timeSeconds - 1.5) < 1e-6);
		CHECK(seq.events[2].bytes == (std::vector<uint8_t>{0x99, 36, 110}));
		CHECK(std::abs(seq.events[3].timeSeconds - 2.5) < 1e-6);
		CHECK(seq.events[3].bytes == (std::vector<uint8_t>{0x89, 36, 0x40}));
	}
	CHECK(std::abs(seq.durationSeconds - 2.5) < 1e-6);

	// Reject Format 1 file declaring more tracks than present MTrk chunks.
	std::vector<uint8_t> missingTrackSmf;
	std::vector<uint8_t> hdr2;
	pushU16BE(hdr2, 1);   // format 1
	pushU16BE(hdr2, 2);   // declares 2 tracks
	pushU16BE(hdr2, 480);
	pushChunk(missingTrackSmf, "MThd", hdr2);
	pushChunk(missingTrackSmf, "MTrk", trk0); // only 1 track chunk
	CHECK(!core::parseMidiBytes(missingTrackSmf.data(), missingTrackSmf.size(), &seq, &err));

	// Reject garbage.
	const uint8_t bad[] = {'N', 'O', 'P', 'E'};
	CHECK(!core::parseMidiBytes(bad, sizeof(bad), &seq, &err));
}

void testScriptParser() {
	core::TestScript script;
	std::string err;
	CHECK(core::parseTestScript("# parity\nhold midi_setup\n\nload synth SYNTHS/A B.XML\nwait 500\n"
	                            "midi 9f 30 64\n  wait 1000  \nmidi 8f 30 40\r\nwait 1500\n",
	                            &script, &err));
	CHECK(script.loadCount == 1);
	CHECK(script.setupLines.size() == 2);
	CHECK(script.setupLines.size() == 2 && script.setupLines[1] == "load synth SYNTHS/A B.XML");
	CHECK(script.playLines.size() == 5);
	CHECK(script.playLines.size() == 5 && script.playLines[2] == "wait 1000");
	CHECK(script.playMilliseconds == 3000);

	// Every line up to the last load is setup: two presets in one script play only the second.
	CHECK(core::parseTestScript("load kit KITS/A.XML\nwait 10\nload synth SYNTHS/B.XML\nwait 20\n", &script, &err));
	CHECK(script.loadCount == 2 && script.setupLines.size() == 3 && script.playMilliseconds == 20);

	CHECK(!core::parseTestScript("wait 100\n", &script, &err));
	CHECK(err.find("no \"load") != std::string::npos);
	CHECK(!core::parseTestScript("load synth X.XML\n", &script, &err));
	CHECK(err.find("nothing to capture") != std::string::npos);
	CHECK(!core::parseTestScript("load synth X.XML\nwait -5\n", &script, &err));
	CHECK(!core::parseTestScript("load synth X.XML\nwait 5x\n", &script, &err));
	CHECK(err.find("line 2") != std::string::npos);
	CHECK(!core::parseTestScript("load song SONGS/A.XML\nwait 5\n", &script, &err));
}

std::vector<uint8_t> readAll(const std::string& path) {
	std::ifstream in(path, std::ios::binary);
	return std::vector<uint8_t>(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
}

// WavWriter24 writes the same bytes as writeWav24 for the same frames, whatever the append sizes.
void testWavWriter24(const std::string& tmpDir) {
	std::vector<int32_t> frames(2 * 10000);
	for (size_t i = 0; i < frames.size(); ++i) {
		frames[i] = static_cast<int32_t>((i * 2654435761u) ^ 0x5A5A5A5Au);
	}
	const std::string whole = tmpDir + "/whole.wav";
	const std::string streamed = tmpDir + "/streamed.wav";
	CHECK(core::writeWav24(whole, frames.data(), 10000));
	core::WavWriter24 w;
	CHECK(w.open(streamed));
	CHECK(w.append(frames.data(), 1));
	CHECK(w.append(frames.data() + 2, 4500));
	CHECK(w.append(frames.data() + 2 * 4501, 5499));
	CHECK(w.frames() == 10000);
	CHECK(w.finish());
	CHECK(readAll(whole) == readAll(streamed));
	CHECK(!w.append(frames.data(), 1)); // finished
}

core::CurrentRecipeInfo pieceRecipeFixture() {
	core::CurrentRecipeInfo r;
	r.exists = true;
	r.genre = "techno-dub";
	r.seed = 7;
	r.tempoHundredths = 11700;
	r.keyRoot = 5;
	r.scale = 1;
	r.scaleName = "minor";
	core::RecipePartPick drums;
	drums.index = 0;
	drums.name = "DRUMS";
	drums.role = "drums";
	drums.lanes = {{0, "KICK", "SAMPLES/K.wav"}, {4, "CLOSED HAT", ""}, {9, "PERC 1", ""}, {10, "PERC 2", ""}};
	core::RecipePartPick sub;
	sub.index = 1;
	sub.name = "SUB";
	sub.role = "bass";
	sub.pick = "SYNTHS/A B.XML";
	r.parts = {drums, sub};
	return r;
}

void testPieceHelpers() {
	// Entry lines: comments, blanks and surrounding space go.
	const std::vector<std::string> entry = core::pieceEntryLines("# c\n\n  button SHIFT down \r\nwait 100\n#x\n");
	CHECK(entry.size() == 2 && entry[0] == "button SHIFT down" && entry[1] == "wait 100");
	// The live Piece's entry (E19): the lines from the "#@ song-view" marker on; none without it.
	const std::string text = "# from the clip\nbutton SESSION_VIEW down\n\n#@ song-view: here\n# opens GENERATIVE\nbutton "
	                         "SHIFT down\nwait 100\n";
	CHECK(core::pieceEntryLines(text).size() == 3);
	const std::vector<std::string> fromSongView = core::pieceEntryLinesFromSongView(text);
	CHECK(fromSongView.size() == 2 && fromSongView[0] == "button SHIFT down" && fromSongView[1] == "wait 100");
	CHECK(core::pieceEntryLinesFromSongView("button SHIFT down\n# @ song-view\n").empty());

	// Recipe lines (spec 6.1): the Seed sets seed and entropy; picks keep their paths with spaces.
	core::PieceRequest request;
	request.genre = "techno-dub";
	request.seed = 12345;
	request.picks = {{false, 3, "SYNTHS/002 Basic Square Bass.XML"}, {true, 0, "SAMPLES/DRUMS/Snare/909 Snare.wav"}};
	std::vector<std::string> lines = core::pieceRecipeLines(request);
	CHECK(lines.size() == 5);
	CHECK(lines.size() == 5 && lines[0] == "next recipe genre techno-dub" && lines[1] == "next recipe seed 12345"
	      && lines[2] == "next recipe entropy 12345" && lines[3] == "next recipe part 3 SYNTHS/002 Basic Square Bass.XML"
	      && lines[4] == "next recipe lane 0 SAMPLES/DRUMS/Snare/909 Snare.wav");
	request.entropy = 9;
	lines = core::pieceRecipeLines(request);
	CHECK(lines.size() == 5 && lines[2] == "next recipe entropy 9");
	// The optional fields (spec 6.1, 7.5), after the entropy and before the picks.
	request.macros[0] = 20;
	request.macros[3] = 0;
	request.tempoHundredths = 12450;
	request.key = 11;
	request.scale = 1;
	request.swing = -3;
	lines = core::pieceRecipeLines(request);
	CHECK(lines.size() == 11 && lines[3] == "next recipe macro 0 20" && lines[4] == "next recipe macro 3 0"
	      && lines[5] == "next recipe tempo 12450" && lines[6] == "next recipe key 11" && lines[7] == "next recipe scale 1"
	      && lines[8] == "next recipe swing -3" && lines[9].rfind("next recipe part 3 ", 0) == 0);
	CHECK(core::pieceResultJson(request, core::PieceResult{}).find(
	          "\"energy\": 20, \"motion\": 0, \"tempo\": 124.50, \"key\": 11, \"scale\": 1, \"swing\": -3, \"seconds\"")
	      != std::string::npos);
	request.macros[0].reset();
	request.macros[3].reset();
	request.tempoHundredths.reset();
	request.key.reset();
	request.scale.reset();
	request.swing.reset();
	request.entropy.reset();

	// gen_sound events, against the genre's part and lane names (which hold spaces).
	const core::CurrentRecipeInfo recipe = pieceRecipeFixture();
	core::PieceSound sound;
	CHECK(core::parsePieceSound("gen_sound DRUMS CLOSED HAT silent mode=4 prio=2 -", recipe, &sound));
	CHECK(sound.part == 0 && sound.lane == 4 && sound.laneName == "CLOSED HAT" && sound.source == "silent"
	      && sound.path.empty());
	CHECK(core::parsePieceSound("gen_sound DRUMS PERC 1 pick mode=0 prio=2 SAMPLES/DRUMS/Other/GEN Ping 1.wav", recipe,
	                            &sound));
	CHECK(sound.lane == 9 && sound.source == "pick" && sound.path == "SAMPLES/DRUMS/Other/GEN Ping 1.wav");
	CHECK(core::parsePieceSound("gen_sound SUB - fallback mode=3 prio=2 arp=0 SYNTHS/GEN Dub Sub.XML porta=-1 vol=5",
	                            recipe, &sound));
	CHECK(sound.part == 1 && sound.lane == -1 && sound.source == "fallback" && sound.path == "SYNTHS/GEN Dub Sub.XML");
	CHECK(core::parsePieceSound("gen_sound SUB - default mode=3 prio=2 arp=0 - porta=-1 vol=5", recipe, &sound));
	CHECK(sound.source == "default" && sound.path.empty());
	CHECK(!core::parsePieceSound("gen_sound_level SUB volume=76 lower played=1 preset=2", recipe, &sound));
	CHECK(!core::parsePieceSound("gen_sound LEAD - pick mode=1 prio=1 arp=0 X porta=0 vol=0", recipe, &sound));
	CHECK(!core::parsePieceSound("gen_sound DRUMS COWBELL pick mode=0 prio=2 X", recipe, &sound));

	// The JSON: the same bytes for the same result, -0 printed as 0, strings escaped.
	core::PieceResult result;
	result.ok = true;
	result.recipe = recipe;
	result.recipe.parts[1].pick = "SYNTHS/\"q\"\\x.XML";
	result.sections = {{"INTRO", 0, 0, 0.0}, {"GROOVE", 0, 8, 16.410256}};
	result.peaks = {{-0.00001f, 0.5f}, {-1.0f, 1.0f}};
	result.frames = 441000;
	const std::string json = core::pieceResultJson(request, result);
	CHECK(json == core::pieceResultJson(request, result));
	CHECK(json.find("[0.0000, 0.5000]") != std::string::npos);
	CHECK(json.find("-0.0000") == std::string::npos);
	CHECK(json.find("\"SYNTHS/\\\"q\\\"\\\\x.XML\"") != std::string::npos);
	CHECK(json.find("\"name\": \"GROOVE\", \"occurrence\": 0, \"bar\": 8, \"time_s\": 16.410256") != std::string::npos);
	CHECK(json.find("\"duration_s\": 10.000000,") != std::string::npos);
	CHECK(json.find("\"notes\": {\"source\": \"none\"") != std::string::npos);
}

// The live Piece's failure paths (E27), against a scripted firmware: the lines LivePiece sends, the virtual clock
// and the events, all the test's.
class ScriptedFirmware final : public core::LivePiece::Firmware {
public:
	bool unloadSetup(std::string_view, std::string*) override {
		order.emplace_back("unload");
		return true;
	}
	bool writeCardFile(std::string_view path, std::string_view bytes, std::string* error) override {
		if (failWrite) {
			*error = "FatFS 7";
			return false;
		}
		order.push_back("write " + std::string(path) + " " + std::string(bytes));
		return true;
	}
	core::TestLineStatus testLine(std::string_view line) override {
		++lineCalls;
		if (line == refuse) {
			return core::TestLineStatus::ParseError;
		}
		sent.emplace_back(line);
		order.emplace_back(line);
		return core::TestLineStatus::Queued;
	}
	double virtualSeconds() const override {
		++clockReads;
		return now;
	}
	bool contextMenuOpen() const override { return menuOpen; }

	// The lines sent since the last call.
	std::vector<std::string> take() { return std::exchange(sent, {}); }

	double now = 100.0;
	bool menuOpen = false;
	std::string refuse;
	bool failWrite = false;
	std::vector<std::string> sent;
	std::vector<std::string> order; // unloads, card file writes and lines, in turn
	int lineCalls = 0;
	mutable int clockReads = 0;
};

core::PieceRequest livePieceRequest() {
	core::PieceRequest request;
	request.genre = "techno-dub";
	request.seed = 7;
	request.entryText = "button SESSION_VIEW down\n#@ song-view\nbutton SHIFT down\n";
	return request;
}

int count(const std::vector<std::string>& lines, std::string_view line) {
	return static_cast<int>(std::count(lines.begin(), lines.end(), line));
}

// A Piece through its entry to Playing. False if it doesn't get there.
bool livePiecePlays(core::LivePiece& piece, ScriptedFirmware& fw) {
	std::string err;
	if (!piece.start(livePieceRequest(), &err) || piece.poll()) {
		return false;
	}
	piece.onEvent("1.0000: gen_recipe_reset done");
	piece.poll(); // the entry's lines queued
	piece.poll(); // and sent
	piece.onEvent("2.0000: gen_next_recipe taken");
	piece.onEvent("3.0000: gen_perform_entered genre=techno-dub");
	piece.poll();
	fw.now += 0.6;
	piece.poll(); // PLAY queued
	piece.poll();
	piece.onEvent("4.0000: gen_start bar=0");
	const std::optional<core::LivePiece::Outcome> started = piece.poll();
	fw.take();
	return started && started->ok && piece.phase() == core::LivePiece::Phase::Playing;
}

// A leave that gets as far as the menu's option.
void leaveToOption(core::LivePiece& piece, ScriptedFirmware& fw) {
	std::string err;
	CHECK(piece.leave(&err));
	CHECK(!piece.poll());
	CHECK(fw.take() == std::vector<std::string>{"button BACK down"});
	piece.onEvent("5.0000: gen_leave_menu open held_ms=600");
	piece.poll();
	piece.poll();
	const std::vector<std::string> option = fw.take();
	CHECK(option.size() == 8 && option[0] == "button BACK up" && option[5] == "button 4 3 down");
}

// The leave after a failed one goes the whole way.
void leavesAgain(core::LivePiece& piece, ScriptedFirmware& fw) {
	fw.menuOpen = false;
	leaveToOption(piece, fw);
	piece.onEvent("6.0000: gen_left");
	CHECK(!piece.poll());
	fw.now += 0.6;
	const std::optional<core::LivePiece::Outcome> left = piece.poll();
	CHECK(left && left->ok);
	CHECK(piece.phase() == core::LivePiece::Phase::Idle && !piece.inPerform());
}

// E47 (spec-v2 §9): a live Piece's XML picks go into the overlay at their fixed names before anything else (the Setup
// still plays if one can't be written), and the recipe lines name those paths.
void testLivePieceXmlPicks() {
	core::PieceRequest request = livePieceRequest();
	request.picks.push_back({false, 1, "SYNTHS/P.XML", ""});
	request.picks.push_back({false, 2, "", "<sound v=1/>"});
	{
		ScriptedFirmware fw;
		core::LivePiece piece(fw);
		std::string err;
		CHECK(piece.start(request, &err));
		piece.onEvent("1.0000: gen_recipe_reset done");
		piece.poll();
		piece.poll();
		CHECK(fw.order.size() > 3 && fw.order[0] == "write SYNTHS/_EDITOR/PART_2.XML <sound v=1/>"
		      && fw.order[1] == "unload" && fw.order[2] == "reset recipe");
		CHECK(count(fw.order, "next recipe part 2 SYNTHS/_EDITOR/PART_2.XML") == 1);
		CHECK(count(fw.order, "next recipe part 1 SYNTHS/P.XML") == 1);
	}
	{
		ScriptedFirmware fw;
		fw.failWrite = true;
		core::LivePiece piece(fw);
		std::string err;
		CHECK(!piece.start(request, &err) && err.find("SYNTHS/_EDITOR/PART_2.XML") != std::string::npos
		      && err.find("FatFS 7") != std::string::npos);
		CHECK(fw.order.empty() && piece.phase() == core::LivePiece::Phase::Idle);
	}
}

void testLivePieceFailures() {
	using Phase = core::LivePiece::Phase;
	std::string err;
	std::optional<core::LivePiece::Outcome> outcome;

	// Perform refuses its leave menu: BACK is let go (the menu never opened, so no BACK press after it), and the next
	// leave opens the menu again.
	{
		ScriptedFirmware fw;
		core::LivePiece piece(fw);
		CHECK(livePiecePlays(piece, fw));
		CHECK(piece.leave(&err));
		piece.poll();
		CHECK(fw.take() == std::vector<std::string>{"button BACK down"});
		piece.onEvent("5.0000: gen_leave_menu refused held_ms=600");
		outcome = piece.poll();
		CHECK(outcome && !outcome->ok && outcome->error == "Perform refused its leave menu");
		CHECK(piece.phase() == Phase::Failed && piece.inPerform());
		piece.poll();
		CHECK(fw.take() == std::vector<std::string>{"button BACK up"});
		CHECK(!piece.poll() && fw.take().empty());
		leavesAgain(piece, fw);
	}

	// A leave() straight after a failed one, before a poll(): BACK is let go first all the same.
	{
		ScriptedFirmware fw;
		core::LivePiece piece(fw);
		CHECK(livePiecePlays(piece, fw));
		CHECK(piece.leave(&err));
		piece.poll();
		fw.take();
		piece.onEvent("5.0000: gen_leave_menu refused held_ms=600");
		outcome = piece.poll();
		CHECK(outcome && !outcome->ok);
		CHECK(piece.leave(&err));
		piece.poll();
		CHECK((fw.take() == std::vector<std::string>{"button BACK up", "button BACK down"}));
	}

	// The leave menu never opens: BACK is let go.
	{
		ScriptedFirmware fw;
		core::LivePiece piece(fw);
		CHECK(livePiecePlays(piece, fw));
		CHECK(piece.leave(&err));
		piece.poll();
		fw.take();
		fw.now += 10.5;
		outcome = piece.poll();
		CHECK(outcome && !outcome->ok && outcome->error.find("leave menu never opened") != std::string::npos);
		piece.poll();
		CHECK(fw.take() == std::vector<std::string>{"button BACK up"});
		leavesAgain(piece, fw);
	}

	// No gen_left in time, the menu still open (its option never taken): a BACK press closes it. BACK was let go
	// already, with the option.
	{
		ScriptedFirmware fw;
		core::LivePiece piece(fw);
		CHECK(livePiecePlays(piece, fw));
		leaveToOption(piece, fw);
		fw.menuOpen = true;
		fw.now += 14.0;
		CHECK(!piece.poll());
		fw.now += 1.5;
		outcome = piece.poll();
		CHECK(outcome && !outcome->ok && outcome->error.find("no gen_left") != std::string::npos);
		CHECK(piece.phase() == Phase::Failed && piece.inPerform());
		piece.poll();
		CHECK((fw.take() == std::vector<std::string>{"button BACK down", "wait 50", "button BACK up"}));
		leavesAgain(piece, fw);
	}

	// No gen_left in time, the menu closed (the leave job still runs, say): no BACK press, which in Perform would
	// cancel its newest queued action.
	{
		ScriptedFirmware fw;
		core::LivePiece piece(fw);
		CHECK(livePiecePlays(piece, fw));
		leaveToOption(piece, fw);
		fw.now += 15.5;
		outcome = piece.poll();
		CHECK(outcome && !outcome->ok);
		piece.poll();
		CHECK(fw.take().empty());
		// A gen_left that comes late: the next leave has nothing to do.
		piece.onEvent("9.0000: gen_left");
		CHECK(piece.leave(&err));
		outcome = piece.poll();
		CHECK(outcome && outcome->ok && piece.phase() == Phase::Idle && fw.take().empty());
	}

	// No gen_left in time with the menu open, then gen_left and a leave() in the same turn as fail() queued its BACK
	// press: the leave is done, and the press isn't sent (in Song view it would be an undo).
	{
		ScriptedFirmware fw;
		core::LivePiece piece(fw);
		CHECK(livePiecePlays(piece, fw));
		leaveToOption(piece, fw);
		fw.menuOpen = true;
		fw.now += 15.5;
		outcome = piece.poll();
		CHECK(outcome && !outcome->ok && outcome->error.find("no gen_left") != std::string::npos);
		piece.onEvent("9.0000: gen_left");
		CHECK(piece.leave(&err));
		outcome = piece.poll();
		CHECK(outcome && outcome->ok && piece.phase() == Phase::Idle);
		CHECK(!piece.poll());
		CHECK(fw.take().empty());
	}

	// The test port refuses a line of the option, the menu open: a BACK press closes it.
	{
		ScriptedFirmware fw;
		core::LivePiece piece(fw);
		CHECK(livePiecePlays(piece, fw));
		CHECK(piece.leave(&err));
		piece.poll();
		fw.take();
		fw.refuse = "encoder 3 1";
		piece.onEvent("5.0000: gen_leave_menu open held_ms=600");
		fw.menuOpen = true;
		piece.poll(); // the option queued
		outcome = piece.poll();
		CHECK(outcome && !outcome->ok && outcome->error == "the test port refused \"encoder 3 1\"");
		CHECK(fw.take() == std::vector<std::string>{"button BACK up"});
		piece.poll();
		CHECK((fw.take() == std::vector<std::string>{"button BACK down", "wait 50", "button BACK up"}));
	}

	// "reset recipe" answered busy: asked again 0.3 s later, then the entry goes on.
	{
		ScriptedFirmware fw;
		core::LivePiece piece(fw);
		CHECK(piece.start(livePieceRequest(), &err));
		piece.poll();
		CHECK(fw.take() == std::vector<std::string>{"reset recipe"});
		for (int i = 0; i < 2; ++i) {
			piece.onEvent("1.0000: gen_recipe_reset refused why=busy");
			CHECK(!piece.poll());
			fw.now += 0.2;
			CHECK(!piece.poll() && fw.take().empty());
			fw.now += 0.15;
			piece.poll(); // queued
			piece.poll();
			CHECK(fw.take() == std::vector<std::string>{"reset recipe"});
		}
		piece.onEvent("1.0000: gen_recipe_reset done");
		piece.poll();
		piece.poll();
		const std::vector<std::string> entry = fw.take();
		CHECK(piece.phase() == Phase::Entering && count(entry, "next recipe genre techno-dub") == 1
		      && count(entry, "button SHIFT down") == 1 && count(entry, "button SESSION_VIEW down") == 0);
	}

	// Busy until the limit: the start fails. The retry it was waiting for doesn't follow into the next start, which
	// sends one "reset recipe" only.
	{
		ScriptedFirmware fw;
		core::LivePiece piece(fw);
		CHECK(piece.start(livePieceRequest(), &err));
		piece.poll();
		fw.take();
		fw.now += 9.9;
		piece.onEvent("1.0000: gen_recipe_reset refused why=busy");
		CHECK(!piece.poll()); // a retry due at +10.2
		fw.now += 0.15;
		outcome = piece.poll();
		CHECK(outcome && !outcome->ok && outcome->error.find("couldn't be reset") != std::string::npos);
		CHECK(!piece.inPerform());
		CHECK(piece.leave(&err));
		outcome = piece.poll();
		CHECK(outcome && outcome->ok && piece.phase() == Phase::Idle);
		fw.take();
		fw.now += 5.0;
		CHECK(piece.start(livePieceRequest(), &err));
		piece.poll();
		piece.poll();
		CHECK(fw.take() == std::vector<std::string>{"reset recipe"});
		// A reset refused for another reason fails the start.
		piece.onEvent("1.0000: gen_recipe_reset refused why=card");
		outcome = piece.poll();
		CHECK(outcome && !outcome->ok && outcome->error.find("why=card") != std::string::npos);
	}

	// Nothing to send or wait for: poll() returns at once, without asking the firmware anything. A leave() from Idle
	// still reports.
	{
		ScriptedFirmware fw;
		core::LivePiece piece(fw);
		CHECK(!piece.poll());
		CHECK(fw.clockReads == 0 && fw.lineCalls == 0);
		CHECK(piece.leave(&err));
		outcome = piece.poll();
		CHECK(outcome && outcome->ok && fw.clockReads == 0 && fw.lineCalls == 0);
		CHECK(livePiecePlays(piece, fw));
		const int reads = fw.clockReads;
		const int calls = fw.lineCalls;
		CHECK(!piece.poll());
		CHECK(fw.clockReads == reads && fw.lineCalls == calls);
	}
}

int runPureTests(const std::string& tmpDir) {
	testWav24(tmpDir);
	testWavWriter24(tmpDir);
	testPieceHelpers();
	testLivePieceFailures();
	testLivePieceXmlPicks();
	testNotesParser();
	testMidiParser();
	testScriptParser();
	std::fprintf(stderr, "test_engine --unit-pure: %s (%d failures)\n", gFailures == 0 ? "PASS" : "FAIL", gFailures);
	return gFailures == 0 ? 0 : 1;
}

int runEngineTests(const std::string& kitCardDir, const std::string& tmpDir) {
	std::vector<std::string> errors;
	std::vector<std::string> testEvents;
	std::vector<int32_t> voiceTrace;

	core::Engine engine;
	core::Config cfg;
	cfg.cardFolder = kitCardDir;
	cfg.cardCacheDir = tmpDir + "/cache";
	cfg.callbacks.onError = [&](std::string_view msg) { errors.emplace_back(msg); };
	cfg.callbacks.onTestEvent = [&](std::string_view ev) { testEvents.emplace_back(ev); };
	cfg.callbacks.onVoiceCount = [&](int32_t v) { voiceTrace.push_back(v); };

	std::string bootErr;
	CHECK_MSG(engine.boot(cfg, &bootErr), bootErr);
	CHECK(engine.isBooted());
	if (!engine.isBooted()) {
		return 1;
	}

	// 1. Load Synth preset & play via MIDI follow on channel 1 (0x90).
	auto res = engine.loadPreset("SYNTHS/GENERATIVE/GEN Sine Sub.XML");
	CHECK_MSG(res.ok, res.error);
	CHECK(res.kind == core::PresetKind::Synth);
	CHECK(engine.loadedPresetPath() == "SYNTHS/GENERATIVE/GEN Sine Sub.XML");

	std::vector<int32_t> buf(core::kSampleRate * 2); // 1 s buffer
	// Pre-note silence (0.1 s).
	const size_t leadFrames = core::kSampleRate / 10;
	CHECK(engine.render(buf.data(), leadFrames) == leadFrames);
	CHECK(channelRms(buf, 0, leadFrames, 0) < 1e-6);

	// Note on on ch 1 (0x90), hold 0.6 s.
	CHECK(engine.midi({0x90, 60, 100}));
	const size_t holdFrames = static_cast<size_t>(core::kSampleRate * 0.6);
	CHECK(engine.render(buf.data(), holdFrames) == holdFrames);
	const double sineRms = channelRms(buf, core::kSampleRate / 5, holdFrames, 0);
	const double sineHz = zeroCrossingHz(buf, core::kSampleRate / 5, holdFrames);
	CHECK_MSG(sineRms > 0.003, "sine rms=" + std::to_string(sineRms));
	CHECK_MSG(std::abs(sineHz - 261.63) < 261.63 * 0.004, "sine hz=" + std::to_string(sineHz));
	CHECK(engine.peakVoiceCount() >= 1);
	CHECK(!voiceTrace.empty());

	// Release and verify exponential release decays and eventually frees the voice.
	CHECK(engine.midi({0x80, 60, 0x40}));
	std::vector<int32_t> relBuf(core::kSampleRate * 2 * 2);
	CHECK(engine.render(relBuf.data(), core::kSampleRate * 2) == core::kSampleRate * 2);
	const double lateRms = channelRms(relBuf, static_cast<size_t>(core::kSampleRate * 1.4), core::kSampleRate * 2, 0);
	CHECK_MSG(lateRms < sineRms / 4.0, "release did not decay: late=" + std::to_string(lateRms));
	// Render additional release time until voice finishes completely.
	CHECK(engine.render(nullptr, core::kSampleRate * 5) == core::kSampleRate * 5);
	CHECK_MSG(engine.voiceCount() == 0, "voices after release=" + std::to_string(engine.voiceCount()));
	CHECK(engine.dmaOverruns() == 0);

	// 2. Multi-channel MIDI follow: ch 10 (0x99) and ch 16 (0x9F) also play the single preset.
	for (uint8_t ch : {uint8_t{9}, uint8_t{15}}) {
		CHECK(engine.midi({static_cast<uint8_t>(0x90 | ch), 64, 100}));
		CHECK(engine.render(buf.data(), holdFrames) == holdFrames);
		const double chRms = channelRms(buf, core::kSampleRate / 5, holdFrames, 0);
		CHECK_MSG(chRms > 0.003, "ch=" + std::to_string(ch) + " rms=" + std::to_string(chRms));
		CHECK(engine.midi({static_cast<uint8_t>(0x80 | ch), 64, 0x40}));
		CHECK(engine.render(nullptr, core::kSampleRate * 2) == core::kSampleRate * 2);
	}

	// 3. Preset swapping within one run: Synth -> Synth -> Kit -> Synth.
	auto res2 = engine.loadPreset("SYNTHS/GENERATIVE/GEN Psy Bass.XML");
	CHECK_MSG(res2.ok, res2.error);
	CHECK(engine.midi({0x90, 48, 100}));
	CHECK(engine.render(buf.data(), core::kSampleRate / 2) == core::kSampleRate / 2);
	const double psyRms = channelRms(buf, 2048, core::kSampleRate / 4, 0);
	CHECK_MSG(psyRms > 0.003, "psy bass rms=" + std::to_string(psyRms));
	CHECK(engine.midi({0x80, 48, 0x40}));
	CHECK(engine.render(nullptr, core::kSampleRate / 2) == core::kSampleRate / 2);

	// Missing preset reports error cleanly and keeps prior preset playable.
	const size_t errorsBefore = errors.size();
	auto missingRes = engine.loadPreset("SYNTHS/DOES_NOT_EXIST.XML");
	CHECK(!missingRes.ok);
	CHECK(errors.size() > errorsBefore);
	CHECK(engine.loadedPresetPath() == "SYNTHS/GENERATIVE/GEN Psy Bass.XML");

	// Swap Synth -> Kit (CC0 kit with 2 drums: clap on note 36, ride on note 37), also testing leading '/'.
	auto kitRes = engine.loadPreset("/KITS/TEST CC0 KIT.XML");
	CHECK_MSG(kitRes.ok, kitRes.error);
	CHECK(kitRes.kind == core::PresetKind::Kit);
	CHECK_MSG(kitRes.drumCount == 2, "drumCount=" + std::to_string(kitRes.drumCount));

	CHECK(engine.midi({0x99, 36, 100}));
	CHECK(engine.render(buf.data(), core::kSampleRate / 2) == core::kSampleRate / 2);
	const double drum0Rms = channelRms(buf, 0, core::kSampleRate / 4, 0);
	CHECK_MSG(drum0Rms > 0.003, "kit drum0 rms=" + std::to_string(drum0Rms));
	CHECK(engine.midi({0x89, 36, 0x40}));
	CHECK(engine.render(nullptr, core::kSampleRate / 2) == core::kSampleRate / 2);

	CHECK(engine.midi({0x99, 37, 100}));
	CHECK(engine.render(buf.data(), core::kSampleRate / 2) == core::kSampleRate / 2);
	const double drum1Rms = channelRms(buf, 0, core::kSampleRate / 4, 0);
	CHECK_MSG(drum1Rms > 0.003, "kit drum1 rms=" + std::to_string(drum1Rms));
	CHECK(engine.midi({0x89, 37, 0x40}));
	CHECK(engine.render(nullptr, core::kSampleRate / 2) == core::kSampleRate / 2);

	// Swap Kit -> Synth!
	auto backToSynth = engine.loadPreset("SYNTHS/GENERATIVE/GEN Dub Sub.XML");
	CHECK_MSG(backToSynth.ok, backToSynth.error);
	CHECK(backToSynth.kind == core::PresetKind::Synth);
	CHECK(engine.midi({0x90, 48, 100}));
	CHECK(engine.render(buf.data(), core::kSampleRate / 2) == core::kSampleRate / 2);
	const double dubRms = channelRms(buf, 4096, core::kSampleRate / 2, 0);
	CHECK_MSG(dubRms > 0.003, "dub sub rms=" + std::to_string(dubRms));
	CHECK(engine.midi({0x80, 48, 0x40}));
	CHECK(engine.render(nullptr, core::kSampleRate / 2) == core::kSampleRate / 2);

	// 4. Test port inject route + host sink (spec §3.7).
	const size_t evBefore = testEvents.size();
	CHECK(engine.testLine("report boot_dma") == core::TestLineStatus::Queued);
	CHECK(engine.render(nullptr, core::kSampleRate / 10) == core::kSampleRate / 10);
	bool sawBootDma = false;
	for (size_t i = evBefore; i < testEvents.size(); ++i) {
		if (testEvents[i].find("boot_dma running=0 mask=0x0000") != std::string::npos) {
			sawBootDma = true;
		}
	}
	CHECK_MSG(sawBootDma, "expected boot_dma event");

	// Invalid test line -> ParseError + onError callback.
	const size_t errBeforeParse = errors.size();
	CHECK(engine.testLine("midi") == core::TestLineStatus::ParseError);
	CHECK(errors.size() > errBeforeParse);

	// Scheduled test lines at fixed virtual times (load synth + timed note via S6).
	const double baseT = engine.virtualSeconds();
	const size_t evBeforeLoad = testEvents.size();
	engine.scheduleTestLine(baseT + 0.05, "hold midi_setup");
	engine.scheduleTestLine(baseT + 0.10, "load synth SYNTHS/GENERATIVE/GEN Sine Sub.XML");
	CHECK(engine.render(nullptr, core::kSampleRate / 2) == core::kSampleRate / 2);
	bool sawPresetLoaded = false;
	for (size_t i = evBeforeLoad; i < testEvents.size(); ++i) {
		if (testEvents[i].find("preset_loaded type=synth") != std::string::npos
		    && testEvents[i].find("GEN Sine Sub.XML") != std::string::npos) {
			sawPresetLoaded = true;
		}
	}
	CHECK_MSG(sawPresetLoaded, "expected preset_loaded event from scheduled testLine");

	const double noteBaseT = engine.virtualSeconds();
	engine.scheduleTestLine(noteBaseT + 0.05, "midi 9f 3c 64");
	engine.scheduleTestLine(noteBaseT + 0.45, "midi 8f 3c 40");
	CHECK(engine.render(buf.data(), core::kSampleRate) == core::kSampleRate);
	const double tpRms = channelRms(buf, static_cast<size_t>(core::kSampleRate * 0.2),
	                                static_cast<size_t>(core::kSampleRate * 0.4), 0);
	CHECK_MSG(tpRms > 0.003, "test-port midi note rms=" + std::to_string(tpRms));
	CHECK(engine.testLine("release midi_setup") == core::TestLineStatus::Queued);
	CHECK(engine.render(nullptr, core::kSampleRate / 10) == core::kSampleRate / 10);

	CHECK_MSG(engine.dmaOverruns() == 0, "overruns=" + std::to_string(engine.dmaOverruns()));

	std::fprintf(stderr, "test_engine --unit-engine: %s (%d failures, %zu test events, overruns=%llu)\n",
	             gFailures == 0 ? "PASS" : "FAIL", gFailures, testEvents.size(),
	             static_cast<unsigned long long>(engine.dmaOverruns()));
	return gFailures == 0 ? 0 : 1;
}

std::vector<std::pair<core::PresetKind, std::string>> discoverPresets(const fs::path& cardRoot) {
	std::vector<std::pair<core::PresetKind, std::string>> out;
	auto scanSubdir = [&](const char* dirName, core::PresetKind kind) {
		fs::path sub = cardRoot / dirName;
		if (!fs::is_directory(sub)) {
			return;
		}
		for (const auto& entry : fs::recursive_directory_iterator(sub)) {
			if (!entry.is_regular_file()) {
				continue;
			}
			const std::string name = entry.path().filename().string();
			if (name.empty() || name[0] == '.') {
				continue;
			}
			std::string ext = entry.path().extension().string();
			for (char& c : ext) {
				if (c >= 'a' && c <= 'z') {
					c = static_cast<char>(c - 'a' + 'A');
				}
			}
			if (ext != ".XML") {
				continue;
			}
			fs::path rel = fs::relative(entry.path(), cardRoot);
			out.emplace_back(kind, rel.generic_string());
		}
	};
	scanSubdir("SYNTHS", core::PresetKind::Synth);
	scanSubdir("KITS", core::PresetKind::Kit);
	std::sort(out.begin(), out.end(), [](const auto& a, const auto& b) { return a.second < b.second; });
	return out;
}

// The first Synth whose file names no sample or wavetable (no fileName): loading it leaves no AudioFile in use.
std::string findZeroSampleSynth(const std::string& cardDir,
                                const std::vector<std::pair<core::PresetKind, std::string>>& presets) {
	for (const auto& [kind, relPath] : presets) {
		if (kind != core::PresetKind::Synth) {
			continue;
		}
		std::ifstream in(fs::path(cardDir) / relPath, std::ios::binary);
		const std::string text((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
		if (!text.empty() && text.find("fileName") == std::string::npos) {
			return relPath;
		}
	}
	return {};
}

// Loads every Synth and Kit on the card `passes` times (at least 2, and at least `minLoads` loads in all) in one
// Engine session, playing a note on each. Each pass ends on a zero-sample Synth, where nothing should be left of the
// pass's samples: the stealable bytes (sample Clusters, wavetable bands) must be back at 0, so a broken
// deleteUnusedAudioFiles() fails; and the allocator's live bytes (every GMA block) must not grow past the first
// pass's checkpoint, so a leak of any size over the passes fails (E5: memory over ~200 preset loads per boot).
int runLoadAll(const std::string& cardDir, const std::string& cacheDir, size_t minLoads) {
	const auto presets = discoverPresets(cardDir);
	if (presets.empty()) {
		std::fprintf(stderr, "no presets found under %s/{SYNTHS,KITS}\n", cardDir.c_str());
		return 2;
	}
	const std::string zeroSynth = findZeroSampleSynth(cardDir, presets);
	if (zeroSynth.empty()) {
		std::fprintf(stderr, "no zero-sample synth (a SYNTHS file without fileName) under %s\n", cardDir.c_str());
		return 2;
	}
	const size_t passes = std::max<size_t>(2, (minLoads + presets.size() - 1) / presets.size());

	core::Engine engine;
	core::Config cfg;
	cfg.cardFolder = cardDir;
	cfg.cardCacheDir = cacheDir;
	cfg.callbacks.onError = [](std::string_view msg) {
		std::fprintf(stderr, "  engine error: %.*s\n", static_cast<int>(msg.size()), msg.data());
	};
	std::string bootErr;
	if (!engine.boot(cfg, &bootErr)) {
		std::fprintf(stderr, "boot failed: %s\n", bootErr.c_str());
		return 1;
	}

	const size_t holdFrames = core::kSampleRate / 5; // 200 ms note
	const size_t relFrames = core::kSampleRate / 10; // 100 ms release
	std::vector<int32_t> buf(holdFrames * 2);

	int failedLoads = 0;
	int sounding = 0;
	int silent = 0;
	size_t totalLoads = 0;
	bool stealableBackToZero = true;
	std::vector<size_t> liveBytes;
	std::vector<size_t> liveBlocks;
	std::vector<size_t> arenaBytes;

	auto play = [&](core::PresetKind kind) {
		const uint8_t note = (kind == core::PresetKind::Kit) ? 36 : 60;
		engine.midi({0x90, note, 100});
		engine.render(buf.data(), holdFrames);
		const double level = channelRms(buf, 0, holdFrames, 0);
		engine.midi({0x80, note, 0x40});
		engine.render(nullptr, relFrames);
		return level;
	};

	for (size_t pass = 1; pass <= passes; ++pass) {
		for (const auto& [kind, relPath] : presets) {
			++totalLoads;
			auto res = engine.loadPreset(relPath, kind);
			if (!res.ok) {
				++failedLoads;
				std::fprintf(stderr, "FAIL pass %zu load %s: %s\n", pass, relPath.c_str(), res.error.c_str());
				continue;
			}
			if (play(kind) > 1e-5) {
				++sounding;
			}
			else {
				++silent;
			}
		}
		++totalLoads;
		auto res = engine.loadPreset(zeroSynth, core::PresetKind::Synth);
		if (!res.ok) {
			++failedLoads;
			std::fprintf(stderr, "FAIL pass %zu load %s: %s\n", pass, zeroSynth.c_str(), res.error.c_str());
			continue;
		}
		play(core::PresetKind::Synth);
		const size_t stealable = engine.stealableBytesUsed();
		liveBytes.push_back(engine.allocatorLiveBytes());
		liveBlocks.push_back(engine.allocatorLiveBlocks());
		arenaBytes.push_back(engine.allocatorArenaBytes());
		std::fprintf(stderr, "pass %zu on %s: stealable=%zu live_bytes=%zu live_blocks=%zu arena_bytes=%zu\n", pass,
		             zeroSynth.c_str(), stealable, liveBytes.back(), liveBlocks.back(), arenaBytes.back());
		if (stealable != 0) {
			stealableBackToZero = false;
			std::fprintf(stderr, "FAIL: %zu stealable bytes left after pass %zu on a zero-sample synth\n", stealable,
			             pass);
		}
	}

	bool liveBounded = liveBytes.size() == passes;
	for (size_t i = 1; i < liveBytes.size(); ++i) {
		if (liveBytes[i] > liveBytes[0]) {
			liveBounded = false;
			std::fprintf(stderr, "FAIL: live allocator bytes grew from %zu (pass 1) to %zu (pass %zu)\n", liveBytes[0],
			             liveBytes[i], i + 1);
		}
	}
	// E22 review: a freed block goes back only to its size class, so the arena can grow to the sum of each class's
	// peak while live bytes stay flat. The same loads again must find their blocks in the classes' free lists: the
	// arena stops growing after the first pass.
	bool arenaBounded = arenaBytes.size() == passes;
	for (size_t i = 1; i < arenaBytes.size(); ++i) {
		if (arenaBytes[i] > arenaBytes[0]) {
			arenaBounded = false;
			std::fprintf(stderr, "FAIL: the allocator's arena grew from %zu (pass 1) to %zu (pass %zu)\n",
			             arenaBytes[0], arenaBytes[i], i + 1);
		}
	}
	std::fprintf(stderr,
	             "load-all: presets=%zu passes=%zu total_loads=%zu failed=%d sounding=%d silent=%d "
	             "live_p1=%zu live_last=%zu arena_p1=%zu arena_last=%zu overruns=%llu\n",
	             presets.size(), passes, totalLoads, failedLoads, sounding, silent,
	             liveBytes.empty() ? 0 : liveBytes.front(), liveBytes.empty() ? 0 : liveBytes.back(),
	             arenaBytes.empty() ? 0 : arenaBytes.front(), arenaBytes.empty() ? 0 : arenaBytes.back(),
	             static_cast<unsigned long long>(engine.dmaOverruns()));
	return (failedLoads == 0 && engine.dmaOverruns() == 0 && stealableBackToZero && liveBounded && arenaBounded)
	           ? 0
	           : 1;
}

int runF7GrainFxSwapTest(const std::string& cardDir, const std::string& tmpDir) {
	core::Engine engine;
	core::Config cfg;
	cfg.cardFolder = cardDir;
	cfg.cardCacheDir = tmpDir + "/cache";
	std::string err;
	if (!engine.boot(cfg, &err)) {
		std::fprintf(stderr, "boot failed: %s\n", err.c_str());
		return 1;
	}
	auto r1 = engine.loadPreset("SYNTHS/TEST/GRAINFX.XML");
	if (!r1.ok) {
		std::fprintf(stderr, "load grainFX preset failed: %s\n", r1.error.c_str());
		return 1;
	}
	std::vector<int32_t> buf(core::kSampleRate / 2 * 2);
	engine.midi({0x90, 60, 100});
	engine.render(buf.data(), core::kSampleRate / 2);
	const double level = channelRms(buf, 4096, core::kSampleRate / 2, 0);
	if (level <= 1e-4) {
		std::fprintf(stderr, "grainFX preset rendered silence (rms=%g)\n", level);
		return 1;
	}
	engine.midi({0x80, 60, 0x40});
	// Swapping destroys the grainFX preset (~ModControllableAudio -> frees GMA-allocated grainFX).
	auto r2 = engine.loadPreset("SYNTHS/GENERATIVE/GEN Sine Sub.XML");
	if (!r2.ok) {
		std::fprintf(stderr, "swap after grainFX failed: %s\n", r2.error.c_str());
		return 1;
	}
	engine.midi({0x90, 60, 100});
	engine.render(buf.data(), core::kSampleRate / 4);
	std::fprintf(stderr, "test_engine --test-f7-grainfx: PASS (overruns=%llu)\n",
	             static_cast<unsigned long long>(engine.dmaOverruns()));
	return engine.dmaOverruns() == 0 ? 0 : 1;
}

int runF7ClusterLoadingSwapTest(const std::string& cardDir, const std::string& tmpDir) {
	core::Engine engine;
	core::Config cfg;
	cfg.cardFolder = cardDir;
	cfg.cardCacheDir = tmpDir + "/cache";
	std::string err;
	if (!engine.boot(cfg, &err)) {
		std::fprintf(stderr, "boot failed: %s\n", err.c_str());
		return 1;
	}
	// Swaps away from a Kit while lookahead clusters of its 4 long CC0 samples are still queued in
	// audioFileManager.loadingQueue: render in small steps until a voice crosses into a new cluster and queues one,
	// then swap. (A fixed few frames after the note-on never gets there: the loader empties the queue inside the
	// render call that filled it.) What this covers: the swap's own preset load runs the cluster loader
	// (routineWithClusterLoading() while it reads the XML), so the queued clusters are loaded, and the old Kit's
	// deletion then files them in the stealable queues, which the sweep frees. It does NOT reach
	// AudioFileManager::removeReasonFromCluster()'s loadingQueue.erase(&cluster) branch (F7's second site): built
	// against the pre-F7 pin e50ff0ea5 under ASan this test still passes. Reaching that branch needs a voice to let
	// go of a cluster while it is queued, before any loader pass, which no Engine call can arrange.
	size_t queuedAtSwap = 0;
	for (int iter = 0; iter < 4; ++iter) {
		auto r1 = engine.loadPreset("KITS/TEST CC0 RISERS.XML");
		if (!r1.ok) {
			std::fprintf(stderr, "load risers kit preset failed: %s\n", r1.error.c_str());
			return 1;
		}
		for (uint8_t note = 36; note < 40; ++note) {
			engine.midi({0x90, note, 100});
		}
		// Step 8 frames at a time until a voice crosses into a new cluster and queues its lookahead (about every
		// 8192 frames of a 16-bit stereo sample; the loader takes them within the next pass or so).
		const size_t limitSteps = core::kSampleRate * 3 / 8;
		for (size_t step = 0; step < limitSteps && engine.clusterLoadQueueDepth() == 0; ++step) {
			engine.render(nullptr, 8 + static_cast<size_t>(iter));
		}
		const size_t queued = engine.clusterLoadQueueDepth();
		std::fprintf(stderr, "iter %d: %zu clusters queued at the swap\n", iter, queued);
		queuedAtSwap = std::max(queuedAtSwap, queued);
		auto r2 = engine.loadPreset("SYNTHS/GENERATIVE/GEN Sine Sub.XML");
		if (!r2.ok) {
			std::fprintf(stderr, "swap away from risers kit failed: %s\n", r2.error.c_str());
			return 1;
		}
		engine.render(nullptr, 256);
	}
	if (queuedAtSwap == 0) {
		std::fprintf(stderr, "FAIL: no cluster was still queued at any swap: the test never reaches "
		                     "loadingQueue.erase(&cluster)\n");
		return 1;
	}
	if (engine.clusterLoadQueueDepth() != 0) {
		std::fprintf(stderr, "FAIL: %zu clusters still queued after swapping to a zero-sample synth\n",
		             engine.clusterLoadQueueDepth());
		return 1;
	}
	std::fprintf(stderr, "test_engine --test-f7-cluster: PASS (overruns=%llu, most queued at a swap=%zu)\n",
	             static_cast<unsigned long long>(engine.dmaOverruns()), queuedAtSwap);
	return engine.dmaOverruns() == 0 ? 0 : 1;
}

} // namespace

namespace deluge::engine::platform {
[[noreturn]] void handleFreeze(const char* code);
}

int main(int argc, char** argv) {
	int status = 2;
	if (argc == 3 && std::strcmp(argv[1], "--unit-pure") == 0) {
		status = runPureTests(argv[2]);
	}
	else if (argc == 4 && std::strcmp(argv[1], "--unit-engine") == 0) {
		status = runEngineTests(argv[2], argv[3]);
	}
	else if (argc == 4 && std::strcmp(argv[1], "--test-freeze") == 0) {
		core::Engine engine;
		core::Config cfg;
		cfg.cardFolder = argv[2];
		cfg.cardCacheDir = std::string(argv[3]) + "/cache";
		cfg.callbacks.onFreeze = [](std::string_view code, std::string_view loaded, std::string_view bt) {
			std::fprintf(stderr, "ENGINE_FREEZE_CB code=%.*s loaded=%.*s bt_len=%zu\n", static_cast<int>(code.size()),
			             code.data(), static_cast<int>(loaded.size()), loaded.data(), bt.size());
			std::fflush(stderr);
		};
		std::string err;
		if (!engine.boot(cfg, &err)) {
			std::fprintf(stderr, "boot failed: %s\n", err.c_str());
			status = 2;
		}
		else {
			auto res = engine.loadPreset("SYNTHS/GENERATIVE/GEN Sine Sub.XML");
			if (!res.ok) {
				std::fprintf(stderr, "loadPreset failed: %s\n", res.error.c_str());
				status = 2;
			}
			else {
				deluge::engine::platform::handleFreeze("E999");
			}
		}
	}
	else if (argc == 4 && std::strcmp(argv[1], "--load-all-twice") == 0) {
		status = runLoadAll(argv[2], argv[3], 0);
	}
	else if (argc == 5 && std::strcmp(argv[1], "--load-many") == 0) {
		status = runLoadAll(argv[2], argv[3], static_cast<size_t>(std::strtoul(argv[4], nullptr, 10)));
	}
	else if (argc == 4 && std::strcmp(argv[1], "--test-f7-grainfx") == 0) {
		status = runF7GrainFxSwapTest(argv[2], argv[3]);
	}
	else if (argc == 4 && std::strcmp(argv[1], "--test-f7-cluster") == 0) {
		status = runF7ClusterLoadingSwapTest(argv[2], argv[3]);
	}
	else {
		std::fprintf(stderr, "usage: test_engine --unit-pure TMP | --unit-engine KIT_CARD TMP | "
		                     "--test-freeze PACK TMP | --load-all-twice CARD CACHE | --load-many CARD CACHE N | "
		                     "--test-f7-grainfx CARD TMP | --test-f7-cluster CARD TMP\n");
	}
	std::fflush(nullptr);
	std::_Exit(status);
}
