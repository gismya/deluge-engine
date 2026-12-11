// The card folder's samples (E53, engine/server/sample_files.cpp): the WAV shapes GetWaveform reads, the import's
// name rules and its " 2" on a name taken in any case, ListFolder's files under SAMPLES and DX7.
//
//   test_sample_files TMP      (exit 1 on a failure)
#include "server/sample_files.h"

#include <cmath>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

namespace fs = std::filesystem;
namespace sf = deluge::engine::server::sample_files;

namespace {

int gFailures = 0;

void check(bool cond, const char* expr, int line, const std::string& detail = {}) {
	if (!cond) {
		++gFailures;
		std::fprintf(stderr, "FAIL line %d: %s %s\n", line, expr, detail.c_str());
	}
}

#define CHECK(expr) check((expr), #expr, __LINE__)
#define CHECK_MSG(expr, msg) check((expr), #expr, __LINE__, (msg))

void put16(std::string& s, uint16_t v) {
	s += static_cast<char>(v & 0xFF);
	s += static_cast<char>(v >> 8);
}

void put32(std::string& s, uint32_t v) {
	put16(s, static_cast<uint16_t>(v & 0xFFFF));
	put16(s, static_cast<uint16_t>(v >> 16));
}

// A WAV whose data is `data`; tag 1 PCM, 3 float, 0xFFFE extensible (with that sub-format).
std::string wav(uint16_t tag, uint16_t channels, uint16_t bits, const std::string& data, uint16_t subTag = 1) {
	std::string fmt;
	put16(fmt, tag);
	put16(fmt, channels);
	put32(fmt, 48000);
	put32(fmt, 48000u * channels * (bits / 8));
	put16(fmt, static_cast<uint16_t>(channels * (bits / 8)));
	put16(fmt, bits);
	if (tag == 0xFFFE) {
		put16(fmt, 22);
		put16(fmt, bits);
		put32(fmt, 0);
		put16(fmt, subTag);
		fmt += std::string(14, '\0');
	}
	std::string out = "RIFF";
	put32(out, static_cast<uint32_t>(4 + 8 + fmt.size() + 8 + 4 + 8 + data.size()));
	out += "WAVE";
	out += "LIST"; // a chunk before fmt, skipped
	put32(out, 4);
	out += "INFO";
	out += "fmt ";
	put32(out, static_cast<uint32_t>(fmt.size()));
	out += fmt;
	out += "data";
	put32(out, static_cast<uint32_t>(data.size()));
	out += data;
	return out;
}

void write(const fs::path& p, const std::string& bytes) {
	fs::create_directories(p.parent_path());
	std::ofstream(p, std::ios::binary) << bytes;
}

bool near(float a, float b) {
	return std::fabs(a - b) < 1e-4f;
}

void testWaveforms(const fs::path& card) {
	// 8-bit mono: 0, 64, 192, 255 -> -1, -0.5, 0.5, ~1.
	write(card / "SAMPLES/W/u8.wav", wav(1, 1, 8, std::string("\x00\x40\xC0\xFF", 4)));
	sf::Waveform w = sf::waveform(card.string(), "SAMPLES/W/u8.wav", std::nullopt, std::nullopt);
	CHECK_MSG(w.ok, w.error);
	CHECK(w.frames == 4 && w.sampleRate == 48000 && w.peaks.size() == 4);
	if (w.peaks.size() == 4) {
		CHECK(near(w.peaks[0].first, -1.0f) && near(w.peaks[1].first, -0.5f) && near(w.peaks[2].second, 0.5f));
	}
	// 24-bit stereo: a frame's pair is both channels' min and max.
	std::string d24;
	for (int32_t v : {0x400000, -0x400000, 0x100000, 0x200000}) { // L, R of 2 frames
		d24 += static_cast<char>(v & 0xFF);
		d24 += static_cast<char>((v >> 8) & 0xFF);
		d24 += static_cast<char>((v >> 16) & 0xFF);
	}
	write(card / "SAMPLES/W/s24.wav", wav(1, 2, 24, d24));
	w = sf::waveform(card.string(), "SAMPLES/W/s24.wav", std::nullopt, std::nullopt);
	CHECK_MSG(w.ok && w.peaks.size() == 2, w.error);
	if (w.peaks.size() == 2) {
		CHECK(near(w.peaks[0].first, -0.5f) && near(w.peaks[0].second, 0.5f));
		CHECK(near(w.peaks[1].first, 0.125f) && near(w.peaks[1].second, 0.25f));
	}
	// Float in an extensible header; a range in it.
	std::string df;
	for (float v : {0.25f, -0.75f, 0.5f}) {
		char b[4];
		std::memcpy(b, &v, 4);
		df.append(b, 4);
	}
	write(card / "SAMPLES/W/f32.wav", wav(0xFFFE, 1, 32, df, 3));
	w = sf::waveform(card.string(), "SAMPLES/W/f32.wav", 1, 3);
	CHECK_MSG(w.ok && w.peaks.size() == 2 && w.startFrame == 1 && w.endFrame == 3, w.error);
	if (w.peaks.size() == 2) {
		CHECK(near(w.peaks[0].first, -0.75f) && near(w.peaks[1].second, 0.5f));
	}
	// Ranges: one end alone takes the file's other; outside or empty is refused.
	CHECK(sf::waveform(card.string(), "SAMPLES/W/f32.wav", 2, std::nullopt).endFrame == 3);
	CHECK(!sf::waveform(card.string(), "SAMPLES/W/f32.wav", 0, 4).ok);
	CHECK(!sf::waveform(card.string(), "SAMPLES/W/f32.wav", 2, 2).ok);
	CHECK(!sf::waveform(card.string(), "SAMPLES/W/f32.wav", 3, std::nullopt).ok);
	// Long: 2000 pairs, every frame in one, in order.
	std::string ramp;
	for (int i = 0; i < 10007; ++i) {
		put16(ramp, static_cast<uint16_t>(static_cast<int16_t>(i - 5000)));
	}
	write(card / "SAMPLES/W/ramp.wav", wav(1, 1, 16, ramp));
	w = sf::waveform(card.string(), "SAMPLES/W/ramp.wav", std::nullopt, std::nullopt);
	CHECK(w.ok && w.peaks.size() == sf::kWaveformPairs);
	if (w.peaks.size() == sf::kWaveformPairs) {
		CHECK(near(w.peaks.front().first, -5000 / 32768.0f) && near(w.peaks.back().second, 5006 / 32768.0f));
		bool rising = true;
		for (size_t k = 1; k < w.peaks.size(); ++k) {
			rising = rising && w.peaks[k].first > w.peaks[k - 1].second;
		}
		CHECK(rising);
	}
	// Not a WAV; nothing there; a folder.
	write(card / "SAMPLES/W/text.wav", "hello there, not audio");
	CHECK(!sf::waveform(card.string(), "SAMPLES/W/text.wav", std::nullopt, std::nullopt).ok);
	CHECK(!sf::waveform(card.string(), "SAMPLES/W/none.wav", std::nullopt, std::nullopt).ok);
	CHECK(!sf::waveform(card.string(), "SAMPLES/W", std::nullopt, std::nullopt).ok);
}

void testListing(const fs::path& card) {
	write(card / "DX7/Banks/rom1a.SYX", "x");
	write(card / "DX7/readme.txt", "x");
	write(card / "DX7/.hidden.syx", "x");
	sf::Listing l = sf::listFolder(card.string(), "dx7");
	CHECK_MSG(l.ok, l.error);
	CHECK(l.folders.size() == 1 && l.folders[0].name == "Banks" && l.folders[0].fileCount == 1);
	CHECK(l.files.empty());
	l = sf::listFolder(card.string(), "SAMPLES/W");
	CHECK(l.ok && l.files.size() == 5); // the .wav files, the text one too: a listing goes by name
	CHECK(!sf::listFolder(card.string(), "KITS").ok);
	CHECK(!sf::listFolder(card.string(), "SAMPLES/W/u8.wav").ok);
}

void testImport(const fs::path& card, const fs::path& tmp) {
	CHECK(sf::importName("/x/Field Clap.wav") == "Field Clap.wav");
	CHECK(sf::importName("/x/a:b?c*.wav") == "a_b_c_.wav");
	CHECK(sf::importName("/x/.secret.wav") == "_secret.wav");
	CHECK(sf::importName("/x/trail. .") == "trail");
	CHECK(sf::importName("/x/.wav") == "_wav");
	const std::string longName = std::string(150, 'n') + ".wav";
	CHECK(sf::importName("/x/" + longName).size() <= 97);

	const fs::path source = tmp / "elsewhere/Kick.WAV";
	write(source, wav(1, 1, 16, std::string(20, '\0')));
	write(card / "SAMPLES/IMPORTED/kick.wav", "an older kick of another case");
	sf::Imported i = sf::importSample(card.string(), source.string());
	CHECK_MSG(i.ok && i.cardPath == "SAMPLES/IMPORTED/Kick 2.WAV", i.error + " " + i.cardPath);
	std::ifstream old(card / "SAMPLES/IMPORTED/kick.wav");
	std::string kept((std::istreambuf_iterator<char>(old)), {});
	CHECK(kept == "an older kick of another case");
	i = sf::importSample(card.string(), source.string());
	CHECK(i.ok && i.cardPath == "SAMPLES/IMPORTED/Kick 3.WAV");
	CHECK(!sf::importSample(card.string(), "relative.wav").ok);
	CHECK(!sf::importSample(card.string(), (tmp / "elsewhere").string()).ok);
	write(tmp / "elsewhere/notes.wav", "words");
	i = sf::importSample(card.string(), (tmp / "elsewhere/notes.wav").string());
	CHECK(!i.ok && i.error == "not a WAV or AIFF file");
	// An AIFF comes in too.
	write(tmp / "elsewhere/Pad.aif", std::string("FORM\0\0\0\x04" "AIFF", 12));
	i = sf::importSample(card.string(), (tmp / "elsewhere/Pad.aif").string());
	CHECK(i.ok && i.cardPath == "SAMPLES/IMPORTED/Pad.aif");
}

} // namespace

int main(int argc, char** argv) {
	if (argc != 2) {
		std::fprintf(stderr, "usage: test_sample_files TMP\n");
		return 2;
	}
	const fs::path tmp = argv[1];
	const fs::path card = tmp / "card";
	fs::create_directories(card);
	testWaveforms(card);
	testListing(card);
	testImport(card, tmp);
	std::fprintf(stderr, "sample files tests: %d failure(s)\n", gFailures);
	return gFailures == 0 ? 0 : 1;
}
