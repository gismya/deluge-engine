// Host replacement for src/deluge/memory/general_memory_allocator.cpp and memory_region.cpp (spec §3.5), which the
// Engine leaves out of the build: they stay 32-bit on purpose.
//
// The firmware's allocator carves fixed SDRAM/on-chip regions (linker symbols, 0x0C000000..0x10000000) and keeps
// its free-list as 2x uint32_t multi-word keys {length, address}, so it can't hold a 64-bit address without a
// rework. On the host every allocation comes from one arena, with the firmware's 4-byte header layout in front, so
// code that reads the header (getAllocatedSize, getRegion) still works.
//
// The arena gives the same addresses, modulo 4 GiB, on every run (E22). Firmware lists ordered by a pointer's low 32
// bits (Kit::drumsWithRenderingActive: the order a Kit renders its drums in) followed malloc's addresses, which
// change from run to run with ASLR and with which CPU's malloc magazine served the call, so the same Piece rendered
// to different bytes now and then. The arena is 4 GiB, aligned to 4 GiB, carves blocks in size classes from its start
// and reuses a class's freed blocks first in, first out: the same calls give the same offsets.
//
// Under ASan the arena poisons each block's prefix, tail redzone, and the whole block once freed, so overflows and
// use-after-free on firmware memory are still reported, but only until the block is handed out again: FIFO reuse
// has no quarantine, so ASan catches fewer use-after-frees on GMA blocks than on its own (a block whose class is busy
// comes back soon). A double free aborts in every build: a freed block's class word holds kFreedClass (a big block
// gives its pages back from the page after that word, so the kernel can't turn it into 0).
//
// Stealable allocations (sample Clusters, WaveTableBandData, unused AudioFiles) are tracked against a configurable
// byte budget (default 1 GiB, spec §3.5). When a stealable allocation would exceed the budget, queued Stealables are
// evicted from CacheManager's queues in priority-tier and LRU order (front of each BidirectionalLinkedList).
#include "memory/general_memory_allocator.h"
#include "memory/memory_region.h"
#include "platform/host_platform.h"
#include <array>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <mutex>
#include <sys/mman.h>

#if defined(__has_feature)
#if __has_feature(address_sanitizer)
#define HOST_GMA_ASAN 1
#endif
#endif
#if defined(__SANITIZE_ADDRESS__) && !defined(HOST_GMA_ASAN)
#define HOST_GMA_ASAN 1
#endif
#ifdef HOST_GMA_ASAN
#include <sanitizer/asan_interface.h>
#endif

namespace {

constexpr size_t kPrefix = 16; // keeps 16-byte alignment for the caller; header word sits in the last 4 bytes

// ---- The arena (E22): deterministic addresses.
// 4 GiB, aligned to 4 GiB: an offset is then its address's low 32 bits, and no two live blocks share those. 64 times
// the Deluge's SDRAM; virtual, so a page costs memory only once touched.
constexpr size_t kArenaReserve = size_t{1} << 32;
constexpr size_t kArenaAlign = size_t{1} << 32;
constexpr size_t kRedzone = 16;                    // after each block's bytes; poisoned under ASan
constexpr size_t kSmallStep = 16;                  // classes of 16, 32, ... 1024 bytes, then 4 a power of two
constexpr size_t kSmallMax = 1024;
constexpr size_t kNumSmallClasses = kSmallMax / kSmallStep;
constexpr size_t kNumClasses = kNumSmallClasses + 4 * 24;
constexpr size_t kReleasePagesFrom = size_t{1} << 20; // freed blocks this big give their pages back

struct Arena {
	char* base = nullptr;
	size_t top = 0;
	std::array<std::deque<char*>, kNumClasses> freeBlocks;
};

std::mutex gArenaMutex; // the firmware allocates from one thread; this only keeps a stray caller from corrupting it

Arena& arena() {
	static Arena* a = new Arena; // never destroyed: firmware globals may free after static destructors run
	return *a;
}

void poison(const void* p, size_t n) {
#ifdef HOST_GMA_ASAN
	__asan_poison_memory_region(p, n);
#else
	(void)p;
	(void)n;
#endif
}

void unpoison(const void* p, size_t n) {
#ifdef HOST_GMA_ASAN
	__asan_unpoison_memory_region(p, n);
#else
	(void)p;
	(void)n;
#endif
}

bool reserveArena(Arena& a) {
	if (a.base != nullptr) {
		return true;
	}
	const size_t length = kArenaReserve + kArenaAlign;
	void* mapped = mmap(nullptr, length, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
	if (mapped == MAP_FAILED) {
		return false;
	}
	const auto start = reinterpret_cast<uintptr_t>(mapped);
	const uintptr_t aligned = (start + kArenaAlign - 1) & ~(kArenaAlign - 1);
	if (aligned > start) {
		munmap(mapped, aligned - start);
	}
	const uintptr_t end = start + length;
	if (end > aligned + kArenaReserve) {
		munmap(reinterpret_cast<void*>(aligned + kArenaReserve), end - (aligned + kArenaReserve));
	}
	a.base = reinterpret_cast<char*>(aligned);
	return true;
}

// The size class of a block of `bytes` (16-byte multiples), and the class's block size.
size_t sizeClass(size_t bytes, size_t* classBytes) {
	if (bytes <= kSmallMax) {
		const size_t c = (bytes + kSmallStep - 1) / kSmallStep;
		*classBytes = c * kSmallStep;
		return c - 1;
	}
	int k = 63 - __builtin_clzll(static_cast<unsigned long long>(bytes - 1)); // 2^k < bytes <= 2^(k+1)
	const size_t pow = size_t{1} << k;
	const size_t step = pow / 4;
	const size_t sub = (bytes - pow + step - 1) / step; // 1..4
	*classBytes = pow + sub * step;
	return kNumSmallClasses + static_cast<size_t>(k - 10) * 4 + (sub - 1);
}

size_t classBytesOf(size_t cls) {
	if (cls < kNumSmallClasses) {
		return (cls + 1) * kSmallStep;
	}
	const size_t pow = size_t{1} << (10 + (cls - kNumSmallClasses) / 4);
	return pow + ((cls - kNumSmallClasses) % 4 + 1) * (pow / 4);
}

// Where a block's class index sits: the word before the header, in the same 8-byte granule (poisoned only while
// the block is free). arenaFree() writes kFreedClass there, so freeing a block twice aborts even without ASan.
constexpr uint32_t kFreedClass = 0xFFFFFFFFu;
bool gZeroReleasedPages = false; // setGmaZeroReleasedPagesForTest()
uint32_t* classWordOf(void* address) {
	return reinterpret_cast<uint32_t*>(static_cast<char*>(address) - 8);
}

void* arenaAlloc(size_t size) {
	size_t classBytes = 0;
	const size_t cls = sizeClass(kPrefix + size + kRedzone, &classBytes);
	if (cls >= kNumClasses) {
		return nullptr;
	}
	std::lock_guard<std::mutex> lock(gArenaMutex);
	Arena& a = arena();
	char* block = nullptr;
	if (!a.freeBlocks[cls].empty()) {
		block = a.freeBlocks[cls].front();
		a.freeBlocks[cls].pop_front();
	}
	else {
		if (!reserveArena(a) || a.top + classBytes > kArenaReserve) {
			return nullptr;
		}
		block = a.base + a.top;
		a.top += classBytes;
	}
	char* address = block + kPrefix;
	poison(block, kPrefix - 8);
	unpoison(address - 8, size + 8);
	poison(address + size, classBytes - kPrefix - size);
	*classWordOf(address) = static_cast<uint32_t>(cls);
	return address;
}

void arenaFree(void* address) {
	const uint32_t cls = *classWordOf(address);
	if (cls >= kNumClasses) {
		std::abort(); // freed twice (kFreedClass), not an arena block, or its header was overwritten
	}
	*classWordOf(address) = kFreedClass; // before the poison: a second free of this block reads it and aborts
	const size_t classBytes = classBytesOf(cls);
	char* block = static_cast<char*>(address) - kPrefix;
	std::lock_guard<std::mutex> lock(gArenaMutex);
	if (classBytes >= kReleasePagesFrom) {
		// From the page after the class word: a reclaimed page reads as zeros, and 0 is a valid class, so a second
		// free of a block whose class word's page went back would pass the check.
		constexpr uintptr_t kPage = 16384;
		const uintptr_t from = (reinterpret_cast<uintptr_t>(block) + kPrefix + kPage - 1) & ~(kPage - 1);
		const uintptr_t to = (reinterpret_cast<uintptr_t>(block) + classBytes) & ~(kPage - 1);
		if (to > from) {
			if (gZeroReleasedPages) { // test: the kernel took the pages back (they read as zeros), at once
				mmap(reinterpret_cast<void*>(from), to - from, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_PRIVATE | MAP_ANON,
				     -1, 0);
			}
			else {
				madvise(reinterpret_cast<void*>(from), to - from, MADV_FREE);
			}
		}
	}
	poison(block, classBytes);
	arena().freeBlocks[cls].push_back(block);
}

size_t gStealableBudgetBytes = deluge::engine::platform::kDefaultStealableBudgetBytes;
size_t gStealableBytesUsed = 0;
size_t gLiveBytes = 0;   // every block the allocator has handed out and not taken back, stealable or not
size_t gLiveBlocks = 0;
uint64_t gStealableEvictions = 0;
bool gEvicting = false;
uint32_t gEvictionPass = 0;

uint32_t* headerOf(void* address) {
	return reinterpret_cast<uint32_t*>(static_cast<char*>(address) - 4);
}

void evictStealablesToFit(GeneralMemoryAllocator& gma, size_t neededBytes, void* thingNotToStealFrom) {
	if (gEvicting || gStealableBytesUsed + neededBytes <= gStealableBudgetBytes) {
		return;
	}
	gEvicting = true;
	const uint32_t passId = ++gEvictionPass;

	for (size_t q = 0; q < kNumStealableQueue && gStealableBytesUsed + neededBytes > gStealableBudgetBytes; q++) {
		const auto queueKind = static_cast<StealableQueue>(q);
		auto& list = gma.cacheManager.queue(queueKind);

		auto* node = static_cast<Stealable*>(list.getFirst());
		while (node != nullptr && gStealableBytesUsed + neededBytes > gStealableBudgetBytes) {
			auto* next = static_cast<Stealable*>(list.getNext(node));
			if (node->lastTraversalNo == passId) {
				node = next;
				continue;
			}
			if (!node->mayBeStolen(thingNotToStealFrom)) {
				node->lastTraversalNo = passId;
				node = next;
				continue;
			}
			// Re-file into a higher-priority queue if the stealable's priority rose since it was queued,
			// matching CacheManager::ReclaimMemory().
			if (q < kNumStealableQueue - 1) {
				const StealableQueue appropriate = node->getAppropriateQueue();
				if (appropriate > queueKind) {
					node->remove();
					gma.cacheManager.QueueForReclamation(appropriate, node);
					node = next;
					continue;
				}
			}

			// Unlink before stealing, then run steal() + virtual destructor + dealloc().
			// steal() may free sibling Stealables (e.g. WaveTableBandData::steal deletes its WaveTable and all
			// sibling bands), which could invalidate `next`, so restart this queue from its head (already-skipped
			// nodes are marked with passId).
			node->remove();
			node->steal("host");
			node->~Stealable();
			gma.dealloc(node);
			gStealableEvictions++;
			node = static_cast<Stealable*>(list.getFirst());
		}
	}

	gEvicting = false;
}

} // namespace

GeneralMemoryAllocator::GeneralMemoryAllocator() : lock(false) {
	for (auto& r : regions) {
		r.name = "host";
		r.cache_manager_ = nullptr;
	}
	regions[MEMORY_REGION_STEALABLE].cache_manager_ = &cacheManager;
}

void* GeneralMemoryAllocator::alloc(uint32_t requiredSize, bool, bool makeStealable, void* thingNotToStealFrom) {
	size_t size = (static_cast<size_t>(requiredSize) + 3u) & ~size_t{3};
	if (size == 0) {
		size = 4; // getAllocatedSize must stay non-zero (String S002 contract)
	}
	if (size > SPACE_SIZE_MASK) {
		return nullptr;
	}
	if (makeStealable) {
		evictStealablesToFit(*this, size, thingNotToStealFrom);
	}
	void* address = arenaAlloc(size);
	if (address == nullptr) {
		return nullptr;
	}
	*headerOf(address) = (makeStealable ? SPACE_HEADER_STEALABLE : SPACE_HEADER_ALLOCATED)
	                     | static_cast<uint32_t>(size & SPACE_SIZE_MASK);
	if (makeStealable) {
		gStealableBytesUsed += size;
	}
	gLiveBytes += size;
	gLiveBlocks++;
	return address;
}

void* GeneralMemoryAllocator::allocExternal(uint32_t requiredSize) {
	return alloc(requiredSize, false, false, nullptr);
}
void* GeneralMemoryAllocator::allocInternal(uint32_t requiredSize) {
	return alloc(requiredSize, true, false, nullptr);
}

void GeneralMemoryAllocator::dealloc(void* address) {
	if (address == nullptr) {
		return;
	}
	const uint32_t header = *headerOf(address);
	const uint32_t size = header & SPACE_SIZE_MASK;
	if ((header & SPACE_TYPE_MASK) == SPACE_HEADER_STEALABLE) {
		gStealableBytesUsed = gStealableBytesUsed >= size ? (gStealableBytesUsed - size) : 0;
	}
	gLiveBytes = gLiveBytes >= size ? (gLiveBytes - size) : 0;
	gLiveBlocks = gLiveBlocks > 0 ? gLiveBlocks - 1 : 0;
	arenaFree(address);
}
void GeneralMemoryAllocator::deallocExternal(void* address) {
	dealloc(address);
}

// Seam S4 (F3): String::set asks this before its S001 freeze. Every block this allocator hands out counts, so string
// copies work; the S002 check right after it needs getAllocatedSize() to be non-zero, which the header gives.
bool GeneralMemoryAllocator::isNonAudioExternal(void const* address) {
	return address != nullptr;
}

uint32_t GeneralMemoryAllocator::getAllocatedSize(void* address) {
	return *headerOf(address) & SPACE_SIZE_MASK;
}

// The allocation keeps its full malloc size; only the recorded size changes. Returns the new size, or oldSize when
// newSize >= oldSize (matching MemoryRegion::shortenRight). Clamps 0 to 4 to preserve the String S002 contract.
uint32_t GeneralMemoryAllocator::shortenRight(void* address, uint32_t newSize) {
	uint32_t* h = headerOf(address);
	const uint32_t oldSize = *h & SPACE_SIZE_MASK;
	size_t target = (static_cast<size_t>(newSize) + 3u) & ~size_t{3};
	if (target == 0) {
		target = 4;
	}
	if (target >= oldSize) {
		return oldSize;
	}
	const uint32_t clampedNew = static_cast<uint32_t>(target);
	const uint32_t diff = oldSize - clampedNew;
	if ((*h & SPACE_TYPE_MASK) == SPACE_HEADER_STEALABLE) {
		gStealableBytesUsed = gStealableBytesUsed >= diff ? (gStealableBytesUsed - diff) : 0;
	}
	gLiveBytes = gLiveBytes >= diff ? (gLiveBytes - diff) : 0;
	*h = (*h & SPACE_TYPE_MASK) | clampedNew;
	return clampedNew;
}

// Returns how much it was shortened by: never, on the host.
uint32_t GeneralMemoryAllocator::shortenLeft(void*, uint32_t, uint32_t) {
	return 0;
}

void GeneralMemoryAllocator::extend(void*, uint32_t, uint32_t, uint32_t* left, uint32_t* right, void*) {
	*left = 0;
	*right = 0;
}

uint32_t GeneralMemoryAllocator::extendRightAsMuchAsEasilyPossible(void* address) {
	return getAllocatedSize(address);
}

void GeneralMemoryAllocator::checkStack(char const*) {
}

// Firmware code checks that a Cluster lives in the stealable region; the header type says where it "would" be.
int32_t GeneralMemoryAllocator::getRegion(void* address) {
	return (*headerOf(address) & SPACE_TYPE_MASK) == SPACE_HEADER_STEALABLE ? MEMORY_REGION_STEALABLE
	                                                                       : MEMORY_REGION_EXTERNAL;
}

void GeneralMemoryAllocator::putStealableInQueue(Stealable* stealable, StealableQueue q) {
	if (stealable == nullptr) {
		return;
	}
	stealable->remove(); // safe if not queued; prevents list corruption on re-queue
	cacheManager.QueueForReclamation(q, stealable);
}
void GeneralMemoryAllocator::putStealableInAppropriateQueue(Stealable* stealable) {
	if (stealable == nullptr) {
		return;
	}
	putStealableInQueue(stealable, stealable->getAppropriateQueue());
}

MemoryRegion::MemoryRegion() : emptySpaces(sizeof(EmptySpaceRecord)) {
}

NeighbouringMemoryGrabAttemptResult MemoryRegion::attemptToGrabNeighbouringMemory(void*, int32_t, int32_t, int32_t,
                                                                                   void*, uint32_t, bool) {
	return {};
}

extern "C" void* delugeAlloc(unsigned int requiredSize, bool mayUseOnChipRam) {
	return GeneralMemoryAllocator::get().alloc(requiredSize, mayUseOnChipRam, false, nullptr);
}
extern "C" void delugeDealloc(void* address) {
	GeneralMemoryAllocator::get().dealloc(address);
}

namespace deluge::engine::platform {

void setStealableBudget(size_t bytes) {
	gStealableBudgetBytes = bytes;
}

size_t stealableBudget() {
	return gStealableBudgetBytes;
}

size_t stealableBytesUsed() {
	return gStealableBytesUsed;
}

uint64_t stealableEvictions() {
	return gStealableEvictions;
}

size_t gmaLiveBytes() {
	return gLiveBytes;
}

size_t gmaLiveBlocks() {
	return gLiveBlocks;
}

size_t gmaArenaBytes() {
	std::lock_guard<std::mutex> lock(gArenaMutex);
	return arena().top;
}

void setGmaZeroReleasedPagesForTest(bool on) {
	std::lock_guard<std::mutex> lock(gArenaMutex);
	gZeroReleasedPages = on;
}

} // namespace deluge::engine::platform
