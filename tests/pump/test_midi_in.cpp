// MIDI input tests (E9, spec §3.8): `--midi-in` parsing, matching a selection to the inputs, the list tracker, UMP to
// MIDI 1.0 bytes, the backend's receiving end, and the CoreMIDI backend itself through loopbacks.
//
//   test_midi_in --unit                 the portable unit tests (no CoreMIDI)
//   test_midi_in --list                 reads the input list (prints SKIP when CoreMIDI can't be reached)
//   test_midi_in --loopback             through CoreMIDI into a real Pump (prints SKIP when CoreMIDI can't be reached):
//                                       a client sends to the virtual input; a virtual source this test makes appears in
//                                       the list (the change callback), is connected by `all`, and its bytes arrive
//   test_midi_in --send-stdin NAME      waits up to 10 s for the destination NAME, prints "ready", then sends each stdin
//                                       line of hex bytes (e.g. 90 3C 64) to it and prints "sent N"; exits at EOF.
//                                       The `play --midi-in` and serve tests drive the Engine with it
//                                       (tests/pump/midi_sender.py)
//
// The test sends through CoreMIDI itself, so it includes CoreMIDI: tests/ isn't under the Apple-code guard (spec §3.5
// covers engine/).
#include "pump/midi_in.h"
#include "pump/mixer.h"
#include "pump/pump.h"

#include <CoreMIDI/CoreMIDI.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>

using namespace deluge::engine::pump;
using Bytes = std::vector<uint8_t>;

namespace {

int failures = 0;

#define CHECK(cond)                                                                                                    \
	do {                                                                                                               \
		if (!(cond)) {                                                                                                 \
			std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);                                               \
			++failures;                                                                                                \
		}                                                                                                              \
	} while (0)

// ---- Unit tests

void testParseMidiInSpec() {
	std::optional<MidiInputSelection> sel;
	std::string err;
	CHECK(parseMidiInSpec("all", &sel, &err));
	CHECK(sel.has_value() && sel->all && sel->names.empty());

	std::optional<MidiInputSelection> named;
	CHECK(parseMidiInSpec("IAC Driver Bus 1", &named, &err));
	CHECK(parseMidiInSpec("Keystep", &named, &err));
	CHECK(named.has_value() && !named->all);
	CHECK((named->names == std::vector<std::string>{"IAC Driver Bus 1", "Keystep"}));

	std::optional<MidiInputSelection> bad;
	err.clear();
	CHECK(!parseMidiInSpec("", &bad, &err));
	CHECK(!err.empty());
	err.clear();
	CHECK(!parseMidiInSpec("all", &named, &err)); // `all` after a name
	CHECK(err.find("all") != std::string::npos);
	err.clear();
	CHECK(!parseMidiInSpec("Keystep", &sel, &err)); // a name after `all`
	CHECK(!err.empty());
	err.clear();
	CHECK(!parseMidiInSpec("all", &sel, &err)); // `all` twice
	CHECK(!err.empty());

	CHECK(selectionFromNames({}) == MidiInputSelection{});
	CHECK((selectionFromNames({"A"}) == MidiInputSelection{false, {"A"}}));
	CHECK(describe(MidiInputSelection{}) == "every input");
	CHECK(describe(MidiInputSelection{false, {"A", "B"}}) == "'A', 'B'");
}

void testMatchSelection() {
	const std::vector<MidiInputDevice> inputs = {{"Keystep", 11}, {"IAC Driver Bus 1", 22}, {"Keystep", 33}, {"44", 55}};
	SelectionMatch all = matchSelection(MidiInputSelection{}, inputs);
	CHECK(all.take == inputs);
	CHECK(all.missing.empty());

	// Both inputs named Keystep; a unique ID; a name that is also another input's ID matches the name first; one
	// missing. Taken in list order, each once.
	SelectionMatch m = matchSelection(MidiInputSelection{false, {"22", "Keystep", "Nope", "44", "Keystep"}}, inputs);
	CHECK((m.take == std::vector<MidiInputDevice>{{"Keystep", 11}, {"IAC Driver Bus 1", 22}, {"Keystep", 33},
	                                              {"44", 55}}));
	CHECK((m.missing == std::vector<std::string>{"Nope"}));

	SelectionMatch none = matchSelection(MidiInputSelection{false, {"55"}}, inputs); // an ID
	CHECK((none.take == std::vector<MidiInputDevice>{{"44", 55}}));
	SelectionMatch empty = matchSelection(MidiInputSelection{false, {"X"}}, {});
	CHECK(empty.take.empty() && (empty.missing == std::vector<std::string>{"X"}));
}

void testTracker() {
	MidiInputListTracker t;
	CHECK(t.update({})); // the first list always counts
	CHECK(!t.update({}));
	CHECK(t.update({{"A", 1}}));
	CHECK(!t.update({{"A", 1}}));
	CHECK(t.update({{"B", 1}})); // renamed
	CHECK(t.update({}));
}

Bytes decode(std::vector<uint32_t> words, size_t* used = nullptr) {
	uint8_t out[8];
	size_t u = 99;
	const size_t n = umpToMidi1(words.data(), words.size(), out, &u);
	if (used != nullptr) {
		*used = u;
	}
	return Bytes(out, out + n);
}

void testUmpToMidi1() {
	size_t used = 0;
	// MIDI 1.0 channel voice (type 2), group ignored.
	CHECK((decode({0x20903C64}, &used) == Bytes{0x90, 0x3C, 0x64}));
	CHECK(used == 1);
	CHECK((decode({0x2B813C00}) == Bytes{0x81, 0x3C, 0x00}));
	CHECK((decode({0x20C50700}) == Bytes{0xC5, 0x07})); // program change: 2 bytes
	CHECK((decode({0x20D24000}) == Bytes{0xD2, 0x40})); // channel pressure: 2 bytes
	CHECK((decode({0x20E00040}) == Bytes{0xE0, 0x00, 0x40}));
	// System (type 1).
	CHECK((decode({0x10F80000}) == Bytes{0xF8}));
	CHECK((decode({0x10F21234}) == Bytes{0xF2, 0x12, 0x34}));
	CHECK((decode({0x10F30500}) == Bytes{0xF3, 0x05}));
	CHECK((decode({0x10F10500}) == Bytes{0xF1, 0x05}));
	CHECK((decode({0x10FA0000}) == Bytes{0xFA}));
	// SysEx7 (type 3, two words): complete, start / continue / end.
	CHECK((decode({0x3003007D, 0x01000000}, &used) == Bytes{0xF0, 0x00, 0x7D, 0x01, 0xF7}));
	CHECK(used == 2);
	CHECK((decode({0x3016007D, 0x01020304}) == Bytes{0xF0, 0x00, 0x7D, 0x01, 0x02, 0x03, 0x04}));
	CHECK((decode({0x30260506, 0x0708090A}) == Bytes{0x05, 0x06, 0x07, 0x08, 0x09, 0x0A}));
	CHECK((decode({0x30310B00, 0x00000000}) == Bytes{0x0B, 0xF7}));
	CHECK((decode({0x30300000, 0x00000000}) == Bytes{0xF7}));
	// A count past 6 (malformed) is clamped to 6: never more than 8 bytes out.
	CHECK((decode({0x300F007D, 0x01020304}) == Bytes{0xF0, 0x00, 0x7D, 0x01, 0x02, 0x03, 0x04, 0xF7}));
	// Nothing in MIDI 1.0: utility (type 0), MIDI 2.0 voice (type 4, two words), data (type 5, four words), and the
	// sizes of the reserved types.
	CHECK(decode({0x00000000}, &used).empty() && used == 1);
	CHECK(decode({0x40903C00, 0xFFFF0000}, &used).empty() && used == 2);
	CHECK(decode({0x50000000, 0, 0, 0}, &used).empty() && used == 4);
	CHECK(decode({0xB0000000, 0, 0}, &used).empty() && used == 3);
	CHECK(decode({0xF0000000, 0, 0, 0}, &used).empty() && used == 4);
	// Too short for its type: nothing, used 0.
	CHECK(decode({0x3003007D}, &used).empty() && used == 0);
	CHECK(decode({}, &used).empty() && used == 0);
}

class RecordingSink : public MidiSink {
public:
	bool push(const uint8_t* bytes, size_t len) override {
		if (refuse) {
			return false;
		}
		if (onPush) {
			onPush();
		}
		messages.emplace_back(bytes, bytes + len);
		return true;
	}
	bool refuse = false;
	std::function<void()> onPush;
	std::vector<Bytes> messages;
};

void testReceiver() {
	RecordingSink sink;
	MidiReceiver r(sink);
	// One packet: note on, a utility message (nothing), a SysEx; a message cut short at the end is ignored.
	const uint32_t words[] = {0x20903C64, 0x00100000, 0x3003007D, 0x01000000, 0x30160000};
	r.receive(words, 5);
	CHECK(sink.messages.size() == 2);
	CHECK((sink.messages[0] == Bytes{0x90, 0x3C, 0x64}));
	CHECK((sink.messages[1] == Bytes{0xF0, 0x00, 0x7D, 0x01, 0xF7}));
	CHECK(r.bytesReceived() == 8);
	CHECK(r.bytesDropped() == 0);

	sink.refuse = true;
	const uint32_t cc[] = {0x20B00740};
	r.receive(cc, 1);
	CHECK(r.bytesDropped() == 3);
	sink.refuse = false;

	// A second thread that comes in while one is inside the sink drops its words instead of entering it.
	bool once = true;
	sink.onPush = [&] {
		if (once) {
			once = false;
			std::thread other([&] { r.receive(cc, 1); });
			other.join();
		}
	};
	r.receive(cc, 1);
	sink.onPush = nullptr;
	CHECK(sink.messages.size() == 3); // only the first thread's
	CHECK(r.bytesDropped() == 6);

	r.close();
	r.close();
	r.receive(cc, 1);
	CHECK(sink.messages.size() == 3);
}

int unitTests() {
	testParseMidiInSpec();
	testMatchSelection();
	testTracker();
	testUmpToMidi1();
	testReceiver();
	if (failures == 0) {
		std::printf("all passed\n");
	}
	return failures == 0 ? 0 : 1;
}

// ---- CoreMIDI tests

int listTest() {
	std::string err;
	const std::vector<MidiInputDevice> inputs = listMidiInputs(&err);
	if (!err.empty()) {
		std::printf("SKIP: CoreMIDI can't be reached here: %s\n", err.c_str());
		return 0;
	}
	std::vector<int32_t> ids;
	for (const MidiInputDevice& d : inputs) {
		std::printf("%s\t%d\n", d.name.c_str(), d.uniqueId);
		CHECK(!d.name.empty());
		CHECK(std::find(ids.begin(), ids.end(), d.uniqueId) == ids.end());
		ids.push_back(d.uniqueId);
	}
	std::printf("%zu inputs\n", inputs.size());
	return failures == 0 ? 0 : 1;
}

// MIDI 1.0 bytes as UMP words (MIDI 1.0 protocol), written independently of umpToMidi1: channel voice messages and one
// SysEx (complete, or split into pieces of 6 bytes).
std::vector<uint32_t> toUmp(const Bytes& b) {
	std::vector<uint32_t> w;
	if (b.empty()) {
		return w;
	}
	if (b[0] == 0xF0) {
		Bytes data(b.begin() + 1, b.end() - (b.back() == 0xF7 ? 1 : 0));
		size_t pos = 0;
		do {
			const size_t n = std::min<size_t>(6, data.size() - pos);
			const bool first = pos == 0;
			const bool last = pos + n == data.size();
			const uint32_t status = first && last ? 0 : first ? 1 : last ? 3 : 2;
			uint8_t d[6] = {};
			std::memcpy(d, data.data() + pos, n);
			w.push_back(0x30000000u | (status << 20) | (static_cast<uint32_t>(n) << 16) | (d[0] << 8) | d[1]);
			w.push_back((static_cast<uint32_t>(d[2]) << 24) | (d[3] << 16) | (d[4] << 8) | d[5]);
			pos += n;
		} while (pos < data.size());
		return w;
	}
	const uint32_t d1 = b.size() > 1 ? b[1] : 0;
	const uint32_t d2 = b.size() > 2 ? b[2] : 0;
	w.push_back(0x20000000u | (static_cast<uint32_t>(b[0]) << 16) | (d1 << 8) | d2);
	return w;
}

// An event list with one packet holding `messages`.
struct EventList {
	alignas(MIDIEventList) uint8_t storage[1024];
	MIDIEventList* list() { return reinterpret_cast<MIDIEventList*>(storage); }
	explicit EventList(const std::vector<Bytes>& messages) {
		std::vector<uint32_t> words;
		for (const Bytes& m : messages) {
			std::vector<uint32_t> w = toUmp(m);
			words.insert(words.end(), w.begin(), w.end());
		}
		MIDIEventPacket* p = MIDIEventListInit(list(), kMIDIProtocol_1_0);
		p = MIDIEventListAdd(list(), sizeof(storage), p, 0, words.size(), words.data());
		if (p == nullptr) {
			std::fprintf(stderr, "event list too long\n");
			std::abort();
		}
	}
};

std::string endpointName(MIDIEndpointRef e) {
	CFStringRef name = nullptr;
	if (MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &name) != noErr || name == nullptr) {
		if (MIDIObjectGetStringProperty(e, kMIDIPropertyName, &name) != noErr || name == nullptr) {
			return {};
		}
	}
	char buf[512] = {};
	CFStringGetCString(name, buf, sizeof(buf), kCFStringEncodingUTF8);
	CFRelease(name);
	return buf;
}

MIDIEndpointRef findDestination(const std::string& name, std::chrono::milliseconds wait) {
	const auto until = std::chrono::steady_clock::now() + wait;
	do {
		for (ItemCount i = 0, n = MIDIGetNumberOfDestinations(); i < n; ++i) {
			MIDIEndpointRef d = MIDIGetDestination(i);
			if (endpointName(d) == name) {
				return d;
			}
		}
		std::this_thread::sleep_for(std::chrono::milliseconds(20));
	} while (std::chrono::steady_clock::now() < until);
	return 0;
}

CFStringRef cfString(const std::string& s) {
	return CFStringCreateWithCString(nullptr, s.c_str(), kCFStringEncodingUTF8);
}

// A fake firmware behind a real Pump: records what reaches PumpEngine::midi on the engine thread.
class FakeEngine : public PumpEngine {
public:
	bool boot(Pump& pump, std::string*) override {
		pump_ = &pump;
		return true;
	}
	void run(size_t frames) override {
		const int32_t frame[2] = {0, 0};
		for (size_t i = 0; i < frames; ++i) {
			pump_->runCommand();
			pump_->deliver(frame);
		}
	}
	bool midi(const uint8_t* bytes, size_t len, bool /*external*/) override {
		std::lock_guard<std::mutex> lock(mutex_);
		bytes_.insert(bytes_.end(), bytes, bytes + len);
		cv_.notify_all();
		return true;
	}
	// Waits until `want` bytes beyond `from` have arrived; returns those that did.
	Bytes waitFor(size_t from, size_t want, std::chrono::milliseconds wait) {
		std::unique_lock<std::mutex> lock(mutex_);
		cv_.wait_for(lock, wait, [&] { return bytes_.size() >= from + want; });
		return Bytes(bytes_.begin() + static_cast<long>(std::min(from, bytes_.size())), bytes_.end());
	}
	size_t count() {
		std::lock_guard<std::mutex> lock(mutex_);
		return bytes_.size();
	}

private:
	Pump* pump_ = nullptr;
	std::mutex mutex_;
	std::condition_variable cv_;
	Bytes bytes_;
};

Bytes concat(const std::vector<Bytes>& messages) {
	Bytes all;
	for (const Bytes& m : messages) {
		all.insert(all.end(), m.begin(), m.end());
	}
	return all;
}

void printBytes(const char* what, const Bytes& b) {
	std::printf("%s:", what);
	for (uint8_t x : b) {
		std::printf(" %02X", x);
	}
	std::printf("\n");
}

struct ListWaiter {
	std::mutex mutex;
	std::condition_variable cv;
	std::vector<MidiInputDevice> last;
	int calls = 0;

	void changed(const std::vector<MidiInputDevice>& list) {
		std::lock_guard<std::mutex> lock(mutex);
		last = list;
		++calls;
		cv.notify_all();
	}
	bool waitUntil(const std::function<bool(const std::vector<MidiInputDevice>&)>& pred,
	               std::chrono::milliseconds wait) {
		std::unique_lock<std::mutex> lock(mutex);
		return cv.wait_for(lock, wait, [&] { return calls > 0 && pred(last); });
	}
};

bool hasInput(const std::vector<MidiInputDevice>& list, const std::string& name) {
	return std::any_of(list.begin(), list.end(), [&](const MidiInputDevice& d) { return d.name == name; });
}

// A virtual source named `name`, with unique ID `id` (0: CoreMIDI's own).
MIDIEndpointRef makeSource(MIDIClientRef client, const std::string& name, SInt32 id) {
	MIDIEndpointRef src = 0;
	CFStringRef cfName = cfString(name);
	const OSStatus st = MIDISourceCreateWithProtocol(client, cfName, kMIDIProtocol_1_0, &src);
	CFRelease(cfName);
	if (st != noErr) {
		std::printf("MIDISourceCreateWithProtocol '%s': %d\n", name.c_str(), static_cast<int>(st));
		return 0;
	}
	if (id != 0 && MIDIObjectSetIntegerProperty(src, kMIDIPropertyUniqueID, id) != noErr) {
		std::printf("couldn't give '%s' the unique ID %d\n", name.c_str(), static_cast<int>(id));
	}
	return src;
}

bool waitConnected(const MidiInput& in, const std::string& name, std::chrono::milliseconds wait) {
	const auto until = std::chrono::steady_clock::now() + wait;
	while (!hasInput(in.connected(), name)) {
		if (std::chrono::steady_clock::now() >= until) {
			return false;
		}
		std::this_thread::sleep_for(std::chrono::milliseconds(10));
	}
	return true;
}

// Whole copies of `msg` in `got` (3-byte messages), -1 when a message is neither `msg` nor one of `earlier`.
int copiesOf(const Bytes& got, const Bytes& msg, const std::vector<Bytes>& earlier) {
	int copies = 0;
	for (size_t i = 0; i + msg.size() <= got.size(); i += msg.size()) {
		const Bytes one(got.begin() + static_cast<long>(i), got.begin() + static_cast<long>(i + msg.size()));
		if (one == msg) {
			++copies;
		}
		else if (std::find(earlier.begin(), earlier.end(), one) == earlier.end()) {
			return -1;
		}
	}
	return copies;
}

// Sends `msg` from `src` every 100 ms until it reaches the engine (the backend connects a new source on CoreMIDI's
// notification, which comes a little after the source exists). True when it arrived and everything that came was
// whole copies of it or of an earlier message: a copy sent before the arrival can still be on its way, so later calls
// accept late copies of what earlier calls sent (`sent`, which this adds `msg` to) instead of waiting a fixed time.
bool sendUntilArrives(FakeEngine& engine, MIDIEndpointRef src, const Bytes& msg, std::chrono::milliseconds wait,
                      std::vector<Bytes>* sent) {
	const size_t before = engine.count();
	const auto until = std::chrono::steady_clock::now() + wait;
	EventList events({msg});
	Bytes got;
	int copies = 0;
	while (copies == 0 && std::chrono::steady_clock::now() < until) {
		if (MIDIReceivedEventList(src, events.list()) != noErr) {
			return false;
		}
		got = engine.waitFor(before, got.size() + msg.size(), std::chrono::milliseconds(100));
		copies = copiesOf(got, msg, *sent);
		if (copies < 0) {
			printBytes("unexpected", got);
			return false;
		}
	}
	sent->push_back(msg);
	if (copies == 0) {
		printBytes("never arrived; got", got);
	}
	return copies > 0;
}

int loopbackTest() {
	constexpr auto kWait = std::chrono::milliseconds(5000);
	const std::string tag = std::to_string(getpid());
	const std::string virtualName = "deluge-engine test input " + tag;
	const std::string sourceName = "deluge-engine test source " + tag;

	Mixer mixer;
	FakeEngine engine;
	PumpOptions pumpOptions;
	pumpOptions.realtimeEngineThread = false;
	Pump pump(engine, mixer, pumpOptions);
	std::string err;
	if (!pump.start(&err)) {
		std::printf("FAIL pump start: %s\n", err.c_str());
		return 1;
	}
	PumpMidiSink sink(pump);
	ListWaiter lists;
	MidiInputOptions options;
	options.virtualName = virtualName;
	options.onInputsChanged = [&](const std::vector<MidiInputDevice>& list) { lists.changed(list); };
	std::unique_ptr<MidiInput> in = openMidiInput(sink, options, &err);
	if (!in) {
		std::printf("SKIP: CoreMIDI can't be reached here: %s\n", err.c_str());
		pump.stop();
		return 0;
	}
	CHECK(in->virtualName() == virtualName);
	CHECK(in->select(MidiInputSelection{}).empty());

	// The sending side: a client of its own, as another app would be.
	MIDIClientRef client = 0;
	MIDIPortRef out = 0;
	CFStringRef clientName = cfString("deluge-engine test sender " + tag);
	OSStatus st = MIDIClientCreate(clientName, nullptr, nullptr, &client);
	CFRelease(clientName);
	if (st != noErr) {
		std::printf("FAIL MIDIClientCreate for the sender: %d\n", static_cast<int>(st));
		return 1;
	}
	CFStringRef portName = cfString("out");
	CHECK(MIDIOutputPortCreate(client, portName, &out) == noErr);
	CFRelease(portName);

	// 1. Another app sends to the virtual input: the bytes reach the firmware's side of the pump, in order.
	const MIDIEndpointRef dest = findDestination(virtualName, kWait);
	CHECK(dest != 0);
	const std::vector<Bytes> sent = {{0x90, 0x3C, 0x64}, {0xC1, 0x05}, {0xB0, 0x07, 0x40},
	                                 {0xF0, 0x00, 0x7D, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0xF7},
	                                 {0x80, 0x3C, 0x00}};
	if (dest != 0) {
		EventList events(sent);
		CHECK(MIDISendEventList(out, dest, events.list()) == noErr);
		const Bytes want = concat(sent);
		const Bytes got = engine.waitFor(0, want.size(), kWait);
		printBytes("virtual input received", got);
		CHECK(got == want);
	}

	// 2. A new input appears (a virtual source this test makes): the change callback lists it, `all` connects it,
	// and what it sends arrives.
	MIDIEndpointRef src = 0;
	CFStringRef srcName = cfString(sourceName);
	CHECK(MIDISourceCreateWithProtocol(client, srcName, kMIDIProtocol_1_0, &src) == noErr);
	CFRelease(srcName);
	CHECK(lists.waitUntil([&](const auto& l) { return hasInput(l, sourceName); }, kWait));
	CHECK(hasInput(listMidiInputs(), sourceName));
	CHECK(hasInput(in->connected(), sourceName));
	{
		const size_t before = engine.count();
		const std::vector<Bytes> msg = {{0x91, 0x40, 0x50}};
		EventList events(msg);
		CHECK(MIDIReceivedEventList(src, events.list()) == noErr);
		const Bytes got = engine.waitFor(before, 3, kWait);
		printBytes("new source received", got);
		CHECK(got == concat(msg));
	}

	// 3. A selection that leaves it out disconnects it; the virtual input still plays. Missing names come back.
	const std::vector<std::string> missing = in->select(MidiInputSelection{false, {"deluge-engine: no such input"}});
	CHECK((missing == std::vector<std::string>{"deluge-engine: no such input"}));
	CHECK(!hasInput(in->connected(), sourceName));
	{
		const size_t before = engine.count();
		const std::vector<Bytes> msg = {{0x92, 0x41, 0x51}};
		EventList events(msg);
		CHECK(MIDIReceivedEventList(src, events.list()) == noErr);
		std::this_thread::sleep_for(std::chrono::milliseconds(300));
		CHECK(engine.count() == before); // not connected: nothing
		if (dest != 0) {
			const std::vector<Bytes> v = {{0x93, 0x42, 0x52}};
			EventList ve(v);
			CHECK(MIDISendEventList(out, dest, ve.list()) == noErr);
			CHECK(engine.waitFor(before, 3, kWait) == concat(v));
		}
	}

	// 4. Selected by name, it is connected again.
	CHECK(in->select(MidiInputSelection{false, {sourceName}}).empty());
	CHECK(hasInput(in->connected(), sourceName));
	{
		const size_t before = engine.count();
		const std::vector<Bytes> msg = {{0x94, 0x43, 0x53}};
		EventList events(msg);
		CHECK(MIDIReceivedEventList(src, events.list()) == noErr);
		CHECK(engine.waitFor(before, 3, kWait) == concat(msg));
	}

	// 5. It goes: the change callback says so and it is no longer connected.
	CHECK(MIDIEndpointDispose(src) == noErr);
	CHECK(lists.waitUntil([&](const auto& l) { return !hasInput(l, sourceName); }, kWait));
	CHECK(!hasInput(in->connected(), sourceName));

	// 6. A named input that isn't there yet: select() says it's missing, and it connects when it appears.
	std::vector<Bytes> sentFromSources; // what sendUntilArrives sent: late copies of it may still come
	const size_t fromSources = engine.count();
	const std::string laterName = "deluge-engine test later " + tag;
	CHECK((in->select(MidiInputSelection{false, {laterName}}) == std::vector<std::string>{laterName}));
	MIDIEndpointRef later = makeSource(client, laterName, 0);
	CHECK(later != 0);
	CHECK(waitConnected(*in, laterName, kWait));
	CHECK(sendUntilArrives(engine, later, {0x95, 0x44, 0x54}, kWait, &sentFromSources));
	MIDIEndpointDispose(later);

	// 7. A source disposed and made again at once under the same name and unique ID (apps with a stable ID for
	// their virtual source do this) is a new endpoint: it is connected again and its bytes arrive.
	const std::string againName = "deluge-engine test again " + tag;
	const SInt32 againId = static_cast<SInt32>(0x50000000 | (getpid() & 0x0FFFFFFF));
	CHECK(in->select(MidiInputSelection{}).empty());
	MIDIEndpointRef again = makeSource(client, againName, againId);
	CHECK(again != 0);
	CHECK(waitConnected(*in, againName, kWait));
	CHECK(sendUntilArrives(engine, again, {0x96, 0x45, 0x55}, kWait, &sentFromSources));
	for (int round = 0; round < 3; ++round) {
		CHECK(MIDIEndpointDispose(again) == noErr);
		again = makeSource(client, againName, againId); // no gap
		CHECK(again != 0);
		CHECK(sendUntilArrives(engine, again, {0x97, 0x46, static_cast<uint8_t>(0x56 + round)}, kWait,
		                           &sentFromSources));
	}
	MIDIEndpointDispose(again);

	// Everything steps 6 and 7 received, late copies included, is whole copies of what they sent.
	{
		const Bytes got = engine.waitFor(fromSources, 0, std::chrono::milliseconds(0));
		const bool whole = got.size() % 3 == 0 && copiesOf(got, sentFromSources.back(), sentFromSources) >= 0;
		if (!whole) {
			printBytes("steps 6-7 received", got);
		}
		CHECK(whole);
	}

	CHECK(in->bytesDropped() == 0);
	CHECK(pump.midiBytesDropped() == 0);
	std::printf("received %llu bytes\n", static_cast<unsigned long long>(in->bytesReceived()));

	// 8. Closed: the virtual input is gone.
	in.reset();
	CHECK(findDestination(virtualName, std::chrono::milliseconds(0)) == 0);

	MIDIPortDispose(out);
	MIDIClientDispose(client);
	pump.stop();
	if (failures == 0) {
		std::printf("loopback ok\n");
	}
	return failures == 0 ? 0 : 1;
}

// One line of hex bytes (e.g. "90 3C 64") into messages, one per packet, split at status bytes. False on a bad byte.
bool parseHexLine(const std::string& line, std::vector<Bytes>* messages) {
	const char* p = line.c_str();
	for (;;) {
		while (*p == ' ' || *p == '\t' || *p == '\r') {
			++p;
		}
		if (*p == '\0') {
			return true;
		}
		char* end = nullptr;
		const unsigned long v = std::strtoul(p, &end, 16);
		if (end == p || (*end != '\0' && *end != ' ' && *end != '\t' && *end != '\r') || v > 0xFF) {
			return false;
		}
		p = end;
		const auto b = static_cast<uint8_t>(v);
		if ((b & 0x80) != 0 && b != 0xF7) {
			messages->emplace_back();
		}
		if (!messages->empty()) {
			messages->back().push_back(b);
		}
	}
}

// A sender that stays alive: one CoreMIDI client and output port for the whole run, a line of hex bytes from stdin per
// send, "sent N" on stdout after each, and the port disposed only at EOF. CoreMIDI has no delivery receipt, and a
// sender that disposes its port and exits straight after MIDISendEventList can lose the message in the MIDI server
// (E24: CI's `play --midi-in` test got the note-off but not the note-on). So the test keeps this process open until
// the receiver says the bytes arrived, then closes its stdin.
int sendStdinTest(const std::string& name) {
	MIDIClientRef client = 0;
	MIDIPortRef out = 0;
	CFStringRef clientName = cfString("deluge-engine test sender");
	OSStatus st = MIDIClientCreate(clientName, nullptr, nullptr, &client);
	CFRelease(clientName);
	if (st != noErr) {
		std::printf("SKIP: CoreMIDI can't be reached here: MIDIClientCreate %d\n", static_cast<int>(st));
		return 0;
	}
	CFStringRef portName = cfString("out");
	MIDIOutputPortCreate(client, portName, &out);
	CFRelease(portName);
	const MIDIEndpointRef dest = findDestination(name, std::chrono::milliseconds(10000));
	if (dest == 0) {
		std::fprintf(stderr, "no MIDI destination named '%s'\n", name.c_str());
		return 1;
	}
	std::printf("ready\n");
	std::fflush(stdout);
	int status = 0;
	char buf[1024];
	while (std::fgets(buf, sizeof(buf), stdin) != nullptr) {
		std::string line(buf);
		while (!line.empty() && line.back() == '\n') {
			line.pop_back();
		}
		std::vector<Bytes> messages;
		if (!parseHexLine(line, &messages)) {
			std::fprintf(stderr, "not a line of hex bytes: %s\n", line.c_str());
			status = 2;
			break;
		}
		if (messages.empty()) {
			continue;
		}
		EventList events(messages);
		st = MIDISendEventList(out, dest, events.list());
		if (st != noErr) {
			std::fprintf(stderr, "MIDISendEventList: %d\n", static_cast<int>(st));
			status = 1;
			break;
		}
		size_t n = 0;
		for (const Bytes& m : messages) {
			n += m.size();
		}
		std::printf("sent %zu\n", n);
		std::fflush(stdout);
	}
	MIDIPortDispose(out);
	MIDIClientDispose(client);
	return status;
}

} // namespace

int main(int argc, char** argv) {
	if (argc == 2 && std::strcmp(argv[1], "--unit") == 0) {
		return unitTests();
	}
	if (argc == 2 && std::strcmp(argv[1], "--list") == 0) {
		return listTest();
	}
	if (argc == 2 && std::strcmp(argv[1], "--loopback") == 0) {
		return loopbackTest();
	}
	if (argc == 3 && std::strcmp(argv[1], "--send-stdin") == 0) {
		return sendStdinTest(argv[2]);
	}
	std::fprintf(stderr, "usage: test_midi_in --unit | --list | --loopback | --send-stdin NAME\n");
	return 2;
}
