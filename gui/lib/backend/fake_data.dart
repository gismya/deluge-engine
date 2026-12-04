import 'dart:math';

import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;

/// Fake card catalog, genres, Palettes, peaks, Sections, and notes for
/// [FakeBackend]. Contains factory preset names only (no audio, spec §8).
const List<String> fakeSynthNames = [
  '000 Rich Saw Bass',
  '001 Sync Bass',
  '002 Basic Square Bass',
  '003 Synthwave Bass',
  '004 Dubby Bass',
  '005 Sweet Mono Bass',
  '006 Vaporwave Bass',
  '007 Detuned Saw Bass',
  '008 FM Rich Distorted Bass',
  '009 Hoover Bass',
  '012 Blunt Sync Bass',
  '015 Resonant Filter Bass',
  '017 Impact Saw Lead',
  '018 Rich Saw Lead',
  '020 Soft Saw Lead',
  '026 PW Organ',
  '037 Echo Chord',
  '047 Basic Dirty Bass',
  '050 FM Basic Bass',
  '058 FM Rising Attack',
  '067 Marimba',
  '068 FM Bells 1',
  '072 Kyoto Phono',
  '082 Short Sharp Delay',
  '083 Dark Chorus',
  '086 Techno Organ',
  '097 Saturated Filter',
  '126 Dark FM Pad',
  '131 Warm Strings',
  '139 Detuned Saw Pad',
  '142 Phaser',
  '148 Warm 5th Pad',
  '149 Cold 5th Pad',
  '151 Radiant FM Pad',
  '153 FM Modulation Pad',
  '165 Acid Arp',
  '167 FM Metallic Bass Arp',
];

const List<String> fakeKitNames = [
  '000 TR-808',
  '001 DDD-1',
  '002 SDS-5',
  '003 TR-909',
  '004 R-50',
  '005 R-100',
  '006 LD',
  '007 HR-16B',
  '009 RX-5',
  '010 XV-5080',
  '014 CR-78',
];

/// Songs on the fake card, for the Setup's FX song (spec §5.1). Made-up
/// names: no factory song is named or read.
const fakeSongNames = <String>[
  'Dub Echoes',
  'Glass Hall',
  'Night Drive',
  'Tape Room',
  'SKETCHES/Slow Bloom',
];

pb.Catalog buildFakeCatalog() => pb.Catalog(
      synths: [
        for (final name in fakeSynthNames)
          pb.PresetEntry(path: 'SYNTHS/$name.XML', name: name),
      ],
      kits: [
        for (final name in fakeKitNames)
          pb.PresetEntry(path: 'KITS/$name.XML', name: name),
      ],
      songs: [
        for (final name in fakeSongNames)
          pb.PresetEntry(
            path: 'SONGS/$name.XML',
            name: name.split('/').last,
          ),
      ],
    );

List<pb.PaletteEntry> _synthPalette(List<(String, int)> entries) => [
      for (final (name, weight) in entries)
        pb.PaletteEntry(path: 'SYNTHS/$name.XML', weight: weight),
    ];

List<pb.PaletteEntry> _samplePalette(List<(String, int)> entries) => [
      for (final (name, weight) in entries)
        pb.PaletteEntry(path: 'SAMPLES/DRUMS/$name.wav', weight: weight),
    ];

List<pb.LaneInfo> _drumLanes() => [
      pb.LaneInfo(
        index: 0,
        name: 'Kick',
        palette: _samplePalette([
          ('909 Kick', 3),
          ('Deep Sky Kick HQ', 1),
          ('Deep Sky Kick distorted', 1),
          ('808 Kick distorted', 1),
        ]),
      ),
      pb.LaneInfo(
        index: 1,
        name: 'Snare',
        palette: _samplePalette([
          ('909 Snare', 3),
          ('XV5080 Snare dry', 1),
          ('DDD1 Snare dry', 1),
        ]),
      ),
      pb.LaneInfo(
        index: 2,
        name: 'Rim',
        palette: _samplePalette([
          ('909 Rim', 2),
          ('808 Rim', 1),
          ('DDD1 Rim', 1),
        ]),
      ),
      pb.LaneInfo(
        index: 3,
        name: 'Closed hat',
        palette: _samplePalette([
          ('909 Closed Hat', 3),
          ('808 Closed Hat', 1),
          ('DDD1 Closed Hat', 1),
        ]),
      ),
      pb.LaneInfo(
        index: 4,
        name: 'Open hat',
        palette: _samplePalette([
          ('909 Open Hat', 3),
          ('808 Open Hat', 1),
          ('DDD1 Open Hat', 1),
        ]),
      ),
      pb.LaneInfo(
        index: 5,
        name: 'Crash',
        palette: _samplePalette([
          ('909 Crash', 3),
          ('XV5080 Crash', 1),
          ('DDD1 Crash', 1),
        ]),
      ),
      pb.LaneInfo(
        index: 6,
        name: 'Tom',
        palette: _samplePalette([
          ('909 Tom', 2),
          ('808 Tom', 1),
        ]),
      ),
    ];

List<pb.LaneInfo> _fxLanes() => [
      pb.LaneInfo(
        index: 12,
        name: 'Riser',
        palette: [
          pb.PaletteEntry(
            path: 'SYNTHS/GENERATIVE/FX/GEN Riser.XML',
            weight: 1,
          ),
        ],
      ),
      pb.LaneInfo(
        index: 13,
        name: 'Fall',
        palette: [
          pb.PaletteEntry(
            path: 'SYNTHS/GENERATIVE/FX/GEN Fall.XML',
            weight: 1,
          ),
        ],
      ),
      pb.LaneInfo(
        index: 14,
        name: 'Impact',
        palette: [
          pb.PaletteEntry(
            path: 'SYNTHS/GENERATIVE/FX/GEN Impact.XML',
            weight: 1,
          ),
        ],
      ),
    ];

pb.Genres buildFakeGenres() => pb.Genres(
      genres: [
        pb.GenreInfo(
          id: 'techno-acid',
          name: 'Acid techno',
          parts: [
            pb.PartInfo(
              index: 0,
              name: 'ACID',
              role: 'Bass',
              palette: _synthPalette([
                ('165 Acid Arp', 3),
                ('015 Resonant Filter Bass', 2),
                ('097 Saturated Filter', 2),
                ('005 Sweet Mono Bass', 1),
              ]),
            ),
            pb.PartInfo(
              index: 1,
              name: 'DRONE',
              role: 'Pad',
              palette: _synthPalette([
                ('148 Warm 5th Pad', 2),
                ('126 Dark FM Pad', 2),
                ('139 Detuned Saw Pad', 2),
                ('149 Cold 5th Pad', 1),
              ]),
            ),
            pb.PartInfo(
              index: 2,
              name: 'DRUMS',
              role: 'Drums',
              lanes: _drumLanes(),
            ),
            pb.PartInfo(
              index: 3,
              name: 'FX',
              role: 'FX',
              lanes: _fxLanes(),
            ),
          ],
        ),
        pb.GenreInfo(
          id: 'techno-melodic',
          name: 'Melodic techno',
          parts: [
            pb.PartInfo(
              index: 0,
              name: 'BASS',
              role: 'Bass',
              palette: _synthPalette([
                ('000 Rich Saw Bass', 3),
                ('047 Basic Dirty Bass', 2),
                ('012 Blunt Sync Bass', 1),
                ('050 FM Basic Bass', 1),
              ]),
            ),
            pb.PartInfo(
              index: 1,
              name: 'PAD',
              role: 'Pad',
              palette: _synthPalette([
                ('153 FM Modulation Pad', 3),
                ('139 Detuned Saw Pad', 2),
                ('151 Radiant FM Pad', 2),
                ('142 Phaser', 1),
              ]),
            ),
            pb.PartInfo(
              index: 2,
              name: 'ARP',
              role: 'Lead',
              palette: _synthPalette([
                ('167 FM Metallic Bass Arp', 3),
                ('058 FM Rising Attack', 2),
                ('068 FM Bells 1', 2),
                ('067 Marimba', 1),
              ]),
            ),
            pb.PartInfo(
              index: 3,
              name: 'DRUMS',
              role: 'Drums',
              lanes: _drumLanes(),
            ),
            pb.PartInfo(
              index: 4,
              name: 'FX',
              role: 'FX',
              lanes: _fxLanes(),
            ),
          ],
        ),
        pb.GenreInfo(
          id: 'techno-dub',
          name: 'Dub techno',
          parts: [
            pb.PartInfo(
              index: 0,
              name: 'SUB',
              role: 'Bass',
              palette: _synthPalette([
                ('002 Basic Square Bass', 3),
                ('050 FM Basic Bass', 2),
                ('047 Basic Dirty Bass', 1),
              ]),
            ),
            pb.PartInfo(
              index: 1,
              name: 'STAB',
              role: 'Chords',
              palette: _synthPalette([
                ('037 Echo Chord', 3),
                ('082 Short Sharp Delay', 2),
                ('072 Kyoto Phono', 1),
              ]),
            ),
            pb.PartInfo(
              index: 2,
              name: 'PAD',
              role: 'Pad',
              palette: _synthPalette([
                ('131 Warm Strings', 3),
                ('139 Detuned Saw Pad', 2),
                ('126 Dark FM Pad', 2),
              ]),
            ),
            pb.PartInfo(
              index: 3,
              name: 'DRUMS',
              role: 'Drums',
              lanes: _drumLanes(),
            ),
            pb.PartInfo(
              index: 4,
              name: 'FX',
              role: 'FX',
              lanes: _fxLanes(),
            ),
          ],
        ),
        pb.GenreInfo(
          id: 'techno-detroit',
          name: 'Detroit techno',
          parts: [
            pb.PartInfo(
              index: 0,
              name: 'BASS',
              role: 'Bass',
              palette: _synthPalette([
                ('047 Basic Dirty Bass', 3),
                ('000 Rich Saw Bass', 2),
                ('007 Detuned Saw Bass', 1),
                ('008 FM Rich Distorted Bass', 1),
              ]),
            ),
            pb.PartInfo(
              index: 1,
              name: 'STRINGS',
              role: 'Pad',
              palette: _synthPalette([
                ('131 Warm Strings', 3),
                ('139 Detuned Saw Pad', 2),
                ('126 Dark FM Pad', 2),
              ]),
            ),
            pb.PartInfo(
              index: 2,
              name: 'STAB',
              role: 'Chords',
              palette: _synthPalette([
                ('086 Techno Organ', 3),
                ('037 Echo Chord', 2),
                ('026 PW Organ', 1),
                ('083 Dark Chorus', 1),
              ]),
            ),
            pb.PartInfo(
              index: 3,
              name: 'MOTIF',
              role: 'Lead',
              palette: _synthPalette([
                ('167 FM Metallic Bass Arp', 3),
                ('058 FM Rising Attack', 2),
                ('068 FM Bells 1', 2),
                ('067 Marimba', 1),
              ]),
            ),
            pb.PartInfo(
              index: 4,
              name: 'DRUMS',
              role: 'Drums',
              lanes: _drumLanes(),
            ),
            pb.PartInfo(
              index: 5,
              name: 'FX',
              role: 'FX',
              lanes: _fxLanes(),
            ),
          ],
        ),
      ],
    );

/// Generates deterministic fake [pb.PeakPair]s (~2000 pairs) shaped across
/// musical Sections so waveforms look realistic and repeatable.
List<pb.PeakPair> buildFakePeaks(int seed, {int count = 2000}) {
  final rng = Random(seed);
  final out = <pb.PeakPair>[];
  const sections = [
    ('Intro', 4, 0.35),
    ('Groove', 8, 0.70),
    ('Build', 4, 0.80),
    ('Drop', 8, 1.00),
    ('Break', 4, 0.30),
    ('Outro', 4, 0.50),
  ];
  const totalBars = 32.0;

  for (var i = 0; i < count; i++) {
    final bar = (i / count) * totalBars;
    var start = 0.0;
    var level = 0.5;
    for (final (name, bars, base) in sections) {
      if (bar < start + bars) {
        final p = (bar - start) / bars;
        level = switch (name) {
          'Intro' => base + 0.2 * p,
          'Build' => 0.5 + 0.45 * p,
          'Outro' => base * (1 - 0.75 * p),
          _ => base,
        };
        break;
      }
      start += bars;
    }
    final beat = (bar * 4) % 1.0;
    final kick = exp(-beat * 3.2);
    final amp = (level * (0.45 + 0.55 * kick) * (0.7 + 0.3 * rng.nextDouble()))
        .clamp(0.03, 0.98);
    out.add(pb.PeakPair(min: -amp, max: amp));
  }
  return out;
}

List<pb.SectionMarker> buildFakeSections(double durationS) {
  const layout = [
    ('Intro', 0.0),
    ('Groove', 4 / 32),
    ('Build', 12 / 32),
    ('Drop', 16 / 32),
    ('Break', 24 / 32),
    ('Outro', 28 / 32),
  ];
  return [
    for (final (name, frac) in layout)
      pb.SectionMarker(name: name, timeS: durationS * frac),
  ];
}

/// The fake Piece's notes: 32 bars over [durationS] in the Sections of
/// [buildFakeSections], each Part or lane playing in some of them, the way a
/// Generator's Piece would. Parts follow their role (a Pad holds chords, a
/// Bass plays 16ths); lanes follow the fake genres' lane names. The pitches
/// and the Bass pattern follow [seed].
List<pb.TimelineNote> buildFakeNotes(
  pb.GenreInfo genre,
  int seed,
  double durationS,
) {
  const sectionBars = [4, 8, 4, 8, 4, 4]; // Intro … Outro, 32 bars
  final barS = durationS / 32;
  final rng = Random(seed ^ 0x5A3C);
  final notes = <pb.TimelineNote>[];

  /// The first bar of each Section [sections] names, and its bar count.
  Iterable<(int, int)> barsOf(Set<int> sections) sync* {
    var start = 0;
    for (var i = 0; i < sectionBars.length; i++) {
      if (sections.contains(i)) yield (start, sectionBars[i]);
      start += sectionBars[i];
    }
  }

  void add(int? part, int? lane, double bar, double bars, int pitch, int vel) {
    notes.add(
      pb.TimelineNote(
        part: part,
        lane: lane,
        startS: bar * barS,
        lengthS: bars * barS,
        pitch: pitch.clamp(0, 127),
        velocity: vel.clamp(1, 127),
      ),
    );
  }

  const scale = [0, 3, 5, 7, 10, 12];
  for (final part in genre.parts) {
    if (part.lanes.isEmpty) {
      final p = part.index;
      final root = 36 + rng.nextInt(12);
      switch (part.role) {
        case 'Pad':
          // A chord change every two bars, in every Section.
          for (final (start, bars) in barsOf({0, 1, 2, 3, 4, 5})) {
            for (var b = 0; b < bars; b += 2) {
              add(p, null, start + b + 0.0, 2, root + 12 + scale[rng.nextInt(4)], 80);
            }
          }
        case 'Bass':
          // A two-bar Pattern of 16ths, repeated.
          final pattern = [
            for (var st = 0; st < 32; st++)
              rng.nextDouble() < 0.6 ? scale[rng.nextInt(scale.length)] : null,
          ];
          for (final (start, bars) in barsOf({1, 2, 3, 5})) {
            for (var b = 0; b < bars; b++) {
              for (var st = 0; st < 16; st++) {
                final n = pattern[(b % 2) * 16 + st];
                if (n == null) continue;
                add(p, null, start + b + st / 16, 1 / 16, root + n, 90 + (st % 4 == 0 ? 30 : 0));
              }
            }
          }
        default:
          // 8ths, where the Piece opens up.
          for (final (start, bars) in barsOf({1, 3, 4})) {
            for (var b = 0; b < bars; b++) {
              for (var st = 0; st < 8; st++) {
                if (rng.nextDouble() < 0.4) continue;
                add(p, null, start + b + st / 8, 1 / 8, root + 12 + scale[rng.nextInt(scale.length)], 96);
              }
            }
          }
      }
      continue;
    }
    for (final lane in part.lanes) {
      final l = lane.index;
      final pitch = 36 + l;
      void hits(Set<int> sections, int perBar, {double offset = 0, bool accent = false}) {
        for (final (start, bars) in barsOf(sections)) {
          for (var b = 0; b < bars; b++) {
            for (var st = 0; st < perBar; st++) {
              add(null, l, start + b + (st + offset) / perBar, 0.5 / perBar, pitch, accent && st.isOdd ? 70 : 115);
            }
          }
        }
      }

      void oneShot(Set<int> sections, double at, double bars) {
        for (final (start, n) in barsOf(sections)) {
          add(null, l, start + at * n, bars, pitch, 120);
        }
      }

      switch (lane.name) {
        case 'Kick':
          hits({0, 1, 2, 3, 5}, 4);
        case 'Snare':
          hits({1, 2, 3}, 2, offset: 0.5);
        case 'Rim':
          hits({1, 4}, 3);
        case 'Closed hat':
          hits({1, 2, 3, 5}, 8, accent: true);
        case 'Open hat':
          hits({1, 3}, 4, offset: 0.5);
        case 'Crash':
          oneShot({1, 3}, 0, 1);
        case 'Tom':
          // A roll that gets denser into the end of the Build.
          for (final (start, bars) in barsOf({2})) {
            for (var st = 0; st < 12; st++) {
              add(null, l, start + bars - 2 + st / 6, 1 / 16, pitch, 80 + 3 * st);
            }
          }
        case 'Riser':
          oneShot({2}, 0.25, 3);
        case 'Fall':
          oneShot({4}, 0, 2.5);
        case 'Impact':
          oneShot({3}, 0, 1);
        default:
          hits({1, 3}, 1);
      }
    }
  }
  return notes;
}
