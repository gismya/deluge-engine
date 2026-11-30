// Unit tests for the DX7 operator kernel's host port (E20, engine/platform/host_fm_kernel.c), the computer's build of
// the firmware's entry point `neon_fm_kernel` (dsp/dx/neon_fm_kernel.s, ARMv7 NEON assembly).
//   --unit   values worked out by hand from the kernel's formula, and the samples it writes
//   --dump   runs a fixed set of operator settings and prints inputs and outputs, one case per block, for
//            tests/platform/test_fm_kernel.py to recompute from its own reading of the assembly
//
// The formula (the assembly, lane by lane): x = in[i] + phase0 + i*freq (wrapping); t = ((x & 0x7fffff) - 0x400000)
// / 2^22; p = 1 + t²(c2 + t²(c1 + t²c0)), each step a float32 multiply then add; y = p * g, where lane j of the first
// four samples has g = (gain1 + j*dgain) / 2^24 and every later group of four adds dgain / 2^22 to it; the output is
// trunc(y * 2^24), saturated, XOR -1 when bit 23 of x is set, plus busin[i].
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>

extern "C" void neon_fm_kernel(const int32_t* in, const int32_t* busin, int32_t* out, int count, int32_t phase0,
                               int32_t freq, int32_t gain1, int32_t dgain);

namespace {

constexpr int kMaxN = 132; // the firmware's DX_MAX_N
constexpr int32_t kGuard = 0x5a5a5a5a;
constexpr int32_t kQuarter = 0x400000; // a quarter turn: t = 0, p = 1
constexpr int32_t kUnity = 1 << 24;    // gain 1.0

int gFailures = 0;

void checkEq(int64_t got, int64_t want, const char* what, int line) {
	if (got != want) {
		std::fprintf(stderr, "FAIL line %d: %s: got %lld, want %lld\n", line, what, (long long)got, (long long)want);
		gFailures++;
	}
}
#define CHECK_EQ(got, want) checkEq((got), (want), #got, __LINE__)

struct Run {
	int32_t in[kMaxN + 4]{};
	int32_t bus[kMaxN + 4]{};
	int32_t out[kMaxN + 4];
	Run() {
		for (int32_t& v : out) {
			v = kGuard;
		}
	}
	void go(int n, int32_t phase0, int32_t freq, int32_t gain1, int32_t dgain) {
		neon_fm_kernel(in, bus, out, n, phase0, freq, gain1, dgain);
	}
};

// t = 0 makes every polynomial step exact (t² = 0, p = c3 = 1), so the output is the gain itself.
void testPeakIsTheGain() {
	Run r;
	r.go(12, kQuarter, 0, kUnity, 0);
	for (int i = 0; i < 12; i++) {
		CHECK_EQ(r.out[i], kUnity);
	}
	Run half;
	half.go(12, kQuarter, 0, kUnity / 2, 0);
	CHECK_EQ(half.out[0], kUnity / 2);
	CHECK_EQ(half.out[11], kUnity / 2);
}

// Bit 23 set is the negative half-cycle: the kernel flips every bit (ones' complement), so -gain - 1, not -gain.
void testNegativeHalfIsOnesComplement() {
	Run r;
	r.go(12, kQuarter + 0x800000, 0, kUnity, 0);
	CHECK_EQ(r.out[0], -kUnity - 1);
	CHECK_EQ(r.out[11], -kUnity - 1);
}

// The phase advances by freq per sample: a quarter turn per sample walks t = 0, -1, 0, -1 with the sign bit set on
// every second pair (x = 0x400000, 0x800000, 0xC00000, 0x1000000, ...). t = -1 gives p = 1 + c2 + c1 + c0, which is
// zero in real numbers; in float32 steps it is c1 + c0 = 0.23334400 (rounded), c2 + that = -0.99999994,
// 1 + that = 5.9604645e-8 = 2^-24, and y * 2^24 = 1 at gain 1. So x = 0x800000 gives 1 ^ -1 = -2, and x = 0x1000000
// (bit 23 clear) gives 1.
void testQuarterTurnSteps() {
	Run r;
	r.go(12, kQuarter, kQuarter, kUnity, 0);
	const int32_t want[4] = {kUnity, -2, -kUnity - 1, 1};
	for (int i = 0; i < 12; i++) {
		CHECK_EQ(r.out[i], want[i & 3]);
	}
}

// in[] is a phase offset per sample (the modulator's output), busin[] is added to the result.
void testModulationAndBus() {
	Run r;
	for (int i = 0; i < 12; i++) {
		r.in[i] = (i & 1) ? 0x800000 : 0; // odd samples: half a turn further
		r.bus[i] = 1000 * i;
	}
	r.go(12, kQuarter, 0, kUnity, 0);
	for (int i = 0; i < 12; i++) {
		CHECK_EQ(r.out[i], ((i & 1) ? -kUnity - 1 : kUnity) + 1000 * i);
	}
}

// The gain ramp: lane j of the first four samples starts at gain1 + j*dgain (the assembly's convention; the C kernel
// adds dgain before its first sample), and each later group of four adds 4*dgain. At t = 0 the output is the gain.
void testGainRamp() {
	Run r;
	const int32_t dgain = 1 << 10; // 4*dgain / 2^24 is exact in float32 at this size
	r.go(16, kQuarter, 0, kUnity, dgain);
	for (int i = 0; i < 16; i++) {
		CHECK_EQ(r.out[i], kUnity + i * dgain);
	}
}

// Gains past 128.0 saturate the q24 conversion instead of wrapping.
void testSaturation() {
	Run r;
	r.go(12, kQuarter, 0, INT32_MAX, 0); // 128.0 (rounded up from 2^31 - 1)
	CHECK_EQ(r.out[0], INT32_MAX);
	Run neg;
	neg.go(12, kQuarter + 0x800000, 0, INT32_MAX, 0);
	CHECK_EQ(neg.out[0], INT32_MIN); // INT32_MAX ^ -1
}

// The firmware's FmCore passes counts that are multiples of 4 and never 8 mod 12. The port writes exactly `count`
// samples (the assembly writes 12 for a count of 4; those extra samples are never read).
void testWritesExactlyCount() {
	for (int n : {4, 12, 16, 24, 28, 120, 132}) {
		Run r;
		r.go(n, kQuarter, 0, kUnity, 0);
		CHECK_EQ(r.out[n - 1], kUnity);
		CHECK_EQ(r.out[n], kGuard);
	}
}

// Over a whole cycle the polynomial stays near gain * sin(2π x / 2^24) (the kernel's approximation error is about
// 1e-5 of full scale).
void testFollowsTheSine() {
	Run r;
	const int32_t freq = (1 << 24) / 128; // 128 samples per cycle
	r.go(128, 0, freq, kUnity, 0);
	double worst = 0;
	for (int i = 0; i < 128; i++) {
		const double want = std::sin(2 * M_PI * i / 128.0) * kUnity;
		worst = std::fmax(worst, std::fabs(r.out[i] - want));
	}
	if (worst > 1e-4 * kUnity) {
		std::fprintf(stderr, "FAIL: worst error against sin() is %g of full scale\n", worst / kUnity);
		gFailures++;
	}
}

// ---- --dump: fixed operator settings, inputs and outputs as text

uint32_t gSeed = 12345;
int32_t next() {
	gSeed = gSeed * 1664525u + 1013904223u;
	return (int32_t)gSeed;
}

void dumpCase(const char* name, int n, int32_t phase0, int32_t freq, int32_t gain1, int32_t dgain, bool modulated,
              bool bussed) {
	Run r;
	for (int i = 0; i < n; i++) {
		r.in[i] = modulated ? (next() >> 6) : 0; // modulator outputs are q24-ish, within ±2^25
		r.bus[i] = bussed ? (next() >> 7) : 0;
	}
	r.go(n, phase0, freq, gain1, dgain);
	std::printf("case %s %d %d %d %d %d\n", name, n, phase0, freq, gain1, dgain);
	for (int i = 0; i < n; i++) {
		std::printf("%d %d %d\n", r.in[i], r.bus[i], r.out[i]);
	}
}

void dump() {
	dumpCase("pure", 12, 0, 0x00123456, 0x00F00000, 0x1234, false, false);
	dumpCase("ramp-down", 16, 0x7654321, 0x00ABCDEF, 0x01200000, -0x4321, false, true);
	dumpCase("modulated", 24, -0x1234567, 0x0005A5A5, 0x00800000, 0x777, true, true);
	dumpCase("long", 132, 0x10000000, 0x02000000, 0x00FFFFFF, -0x1FFF, true, false);
	dumpCase("quiet", 28, 0x2AAAAAA, 0x00010000, 0x00000100, 3, true, true);
	dumpCase("loud", 12, 0x3000000, 0x00333333, 0x7F000000, 0x10000, false, true);
	dumpCase("four", 4, 0x123, 0x00222222, 0x01000000, -0x100, true, true);
	// Gains near 2^25 (2.0): the float32 sum gain + step rounds at every group, so a port that works each group's gain
	// out exactly, (gain1 + (i & ~3 | j) * dgain) / 2^24, drifts from the assembly's running sum (E25).
	dumpCase("hot-ramp", 132, 0x1234567, 0x00345678, 0x01FFFFFF, 0x3333, true, true);
}

} // namespace

int main(int argc, char** argv) {
	if (argc == 2 && std::strcmp(argv[1], "--unit") == 0) {
		testPeakIsTheGain();
		testNegativeHalfIsOnesComplement();
		testQuarterTurnSteps();
		testModulationAndBus();
		testGainRamp();
		testSaturation();
		testWritesExactlyCount();
		testFollowsTheSine();
		std::fprintf(stderr, "test_fm_kernel --unit: %d failures\n", gFailures);
		return gFailures == 0 ? 0 : 1;
	}
	if (argc == 2 && std::strcmp(argv[1], "--dump") == 0) {
		dump();
		return 0;
	}
	std::fprintf(stderr, "usage: test_fm_kernel --unit | --dump\n");
	return 2;
}
