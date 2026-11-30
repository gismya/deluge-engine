// The CoreAudio backend (E21, spec §3.8): an output AudioUnit whose render callback only pulls the Mixer, the list
// of outputs and its change notifications, and the real-time scheduling class for the threads that feed audio (E8). This is the only Engine file that includes Apple audio headers
// (spec §3.5; tests/tools/test_apple_code_guard.py enforces it).
//
// No test opens a device from here (AGENTS.md: no speakers). CI reads the list and installs the watch only.
#include "pump/coreaudio_output.h"

#include <AudioToolbox/AudioToolbox.h>
#include <Block.h>
#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/thread_policy.h>
#include <pthread.h>

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <vector>

namespace deluge::engine::pump {

namespace {

std::string statusText(OSStatus status) {
	const uint32_t v = static_cast<uint32_t>(status);
	char code[5] = {static_cast<char>(v >> 24), static_cast<char>(v >> 16), static_cast<char>(v >> 8),
	                static_cast<char>(v), 0};
	bool printable = true;
	for (int i = 0; i < 4; ++i) {
		printable = printable && code[i] >= 0x20 && code[i] < 0x7f;
	}
	return printable ? "'" + std::string(code) + "' (" + std::to_string(status) + ")" : std::to_string(status);
}

bool fail(std::string* err, const std::string& what, OSStatus status) {
	if (err != nullptr) {
		*err = what + ": CoreAudio error " + statusText(status);
	}
	return false;
}

AudioObjectPropertyAddress globalAddress(AudioObjectPropertySelector selector,
                                         AudioObjectPropertyScope scope = kAudioObjectPropertyScopeGlobal) {
	return AudioObjectPropertyAddress{selector, scope, kAudioObjectPropertyElementMain};
}

std::string toUtf8(CFStringRef s) {
	if (s == nullptr) {
		return {};
	}
	const CFIndex max = CFStringGetMaximumSizeForEncoding(CFStringGetLength(s), kCFStringEncodingUTF8) + 1;
	std::vector<char> buf(static_cast<size_t>(max));
	if (!CFStringGetCString(s, buf.data(), max, kCFStringEncodingUTF8)) {
		return {};
	}
	return std::string(buf.data());
}

std::string stringProperty(AudioObjectID id, AudioObjectPropertySelector selector) {
	const AudioObjectPropertyAddress addr = globalAddress(selector);
	CFStringRef value = nullptr;
	UInt32 size = sizeof value;
	if (AudioObjectGetPropertyData(id, &addr, 0, nullptr, &size, &value) != noErr || value == nullptr) {
		return {};
	}
	std::string out = toUtf8(value);
	CFRelease(value);
	return out;
}

bool hasOutputChannels(AudioObjectID id) {
	const AudioObjectPropertyAddress addr =
	    globalAddress(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput);
	UInt32 size = 0;
	if (AudioObjectGetPropertyDataSize(id, &addr, 0, nullptr, &size) != noErr || size == 0) {
		return false;
	}
	std::vector<uint8_t> storage(size);
	auto* list = reinterpret_cast<AudioBufferList*>(storage.data());
	if (AudioObjectGetPropertyData(id, &addr, 0, nullptr, &size, list) != noErr) {
		return false;
	}
	for (UInt32 i = 0; i < list->mNumberBuffers; ++i) {
		if (list->mBuffers[i].mNumberChannels > 0) {
			return true;
		}
	}
	return false;
}

AudioObjectID defaultOutputDevice() {
	const AudioObjectPropertyAddress addr = globalAddress(kAudioHardwarePropertyDefaultOutputDevice);
	AudioObjectID id = kAudioObjectUnknown;
	UInt32 size = sizeof id;
	if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, nullptr, &size, &id) != noErr) {
		return kAudioObjectUnknown;
	}
	return id;
}

struct FoundDevice {
	AudioObjectID id;
	OutputDevice info;
};

bool outputDevices(std::vector<FoundDevice>* out, std::string* err) {
	out->clear();
	const AudioObjectPropertyAddress addr = globalAddress(kAudioHardwarePropertyDevices);
	UInt32 size = 0;
	OSStatus st = AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &addr, 0, nullptr, &size);
	if (st != noErr) {
		return fail(err, "listing audio devices", st);
	}
	std::vector<AudioObjectID> ids(size / sizeof(AudioObjectID));
	if (!ids.empty()) {
		st = AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, nullptr, &size, ids.data());
		if (st != noErr) {
			return fail(err, "listing audio devices", st);
		}
		ids.resize(size / sizeof(AudioObjectID));
	}
	const AudioObjectID def = defaultOutputDevice();
	for (AudioObjectID id : ids) {
		if (!hasOutputChannels(id)) {
			continue;
		}
		FoundDevice d{id, {stringProperty(id, kAudioObjectPropertyName), stringProperty(id, kAudioDevicePropertyDeviceUID),
		                   id == def, static_cast<uint32_t>(id)}};
		if (d.info.uid.empty()) {
			continue; // not addressable; CoreAudio gives every real output a UID
		}
		if (d.info.name.empty()) {
			d.info.name = d.info.uid;
		}
		out->push_back(std::move(d));
	}
	return true;
}

// An output AudioUnit: DefaultOutput follows the system default; HALOutput is bound to one device.
class CoreAudioOutput : public AudioOutput {
public:
	CoreAudioOutput(Mixer& mixer, AudioObjectID device, std::string name, OutputOptions options)
	    : mixer_(mixer), device_(device), name_(std::move(name)), options_(std::move(options)) {}
	~CoreAudioOutput() override { stop(); }

	bool start(std::string* err) override {
		if (unit_ != nullptr) {
			return true;
		}
		AudioComponentDescription desc{};
		desc.componentType = kAudioUnitType_Output;
		desc.componentSubType = device_ == kAudioObjectUnknown ? kAudioUnitSubType_DefaultOutput
		                                                        : kAudioUnitSubType_HALOutput;
		desc.componentManufacturer = kAudioUnitManufacturer_Apple;
		AudioComponent component = AudioComponentFindNext(nullptr, &desc);
		if (component == nullptr) {
			if (err != nullptr) {
				*err = "no CoreAudio output unit";
			}
			return false;
		}
		OSStatus st = AudioComponentInstanceNew(component, &unit_);
		if (st != noErr) {
			unit_ = nullptr;
			return fail(err, "creating the output unit", st);
		}
		if (device_ != kAudioObjectUnknown) {
			st = AudioUnitSetProperty(unit_, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
			                          &device_, sizeof device_);
			if (st != noErr) {
				return abandon(err, "choosing output " + name_, st);
			}
		}
		// What the mixer gives: 44.1 kHz interleaved stereo float. The unit converts to the device's rate.
		AudioStreamBasicDescription format{};
		format.mSampleRate = kSampleRate;
		format.mFormatID = kAudioFormatLinearPCM;
		format.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
		format.mChannelsPerFrame = kChannels;
		format.mBitsPerChannel = 32;
		format.mBytesPerFrame = kChannels * sizeof(float);
		format.mFramesPerPacket = 1;
		format.mBytesPerPacket = format.mBytesPerFrame;
		st = AudioUnitSetProperty(unit_, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format,
		                          sizeof format);
		if (st != noErr) {
			return abandon(err, "setting the output format", st);
		}
		AURenderCallbackStruct callback{&CoreAudioOutput::render, this};
		st = AudioUnitSetProperty(unit_, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback,
		                          sizeof callback);
		if (st != noErr) {
			return abandon(err, "setting the render callback", st);
		}
		st = AudioUnitInitialize(unit_);
		if (st != noErr) {
			return abandon(err, "initialising output " + name_, st);
		}
		st = AudioOutputUnitStart(unit_);
		if (st != noErr) {
			AudioUnitUninitialize(unit_);
			return abandon(err, "starting output " + name_, st);
		}
		return true;
	}

	void stop() override {
		if (unit_ == nullptr) {
			return;
		}
		// AudioOutputUnitStop returns after the render callback has finished, so the mixer isn't called after this.
		AudioOutputUnitStop(unit_);
		AudioUnitUninitialize(unit_);
		AudioComponentInstanceDispose(unit_);
		unit_ = nullptr;
	}

	std::string description() const override { return name_; }
	uint32_t deviceId() const override { return device_ == kAudioObjectUnknown ? 0 : static_cast<uint32_t>(device_); }

private:
	bool abandon(std::string* err, const std::string& what, OSStatus st) {
		AudioComponentInstanceDispose(unit_);
		unit_ = nullptr;
		return fail(err, what, st);
	}

	// The audio thread: pull the mix and convert it. No locks, no allocation.
	static OSStatus render(void* self, AudioUnitRenderActionFlags*, const AudioTimeStamp*, UInt32, UInt32 frames,
	                       AudioBufferList* io) {
		auto* out = static_cast<CoreAudioOutput*>(self);
		float* dst = static_cast<float*>(io->mBuffers[0].mData);
		constexpr float kScale = 1.0f / 2147483648.0f;
		size_t done = 0;
		while (done < frames) {
			const size_t n = std::min<size_t>(frames - done, kScratchFrames);
			out->mixer_.pull(out->scratch_, n);
			for (size_t i = 0; i < n * kChannels; ++i) {
				dst[done * kChannels + i] = static_cast<float>(out->scratch_[i]) * kScale;
			}
			done += n;
		}
		return noErr;
	}

	static constexpr size_t kScratchFrames = 1024;
	Mixer& mixer_;
	AudioObjectID device_;
	std::string name_;
	OutputOptions options_;
	AudioComponentInstance unit_ = nullptr;
	int32_t scratch_[kScratchFrames * kChannels];
};

class CoreAudioWatch : public OutputWatch {
public:
	explicit CoreAudioWatch(std::function<void(const std::vector<OutputDevice>&)> onChange)
	    : onChange_(std::move(onChange)) {
		queue_ = dispatch_queue_create("deluge-engine.audio-outputs", DISPATCH_QUEUE_SERIAL);
		dispatch_queue_set_specific(queue_, &kQueueKey, this, nullptr);
		tracker_.update(listOutputs());
		CoreAudioWatch* self = this;
		block_ = Block_copy(^(UInt32, const AudioObjectPropertyAddress*) {
		  const std::vector<OutputDevice> list = listOutputs();
		  if (self->tracker_.update(list)) {
			  self->onChange_(list);
		  }
		});
	}

	bool install(std::string* err) {
		for (const AudioObjectPropertyAddress& addr : addresses_) {
			const OSStatus st = AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &addr, queue_, block_);
			if (st != noErr) {
				return fail(err, "watching the audio outputs", st);
			}
			++installed_;
		}
		// An output that came or went between the constructor's list and the listeners would never be reported:
		// list again on the queue, after the listeners are in, and report a difference.
		dispatch_async(queue_, ^{
		  block_(1, &addresses_[0]);
		});
		return true;
	}

	~CoreAudioWatch() override {
		// From inside onChange (on queue_), the dispatch_sync below would wait for itself forever.
		if (dispatch_get_specific(&kQueueKey) == this) {
			std::fprintf(stderr, "deluge-engine: an OutputWatch was destroyed from inside its own onChange\n");
			std::abort();
		}
		for (size_t i = 0; i < installed_; ++i) {
			AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &addresses_[i], queue_, block_);
		}
		// A notification already queued may still run: wait for the queue to empty before the callback goes.
		dispatch_sync(queue_, ^{
		              });
		Block_release(block_);
		dispatch_release(queue_);
	}

private:
	static inline char kQueueKey = 0; // its address marks queue_ (dispatch_queue_set_specific)
	const AudioObjectPropertyAddress addresses_[2] = {globalAddress(kAudioHardwarePropertyDevices),
	                                                  globalAddress(kAudioHardwarePropertyDefaultOutputDevice)};
	std::function<void(const std::vector<OutputDevice>&)> onChange_;
	OutputListTracker tracker_; // only touched on queue_ (and in the constructor, before any listener)
	dispatch_queue_t queue_ = nullptr;
	AudioObjectPropertyListenerBlock block_ = nullptr;
	size_t installed_ = 0;
};

} // namespace

bool makeThreadRealtime(size_t periodFrames, std::string* err) {
	mach_timebase_info_data_t timebase;
	if (mach_timebase_info(&timebase) != KERN_SUCCESS || timebase.numer == 0) {
		if (err != nullptr) {
			*err = "mach_timebase_info failed";
		}
		return false;
	}
	const double periodNs = static_cast<double>(periodFrames) * 1e9 / static_cast<double>(kSampleRate);
	auto toAbs = [&](double ns) {
		return static_cast<uint32_t>(ns * static_cast<double>(timebase.denom) / static_cast<double>(timebase.numer));
	};
	// The pattern CoreAudio's own IO threads use: wake each period, a share of it to compute, done by its end. A
	// thread that computes much longer (a preset load on the engine thread) is demoted by the kernel for a while.
	thread_time_constraint_policy_data_t policy;
	policy.period = toAbs(periodNs);
	policy.computation = toAbs(periodNs * 0.5);
	policy.constraint = toAbs(periodNs);
	policy.preemptible = 1;
	const kern_return_t kr =
	    thread_policy_set(pthread_mach_thread_np(pthread_self()), THREAD_TIME_CONSTRAINT_POLICY,
	                      reinterpret_cast<thread_policy_t>(&policy), THREAD_TIME_CONSTRAINT_POLICY_COUNT);
	if (kr != KERN_SUCCESS) {
		if (err != nullptr) {
			*err = "thread_policy_set(THREAD_TIME_CONSTRAINT_POLICY) failed: " + std::to_string(kr);
		}
		return false;
	}
	return true;
}

std::vector<OutputDevice> listOutputs(std::string* err) {
	std::vector<FoundDevice> found;
	std::vector<OutputDevice> out;
	if (!outputDevices(&found, err)) {
		return out;
	}
	for (FoundDevice& d : found) {
		out.push_back(std::move(d.info));
	}
	return out;
}

std::unique_ptr<OutputWatch> watchOutputs(std::function<void(const std::vector<OutputDevice>&)> onChange,
                                          std::string* err) {
	auto watch = std::make_unique<CoreAudioWatch>(std::move(onChange));
	if (!watch->install(err)) {
		return nullptr;
	}
	return watch;
}

std::unique_ptr<AudioOutput> makeCoreAudioOutput(const AudioSpec& spec, Mixer& mixer, const OutputOptions& options,
                                                 std::string* err) {
	if (spec.kind == AudioSpec::Kind::Default) {
		return std::make_unique<CoreAudioOutput>(mixer, kAudioObjectUnknown, "default", options);
	}
	std::vector<FoundDevice> found;
	if (!outputDevices(&found, err)) {
		return nullptr;
	}
	auto match = std::find_if(found.begin(), found.end(), [&](const FoundDevice& d) { return d.info.name == spec.name; });
	if (match == found.end()) {
		match = std::find_if(found.begin(), found.end(), [&](const FoundDevice& d) { return d.info.uid == spec.name; });
	}
	if (match == found.end()) {
		if (err != nullptr) {
			std::string names;
			for (const FoundDevice& d : found) {
				names += (names.empty() ? "" : ", ") + ("'" + d.info.name + "'");
			}
			*err = "no audio output named '" + spec.name + "'; the outputs are: " + (names.empty() ? "none" : names);
		}
		return nullptr;
	}
	return std::make_unique<CoreAudioOutput>(mixer, match->id, match->info.name, options);
}

} // namespace deluge::engine::pump
