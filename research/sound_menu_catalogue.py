#!/usr/bin/env python3
"""Generate the sound-menu catalogue from the firmware source.

    python3 research/sound_menu_catalogue.py [--firmware-dir firmware] [--out research/sound-menu-catalogue.json]
    python3 research/sound_menu_catalogue.py --check     # exit 1 if the committed catalogue is stale

What it reads (all under the firmware checkout, nothing is copied into this repo):

- the menu instances and their child lists: src/deluge/gui/ui/menus.cpp and the generated
  src/deluge/gui/menu_item/generate/g_menus.inc (plus three DX7 items declared in gui/menu_item/dx/*.cpp);
- the display names: src/deluge/gui/l10n/english.json;
- the param ids: the Local/Global/Unpatched* enums in src/deluge/modulation/params/param.h;
- the patch-cable names: paramNameForFileConst() in src/deluge/modulation/params/param.cpp;
- the preset XML names: the writeParamAsAttribute() calls in Sound::writeParamsToFile (processing/sound/sound.cpp)
  and ModControllableAudio::writeParamAttributesToFile / writeParamTagsToFile;
- enum option labels: each class's getOptions() in src/deluge/gui/menu_item/**.

What is hand-kept: CLASSES below, one entry per menu-item class (what the class writes, its range and display
scaling, when it is shown). Every menu-item class the Synth tree reaches must have an entry, or the run fails.
Each entry is pinned to a sha256 of the class's header (and .cpp), so a pin move that edits a class shows up
in --check as a changed hash to re-read, never as a silently stale row.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent

# --------------------------------------------------------------------------------------------------------------
# Hand-kept class table.
#
# kind:     patched     - a patched param (ParamManager patched set; modulatable; a patch-cable destination)
#           unpatched   - an unpatched param (ParamManager unpatched set; automatable, not a cable destination)
#           cable       - a patch cable with a fixed source and destination
#           sound       - a field on Sound
#           source      - a field on Source (sources[i]) or its first sample range
#           mca         - a field on ModControllableAudio (shared with Kits, audio clips, the Song)
#           arp         - a field on ArpeggiatorSettings
#           song        - AudioEngine / Song state; NOT saved in the preset
#           clip        - InstrumentClip / NoteRow state; NOT saved in the preset
#           action      - does something (browse, record, rename); no value of its own
#           dx7         - edits the DX7 patch bytes
# display:  std50 (0..50 <-> full int32, value_scaling.cpp computeFinalValueForStandardMenuItem)
#           half50 (0..50 <-> 0..INT32_MAX, computeFinalValueForHalfPrecisionMenuItem)
#           pan25 (-25..25, shown 25L..25R, computeFinalValueForPan)
#           cents (-9600..9600 shown as semitones with 2 decimals, stored as transpose + cents)
#           cable (-5000..5000 shown -50.00..50.00, patch_cable_strength.cpp)
#           int, enum, toggle, sync (28 sync options: off, 2-bar..128th, triplets, dotted), phase (-1=off, 0..360 deg)
# shown:    when isRelevant() lets the item show in a Synth's sound menu (Kit-only items say so).
# --------------------------------------------------------------------------------------------------------------
P = "patched"
U = "unpatched"

CLASSES: dict[str, dict] = {
    # Master
    "SynthModeSelection": dict(kind="sound", field="synthMode", display="enum", xml="sound@mode", enum_fn="synthModeToString",
                               shown="both oscillators are Sine..Wavetable (not Sample, DX7 or Input)"),
    "patched_param::Integer": dict(kind=P, display="std50", shown="always"),
    "patched_param::IntegerNonFM": dict(kind=P, display="std50", shown="synthMode != FM"),
    "patched_param::Pan": dict(kind=P, display="pan25", shown="always"),
    "MasterTranspose": dict(kind="sound", param="LOCAL_PITCH_ADJUST", field="transpose, cents", display="cents", xml="sound@transpose, sound@cents",
                            shown="always", note="patching it (select) cables to LOCAL_PITCH_ADJUST"),
    "patch_cable_strength::Fixed": dict(kind="cable", display="cable", shown="always",
                                        note="the cable's source and destination are the constructor's PatchSource and param"),
    "sidechain::VolumeShortcut": dict(kind="cable", display="cable", shown="always",
                                      note="cable compressor -> volumePostReverbSend (the sidechain ducking amount)"),
    # Arpeggiator
    "arpeggiator::Mode": dict(kind="arp", field="mode", display="enum", xml="arpeggiator@arpMode (@mode is the old-format copy)", enum_fn="arpModeToString", shown="always"),
    "arpeggiator::PresetMode": dict(kind="arp", field="preset", display="enum", xml="(not written: rebuilt on load from arpMode, noteMode, octaveMode; modulation/arpeggiator.cpp:1766-1782)",
                                    shown="always", note="sets mode, octaveMode and noteMode together (updateSettingsFromCurrentPreset)"),
    "arpeggiator::ArpUnpatchedParam": dict(kind=U, display="std50", shown="always (not MIDI/CV clips or non-audio drums)"),
    "arpeggiator::Sync": dict(kind="arp", field="syncType, syncLevel", display="sync", xml="arpeggiator@syncLevel, arpeggiator@syncType", shown="always"),
    "arpeggiator::Rate": dict(kind=P, display="std50", shown="always for a Synth (not Kit affect-entire)"),
    "arpeggiator::KitRate": dict(kind=U, display="std50", shown="Kit affect-entire only"),
    "arpeggiator::Octaves": dict(kind="arp", field="numOctaves", display="int", range=[1, 8], xml="arpeggiator@numOctaves", shown="always for a Synth"),
    "arpeggiator::StepRepeat": dict(kind="arp", field="numStepRepeats", display="int", range=[1, 8], xml="arpeggiator@stepRepeat", shown="always for a Synth"),
    "arpeggiator::OctaveMode": dict(kind="arp", field="octaveMode", display="enum", xml="arpeggiator@octaveMode", enum_fn="arpOctaveModeToString", shown="always for a Synth"),
    "arpeggiator::NoteMode": dict(kind="arp", field="noteMode", display="enum", xml="arpeggiator@noteMode", enum_fn="arpNoteModeToString", shown="not a Kit row"),
    "arpeggiator::NoteModeForDrums": dict(kind="arp", field="noteMode", display="enum", xml="arpeggiator@noteMode", enum_fn="arpNoteModeToString", shown="Kit row only"),
    "arpeggiator::ChordType": dict(kind="arp", field="chordTypeIndex", display="enum", xml="arpeggiator@chordType", shown="Kit row only"),
    "arpeggiator::Rhythm": dict(kind=U, display="int", range=[0, 50], shown="always (not MIDI/CV)", note="0..kMaxPresetArpRhythm, shown as the rhythm pattern's name"),
    "arpeggiator::SequenceLength": dict(kind=U, display="std50", shown="always (not MIDI/CV)", note="rendered as a number"),
    "arpeggiator::ArpMpeVelocity": dict(kind="arp", field="mpeVelocity", display="enum", xml="arpeggiator@mpeVelocity", enum_fn="arpMpeModSourceToString", shown="always (not gate rows)"),
    "arpeggiator::IncludeInKitArp": dict(kind="arp", field="includeInKitArp", display="toggle", xml="arpeggiator@kitArp", shown="Kit row only"),
    "arpeggiator::midi_cv::Gate": dict(kind="other", shown="MIDI/CV clips and non-audio drums only"),
    "arpeggiator::midi_cv::Rhythm": dict(kind="other", shown="MIDI/CV clips and non-audio drums only"),
    "arpeggiator::midi_cv::SequenceLength": dict(kind="other", shown="MIDI/CV clips and non-audio drums only"),
    "arpeggiator::midi_cv::Rate": dict(kind="other", shown="MIDI/CV clips and non-audio drums only"),
    # Randomizer
    "randomizer::RandomizerLock": dict(kind="arp", field="randomizerLock", display="toggle", xml="arpeggiator@randomizerLock", shown="always"),
    "randomizer::RandomizerUnpatchedParam": dict(kind=U, display="std50",
                                                 shown="Velocity spread, Note and Reverse probability: always; the rest: arp on"),
    "randomizer::RandomizerSoundOnlyUnpatchedParam": dict(kind=U, display="std50", shown="arp on (not Kit affect-entire)"),
    "randomizer::RandomizerNonKitSoundUnpatchedParam": dict(kind=U, display="std50", shown="arp on, not in a Kit"),
    **{f"randomizer::midi_cv::{c}": dict(kind="other", shown="MIDI/CV clips (and MIDI drum rows) only")
       for c in ["SpreadGate", "SpreadOctave", "SpreadVelocity", "RatchetAmount", "RatchetProbability", "ChordPolyphony",
                 "ChordProbability", "NoteProbability", "SwapProbability", "BassProbability", "GlideProbability"]},
    # Compressor
    "audio_compressor::CompParam": dict(kind=U, display="half50", shown="always"),
    **{f"audio_compressor::{c}": dict(kind="mca", field=f"compressor ({c.lower()})", display="int", range=[0, 128],
                                      xml=f"audioCompressor@{x}", shown="always",
                                      note="knob position 0..128 (kMaxKnobPos), shown in ms / ratio / Hz / %")
       for c, x in [("Attack", "attack"), ("Release", "release"), ("Ratio", "ratio"), ("SideHPF", "compHPF"), ("Blend", "compBlend")]},
    # Filters
    "filter::FilterModeSelection": dict(kind="mca", field="lpfMode / hpfMode", display="enum", xml="sound@lpfMode / sound@hpfMode",
                                        enum_fn="lpfTypeToString", shown="always"),
    "filter::FilterParam": dict(kind=P, display="std50", shown="the filter's mode != Off",
                                note="the morph item is named by the mode: Drive (LP ladder), FM (HP ladder), Morph (SVF)"),
    "FilterRouting": dict(kind="mca", field="filterRoute", display="enum", xml="sound@filterRoute", enum_fn="filterRouteToString", shown="always"),
    # FX
    "eq::EqUnpatchedParam": dict(kind=U, display="std50", shown="always"),
    "delay::Amount": dict(kind=P, display="std50", shown="always"),
    "delay::PingPong": dict(kind="mca", field="delay.pingPong", display="toggle", xml="delay@pingPong", shown="always"),
    "delay::Analog": dict(kind="mca", field="delay.analog", display="enum", xml="delay@analog", shown="always"),
    "delay::Sync": dict(kind="mca", field="delay.syncType, delay.syncLevel", display="sync", xml="delay@syncLevel, delay@syncType", shown="always"),
    "reverb::Amount": dict(kind=P, display="std50", shown="always"),
    "reverb::RoomSize": dict(kind="song", field="AudioEngine::reverb room size", display="int", range=[0, 50], shown="always"),
    "reverb::Damping": dict(kind="song", field="AudioEngine::reverb damping", display="int", range=[0, 50], shown="always"),
    "reverb::Width": dict(kind="song", field="AudioEngine::reverb width", display="int", range=[0, 50], shown="always",
                          note="labelled Diffusion for the Mutable and Digital models"),
    "reverb::Model": dict(kind="song", field="AudioEngine::reverb model", display="enum", shown="always"),
    "reverb::Pan": dict(kind="song", field="AudioEngine::reverbPan", display="pan25", shown="always"),
    "reverb::HPF": dict(kind="song", field="AudioEngine::reverb HPF", display="int", range=[0, 50], shown="reverb model is Mutable or Digital"),
    "reverb::LPF": dict(kind="song", field="AudioEngine::reverb LPF", display="int", range=[0, 50], shown="reverb model is Mutable or Digital"),
    "reverb::sidechain::Volume": dict(kind="song", field="AudioEngine::reverbSidechainVolume", display="int", range=[-1, 50], shown="always", note="-1 = Auto"),
    "reverb::sidechain::Shape": dict(kind="song", field="AudioEngine::reverbSidechainShape", display="int", range=[0, 50], shown="reverb sidechain volume is not Auto"),
    "sidechain::Attack": dict(kind="mca", field="sidechain.attack (reverb variant: the song's reverb sidechain)", display="int", range=[0, 50],
                              xml="sidechain@attack", shown="always (reverb variant: reverb sidechain volume is not Auto)",
                              note="index into attackRateTable; the file stores the table value"),
    "sidechain::Release": dict(kind="mca", field="sidechain.release (reverb variant: the song's reverb sidechain)", display="int", range=[0, 50],
                               xml="sidechain@release", shown="always (reverb variant: reverb sidechain volume is not Auto)",
                               note="index into releaseRateTable; the file stores the table value"),
    "sidechain::Sync": dict(kind="mca", field="sidechain.syncType, syncLevel", display="sync", xml="sidechain@syncLevel, sidechain@syncType",
                            shown="always (reverb variant: reverb sidechain volume is not Auto)", note="10 options: off and the even levels"),
    "sidechain::Shape": dict(kind=U, display="std50", shown="always"),
    "sidechain::Send": dict(kind="sound", field="sideChainSendLevel", display="int", range=[0, 50], xml="sound@sideChainSend", shown="Kit only"),
    "stutter::Rate": dict(kind=U, param="UNPATCHED_STUTTER_RATE", display="std50", shown="always", note="shown as a note length when Quantize is on"),
    "stutter::StutterDirection": dict(kind="mca", field="stutterConfig.reversed, pingPong (useSongStutter)", display="enum",
                                      xml="stutter@reverse, stutter@pingPong", shown="always"),
    "stutter::QuantizedStutter": dict(kind="mca", field="stutterConfig.quantized", display="toggle", xml="stutter@quantized",
                                      shown="not using the song's stutter"),
    "mod_fx::Type": dict(kind="mca", field="modFXType_", display="enum", xml="sound@modFXType", enum_fn="fxTypeToString", shown="always"),
    "mod_fx::Depth_Patched": dict(kind=P, display="std50", shown="mod FX is Chorus, Stereo chorus, Grain, Phaser, Warble or Dimension"),
    "mod_fx::Rate": dict(kind=P, display="std50", shown="mod FX != None"),
    "mod_fx::Feedback": dict(kind=U, display="std50", shown="mod FX is Flanger, Phaser, Grain or Warble"),
    "mod_fx::Offset": dict(kind=U, display="std50", shown="mod FX is Chorus, Stereo chorus, Grain, Warble or Dimension"),
    "fx::Clipping": dict(kind="mca", field="clippingAmount", display="int", range=[0, 15], xml="sound@clippingAmount", shown="always", note="0 = Off"),
    "UnpatchedParam": dict(kind=U, display="std50", shown="always"),
    # Oscillators
    "osc::Type": dict(kind="source", field="sources[i].oscType", display="enum", xml="oscN@type", enum_fn="oscTypeToString",
                      shown="synthMode != FM",
                      note="Ringmod offers Sine..Wavetable only; else also Sample, DX7 and Input (L/R/stereo when an input is plugged in). DX7 opens the DX7 menu."),
    "FileSelector": dict(kind="action", field="sources[i] sample/wavetable file", xml="oscN@fileName (or sampleRanges)",
                         shown="Subtractive; or Ringmod with a Wavetable osc"),
    "sample::Transpose": dict(kind="source", field="sources[i].transpose, cents (a Sample: the selected range's transpose, cents)",
                              display="cents", xml="oscN@transpose, oscN@cents", shown="always; a Sample or Wavetable needs a file loaded",
                              note="patching it (select) cables to LOCAL_OSC_x_PITCH_ADJUST"),
    "osc::source::WaveIndex": dict(kind=P, display="std50", shown="not FM; Wavetable with a file loaded"),
    "osc::PulseWidth": dict(kind=P, display="half50", shown="not FM; not Sample or Input; a Wavetable needs a file"),
    "osc::source::Feedback": dict(kind=P, display="std50", shown="FM, or the oscillator is DX7"),
    "osc::RetriggerPhase": dict(kind="sound", field="oscRetriggerPhase[i] / modulatorRetriggerPhase[i]", display="phase", range=[-1, 360],
                                xml="oscN@retrigPhase / modulatorN@retrigPhase",
                                shown="oscillator: not a Sample unless FM; a Wavetable needs a file. Modulator: FM only"),
    "sample::Reverse": dict(kind="source", field="sources[i].sampleControls.reversed", display="toggle", xml="oscN@reversed",
                            shown="Subtractive, a Sample with a file loaded"),
    "sample::Repeat": dict(kind="source", field="sources[i].repeatMode", display="enum", xml="oscN@loopMode",
                           shown="Subtractive, a Sample with a file loaded", note="Cut, Once, Loop, Stretch; stored as 0..3"),
    "sample::TimeStretch": dict(kind="source", field="sources[i].timeStretchAmount", display="int", range=[-48, 48], xml="oscN@timeStretchAmount",
                                shown="Subtractive, a Sample with a file loaded"),
    "sample::PitchSpeed": dict(kind="source", field="sources[i].sampleControls.pitchAndSpeedAreIndependent", display="enum",
                               xml="oscN@timeStretchEnable", shown="Subtractive, a Sample with a file loaded"),
    "sample::Interpolation": dict(kind="source", field="sources[i].sampleControls.interpolationMode", display="enum",
                                  xml="oscN@linearInterpolation", shown="Subtractive, a Sample with a file loaded, or an Input"),
    "sample::Start": dict(kind="source", field="sample range start/loop points (waveform editor)",
                          xml="oscN zone@startSamplePos, @startLoopPos", shown="Subtractive, a Sample with a file loaded"),
    "sample::End": dict(kind="source", field="sample range end/loop points (waveform editor)",
                        xml="oscN zone@endSamplePos, @endLoopPos", shown="Subtractive, a Sample with a file loaded"),
    "modulator::Transpose": dict(kind="sound", field="modulatorTranspose[i], modulatorCents[i]", display="cents",
                                 xml="modulatorN@transpose, modulatorN@cents", shown="FM only",
                                 note="patching it (select) cables to LOCAL_MODULATOR_x_PITCH_ADJUST"),
    "source::patched_param::ModulatorFeedback": dict(kind=P, display="std50", shown="FM only"),
    "source::patched_param::ModulatorLevel": dict(kind=P, display="std50", shown="FM only"),
    "modulator::Destination": dict(kind="sound", field="modulator1ToModulator0", display="enum", xml="modulator2@toModulator1", shown="FM only",
                                   note="Carriers, or Modulator 1"),
    "osc::source::Volume": dict(kind=P, display="std50", shown="synthMode != Ringmod"),
    "osc::Sync": dict(kind="sound", field="oscillatorSync", display="toggle", xml="osc2@oscillatorSync", shown="not FM, and neither oscillator is a Sample"),
    # Envelopes, LFOs
    "envelope::Segment": dict(kind=P, display="std50", shown="always"),
    "lfo::Type": dict(kind="sound", field="lfoConfig[n].waveType", display="enum", xml="lfoN@type", enum_fn="lfoTypeToString", shown="always"),
    "lfo::Sync": dict(kind="sound", field="lfoConfig[n].syncType, syncLevel", display="sync", xml="lfoN@syncLevel, lfoN@syncType", shown="always"),
    # Voice
    "voice::Priority": dict(kind="sound", field="voicePriority", display="enum", xml="sound@voicePriority", shown="always", note="Low, Medium, High; stored 0..2"),
    "voice::PolyphonyType": dict(kind="sound", field="polyphonic", display="enum", xml="sound@polyphonic", enum_fn="polyphonyModeToString",
                                 shown="always", note="Choke is offered in Kits only"),
    "voice::VoiceCount": dict(kind="sound", field="maxVoiceCount", display="int", range=[0, 16], xml="sound@maxVoices",
                              shown="polyphony is Polyphonic", note="0 = Off, stored as 127"),
    "voice::Portamento": dict(kind=U, param="UNPATCHED_PORTAMENTO", display="std50", shown="always"),
    "unison::CountToStereoSpread": dict(kind="sound", field="numUnison", display="int", range=[1, 8], xml="unison@num", shown="always"),
    "unison::Detune": dict(kind="sound", field="unisonDetune", display="int", range=[0, 50], xml="unison@detune", shown="always"),
    "unison::StereoSpread": dict(kind="sound", field="unisonStereoSpread", display="int", range=[0, 50], xml="unison@spread", shown="always"),
    # Bend, mod matrix, misc
    "bend_range::Main": dict(kind="clip", field="ExpressionParamSet.bendRanges[MAIN]", display="int", range=[0, 96], shown="always",
                             note="saved with the clip (song), not in the preset"),
    "bend_range::PerFinger": dict(kind="clip", field="ExpressionParamSet.bendRanges[FINGER_LEVEL]", display="int", range=[0, 96],
                                  shown="inside Bend range for a Synth; at the root for a Kit row", note="saved with the clip (song), not in the preset"),
    "PatchCables": dict(kind="cable", display="cable", shown="always", note="lists the sound's existing cables; each opens its strength and polarity"),
    "sequence::Direction": dict(kind="clip", field="InstrumentClip / NoteRow sequenceDirectionMode", display="enum", shown="always",
                                note="a clip setting, not in the preset"),
    "midi::sound::OutputMidiChannel": dict(kind="sound", field="outputMidiChannel", display="int", range=[0, 16], xml="midiOutput@channel", shown="always", note="0 = Off"),
    "midi::sound::OutputMidiNoteForDrum": dict(kind="sound", field="outputMidiNoteForDrum", display="int", range=[0, 127], xml="midiOutput@noteForDrum", shown="Kit row only"),
    # Actions
    "menu_item::EditName": dict(kind="action", field="the output's or clip's name", shown="always"),
    "osc::AudioRecorder": dict(kind="action", field="records audio into sources[i]", shown="synthMode == Subtractive"),
    "DxBrowseMenu": dict(kind="dx7", field="loads a .syx voice into sources[i].dxPatch", shown="oscillator type DX7"),
    "DxGlobalParams": dict(kind="dx7", field="sources[i].dxPatch->params[0..155]", xml="oscN@dx7patch (156 bytes, hex)", shown="oscillator type DX7"),
    "DxEngineSelect": dict(kind="dx7", field="dxPatch->engineMode", display="enum", xml="oscN@dx7enginemode", shown="oscillator type DX7",
                           note="auto, modern, vintage"),
}

CONTAINER_CLASSES = {
    "Submenu", "menu_item::Submenu", "HorizontalMenu", "HorizontalMenuGroup", "submenu::ActualSource", "submenu::Modulator",
    "submenu::Bend", "submenu::ModFxHorizontalMenu", "submenu::ArpMpeSubmenu", "eq::EqMenu", "envelope::EnvelopeMenu",
    "submenu::PolyMonoConversion", "midi::device_definition::DeviceDefinitionSubmenu",
}
CONTAINER_SHOWN = {
    "submenu::Modulator": "FM only",
    "submenu::Bend": "Synth, MIDI and CV only (not Kit rows)",
    "submenu::ArpMpeSubmenu": "not gate rows or Kit affect-entire",
}

# Items declared outside menus.cpp / g_menus.inc.
EXTRA_DECLS = {
    "dxBrowseMenu": ("DxBrowseMenu", "src/deluge/gui/menu_item/dx/browse.cpp"),
    "dxGlobalParams": ("DxGlobalParams", "src/deluge/gui/menu_item/dx/global_params.cpp"),
    "dxEngineSelect": ("DxEngineSelect", "src/deluge/gui/menu_item/dx/engine_select.cpp"),
}
# Navigation that isn't a child list: choosing DX7 as the oscillator type opens dxMenu (osc/type.h selectButtonPress).
EXTRA_CHILDREN = {"osc0TypeMenu": ["dxMenu"], "osc1TypeMenu": ["dxMenu"]}
# Classes whose constructor's last integer is a source / envelope / modulator index added to the param id.
OFFSET_CLASSES = {
    "osc::source::Volume", "osc::source::WaveIndex", "osc::source::Feedback", "osc::PulseWidth", "sample::Transpose",
    "modulator::Transpose", "source::patched_param::ModulatorFeedback", "source::patched_param::ModulatorLevel",
    "envelope::Segment",
}

ROOTS = {"synth": "soundEditorRootMenu", "kit_row": "soundEditorRootMenuDrum", "kit_fx": "soundEditorRootMenuKitGlobalFX"}


# --------------------------------------------------------------------------------------------------------------
def strip_comments(text: str) -> str:
    """Blank comments and string contents' comment-like bits, keeping offsets and newlines."""
    out = []
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            out.append(" " * (j - i))
            i = j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append(re.sub(r"[^\n]", " ", text[i:j]))
            i = j
        else:
            out.append(c)
            i += 1
    return "".join(out)


def balanced(text: str, start: int, open_c="{", close_c="}") -> int:
    """Index just past the bracket matching text[start]."""
    depth = 0
    for k in range(start, len(text)):
        if text[k] == open_c:
            depth += 1
        elif text[k] == close_c:
            depth -= 1
            if depth == 0:
                return k + 1
    raise ValueError("unbalanced")


DECL_RE = re.compile(
    r"^[ \t]*(?:PLACE_SDRAM_\w+\s+)?(?:const\s+)?(?P<cls>[A-Za-z_][\w:]*(?:<[^;{}>]*>)?)\s+(?P<var>[A-Za-z_][\w:]*)\s*(?:=\s*)?\{",
    re.M)
SKIP_CLS = {"return", "else", "namespace", "class", "struct", "enum", "switch", "if", "for", "while", "case", "using"}


def parse_decls(fw: Path, rel: str) -> dict[str, dict]:
    text = strip_comments((fw / rel).read_text())
    decls = {}
    for m in DECL_RE.finditer(text):
        cls, var = m.group("cls"), m.group("var")
        if cls in SKIP_CLS:
            continue
        brace = m.end() - 1
        try:
            end = balanced(text, brace)
        except ValueError:
            continue
        args = text[brace + 1:end - 1]
        short = var.split("::")[-1]
        decls[short] = dict(cls=cls, var=short, args=" ".join(args.split()), file=rel, line=text.count("\n", 0, m.start()) + 1)
    return decls


def parse_enum(text: str, name: str, values: dict[str, int]) -> list[str]:
    m = re.search(r"enum\s+(?:class\s+)?" + name + r"\b[^{]*\{", text)
    body = text[m.end():balanced(text, m.end() - 1) - 1]
    names, prev = [], -1
    for entry in body.split(","):
        entry = entry.strip()
        if not entry:
            continue
        if "=" in entry:
            k, v = (s.strip() for s in entry.split("=", 1))
            v = v.replace("util::to_underlying", "").strip("() ")
            val = int(v) if re.fullmatch(r"-?\d+", v) else values[v]
        else:
            k, val = entry, prev + 1
        values[k] = val
        names.append(k)
        prev = val
    return names


def parse_to_string(text: str, fn: str) -> dict[str, str]:
    m = re.search(r"char const\s*\*\s*" + fn + r"\s*\([^)]*\)\s*\{", text)
    if not m:
        return {}
    body = text[m.end():balanced(text, m.end() - 1) - 1]
    mm = re.search(r"return\s+[\w:]*?(\w+)\s*\(\s*\w+\s*\)\s*;", body)
    if mm and "case" not in body:  # e.g. `return deluge::dsp::filter::filterMap(mode);` -> an EnumStringMap table
        mt = re.search(r"EnumStringMap<[^>]*>\s*" + mm.group(1) + r"\s*\(", text)
        if mt:
            table = text[mt.end():balanced(text, mt.end() - 1, "(", ")")]
            return {k.split("::")[-1]: v for k, v in re.findall(r"\{\s*([\w:]+)\s*,\s*\"([^\"]*)\"\s*\}", table)}
    out, pending = {}, []
    for tok in re.finditer(r"case\s+([\w:]+)\s*:|default\s*:|return\s+\"([^\"]*)\"", body):
        if tok.group(1):
            pending.append(tok.group(1).split("::")[-1])
        elif tok.group(0).startswith("default"):
            pending.append("(default)")
        else:
            for p in pending:
                out[p] = tok.group(2)
            pending = []
    return out


def find_class_files(fw: Path, cls: str) -> list[str]:
    """Header (and .cpp) that defines a menu-item class, picked by namespace path."""
    name = cls.split("::")[-1]
    ns = [p for p in cls.split("::")[:-1] if p not in ("menu_item",)]
    root = fw / "src/deluge/gui/menu_item"
    pat = re.compile(r"\bclass\s+" + re.escape(name) + r"\b[^;{]*\{")
    cands = [p for p in root.rglob("*.h") if pat.search(p.read_text(errors="replace"))]
    if len(cands) > 1:
        want = "/".join(ns)
        scored = [p for p in cands if str(p.parent.relative_to(root)).endswith(want)] if want else \
                 [p for p in cands if p.parent == root]
        cands = scored or cands
    files = []
    for h in sorted(cands)[:1]:
        files.append(str(h.relative_to(fw)))
        cpp = h.with_suffix(".cpp")
        if cpp.exists():
            files.append(str(cpp.relative_to(fw)))
    return files


def sha(fw: Path, files: list[str]) -> str:
    h = hashlib.sha256()
    for f in files:
        h.update((fw / f).read_bytes())
    return h.hexdigest()[:16]


def drop_short_ternaries(body: str) -> str:
    """`shortOpt ? A : B` and `optType == OptType::SHORT ? A : B` -> `B` (A may contain `::` and commas)."""
    cond = re.compile(r"\(?\s*(?:shortOpt|optType\s*==\s*OptType::SHORT)\s*\)?\s*\?")
    while (m := cond.search(body)):
        k, depth = m.end(), 0
        while k < len(body):
            ch = body[k]
            if ch in "([{":
                depth += 1
            elif ch in ")]}":
                depth -= 1
            elif ch == ":" and depth == 0 and body[k - 1] != ":" and body[k + 1] != ":":
                break
            k += 1
        body = body[:m.start()] + body[k + 1:]
    return body


def options_from_header(fw: Path, files: list[str], strings: dict[str, str]) -> list[list[str]] | None:
    """The getOptions() labels, as one list per `return {...}` block (later push/emplace_back appended)."""
    for f in files:
        text = strip_comments((fw / f).read_text())
        m = re.search(r"getOptions\s*\([^)]*\)\s*(?:override\s*)?(?:final\s*)?\{", text)
        if not m:
            continue
        body = text[m.end():balanced(text, m.end() - 1) - 1]
        # Long labels only: drop SHORT branches and take the else side of `short ? A : B`.
        body = re.sub(r"if\s*\(\s*(?:shortOpt|optType\s*==\s*OptType::SHORT)\s*\)\s*\{", "if_short{", body)
        while "if_short{" in body:
            i = body.index("if_short{")
            j = balanced(body, i + len("if_short"))
            body = body[:i] + body[j:]
        body = drop_short_ternaries(body)
        blocks, cur = [], None
        for tok in re.finditer(r"return\s*\{|return\s+\w+|(?:emplace_back|push_back)\s*\(|(STRING_FOR_\w+)", body):
            t = tok.group(0)
            if t.startswith("return"):
                cur = []
                blocks.append(cur)
            elif t.startswith(("emplace_back", "push_back")):
                if cur is None:
                    cur = []
                    blocks.append(cur)
            elif cur is not None or not blocks:
                if cur is None:
                    cur = []
                    blocks.append(cur)
                cur.append(strings.get(t, t))
        return [b for b in blocks if b] or None
    return None


# --------------------------------------------------------------------------------------------------------------
def build(fw: Path) -> dict:
    strings = json.loads((fw / "src/deluge/gui/l10n/english.json").read_text())["strings"]
    decls = {}
    for rel in ["src/deluge/gui/ui/menus.cpp", "src/deluge/gui/menu_item/generate/g_menus.inc"]:
        decls.update(parse_decls(fw, rel))
    for var, (cls, rel) in EXTRA_DECLS.items():
        text = (fw / rel).read_text()
        m = re.search(re.escape(cls) + r"\s+" + var + r"\s*\{([^}]*)\}", text)
        decls[var] = dict(cls=cls, var=var, args=m.group(1) if m else "", file=rel, line=text[:m.start()].count("\n") + 1 if m else 0)

    # Param ids.
    ptext = strip_comments((fw / "src/deluge/modulation/params/param.h").read_text())
    pvals: dict[str, int] = {}
    local = parse_enum(ptext, "Local", pvals)
    glob = parse_enum(ptext, "Global", pvals)
    ushared = parse_enum(ptext, "UnpatchedShared", pvals)
    usound = parse_enum(ptext, "UnpatchedSound", pvals)
    patched_by_id = {pvals[n]: n for n in local + glob if not n.startswith(("FIRST_", "LOCAL_LAST", "GLOBAL_NONE"))}
    unpatched_names = [n for n in ushared + usound if not n.startswith("UNPATCHED_FIRST") and n not in ("UNPATCHED_LAST_ARP_PARAM", "UNPATCHED_NUM_SHARED", "UNPATCHED_SOUND_MAX_NUM")]

    # Cable names (paramNameForFileConst) and preset XML names (writeParamAsAttribute).
    pcpp = strip_comments((fw / "src/deluge/modulation/params/param.cpp").read_text())
    m = re.search(r"paramNameForFileConst\s*\([^)]*\)\s*\{", pcpp)
    body = pcpp[m.end():balanced(pcpp, m.end() - 1)]
    cable_name = {}
    for mm in re.finditer(r"case\s+(\w+)\s*:((?:(?!case\s).)*?)return\s+\"(\w+)\"", body, re.S):
        cable_name.setdefault(mm.group(1), mm.group(3))
    xml_name: dict[str, str] = {}
    for rel, fns in [("src/deluge/processing/sound/sound.cpp", ["Sound::writeParamsToFile"]),
                     ("src/deluge/model/mod_controllable/mod_controllable_audio.cpp",
                      ["ModControllableAudio::writeParamAttributesToFile", "ModControllableAudio::writeParamTagsToFile"])]:
        text = strip_comments((fw / rel).read_text())
        for fn in fns:
            m = re.search(r"void\s+" + re.escape(fn) + r"\s*\([^)]*\)\s*\{", text)
            body = text[m.end():balanced(text, m.end() - 1)]
            tag = "defaultParams"
            for mm in re.finditer(r"writeOpeningTagBeginning\(\"(\w+)\"|writeParamAsAttribute\(\s*writer\s*,\s*\"(\w+)\"\s*,\s*params::(\w+)", body):
                if mm.group(1):
                    tag = mm.group(1)
                else:
                    xml_name.setdefault(mm.group(3), f"{tag}@{mm.group(2)}")

    # Enum stored values.
    ftext = strip_comments((fw / "src/deluge/util/functions.cpp").read_text()) + \
        strip_comments((fw / "src/deluge/model/mod_controllable/filters/filter_config.cpp").read_text())
    enum_fns = {c["enum_fn"] for c in CLASSES.values() if c.get("enum_fn")}
    stored = {fn: parse_to_string(ftext, fn) for fn in sorted(enum_fns)}

    # Patch sources.
    dtext = strip_comments((fw / "src/definitions_cxx.hpp").read_text())
    svals: dict[str, int] = {}
    sources = [s for s in parse_enum(dtext, "PatchSource", svals) if s not in ("NONE", "SOON", "NOT_AVAILABLE")]
    src_names = parse_to_string(ftext, "sourceToString")

    class_files: dict[str, list[str]] = {}
    missing: set[str] = set()

    def walk(var: str, path: list[str], seen: set[str], out: list[dict], enforce: bool, depth=0):
        d = decls.get(var)
        if d is None:
            out.append(dict(var=var, path=" > ".join(path + [var]), cls="?", note="declaration not found"))
            return
        args = d["args"]
        toks = re.findall(r"STRING_FOR_\w+", args)
        name = strings.get(toks[0], toks[0]) if toks else var
        if "*" in name:
            idx = re.findall(r"(?<![\w.])(\d)(?![\w.])", args)
            if idx:
                name = name.replace("*", str(int(idx[-1]) + 1))
        here = path + [name]
        refs = re.findall(r"&([\w:]+)", args)
        arr = [a for a in re.findall(r"\b(child\d+|dxMenuItems)\b", args)]
        for a in arr:
            refs += re.findall(r"&([\w:]+)", decls[a]["args"])
        refs = [r.split("::")[-1] for r in refs]
        refs += EXTRA_CHILDREN.get(var, [])
        cls = d["cls"]
        if cls in CONTAINER_CLASSES or (refs and cls not in CLASSES):
            node = dict(var=var, path=" > ".join(here), cls=cls, container=True,
                        shown=CONTAINER_SHOWN.get(cls, "always"), decl=f"{d['file']}:{d['line']}")
            out.append(node)
            if var in seen:
                return
            for r in refs:
                walk(r, here, seen | {var}, out, enforce, depth + 1)
            return
        item = dict(var=var, path=" > ".join(here), name=name, cls=cls, decl=f"{d['file']}:{d['line']}")
        spec = CLASSES.get(cls)
        if spec is None:
            if enforce:
                missing.add(cls)
            spec = {}
        files = class_files.setdefault(cls, find_class_files(fw, cls) if cls not in EXTRA_DECLS else [])
        item.update({k: v for k, v in spec.items() if k not in ("enum_fn", "param")})
        pm = re.findall(r"params::(\w+)", args) or ([spec["param"]] if spec.get("param") else [])
        if pm:
            pname = pm[0]
            ints = re.findall(r"(?<![\w.])(\d+)(?![\w.])", args)
            off = int(ints[-1]) if cls in OFFSET_CLASSES and ints else 0
            if pname in pvals and pvals[pname] < len(patched_by_id) + 1 and pname.startswith(("LOCAL_", "GLOBAL_")):
                pid = pvals[pname] + off
                pname = patched_by_id.get(pid, pname)
                item["param"] = dict(set="patched", id=pname, cable_name=cable_name.get(pname),
                                     xml=xml_name.get(pname), cable_destination=True)
            else:
                item["param"] = dict(set="unpatched", id=pname, xml=xml_name.get(pname))
        src = re.findall(r"PatchSource::(\w+)", args)
        if "param" in item and item.get("kind") not in (P, U, None):
            # The value lives elsewhere (a field, or a cable); the param is what select/patching targets.
            item["patch_target"] = item.pop("param")
            item["patch_target"].pop("xml", None)
        if src and "patch_target" in item:
            dest = item.pop("patch_target")
            item["cable"] = dict(source=src_names.get(src[0], src[0]), destination=dest.get("cable_name"), destination_param=dest["id"],
                                 xml=f'patchCables/patchCable source="{src_names.get(src[0])}" destination="{dest.get("cable_name")}" amount=...')
        lfo = re.findall(r"LFO(\d)_ID", args)
        if lfo:
            item["lfo"] = int(lfo[0])
        opts = options_from_header(fw, files, strings) if spec.get("display") == "enum" or "Selection" in cls else None
        if opts:
            item["options"] = opts
        if spec.get("enum_fn"):
            item["stored_values"] = stored.get(spec["enum_fn"])
        if files:
            item["class_src"] = files[0]
        out.append(item)
        for r in EXTRA_CHILDREN.get(var, []):
            walk(r, here + ["(DX7)"], seen | {var}, out, enforce, depth + 1)

    trees = {}
    for key, root in ROOTS.items():
        out: list[dict] = []
        walk(root, [], set(), out, enforce=(key == "synth"))
        trees[key] = out
    if missing:
        raise SystemExit("CLASSES has no entry for: " + ", ".join(sorted(missing)) +
                         "\nRead each class under src/deluge/gui/menu_item and add it to CLASSES.")

    used = {i["cls"] for t in ("synth",) for i in trees[t] if not i.get("container")}
    class_hashes = {c: dict(files=class_files.get(c, []), sha256=sha(fw, class_files.get(c, [])))
                    for c in sorted(used) if class_files.get(c)}
    for var, (cls, rel) in EXTRA_DECLS.items():
        class_hashes[cls] = dict(files=[rel], sha256=sha(fw, [rel]))
    inputs = ["src/deluge/gui/ui/menus.cpp", "src/deluge/gui/menu_item/generate/g_menus.inc",
              "src/deluge/modulation/params/param.h", "src/deluge/modulation/params/param.cpp",
              "src/deluge/processing/sound/sound.cpp", "src/deluge/model/mod_controllable/mod_controllable_audio.cpp",
              "src/deluge/gui/l10n/english.json", "src/definitions_cxx.hpp", "src/deluge/util/functions.cpp"]

    patched = []
    for pid in sorted(patched_by_id):
        n = patched_by_id[pid]
        items = [i["var"] for i in trees["synth"]
                 if n in (i.get("param", {}).get("id"), i.get("patch_target", {}).get("id"), i.get("cable", {}).get("destination_param"))]
        patched.append(dict(id=n, index=pid, scope="local (per voice)" if n.startswith("LOCAL_") else "global (per sound)",
                            cable_name=cable_name.get(n), xml=xml_name.get(n), menu_items=sorted(set(items))))
    unpatched = []
    for n in unpatched_names:
        items = [i["var"] for i in trees["synth"] if i.get("param", {}).get("id") == n]
        unpatched.append(dict(id=n, xml=xml_name.get(n), menu_items=sorted(set(items))))

    try:
        commit = subprocess.run(["git", "-C", str(fw), "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    except OSError:
        commit = ""
    leaves = [i for i in trees["synth"] if not i.get("container")]
    return dict(
        about="Deluge sound-menu catalogue, generated by research/sound_menu_catalogue.py; see research/sound-menu-catalogue.md",
        firmware_commit=commit,
        input_hashes={f: sha(fw, [f]) for f in inputs},
        counts=dict(synth_items=len(leaves), synth_unique_items=len({i['var'] for i in leaves}),
                    synth_containers=len([i for i in trees["synth"] if i.get("container")]),
                    by_kind={k: len({i["var"] for i in leaves if i.get("kind") == k}) for k in
                             sorted({i.get("kind", "?") for i in leaves})},
                    patched_params=len(patched), unpatched_sound_params=len(unpatched), patch_sources=len(sources)),
        patch_sources=[dict(id=s, xml=src_names.get(s), scope="global" if svals[s] < svals["ENVELOPE_0"] else "local")
                       for s in sources],
        patched_params=patched,
        unpatched_params=unpatched,
        synth_menu=trees["synth"],
        kit_row_menu_vars=[i["var"] for i in trees["kit_row"]],
        kit_fx_menu=[{k: i.get(k) for k in ("var", "path", "cls", "param", "container") if i.get(k) is not None}
                     for i in trees["kit_fx"]],
        class_hashes=class_hashes,
    )


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--firmware-dir", default=str(REPO / "firmware"))
    ap.add_argument("--out", default=str(REPO / "research/sound-menu-catalogue.json"))
    ap.add_argument("--check", action="store_true", help="fail if --out differs from a fresh run")
    a = ap.parse_args()
    cat = build(Path(a.firmware_dir))
    text = json.dumps(cat, indent=1, ensure_ascii=False) + "\n"
    out = Path(a.out)
    if a.check:
        old = json.loads(out.read_text()) if out.exists() else {}
        if old == cat:
            print("catalogue is current")
            return 0
        for c, h in cat["class_hashes"].items():
            if old.get("class_hashes", {}).get(c, {}).get("sha256") != h["sha256"]:
                print(f"changed class: {c} ({', '.join(h['files'])}) - re-read it and update CLASSES")
        for f, h in cat["input_hashes"].items():
            if old.get("input_hashes", {}).get(f) != h:
                print(f"changed input: {f}")
        print("catalogue is stale: rerun without --check and review the diff")
        return 1
    out.write_text(text)
    print(f"wrote {out} ({cat['counts']['synth_unique_items']} synth items)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
