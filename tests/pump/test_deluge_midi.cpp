// The Deluge's MIDI port tests (E61, spec-v2 §7.1): picking the port by name, SysEx to UMP SysEx7 and back, the
// reply inbox, the MIDI input dropping the Deluge's SysEx during a send, and the CoreMIDI link itself through a
// loopback of virtual endpoints this test makes.
//
//   test_deluge_midi --unit        the portable unit tests (no CoreMIDI)
//   test_deluge_midi --loopback    through CoreMIDI (prints SKIP when CoreMIDI can't be reached): a virtual
//                                  destination and source with a name of this run's own play the Deluge. The link is
//                                  opened by that exact name, so it never picks a real Deluge (or DelugEmu's ports).
//
// Never a hardware port: the only endpoints the link opens are the virtual ones this test makes. The test makes
// them through CoreMIDI itself, so it includes CoreMIDI (tests/ isn't under the Apple-code guard, spec §3.5).
#include "pump/deluge_midi.h"
#include "pump/midi_in.h"

#include <CoreMIDI/CoreMIDI.h>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>

using namespace deluge::engine::pump;
using Bytes = std::vector<uint8_t>;
using Strings = std::vector<std::string>;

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

void testCandidates() {
	const Strings own = {"Deluge Engine"};
	CHECK(delugePortCandidates({}, own).empty());
	CHECK(delugePortCandidates({"IAC Driver Bus 1", "Deluge Engine"}, own).empty());
	CHECK((delugePortCandidates({"Deluge Port 3", "IAC", "Deluge Port 1", "Deluge Engine", "Deluge Port 1"}, own)
	       == Strings{"Deluge Port 3", "Deluge Port 1"}));
	// Case matters: CoreMIDI names the device "Deluge".
	CHECK(delugePortCandidates({"deluge port 1"}, own).empty());
	// Another process's virtual input under another name is a candidate; one under ours isn't.
	CHECK((delugePortCandidates({"Deluge Engine", "Deluge Engine test-1"}, {"Deluge Engine"})
	       == Strings{"Deluge Engine test-1"}));
	CHECK((delugePortCandidates({"Deluge Engine", "Deluge Engine test-1"}, {"Deluge Engine test-1"})
	       == Strings{"Deluge Engine"}));
}

void testPick() {
	const Strings own = {"Deluge Engine"};
	std::string err;
	// The first that contains "Deluge" and ends in "Port 1".
	CHECK(pickDelugePort({"IAC", "Deluge Port 2", "Deluge Port 1", "Deluge Port 3"}, "", own, &err) == "Deluge Port 1");
	CHECK(pickDelugePort({"Deluge A Port 1", "Deluge B Port 1"}, "", own, &err) == "Deluge A Port 1");
	CHECK(pickDelugePort({"Deluge Deluge Port 1", "Deluge Port 2"}, "", own, &err) == "Deluge Deluge Port 1");
	// Else the only one that contains "Deluge".
	CHECK(pickDelugePort({"IAC", "My Deluge"}, "", own, &err) == "My Deluge");
	// "Port 1" must end the name: "Port 10" doesn't.
	err.clear();
	CHECK(pickDelugePort({"Deluge Port 10", "Deluge Port 2"}, "", own, &err).empty());
	CHECK(err.find("Deluge Port 10") != std::string::npos);
	// None, or only our own virtual input.
	err.clear();
	CHECK(pickDelugePort({"IAC", "Deluge Engine"}, "", own, &err).empty());
	CHECK(err.find("no Deluge") != std::string::npos);
	err.clear();
	CHECK(pickDelugePort({}, "", own, &err).empty() && !err.empty());
	// Wanted: by its exact name, any destination (it needn't contain "Deluge").
	CHECK(pickDelugePort({"IAC", "Deluge Port 1"}, "IAC", own, &err) == "IAC");
	CHECK(pickDelugePort({"Deluge Port 1", "Deluge Port 2"}, "Deluge Port 2", own, &err) == "Deluge Port 2");
	err.clear();
	CHECK(pickDelugePort({"Deluge Port 1"}, "Deluge Port 2", own, &err).empty());
	CHECK(err.find("'Deluge Port 2'") != std::string::npos);
}

void testSysexToUmp() {
	// Complete in one: 4 data bytes.
	const Bytes small = {0xF0, 0x00, 0x21, 0x7B, 0x01, 0xF7};
	CHECK((sysexToUmp(small.data(), small.size()) == std::vector<uint32_t>{0x30040021, 0x7B010000}));
	// Exactly 6 data bytes: still one message.
	const Bytes six = {0xF0, 1, 2, 3, 4, 5, 6, 0xF7};
	CHECK((sysexToUmp(six.data(), six.size()) == std::vector<uint32_t>{0x30060102, 0x03040506}));
	// 13 data bytes: start 6, continue 6, end 1.
	Bytes thirteen = {0xF0};
	for (uint8_t i = 1; i <= 13; ++i) {
		thirteen.push_back(i);
	}
	thirteen.push_back(0xF7);
	CHECK((sysexToUmp(thirteen.data(), thirteen.size())
	       == std::vector<uint32_t>{0x30160102, 0x03040506, 0x30260708, 0x090A0B0C, 0x30310D00, 0x00000000}));
	// 12 data bytes: start 6, end 6.
	const Bytes twelve(thirteen.begin(), thirteen.begin() + 13);
	Bytes t12 = twelve;
	t12.push_back(0xF7);
	CHECK((sysexToUmp(t12.data(), t12.size())
	       == std::vector<uint32_t>{0x30160102, 0x03040506, 0x30360708, 0x090A0B0C}));
	// F0 F7: an empty complete message.
	const Bytes empty = {0xF0, 0xF7};
	CHECK((sysexToUmp(empty.data(), empty.size()) == std::vector<uint32_t>{0x30000000, 0x00000000}));
	// Not SysEx, no F7, a data byte with the top bit set: nothing.
	const Bytes note = {0x90, 0x3C, 0x64};
	CHECK(sysexToUmp(note.data(), note.size()).empty());
	const Bytes open = {0xF0, 0x01, 0x02};
	CHECK(sysexToUmp(open.data(), open.size()).empty());
	const Bytes high = {0xF0, 0x01, 0x80, 0xF7};
	CHECK(sysexToUmp(high.data(), high.size()).empty());
	CHECK(sysexToUmp(nullptr, 0).empty());
}

std::vector<Bytes> assemble(SysexAssembler& a, const std::vector<uint32_t>& words) {
	std::vector<Bytes> out;
	a.feed(words.data(), words.size(), [&](Bytes&& m) { out.push_back(std::move(m)); });
	return out;
}

void testRoundTrip() {
	// Every length from 0 to 40 data bytes, every value 0-127: to UMP and back gives the same bytes.
	SysexAssembler a;
	for (size_t n = 0; n <= 40; ++n) {
		Bytes msg = {0xF0};
		for (size_t i = 0; i < n; ++i) {
			msg.push_back(static_cast<uint8_t>((i * 37 + n) & 0x7F));
		}
		msg.push_back(0xF7);
		const std::vector<uint32_t> words = sysexToUmp(msg.data(), msg.size());
		CHECK(words.size() == 2 * std::max<size_t>(1, (n + 5) / 6));
		const std::vector<Bytes> got = assemble(a, words);
		CHECK(got.size() == 1 && got[0] == msg);
	}
}

void testAssembler() {
	SysexAssembler a(16);
	// Pieces across feeds, with other UMP messages between them (a note, a clock): only the SysEx comes out.
	CHECK(assemble(a, {0x30160102, 0x03040506, 0x20903C64, 0x10F80000}).empty());
	const std::vector<Bytes> got = assemble(a, {0x30320708, 0x00000000});
	CHECK(got.size() == 1);
	CHECK((got[0] == Bytes{0xF0, 1, 2, 3, 4, 5, 6, 7, 8, 0xF7}));
	// A continue or end with no start: dropped.
	CHECK(assemble(a, {0x30220102, 0x00000000, 0x30310300, 0x00000000}).empty());
	// A start cut short by a new start: only the second comes out.
	const std::vector<Bytes> second = assemble(a, {0x30160102, 0x03040506, 0x30020A0B, 0x00000000});
	CHECK(second.size() == 1 && (second[0] == Bytes{0xF0, 0x0A, 0x0B, 0xF7}));
	// Longer than maxBytes (16 with F0 and F7): dropped whole; the next one is fine.
	CHECK(assemble(a, {0x30160102, 0x03040506, 0x30260102, 0x03040506, 0x30360102, 0x03040506}).empty());
	CHECK(assemble(a, {0x30010100, 0x00000000}).size() == 1);
	// A message cut short at the end of the words: waits for the rest.
	CHECK(assemble(a, {0x30010100}).empty());
}

void testInbox() {
	SysexInbox box(2);
	Bytes out;
	CHECK(!box.pop(out, std::chrono::milliseconds(1)));
	const Bytes m1 = {0xF0, 0x01, 0xF7};
	const Bytes m2 = {0xF0, 0x02, 0xF7};
	const Bytes m3 = {0xF0, 0x03, 0xF7};
	for (const Bytes* m : {&m1, &m2, &m3}) {
		const std::vector<uint32_t> w = sysexToUmp(m->data(), m->size());
		box.feed(w.data(), w.size());
	}
	// At most 2 kept: the oldest went.
	CHECK(box.pop(out, std::chrono::milliseconds(1)) && out == m2);
	CHECK(box.pop(out, std::chrono::milliseconds(1)) && out == m3);
	// A message from another thread wakes a waiting pop.
	std::thread later([&] {
		std::this_thread::sleep_for(std::chrono::milliseconds(20));
		const std::vector<uint32_t> w = sysexToUmp(m1.data(), m1.size());
		box.feed(w.data(), w.size());
	});
	CHECK(box.pop(out, std::chrono::seconds(5)) && out == m1);
	later.join();
	// close() ends a wait at once.
	std::thread closer([&] {
		std::this_thread::sleep_for(std::chrono::milliseconds(20));
		box.close();
	});
	const auto t0 = std::chrono::steady_clock::now();
	CHECK(!box.pop(out, std::chrono::seconds(5)));
	CHECK(std::chrono::steady_clock::now() - t0 < std::chrono::seconds(4));
	closer.join();
}

class RecordingSink : public MidiSink {
public:
	bool push(const uint8_t* bytes, size_t len) override {
		messages.emplace_back(bytes, bytes + len);
		return true;
	}
	std::vector<Bytes> messages;
};

// The MIDI input during a send: the Deluge's SysEx goes to the link, its notes still to the firmware.
void testReceiverDropsSysex() {
	RecordingSink sink;
	MidiReceiver r(sink);
	const uint32_t words[] = {0x20903C64, 0x3003007D, 0x01000000, 0x10F80000};
	r.receive(words, 4, /*dropSysex=*/true);
	CHECK(sink.messages.size() == 2);
	CHECK((sink.messages[0] == Bytes{0x90, 0x3C, 0x64}));
	CHECK((sink.messages[1] == Bytes{0xF8}));
	CHECK(r.bytesDropped() == 0); // passed to the link, not dropped for want of room
	r.receive(words, 4);
	CHECK(sink.messages.size() == 5);
	CHECK((sink.messages[3] == Bytes{0xF0, 0x00, 0x7D, 0x01, 0xF7}));
}

int unitTests() {
	testCandidates();
	testPick();
	testSysexToUmp();
	testRoundTrip();
	testAssembler();
	testInbox();
	testReceiverDropsSysex();
	if (failures == 0) {
		std::printf("all passed\n");
	}
	return failures == 0 ? 0 : 1;
}

// ---- CoreMIDI loopback

CFStringRef cf(const std::string& s) {
	return CFStringCreateWithCString(nullptr, s.c_str(), kCFStringEncodingUTF8);
}

bool waitFor(const std::function<bool()>& done, std::chrono::milliseconds limit) {
	const auto end = std::chrono::steady_clock::now() + limit;
	while (std::chrono::steady_clock::now() < end) {
		if (done()) {
			return true;
		}
		std::this_thread::sleep_for(std::chrono::milliseconds(10));
	}
	return done();
}

// A fake Deluge of virtual endpoints: a destination that collects the SysEx sent to it, and a source with the same
// name that answers each request with its bytes reversed between the header and F7 (an echo the link can't fake).
int loopbackTest() {
	std::string err;
	(void)listMidiDestinations(&err); // starts the hub: the first MIDIClientCreate in the process (E9)
	if (!err.empty()) {
		std::printf("SKIP: CoreMIDI can't be reached here: %s\n", err.c_str());
		return 0;
	}
	const std::string name = "E61 loopback " + std::to_string(getpid()) + " Port 1";
	MIDIClientRef client = 0;
	CFStringRef clientName = cf("test_deluge_midi");
	OSStatus st = MIDIClientCreate(clientName, nullptr, nullptr, &client);
	CFRelease(clientName);
	if (st != noErr) {
		std::printf("SKIP: CoreMIDI can't be reached here: MIDIClientCreate %d\n", static_cast<int>(st));
		return 0;
	}
	MIDIEndpointRef src = 0;
	CFStringRef n = cf(name);
	CHECK(MIDISourceCreateWithProtocol(client, n, kMIDIProtocol_1_0, &src) == noErr);

	std::mutex mutex;
	std::vector<Bytes> received;
	auto assembler = std::make_shared<SysexAssembler>();
	std::mutex* lockp = &mutex; // a block captures by copy: through pointers
	std::vector<Bytes>* receivedp = &received;
	MIDIEndpointRef dest = 0;
	st = MIDIDestinationCreateWithProtocol(client, n, kMIDIProtocol_1_0, &dest, ^(const MIDIEventList* list, void*) {
	  const MIDIEventPacket* p = &list->packet[0];
	  for (UInt32 i = 0; i < list->numPackets; ++i) {
		  assembler->feed(p->words, p->wordCount, [=](Bytes&& m) {
			  std::lock_guard<std::mutex> lock(*lockp);
			  receivedp->push_back(std::move(m));
		  });
		  p = MIDIEventPacketNext(p);
	  }
	});
	CFRelease(n);
	CHECK(st == noErr);

	// The new endpoints show in the list (CoreMIDI may take a moment).
	CHECK(waitFor(
	    [&] {
		    const Strings d = listMidiDestinations();
		    return std::find(d.begin(), d.end(), name) != d.end();
	    },
	    std::chrono::seconds(5)));

	// A wrong name: no link, and the error names it.
	std::string port;
	err.clear();
	CHECK(openDelugeMidiLink(name + " nope", {}, &port, &err) == nullptr);
	CHECK(err.find("nope") != std::string::npos);

	err.clear();
	std::unique_ptr<deluge::engine::send::SysexLink> link = openDelugeMidiLink(name, {}, &port, &err);
	CHECK(link != nullptr);
	if (!link) {
		std::printf("open failed: %s\n", err.c_str());
	}
	CHECK(port == name);
	if (link) {
		// Out: a request of 700 data bytes (many SysEx7 pieces) arrives whole.
		Bytes request = {0xF0, 0x00, 0x21, 0x7B, 0x01, 0x04, 0x01};
		for (int i = 0; i < 700; ++i) {
			request.push_back(static_cast<uint8_t>(i & 0x7F));
		}
		request.push_back(0xF7);
		std::string sendErr;
		CHECK(link->send(request.data(), request.size(), &sendErr));
		CHECK(waitFor(
		    [&] {
			    std::lock_guard<std::mutex> lock(mutex);
			    return !received.empty();
		    },
		    std::chrono::seconds(5)));
		{
			std::lock_guard<std::mutex> lock(mutex);
			CHECK(received.size() == 1 && received[0] == request);
		}
		// Not a SysEx message: refused, with why.
		const Bytes note = {0x90, 0x3C, 0x64};
		sendErr.clear();
		CHECK(!link->send(note.data(), note.size(), &sendErr) && !sendErr.empty());

		// In: the source's reply, with a note and a clock in the middle, comes out as the one SysEx message.
		Bytes reply = {0xF0, 0x00, 0x21, 0x7B, 0x01, 0x05, 0x01};
		for (int i = 0; i < 300; ++i) {
			reply.push_back(static_cast<uint8_t>((i * 3) & 0x7F));
		}
		reply.push_back(0xF7);
		std::vector<uint32_t> words = sysexToUmp(reply.data(), reply.size());
		words.insert(words.begin() + 4, {0x20903C64, 0x10F80000});
		alignas(8) Byte storage[8192];
		auto* list = reinterpret_cast<MIDIEventList*>(storage);
		// The source is connected on CoreMIDI's side a moment after open: send until the reply arrives.
		Bytes got;
		const auto end = std::chrono::steady_clock::now() + std::chrono::seconds(5);
		bool arrived = false;
		while (!arrived && std::chrono::steady_clock::now() < end) {
			MIDIEventPacket* p = MIDIEventListInit(list, kMIDIProtocol_1_0);
			for (size_t i = 0; i < words.size() && p != nullptr;) {
				const size_t size = (words[i] >> 28) == 3 ? 2 : 1;
				p = MIDIEventListAdd(list, sizeof(storage), p, 0, size, &words[i]);
				i += size;
			}
			CHECK(p != nullptr);
			CHECK(MIDIReceivedEventList(src, list) == noErr);
			arrived = link->receive(got, std::chrono::milliseconds(200));
		}
		CHECK(arrived && got == reply);
		// Nothing more: a timeout says so with no error.
		std::string recvErr;
		CHECK(!link->receive(got, std::chrono::milliseconds(50), &recvErr) && recvErr.empty());
		link.reset();
	}

	MIDIEndpointDispose(src);
	MIDIEndpointDispose(dest);
	MIDIClientDispose(client);
	if (failures == 0) {
		std::printf("loopback passed\n");
	}
	return failures == 0 ? 0 : 1;
}

} // namespace

int main(int argc, char** argv) {
	if (argc == 2 && std::strcmp(argv[1], "--unit") == 0) {
		return unitTests();
	}
	if (argc == 2 && std::strcmp(argv[1], "--loopback") == 0) {
		return loopbackTest();
	}
	std::fprintf(stderr, "usage: test_deluge_midi --unit | --loopback\n");
	return 2;
}
