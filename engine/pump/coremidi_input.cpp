// The CoreMIDI backend (E9, spec §3.5, §3.8): with coreaudio_output.cpp, the only Apple code in the Engine.
//
// One CoreMIDI client per process (the hub), made on a thread of its own that runs a CFRunLoop: CoreMIDI delivers a
// client's notifications on the run loop that was current when the process first called MIDIClientCreate, so a
// process whose main thread never runs one (the CLI, serve) would otherwise never hear of an input coming or going.
// Each MidiInput makes an input port (MIDI 1.0 protocol: CoreMIDI hands it UMP words it converts from any source) and
// the virtual destination on that client. Their receive blocks run on CoreMIDI's receive thread and only call
// MidiReceiver::receive (atomics, the sink's lock-free push).
#include "pump/midi_in.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CoreMIDI/CoreMIDI.h>

#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <map>
#include <mutex>
#include <set>
#include <thread>

namespace deluge::engine::pump {

namespace {

constexpr auto kHubStartTimeout = std::chrono::seconds(5);

std::string osError(const char* what, OSStatus st) {
	return std::string(what) + " failed (OSStatus " + std::to_string(static_cast<int>(st)) + ")";
}

CFStringRef cfString(const std::string& s) {
	return CFStringCreateWithCString(nullptr, s.c_str(), kCFStringEncodingUTF8);
}

std::string stringProperty(MIDIObjectRef obj, CFStringRef property) {
	CFStringRef value = nullptr;
	if (MIDIObjectGetStringProperty(obj, property, &value) != noErr || value == nullptr) {
		return {};
	}
	std::string out;
	const CFIndex len = CFStringGetLength(value);
	const CFIndex max = CFStringGetMaximumSizeForEncoding(len, kCFStringEncodingUTF8) + 1;
	out.resize(static_cast<size_t>(max));
	if (CFStringGetCString(value, out.data(), max, kCFStringEncodingUTF8)) {
		out.resize(std::char_traits<char>::length(out.c_str()));
	}
	else {
		out.clear();
	}
	CFRelease(value);
	return out;
}

struct FoundSource {
	MidiInputDevice info;
	MIDIEndpointRef ref = 0;
};

// The online sources, as listMidiInputs reports them.
std::vector<FoundSource> sources() {
	std::vector<FoundSource> out;
	for (ItemCount i = 0, n = MIDIGetNumberOfSources(); i < n; ++i) {
		const MIDIEndpointRef ref = MIDIGetSource(i);
		if (ref == 0) {
			continue;
		}
		SInt32 offline = 0;
		if (MIDIObjectGetIntegerProperty(ref, kMIDIPropertyOffline, &offline) == noErr && offline != 0) {
			continue;
		}
		FoundSource s;
		s.ref = ref;
		s.info.name = stringProperty(ref, kMIDIPropertyDisplayName);
		if (s.info.name.empty()) {
			s.info.name = stringProperty(ref, kMIDIPropertyName);
		}
		SInt32 id = 0;
		MIDIObjectGetIntegerProperty(ref, kMIDIPropertyUniqueID, &id);
		s.info.uniqueId = id;
		out.push_back(std::move(s));
	}
	return out;
}

std::vector<MidiInputDevice> infos(const std::vector<FoundSource>& found) {
	std::vector<MidiInputDevice> out;
	out.reserve(found.size());
	for (const FoundSource& s : found) {
		out.push_back(s.info);
	}
	return out;
}

// The process's CoreMIDI client and the run-loop thread its notifications arrive on. Made on first use, never
// destroyed (its thread runs until the process exits).
class Hub {
public:
	static Hub& get() {
		static Hub* hub = new Hub(); // leaked on purpose: no teardown order to get wrong at exit
		return *hub;
	}

	// The client, or 0 with `err` when CoreMIDI couldn't be reached.
	MIDIClientRef client(std::string* err) {
		std::lock_guard<std::mutex> lock(startMutex_); // the thread may still finish after a start that timed out
		if (client_ == 0 && err != nullptr) {
			*err = error_;
		}
		return client_;
	}

	// `fn` runs on the hub's thread after every change notification, with listenersMutex_ held; `removed` is the
	// source a removal notification names (0 otherwise). Remove before `fn`'s captures go: when removeListener
	// returns, `fn` isn't running and won't run again. Never call these from inside `fn`.
	using Listener = std::function<void(MIDIEndpointRef removed)>;
	int addListener(Listener fn) {
		std::lock_guard<std::mutex> lock(listenersMutex_);
		listeners_[++nextId_] = std::move(fn);
		return nextId_;
	}
	void removeListener(int id) {
		std::lock_guard<std::mutex> lock(listenersMutex_);
		listeners_.erase(id);
	}
	// Runs `fn` once on the hub's thread, soon (CFRunLoopPerformBlock).
	void post(std::function<void()> fn) {
		CFRunLoopRef rl = nullptr;
		{
			std::lock_guard<std::mutex> lock(startMutex_);
			rl = runLoop_;
		}
		if (rl == nullptr) {
			return;
		}
		CFRunLoopPerformBlock(rl, kCFRunLoopDefaultMode, ^{
		  fn();
		});
		CFRunLoopWakeUp(rl);
	}

private:
	Hub() {
		std::unique_lock<std::mutex> lock(startMutex_);
		std::thread([this] { run(); }).detach();
		if (!started_.wait_for(lock, kHubStartTimeout, [this] { return startDone_; })) {
			error_ = "CoreMIDI didn't answer within 5 s (MIDIClientCreate)";
		}
	}

	void run() {
		CFRunLoopRef rl = CFRunLoopGetCurrent();
		// A run loop with no source returns at once: keep a timer in it that never fires.
		CFRunLoopTimerRef keepAlive = CFRunLoopTimerCreateWithHandler(nullptr, 1e300, 1e300, 0, 0, ^(CFRunLoopTimerRef) {
		                                                              });
		CFRunLoopAddTimer(rl, keepAlive, kCFRunLoopDefaultMode);
		MIDIClientRef client = 0;
		CFStringRef name = cfString("deluge-engine");
		const OSStatus st = MIDIClientCreateWithBlock(name, &client, ^(const MIDINotification* n) {
		  switch (n->messageID) {
		  case kMIDIMsgObjectRemoved: {
			  const auto* r = reinterpret_cast<const MIDIObjectAddRemoveNotification*>(n);
			  notify(r->childType == kMIDIObjectType_Source ? static_cast<MIDIEndpointRef>(r->child) : 0);
			  break;
		  }
		  case kMIDIMsgSetupChanged:
		  case kMIDIMsgObjectAdded:
		  case kMIDIMsgPropertyChanged:
			  notify(0);
			  break;
		  default:
			  break;
		  }
		});
		CFRelease(name);
		{
			std::lock_guard<std::mutex> lock(startMutex_);
			if (st == noErr) {
				client_ = client;
				runLoop_ = rl;
			}
			else if (error_.empty()) {
				error_ = osError("MIDIClientCreate", st);
			}
			startDone_ = true;
		}
		started_.notify_all();
		if (st != noErr) {
			return;
		}
		CFRunLoopRun();
	}

	void notify(MIDIEndpointRef removed) {
		std::lock_guard<std::mutex> lock(listenersMutex_);
		for (auto& [id, fn] : listeners_) {
			fn(removed);
		}
	}

	std::mutex startMutex_;
	std::condition_variable started_;
	bool startDone_ = false;
	std::string error_;
	MIDIClientRef client_ = 0;
	CFRunLoopRef runLoop_ = nullptr;

	std::mutex listenersMutex_;
	std::map<int, Listener> listeners_;
	int nextId_ = 0;
};

// A stable unique ID for the virtual input, from its name, so other apps remember their connection to it across
// launches. Two processes with the same name collide; the second keeps the random ID CoreMIDI gave it.
SInt32 stableId(const std::string& name) {
	uint32_t h = 2166136261u; // FNV-1a
	for (unsigned char c : name) {
		h = (h ^ c) * 16777619u;
	}
	return static_cast<SInt32>((h & 0x7FFFFFFFu) | 0x40000000u); // positive and non-zero
}

class CoreMidiInput : public MidiInput {
public:
	CoreMidiInput(MidiSink& sink, MidiInputOptions options)
	    : options_(std::move(options)), receiver_(std::make_shared<MidiReceiver>(sink)) {}

	bool open(std::string* err) {
		Hub& hub = Hub::get();
		const MIDIClientRef client = hub.client(err);
		if (client == 0) {
			return false;
		}
		std::shared_ptr<MidiReceiver> receiver = receiver_; // the blocks keep it alive as long as CoreMIDI holds them
		MIDIReceiveBlock onEvents = ^(const MIDIEventList* list, void*) {
		  const MIDIEventPacket* p = &list->packet[0];
		  for (UInt32 i = 0; i < list->numPackets; ++i) {
			  receiver->receive(p->words, p->wordCount);
			  p = MIDIEventPacketNext(p);
		  }
		};
		CFStringRef portName = cfString("input");
		OSStatus st = MIDIInputPortCreateWithProtocol(client, portName, kMIDIProtocol_1_0, &port_, onEvents);
		CFRelease(portName);
		if (st != noErr) {
			port_ = 0;
			*err = osError("MIDIInputPortCreateWithProtocol", st);
			return false;
		}
		if (!options_.virtualName.empty()) {
			CFStringRef virtualName = cfString(options_.virtualName);
			st = MIDIDestinationCreateWithProtocol(client, virtualName, kMIDIProtocol_1_0, &virtual_, onEvents);
			CFRelease(virtualName);
			if (st != noErr) {
				virtual_ = 0;
				*err = osError("making the virtual MIDI input (MIDIDestinationCreateWithProtocol)", st);
				return false;
			}
			MIDIObjectSetIntegerProperty(virtual_, kMIDIPropertyUniqueID, stableId(options_.virtualName));
		}
		{
			std::lock_guard<std::mutex> lock(mutex_);
			tracker_.update(infos(sources()));
		}
		listener_ = hub.addListener([this](MIDIEndpointRef removed) { inputsChanged(removed); });
		// A change between the list above and the listener would never be reported: look again on the hub's thread.
		hub.post([this, alive = alive_] {
			std::lock_guard<std::mutex> lock(alive->mutex);
			if (!alive->closed) {
				inputsChanged(0);
			}
		});
		return true;
	}

	~CoreMidiInput() override {
		if (listener_ != 0) {
			Hub::get().removeListener(listener_);
		}
		{
			std::lock_guard<std::mutex> lock(alive_->mutex);
			alive_->closed = true;
		}
		if (virtual_ != 0) {
			MIDIEndpointDispose(virtual_);
		}
		if (port_ != 0) {
			MIDIPortDispose(port_); // disconnects every source
		}
		receiver_->close();
	}

	std::vector<std::string> select(const MidiInputSelection& sel) override {
		std::lock_guard<std::mutex> lock(mutex_);
		selection_ = sel;
		return applyLocked(sources());
	}

	std::vector<MidiInputDevice> connected() const override {
		std::lock_guard<std::mutex> lock(mutex_);
		return connectedList_;
	}

	std::string virtualName() const override { return options_.virtualName; }
	uint64_t bytesReceived() const override { return receiver_->bytesReceived(); }
	uint64_t bytesDropped() const override { return receiver_->bytesDropped(); }

private:
	// The hub's thread: an input came, went or was renamed (`removed`: the source a removal names, or 0).
	// The connections are brought up to date on every notification, even when the list looks the same: a source
	// disposed and made again at once under the same name and unique ID is a new endpoint that needs connecting,
	// and the list (names and IDs) doesn't show it. Only onInputsChanged waits for a real change in the list.
	void inputsChanged(MIDIEndpointRef removed) {
		std::vector<MidiInputDevice> list;
		bool changed = false;
		{
			std::lock_guard<std::mutex> lock(mutex_);
			if (removed != 0) {
				// Gone: forget it, so a new endpoint CoreMIDI might give the same ref is connected afresh.
				connections_.erase(removed);
			}
			const std::vector<FoundSource> found = sources();
			list = infos(found);
			changed = tracker_.update(list);
			if (selected_) {
				applyLocked(found);
			}
		}
		if (changed && options_.onInputsChanged) {
			options_.onInputsChanged(list);
		}
	}

	std::vector<std::string> applyLocked(const std::vector<FoundSource>& found) {
		selected_ = true;
		const SelectionMatch m = matchSelection(selection_, infos(found));
		std::set<MIDIEndpointRef> next;
		std::vector<MidiInputDevice> nextList;
		for (const FoundSource& s : found) {
			const bool take = std::find(m.take.begin(), m.take.end(), s.info) != m.take.end();
			if (!take) {
				continue;
			}
			// Keyed by endpoint, not unique ID: an ID can be missing (0) or shared, and a source made again under
			// the same ID is a new endpoint.
			if (connections_.erase(s.ref) != 0 || MIDIPortConnectSource(port_, s.ref, nullptr) == noErr) {
				next.insert(s.ref);
				nextList.push_back(s.info);
			}
		}
		// What is left was connected and isn't wanted now (or has gone: CoreMIDI then refuses, harmlessly).
		for (MIDIEndpointRef ref : connections_) {
			MIDIPortDisconnectSource(port_, ref);
		}
		connections_ = std::move(next);
		connectedList_ = std::move(nextList);
		return m.missing;
	}

	MidiInputOptions options_;
	std::shared_ptr<MidiReceiver> receiver_;
	MIDIPortRef port_ = 0;
	MIDIEndpointRef virtual_ = 0;
	int listener_ = 0;
	// For the catch-up block open() posts, which may run after the destructor: it looks here before touching `this`.
	struct Alive {
		std::mutex mutex;
		bool closed = false;
	};
	std::shared_ptr<Alive> alive_ = std::make_shared<Alive>();

	mutable std::mutex mutex_; // all below: select() from the control thread, inputsChanged() from the hub's
	MidiInputSelection selection_;
	bool selected_ = false; // nothing is connected before the first select()
	MidiInputListTracker tracker_;
	std::set<MIDIEndpointRef> connections_; // the sources connected to port_
	std::vector<MidiInputDevice> connectedList_;
};

} // namespace

std::vector<MidiInputDevice> listMidiInputs(std::string* err) {
	std::string why;
	if (Hub::get().client(&why) == 0) {
		if (err != nullptr) {
			*err = why;
		}
		return {};
	}
	return infos(sources());
}

std::unique_ptr<MidiInput> openMidiInput(MidiSink& sink, const MidiInputOptions& options, std::string* err) {
	auto in = std::make_unique<CoreMidiInput>(sink, options);
	if (!in->open(err)) {
		return nullptr;
	}
	return in;
}

} // namespace deluge::engine::pump
