// Notes per Part and lane from Perform's own log of the Piece (E14, spec §6.2's first source): the piece Capture would
// build its song from, replayed by host code the way Capture replays it (compose::ComposeDriver::beginReplay), into a
// writer that only records the notes. Compiled in `engine_core_obj` with firmware headers and flags.
#include "core/engine.h"

#include "generative/compose/clip_builder.h"
#include "generative/compose/compose_driver.h"
#include "generative/core/generator.h"
#include "generative/core/steering_log.h"
#include "generative/core/variants.h"
#include "generative/firmware/capture_files.h"
#include "generative/firmware/perform_adapter.h"
#include "memory/general_memory_allocator.h"
#include "platform/host_platform.h"

#include <algorithm>
#include <cstdint>
#include <limits>
#include <memory>
#include <vector>

namespace deluge::engine::core {

namespace {

namespace gen = deluge::generative;
namespace compose = deluge::generative::compose;

// SongWriter::base's value type, as the firmware declares it: generative widened it from int8_t to int16_t (#542)
// after the pin, and the Engine builds against both (#123).
template <typename> struct SecondParameter;
template <typename C, typename R, typename A, typename B> struct SecondParameter<R (C::*)(A, B)> {
	using type = B;
};
using BaseValue = SecondParameter<decltype(&compose::SongWriter::base)>::type;

// Records what a replay plays: its notes and the song's tempo map. Everything else a song needs is left out.
class NoteRecorder final : public compose::SongWriter {
public:
	void begin(const gen::Recipe& recipe) override { startTempo = recipe.tempo; }
	void note(const compose::Note& note) override { notes.push_back(note); }
	void node(const compose::Automated&, const compose::Node&) override {}
	void base(const compose::Automated&, BaseValue) override {}
	void end(int32_t tick, uint32_t) override { endTick = tick; }
	void tempo(const compose::TempoNode& node) override { tempos.push_back(node); }

	int32_t startTempo = 12800;
	int32_t endTick = 0;
	std::vector<compose::Note> notes;
	std::vector<compose::TempoNode> tempos;
};

// What a replay holds beside the writer, as Capture's CaptureWork does.
struct ReplayWork {
	ReplayWork() { generator.useResolvedGenre(&resolved); }
	gen::Generator generator;
	compose::ComposeDriver driver;
	gen::ResolvedGenre resolved;
};

// Seconds at each tick, from the tempo map: begin()'s tempo, then each node (an interpolated one ramps in a straight
// line from the node before, another holds the value before and jumps), as the firmware's automation plays it.
std::vector<double> secondsAtTicks(const NoteRecorder& rec, int32_t lastTick) {
	std::vector<double> at(static_cast<size_t>(lastTick) + 2, 0.0);
	size_t next = 0;
	int32_t fromTick = 0;
	double fromTempo = rec.startTempo;
	for (int32_t t = 0; t <= lastTick; ++t) {
		while (next < rec.tempos.size() && rec.tempos[next].tick <= t) {
			fromTick = rec.tempos[next].tick;
			fromTempo = rec.tempos[next].tempo;
			++next;
		}
		double tempo = fromTempo;
		if (next < rec.tempos.size() && rec.tempos[next].interpolated && rec.tempos[next].tick > fromTick) {
			const compose::TempoNode& to = rec.tempos[next];
			tempo += (to.tempo - fromTempo) * static_cast<double>(t - fromTick) / (to.tick - fromTick);
		}
		const double bpm = std::max(tempo, 100.0) / 100.0;
		at[static_cast<size_t>(t) + 1] = at[static_cast<size_t>(t)] + 60.0 / (bpm * kTicksPerBeat);
	}
	return at;
}

} // namespace

PieceNotesInfo Engine::pieceNotes() {
	PieceNotesInfo info;
	if (!isBooted()) {
		info.error = "engine is not booted";
		return info;
	}
	if (transportPlaying()) {
		info.error = "the transport still plays: stop the Piece first";
		return info;
	}
	// Every byte of the log to the card (the overlay), files closed: what a leave does before Capture reads them.
	gen::firmware::cardLog.finish();
	const gen::SteeringLog& log = gen::firmware::performAdapter.steeringLog();
	const int32_t current = log.current();
	if (current < 0) {
		info.error = "Perform's log has no piece";
		return info;
	}
	uint8_t* image = nullptr;
	int32_t bytes = 0;
	const Error loaded = gen::firmware::cardLog.load(log.piece(current).id(), &image, &bytes);
	if (loaded != Error::NONE || image == nullptr) {
		info.error = "the piece's log file can't be read (firmware error " + std::to_string(static_cast<int>(loaded))
		             + ")";
		return info;
	}
	auto work = std::make_unique<ReplayWork>();
	NoteRecorder rec;
	{
		const gen::SteeringLog::Piece piece(image);
		work->driver.beginReplay(work->generator, piece, rec, std::numeric_limits<int64_t>::max());
		while (!work->driver.run(gen::kStepsPerBar)) {
		}
	}
	delugeDealloc(image);

	int32_t lastTick = rec.endTick;
	for (const compose::Note& n : rec.notes) {
		lastTick = std::max(lastTick, n.tick + n.length);
	}
	const std::vector<double> at = secondsAtTicks(rec, std::max(lastTick, 0));
	for (const compose::Note& n : rec.notes) {
		PieceNote note;
		note.part = n.part;
		note.lane = n.lane == gen::Lane::None ? -1 : static_cast<int32_t>(n.lane);
		note.tick = n.tick;
		note.lengthTicks = n.length;
		note.pitch = n.pitch;
		note.velocity = n.velocity;
		note.seconds = at[static_cast<size_t>(std::max(n.tick, 0))];
		note.lengthSeconds = at[static_cast<size_t>(std::max(n.tick + n.length, 0))] - note.seconds;
		info.notes.push_back(note);
	}
	std::stable_sort(info.notes.begin(), info.notes.end(), [](const PieceNote& a, const PieceNote& b) {
		if (a.part != b.part) {
			return a.part < b.part;
		}
		if (a.lane != b.lane) {
			return a.lane < b.lane;
		}
		return a.tick < b.tick;
	});
	info.ok = true;
	return info;
}

} // namespace deluge::engine::core
