// The CoreMIDI backend's Deluge link (E61, spec-v2 §7.1, v1 §3.5): an output port that sends smSysex requests to the
// Deluge's destination, and an input port of its own on the Deluge's source for the replies, whatever the MIDI input
// has selected. With coreaudio_output.cpp and the other coremidi_*.cpp files, the only Apple code in the Engine.
//
// Both ports are on the hub's client (coremidi_hub.cpp: one client per process) and opened for MIDI 1.0, so SysEx goes
// out and comes in as UMP SysEx7 pieces of up to 6 bytes (deluge_midi.cpp converts). The input port's receive block
// runs on CoreMIDI's receive thread and only feeds the inbox, which the block holds alive (a late callback after the
// port is disposed finds it closed, E9). While the link is open the MIDI input drops SysEx from the same source, so the
// replies don't also reach the firmware.
#include "pump/coremidi_hub.h"
#include "pump/deluge_midi.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CoreMIDI/CoreMIDI.h>

#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace deluge::engine::pump {

namespace {

constexpr size_t kEventListWords = 1024; // 4 KiB per MIDISendEventList: about 1.5 KiB of SysEx

CFStringRef cfString(const std::string& s) {
	return CFStringCreateWithCString(nullptr, s.c_str(), kCFStringEncodingUTF8);
}

struct Endpoint {
	std::string name;
	MIDIEndpointRef ref = 0;
};

bool online(MIDIEndpointRef ref) {
	SInt32 offline = 0;
	return !(MIDIObjectGetIntegerProperty(ref, kMIDIPropertyOffline, &offline) == noErr && offline != 0);
}

std::vector<Endpoint> destinations() {
	std::vector<Endpoint> out;
	for (ItemCount i = 0, n = MIDIGetNumberOfDestinations(); i < n; ++i) {
		const MIDIEndpointRef ref = MIDIGetDestination(i);
		if (ref != 0 && online(ref)) {
			out.push_back({coremidi::endpointName(ref), ref});
		}
	}
	return out;
}

// The source on the destination's device: its entity's source with the same name, else its entity's first source,
// else (a virtual destination has no entity) the online source with the same name.
MIDIEndpointRef matchingSource(MIDIEndpointRef destination, const std::string& name) {
	MIDIEntityRef entity = 0;
	if (MIDIEndpointGetEntity(destination, &entity) == noErr && entity != 0) {
		const ItemCount n = MIDIEntityGetNumberOfSources(entity);
		for (ItemCount i = 0; i < n; ++i) {
			const MIDIEndpointRef src = MIDIEntityGetSource(entity, i);
			if (src != 0 && coremidi::endpointName(src) == name) {
				return src;
			}
		}
		if (n > 0 && MIDIEntityGetSource(entity, 0) != 0) {
			return MIDIEntityGetSource(entity, 0);
		}
	}
	for (ItemCount i = 0, n = MIDIGetNumberOfSources(); i < n; ++i) {
		const MIDIEndpointRef src = MIDIGetSource(i);
		if (src != 0 && online(src) && coremidi::endpointName(src) == name) {
			return src;
		}
	}
	return 0;
}

class CoreMidiDelugeLink final : public send::SysexLink {
public:
	~CoreMidiDelugeLink() override {
		// The link's port goes first, then the divert: no SysEx from the Deluge reaches both the link and the firmware.
		if (in_ != 0) {
			MIDIPortDispose(in_);
		}
		coremidi::Ref diverted = source_;
		coremidi::divertedSysexSource().compare_exchange_strong(diverted, 0);
		if (out_ != 0) {
			MIDIPortDispose(out_);
		}
		inbox_->close();
	}

	bool open(MIDIClientRef client, MIDIEndpointRef destination, MIDIEndpointRef source, std::string* err) {
		destination_ = destination;
		source_ = source;
		CFStringRef outName = cfString("deluge out");
		OSStatus st = MIDIOutputPortCreate(client, outName, &out_);
		CFRelease(outName);
		if (st != noErr) {
			out_ = 0;
			*err = coremidi::osError("MIDIOutputPortCreate", st);
			return false;
		}
		std::shared_ptr<SysexInbox> inbox = inbox_; // the block keeps it alive as long as CoreMIDI holds it
		CFStringRef inName = cfString("deluge in");
		st = MIDIInputPortCreateWithProtocol(client, inName, kMIDIProtocol_1_0, &in_,
		                                     ^(const MIDIEventList* list, void*) {
		                                       const MIDIEventPacket* p = &list->packet[0];
		                                       for (UInt32 i = 0; i < list->numPackets; ++i) {
			                                       inbox->feed(p->words, p->wordCount);
			                                       p = MIDIEventPacketNext(p);
		                                       }
		                                     });
		CFRelease(inName);
		if (st != noErr) {
			in_ = 0;
			*err = coremidi::osError("MIDIInputPortCreateWithProtocol", st);
			return false;
		}
		// Divert before connecting, so no reply reaches the firmware.
		coremidi::divertedSysexSource().store(source_);
		st = MIDIPortConnectSource(in_, source_, nullptr);
		if (st != noErr) {
			*err = coremidi::osError("connecting the Deluge's MIDI source (MIDIPortConnectSource)", st);
			return false;
		}
		return true;
	}

	bool send(const uint8_t* data, size_t len, std::string* errorOut) override {
		const std::vector<uint32_t> words = sysexToUmp(data, len);
		if (words.empty()) {
			if (errorOut != nullptr) {
				*errorOut = "not a SysEx message (F0, 7-bit bytes, F7)";
			}
			return false;
		}
		std::vector<uint32_t> storage(kEventListWords);
		auto* list = reinterpret_cast<MIDIEventList*>(storage.data());
		const ByteCount listBytes = storage.size() * sizeof(uint32_t);
		MIDIEventPacket* p = MIDIEventListInit(list, kMIDIProtocol_1_0);
		const auto flush = [&]() -> bool {
			const OSStatus st = MIDISendEventList(out_, destination_, list);
			if (st != noErr) {
				if (errorOut != nullptr) {
					*errorOut = coremidi::osError("MIDISendEventList", st);
				}
				return false;
			}
			p = MIDIEventListInit(list, kMIDIProtocol_1_0);
			return true;
		};
		for (size_t i = 0; i < words.size(); i += 2) {
			MIDIEventPacket* next = MIDIEventListAdd(list, listBytes, p, 0, 2, &words[i]);
			if (next == nullptr) {
				if (!flush()) {
					return false;
				}
				next = MIDIEventListAdd(list, listBytes, p, 0, 2, &words[i]);
			}
			p = next;
		}
		return flush();
	}

	bool receive(std::vector<uint8_t>& out, std::chrono::milliseconds timeout, std::string* errorOut) override {
		(void)errorOut; // a timeout leaves it empty; CoreMIDI reports no receive errors
		return inbox_->pop(out, timeout);
	}

private:
	std::shared_ptr<SysexInbox> inbox_ = std::make_shared<SysexInbox>();
	MIDIEndpointRef destination_ = 0;
	MIDIEndpointRef source_ = 0;
	MIDIPortRef out_ = 0;
	MIDIPortRef in_ = 0;
};

struct Watch {
	int id = 0;
	~Watch() { coremidi::removeListener(id); }
};

} // namespace

std::vector<std::string> listMidiDestinations(std::string* err) {
	std::string why;
	if (coremidi::client(&why) == 0) {
		if (err != nullptr) {
			*err = why;
		}
		return {};
	}
	std::vector<std::string> names;
	for (const Endpoint& d : destinations()) {
		names.push_back(d.name);
	}
	return names;
}

std::shared_ptr<void> watchMidiDestinations(std::function<void()> onChange) {
	if (coremidi::client(nullptr) == 0) {
		return nullptr;
	}
	auto watch = std::make_shared<Watch>();
	watch->id = coremidi::addListener([fn = std::move(onChange)](coremidi::Ref) { fn(); });
	return watch;
}

std::unique_ptr<send::SysexLink> openDelugeMidiLink(const std::string& wanted, const std::vector<std::string>& own,
                                                    std::string* portOut, std::string* err) {
	const MIDIClientRef client = coremidi::client(err);
	if (client == 0) {
		return nullptr;
	}
	const std::vector<Endpoint> found = destinations();
	std::vector<std::string> names;
	for (const Endpoint& d : found) {
		names.push_back(d.name);
	}
	const std::string port = pickDelugePort(names, wanted, own, err);
	if (port.empty()) {
		return nullptr;
	}
	MIDIEndpointRef destination = 0;
	for (const Endpoint& d : found) {
		if (d.name == port) {
			destination = d.ref;
			break;
		}
	}
	const MIDIEndpointRef source = matchingSource(destination, port);
	if (source == 0) {
		*err = "no MIDI source for '" + port + "' to hear the Deluge's replies from";
		return nullptr;
	}
	auto link = std::make_unique<CoreMidiDelugeLink>();
	if (!link->open(client, destination, source, err)) {
		return nullptr;
	}
	if (portOut != nullptr) {
		*portOut = port;
	}
	return link;
}

} // namespace deluge::engine::pump
