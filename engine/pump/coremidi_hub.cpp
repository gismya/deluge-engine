// The process's one CoreMIDI client and the run-loop thread its notifications arrive on (E9; shared with the Deluge
// link since E61). With coreaudio_output.cpp and the other coremidi_*.cpp files, the only Apple code in the Engine.
#include "pump/coremidi_hub.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CoreMIDI/CoreMIDI.h>

#include <chrono>
#include <condition_variable>
#include <map>
#include <mutex>
#include <thread>
#include <type_traits>

namespace deluge::engine::pump::coremidi {

static_assert(std::is_same_v<MIDIObjectRef, Ref> && std::is_same_v<MIDIEndpointRef, Ref>
                  && std::is_same_v<MIDIClientRef, Ref>,
              "coremidi_hub.h's Ref must be CoreMIDI's object ref");

std::string osError(const char* what, int32_t st) {
	return std::string(what) + " failed (OSStatus " + std::to_string(static_cast<int>(st)) + ")";
}

namespace {

constexpr auto kHubStartTimeout = std::chrono::seconds(5);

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

} // namespace

Ref client(std::string* err) {
	return Hub::get().client(err);
}

int addListener(std::function<void(Ref removed)> fn) {
	return Hub::get().addListener(std::move(fn));
}

void removeListener(int id) {
	Hub::get().removeListener(id);
}

void post(std::function<void()> fn) {
	Hub::get().post(std::move(fn));
}

std::string endpointName(Ref endpoint) {
	std::string name = stringProperty(endpoint, kMIDIPropertyDisplayName);
	return name.empty() ? stringProperty(endpoint, kMIDIPropertyName) : name;
}

std::atomic<Ref>& divertedSysexSource() {
	static std::atomic<Ref> source{0};
	return source;
}

} // namespace deluge::engine::pump::coremidi
