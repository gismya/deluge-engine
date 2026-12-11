# Editor thesaurus

A reader's guide to every word and control in the deluge-engine Editor, for someone learning sound design on the Deluge. Read it top to bottom once, then come back to look things up.

It follows the Editor's module list: Sources, Filters, Modulation, Play, FX, Output, then the Not saved group. After that come the option lists for synth modes, oscillator types, filter modes, LFO shapes and Mod-FX types, then the patching words and the app's own words. The last section lists what I couldn't confirm.

The same entries, with search and diagrams, are on one page you can open from disk: `docs/thesaurus/index.html`. `tools/build_thesaurus.py` builds it from this file, so edit here and run it.

Each entry starts with the name exactly as the Editor shows it. The line under it gives the catalogue key or keys, so the app can map the entry to its rows later. A key with `->` in it is a patch cable written as `source->destination`.

Everything here comes from the firmware at the pin this repo uses, `firmware/` at `fc5aa8f`, from the settings catalogue in `catalogue/sound-menu.json`, and from the community firmware's own docs under `firmware/docs/` and `firmware/website/`. Where the firmware's docs and its code disagree, the code wins and the entry says so.

## How to read a value

Most continuous Settings show 0 to 50, as on the Deluge. The number is a knob position, not a unit: 25 on Attack is not 25 ms. Where the Deluge shows a real unit, the entry says so.

- Pan shows −25 to +25, left to right.
- Transpose shows −96 to +96 semitones, and its Cents row −50 to +49.
- A patch cable's amount shows −50.00 to +50.00. Setting it to 0 deletes the cable.
- Retrigger phase shows Off or 0 to 360 degrees.
- A Sync shows Off or a note length. The labels read like `16th-notes`, `8th-tplts` for triplets and `4th-dtted` for dotted notes. In this version the app shows no name for lengths longer than one bar, because the firmware's label code misbehaves there. That's Engine issue #217. The stored value is still right.

A Setting the sound doesn't use right now leaves its module. The module then ends with "Hidden in" and the reason. See Show hidden near the end.

## Sources

### Synth mode

#### Synth Mode

`mode`

Also called: synth engine, synthesis type, algorithm.

Picks how the two oscillators make sound. Subtractive mixes them and sends the mix through the filters. FM turns both oscillators into sine carriers and adds two sine modulators that bend their pitch at audio rate. Ringmod multiplies oscillator 1 by oscillator 2.

- Options: Subtractive, Fm, Ringmod. Each has its own entry under Synth modes below.
- Shown only when both oscillators are one of Sine, Triangle, Square, Analog square, Saw, Analog saw or Wavetable. A Sample, DX7 or Input oscillator fixes the mode.
- Changing it stops the notes that are sounding.
- Try: two saws in Subtractive with oscillator 2 at +7 semitones, then a switch to Ringmod, to hear the plain chord turn metallic.

### Oscillator 1 and Oscillator 2

The two oscillators have the same rows. Oscillator 2 has no DX7 option. A preset file can still put DX7 on oscillator 2 (`osc2` with `type="dx7"`); the app doesn't show that voice.

#### Type

`osc1.type` · `osc2.type`

Also called: waveform, wave shape, oscillator shape, source type.

The waveform or sound source of the oscillator. See Oscillator types below for each option.

- Options: Sine, Triangle, Square, Analog square, Saw, Analog saw, Wavetable, Sample, Dx7, Input. The Editor's Input stores `inLeft`; a preset that holds `inRight` or `inStereo` shows that name instead.
- In Ringmod the list stops at Wavetable. In FM the row is hidden, because FM's carriers are always sine waves.
- A change to or from Sample, Wavetable, DX7 or Input stops the sounding notes.

#### DX7 algorithm

`osc1.dx7patch.algorithm`

Also called: DX7 voice, DX7 patch, operator routing.

Which of the DX7's 32 ways of connecting its six operators the voice uses: which operators are carriers you hear and which modulate others. The file stores 0 to 31; the menu shows 1 to 32. The DX7 voice's other rows below are stored in the same 156 bytes (`dx7patch`) of the preset. The Editor's DX7 view shows them; they aren't module rows.

- Shown when the oscillator type is Dx7. Only oscillator 1 can be DX7.

#### DX7 feedback

`osc1.dx7patch.feedback`

Also called: operator feedback, DX7 FB.

How much the algorithm's feedback operator feeds back into itself, 0 to 7. More feedback makes a sine operator brighter, towards a saw or noise.

- Shown when the oscillator type is Dx7.

#### DX7 oscillator key sync

`osc1.dx7patch.oscKeySync`

Also called: osc sync, key sync, phase reset.

On: every note starts its operators at the same phase. Off: they run freely, so each note starts slightly differently.

- Options: Off, On. Shown when the oscillator type is Dx7.

#### Operator envelope

`osc1.dx7patch.op1.rate1` · `osc1.dx7patch.op1.rate2` · `osc1.dx7patch.op1.rate3` · `osc1.dx7patch.op1.rate4` · `osc1.dx7patch.op1.level1` · `osc1.dx7patch.op1.level2` · `osc1.dx7patch.op1.level3` · `osc1.dx7patch.op1.level4` · `osc1.dx7patch.op2.rate1` · `osc1.dx7patch.op2.rate2` · `osc1.dx7patch.op2.rate3` · `osc1.dx7patch.op2.rate4` · `osc1.dx7patch.op2.level1` · `osc1.dx7patch.op2.level2` · `osc1.dx7patch.op2.level3` · `osc1.dx7patch.op2.level4` · `osc1.dx7patch.op3.rate1` · `osc1.dx7patch.op3.rate2` · `osc1.dx7patch.op3.rate3` · `osc1.dx7patch.op3.rate4` · `osc1.dx7patch.op3.level1` · `osc1.dx7patch.op3.level2` · `osc1.dx7patch.op3.level3` · `osc1.dx7patch.op3.level4` · `osc1.dx7patch.op4.rate1` · `osc1.dx7patch.op4.rate2` · `osc1.dx7patch.op4.rate3` · `osc1.dx7patch.op4.rate4` · `osc1.dx7patch.op4.level1` · `osc1.dx7patch.op4.level2` · `osc1.dx7patch.op4.level3` · `osc1.dx7patch.op4.level4` · `osc1.dx7patch.op5.rate1` · `osc1.dx7patch.op5.rate2` · `osc1.dx7patch.op5.rate3` · `osc1.dx7patch.op5.rate4` · `osc1.dx7patch.op5.level1` · `osc1.dx7patch.op5.level2` · `osc1.dx7patch.op5.level3` · `osc1.dx7patch.op5.level4` · `osc1.dx7patch.op6.rate1` · `osc1.dx7patch.op6.rate2` · `osc1.dx7patch.op6.rate3` · `osc1.dx7patch.op6.rate4` · `osc1.dx7patch.op6.level1` · `osc1.dx7patch.op6.level2` · `osc1.dx7patch.op6.level3` · `osc1.dx7patch.op6.level4`

Also called: EG rates, EG levels, operator envelope, env rate, env level.

Each operator's own envelope: four rates (how fast it moves) and four levels (where it moves to), 0 to 99. Level 4 is where a note rests before and after it plays; rate 4 is its release.

- Shown when the oscillator type is Dx7.

#### Operator level and tuning

`osc1.dx7patch.op1.outputLevel` · `osc1.dx7patch.op1.oscMode` · `osc1.dx7patch.op1.freqCoarse` · `osc1.dx7patch.op1.freqFine` · `osc1.dx7patch.op1.detune` · `osc1.dx7patch.op2.outputLevel` · `osc1.dx7patch.op2.oscMode` · `osc1.dx7patch.op2.freqCoarse` · `osc1.dx7patch.op2.freqFine` · `osc1.dx7patch.op2.detune` · `osc1.dx7patch.op3.outputLevel` · `osc1.dx7patch.op3.oscMode` · `osc1.dx7patch.op3.freqCoarse` · `osc1.dx7patch.op3.freqFine` · `osc1.dx7patch.op3.detune` · `osc1.dx7patch.op4.outputLevel` · `osc1.dx7patch.op4.oscMode` · `osc1.dx7patch.op4.freqCoarse` · `osc1.dx7patch.op4.freqFine` · `osc1.dx7patch.op4.detune` · `osc1.dx7patch.op5.outputLevel` · `osc1.dx7patch.op5.oscMode` · `osc1.dx7patch.op5.freqCoarse` · `osc1.dx7patch.op5.freqFine` · `osc1.dx7patch.op5.detune` · `osc1.dx7patch.op6.outputLevel` · `osc1.dx7patch.op6.oscMode` · `osc1.dx7patch.op6.freqCoarse` · `osc1.dx7patch.op6.freqFine` · `osc1.dx7patch.op6.detune`

Also called: output level, operator volume, ratio, fixed frequency, coarse, fine, detune.

How loud each operator is (0 to 99), and its pitch: in ratio mode a multiple of the note (coarse 0 is 0.5, 1 to 31 the ratio, fine adds to it); in fixed mode a frequency that doesn't follow the keyboard. Detune nudges it, 0 to 14 stored, shown as -7 to 7.

- Options for the mode: ratio, fixed. Shown when the oscillator type is Dx7.

#### Operator keyboard scaling

`osc1.dx7patch.op1.breakPoint` · `osc1.dx7patch.op1.leftDepth` · `osc1.dx7patch.op1.rightDepth` · `osc1.dx7patch.op1.leftCurve` · `osc1.dx7patch.op1.rightCurve` · `osc1.dx7patch.op1.rateScaling` · `osc1.dx7patch.op2.breakPoint` · `osc1.dx7patch.op2.leftDepth` · `osc1.dx7patch.op2.rightDepth` · `osc1.dx7patch.op2.leftCurve` · `osc1.dx7patch.op2.rightCurve` · `osc1.dx7patch.op2.rateScaling` · `osc1.dx7patch.op3.breakPoint` · `osc1.dx7patch.op3.leftDepth` · `osc1.dx7patch.op3.rightDepth` · `osc1.dx7patch.op3.leftCurve` · `osc1.dx7patch.op3.rightCurve` · `osc1.dx7patch.op3.rateScaling` · `osc1.dx7patch.op4.breakPoint` · `osc1.dx7patch.op4.leftDepth` · `osc1.dx7patch.op4.rightDepth` · `osc1.dx7patch.op4.leftCurve` · `osc1.dx7patch.op4.rightCurve` · `osc1.dx7patch.op4.rateScaling` · `osc1.dx7patch.op5.breakPoint` · `osc1.dx7patch.op5.leftDepth` · `osc1.dx7patch.op5.rightDepth` · `osc1.dx7patch.op5.leftCurve` · `osc1.dx7patch.op5.rightCurve` · `osc1.dx7patch.op5.rateScaling` · `osc1.dx7patch.op6.breakPoint` · `osc1.dx7patch.op6.leftDepth` · `osc1.dx7patch.op6.rightDepth` · `osc1.dx7patch.op6.leftCurve` · `osc1.dx7patch.op6.rightCurve` · `osc1.dx7patch.op6.rateScaling`

Also called: level scaling, break point, curves, rate scaling, keyboard tracking.

How an operator's level changes across the keyboard, away from the break point note: depth (0 to 99) and curve (lin-, exp-, exp+, lin+) on each side. Rate scaling (0 to 7) makes its envelope faster on higher notes.

- Shown when the oscillator type is Dx7.
- A voice loaded from a bank keeps the right depth it had before: the firmware's bank reader doesn't read that byte.

#### Operator sensitivity

`osc1.dx7patch.op1.ampModSensitivity` · `osc1.dx7patch.op1.velocitySensitivity` · `osc1.dx7patch.op2.ampModSensitivity` · `osc1.dx7patch.op2.velocitySensitivity` · `osc1.dx7patch.op3.ampModSensitivity` · `osc1.dx7patch.op3.velocitySensitivity` · `osc1.dx7patch.op4.ampModSensitivity` · `osc1.dx7patch.op4.velocitySensitivity` · `osc1.dx7patch.op5.ampModSensitivity` · `osc1.dx7patch.op5.velocitySensitivity` · `osc1.dx7patch.op6.ampModSensitivity` · `osc1.dx7patch.op6.velocitySensitivity`

Also called: amp mod sensitivity, AMS, velocity sensitivity, key velocity.

How much the LFO's amplitude modulation reaches the operator (0 to 3), and how much playing harder raises its level (0 to 7).

- Shown when the oscillator type is Dx7.

#### DX7 pitch envelope

`osc1.dx7patch.pitchRate1` · `osc1.dx7patch.pitchRate2` · `osc1.dx7patch.pitchRate3` · `osc1.dx7patch.pitchRate4` · `osc1.dx7patch.pitchLevel1` · `osc1.dx7patch.pitchLevel2` · `osc1.dx7patch.pitchLevel3` · `osc1.dx7patch.pitchLevel4`

Also called: pitch EG, PEG.

An envelope on the voice's pitch: four rates and four levels, 0 to 99. Level 50 is no change.

- Shown when the oscillator type is Dx7.

#### DX7 LFO

`osc1.dx7patch.lfoSpeed` · `osc1.dx7patch.lfoDelay` · `osc1.dx7patch.lfoPitchModDepth` · `osc1.dx7patch.lfoAmpModDepth` · `osc1.dx7patch.lfoKeySync` · `osc1.dx7patch.lfoWaveform` · `osc1.dx7patch.pitchModSensitivity`

Also called: DX7 LFO rate, vibrato, tremolo, PMD, AMD, pitch mod sensitivity.

The DX7 voice's own LFO: its speed and delay (0 to 99), how much it moves the pitch and the operators' level (0 to 99 each), whether a note restarts it, its wave, and how far the pitch modulation reaches (0 to 7).

- Options for the wave: tri, saw down, saw up, square, sin, s-hold. The Deluge's menu stops at sin; a bank voice may hold s-hold.
- Shown when the oscillator type is Dx7.
- The firmware's bank reader reads the LFO wave and pitch mod sensitivity byte differently from the DX7's layout, so a bank voice's wave and sensitivity can load wrong.

#### DX7 voice name, transpose and random detune

`osc1.dx7patch.name` · `osc1.dx7patch.transpose` · `osc1.dx7randomdetune`

Also called: patch name, voice name, DX7 transpose, random detune.

The voice's 10-character name and its transpose (24 is C3), which a bank load sets and the Deluge's menu doesn't edit (its DX7 engine doesn't read the transpose); and a random detune (0 to 99), a Deluge extra that detunes each note a little at random.

- Shown when the oscillator type is Dx7.

#### engine version

`osc1.dx7enginemode`

Also called: DX7 engine, modern, vintage.

Which DX7 engine renders the voice. The firmware docs say "modern" gives more voices, "vintage" models a DX7 more closely but gives fewer voices, and "auto" uses modern except for algorithms 4 and 6 with feedback on, which modern doesn't render properly.

- Options: auto, modern, vintage.
- Shown when the oscillator type is Dx7.

#### Transpose

`osc1.transpose` · `osc2.transpose`

Also called: oscillator pitch, coarse tune, semitones, octave.

Shifts the oscillator's pitch in semitones against the note you play. Twelve is one octave.

- Range: −96 to +96 semitones.
- Its cable button patches to the oscillator's pitch, which shows as "Osc 1 · Pitch" or "Osc 2 · Pitch".
- For a Sample oscillator it sets the transpose of the selected sample range.
- Try: oscillator 2 at +7 or +12 for a fifth or an octave above oscillator 1.

#### Cents

`osc1.cents` · `osc2.cents`

Also called: fine tune, detune, fine pitch.

Fine-tunes the oscillator in hundredths of a semitone. The Deluge shows Transpose and Cents as one menu item; the Editor splits them into two rows.

- Range: −50 to +49 cents.
- Try: oscillator 2 at +5 to +10 cents against oscillator 1 for a slow beating, thicker sound.

#### Wave-index

`defaultParams.oscAWavetablePosition` · `defaultParams.oscBWavetablePosition`

Also called: wavetable position, wave position, table index, scan.

Where in the wavetable the oscillator reads. A wavetable is a row of single-cycle waves, and moving the index sweeps through them. The firmware docs say a cable can reach positions between the 0 to 50 steps, and an LFO at full depth reaches the whole table.

- Range: 0 to 50.
- Shown for a Wavetable oscillator with a file loaded, and never in FM. The app can't load a wavetable file yet, so you only meet this row on a preset that already has one.
- Try: a cable from LFO 2 for a moving, vowel-like tone.

#### Pulse Width

`defaultParams.oscAPulseWidth` · `defaultParams.oscBPulseWidth`

Also called: PW, PWM, duty cycle, pulse width modulation.

On a Square oscillator, this is true pulse width: 0 is an even square, and higher values make the pulse thinner and more nasal. On Sine, Triangle, Saw, Analog saw and Wavetable it plays the cycle faster and restarts it, which adds bright harmonics without changing the pitch. On Analog square it stretches the cycle and cuts it at the restart, which widens one half like a pulse width.

- Range: 0 to 50.
- Hidden in FM, and for Sample and Input oscillators. A Wavetable needs a file loaded.
- On every wave except Square it does nothing while Oscillator sync is on.
- On a DX7 oscillator the firmware passes this value to the DX7 engine as amplitude modulation, which acts on the operators whose amp-mod sensitivity is above 0.
- Try: a Square wave with a cable from LFO 1 at about +15.00 for the classic slow pulse-width sweep.

#### Feedback

`defaultParams.carrier1Feedback` · `defaultParams.carrier2Feedback`

Also called: self-modulation, FM feedback, operator feedback.

In FM, this feeds the oscillator's own output back into its phase, so the sine modulates itself. A little adds edge, and more turns the sine toward a buzzy, saw-like tone and then noise. The firmware clips the fed-back signal hard.

- Range: 0 to 50.
- Shown in FM, or when the oscillator is a Dx7.
- On a DX7 oscillator the firmware shows the row, but its DX7 renderer doesn't read the value: the line that would use it is commented out in `voice.cpp`. The DX7 voice's own feedback lives inside DX7 parameters.
- The Deluge uses "Feedback" for four different things. Here it is FM self-feedback. In FM modulator 1 and 2 it is the same thing for the modulators. In Mod-FX it is the effect's resonance. The delay's feedback is called Amount.
- Try: carrier Feedback around 10 to 20 in FM for a reedy tone.

#### Retrigger phase

`osc1.retrigPhase` · `osc2.retrigPhase`

Also called: oscillator reset, key sync, phase reset, start phase, free running.

Where in its cycle the oscillator starts when a note begins. Off lets the oscillator run free. The firmware gives each newly started voice a random phase, and a voice the Deluge reuses for a new note, as in mono or legato, keeps running from where it was. A number from 0 to 360 restarts the wave at that point in its cycle on every note-on.

- Range: Off, or 0 to 360 degrees.
- Shown for every oscillator except a Sample, unless the mode is FM. A Wavetable needs a file loaded.
- Many synths call this "oscillator reset" or "key sync". On the Deluge, Off means random start phase per voice, not "keep the last phase", except for a reused voice.
- Try: 0 on a bass or kick-like sound so every note starts with the same punch, and Off on pads, where the random phase sounds wider.

#### Reverse

`osc1.reversed` · `osc2.reversed`

Also called: reverse, backwards.

Plays the sample backwards.

- Options: Off, On.
- Shown in Subtractive for a Sample oscillator with a file loaded.

#### Repeat Mode

`osc1.loopMode` · `osc2.loopMode`

Also called: loop mode, play mode, sample mode, one-shot.

What the sample does over the length of the note. The firmware docs describe the options.

- Cut stops the sample when the note ends.
- Once plays to the end point whatever the note length.
- Loop loops between the loop points, if the sample has them.
- Stretch time-stretches the sample to fill the note.
- Changing it also sets Pitch/Speed: Stretch unlinks pitch and speed, the others link them.
- Shown in Subtractive for a Sample oscillator with a file loaded.

#### Speed

`osc1.timeStretchAmount` · `osc2.timeStretchAmount`

Also called: playback speed, timestretch, tempo.

Changes how fast the sample plays without changing its pitch. The steps are semitones of speed: +12 plays twice as fast, −12 half as fast.

- Range: −48 to +48. 0 leaves the speed alone.
- Shown in Subtractive for a Sample oscillator with a file loaded.

#### Pitch/Speed

`osc1.timeStretchEnable` · `osc2.timeStretchEnable`

Also called: time stretch, pitch shift, tape mode.

Linked plays the sample faster for higher notes and slower for lower ones, like a tape. Independent keeps the length the same and changes only the pitch, using the time stretcher.

- Options: Linked, Independent.
- Shown in Subtractive for a Sample oscillator with a file loaded.

#### Interpolation

`osc1.linearInterpolation` · `osc2.linearInterpolation`

Also called: resampling, sample interpolation, quality.

How the firmware calculates the in-between values when it plays audio at another speed. Sinc is cleaner and costs more processing. Linear is cheaper and a little rougher, which some people like on drums.

- Options: Linear, Sinc.
- Shown in Subtractive for a Sample oscillator with a file loaded, or for an Input oscillator.
- Not confirmed: whether it applies only when timestretching, as the firmware docs say, or whenever audio plays at another speed.

#### File

`osc1.fileName` · `osc2.fileName`

Also called: sample, file browser, sample path.

The sample the oscillator plays, as its path on the card (`SAMPLES/DRUMS/Kick/Kick 1.wav`). Choosing one loads it as the Deluge's file browser does: the oscillator becomes a Sample, the start and end take the whole file, and the repeat mode follows its length (Once under 2 seconds, else Cut). In a Kit the drum takes the file's name.

- Shown in Subtractive (and in Ringmod for a Wavetable oscillator, whose file the app doesn't set yet).

#### Sample ranges

`osc1.sampleRanges` · `osc2.sampleRanges`

Also called: multisample, zones, key ranges.

How many samples the oscillator spreads across the keyboard. 1 is an ordinary sample. More is a multisample, set up on the Deluge: the app shows "Multisample, N zones: edit on the Deluge" and leaves its file and markers alone.

- Read only.

#### Start-point

`osc1.zone.startSamplePos` · `osc2.zone.startSamplePos`

Also called: sample start, start marker.

Where in the file the sample starts, in sample frames. On the Deluge you set it in the waveform editor; the app sets it the same way.

- Range: 0 to the file's length, and before the end.
- Shown in Subtractive for a Sample oscillator with a file loaded.

#### End-point

`osc1.zone.endSamplePos` · `osc2.zone.endSamplePos`

Also called: sample end, end marker.

Where in the file the sample ends, in sample frames. Only a time-stretched sample playing forwards may end past the file's end.

- Range: after the start, to the file's length.
- Shown in Subtractive for a Sample oscillator with a file loaded.

#### Loop start

`osc1.zone.startLoopPos` · `osc2.zone.startLoopPos`

Also called: loop point, loop in, sustain loop start.

Where a looping sample jumps back to, in sample frames. 0 is none: the loop starts at the start.

- Range: 0, or between the start and the loop end.
- Shown in Subtractive for a Sample oscillator with a file loaded.

#### Loop end

`osc1.zone.endLoopPos` · `osc2.zone.endLoopPos`

Also called: loop point, loop out, sustain loop end.

Where a looping sample jumps back from, in sample frames. 0 is none: the loop ends at the end.

- Range: 0, or between the loop start and the end.
- Shown in Subtractive for a Sample oscillator with a file loaded.

### FM modulator 1 and FM modulator 2

These modules show only in FM mode. A modulator is a sine wave you never hear directly. It bends the pitch of the carriers, oscillators 1 and 2, very fast, and that adds harmonics. How loud a modulator is decides how bright the result is; set that in the Mixer's FM Mod1 level and FM Mod2 level.

#### Transpose

`modulator1.transpose` · `modulator2.transpose`

Also called: modulator ratio, FM ratio, operator pitch, harmonic ratio.

The modulator's pitch against the note, in semitones. The ratio between modulator and carrier pitch decides the character. Whole-number ratios such as +12 or +19 give harmonic, instrument-like tones, and odd offsets give bells and clangs.

- Range: −96 to +96 semitones.
- Its cable button patches to "FM mod 1 · Pitch" or "FM mod 2 · Pitch".
- Try: a modulator at +24 with a short envelope on its level for an electric-piano attack.

#### Cents

`modulator1.cents` · `modulator2.cents`

Also called: modulator fine tune, operator detune.

Fine-tunes the modulator. A few cents off a whole-number ratio makes the tone shimmer.

- Range: −50 to +49 cents.

#### Feedback

`defaultParams.modulator1Feedback` · `defaultParams.modulator2Feedback`

Also called: modulator self-modulation, operator feedback.

Feeds the modulator's output back into its own phase, the same way the carrier Feedback does. More feedback makes the modulator less like a sine, so the carriers get rougher.

- Range: 0 to 50.

#### Retrigger phase

`modulator1.retrigPhase` · `modulator2.retrigPhase`

Also called: modulator reset, operator key sync, phase reset.

Where the modulator's cycle starts on each note. Off leaves it running, and a newly started voice gets a random phase. A number restarts it at that angle on every note-on, so each note's attack sounds the same.

- Range: Off, or 0 to 360 degrees.

#### Destination

`modulator2.toModulator1`

Also called: FM routing, algorithm, stack, modulator chain.

Where modulator 2 goes. Carriers sends it to both oscillators alongside modulator 1. Modulator 1 stacks it, so modulator 2 modulates modulator 1, which then modulates the carriers. Stacking gives more complex, often harsher spectra.

- Options: Carriers, Modulator 1.
- Only on FM modulator 2.

### Mixer

#### Osc1 level

`defaultParams.oscAVolume`

Also called: oscillator 1 volume, osc mix, osc level.

How loud oscillator 1 is in the mix. In FM, it's the level of carrier 1.

- Range: 0 to 50.
- Hidden in Ringmod, where the two oscillators are multiplied, not mixed.

#### Osc2 level

`defaultParams.oscBVolume`

Also called: oscillator 2 volume, osc mix, osc level.

How loud oscillator 2 is in the mix. In FM, carrier 2's level.

- Range: 0 to 50.
- Hidden in Ringmod.
- With Oscillator sync on, oscillator 2 must be above 0 to be heard.

#### FM Mod1 level

`defaultParams.modulator1Amount`

Also called: FM amount, modulation index, FM depth, operator level.

How strongly modulator 1 modulates. This is FM's brightness control. At 0 the carriers are plain sines.

- Range: 0 to 50.
- FM only.
- Try: a cable from Env 2 with a fast decay for notes that start bright and turn mellow, the basic recipe for FM keys and bells.

#### FM Mod2 level

`defaultParams.modulator2Amount`

Also called: FM amount, modulation index, FM depth.

How strongly modulator 2 modulates its destination.

- Range: 0 to 50.
- FM only.

#### Oscillator sync

`osc2.oscillatorSync`

Also called: hard sync, osc sync, sync sweep.

Restarts oscillator 2's cycle every time oscillator 1 starts a cycle. Oscillator 2 then follows oscillator 1's pitch, and changing oscillator 2's pitch changes its tone instead, a tearing, vocal sweep.

- Options: Off, On.
- Hidden in FM, and when either oscillator is a Sample. It is heard only when Osc2 level is above 0, or in Ringmod.
- Try: sync on, oscillator 2 a saw, and a falling Env 2 on "Osc 2 · Pitch" for the classic sync lead.

#### Noise level

`defaultParams.noiseVolume`

Also called: noise, white noise, noise generator.

Adds white noise to the oscillators before the filters.

- Range: 0 to 50.
- Hidden in FM.
- In the Deluge's own menu this sits under FX. The Editor shows it in the Mixer.
- Try: a little noise with a short Env 1 decay on a pluck for a breathy attack.

## Filters

The Filters module has two sections, Lpf and Hpf, plus Filter Route. Each filter has the same four rows. The filter modes have their own entries under Filter modes below.

#### Mode

`lpfMode` · `hpfMode`

Also called: filter type, filter slope, pole, filter model.

The kind of filter in this slot, or Off.

- Lpf options: 12dB Ladder, 24dB Ladder, Drive, SVF Bandpass, SVF Notch, Off.
- Hpf options: SVF Bandpass, SVF Notch, HP Ladder, Off.
- Frequency, Resonance and the morph row hide while the mode is Off.

#### Frequency

`defaultParams.lpfFrequency` · `defaultParams.hpfFrequency`

Also called: cutoff, cutoff frequency, brightness, filter frequency, fc.

The cutoff. For the low-pass, lower values take away more of the top end. For the high-pass, higher values take away more of the bottom end. The menu shows 0 to 50 with no unit, and I couldn't find the Hz each step stands for.

- Range: 0 to 50.
- Try: a cable from a decaying Env 2 to Lpf Frequency at +20.00 for a filter that opens on each note and closes again.
- Not confirmed: the Hz each step of 0 to 50 stands for.

#### Resonance

`defaultParams.lpfResonance` · `defaultParams.hpfResonance`

Also called: Q, emphasis, peak, resonant peak, regeneration.

Boosts the frequencies right at the cutoff. Low values add a peak, and high values ring or whistle.

- Range: 0 to 50.
- Try: a low-pass at 20 with Resonance 30 to 40, and a slow sweep of Frequency, to hear the peak move.
- Not confirmed: what the resonance models, and how far it goes at 50.

#### LPF morph

`defaultParams.lpfMorph`

Also called: Drive, filter drive, morph, SVF morph, filter type blend.

A third control whose job depends on the low-pass mode. The Deluge renames the row to match, and the Editor always shows "LPF morph".

- On 12dB Ladder, 24dB Ladder and Drive, the Deluge calls it Drive. It pushes more signal into the filter's saturation, which thickens and distorts.
- On SVF Bandpass it moves the filter from low-pass at 0 through band-pass at 25 to high-pass at 50.
- On SVF Notch it blends from low-pass at 0 through a notch at 25, an equal mix of low and high, to high-pass at 50.
- Range: 0 to 50.
- Try: SVF Bandpass with Resonance around 25 and LFO 2 on LPF morph for a wah-like sweep.

#### HPF Morph

`defaultParams.hpfMorph`

Also called: filter FM, Morph, SVF morph.

The high-pass slot's third control. On the SVF modes the direction is reversed: 0 is high-pass, 25 band-pass or notch, 50 low-pass. On HP Ladder the Deluge calls it FM: the audio itself moves the filter's cutoff, which adds grit. The firmware docs suggest trying it with the resonance up.

- Range: 0 to 50.

#### Filter Route

`filterRoute`

Also called: filter order, filter routing, series, parallel filters.

The order of the two filters. Hpf > Lpf sends the sound through the high-pass, then the low-pass; this is the default. Lpf > Hpf does the reverse. Parallel runs both on the same input and adds their outputs.

- Options: Hpf > Lpf, Lpf > Hpf, Parallel.
- Try: Parallel with a low-pass and a high-pass at different cutoffs for a scooped, hollow tone.

## Modulation

### Envelopes 1 to 4

An envelope is a shape that runs each time you play a note. It rises, falls to a level, holds there while the key is down, and falls away after you let go. Envelope 1 is the amp envelope and always shapes the volume of each note. The Editor titles it "Envelope 1 · amp". Envelopes 2 to 4 do nothing until you patch them somewhere with a cable. All four run per voice, one copy per note.

The firmware doesn't allow an envelope as a cable source to the per-voice volume, since Envelope 1 already does that job.

#### Attack

`defaultParams.envelope1.attack` · `defaultParams.envelope2.attack` · `defaultParams.envelope3.attack` · `defaultParams.envelope4.attack`

Also called: attack time, rise, fade in, ADSR.

How long the envelope takes to rise from 0 to full after a note starts.

- Range: 0 to 50. No time unit is shown.
- The firmware docs warn that 0 is so fast it may click, and recommend at least 1.
- Try: Envelope 1 Attack around 25 to 35 for a pad that fades in.
- Not confirmed: the real time behind each step of 0 to 50.

#### Decay

`defaultParams.envelope1.decay` · `defaultParams.envelope2.decay` · `defaultParams.envelope3.decay` · `defaultParams.envelope4.decay`

Also called: decay time, fall, ADSR.

How long the envelope takes to fall from full to the Sustain level.

- Range: 0 to 50.
- Not confirmed: the real time behind each step of 0 to 50.

#### Sustain

`defaultParams.envelope1.sustain` · `defaultParams.envelope2.sustain` · `defaultParams.envelope3.sustain` · `defaultParams.envelope4.sustain`

Also called: sustain level, hold level, ADSR.

The level the envelope holds while the key stays down. It's a level, not a time. At 0 the envelope decays all the way to silence even if you hold the key, and at 50 it doesn't decay at all.

- Range: 0 to 50.
- Try: Envelope 1 Sustain 0 with a short Decay for a pluck.

#### Release

`defaultParams.envelope1.release` · `defaultParams.envelope2.release` · `defaultParams.envelope3.release` · `defaultParams.envelope4.release`

Also called: release time, tail, fade out, ADSR.

How long the envelope takes to fall to 0 after you let go of the key. A very low value may click.

- Range: 0 to 50.
- Not confirmed: the real time behind each step of 0 to 50.

### LFOs 1 to 4

An LFO is a slow, repeating wave used to move another Setting. The Editor titles them "LFO 1 · per sound", "LFO 2 · per voice" and so on, and the difference matters.

LFO 1 and LFO 3 are per sound. One LFO moves every note together, and it runs on regardless of when you play. LFO 2 and LFO 4 are per voice. Each note gets its own copy, which restarts at each note-on: from the bottom for Sine, Triangle and Saw, from the top for Square. The random shapes start afresh. Use per sound for a whole-sound wobble, and per voice when each note should start its movement fresh.

#### Shape

`lfo1.type` · `lfo2.type` · `lfo3.type` · `lfo4.type`

Also called: LFO waveform, LFO shape, modulation wave.

The LFO's waveform.

- Options: Sine, Triangle, Square, Saw, S&H, Random Walk, Warble. Each has its own entry under LFO shapes below.

#### Sync

`lfo1.sync` · `lfo2.sync` · `lfo3.sync` · `lfo4.sync`

Also called: tempo sync, clock sync, BPM sync, LFO sync.

Off lets Rate set the speed freely. A note length locks the LFO to the tempo, one cycle per that length. While synced, Rate is ignored, and the firmware refuses a cable to LFO 1's or LFO 3's rate.

- Options: Off, then note lengths with even, triplet and dotted versions.
- A synced LFO 2 or LFO 4 counts its cycles from each note's start, per the firmware docs.

#### Rate

`defaultParams.lfo1Rate` · `defaultParams.lfo2Rate` · `defaultParams.lfo3Rate` · `defaultParams.lfo4Rate`

Also called: LFO speed, LFO frequency, modulation rate.

The LFO's speed when Sync is Off.

- Range: 0 to 50. No unit is shown.
- Try: LFO 1 at a slow rate on Pan for a gentle auto-pan.
- Not confirmed: the real rate behind each step of 0 to 50.

### Patch cables

This module lists every cable in the sound, and has New cable. It has no Settings of its own. The words it uses are in Patching words below.

## Play

### Master

#### Volume

`defaultParams.volume`

Also called: level, gain, output volume, master volume, loudness.

The sound's overall level, after its own effects.

- Range: 0 to 50.
- Its cable button doesn't patch to this level, because the firmware allows no cable there. A cable you make from this row goes to the per-voice volume instead, or, from the Sidechain source, to the volume after the reverb send. That's why most presets have a "Velocity → Volume" cable: it makes harder notes louder.

#### Pan

`defaultParams.pan`

Also called: panning, balance, stereo position.

Where the sound sits between left and right.

- Range: −25 to +25. 0 is the centre.

#### Transpose

`transpose`

Also called: master transpose, pitch, octave, key.

Shifts the whole sound, every oscillator and modulator, in semitones. The Deluge calls this item Master transpose.

- Range: −96 to +96 semitones.
- Its cable button patches to "Pitch", the pitch of the whole voice.

#### Cents

`cents`

Also called: master tune, fine tune, tuning.

Fine-tunes the whole sound.

- Range: −50 to +49 cents.

#### Vibrato

`lfo1->cable.pitch`

Also called: pitch modulation, LFO to pitch, wobble, mod wheel vibrato.

A shortcut row for one patch cable, LFO 1 to the sound's pitch. Its value is the cable's amount. The same cable also shows in Patch cables.

- Range: −50.00 to +50.00. 0 deletes the cable.
- Try: +2.00 to +5.00 with LFO 1 on Sine at a medium rate for a natural vibrato. Above that it turns into a siren.

### Voice and unison

#### Priority

`voicePriority`

Also called: voice stealing, voice priority.

Which sounds lose notes first when the Deluge runs out of voices. The firmware ranks voices by this setting before anything else, so a High sound keeps its notes while Low sounds give theirs up.

- Options: Low, Medium, High.

#### Polyphony

`polyphonic`

Also called: voice mode, mono, poly, legato, monophonic, polyphonic.

How the sound handles several notes at once.

- Polyphonic plays every note on its own voice, up to Max Voices.
- Monophonic plays one note at a time. A new note cuts the old one, and the envelopes run their attack again from the level they had reached, not from zero.
- Legato plays one note at a time. A note played while another is held changes the pitch without restarting the envelopes.
- Auto: as far as I can read the firmware, held notes play polyphonically, but a new note cuts off the release tails of notes you've already let go. I found no doc for it, so this is listed as unconfirmed at the end.
- Options: Auto, Polyphonic, Monophonic, Legato. The Deluge's Choke is for Kits only.
- Try: Legato with some Portamento for a smooth lead line.
- Not confirmed: what Auto does. I read it from `Sound::noteOn`, and no doc describes it.

#### Max Voices

`maxVoices`

Also called: voice count, polyphony limit, voice limit.

The most notes this sound plays at once. When you go over, the firmware ranks voices by envelope stage first, so notes that are already releasing give way before held ones.

- Range: 0 to 16. 0 means no limit.
- Shown only when Polyphony is Polyphonic.

#### Portamento

`defaultParams.portamento`

Also called: glide, slide, portamento time.

Glide. Each new note slides to its pitch from the pitch of the last note played, and higher values make the slide slower. It works in every Polyphony mode.

- Range: 0 to 50. 0 is off.

#### Number

`unison.num`

Also called: unison voices, unison count, stack, supersaw.

Unison sets how many copies of each oscillator play for every note. More copies, detuned, give a thicker, chorused sound, and each copy costs processing.

- Range: 1 to 8. 1 is no unison.

#### Detune

`unison.detune`

Also called: unison detune, spread detune, thickness, chorus.

How far apart the unison copies are tuned. One step is about one cent, and the copies spread evenly from half the value below the note to half above it. At 50 they cover −25 to +25 cents. With an odd Number the middle copy stays exactly in tune. With an even Number no copy sits on the note, which the firmware docs leave out.

- Range: 0 to 50.
- Try: Number 5 and Detune 15 to 25 on a saw for a supersaw.

#### Spread

`unison.spread`

Also called: unison spread, stereo spread, stereo width.

Spreads the unison copies across the stereo field. The firmware alternates copies left and right so the spread mixes well with Detune.

- Range: 0 to 50. 0 keeps every copy in the centre.
- Not confirmed: how far left and right the outer copies go at 50.

### Arpeggiator

An arpeggiator turns held notes into a pattern of single notes in time. The rows are in three sections, Basic, Pattern and MPE, as on the Deluge. The descriptions follow the community firmware's arpeggiator docs.

#### Enabled

`arpeggiator.arpMode`

Also called: arp, arpeggiator on, arp mode.

Turns the arpeggiator on or off. The Deluge's Arp Preset shortcut, which sets this, Octave Mode and Note Mode in one go, isn't in the Editor; set the three rows here instead.

- Options: Off, On.

#### Gate

`defaultParams.arpeggiatorGate`

Also called: arp gate, note length, gate time, staccato.

How long each arpeggiated note lasts, as a share of the time to the next note. 25 makes notes last half of that time.

- Range: 0 to 50.

#### Sync

`arpeggiator.sync`

Also called: arp sync, arp division, tempo sync.

Locks the arpeggio's step length to the tempo. While it's synced, Rate is ignored.

- Options: Off, then note lengths with even, triplet and dotted versions.

#### Rate

`defaultParams.arpeggiatorRate`

Also called: arp rate, arp speed, arp tempo.

The step speed when Sync is Off.

- Range: 0 to 50.

#### Octaves

`arpeggiator.numOctaves`

Also called: arp range, arp octaves, octave range.

How many octaves the pattern climbs through.

- Range: 1 to 8.

#### Step Repeat

`arpeggiator.stepRepeat`

Also called: note repeat, step repeat, repeats.

How many times each note of the pattern repeats before the next.

- Range: 1 to 8.

#### Octave Mode

`arpeggiator.octaveMode`

Also called: octave direction, arp octave order.

The order the octaves come in.

- Up and Down walk the octaves one way.
- Up & Down walks up and back, repeating the top and bottom octave.
- Alternate walks up, then back down with the note order reversed, without repeating notes.
- Random picks an octave each time the notes pattern has played.
- Options: Up, Down, Up & Down, Alternate, Random.

#### Note Mode

`arpeggiator.noteMode`

Also called: arp direction, arp pattern, arp order, up, down.

The order of the held notes within each octave.

- Up, Down and Up & Down work as in Octave Mode.
- Random picks a random held note each step.
- Walk1, Walk2 and Walk3 step back, repeat or step forward at random. Walk1 moves forward least often, 40% of steps; Walk3 most, 60%.
- Played Order plays the notes in the order you pressed them.
- Pattern plays them in an order the Deluge makes up. On the Deluge, choosing Pattern again makes a new order.
- Options: Up, Down, Up & Down, Random, Walk1, Walk2, Walk3, Played Order, Pattern.

#### Rhythm

`defaultParams.rhythm`

Also called: arp rhythm, rests, step pattern.

Leaves some steps silent. Each step of 0 to 50 is a named pattern, where 0 plays a note and − rests: `0--`, `00-`, `0-0` and so on.

- Range: 0 to 50, shown as the pattern. 0 is None, every step plays.
- Try: Rhythm `0-00` with Sequence Length 0 on a held chord for a syncopated pattern.
- Not confirmed: how the arpeggiator plays a pattern, which comes from the arpeggiator docs.

#### Sequence Length

`defaultParams.sequenceLength`

Also called: pattern length, arp length, steps.

After this many steps the pattern starts again from its beginning. 0 lets the pattern play out in full. With Rhythm, an uneven length makes longer, shifting patterns.

- Range: 0 to 50 steps. 0 is off.

#### Velocity

`arpeggiator.mpeVelocity`

Also called: MPE velocity, pressure velocity.

Lets an MPE controller set each new arpeggiated note's velocity from how hard you press, or from the Y axis.

- Options: Disabled, Aftertouch, MPE Y.

### Randomizer

Each row is a chance or an amount of randomness per step. The descriptions follow the firmware's arpeggiator docs. Velocity Spread, Note Probability and Reverse Probability work on ordinary notes too, so they always show. The others need the arpeggiator on.

#### Lock Randomizer

`arpeggiator.randomizerLock`

Also called: lock, freeze random, seed lock.

Off rolls new random values for every note or step. On rolls them once and repeats them, so the clip sounds random but the same each time round. The firmware docs say a small change to one row rolls that row again.

- Options: Off, On.
- Not confirmed: the behaviour described here, which comes from the community firmware's arpeggiator docs, not the code.

#### Gate Spread

`defaultParams.spreadGate`

Also called: gate randomness, random gate.

Randomly lengthens or shortens each arpeggiated note around the Gate.

- Range: 0 to 50.
- Not confirmed: the behaviour described here, which comes from the community firmware's arpeggiator docs, not the code.

#### Octave Spread

`defaultParams.spreadOctave`

Also called: random octave, octave jump.

Randomly moves notes up by 0 to 3 octaves.

- Range: 0 to 50.

#### Velocity Spread

`defaultParams.spreadVelocity`

Also called: velocity randomness, humanize, random velocity.

Randomly raises or lowers each note's velocity.

- Range: 0 to 50.
- Try: 10 to 15 with a Velocity cable to the filter for repeats that don't all sound the same.
- Not confirmed: the behaviour described here, which comes from the community firmware's arpeggiator docs, not the code.

#### Ratchet Amount

`defaultParams.ratchetAmount`

Also called: ratchet, note burst, roll.

A ratchet repeats a step quickly within its own time. This sets the largest burst: 2, 4 or 8 notes.

- Range: 0 to 50.

#### Ratchet Probability

`defaultParams.ratchetProbability`

Also called: ratchet chance.

The chance that a step ratchets.

- Range: 0 to 50.
- Not confirmed: the behaviour described here, which comes from the community firmware's arpeggiator docs, not the code.

#### Chord Polyphony

`defaultParams.chordPolyphony`

Also called: chord size, chord notes.

The largest chord a step may become: a fifth, a triad, or a seventh chord. Chords happen only for notes in the song's scale, and only when that scale has 5 or more notes.

- Range: 0 to 50.

#### Chord Probability

`defaultParams.chordProbability`

Also called: chord chance.

The chance that a step plays as a chord, of up to Chord Polyphony's size.

- Range: 0 to 50.
- Not confirmed: the behaviour described here, which comes from the community firmware's arpeggiator docs, not the code.

#### Note Probability

`defaultParams.noteProbability`

Also called: note chance, probability, trig probability.

The chance that a note plays at all. New sounds start at 50, every note plays; lower values drop notes. With the arpeggiator it applies after Rhythm, to the steps that play.

- Range: 0 to 50.
- Not confirmed: the behaviour described here, which comes from the community firmware's arpeggiator docs, not the code.

#### Swap Probability

`defaultParams.swapProbability`

Also called: swap chance, random note.

The chance that a step plays a random note from the pattern instead of the next one.

- Range: 0 to 50.
- Not confirmed: the behaviour described here, which comes from the community firmware's arpeggiator docs, not the code.

#### Bass Probability

`defaultParams.bassProbability`

Also called: bass chance, bass note.

The chance that a step plays the lowest note of the pattern instead.

- Range: 0 to 50.
- Not confirmed: the behaviour described here, which comes from the community firmware's arpeggiator docs, not the code.

#### Glide Probability

`defaultParams.glideProbability`

Also called: glide chance, slide probability, tie.

The chance that a note holds until the next one starts. With Portamento above 0, that note glides into the next.

- Range: 0 to 50.
- Not confirmed: the behaviour described here, which comes from the community firmware's arpeggiator docs, not the code.

#### Reverse Probability

`defaultParams.reverseProbability`

Also called: reverse chance.

The chance that a note plays its sample backwards. It only affects a Sample oscillator.

- Range: 0 to 50.
- Not confirmed: the behaviour described here, which comes from the community firmware's arpeggiator docs, not the code.

## FX

These effects belong to the sound. The Song's own reverb is in the Not saved group.

### EQ

#### Bass

`defaultParams.equalizer.bass`

Also called: low shelf, bass boost, low EQ.

Turns the low end up or down. 25 is flat. In the firmware, 0 removes the bass band altogether.

- Range: 0 to 50.

#### Treble

`defaultParams.equalizer.treble`

Also called: high shelf, treble boost, high EQ.

Turns the high end up or down. 25 is flat.

- Range: 0 to 50.

#### Bass Frequency

`defaultParams.equalizer.bassFrequency`

Also called: low shelf frequency, bass corner.

Where the Bass control's band ends. Higher values let Bass act on higher frequencies.

- Range: 0 to 50.

#### Treble Frequency

`defaultParams.equalizer.trebleFrequency`

Also called: high shelf frequency, treble corner.

Where the Treble control's band starts.

- Range: 0 to 50.

### Distortion

#### Saturation

`clippingAmount`

Also called: drive, overdrive, soft clip, distortion.

Soft clipping on each voice, after the filters. Higher values drive harder.

- Range: 0 to 15. 0 is off.

#### Bitcrush

`defaultParams.bitCrush`

Also called: bit depth, bit reduction, lo-fi.

Reduces the bit depth for a gritty, digital sound.

- Range: 0 to 50. 0 is off.
- Not confirmed: how much each step changes the bit depth.

#### Decimation

`defaultParams.sampleRateReduction`

Also called: sample rate reduction, downsampling, aliasing, lo-fi.

Reduces the sample rate, which adds metallic aliasing tones.

- Range: 0 to 50. 0 is off.
- Not confirmed: how much each step changes the sample rate.

#### Wavefold

`defaultParams.waveFold`

Also called: wavefolder, folding, west coast.

Folds the top of the wave back down once it passes a limit, before the filters. It adds harmonics that move as you change the amount. The firmware docs say it does nothing to square waves and works best on sines and triangles.

- Range: 0 to 50. 0 takes it out of the signal path.
- Try: a Sine oscillator with Env 2 on Wavefold for a tone that brightens and dulls on each note.

### Mod-FX

#### Type

`modFXType`

Also called: modulation effect, chorus, flanger, phaser.

The modulation effect.

- Options: Disabled, Flanger, Chorus, Phaser, Stereo Chorus, Warble, Dimension, Grain. Each has its own entry under Mod-FX types below.

#### Depth

`defaultParams.modFXDepth`

Also called: mod depth, intensity, Grain Mix, mix.

How much the effect moves. On Chorus, Stereo Chorus and Dimension it's how far the delay time swings; on Phaser, how far the sweep goes. On Grain the Deluge renames it Grain Mix, the level of the grains.

- Range: 0 to 50.
- Shown for Chorus, Stereo Chorus, Grain, Phaser, Warble and Dimension. Flanger has none.

#### Rate

`defaultParams.modFXRate`

Also called: mod rate, mod speed, grain rate.

The speed of the effect's internal LFO. On Grain it sets the grain rate, which the firmware docs give as 0.5 Hz to 180 Hz.

- Range: 0 to 50.
- Hidden when Type is Disabled.

#### Feedback

`defaultParams.modFXFeedback`

Also called: mod feedback, regeneration, resonance, Pitch Spread.

On Flanger and Phaser, how much output goes back into the effect, which makes it more resonant. On Flanger the same control also sets the effect's mix, as a comment in the firmware notes. On Warble it brings in a comb filter. On Grain the Deluge renames it Pitch Spread. Low values make grains at the same pitch or octaves, and higher values add fifths and bigger jumps.

- Range: 0 to 50.
- Shown for Flanger, Phaser, Grain and Warble.

#### Offset

`defaultParams.modFXOffset`

Also called: delay offset, base delay, Grain Density.

On Chorus, Stereo Chorus and Dimension, the base delay time the effect swings around. Higher values sound more doubled and spacious. On Warble it sets the length of the comb filter. On Grain the Deluge renames it Grain Density, from sparse up to 8 layered grains.

- Range: 0 to 50.
- Shown for Chorus, Stereo Chorus, Grain, Warble and Dimension.

### Delay

#### Amount

`defaultParams.delayFeedback`

Also called: delay feedback, echo amount, repeats, regeneration, delay mix.

On the Deluge one control does a delay's two jobs. Amount sets both how loud the echoes are and how long they keep repeating. The file calls it `delayFeedback`.

- Range: 0 to 50. 0 turns the delay off.
- Try: 15 to 20 with Sync on `8th-dtted` for rhythmic echoes that stay out of the way.

#### Pingpong

`delay.pingPong`

Also called: ping pong, stereo bounce.

Bounces the echoes between left and right.

- Options: Off, On.

#### Sync

`delay.sync`

Also called: delay sync, tempo sync, delay division.

Locks the delay time to a note length at the current tempo.

- Options: Off, then note lengths with even, triplet and dotted versions.
- Unlike an LFO or the arpeggiator, a synced delay still reads Rate. At 25 the delay is exactly the synced length, and other values stretch or shrink it from there.

#### Rate

`defaultParams.delayRate`

Also called: delay time, echo time.

The delay time. Higher values make shorter delays and faster repeats.

- Range: 0 to 50.

#### Type

`delay.analog`

Also called: analog delay, tape delay, BBD, delay type.

Digital keeps the echoes clean. Analog runs each echo through a short filter and soft saturation, so repeats get darker and rougher as they fade, like a tape or bucket-brigade delay.

- Options: Digital, Analog.

### Stutter

Stutter grabs a short slice of the sound and repeats it while you hold the Deluge's stutter control. The Editor sets how stutter behaves but has no way to start one.

#### Rate

`defaultParams.stutterRate`

Also called: stutter length, beat repeat, slice length.

How long the repeated slice is. With Quantize on, the Deluge shows the five values 0, 12, 25, 37 and 50 as 4ths, 8ths, 16ths, 32nds and 64ths. The Editor shows the number.

- Range: 0 to 50.

#### Direction

`stutter.direction`

Also called: stutter reverse, ping pong.

The order the slice plays in.

- Options: Forward, Reversed, Forw-Ping, Rvrs-Ping. The ping options go back and forth.
- The Deluge's menu also has Use Song Settings, which the preset file doesn't store. Each time a preset loads it starts on Use Song Settings, and choosing a direction here turns that off.
- Not confirmed: what a preset's saved direction does once a load resets it to Use Song Settings.

#### Quantize

`stutter.quantized`

Also called: stutter quantize, stutter sync.

Snaps the slice length to note lengths and the stutter's timing to the beat.

- Options: Off, On.
- Shown only after a Direction is chosen.

### Reverb send

#### Amount

`defaultParams.reverbAmount`

Also called: reverb send, reverb level, wet, space.

How much of this sound goes to the reverb. The reverb itself belongs to the Song, not the preset; its settings are in Song reverb under Not saved.

- Range: 0 to 50.

### Compressor

A compressor turns the sound down when it gets loud, which evens out the level. This one belongs to the sound.

The Deluge shows five of these rows in real units, and the Editor shows the knob position, 0 to 128. The ranges below come from the firmware's formulas.

#### Threshold

`defaultParams.compressorThreshold`

Also called: compressor threshold, level.

How loud the sound must be before the compressor acts. Higher values set a lower threshold, so more of the sound gets compressed. The firmware docs say 0 is 0 dBFS and 50 about −90 dBFS. I couldn't check those numbers in the code.

- Range: 0 to 50.
- Not confirmed: the firmware docs' 0 dBFS to about −90 dBFS.

#### Ratio

`audioCompressor.ratio`

Also called: compression ratio.

How hard the compressor pushes down on the level above the threshold.

- Range in the Editor: 0 to 128. The Deluge shows 2:1 at 0, up to about 256:1.

#### Blend

`audioCompressor.compBlend`

Also called: parallel compression, wet/dry, mix, New York compression.

The mix of compressed and dry sound, for parallel compression.

- Range in the Editor: 0 to 128. The Deluge shows 0% to 100%.

#### Attack

`audioCompressor.attack`

Also called: compressor attack.

How fast the compressor reacts when the sound gets loud.

- Range in the Editor: 0 to 128. The Deluge shows about 0.5 ms to 63 ms.

#### Release

`audioCompressor.release`

Also called: compressor release.

How fast the compressor lets go once the sound drops.

- Range in the Editor: 0 to 128. The Deluge shows 50 ms to about 364 ms.

#### Hpf

`audioCompressor.compHPF`

Also called: sidechain filter, detector HPF, sidechain HPF.

A high-pass filter on what the compressor listens to, not on the sound. Raising it stops the bass from setting off the compressor, so more low end comes through.

- Range in the Editor: 0 to 128. The Deluge shows 0 Hz to about 103 Hz.

### Sidechain

The sidechain is an envelope that dips each time a sidechain hit arrives, and you patch it somewhere to make the sound pump. A note from any sound in the song with its sidechain send on makes a hit. On the Deluge, that's usually a kit's kick row. The preset has no send of its own, so the sound doesn't duck itself.

#### Volume ducking

`compressor->defaultParams.volume`

Also called: ducking, pumping, sidechain compression, sidechain amount.

A shortcut row for one patch cable, Sidechain to the sound's volume after its reverb send. This cable doesn't duck what the sound sends to the reverb. The reverb has its own ducking, Song reverb › Volume ducking, and on Auto, the default, it copies this cable. The sidechain source sits at 0 and goes negative on a hit, so a positive amount turns the sound down on each hit and a negative amount makes it swell.

- Range: −50.00 to +50.00. 0 deletes the cable.
- The file names the sidechain source `compressor`.
- Try: +25.00 with Shape around 20 and a kick in a Setup for a pumping pad.
- Not confirmed: what triggers the sidechain when the Editor sound plays in the app.

#### Sync

`sidechain.sync`

Also called: sidechain tempo sync.

Scales Attack and Release to the tempo. It doesn't make the sidechain fire on the beat by itself, since hits still come from notes.

- Options: Off, then the even note lengths only. The sidechain offers the first 10 options.

#### Shape

`defaultParams.compressorShape`

Also called: ducking curve, sidechain curve.

The curve of the recovery after a hit, from a straight line to a curve that stays down longer before it comes back.

- Range: 0 to 50.

#### Attack

`sidechain.attack`

Also called: sidechain attack, duck speed.

How fast the envelope dips after a hit. At 0 it jumps straight down and goes into its recovery.

- Range: 0 to 50.

#### Release

`sidechain.release`

Also called: sidechain release, recovery.

How long the envelope takes to come back up.

- Range: 0 to 50.

## Output

### MIDI out

#### Channel

`midiOutput.channel`

Also called: MIDI out, MIDI channel, output channel.

On the Deluge, the sound also sends the notes it plays out over MIDI on this channel. The Engine drops the firmware's own MIDI output, so in the app nothing is sent. The setting still saves with the preset, and takes effect once the preset is on a Deluge.

- Range: Off, or 1 to 16.

## Not saved

This group shows only when the Engine offers it, folded closed and marked "For trying only: not saved". Its values let you hear the sound with a reverb and bend ranges the preset doesn't store. They never go into the file, the recovery copy or Undo.

### Song reverb

The reverb belongs to the Song, so changing it changes it for every Binding in the Setup as well. It goes back to the FX song's reverb, or the blank song's, when the sound closes, when the FX song changes and when the Engine restarts.

#### Room Size

`song.reverb.roomSize`

Also called: room, size, decay, reverb time.

How big the space sounds, and so how long the tail lasts. The Deluge calls it Time on the Mutable and Digital models.

- Range: 0 to 50.
- Not confirmed: how each reverb model uses it beyond the general meaning.

#### Damping

`song.reverb.dampening`

Also called: damping, high damping, darkness.

How fast the high frequencies fade in the tail. More damping sounds darker and softer.

- Range: 0 to 50.
- Not confirmed: how each reverb model uses it beyond the general meaning.

#### Width

`song.reverb.width`

Also called: stereo width, Diffusion.

On Freeverb, the stereo width of the tail. The Deluge labels it Diffusion for the Mutable and Digital models; the Editor always shows Width.

- Range: 0 to 50.
- Not confirmed: how each reverb model uses it beyond the general meaning.

#### Model

`song.reverb.model`

Also called: reverb type, algorithm, Freeverb, Mutable, Rings.

Which reverb algorithm runs. Freeverb is the original Deluge reverb. Mutable is adapted from the reverb in Mutable Instruments' Rings module and is the default for new songs. Digital is the newest model.

- Options: Freeverb, Mutable, Digital.

#### Pan

`song.reverb.pan`

Also called: reverb pan.

Where the reverb's output sits between left and right.

- Range: −25 to +25.

#### Hpf

`song.reverb.hpf`

Also called: reverb low cut.

Cuts low frequencies from the reverb, so it doesn't muddy the bass.

- Range: 0 to 50.
- Shown for the Mutable and Digital models.

#### Lpf

`song.reverb.lpf`

Also called: reverb high cut.

Cuts high frequencies from the reverb. The firmware docs say 50, the default, is 20 kHz on the Mutable model.

- Range: 0 to 50.
- Shown for the Mutable and Digital models.
- Not confirmed: the 20 kHz figure, which comes from the firmware docs alone.

#### Volume ducking

`song.reverb.compressor.volume`

Also called: reverb ducking, reverb sidechain.

How far sidechain hits duck the reverb. Auto copies the ducking amount, shape, attack, release and sync from the sound that sends the most reverb.

- Range: Auto, or 0 to 50.

#### Shape

`song.reverb.compressor.shape`

The reverb sidechain's recovery curve, as the sound's Sidechain Shape.

- Range: 0 to 50.
- Hidden while Volume ducking is Auto.

#### Attack

`song.reverb.compressor.attack`

How fast the reverb ducks after a hit.

- Range: 0 to 50.
- Hidden while Volume ducking is Auto.

#### Release

`song.reverb.compressor.release`

How long the reverb takes to come back.

- Range: 0 to 50.
- Hidden while Volume ducking is Auto.

#### Sync

`song.reverb.compressor.sync`

Scales the reverb sidechain's timing to the tempo.

- Options: Off, then the even note lengths only.
- Hidden while Volume ducking is Auto.

### Bend range

These belong to the clip on the Deluge. In the app they go back when the sound closes. The clip's Play direction, `clip.sequenceDirection`, is in the catalogue too, but the Editor doesn't show it.

#### Normal

`clip.bendRange`

Also called: pitch bend range, bend.

How far a pitch-bend wheel bends the whole sound, in semitones each way.

- Range: 0 to 96 semitones.

#### Poly / Finger / MPE

`clip.bendRangeMPE`

Also called: MPE bend range, per-note bend, finger bend.

How far per-note pitch bend from an MPE controller bends a single note.

- Range: 0 to 96 semitones.

## Synth modes

#### Subtractive

`mode` = `subtractive`

Also called: subtractive synthesis, analog style.

The usual analog-style layout. Two oscillators, plus noise, are mixed by level, then shaped by the filters and Envelope 1. It's the only mode that offers Sample, DX7 and Input oscillators.

#### Fm

`mode` = `fm`

Also called: frequency modulation, FM synthesis, DX style.

Frequency modulation. Both oscillators become sine carriers, and two sine modulators bend their pitch at audio rate. The carriers' Type, Pulse Width, Wave-index and Noise level hide, and the FM modulator modules appear. The filters still work. FM is good at bells, electric pianos, plucked metal and glassy pads.

#### Ringmod

`mode` = `ringmod`

Also called: ring modulation, ring modulator, multiply.

Multiplies oscillator 1 by oscillator 2. The result holds the sum and the difference of their frequencies rather than the original pitches, which gives metallic, bell-like or clangorous tones. Osc1 level and Osc2 level hide, because nothing is mixed. Oscillator sync still works on oscillator 2.

- Try: two sines, oscillator 2 at +7 semitones and a few cents off, for a bell.

## Oscillator types

The keys are `osc1.type` and `osc2.type`; the value is in backticks after each name.

#### Sine

`sine`

Also called: sine wave, pure tone.

The purest wave, a single frequency with no harmonics. Filters have little to remove from it, so it's best for sub-bass, FM-style tones, wavefolding and ring mod.

#### Triangle

`triangle`

Also called: triangle wave.

Soft and hollow, with a few odd harmonics. Brighter than a sine, much duller than a square.

#### Square

`square`

Also called: square wave, pulse wave.

Hollow and woody, with odd harmonics. Pulse Width on a Square gives a true pulse wave.

#### Analog square

`analogSquare`

Also called: analog square wave.

A square read from tables of an analog-style square wave, rather than the mathematical shape. Pulse Width stretches the cycle and cuts it off, a pulse built from the analog shape rather than the Square's mathematical one.

#### Saw

`saw`

Also called: sawtooth, saw wave, ramp.

Bright and buzzy, with every harmonic. The usual start for leads, basses and strings through a low-pass filter.

#### Analog saw

`analogSaw`

Also called: analog sawtooth.

A saw read from tables of an analog-style saw wave. When the processor is very busy the firmware may swap high notes to the plain Saw, since the two sound close up there.

#### Wavetable

`wavetable`

Also called: wavetable synthesis.

Plays a wavetable file, a set of single-cycle waves; Wave-index moves through them. It makes no sound without a file, and the app can't load one yet.

#### Sample

`sample`

Also called: sampler, sample playback.

Plays an audio file. Its own rows appear: Reverse, Repeat Mode, Speed, Pitch/Speed, Interpolation, Start-point and End-point. Subtractive only. The app can't load samples yet.

#### Dx7

`dx7`

Also called: DX7, six-operator FM.

A full six-operator DX7 voice inside one oscillator, which can still use the Deluge's filters. Oscillator 1 and Subtractive only. Its parameters are greyed in the app.

#### Input

`inLeft` · `inRight` · `inStereo`

Also called: audio input, line in, mic, external input.

Plays the Deluge's audio input through the synth, so you can filter and envelope a live signal. The Editor offers one Input, which stores `inLeft`. A preset that holds `inRight` or `inStereo` shows as Input (right) or Input (stereo). On the Deluge, with something plugged in, the menu offers all three. Subtractive only. I couldn't confirm what an Input oscillator hears in the app.

- Not confirmed: what an Input oscillator hears in the app.

## Filter modes

The keys are `lpfMode` and `hpfMode`.

#### 12dB Ladder

`12dB`

Also called: 2-pole, 12 dB per octave, ladder.

A gentle low-pass modelled on a transistor ladder filter, cutting 12 dB per octave above the cutoff. LPF morph is Drive here.

#### 24dB Ladder

`24dB`

Also called: 4-pole, 24 dB per octave, Moog-style ladder.

A steeper low-pass ladder at 24 dB per octave, the classic thick analog filter. LPF morph is Drive here.

#### Drive

`24dBDrive`

Also called: hot ladder, overdriven filter.

The 24 dB ladder driven hot, with extra saturation inside the filter and a little slow noise on the cutoff to make it less static. LPF morph adds more drive.

#### SVF Bandpass

`SVF_Band`

Also called: state variable filter, bandpass, BPF.

A state-variable filter, which the firmware docs say distorts much less than the ladders. On the Lpf slot it moves from low-pass at morph 0 to band-pass at 25 to high-pass at 50; on the Hpf slot the other way round.

#### SVF Notch

`SVF_Notch`

Also called: band reject, band stop, notch.

The state-variable filter blending low-pass and high-pass. At morph 25 the two meet in equal parts and cut a notch at the cutoff; at the ends it's a plain low-pass or high-pass.

#### HP Ladder

`HPLadder`

Also called: high-pass, HPF, low cut.

A high-pass ladder filter. HPF Morph on it is FM: the audio moves the cutoff.

#### Off

`Off`

No filter in this slot. Its other rows hide.

## LFO shapes

The keys are `lfo1.type` to `lfo4.type`.

#### Sine

`sine`

A smooth swing up and down.

#### Triangle

`triangle`

Straight lines up and down, the same swing as a sine with sharper turns.

#### Square

`square`

Jumps between two values, for trills and on-off effects.

#### Saw

`saw`

Ramps one way, then jumps back.

#### S&H

`sah`

Also called: sample and hold, S/H, random steps.

Sample and hold. Picks a new random value at the start of each cycle and holds it until the next.

- Try: S&H on Lpf Frequency, synced to `16th-notes`, for the classic random filter steps.

#### Random Walk

`rwalk`

Also called: random walk, drift, brownian.

Starts at zero and takes a small random step up or down each cycle, with a pull back toward zero the further it wanders.

#### Warble

`warbler`

Also called: smooth random, drift, wander.

A smooth random curve that glides toward a new random target, picked twice per Rate cycle, with no sudden jumps. It's the wave inside the Warble Mod-FX.

## Mod-FX types

The key is `modFXType`.

#### Disabled

`none`

No modulation effect.

#### Flanger

`flanger`

A very short delay with fixed sweep and Feedback for the resonance, giving a jet-like whoosh. It has no Depth or Offset.

#### Chorus

`chorus`

A short delay whose time swings, mixed with the dry sound, so it sounds like several players.

#### Phaser

`phaser`

Sweeping notches in the spectrum, with Depth for the sweep and Feedback for resonance.

#### Stereo Chorus

`StereoChorus`

At this firmware Stereo Chorus renders the same as Chorus. The changelog says Depth sets its width.

#### Warble

`TapeWarble`

Also called: tape warble, wow and flutter.

From the firmware docs: a randomly drifting vibrato plus a comb filter, like a tape warbling or getting chewed. With Depth and Feedback at 0 it does nothing. The docs' tape setting is Rate about 15, Depth 5 to 10, Feedback 0 to 2 and Offset 25.

#### Dimension

`dimension`

Also called: Dimension D, widener.

A Boss/Roland-style dimension effect, a gentle stereo widener. The firmware docs say its controls work as Chorus does.

#### Grain

`grainFX`

Also called: granular, grains.

Granular. It plays the sound back as many short grains at different pitches. Depth, Feedback and Offset act as Grain Mix, Pitch Spread and Grain Density.

## Patching words

#### Patch cable

Also called: mod route, modulation, mod matrix entry, connection.

A modulation route from a source, such as an LFO or an envelope, to a destination, usually a Setting, with an amount and a polarity. A sound holds at most one cable per source and destination.

- Its key is `source->destination`, for example `envelope2->defaultParams.lpfFrequency`.
- A file from firmware older than 4.0.0, or with no version, that has no Aftertouch, MPE X or MPE Y cable loads with two added: Aftertouch → Volume, and MPE Y → Lpf Frequency, or → FM Mod1 level in FM. A file saved today gets nothing added.

#### Modulation source

Also called: mod source, modulator, source.

The thing that moves a cable's destination. The Editor just says "source". There are 15, each with its own entry below.

#### Destination

Also called: mod destination, target.

What a cable moves. Most destinations are Settings and show by their module and row, like "LPF · Frequency". A few have no Setting of their own and show as Pitch, Osc 1 · Pitch, Osc 2 · Pitch, FM mod 1 · Pitch, FM mod 2 · Pitch, Volume (per voice), Volume (post FX) and Volume (post reverb send).

- Pitch is the whole voice's pitch, which the Master Transpose row patches to.
- The three volume destinations appear only on cables a file already holds. The Editor's menus never make them.

#### Amount

Also called: mod amount, depth, strength, intensity.

How strongly the source moves the destination, and in which direction. A negative amount turns the source upside down.

- Range: −50.00 to +50.00. 0 deletes the cable. A new cable starts at +25.00.

#### Polarity

Also called: bipolar, unipolar.

Bipolar lets the source swing both sides of zero, pushing the destination both up and down. Unipolar shifts the source to run from zero upwards only, so it only adds.

- Options: Bipolar, Unipolar. A new cable from Aftertouch starts Unipolar. In the app every other new cable starts Bipolar. On the Deluge that follows a user setting, except for MPE X, MPE Y and Sidechain, which always start Bipolar.
- MPE X and MPE Y have no polarity; the Editor shows "No polarity", as the Deluge ignores it for them.

#### New cable

The Patch cables module's button for making a cable in two steps. Pick a source, then a destination from those that source may reach now. A row's cable button works from the other end and lists the sources that may patch to that row.

#### Cable on a cable's amount

A cable whose destination is another cable's amount, so one source controls how much another moves its target. The Editor writes it like "LFO 1 → Velocity → Volume amount". A per-voice source may only control a cable that goes to a per-voice destination.

#### Per sound and per voice

Also called: global, local, per note, mono, poly modulation.

A per-sound source has one value for the whole sound: LFO 1, LFO 3 and Sidechain. Every other source is per voice and has its own value for each note. The same split applies to Settings. The per-sound ones are the delay's Amount and Rate, the reverb send Amount, Mod-FX Depth and Rate, LFO 1 and LFO 3 Rate, the arpeggiator's Rate and the master Volume. The firmware won't let a per-voice source patch to a per-sound Setting, since it couldn't know which note to follow.

#### Greyed cable

A cable the firmware doesn't allow but a file already holds. The Editor keeps and saves it, greys its amount and polarity, and lets you delete it.

### Sources

The source's name as the Editor shows it, then its file name.

#### Env 1 · Env 2 · Env 3 · Env 4

`envelope1` · `envelope2` · `envelope3` · `envelope4`

Also called: envelope, ADSR, mod envelope.

The four envelopes, one copy per note. Never allowed onto the per-voice volume.

#### LFO 1 · LFO 3

`lfo1` · `lfo3`

Also called: global LFO.

The per-sound LFOs.

#### LFO 2 · LFO 4

`lfo2` · `lfo4`

Also called: per-voice LFO, local LFO.

The per-voice LFOs. They restart at each note-on: from the bottom for Sine, Triangle and Saw, from the top for Square. The random shapes start afresh.

#### Sidechain

`compressor`

Also called: sidechain envelope, ducker.

The sidechain envelope: 0 at rest, dipping negative on each hit. See Sidechain under FX.

#### Velocity

`velocity`

Also called: key velocity, note velocity.

How hard the note was played, fixed for the length of the note. It's centred on velocity 64: softer notes give negative values and harder notes positive ones on a bipolar cable.

- Try: a Velocity cable to Lpf Frequency at +10.00 for harder notes that sound brighter.

#### Aftertouch

`aftertouch`

Also called: pressure, channel pressure, poly pressure.

Key pressure while the note is held, from a keyboard that sends it, per note on an MPE controller.

#### Note

`note`

Also called: key tracking, keyboard tracking, note number.

The pitch of the note, centred on MIDI note 64. Higher notes give higher values.

- Try: a Note cable to Lpf Frequency at a small positive amount for high notes that aren't duller than low ones.

#### Random

`random`

Also called: random per note, random value.

A new random value at each note-on, held for that note.

- Try: a Random cable to Pan at a small amount for notes that each land in a slightly different place.

#### MPE X

`x`

Also called: pitch bend, per-note bend.

Per-note pitch bend from an MPE controller, combined with the channel's pitch bend. The firmware refuses MPE X to Pitch, since pitch bend is built in.

#### MPE Y

`y`

Also called: slide, timbre, CC74, mod wheel, CC1.

The Y axis of an MPE controller, sliding your finger up or down a key. In the firmware a mod wheel, CC1, on the sound's channel drives the same source.

## The app's words

#### Starting sound

Also called: init patch, starting point.

A preset made as a place to start designing from, not a finished sound. The Editor's Starting sound… button opens the template list, Roll an area…, Roll number… and Roll history….

#### Template

A built-in starting point a roll draws from, made of a base sound, the Settings it keeps fixed and the ranges it draws the rest from. You never open or edit one. There are nine: Bass, Lead, Pad, Pluck, Keys, Bell, Texture/Drone, FX/Noise and Blank. Keys and Bell use FM, FX/Noise ring mod, Blank the Deluge's own new synth, and the rest Subtractive. Every template keeps the volume, synth mode, polyphony and voice count fixed and leaves the arpeggiator off.

#### Roll

Also called: randomise, generate, dice.

Makes a new Starting sound by drawing a template's Settings at random within its ranges. The button reads "Rolling…" while it works. The result opens unsaved, named after the template and its Roll number, and plays a C3 for one second. A roll that fails the app's checks on level and silence draws again. Not the Deluge's drum Roll.

#### Roll number

Also called: seed.

The number a roll was drawn from. The same template and Roll number give the same Starting sound in the same version of the app. Type one in Roll number… to make a sound again.

#### Area roll

Also called: partial roll, randomise section.

Roll an area… draws one area of the open sound again and keeps the rest. The result arrives as one edit, so Undo takes it back.

- Oscillators: both oscillators, the FM modulators, the Mixer with Noise level, and the unison Number, Detune and Spread.
- Filter: the Filters module.
- Envelopes: Envelopes 1 to 4.
- Modulation: the LFOs, Vibrato, the Sidechain's Volume ducking, and the patch cables the template lists.
- FX: EQ, Distortion, Mod-FX, Delay, Stutter, the reverb send Amount, the Compressor and the Sidechain's Sync, Shape, Attack and Release.
- A sound that wasn't rolled asks which template's ranges to use.

#### Roll history

The last 10 rolls this session, newest first, plus "Before rolling", the sound you had before the first roll. Tap one to open it. It isn't kept when you quit.

#### Show hidden

Also called: hidden settings, unused settings.

Brings back the Settings the sound doesn't use right now, greyed and read-only, each with the reason it's hidden. Without it, a module ends with a "Hidden in" line, and a module with nothing to show leaves the list with a one-line reason.

#### Not editable in the app yet

A greyed row the Editor can't change yet, such as DX7 parameters or a sample's Start-point.

#### Not saved

The module group for values the preset doesn't store, the Song reverb and the Bend ranges, marked "For trying only: not saved". See the Not saved section.

#### Edited

Also called: unsaved, modified, dirty.

The preset bar's tag when the sound has changes you haven't saved. It reads Saved once you save. A sound with no file yet shows "Unsaved" where the file name goes. Unsaved work survives a restart or quitting the app through the recovery copy, but that isn't a save.

#### Send

Also called: upload, transfer, sysex.

Send to Deluge, shortened to Send on a narrow window, copies the sound's saved file to the same place on a Deluge's card over MIDI. It shows only when a Deluge is connected and needs community firmware 1.3.0 or later on the Deluge. It sends the saved file, so unsaved edits stay behind. If the Deluge already has a file there, choose Replace or Keep both. "Sent" means the copy arrived. A preset the Deluge already has loaded keeps its old version until you load it again.

## What I couldn't confirm

These entries hold claims I couldn't check in the firmware's code. They're marked in place too.

- Polyphony, Auto. The description comes from reading `Sound::noteOn`; no doc describes Auto.
- Filters, Frequency and Resonance. The Hz behind each step, and what the resonance models.
- Compressor, Threshold. The firmware docs' 0 dBFS to about −90 dBFS.
- Sidechain. What triggers it when the Editor sound plays in the app: the preset has no sidechain send, and I didn't trace which sounds in a Setup or Piece send one.
- Interpolation. The firmware docs say it applies "when timestretching"; my reading is that it applies whenever audio plays at another speed.
- Unison, Spread. How far left and right the outer copies go at 50.
- Envelope and LFO times. The real times and rates behind 0 to 50.
- Song reverb, Room Size, Damping and Width. How each model uses them beyond the general meaning; the Lpf's 20 kHz comes from the docs alone.
- The Randomizer rows other than Octave Spread, Ratchet Amount and Chord Polyphony, and how the arpeggiator plays a Rhythm. These come from the community firmware's arpeggiator docs, not the code.
- Stutter, Direction. What a preset's saved direction does after a load resets it to Use Song Settings.
- Input oscillators. What they hear in the app.
- Bitcrush and Decimation. How much each step changes the bit depth or sample rate.
