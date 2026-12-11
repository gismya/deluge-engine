// Kits in the editor (E52, spec-v2 §13.1) through the Engine API: a Kit opens as the Editor sound, its drums' and
// Kit FX's Settings are named and edited, EditKit adds, removes and moves drums, notes 36 + i play drum i, and the
// writer writes it back byte for byte.
//
//   test_kit --unit-pure                the Kit XML helpers (engine/edit/kit_xml.cpp), no firmware
//   test_kit --engine CARD TMP          the behaviour checks (exit 1 on a failure)
//   test_kit --shown CARD TMP           walks the states that change what Kit FX and drum 0 show, printing each
//                                       state and what the Engine hides in it, for the "shown when" test
//
// CARD: a CC0 card (tools/cc0_card.py with --extra tests/fixtures/cc0-kit). No audio leaves the process.
#include "core/engine.h"
#include "edit/kit_xml.h"

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace core = deluge::engine::core;
namespace edit = deluge::engine::edit;

namespace {

int gFailures = 0;

void check(bool cond, const char* expr, int line, const std::string& detail = {}) {
	if (!cond) {
		++gFailures;
		std::fprintf(stderr, "FAIL line %d: %s%s%s%s\n", line, expr, detail.empty() ? "" : " (", detail.c_str(),
		             detail.empty() ? "" : ")");
	}
}

#define CHECK(expr) check((expr), #expr, __LINE__)
#define CHECK_MSG(expr, msg) check((expr), #expr, __LINE__, (msg))

constexpr const char* kKit = "KITS/E52 CC0 KIT.XML";
constexpr const char* kSine = "SYNTHS/GENERATIVE/GEN Sine Sub.XML";

// ---- The Kit XML helpers.

void testKitXml() {
	const std::string xml = "<?xml version=\"1.0\"?>\n<kit a=\"1\">\n\t<soundSources>\n\t\t<sound name=\"A>B\">\n"
	                        "\t\t\t<osc1 type=\"sample\" />\n\t\t</sound>\n\t\t<!-- a comment -->\n"
	                        "\t\t<midiOutput channel=\"9\" note=\"56\"/>\n\t\t<gateOutput>\n\t\t\t<channel>1</channel>\n"
	                        "\t\t</gateOutput>\n\t</soundSources>\n\t<selectedDrumIndex>0</selectedDrumIndex>\n</kit>\n";
	edit::KitXml kit;
	std::string error;
	CHECK_MSG(edit::splitKitXml(xml, &kit, &error), error);
	CHECK(kit.drums.size() == 3);
	if (kit.drums.size() == 3) {
		CHECK(kit.drums[0].starts_with("<sound name=\"A>B\">") && kit.drums[0].ends_with("</sound>"));
		CHECK(kit.drums[1] == "<midiOutput channel=\"9\" note=\"56\"/>");
		CHECK(kit.drums[2].starts_with("<gateOutput>") && kit.drums[2].ends_with("</gateOutput>"));
		CHECK(edit::drumKind(kit.drums[0]) == "sound");
		CHECK(edit::drumKind(kit.drums[1]) == "midi");
		CHECK(edit::drumKind(kit.drums[2]) == "gate");
	}
	CHECK(kit.head.ends_with("<soundSources>"));
	CHECK(kit.tail.starts_with("</soundSources>"));
	// Joined again, split again: the same drums.
	edit::KitXml again;
	CHECK(edit::splitKitXml(edit::joinKitXml(kit), &again, &error));
	CHECK(again.drums == kit.drums && again.head == kit.head && again.tail == kit.tail);

	CHECK(!edit::splitKitXml("<kit></kit>", &kit, &error) && error == "the Kit has no <soundSources> list");
	CHECK(!edit::splitKitXml("<kit><soundSources><sound><name>x</name></soundSources></kit>", &kit, &error));

	std::string element;
	CHECK(edit::drumElement("<?xml version=\"1.0\"?>\n <sound><name>x</name></sound>\n", &element, &error));
	CHECK(element == "<sound><name>x</name></sound>");
	CHECK(edit::drumElement("<gateOutput/>", &element, &error) && element == "<gateOutput/>");
	CHECK(edit::drumElement("<synth></synth>", &element, &error));
	CHECK(!edit::drumElement("<kit><soundSources/></kit>", &element, &error) && error.starts_with("not a drum"));
	CHECK(!edit::drumElement("<sound></sound><sound></sound>", &element, &error) && error.starts_with("not a drum"));
	CHECK(!edit::drumElement("<sound><name>x</name>", &element, &error));
	CHECK(!edit::drumElement("", &element, &error));
	CHECK(edit::drumKind("<kit>").empty());

	// The selected drum's index (the writer's <selectedDrumIndex>, after </soundSources>) follows its drum.
	CHECK(edit::selectedDrumIndex(kit.tail) == 0);
	CHECK(edit::selectedDrumIndex("</soundSources>\n</kit>\n") == -1);
	const std::string moved = edit::withSelectedDrumIndex(kit.tail, 3);
	CHECK_MSG(moved == "</soundSources>\n\t<selectedDrumIndex>3</selectedDrumIndex>\n</kit>\n", moved);
	const std::string none = edit::withSelectedDrumIndex(kit.tail, -1);
	CHECK_MSG(none == "</soundSources>\n</kit>\n", none);
	CHECK(edit::withSelectedDrumIndex(none, 2) == edit::withSelectedDrumIndex(kit.tail, 2));
	CHECK(edit::withSelectedDrumIndex(none, -1) == none);
	// Adding at 1 (after drum 0) moves a selection at 1 or later on; removing it takes a selection on it away.
	CHECK(edit::selectionAfterAdd(-1, 1) == -1 && edit::selectionAfterAdd(0, 1) == 0);
	CHECK(edit::selectionAfterAdd(1, 1) == 2 && edit::selectionAfterAdd(3, 0) == 4);
	CHECK(edit::selectionAfterRemove(-1, 1) == -1 && edit::selectionAfterRemove(0, 1) == 0);
	CHECK(edit::selectionAfterRemove(1, 1) == -1 && edit::selectionAfterRemove(3, 1) == 2);
	// Moving: the moved drum's selection goes with it; the drums between shift by one.
	CHECK(edit::selectionAfterMove(3, 3, 0) == 0 && edit::selectionAfterMove(0, 3, 0) == 1);
	CHECK(edit::selectionAfterMove(2, 0, 3) == 1 && edit::selectionAfterMove(0, 0, 3) == 3);
	CHECK(edit::selectionAfterMove(1, 2, 3) == 1 && edit::selectionAfterMove(-1, 0, 3) == -1);
	for (int32_t sel = -1; sel < 4; ++sel) {
		for (int32_t f = 0; f < 4; ++f) {
			for (int32_t to = 0; to < 4; ++to) {
				CHECK(edit::selectionAfterMove(edit::selectionAfterMove(sel, f, to), to, f) == sel);
			}
		}
	}
}

// ---- The Engine.

template <typename Done>
void renderUntil(core::Engine& engine, double seconds, Done done) {
	const size_t step = core::kSampleRate / 1000; // 1 ms
	for (size_t f = 0; f < static_cast<size_t>(seconds * core::kSampleRate) && !done(); f += step) {
		engine.render(nullptr, step);
	}
}

void renderSeconds(core::Engine& engine, double seconds) {
	renderUntil(engine, seconds, [] { return false; });
}

const core::SettingValue* valueOf(const core::SoundState& s, const std::string& name) {
	for (const auto& v : s.values) {
		if (v.name == name) {
			return &v;
		}
	}
	return nullptr;
}

bool hasValuesUnder(const core::SoundState& s, const std::string& prefix) {
	return std::any_of(s.values.begin(), s.values.end(), [&](const auto& v) { return v.name.starts_with(prefix); });
}

const core::HiddenSetting* hiddenOf(const core::SoundState& s, const std::string& name) {
	for (const auto& h : s.hidden) {
		if (h.name == name) {
			return &h;
		}
	}
	return nullptr;
}

const core::SettingChange* changeOf(const core::EditResult& r, const std::string& name) {
	for (const auto& c : r.changes) {
		if (c.name == name) {
			return &c;
		}
	}
	return nullptr;
}

const core::EditError* errorOf(const core::EditResult& r, const std::string& name) {
	for (const auto& e : r.errors) {
		if (e.name == name) {
			return &e;
		}
	}
	return nullptr;
}

std::string describe(const core::EditResult& r) {
	std::string s = r.error;
	for (const auto& c : r.changes) {
		s += " " + c.name;
	}
	for (const auto& e : r.errors) {
		s += " ERR " + e.name + ": " + e.message;
	}
	return s;
}

std::string drumNames(const core::SoundState& s) {
	std::string out;
	for (const auto& d : s.drums) {
		out += (out.empty() ? "" : ",") + d.name + ":" + d.kind;
	}
	return out;
}

core::SoundState openKit(core::Engine& engine) {
	core::OpenSoundRequest r;
	r.path = kKit;
	r.name = "E52 CC0 KIT";
	r.sourcePath = kKit;
	return engine.openSound(r);
}

core::EditRequest edit1(core::SettingValue v, bool drag = true) {
	core::EditRequest r;
	r.settings.push_back(std::move(v));
	r.drag = drag;
	return r;
}

core::SettingValue num(const std::string& name, int64_t v) {
	return {name, core::EditValue::ofNumber(v)};
}

core::SettingValue txt(const std::string& name, const std::string& v) {
	return {name, core::EditValue::ofText(v)};
}

std::string written(core::Engine& engine) {
	std::string xml;
	std::string error;
	CHECK_MSG(engine.writeSound("_ENGINE/TEST KIT.XML", &xml, &error), error);
	return xml;
}

// Opening: the drums in file order, a drum's Settings under soundSources.<i>. (i counting the MIDI drum too), Kit
// FX's under the Kit file's own names, none for the MIDI drum.
void testOpen(core::Engine& engine) {
	const core::SoundState s = openKit(engine);
	CHECK_MSG(s.ok, s.error);
	CHECK(s.kind == "kit");
	CHECK_MSG(drumNames(s) == "CLAP:sound,RIDE:sound,MIDI:midi,WOOD:sound", drumNames(s));
	if (s.drums.size() == 4) {
		CHECK(s.drums[0].samplePath == "SAMPLES/DRUMS/Clap/GEN Clap 1.wav");
		CHECK(s.drums[2].samplePath.empty());
	}
	const core::SettingValue* name0 = valueOf(s, "soundSources.0.name");
	CHECK(name0 != nullptr && name0->value.isText && name0->value.text == "CLAP");
	CHECK(valueOf(s, "soundSources.3.name") != nullptr && valueOf(s, "soundSources.3.name")->value.text == "WOOD");
	CHECK(!hasValuesUnder(s, "soundSources.2."));
	CHECK(valueOf(s, "soundSources.1.defaultParams.lpfFrequency") != nullptr);
	CHECK(valueOf(s, "soundSources.0.osc1.type") != nullptr && valueOf(s, "soundSources.0.osc1.type")->value.text == "sample");
	// The Kit-row items: a drum's own.
	CHECK(valueOf(s, "soundSources.0.arpeggiator.kitArp") != nullptr);
	CHECK(valueOf(s, "soundSources.0.arpeggiator.chordType") != nullptr);
	CHECK(valueOf(s, "soundSources.0.sideChainSend") != nullptr);
	CHECK(valueOf(s, "soundSources.0.midiOutput.noteForDrum") != nullptr);
	CHECK(valueOf(s, "soundSources.0.arpeggiator.noteMode") != nullptr);
	// Kit FX: the Kit's own params by the Kit file's names; none of a Kit's values are the Song's or clip's.
	const core::SettingValue* volume = valueOf(s, "defaultParams.volume");
	CHECK(volume != nullptr && !volume->value.isText && volume->value.number == 0x3851EB64);
	CHECK(valueOf(s, "defaultParams.lpf.frequency") != nullptr);
	CHECK(valueOf(s, "modFXType") != nullptr);
	CHECK(valueOf(s, "defaultParams.arpeggiatorRate") != nullptr);
	CHECK(!hasValuesUnder(s, "song.") && !hasValuesUnder(s, "clip."));
	CHECK(!hasValuesUnder(s, "soundSources.0.song.") && !hasValuesUnder(s, "soundSources.0.clip."));
	// What only a Synth shows hides in a drum, with the catalogue's reason.
	const core::HiddenSetting* chord = hiddenOf(s, "soundSources.0.defaultParams.chordPolyphony");
	CHECK(chord != nullptr && chord->reason == "Not in a Kit drum");
	// A drum's Note mode offers the drum modes only.
	bool drumModes = false;
	for (const auto& o : s.options) {
		if (o.name == "soundSources.0.arpeggiator.noteMode") {
			drumModes = o.choices.size() == 7;
		}
	}
	CHECK(drumModes);
	// Cables are a drum's, under its names (the fixture's RIDE has velocity -> volume).
	bool drumCable = false;
	for (const auto& c : s.cables) {
		CHECK_MSG(c.cable.destination.starts_with("soundSources."), c.cable.destination);
		drumCable = drumCable
		            || (c.cable.source == "velocity" && c.cable.destination == "soundSources.1.defaultParams.volume");
	}
	CHECK(drumCable);
	CHECK(engine.soundClipIsCurrent());
}

// Edits: a drum's param, menu item and name, a Kit-row item, a Kit FX param and menu item, a drum's cable.
void testEdits(core::Engine& engine) {
	core::EditRequest r;
	r.seq = 1;
	r.drag = true;
	r.settings = {num("soundSources.1.defaultParams.lpfFrequency", 0x10000000), txt("soundSources.0.lpfMode", "12dB"),
	              txt("soundSources.3.name", "BLOCK"), num("soundSources.0.arpeggiator.chordType", 3),
	              num("defaultParams.lpf.frequency", 0x20000000), txt("modFXType", "flanger"),
	              num("soundSources.2.defaultParams.volume", 0), num("soundSources.01.name", 0),
	              txt("song.reverb.model", "0")};
	core::CableValue cable;
	cable.cable = {"lfo1", "soundSources.3.defaultParams.lpfFrequency", ""};
	cable.amount = 100000000;
	r.cables.push_back(cable);
	core::CableValue fxCable;
	fxCable.cable = {"lfo1", "defaultParams.lpf.frequency", ""};
	fxCable.amount = 100000000;
	r.cables.push_back(fxCable);
	const core::EditResult e = engine.edit(r);
	CHECK_MSG(e.ok, e.error);
	for (const char* name : {"soundSources.1.defaultParams.lpfFrequency", "soundSources.0.lpfMode", "soundSources.3.name",
	                         "soundSources.0.arpeggiator.chordType", "defaultParams.lpf.frequency", "modFXType"}) {
		CHECK_MSG(changeOf(e, name) != nullptr, std::string(name) + ":" + describe(e));
	}
	const core::SettingChange* renamed = changeOf(e, "soundSources.3.name");
	CHECK(renamed != nullptr && renamed->oldValue.text == "WOOD" && renamed->newValue.text == "BLOCK");
	CHECK_MSG(errorOf(e, "soundSources.2.defaultParams.volume") != nullptr, describe(e)); // the MIDI drum
	CHECK_MSG(errorOf(e, "soundSources.01.name") != nullptr, describe(e));
	CHECK_MSG(errorOf(e, "song.reverb.model") != nullptr, describe(e)); // a Kit tries none of §15's values
	CHECK_MSG(errorOf(e, "lfo1->defaultParams.lpf.frequency") != nullptr, describe(e)); // Kit FX has no cables
	bool made = false;
	for (const auto& c : e.cableChanges) {
		made = made
		       || (c.cable.source == "lfo1" && c.cable.destination == "soundSources.3.defaultParams.lpfFrequency"
		           && c.oldAmount == 0 && c.newAmount != 0);
	}
	CHECK_MSG(made, describe(e));
	// The errors in the edit's order.
	if (e.errors.size() >= 3) {
		CHECK(e.errors[0].name == "soundSources.2.defaultParams.volume");
		CHECK(e.errors[1].name == "soundSources.01.name");
		CHECK(e.errors[2].name == "song.reverb.model");
	}
	const core::SoundState s = engine.soundState();
	CHECK(s.drums.size() == 4 && s.drums[3].name == "BLOCK");
	core::EditValue v;
	CHECK(engine.liveSettingValue("soundSources.1.defaultParams.lpfFrequency", &v) && v.number == 0x10000000);
	CHECK(engine.liveSettingValue("defaultParams.lpf.frequency", &v) && v.number == 0x20000000);

	// An empty name is refused.
	const core::EditResult empty = engine.edit(edit1(txt("soundSources.0.name", "")));
	CHECK(errorOf(empty, "soundSources.0.name") != nullptr);
	// Another drum's name, in any case, is refused (RenameDrumUI::trySetName); the drum's own is fine.
	const core::EditResult dup = engine.edit(edit1(txt("soundSources.0.name", "ride")));
	const core::EditError* dupError = errorOf(dup, "soundSources.0.name");
	CHECK_MSG(dupError != nullptr && dupError->message.find("another drum has this name") != std::string::npos,
	          describe(dup));
	CHECK(engine.soundState().drums[0].name == "CLAP");
	const core::EditResult own = engine.edit(edit1(txt("soundSources.0.name", "clap")));
	CHECK_MSG(own.errors.empty(), describe(own));
	CHECK(engine.edit(edit1(txt("soundSources.0.name", "CLAP"))).errors.empty());
	// Hidden in a drum: refused like any hidden Setting, with the drum's reason.
	const core::EditResult hidden = engine.edit(edit1(num("soundSources.0.defaultParams.chordPolyphony", 5)));
	const core::EditError* hiddenError = errorOf(hidden, "soundSources.0.defaultParams.chordPolyphony");
	CHECK_MSG(hiddenError != nullptr && hiddenError->message.find("(Not in a Kit drum)") != std::string::npos,
	          describe(hidden));
	// A whole hidden list comes back when a drum's changes (the filter off hides its params).
	const core::EditResult off = engine.edit(edit1(txt("soundSources.1.lpfMode", "Off")));
	CHECK_MSG(off.hiddenChanged, describe(off));
	bool lpfHidden = false;
	bool otherDrum = false;
	for (const auto& h : off.hidden) {
		lpfHidden = lpfHidden || h.name == "soundSources.1.defaultParams.lpfFrequency";
		otherDrum = otherDrum || h.name.starts_with("soundSources.0.");
	}
	CHECK(lpfHidden && otherDrum);
	CHECK(engine.edit(edit1(txt("soundSources.1.lpfMode", "24dB"))).ok);
}

core::KitChangeResult remove(core::Engine& engine, int32_t index) {
	core::EditKitRequest r;
	r.op = core::EditKitRequest::Op::RemoveDrum;
	r.index = index;
	return engine.editKit(r);
}

core::KitChangeResult add(core::Engine& engine, int32_t after, const std::string* xml, bool selected = false) {
	core::EditKitRequest r;
	r.op = core::EditKitRequest::Op::AddDrum;
	r.after = after;
	r.selected = selected;
	if (xml != nullptr) {
		r.hasXml = true;
		r.xml = *xml;
	}
	return engine.editKit(r);
}

core::KitChangeResult move(core::Engine& engine, int32_t from, int32_t to) {
	core::EditKitRequest r;
	r.op = core::EditKitRequest::Op::MoveDrum;
	r.from = from;
	r.to = to;
	return engine.editKit(r);
}

// EditKit: remove gives the drum's XML and renames the drums after it; adding it back puts the Kit back as it was,
// byte for byte; moves; the firmware's new drum; the whole refusals.
void testEditKit(core::Engine& engine) {
	const std::string before = written(engine);
	const core::SoundState was = engine.soundState();

	core::KitChangeResult r = remove(engine, 0);
	CHECK_MSG(r.ok, r.error);
	CHECK(r.removedXml.size() == 1 && r.removedXml[0].starts_with("<sound") && r.removedXml[0].ends_with("</sound>"));
	CHECK(r.removedXml.size() == 1 && r.removedXml[0].find("CLAP") != std::string::npos);
	CHECK_MSG(drumNames(r.state) == "RIDE:sound,MIDI:midi,BLOCK:sound", drumNames(r.state));
	CHECK(r.state.kind == "kit" && r.state.name == "E52 CC0 KIT" && r.state.sourcePath == kKit);
	CHECK(valueOf(r.state, "soundSources.0.name") != nullptr && valueOf(r.state, "soundSources.0.name")->value.text == "RIDE");
	CHECK(!hasValuesUnder(r.state, "soundSources.1.")); // the MIDI drum is 1 now
	CHECK(!hasValuesUnder(r.state, "soundSources.3."));
	const core::SettingValue* ride = valueOf(r.state, "soundSources.0.defaultParams.lpfFrequency");
	CHECK(ride != nullptr && ride->value.number == 0x10000000); // edits survive a list change

	if (r.removedXml.size() == 1) {
		const core::KitChangeResult back = add(engine, -1, &r.removedXml[0]);
		CHECK_MSG(back.ok, back.error);
		CHECK_MSG(drumNames(back.state) == drumNames(was), drumNames(back.state));
		CHECK(back.removedXml.empty());
		CHECK_MSG(written(engine) == before, "adding the removed drum back gives the Kit it was");
		CHECK(back.state.values.size() == was.values.size());
	}

	const core::KitChangeResult moved = move(engine, 0, 3);
	CHECK_MSG(moved.ok, moved.error);
	CHECK_MSG(drumNames(moved.state) == "RIDE:sound,MIDI:midi,BLOCK:sound,CLAP:sound", drumNames(moved.state));
	const core::KitChangeResult movedBack = move(engine, 3, 0);
	CHECK(movedBack.ok && drumNames(movedBack.state) == drumNames(was));
	CHECK_MSG(written(engine) == before, "a move and its undo give the Kit it was");

	// The firmware's new drum: a sample drum with no sample, named U<n>.
	const core::KitChangeResult made = add(engine, 1, nullptr);
	CHECK_MSG(made.ok, made.error);
	CHECK(made.state.drums.size() == 5);
	if (made.state.drums.size() == 5) {
		CHECK_MSG(made.state.drums[2].name == "U1" && made.state.drums[2].kind == "sound", made.state.drums[2].name);
		CHECK(made.state.drums[2].samplePath.empty());
		CHECK(valueOf(made.state, "soundSources.2.osc1.type") != nullptr
		      && valueOf(made.state, "soundSources.2.osc1.type")->value.text == "sample");
	}
	CHECK(remove(engine, 2).ok);
	CHECK_MSG(written(engine) == before, "removing the new drum gives the Kit it was");

	// Refused as a whole; nothing changes.
	CHECK(!remove(engine, 4).ok);
	CHECK(!remove(engine, -1).ok);
	CHECK(!move(engine, 0, 4).ok);
	CHECK(!add(engine, 4, nullptr).ok);
	CHECK(!add(engine, -2, nullptr).ok);
	const std::string notADrum = "<kit><soundSources></soundSources></kit>";
	const core::KitChangeResult refused = add(engine, 0, &notADrum);
	CHECK(!refused.ok && refused.error.starts_with("not a drum"));
	CHECK_MSG(written(engine) == before, "a refused EditKit changes nothing");
}

// Notes on the editor channel (Auto, an empty Setup: every channel plays it): 36 the first drum, 37 the second.
void testNotes(core::Engine& engine) {
	CHECK(engine.editorNote(true, 36, 100));
	renderSeconds(engine, 0.05);
	CHECK_MSG(engine.kitDrumVoiceCount(0) > 0, std::to_string(engine.kitDrumVoiceCount(0)));
	CHECK_MSG(engine.kitDrumVoiceCount(1) == 0, std::to_string(engine.kitDrumVoiceCount(1)));
	engine.editorNote(false, 36, 0);
	renderUntil(engine, 10.0, [&] { return engine.soundVoiceCount() == 0; });
	CHECK(engine.editorNote(true, 37, 100));
	renderSeconds(engine, 0.05);
	CHECK_MSG(engine.kitDrumVoiceCount(1) > 0, std::to_string(engine.kitDrumVoiceCount(1)));
	CHECK_MSG(engine.kitDrumVoiceCount(0) == 0, std::to_string(engine.kitDrumVoiceCount(0)));
	engine.editorNote(false, 37, 0);
	renderUntil(engine, 10.0, [&] { return engine.soundVoiceCount() == 0; });
	// The drum after the MIDI drum plays on 39.
	CHECK(engine.editorNote(true, 39, 100));
	renderSeconds(engine, 0.05);
	CHECK_MSG(engine.kitDrumVoiceCount(3) > 0, std::to_string(engine.kitDrumVoiceCount(3)));
	engine.editorNote(false, 39, 0);
	renderUntil(engine, 10.0, [&] { return engine.soundVoiceCount() == 0; });
}

// The writer writes the Kit; that file, opened, writes the same bytes again (spec-v2 §12).
void testRewrite(core::Engine& engine) {
	const std::string first = written(engine);
	CHECK(first.find("<kit") != std::string::npos && first.ends_with("</kit>\n"));
	core::OpenSoundRequest r;
	r.xml = first;
	r.name = "again";
	const core::SoundState s = engine.openSound(r);
	CHECK_MSG(s.ok, s.error);
	CHECK_MSG(written(engine) == first, "a written Kit re-writes byte for byte");
}

// The writer's <selectedDrumIndex> in a written Kit, -1 for none.
int32_t selectedIn(const std::string& xml) {
	edit::KitXml k;
	std::string error;
	return edit::splitKitXml(xml, &k, &error) ? edit::selectedDrumIndex(k.tail) : -2;
}

// Opens the Kit the Engine writes now with <selectedDrumIndex> set to `selected` (inserted after </soundSources>) and
// gives what it writes then.
std::string openWithSelected(core::Engine& engine, const std::string& xml0, int32_t selected) {
	std::string xml = xml0;
	const size_t list = xml.find("</soundSources>");
	CHECK(list != std::string::npos);
	if (list == std::string::npos) {
		return {};
	}
	const size_t old = xml.find("<selectedDrumIndex>");
	if (old != std::string::npos) {
		xml.erase(old, xml.find("</selectedDrumIndex>") + std::strlen("</selectedDrumIndex>") - old);
	}
	xml.insert(list + std::strlen("</soundSources>"),
	           "\n\t<selectedDrumIndex>" + std::to_string(selected) + "</selectedDrumIndex>");
	core::OpenSoundRequest r;
	r.xml = xml;
	r.name = "selected";
	CHECK_MSG(engine.openSound(r).ok, "the Kit with a drum selected opens");
	return written(engine);
}

// The selected drum follows its drum through EditKit, and a remove says whether it took the selected drum, which its
// undo passes back (add_drum{selected}): each change's undo gives the Kit back byte for byte, with nothing kept in the
// Engine. Here with the last drum selected (an index past the end reads as the first drum, Kit::getDrumFromIndex).
void testSelectedDrum(core::Engine& engine) {
	const std::string plain = written(engine);
	CHECK(selectedIn(plain) == -1);
	const std::string start = openWithSelected(engine, plain, 3);
	CHECK_MSG(selectedIn(start) == 3, std::to_string(selectedIn(start)));

	// Remove a drum before it, and undo.
	core::KitChangeResult rm = remove(engine, 0);
	CHECK_MSG(rm.ok, rm.error);
	CHECK(rm.removedSelected.size() == 1 && !rm.removedSelected[0]);
	CHECK_MSG(selectedIn(written(engine)) == 2, std::to_string(selectedIn(written(engine))));
	if (rm.removedXml.size() == 1) {
		CHECK(add(engine, -1, &rm.removedXml[0]).ok);
		CHECK_MSG(written(engine) == start, "remove 0 and its undo give the Kit it was");
	}
	// Remove the selected drum: none is selected (Kit::removeDrum); its undo selects it again.
	rm = remove(engine, 3);
	CHECK_MSG(rm.ok, rm.error);
	CHECK(rm.removedSelected.size() == 1 && rm.removedSelected[0]);
	const std::string without = written(engine);
	CHECK_MSG(selectedIn(without) == -1, std::to_string(selectedIn(without)));
	if (rm.removedXml.size() == 1) {
		// Nothing is remembered: the Kit reopened from its own bytes (a Piece, a restart) undoes the same way.
		core::OpenSoundRequest again;
		again.xml = without;
		again.name = "reopened";
		CHECK(engine.openSound(again).ok);
		const core::KitChangeResult back = add(engine, 2, &rm.removedXml[0], rm.removedSelected[0]);
		CHECK_MSG(back.ok, back.error);
		CHECK_MSG(written(engine) == start, "removing the selected drum and its undo give the Kit it was");
	}
	// An add without `selected` leaves the selection with its drum; with it, the new drum is the selected one.
	const core::KitChangeResult made = add(engine, 0, nullptr, true);
	CHECK_MSG(made.ok, made.error);
	CHECK_MSG(selectedIn(written(engine)) == 1, std::to_string(selectedIn(written(engine))));
	const core::KitChangeResult unmade = remove(engine, 1);
	CHECK(unmade.ok && unmade.removedSelected.size() == 1 && unmade.removedSelected[0]);
	// Move the selected drum, and back; move another drum past it, and back.
	const std::string moves = openWithSelected(engine, start, 3);
	CHECK(move(engine, 3, 0).ok);
	CHECK_MSG(selectedIn(written(engine)) == 0, std::to_string(selectedIn(written(engine))));
	CHECK(move(engine, 0, 3).ok);
	CHECK_MSG(written(engine) == moves, "a move of the selected drum and its undo give the Kit it was");
	CHECK(move(engine, 0, 3).ok);
	CHECK_MSG(selectedIn(written(engine)) == 2, std::to_string(selectedIn(written(engine))));
	CHECK(move(engine, 3, 0).ok);
	CHECK_MSG(written(engine) == moves, "a move past the selected drum and its undo give the Kit it was");
}

// Two drums with the same bytes, the first selected: removing both and undoing each in turn gives back each state,
// because the flag travels with each remove, not with the bytes.
void testSelectedTwin(core::Engine& engine) {
	const std::string plain = written(engine);
	edit::KitXml k;
	std::string error;
	CHECK_MSG(edit::splitKitXml(plain, &k, &error), error);
	if (k.drums.size() < 2) {
		return;
	}
	// [d0, d1, d1 (a byte copy), d2, ...] with the first d1 selected.
	const core::KitChangeResult copy = add(engine, 1, &k.drums[1]);
	CHECK_MSG(copy.ok, copy.error);
	const std::string start = openWithSelected(engine, written(engine), 1);
	CHECK_MSG(selectedIn(start) == 1, std::to_string(selectedIn(start)));
	const core::KitChangeResult first = remove(engine, 1);
	CHECK(first.ok && first.removedSelected.size() == 1 && first.removedSelected[0]);
	const std::string afterFirst = written(engine);
	const core::KitChangeResult second = remove(engine, 1);
	CHECK(second.ok && second.removedSelected.size() == 1 && !second.removedSelected[0]);
	if (first.removedXml.size() == 1 && second.removedXml.size() == 1) {
		CHECK(first.removedXml[0] == second.removedXml[0]);
		CHECK(add(engine, 0, &second.removedXml[0], second.removedSelected[0]).ok);
		CHECK_MSG(written(engine) == afterFirst, "undoing the copy's remove leaves none selected");
		CHECK(add(engine, 0, &first.removedXml[0], first.removedSelected[0]).ok);
		CHECK_MSG(written(engine) == start, "undoing the selected one's remove selects drum 1 again");
	}
}

// EditKit on a Synth, or with nothing open, is refused.
void testRefusals(core::Engine& engine) {
	core::OpenSoundRequest r;
	r.path = kSine;
	r.name = "Sine";
	CHECK(engine.openSound(r).ok);
	const core::KitChangeResult synth = remove(engine, 0);
	CHECK(!synth.ok && synth.error == "the open sound isn't a Kit");
	CHECK(engine.soundState().kind == "synth");
	CHECK(engine.closeSound());
	const core::KitChangeResult none = remove(engine, 0);
	CHECK(!none.ok && none.error == core::kNoSoundOpen);
}

bool boot(core::Engine& engine, const std::string& card, const std::string& tmp) {
	core::Config cfg;
	cfg.cardFolder = card;
	cfg.cardCacheDir = tmp + "/cache";
	std::string err;
	if (!engine.boot(cfg, &err)) {
		std::fprintf(stderr, "boot failed: %s\n", err.c_str());
		return false;
	}
	return true;
}

// ---- The "shown when" states (spec-v2 §4.3) of a Kit. Prints each state the walk reaches:
//   STATE target=<kit_fx|drum> mode=<..> osc1=<..> osc2=<..> lpfMode=<..> hpfMode=<..> modFXType=<..> arpMode=<..>
//         polyphonic=<..> file1=<0|1>
//   HIDDEN <name>     (the whole Kit's list)
//   END
// Kit FX's arpMode is always off: the Kit arpeggiator's mode is the clip's, which a Kit file doesn't store and the
// Engine doesn't offer in a Kit (spec-v2 §15), so it stays at the clip's default.
void printKitState(core::Engine& engine, const char* target) {
	const core::SoundState s = engine.soundState();
	const std::string prefix = std::strcmp(target, "drum") == 0 ? "soundSources.0." : "";
	auto v = [&](const char* n) {
		const core::SettingValue* x = valueOf(s, prefix + n);
		return x == nullptr ? std::string("?") : x->value.isText ? x->value.text : std::to_string(x->value.number);
	};
	const bool drum = !prefix.empty();
	std::printf("STATE target=%s mode=%s osc1=%s osc2=%s lpfMode=%s hpfMode=%s modFXType=%s arpMode=%s "
	            "polyphonic=%s file1=%d\n",
	            target, v("mode").c_str(), v("osc1.type").c_str(), v("osc2.type").c_str(), v("lpfMode").c_str(),
	            v("hpfMode").c_str(), v("modFXType").c_str(), drum ? v("arpeggiator.arpMode").c_str() : "off",
	            v("polyphonic").c_str(), drum && !s.drums.empty() && !s.drums[0].samplePath.empty() ? 1 : 0);
	for (const auto& h : s.hidden) {
		std::printf("HIDDEN %s\n", h.name.c_str());
	}
	std::printf("END\n");
}

int runShown(const std::string& card, const std::string& tmp) {
	core::Engine engine;
	if (!boot(engine, card, tmp) || !openKit(engine).ok) {
		return 2;
	}
	auto settings = [](std::vector<core::SettingValue> values) {
		core::EditRequest r;
		r.settings = std::move(values);
		return r;
	};
	for (const char* target : {"kit_fx", "drum"}) {
		const std::string p = std::strcmp(target, "drum") == 0 ? "soundSources.0." : "";
		// One Setting at a time from both filters on and Mod-FX off.
		auto from = [&](std::vector<core::SettingValue> extra) {
			std::vector<core::SettingValue> base = {txt(p + "lpfMode", "24dB"), txt(p + "hpfMode", "HPLadder"),
			                                        txt(p + "modFXType", "none")};
			if (!p.empty()) {
				base.push_back(txt(p + "arpeggiator.arpMode", "off"));
				base.push_back(txt(p + "polyphonic", "poly"));
			}
			engine.edit(settings(std::move(base)));
			engine.edit(settings(std::move(extra)));
			printKitState(engine, target);
		};
		for (const char* m : {"12dB", "24dB", "24dBDrive", "SVF_Band", "SVF_Notch", "Off"}) {
			from({txt(p + "lpfMode", m)});
		}
		for (const char* m : {"SVF_Band", "SVF_Notch", "HPLadder", "Off"}) {
			from({txt(p + "hpfMode", m)});
		}
		for (const char* m :
		     {"none", "flanger", "chorus", "phaser", "StereoChorus", "TapeWarble", "dimension", "grainFX"}) {
			from({txt(p + "modFXType", m)});
		}
		if (!p.empty()) {
			from({txt(p + "arpeggiator.arpMode", "arp")});
			for (const char* m : {"auto", "poly", "mono", "legato"}) {
				from({txt(p + "polyphonic", m)});
			}
		}
	}
	(void)engine.closeSound();
	std::fflush(stdout);
	return 0;
}

int runEngineTests(const std::string& card, const std::string& tmp) {
	core::Engine engine;
	if (!boot(engine, card, tmp)) {
		return 2;
	}
	const uint64_t overrunsAtBoot = engine.dmaOverruns();
	testOpen(engine);
	testEdits(engine);
	testEditKit(engine);
	testNotes(engine);
	testRewrite(engine);
	testSelectedDrum(engine);
	testSelectedTwin(engine);
	testRefusals(engine);
	renderUntil(engine, 10.0, [&] { return engine.voiceCount() == 0; });
	CHECK(engine.voiceCount() == 0);
	CHECK(engine.dmaOverruns() == overrunsAtBoot);
	std::fprintf(stderr, "kit tests: %d failure(s)\n", gFailures);
	return gFailures == 0 ? 0 : 1;
}

} // namespace

int main(int argc, char** argv) {
	int status = 2;
	if (argc == 2 && std::strcmp(argv[1], "--unit-pure") == 0) {
		testKitXml();
		std::fprintf(stderr, "kit xml tests: %d failure(s)\n", gFailures);
		status = gFailures == 0 ? 0 : 1;
	}
	else if (argc == 4 && std::strcmp(argv[1], "--engine") == 0) {
		status = runEngineTests(argv[2], argv[3]);
	}
	else if (argc == 4 && std::strcmp(argv[1], "--shown") == 0) {
		status = runShown(argv[2], argv[3]);
	}
	else {
		std::fprintf(stderr, "usage: test_kit --unit-pure | --engine CARD TMP | --shown CARD TMP\n");
	}
	std::fflush(nullptr);
	std::_Exit(status);
}
