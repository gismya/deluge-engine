// The Render player's portable parts (E16, spec §6.5): the WAV reader, PlayerSource (cues, A/B switch, seek, stop,
// the lock-free swap), Mixer::waitForPull and the output switch (SetDevices' audio half) with a fake backend.
// No device is opened.
//
//   test_player --unit
#include "pump/audio_output.h"
#include "pump/mixer.h"
#include "pump/output_switch.h"
#include "pump/player.h"
#include "pump/wav_reader.h"

#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <map>
#include <memory>
#include <semaphore>
#include <string>
#include <thread>
#include <vector>

using namespace deluge::engine::pump;

namespace {

int failures = 0;

#define CHECK(cond)                                                                                                    \
	do {                                                                                                               \
		if (!(cond)) {                                                                                                 \
			std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);                                               \
			++failures;                                                                                                \
		}                                                                                                              \
	} while (0)

// ---- WAV bytes

void put16(std::vector<uint8_t>& b, uint32_t v) {
	b.push_back(static_cast<uint8_t>(v));
	b.push_back(static_cast<uint8_t>(v >> 8));
}
void put32(std::vector<uint8_t>& b, uint32_t v) {
	put16(b, v & 0xFFFF);
	put16(b, v >> 16);
}
void putTag(std::vector<uint8_t>& b, const char* tag) {
	b.insert(b.end(), tag, tag + 4);
}

struct WavSpec {
	uint16_t format = 1; // 1 PCM, 3 float, 0xFFFE extensible
	uint16_t subFormat = 1;
	uint16_t channels = 2;
	uint32_t rate = 44100;
	uint16_t bits = 24;
	bool oddChunkFirst = false; // a LIST-like chunk of odd size (padded) before fmt
	uint32_t dataSizeField = 0; // 0: the real size
};

std::vector<uint8_t> makeWav(const WavSpec& s, const std::vector<uint8_t>& data) {
	std::vector<uint8_t> b;
	putTag(b, "RIFF");
	put32(b, 0); // patched
	putTag(b, "WAVE");
	if (s.oddChunkFirst) {
		putTag(b, "LIST");
		put32(b, 3);
		b.insert(b.end(), {'a', 'b', 'c', 0}); // 3 bytes + pad
	}
	putTag(b, "fmt ");
	const bool ext = s.format == 0xFFFE;
	put32(b, ext ? 40 : 16);
	put16(b, s.format);
	put16(b, s.channels);
	put32(b, s.rate);
	const uint16_t align = static_cast<uint16_t>(s.channels * s.bits / 8);
	put32(b, s.rate * align);
	put16(b, align);
	put16(b, s.bits);
	if (ext) {
		put16(b, 22);
		put16(b, s.bits);
		put32(b, 3);
		put16(b, s.subFormat);
		const uint8_t guidTail[14] = {0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71};
		b.insert(b.end(), guidTail, guidTail + 14);
	}
	putTag(b, "data");
	put32(b, s.dataSizeField != 0 ? s.dataSizeField : static_cast<uint32_t>(data.size()));
	b.insert(b.end(), data.begin(), data.end());
	const uint32_t riff = static_cast<uint32_t>(b.size() - 8);
	std::memcpy(&b[4], &riff, 4);
	return b;
}

void put24(std::vector<uint8_t>& b, int32_t v) {
	b.push_back(static_cast<uint8_t>(v));
	b.push_back(static_cast<uint8_t>(v >> 8));
	b.push_back(static_cast<uint8_t>(v >> 16));
}

void testRender24IsExact() {
	std::vector<uint8_t> data;
	const int32_t values[] = {0, 1, -1, 0x7FFFFF, -0x800000, 12345, -54321, 42};
	for (int32_t v : values) {
		put24(data, v);
	}
	WavSpec spec;
	spec.oddChunkFirst = true;
	const auto bytes = makeWav(spec, data);
	WavAudio a;
	std::string err;
	CHECK(decodeWav(bytes.data(), bytes.size(), &a, &err));
	CHECK(a.frames() == 4);
	CHECK(a.sourceRate == 44100 && a.sourceChannels == 2 && a.sourceBits == 24);
	for (size_t i = 0; i < 8 && i < a.samples.size(); ++i) {
		CHECK(a.samples[i] == static_cast<int32_t>(static_cast<uint32_t>(values[i]) << 8));
	}
	// Cut short (a file still being written): whole frames only.
	auto cut = bytes;
	cut.resize(cut.size() - 4);
	CHECK(decodeWav(cut.data(), cut.size(), &a, &err));
	CHECK(a.frames() == 3);
	// A streaming writer's size field (0xFFFFFFFF): the rest of the file.
	spec.dataSizeField = 0xFFFFFFFF;
	const auto streaming = makeWav(spec, data);
	CHECK(decodeWav(streaming.data(), streaming.size(), &a, &err));
	CHECK(a.frames() == 4);
}

void testSampleShapes() {
	WavAudio a;
	std::string err;
	{ // 16-bit mono: both sides
		std::vector<uint8_t> d;
		put16(d, 0x1234);
		put16(d, static_cast<uint16_t>(-2));
		WavSpec s;
		s.channels = 1;
		s.bits = 16;
		const auto b = makeWav(s, d);
		CHECK(decodeWav(b.data(), b.size(), &a, &err));
		CHECK(a.frames() == 2);
		CHECK(a.samples.size() == 4 && a.samples[0] == 0x12340000 && a.samples[1] == 0x12340000);
		CHECK(a.samples.size() == 4 && a.samples[2] == -2 * 65536 && a.samples[3] == -2 * 65536);
	}
	{ // 8-bit unsigned
		std::vector<uint8_t> d = {128, 255, 0, 128};
		WavSpec s;
		s.bits = 8;
		const auto b = makeWav(s, d);
		CHECK(decodeWav(b.data(), b.size(), &a, &err));
		CHECK(a.samples.size() == 4 && a.samples[0] == 0 && a.samples[1] == 127 << 24 && a.samples[2] == INT32_MIN);
	}
	{ // 32-bit float, clamped
		std::vector<uint8_t> d;
		const float f[] = {0.5f, -1.0f, 2.0f, -3.0f};
		for (float x : f) {
			uint32_t u;
			std::memcpy(&u, &x, 4);
			put32(d, u);
		}
		WavSpec s;
		s.format = 3;
		s.bits = 32;
		const auto b = makeWav(s, d);
		CHECK(decodeWav(b.data(), b.size(), &a, &err));
		CHECK(a.samples.size() == 4 && a.samples[0] == 1 << 30 && a.samples[1] == INT32_MIN
		      && a.samples[2] == INT32_MAX && a.samples[3] == INT32_MIN);
	}
	{ // extensible 24-bit PCM, 4 channels: the first two
		std::vector<uint8_t> d;
		for (int32_t v : {1, 2, 3, 4}) {
			put24(d, v);
		}
		WavSpec s;
		s.format = 0xFFFE;
		s.channels = 4;
		const auto b = makeWav(s, d);
		CHECK(decodeWav(b.data(), b.size(), &a, &err));
		CHECK(a.samples.size() == 2 && a.samples[0] == 1 << 8 && a.samples[1] == 2 << 8);
	}
	{ // 22050 Hz: twice the frames, linear in between
		std::vector<uint8_t> d;
		for (int16_t v : {0, 0, 1000, 1000, 2000, 2000}) {
			put16(d, static_cast<uint16_t>(v));
		}
		WavSpec s;
		s.bits = 16;
		s.rate = 22050;
		const auto b = makeWav(s, d);
		CHECK(decodeWav(b.data(), b.size(), &a, &err));
		CHECK(a.frames() == 6);
		CHECK(a.sourceRate == 22050);
		if (a.frames() == 6) {
			CHECK(a.samples[2] == 500 * 65536);  // frame 1: halfway from 0 to 1000
			CHECK(a.samples[4] == 1000 * 65536); // frame 2: the source's frame 1
		}
	}
	{ // refused
		const uint8_t junk[] = "not a wav file at all, really";
		CHECK(!decodeWav(junk, sizeof junk, &a, &err) && !err.empty());
		WavSpec s;
		s.format = 2; // ADPCM
		s.bits = 4;
		const auto b = makeWav(s, std::vector<uint8_t>(8, 0));
		err.clear();
		CHECK(!decodeWav(b.data(), b.size(), &a, &err) && !err.empty());
		std::vector<uint8_t> noData = makeWav(WavSpec{}, {});
		noData.resize(noData.size() - 8); // drop the data chunk's header
		err.clear();
		CHECK(!decodeWav(noData.data(), noData.size(), &a, &err) && !err.empty());
	}
	err.clear();
	CHECK(!readWavFile("/nonexistent/deluge-engine-test.wav", &a, &err) && !err.empty());
}

// ---- PlayerSource

// Frame n of track `id` is (id * 1000000 + n, -(id * 1000000 + n)).
std::shared_ptr<const Track> makeTrack(int id, size_t frames) {
	auto t = std::make_shared<Track>();
	t->path = "track" + std::to_string(id) + ".wav";
	t->samples.resize(frames * 2);
	for (size_t n = 0; n < frames; ++n) {
		t->samples[n * 2] = id * 1000000 + static_cast<int32_t>(n);
		t->samples[n * 2 + 1] = -(id * 1000000 + static_cast<int32_t>(n));
	}
	return t;
}

std::vector<int32_t> pullFrames(Mixer& mixer, size_t frames) {
	std::vector<int32_t> out(frames * 2, 0x55555555);
	mixer.pull(out.data(), frames);
	return out;
}

void testPlayerCues() {
	Mixer mixer;
	PlayerSource player(mixer);
	CHECK(mixer.addSource(&player));
	CHECK(pullFrames(mixer, 4) == std::vector<int32_t>(8, 0)); // nothing cued: silence
	CHECK(!player.seek(10));
	CHECK(player.status().track == nullptr);

	auto a = makeTrack(1, 1000);
	auto b = makeTrack(2, 1000);
	player.play(a, 100);
	PlayerSource::Status st = player.status();
	CHECK(st.track == a && st.frame == 100 && !st.ended); // before the audio thread has run: the cue's start
	auto out = pullFrames(mixer, 10);
	CHECK(out[0] == 1000100 && out[1] == -1000100 && out[18] == 1000109);
	CHECK(player.status().frame == 110);

	// A/B: the next block is B at its cue, no gap and no silence.
	player.play(b, 110);
	out = pullFrames(mixer, 5);
	CHECK(out[0] == 2000110 && out[8] == 2000114);
	CHECK(player.status().track == b && player.status().frame == 115);

	CHECK(player.seek(990));
	out = pullFrames(mixer, 20); // 10 frames, then silence: the end
	CHECK(out[0] == 2000990 && out[18] == 2000999 && out[20] == 0 && out[39] == 0);
	st = player.status();
	CHECK(st.ended && st.frame == 1000 && st.track == b);
	CHECK(player.seek(0)); // an ended track plays again from a seek
	out = pullFrames(mixer, 1);
	CHECK(out[0] == 2000000 && !player.status().ended);

	player.play(a, 5000); // past the end: ended at once
	CHECK(pullFrames(mixer, 3) == std::vector<int32_t>(6, 0));
	CHECK(player.status().ended);

	player.play(a, 0);
	pullFrames(mixer, 3);
	player.stop();
	CHECK(pullFrames(mixer, 3) == std::vector<int32_t>(6, 0));
	CHECK(player.status().track == nullptr);

	// A limit with a fade: 100 frames from 200, the last 10 fading to nothing.
	auto loud = std::make_shared<Track>();
	loud->samples.assign(1000 * 2, 1 << 30);
	player.play(loud, 200, 100, 10);
	out = pullFrames(mixer, 120);
	CHECK(out[0] == 1 << 30 && out[89 * 2] == 1 << 30);
	CHECK(out[90 * 2] < (1 << 30) && out[90 * 2] > out[99 * 2] && out[99 * 2] > 0);
	CHECK(out[100 * 2] == 0 && out[119 * 2] == 0);
	CHECK(player.status().ended && player.status().frame == 300);
	// An empty file: ended at once, silence.
	player.play(std::make_shared<Track>(), 0);
	CHECK(pullFrames(mixer, 3) == std::vector<int32_t>(6, 0));
	CHECK(player.status().ended && player.status().frame == 0);
	mixer.removeSource(&player);
}

// The audio clock's ticks: one per `everyFrames` played of a cue, one at its end, none while stopped or ended.
void testPlayerTicks() {
	Mixer mixer;
	PlayerSource player(mixer);
	std::counting_semaphore<> tick{0};
	player.setTick(&tick, 100);
	mixer.addSource(&player);
	auto count = [&] {
		int n = 0;
		while (tick.try_acquire()) {
			++n;
		}
		return n;
	};
	pullFrames(mixer, 500);
	CHECK(count() == 0); // nothing cued
	player.play(makeTrack(1, 1000), 0);
	for (int i = 0; i < 9; ++i) {
		pullFrames(mixer, 64); // 576 frames
	}
	CHECK(count() == 5);
	pullFrames(mixer, 1000); // to the end (424 more) in one block: at most one release a block
	CHECK(count() == 1);
	pullFrames(mixer, 1000);
	CHECK(count() == 0); // ended: quiet
	player.seek(950);    // a new cue starts its count again
	pullFrames(mixer, 10);
	CHECK(count() == 0);
	pullFrames(mixer, 100);
	CHECK(count() == 1); // the end
	mixer.removeSource(&player);
}

class SlowSource : public Source {
public:
	void render(int32_t* out, size_t frames) override {
		inside.store(true);
		std::this_thread::sleep_for(std::chrono::milliseconds(30));
		std::memset(out, 0, frames * kChannels * sizeof(int32_t));
		returned.store(true);
	}
	std::atomic<bool> inside{false};
	std::atomic<bool> returned{false};
};

void testWaitForPull() {
	Mixer mixer;
	const auto t0 = std::chrono::steady_clock::now();
	mixer.waitForPull(); // no pull: at once
	CHECK(std::chrono::steady_clock::now() - t0 < std::chrono::milliseconds(5));
	SlowSource slow;
	mixer.addSource(&slow);
	std::thread audio([&] {
		std::vector<int32_t> buf(16 * kChannels);
		mixer.pull(buf.data(), 16);
	});
	while (!slow.inside.load()) {
		std::this_thread::yield();
	}
	mixer.waitForPull();
	CHECK(slow.returned.load());
	audio.join();
}

// The swap is safe while the audio thread pulls: under ASan a track freed too early is a use-after-free. Every frame
// out is a frame of some track the control thread cued (never garbage), in order within a track.
void testSwapWhilePulling() {
	Mixer mixer;
	PlayerSource player(mixer);
	mixer.addSource(&player);
	std::atomic<bool> running{true};
	std::atomic<bool> bad{false};
	std::atomic<int> maxId{0};
	std::thread audio([&] {
		std::vector<int32_t> buf(37 * kChannels);
		while (running.load()) {
			mixer.pull(buf.data(), 37);
			for (size_t i = 0; i < 37; ++i) {
				const int32_t v = buf[i * 2];
				if (v == 0) {
					continue;
				}
				const int id = v / 1000000;
				if (buf[i * 2 + 1] != -v || id < 1 || id > maxId.load() || v % 1000000 >= 4096) {
					bad.store(true);
				}
			}
		}
	});
	for (int id = 1; id <= 400; ++id) {
		maxId.store(id);
		player.play(makeTrack(id, 4096), static_cast<uint64_t>(id % 50)); // the only reference: freed on the next swap
		std::this_thread::sleep_for(std::chrono::microseconds(50 + (id % 5) * 40));
		if (id % 7 == 0) {
			player.seek(static_cast<uint64_t>(id));
		}
		if (id % 11 == 0) {
			player.stop();
		}
	}
	running.store(false);
	audio.join();
	mixer.removeSource(&player);
	CHECK(!bad.load());
}

// ---- OutputSwitch

struct Log {
	std::vector<std::string> events;
	int running = 0;
	int maxRunning = 0;
	std::string failStart; // a spec name whose start() fails
	std::map<std::string, uint32_t> ids; // a named output's device ID now (#83); absent: 0
};

class FakeOutput : public AudioOutput {
public:
	FakeOutput(Log& log, std::string name, uint32_t id = 0) : log_(log), name_(std::move(name)), id_(id) {}
	~FakeOutput() override { stop(); }
	bool start(std::string* err) override {
		if (name_ == log_.failStart) {
			*err = "cannot start " + name_;
			log_.events.push_back("fail " + name_);
			return false;
		}
		started_ = true;
		log_.events.push_back("start " + name_);
		log_.maxRunning = std::max(log_.maxRunning, ++log_.running);
		return true;
	}
	void stop() override {
		if (started_) {
			started_ = false;
			--log_.running;
			log_.events.push_back("stop " + name_);
		}
	}
	std::string description() const override { return name_; }
	uint32_t deviceId() const override { return id_; }

private:
	Log& log_;
	std::string name_;
	uint32_t id_;
	bool started_ = false;
};

AudioSpec named(const std::string& n) {
	AudioSpec s;
	s.kind = AudioSpec::Kind::Named;
	s.name = n;
	return s;
}
AudioSpec defaultSpec() {
	AudioSpec s;
	s.kind = AudioSpec::Kind::Default;
	return s;
}

OutputSwitch::Opener fakeOpener(Log& log) {
	return [&log](const AudioSpec& spec, std::string* err) -> std::unique_ptr<AudioOutput> {
		const std::string name = describe(spec);
		if (spec.kind == AudioSpec::Kind::Named && spec.name == "missing") {
			*err = "no output named missing";
			log.events.push_back("open-fail " + name);
			return nullptr;
		}
		const auto id = spec.kind == AudioSpec::Kind::Named ? log.ids.find(spec.name) : log.ids.end();
		return std::make_unique<FakeOutput>(log, name, id != log.ids.end() ? id->second : 0);
	};
}

void testOutputSwitch() {
	Log log;
	{
		OutputSwitch sw(defaultSpec(), fakeOpener(log));
		std::string err;
		CHECK(sw.start(&err));
		CHECK(!sw.pinnedToNull() && sw.running());
		const std::string def = describe(defaultSpec());
		const std::string spk = describe(named("Speakers"));
		CHECK(sw.select(named("Speakers"), &err));
		CHECK(sw.chosen().name == "Speakers" && sw.active().name == "Speakers");
		CHECK(log.maxRunning == 1); // the old output stops before the new one starts
		CHECK((log.events == std::vector<std::string>{"start " + def, "stop " + def, "start " + spk}));

		// The same output again (the GUI sends SetDevices on every connect): nothing stops, no dropout.
		log.events.clear();
		CHECK(sw.select(named("Speakers"), &err));
		CHECK(log.events.empty());

		// A name that matches nothing (unplugged when the GUI sends its saved choice): false with the reason, the
		// default plays meanwhile, and it stays chosen, so it plays once it is plugged in.
		err.clear();
		CHECK(!sw.select(named("missing"), &err) && !err.empty());
		CHECK(sw.active().kind == AudioSpec::Kind::Default && sw.running() && sw.chosen().name == "missing");
		CHECK((log.events
		       == std::vector<std::string>{"stop " + spk, "open-fail " + describe(named("missing")), "start " + def}));
		log.events.clear();
		CHECK(sw.outputsChanged({{"Built-in", "uid-builtin", true}}).empty()); // still not there: nothing
		CHECK(log.events.empty());

		// One that opens but won't start: the same.
		log.failStart = describe(named("Broken"));
		err.clear();
		CHECK(!sw.select(named("Broken"), &err) && !err.empty());
		CHECK(sw.active().kind == AudioSpec::Kind::Default && sw.running() && sw.chosen().name == "Broken");
		log.failStart.clear();
		CHECK(sw.select(named("Speakers"), &err));

		// The chosen output goes away: the default, with a message; back: the chosen one again.
		std::vector<OutputDevice> without = {{"Built-in", "uid-builtin", true}};
		std::vector<OutputDevice> with = {{"Built-in", "uid-builtin", true}, {"Speakers", "uid-spk", false}};
		CHECK(sw.outputsChanged(with).empty());
		CHECK(sw.active().name == "Speakers");
		const std::string msg = sw.outputsChanged(without);
		CHECK(msg.find("Speakers") != std::string::npos);
		CHECK(sw.active().kind == AudioSpec::Kind::Default && sw.chosen().name == "Speakers");
		CHECK(sw.outputsChanged(without).empty()); // still gone: nothing more
		CHECK(sw.outputsChanged(with).empty());
		CHECK(sw.active().name == "Speakers");
		CHECK(log.maxRunning == 1);

		// #83: unplugged and plugged in between two lists, the output is back under the same name and UID with a new
		// device ID: the one playing is the dead one, so it opens again. The same ID again: nothing.
		log.ids["Speakers"] = 7;
		CHECK(sw.select(named("missing"), &err) == false && sw.select(named("Speakers"), &err));
		with[1].id = 7;
		log.events.clear();
		CHECK(sw.outputsChanged(with).empty());
		CHECK(log.events.empty());
		log.ids["Speakers"] = 9;
		with[1].id = 9;
		CHECK(sw.outputsChanged(with).empty());
		CHECK((log.events == std::vector<std::string>{"stop " + spk, "start " + spk}));
		CHECK(sw.active().name == "Speakers" && sw.running());

		// By UID too.
		CHECK(outputPresent(named("uid-spk"), with));
		CHECK(!outputPresent(named("uid-spk"), without));
		CHECK(outputPresent(defaultSpec(), {}));
	}
	CHECK(log.running == 0); // the destructor stops it

	// --audio null pins the null backend: select changes nothing.
	Log nullLog;
	{
		OutputSwitch sw(AudioSpec{}, fakeOpener(nullLog));
		std::string err;
		CHECK(sw.start(&err));
		CHECK(sw.pinnedToNull());
		CHECK(sw.select(named("Speakers"), &err));
		CHECK(sw.select(defaultSpec(), &err));
		CHECK(sw.active().kind == AudioSpec::Kind::Null);
		CHECK(sw.outputsChanged({{"Speakers", "uid-spk", true}}).empty());
		CHECK((nullLog.events == std::vector<std::string>{"start null"}));
	}
}

} // namespace

int main(int argc, char** argv) {
	if (argc == 2 && std::strcmp(argv[1], "--unit") == 0) {
		testRender24IsExact();
		testSampleShapes();
		testPlayerCues();
		testPlayerTicks();
		testWaitForPull();
		testSwapWhilePulling();
		testOutputSwitch();
		if (failures == 0) {
			std::printf("all passed\n");
		}
		return failures == 0 ? 0 : 1;
	}
	std::fprintf(stderr, "usage: test_player --unit\n");
	return 2;
}
