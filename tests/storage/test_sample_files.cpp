// The card folder's samples (E53, engine/server/sample_files.cpp): the WAV shapes GetWaveform reads, the import's
// name rules and its " 2" on a name taken in any case, ListFolder's files under SAMPLES and DX7.
//
//   test_sample_files TMP      (exit 1 on a failure)
#include "server/sample_files.h"
#include "server/utf8_text.h"

#include <cmath>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

namespace fs = std::filesystem;
namespace sf = deluge::engine::server::sample_files;
namespace u8 = deluge::engine::server::utf8_text;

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

std::string repeat(std::string_view s, int n) {
	std::string out;
	for (int i = 0; i < n; ++i) {
		out += s;
	}
	return out;
}

const char* const kE = "\xC3\xA9";         // é, precomposed (NFC): 2 bytes, 1 character
const char* const kNfdE = "e\xCC\x81";      // é as e and U+0301 (NFD): 3 bytes, 2 characters
const char* const kA = "\xE3\x81\x82";      // あ: 3 bytes
const char* const kSmile = "\xF0\x9F\x98\x80"; // U+1F600: 4 bytes

void testWaveforms(const fs::path& card) {
	// 8-bit mono: 0, 64, 192, 255 -> -1, -0.5, 0.5, ~1.
	write(card / "SAMPLES/W/u8.wav", wav(1, 1, 8, std::string("\x00\x40\xC0\xFF", 4)));
	sf::Waveform w = sf::waveform(card.string(), "SAMPLES/W/u8.wav", std::nullopt, std::nullopt);
	CHECK_MSG(w.ok, w.error);
	CHECK(w.frames == 4 && w.sampleRate == 48000 && w.channels == 1 && w.peaks.size() == 4);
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
	CHECK_MSG(w.ok && w.peaks.size() == 2 && w.channels == 2, w.error);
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

// Overs, -inf and NaN in a float file; a 65,535-channel header; a chunk size of 0xFFFFFFFF.
void testOddWavs(const fs::path& card) {
	std::string df;
	for (float v : {2.0f, -INFINITY, NAN, 0.5f}) {
		char b[4];
		std::memcpy(b, &v, 4);
		df.append(b, 4);
	}
	write(card / "SAMPLES/X/over.wav", wav(3, 1, 32, df));
	sf::Waveform w = sf::waveform(card.string(), "SAMPLES/X/over.wav", std::nullopt, std::nullopt);
	CHECK_MSG(w.ok && w.peaks.size() == 4, w.error);
	if (w.peaks.size() == 4) {
		CHECK(w.peaks[0].first == 1.0f && w.peaks[0].second == 1.0f);
		CHECK(w.peaks[1].first == -1.0f && w.peaks[1].second == -1.0f);
		CHECK(w.peaks[2].first == 0.0f && w.peaks[2].second == 0.0f);
		CHECK(near(w.peaks[3].second, 0.5f));
	}
	std::string wide(65535 * 2, '\x80');
	wide[0] = '\xFF';
	write(card / "SAMPLES/X/wide.wav", wav(1, 65535, 8, wide));
	w = sf::waveform(card.string(), "SAMPLES/X/wide.wav", std::nullopt, std::nullopt);
	CHECK_MSG(w.ok && w.frames == 2 && w.peaks.size() == 2, w.error);
	if (w.peaks.size() == 2) {
		CHECK(near(w.peaks[0].second, 127 / 128.0f) && near(w.peaks[1].second, 0.0f));
	}
	// A chunk of 0xFFFFFFFF bytes runs past the end; in uint32_t its size and pad byte came to 0, and the fmt and data
	// inside it were read as the file's.
	const std::string inner = wav(1, 1, 16, std::string(8, '\0')).substr(12);
	std::string huge = "RIFF";
	put32(huge, static_cast<uint32_t>(4 + 8 + inner.size()));
	huge += "WAVEjunk";
	put32(huge, 0xFFFFFFFFu);
	huge += inner;
	write(card / "SAMPLES/X/huge.wav", huge);
	CHECK(!sf::waveform(card.string(), "SAMPLES/X/huge.wav", std::nullopt, std::nullopt).ok);
}

// A mono 16-bit WAV of `frames` silent frames, with a clm chunk holding `clm` when it isn't empty (E54).
std::string wavWithClm(uint32_t frames, const std::string& clm, uint16_t channels = 1) {
	std::string out = wav(1, channels, 16, std::string(static_cast<size_t>(frames) * 2 * channels, '\0'));
	if (clm.empty()) {
		return out;
	}
	std::string chunk = "clm ";
	put32(chunk, static_cast<uint32_t>(clm.size()));
	chunk += clm;
	if (clm.size() % 2 != 0) {
		chunk += '\0';
	}
	out.insert(12, chunk); // after RIFF....WAVE
	std::string riffSize;
	put32(riffSize, static_cast<uint32_t>(out.size() - 8));
	out.replace(4, 4, riffSize);
	return out;
}

std::string be(uint32_t v, int bytes) {
	std::string out;
	for (int k = bytes - 1; k >= 0; --k) {
		out += static_cast<char>((v >> (8 * k)) & 0xFF);
	}
	return out;
}

// A plain AIFF (COMM of 18 bytes) at 44100 Hz holding `data`.
std::string aiff(uint16_t channels, uint16_t bits, const std::string& data, uint32_t commSize = 18) {
	const uint32_t frames = static_cast<uint32_t>(data.size() / (channels * (bits / 8)));
	std::string comm = be(channels, 2) + be(frames, 4) + be(bits, 2);
	comm += be(16383 + 15, 2) + be(44100u << 16, 4) + be(0, 4); // 44100 as an 80-bit extended
	comm.resize(commSize, '\0');
	std::string chunks = "COMM" + be(commSize, 4) + comm + "SSND" + be(static_cast<uint32_t>(8 + data.size()), 4)
	                     + be(0, 4) + be(0, 4) + data;
	return "FORM" + be(static_cast<uint32_t>(4 + chunks.size()), 4) + "AIFF" + chunks;
}

// E54: a wavetable's cycle (the clm chunk's, the firmware's 2048, or 0) and AIFF read as the Deluge reads it.
void testWavetablesAndAiff(const fs::path& card) {
	struct Case {
		const char* name;
		std::string bytes;
		uint32_t cycle;
	};
	const Case cases[] = {
	    {"clm.wav", wavWithClm(4 * 256, "<!>0256 00000000 wavetable"), 256},
	    {"clm-unread.wav", wavWithClm(3000, "<!>256 wavetable"), 2048}, // no four digits: the firmware's default
	    {"clm-short.wav", wavWithClm(4096, "<!>"), 2048},               // too short to claim: whole cycles decide
	    {"plain.wav", wavWithClm(2 * 2048, ""), 2048},
	    {"sample.wav", wavWithClm(3000, ""), 0},
	    {"stereo.wav", wavWithClm(2048, "<!>2048", 2), 0}, // never a wavetable
	    {"empty.wav", wavWithClm(0, ""), 0},
	};
	for (const Case& c : cases) {
		write(card / "SAMPLES/T" / c.name, c.bytes);
		const sf::Waveform w = sf::waveform(card.string(), std::string("SAMPLES/T/") + c.name, std::nullopt, std::nullopt);
		CHECK_MSG(w.ok && w.cycleFrames == c.cycle, std::string(c.name) + " " + w.error + " "
		                                                + std::to_string(w.cycleFrames));
	}

	// AIFF: big-endian, its 8 bits signed; 24 bits; never a wavetable.
	write(card / "SAMPLES/T/s8.aif", aiff(1, 8, std::string("\x80\xC0\x40\x7F", 4)));
	sf::Waveform w = sf::waveform(card.string(), "SAMPLES/T/s8.aif", std::nullopt, std::nullopt);
	CHECK_MSG(w.ok && w.frames == 4 && w.sampleRate == 44100 && w.peaks.size() == 4 && w.cycleFrames == 0, w.error);
	if (w.peaks.size() == 4) {
		CHECK(near(w.peaks[0].first, -1.0f) && near(w.peaks[1].first, -0.5f) && near(w.peaks[2].first, 0.5f));
	}
	write(card / "SAMPLES/T/s24.aif", aiff(2, 24, std::string("\x40\x00\x00\xC0\x00\x00", 6)));
	w = sf::waveform(card.string(), "SAMPLES/T/s24.aif", std::nullopt, std::nullopt);
	CHECK_MSG(w.ok && w.frames == 1 && w.peaks.size() == 1, w.error);
	if (w.peaks.size() == 1) {
		CHECK(near(w.peaks[0].first, -0.5f) && near(w.peaks[0].second, 0.5f));
	}
	std::string aifc = aiff(1, 16, std::string(4, '\0'));
	aifc.replace(8, 4, "AIFC");
	write(card / "SAMPLES/T/c.aifc", aifc);
	w = sf::waveform(card.string(), "SAMPLES/T/c.aifc", std::nullopt, std::nullopt);
	CHECK_MSG(!w.ok && w.error.find("AIFF-C") != std::string::npos, w.error);
	write(card / "SAMPLES/T/comm22.aif", aiff(1, 16, std::string(4, '\0'), 22)); // an AIFF-C's COMM in a FORM AIFF
	CHECK(!sf::waveform(card.string(), "SAMPLES/T/comm22.aif", std::nullopt, std::nullopt).ok);

	// Only 1 or 2 channels, as AudioFile::loadFile (#278 review): 16384 × 4 bytes and 21846 × 3 bytes wrapped a 16-bit
	// frame size to 0 (a division by zero) and to 2 (a read past the buffer).
	write(card / "SAMPLES/T/wide32.aif", aiff(16384, 32, std::string(64, '\x10')));
	write(card / "SAMPLES/T/wide24.aif", aiff(21846, 24, std::string(64, '\x10')));
	write(card / "SAMPLES/T/three.aif", aiff(3, 16, std::string(12, '\x10')));
	for (const char* name : {"wide32.aif", "wide24.aif", "three.aif"}) {
		w = sf::waveform(card.string(), std::string("SAMPLES/T/") + name, std::nullopt, std::nullopt);
		CHECK_MSG(!w.ok && w.error.find("1 or 2 channels") != std::string::npos, std::string(name) + " " + w.error);
	}
	// An SSND whose offset lies past the file's end (its size claims more) has no frames to read.
	std::string far = aiff(1, 16, std::string(4, '\0'));
	const size_t ssnd = far.find("SSND");
	far.replace(ssnd + 4, 4, be(0x7FFFFFF0u, 4));
	far.replace(ssnd + 8, 4, be(100000u, 4));
	write(card / "SAMPLES/T/far.aif", far);
	w = sf::waveform(card.string(), "SAMPLES/T/far.aif", std::nullopt, std::nullopt);
	CHECK_MSG(!w.ok && w.error.find("SSND") != std::string::npos, w.error);
}

// E54: a .syx file under DX7/, its first 8192 bytes; anything else refused.
void testDx7Banks(const fs::path& card) {
	write(card / "DX7/Banks/BIG.SYX", std::string(9000, 'x'));
	write(card / "DX7/ONE.SYX", "abc");
	write(card / "SAMPLES/A.SYX", "abc");
	sf::Dx7File f = sf::readDx7Bank(card.string(), "dx7/banks/big.syx");
	CHECK_MSG(f.ok && f.bytes.size() == sf::kDx7ReadLimit, f.error);
	f = sf::readDx7Bank(card.string(), "DX7/ONE.SYX");
	CHECK_MSG(f.ok && f.bytes == "abc", f.error);
	for (const char* path : {"SAMPLES/A.SYX", "DX7", "DX7/NONE.SYX", "DX7/Banks", "DX7/../SAMPLES/A.SYX"}) {
		CHECK_MSG(!sf::readDx7Bank(card.string(), path).ok, path);
	}
}

void testUtf8() {
	CHECK(u8::isValid(std::string("caf") + kE + kA + kSmile + kNfdE));
	CHECK(!u8::isValid("a\xFF"));
	CHECK(!u8::isValid("\xC3"));             // cut short
	CHECK(!u8::isValid("\xC0\xAF"));         // overlong
	CHECK(!u8::isValid("\xED\xA0\x80"));     // a surrogate
	CHECK(u8::valid("a\xFF" "b") == "a\xEF\xBF\xBD" "b");
	CHECK(u8::valid("a\xE3\x81", "_") == "a__");
	CHECK(u8::characters(repeat(kE, 3)) == 3);
	// Never inside a character, never between one and its mark, by characters and by bytes.
	CHECK(u8::cut(repeat(kE, 5), 3) == repeat(kE, 3));
	CHECK(u8::cut(repeat(kE, 5), 10, 5) == repeat(kE, 2));
	CHECK(u8::cut(repeat(kNfdE, 5), 5) == repeat(kNfdE, 2)); // 2 characters each
	CHECK(u8::cut(repeat(kNfdE, 5), 10, 7) == repeat(kNfdE, 2));
	CHECK(u8::cut(std::string("x") + kSmile, 2, 4) == "x");
	CHECK(u8::cut("short", 100) == "short");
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
	CHECK(sf::importName("/x/Field Clap.wav", ".wav") == "Field Clap.wav");
	CHECK(sf::importName("/x/a:b?c*.wav", ".wav") == "a_b_c_.wav");
	CHECK(sf::importName("/x/.secret.wav", ".wav") == "_secret.wav");
	CHECK(sf::importName("/x/Pad.AIFF", ".aif") == "Pad.AIFF");
	CHECK(sf::importName("/x/odd\x7F\xFF.wav", ".wav") == "odd__.wav");
	// No sample extension: the header's.
	CHECK(sf::importName("/x/trail. .", ".wav") == "trail.wav");
	CHECK(sf::importName("/x/.wav", ".wav") == "_wav.wav");
	CHECK(sf::importName("/x/clap", ".wav") == "clap.wav");
	CHECK(sf::importName("/x/pad.mp3", ".aif") == "pad.mp3.aif");
	// At most 100 characters (code points), room for " 9999" kept, cut between characters.
	const std::string longName = std::string(150, 'n') + ".wav";
	CHECK(sf::importName("/x/" + longName, ".wav") == std::string(91, 'n') + ".wav");
	const std::string under = "x" + repeat(kA, 40) + ".wav"; // 45 characters, 125 bytes
	CHECK(sf::importName("/x/" + under, ".wav") == under);
	const std::string accents = repeat(kE, 60) + ".wav"; // 64 characters, 124 bytes
	CHECK(sf::importName("/x/" + accents, ".wav") == accents);
	std::string cut = sf::importName("/x/" + repeat(kE, 150) + ".wav", ".wav");
	CHECK_MSG(cut == repeat(kE, 91) + ".wav", cut);
	cut = sf::importName("/x/" + repeat(kNfdE, 80) + ".wav", ".wav"); // 160 characters: e and its mark go together
	CHECK_MSG(cut == repeat(kNfdE, 45) + ".wav", cut);
	cut = sf::importName("/x/" + repeat(kSmile, 99) + ".wav", ".wav"); // 99 characters, 400 bytes
	CHECK_MSG(u8::isValid(cut) && cut.size() <= sf::kMaxNameBytes - 5 && cut == repeat(kSmile, 61) + ".wav", cut);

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
	// Multi-byte names come in whole (APFS refuses a name cut inside a character).
	const std::string tone = wav(1, 1, 16, std::string(4, '\0'));
	for (const std::string& name : {accents, under, repeat(kNfdE, 40) + ".wav", repeat(kE, 120) + ".wav",
	                                repeat(kNfdE, 80) + ".wav", repeat(kSmile, 62) + ".wav"}) { // each under 255 bytes
		write(tmp / "elsewhere" / name, tone);
		i = sf::importSample(card.string(), (tmp / "elsewhere" / name).string());
		CHECK_MSG(i.ok && i.cardPath == "SAMPLES/IMPORTED/" + sf::importName(name, ".wav")
		              && fs::exists(card / i.cardPath),
		          i.error + " " + i.cardPath);
	}
	i = sf::importSample(card.string(), (tmp / "elsewhere" / accents).string());
	CHECK(i.ok && i.cardPath == "SAMPLES/IMPORTED/" + repeat(kE, 60) + " 2.wav");
	// A sample without a sample extension takes its header's, so that a listing shows it.
	write(tmp / "elsewhere/clap", tone);
	i = sf::importSample(card.string(), (tmp / "elsewhere/clap").string());
	CHECK(i.ok && i.cardPath == "SAMPLES/IMPORTED/clap.wav");
	write(tmp / "elsewhere/pad.mp3", std::string("FORM\0\0\0\x04" "AIFF", 12));
	i = sf::importSample(card.string(), (tmp / "elsewhere/pad.mp3").string());
	CHECK(i.ok && i.cardPath == "SAMPLES/IMPORTED/pad.mp3.aif");
	const sf::Listing l = sf::listFolder(card.string(), "SAMPLES/IMPORTED");
	bool shown = false;
	for (const sf::FileInfo& f : l.files) {
		shown = shown || f.name == "clap.wav";
	}
	CHECK(shown);
}

void testKitName() {
	CHECK(sf::kitNameFromSample("SAMPLES/GEN Ride 1.wav") == "GEN Ride 1 Kit");
	CHECK(sf::kitNameFromSample("SAMPLES/A/noext") == "noext Kit");
	// KITS/<name>.XML keeps to 100 characters, cut between characters.
	CHECK(sf::kitNameFromSample("SAMPLES/" + std::string(120, 'k') + ".wav") == std::string(92, 'k') + " Kit");
	CHECK(sf::kitNameFromSample("SAMPLES/" + repeat(kE, 120) + ".wav") == repeat(kE, 92) + " Kit");
	CHECK(sf::kitNameFromSample("SAMPLES/" + repeat(kNfdE, 60) + ".wav") == repeat(kNfdE, 46) + " Kit");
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
	testUtf8();
	testWaveforms(card);
	testOddWavs(card);
	testWavetablesAndAiff(card);
	testListing(card);
	testKitName();
	testImport(card, tmp);
	testDx7Banks(card); // after testListing, which lists DX7/ as it finds it
	std::fprintf(stderr, "sample files tests: %d failure(s)\n", gFailures);
	return gFailures == 0 ? 0 : 1;
}
