import 'package:deluge_engine_gui/backend/fake_editor.dart';
import 'package:deluge_engine_gui/backend/fake_samples.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';

/// The drums every fake Kit opens with (the prototype's Tin Roof Kit, at
/// `prototype/editor` a73e0b1): invented names and sample paths, no audio.
/// A `null` sample is a MIDI drum.
const List<(String, String?)> fakeKitDrums = [
  ('Kick Tape', 'SAMPLES/Tape Kicks/Kick Tape 03.wav'),
  ('Snare Tight', 'SAMPLES/Tape Snares/Snare Tight.wav'),
  ('Hat Closed', 'SAMPLES/Hats/Hat Closed Tin.wav'),
  ('Hat Open', 'SAMPLES/Hats/Hat Open Tin.wav'),
  ('Clap Dry', 'SAMPLES/Claps/Clap Dry.wav'),
  ('Tom Low', 'SAMPLES/Toms/Tom Low Box.wav'),
  ('Shaker', 'SAMPLES/Shakers/Shaker Seed.wav'),
  ('Cowbell out', null),
  ('Bottle', 'SAMPLES/Found/Field Bottle.wav'),
  ('Rain bed', 'SAMPLES/Found/Rain on Tin.wav'),
];

/// One drum of a [FakeKit]: a sound drum is a [FakeEditor] (the fake's own
/// Synth rules) and its Kit-row values; a MIDI or gate drum keeps its
/// element as it came.
class _FakeDrum {
  _FakeDrum.midi(this.name, this.element, {this.kind = 'midi'}) : editor = null;

  _FakeDrum.sound(this.name, this.editor) : kind = 'sound', element = '';

  final String kind;
  String name;
  final FakeEditor? editor;

  /// Oscillator 1's file, empty for none (`Drum.sample_path`).
  String get samplePath => editor?.valueOf('osc1.fileName')?.text ?? '';
  final String element;

  /// The Kit-row Settings (spec-v2 §13.1) but the name.
  final Map<String, pb.Value> row = {
    for (final s in catalogueKitRowSettings)
      if (s.name != 'name' && !s.replaces) s.name: FakeEditor.plainDefault(s),
  };

  pb.Drum get proto => pb.Drum(name: name, kind: kind, samplePath: samplePath);
}

/// The Editor Kit for [FakeEditor] (spec-v2 §13.1, G31): Kit FX, and each
/// drum a full sound edited with the fake's Synth rules under
/// `soundSources.<i>.`. It answers `Edit`, `EditKit` and `GetSoundXml` as
/// the Engine does: one reply each, `KitChanged` with the whole Kit under
/// the new names. Its XML is the fake's own form, not the firmware's: a
/// `<kit>` of Kit FX attributes around a `<soundSources>` of drum elements.
class FakeKit {
  FakeKit._(this.name, this.sourcePath, this.samples);

  /// Opens [req], a Kit: from its XML, for a card path the fake's drums
  /// ([fakeKitDrums]), or New Kit from a sample (spec-v2 §13.3): one drum
  /// playing it, named after it, selected.
  factory FakeKit.open(pb.OpenSound req, FakeSamples samples) {
    final path = req.hasPath() ? req.path : '';
    final fromSample = req.hasKitFromSample() ? req.kitFromSample : null;
    final kit = FakeKit._(
      fromSample != null
          ? '${_nameOf(fromSample)} Kit'
          : req.name.isNotEmpty
          ? req.name
          : _nameOf(path),
      fromSample != null ? '' : req.sourcePath,
      samples,
    );
    kit._fx.addAll(_fxDefaults());
    if (fromSample != null) {
      kit._drums.add(kit._newSound(_nameOf(fromSample), fromSample));
      kit.selectedDrum = 0;
    } else if (req.hasXml()) {
      kit._readXml(req.xml);
    } else {
      for (final (name, sample) in fakeKitDrums) {
        kit._drums.add(
          sample == null
              ? _FakeDrum.midi(
                  name,
                  '<midiOutput name="${_esc(name)}" channel="9" note="56"/>',
                )
              : kit._newSound(name, sample),
        );
      }
    }
    return kit;
  }

  /// The card's samples a drum's file loads.
  final FakeSamples samples;

  String name;
  String sourcePath;
  final Map<String, pb.Value> _fx = {};
  final List<_FakeDrum> _drums = [];

  /// The Kit's selected drum (its file's `selectedDrumIndex`), or null.
  int? selectedDrum;
  int _lastSeq = 0;

  /// Whether the Kit's XML would hold a drum element like [xml].
  static bool isKitXml(String xml) => xml.contains('<kit');

  /// The drums now, for tests.
  List<pb.Drum> get drums => [for (final d in _drums) d.proto];

  /// Setting [name]'s value now (`soundSources.<i>.…` for a drum), for
  /// tests.
  pb.Value? valueOf(String name) => _values()[name];

  static String _nameOf(String path) {
    final file = path.split('/').last;
    final dot = file.lastIndexOf('.');
    return dot > 0 ? file.substring(0, dot) : file;
  }

  /// A new sample drum (the firmware's new drum), playing [sample] when
  /// it isn't empty.
  _FakeDrum _newSound(String name, String sample) {
    final editor = FakeEditor(samples: samples)
      ..handle(
        pb.ToEngine(
          openSound: pb.OpenSound(
            name: name,
            xml: '<sound osc1.type="sample" osc2.type="square"></sound>',
          ),
        ),
      );
    if (sample.isNotEmpty) editor.loadFile(1, sample);
    return _FakeDrum.sound(name, editor);
  }

  // ---- Kit FX ----

  static Map<String, pb.Value> _fxDefaults() {
    const shape = <String, Object>{
      'defaultParams.volume': 38,
      'defaultParams.pan': 0,
      'defaultParams.pitchAdjust': 0,
      'lpfMode': '24dB',
      'defaultParams.lpf.frequency': 42,
      'defaultParams.lpf.resonance': 8,
      'defaultParams.lpfMorph': 25,
      'hpfMode': 'HPLadder',
      'defaultParams.hpf.frequency': 6,
      'defaultParams.hpf.resonance': 25,
      'defaultParams.delay.feedback': 14,
      'defaultParams.reverbAmount': 0,
      'modFXType': 'none',
      'defaultParams.bitCrush': 0,
      'defaultParams.sampleRateReduction': 0,
      'defaultParams.sidechainCompressorVolume': 0,
    };
    return {
      for (final s in catalogueKitFxSettings)
        if (!s.notInPreset)
          s.name: switch (shape[s.name]) {
            final String text => pb.Value(text: text),
            final int shown => numberValue(storedNumber(s, shown)),
            _ => FakeEditor.plainDefault(s),
          },
    };
  }

  static final Map<String, CatalogueSetting> _fxByName = {
    for (final s in catalogueKitFxSettings)
      if (!s.notInPreset) s.name: s,
  };

  static final Map<String, CatalogueSetting> _rowByName = {
    for (final s in catalogueKitRowSettings) s.name: s,
  };

  /// Kit FX's hidden Settings, a hand reading of the menu's isRelevant().
  Map<String, String> _fxHidden() {
    final out = <String, String>{};
    String text(String n) => _fx[n]?.text ?? '';
    for (final s in _fxByName.values) {
      final reason = s.hiddenReason ?? '';
      final lpf = s.menuPath.length > 2 && s.menuPath[1] == 'Lpf';
      final hpf = s.menuPath.length > 2 && s.menuPath[1] == 'Hpf';
      if (lpf && s.name != 'lpfMode' && text('lpfMode') == 'Off') {
        out[s.name] = reason;
      } else if (hpf && s.name != 'hpfMode' && text('hpfMode') == 'Off') {
        out[s.name] = reason;
      } else if (s.name.startsWith('defaultParams.modFX') &&
          text('modFXType') == 'none') {
        out[s.name] = 'Mod-FX is off';
      } else if (s.menuPath.first == 'Kit Arpeggiator' &&
          s.shown.contains('arp on') &&
          !const {
            'defaultParams.spreadVelocity',
            'defaultParams.noteProbability',
            'defaultParams.reverseProbability',
          }.contains(s.name)) {
        // The Kit's arpeggiator is off: its mode isn't in a Kit file
        // (spec-v2 §10.7).
        out[s.name] = 'Only does something with the arpeggiator on';
      }
    }
    return out;
  }

  Map<String, List<pb.OptionChoice>> _fxOptions() => {
    for (final s in _fxByName.values)
      if (s.display == 'sync')
        s.name: FakeEditor.syncOptions(s.name == 'sidechain.sync' ? 10 : null)
      else if (s.options case final options? when options.isNotEmpty)
        s.name: [
          for (final o in options)
            pb.OptionChoice(value: '${o.value}', label: o.label),
        ],
  };

  // ---- The whole Kit, under its names ----

  static String _prefix(int i) => 'soundSources.$i.';

  Map<String, pb.Value> _values() {
    final out = Map<String, pb.Value>.of(_fx);
    for (var i = 0; i < _drums.length; i++) {
      final d = _drums[i];
      final editor = d.editor;
      if (editor == null) continue;
      final p = _prefix(i);
      out['${p}name'] = pb.Value(text: d.name);
      for (final v in editor.snapshot().values) {
        out['$p${v.name}'] = v.value;
      }
      for (final e in d.row.entries) {
        out['$p${e.key}'] = e.value;
      }
    }
    return out;
  }

  List<pb.PatchCable> _cables() => [
    for (var i = 0; i < _drums.length; i++)
      if (_drums[i].editor case final editor?)
        for (final c in editor.snapshot().cables)
          c.deepCopy()
            ..cable.destination = '${_prefix(i)}${c.cable.destination}',
  ];

  /// Drum [d]'s hidden Settings: the fake's Synth reading, and what only a
  /// Synth shows ("Not in a Kit drum").
  static Map<String, String> _drumHidden(_FakeDrum d) {
    final out = {for (final h in d.editor!.snapshot().hidden) h.name: h.reason};
    for (final s in catalogueSettings) {
      if (!s.inKitDrum && !s.notInPreset) out[s.name] = kitDrumHiddenReason;
    }
    for (final s in catalogueKitRowSettings) {
      if (s.replaces) out.remove(s.name);
    }
    return out;
  }

  List<pb.HiddenSetting> _hidden() => [
    for (final e in _fxHidden().entries)
      pb.HiddenSetting(name: e.key, reason: e.value),
    for (var i = 0; i < _drums.length; i++)
      if (_drums[i].editor != null)
        for (final e in _drumHidden(_drums[i]).entries)
          pb.HiddenSetting(name: '${_prefix(i)}${e.key}', reason: e.value),
  ];

  List<pb.SettingOptions> _options() => [
    for (final e in _fxOptions().entries)
      pb.SettingOptions(name: e.key, choices: e.value),
    for (var i = 0; i < _drums.length; i++)
      if (_drums[i].editor case final editor?) ...[
        for (final o in editor.snapshot().options)
          pb.SettingOptions(name: '${_prefix(i)}${o.name}', choices: o.choices),
        for (final s in catalogueKitRowSettings)
          if (!s.replaces && s.options != null)
            pb.SettingOptions(
              name: '${_prefix(i)}${s.name}',
              choices: [
                for (final o in s.options!)
                  pb.OptionChoice(value: '${o.value}', label: o.label),
              ],
            ),
      ],
  ];

  /// `SoundOpened` for the Kit.
  pb.SoundOpened opened() => pb.SoundOpened(
    ok: true,
    name: name,
    sourcePath: sourcePath,
    kind: 'kit',
    drums: drums,
    values: [
      for (final e in _values().entries)
        pb.SettingValue(name: e.key, value: e.value),
    ],
    cables: _cables(),
    hidden: _hidden(),
    options: _options(),
  );

  // ---- Edits ----

  /// Applies [edit] as the Engine does: each Setting and cable to its
  /// target (Kit FX, or drum i under `soundSources.<i>.`), in one
  /// `SoundChanged` whose `hidden` is the whole Kit's list.
  pb.SoundChanged edit(pb.Edit edit) {
    _lastSeq = edit.seq.toInt();
    final hiddenBefore = _hidden();
    final before = _values();
    final optionsBefore = {for (final o in _options()) o.name: o.choices};
    final errors = <pb.EditError>[];
    final cableChanges = <pb.CableChange>[];
    var released = false;
    final perDrum = <int, pb.Edit>{};
    pb.Edit drumEdit(int i) =>
        perDrum.putIfAbsent(i, () => pb.Edit(seq: edit.seq, drag: edit.drag));

    for (final sv in edit.settings) {
      final (drum, rest) = _split(sv.name);
      if (drum == null) {
        final error = _applyFx(sv);
        if (error != null) {
          errors.add(pb.EditError(name: sv.name, message: error));
        }
        continue;
      }
      final d = drum < _drums.length ? _drums[drum] : null;
      if (d == null || d.editor == null) {
        errors.add(pb.EditError(name: sv.name, message: 'unknown setting'));
        continue;
      }
      if (rest == 'name') {
        final error = _rename(drum, sv.value.text);
        if (error != null) {
          errors.add(pb.EditError(name: sv.name, message: error));
        }
      } else if (d.row.containsKey(rest)) {
        d.row[rest] = sv.value;
      } else {
        drumEdit(drum).settings
            .add(pb.SettingValue(name: rest, value: sv.value));
      }
    }
    for (final c in edit.cables) {
      final (drum, rest) = _split(c.cable.destination);
      final d = drum != null && drum < _drums.length ? _drums[drum] : null;
      if (d == null || d.editor == null) {
        errors.add(
          pb.EditError(
            name: '${c.cable.source}->${c.cable.destination}',
            message:
                "unknown cable: a Kit's cables are a drum's, named "
                'soundSources.<i>.<name>',
          ),
        );
        continue;
      }
      drumEdit(drum!).cables.add(c.deepCopy()..cable.destination = rest);
    }
    // What a load resets, which a reply carries changed or not (E53).
    final carried = <String>{};
    for (final e in perDrum.entries) {
      final p = _prefix(e.key);
      final reply = _drums[e.key].editor!
          .handle(pb.ToEngine(edit: e.value))
          .single
          .soundChanged;
      // A drum takes a loaded file's name, made unique (E53).
      final loaded = reply.changes.where(
        (c) => c.name == 'osc1.fileName' && c.newValue.text.isNotEmpty,
      );
      if (loaded.isNotEmpty &&
          valueText(loaded.first.oldValue) !=
              valueText(loaded.first.newValue)) {
        _drums[e.key].name = _uniqueName(
          e.key,
          _nameOf(loaded.first.newValue.text),
        );
      }
      released = released || reply.voicesReleased;
      for (final c in reply.changes) {
        if (valueText(c.oldValue) == valueText(c.newValue)) {
          carried.add('$p${c.name}');
        }
      }
      for (final err in reply.errors) {
        errors.add(pb.EditError(name: '$p${err.name}', message: err.message));
      }
      for (final cc in reply.cableChanges) {
        cableChanges.add(
          cc.deepCopy()..cable.destination = '$p${cc.cable.destination}',
        );
      }
    }

    final after = _values();
    final hiddenAfter = _hidden();
    final hiddenChanged = !_sameHidden(hiddenBefore, hiddenAfter);
    return pb.SoundChanged(
      seq: edit.seq,
      changes: [
        for (final e in after.entries)
          if (before[e.key] == null ||
              carried.contains(e.key) ||
              valueText(before[e.key]!) != valueText(e.value))
            pb.SettingChange(
              name: e.key,
              oldValue: before[e.key],
              newValue: e.value,
            ),
      ],
      cableChanges: cableChanges,
      hiddenChanged: hiddenChanged,
      hidden: hiddenChanged ? hiddenAfter : const [],
      options: [
        for (final o in _options())
          if (!_sameChoices(optionsBefore[o.name], o.choices)) o,
      ],
      voicesReleased: released,
      errors: errors,
    );
  }

  /// `LoadDx7Patch` on drum [load]'s `drum` (E54): refused as a whole as
  /// the Engine refuses it, else the voice's Settings as one edit.
  pb.FromEngine loadDx7Patch(pb.LoadDx7Patch load) {
    pb.FromEngine refused(String message) => pb.FromEngine(
      error: pb.ErrorReply(command: 'load_dx7_patch', message: message),
    );
    if (!load.hasDrum()) return refused("a Kit's load needs its drum");
    final i = load.drum;
    final d = i < _drums.length ? _drums[i] : null;
    final drum = d?.editor;
    if (drum == null) return refused('drum $i isn\'t a sound drum');
    final error = drum.dx7LoadError(load);
    if (error != null) return refused(error);
    return pb.FromEngine(
      soundChanged: edit(FakeEditor.dx7LoadEdit(load, prefix: _prefix(i))),
    );
  }

  static final RegExp _drumName = RegExp(r'^soundSources\.(\d+)\.(.+)$');

  /// A name's drum and the rest (`soundSources.2.lpfMode`: 2, `lpfMode`);
  /// Kit FX's: null and the name.
  static (int?, String) _split(String name) {
    final m = _drumName.firstMatch(name);
    if (m == null) return (null, name);
    return (int.parse(m.group(1)!), m.group(2)!);
  }

  String? _applyFx(pb.SettingValue sv) {
    final s = _fxByName[sv.name];
    if (s == null) return 'unknown setting';
    final hidden = _fxHidden()[sv.name];
    if (hidden != null) return 'hidden: $hidden';
    var v = sv.value;
    if (v.hasNumber()) {
      final lo = s.min, hi = s.max;
      var n = v.number.toInt();
      if (lo != null && n < lo) n = lo;
      if (hi != null && n > hi) n = hi;
      v = numberValue(n);
    }
    _fx[sv.name] = v;
    return null;
  }

  /// [name], or `<name> 2`, `3` … when another drum has it in any case
  /// (`Kit::makeDrumNameUnique`).
  String _uniqueName(int drum, String name) {
    bool taken(String n) => [
      for (var i = 0; i < _drums.length; i++)
        if (i != drum) _drums[i].name.toUpperCase(),
    ].contains(n.toUpperCase());
    if (!taken(name)) return name;
    for (var n = 2; ; n++) {
      if (!taken('$name $n')) return '$name $n';
    }
  }

  /// A drum's name refuses another drum's in any case, as the firmware's
  /// rename does (E52).
  String? _rename(int drum, String next) {
    if (next.trim().isEmpty) return 'a drum needs a name';
    final key = next.toUpperCase();
    for (var i = 0; i < _drums.length; i++) {
      if (i != drum && _drums[i].name.toUpperCase() == key) {
        return 'another drum has this name (Duplicate names)';
      }
    }
    _drums[drum].name = next;
    return null;
  }

  static bool _sameHidden(List<pb.HiddenSetting> a, List<pb.HiddenSetting> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].name != b[i].name || a[i].reason != b[i].reason) return false;
    }
    return true;
  }

  static bool _sameChoices(List<pb.OptionChoice>? a, List<pb.OptionChoice> b) {
    if (a == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].value != b[i].value || a[i].label != b[i].label) return false;
    }
    return true;
  }

  // ---- The drum list (EditKit) ----

  /// Answers [k] as the Engine does: `KitChanged`, or an `ErrorReply`
  /// that changes nothing.
  pb.FromEngine editKit(pb.EditKit k) {
    pb.FromEngine refused(String message) => pb.FromEngine(
      error: pb.ErrorReply(command: 'edit_kit', message: message),
    );
    final removed = <String>[];
    final removedSelected = <bool>[];
    switch (k.whichChange()) {
      case pb.EditKit_Change.addDrum:
        final a = k.addDrum;
        if (a.after < -1 || a.after >= _drums.length) {
          return refused('drum ${a.after} is out of range');
        }
        final _FakeDrum drum;
        if (a.hasXml()) {
          final parsed = _readDrum(a.xml, samples);
          if (parsed == null) return refused('not a drum');
          drum = parsed;
        } else {
          drum = _newSound(_freeNewName(), '');
        }
        final at = a.after + 1;
        _drums.insert(at, drum);
        final s = selectedDrum;
        if (a.selected) {
          selectedDrum = at;
        } else if (s != null && s >= at) {
          selectedDrum = s + 1;
        }
      case pb.EditKit_Change.removeDrum:
        final i = k.removeDrum.index;
        if (i < 0 || i >= _drums.length) {
          return refused('drum $i is out of range');
        }
        if (_drums.length == 1) return refused('a Kit keeps at least one drum');
        removed.add(_element(i));
        removedSelected.add(selectedDrum == i);
        _drums.removeAt(i);
        final s = selectedDrum;
        if (s == i) {
          selectedDrum = null;
        } else if (s != null && s > i) {
          selectedDrum = s - 1;
        }
      case pb.EditKit_Change.moveDrum:
        final from = k.moveDrum.fromIndex, to = k.moveDrum.toIndex;
        bool out(int j) => j < 0 || j >= _drums.length;
        if (out(from) || out(to)) {
          return refused(
            'drum ${out(from) ? from : to} is out '
            'of range',
          );
        }
        _drums.insert(to, _drums.removeAt(from));
        final s = selectedDrum;
        if (s == from) {
          selectedDrum = to;
        } else if (s != null) {
          var n = s;
          if (from < n) n--;
          if (to <= n) n++;
          selectedDrum = n;
        }
      case pb.EditKit_Change.setDrums:
        // Every drum replaced (E58: a slice's undo), the selection given.
        final set = k.setDrums;
        if (set.xml.isEmpty) return refused('set_drums needs at least one drum');
        final drums = <_FakeDrum>[];
        for (final xml in set.xml) {
          final parsed = _readDrum(xml, samples);
          if (parsed == null) return refused('not a drum');
          drums.add(parsed);
        }
        if (set.hasSelected() &&
            (set.selected < 0 || set.selected >= drums.length)) {
          return refused('drum ${set.selected} is out of range');
        }
        for (var i = 0; i < _drums.length; i++) {
          removed.add(_element(i));
          removedSelected.add(selectedDrum == i);
        }
        _drums
          ..clear()
          ..addAll(drums);
        selectedDrum = set.hasSelected() ? set.selected : null;
      case pb.EditKit_Change.notSet:
        return refused('no change');
    }
    final opened = this.opened();
    return pb.FromEngine(
      kitChanged: pb.KitChanged(
        drums: opened.drums,
        removedXml: removed,
        removedSelected: removedSelected,
        values: opened.values,
        cables: opened.cables,
        hidden: opened.hidden,
        options: opened.options,
      ),
    );
  }

  /// Answers `SliceSample` as E58's slicer does (spec-v2 §13.6), in the
  /// fake's terms: the one drum becomes a drum per slice, each playing its
  /// range of [req]'s file: the first keeps its settings and name (not
  /// reversed), the others are new sample drums named 2 … N. The repeat
  /// mode is Once under 2002 ms per slice (the equal division's frames, in
  /// manual mode too), else Cut. `KitChanged`
  /// with the drum it replaced, or `ErrorReply{slice_sample}`, which
  /// changes nothing.
  pb.FromEngine slice(pb.SliceSample req) {
    pb.FromEngine refused(String message) => pb.FromEngine(
      error: pb.ErrorReply(command: 'slice_sample', message: message),
    );
    if (_drums.length != 1) {
      return refused('the Kit has ${_drums.length} drums; slicing needs one');
    }
    final first = _drums.first;
    if (first.editor == null) {
      return refused("a ${first.kind} drum can't be sliced");
    }
    final file = samples.file(req.path);
    if (file == null || file.cycles > 0) {
      return refused("${req.path} doesn't load as a sample");
    }
    final frames = file.frames;
    final cuts = <(int, int, int)>[];
    if (req.count > 0 && req.points.isEmpty) {
      final n = req.count;
      if (n < 2 || n > 256 || n > frames) {
        return refused('count $n is outside 2 to 256 or the file\'s frames');
      }
      for (var i = 0; i < n; i++) {
        cuts.add((frames * i ~/ n, frames * (i + 1) ~/ n, 0));
      }
    } else if (req.count == 0 && req.points.isNotEmpty) {
      final p = req.points;
      if (p.length > 64) return refused('more than 64 points');
      for (var i = 0; i < p.length; i++) {
        if (p[i].start >= frames) {
          return refused('point ${p[i].start} is past the file\'s end');
        }
        if (i > 0 && p[i].start <= p[i - 1].start) {
          return refused('points must rise strictly');
        }
        cuts.add((
          p[i].start,
          i + 1 < p.length ? p[i + 1].start : frames,
          p[i].transpose.clamp(-24, 24),
        ));
      }
    } else {
      return refused('give a count or points');
    }
    final once = (frames ~/ cuts.length) * 1000 ~/ file.rate < 2002;
    final element = _element(0);
    final drums = <_FakeDrum>[];
    for (var i = 0; i < cuts.length; i++) {
      final drum = i == 0
          ? (_readDrum(element, samples)!..name = first.name)
          : _newSound('${i + 1}', req.path);
      final editor = drum.editor!;
      void edit(Map<String, pb.Value> values) => editor.handle(
        pb.ToEngine(
          edit: pb.Edit(
            settings: [
              for (final e in values.entries)
                pb.SettingValue(name: e.key, value: e.value),
            ],
          ),
        ),
      );
      if (editor.valueOf('osc1.type')?.text != 'sample') {
        edit({'osc1.type': pb.Value(text: 'sample')});
      }
      if (editor.valueOf('osc1.fileName')?.text != req.path) {
        edit({'osc1.fileName': pb.Value(text: req.path)});
      }
      final (start, end, transpose) = cuts[i];
      edit({
        'osc1.zone.startSamplePos': numberValue(start),
        'osc1.zone.endSamplePos': numberValue(end),
        'osc1.zone.startLoopPos': numberValue(0),
        'osc1.zone.endLoopPos': numberValue(0),
        'osc1.loopMode': numberValue(once ? 1 : 0),
        'osc1.reversed': numberValue(0),
        'osc1.transpose': numberValue(transpose),
      });
      drums.add(drum);
    }
    final removed = [element];
    final removedSelected = [selectedDrum == 0];
    _drums
      ..clear()
      ..addAll(drums);
    final opened = this.opened();
    return pb.FromEngine(
      kitChanged: pb.KitChanged(
        drums: opened.drums,
        removedXml: removed,
        removedSelected: removedSelected,
        values: opened.values,
        cables: opened.cables,
        hidden: opened.hidden,
        options: opened.options,
      ),
    );
  }

  /// `U1`, `U2` …: the first name no drum has, as the firmware's new drum.
  String _freeNewName() {
    final taken = {for (final d in _drums) d.name.toUpperCase()};
    for (var n = 1; ; n++) {
      if (!taken.contains('U$n')) return 'U$n';
    }
  }

  // ---- XML ----

  /// `SoundXml` for the Kit.
  pb.FromEngine soundXml() => pb.FromEngine(
    soundXml: pb.SoundXml(xml: xml(), seq: Int64(_lastSeq)),
  );

  String xml() {
    final fx = [
      for (final e in _fx.entries) '${e.key}="${_esc(valueText(e.value))}"',
    ];
    final s = selectedDrum;
    return '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<kit ${fx.join(' ')}>\n<soundSources>\n'
        '${[for (var i = 0; i < _drums.length; i++) _element(i)].join('\n')}\n'
        '</soundSources>\n'
        '${s == null ? '' : '<selectedDrumIndex>$s</selectedDrumIndex>\n'}'
        '</kit>\n';
  }

  /// Drum [i]'s element: a sound drum as the fake writes a sound, with its
  /// name, sample and Kit-row values beside the Settings.
  String _element(int i) {
    final d = _drums[i];
    final editor = d.editor;
    if (editor == null) return d.element;
    final body = editor.asPick!.xml.replaceFirst(
      RegExp(r'^<\?xml[^>]*\?>\s*'),
      '',
    );
    final row = [
      'name="${_esc(d.name)}"',
      for (final e in d.row.entries) '${e.key}="${_esc(valueText(e.value))}"',
    ];
    return body.trimRight().replaceFirst('<sound ', '<sound ${row.join(' ')} ');
  }

  static String _esc(String v) => v
      .replaceAll('&', '&amp;')
      .replaceAll('"', '&quot;')
      .replaceAll('<', '&lt;');

  static String _unesc(String v) => v
      .replaceAll('&lt;', '<')
      .replaceAll('&quot;', '"')
      .replaceAll('&amp;', '&');

  static Map<String, String> _attrs(String tag) => {
    for (final m in RegExp(r'([\w.]+)="([^"]*)"').allMatches(tag))
      m.group(1)!: _unesc(m.group(2)!),
  };

  static final RegExp _drumElement = RegExp(
    r'<(midiOutput|gateOutput)\b[^>]*/>|<(sound|sample|synth)\b[^>]*>.*?</\2>',
    dotAll: true,
  );

  /// One drum from [xml], one drum element after an optional declaration,
  /// or null.
  static _FakeDrum? _readDrum(String xml, FakeSamples samples) {
    final body = xml.replaceFirst(RegExp(r'^\s*<\?xml[^>]*\?>'), '').trim();
    final m = _drumElement.matchAsPrefix(body);
    if (m == null || m.end != body.length) return null;
    return _drumOf(m, samples);
  }

  static _FakeDrum _drumOf(Match m, FakeSamples samples) {
    final element = m.group(0)!;
    final open = RegExp(r'<\w+\b[^>]*>').firstMatch(element)!.group(0)!;
    final a = _attrs(open);
    final name = a['name'] ?? '';
    if (m.group(1) != null) {
      return _FakeDrum.midi(
        name,
        element,
        kind: m.group(1) == 'gateOutput' ? 'gate' : 'midi',
      );
    }
    final editor = FakeEditor(samples: samples)
      ..handle(
        pb.ToEngine(
          openSound: pb.OpenSound(name: name, xml: element),
        ),
      );
    final drum = _FakeDrum.sound(name, editor);
    for (final key in drum.row.keys.toList()) {
      final v = a[key];
      final s = _rowByName[key];
      if (v == null || s == null) continue;
      final n = s.valueType == 'number' ? int.tryParse(v) : null;
      drum.row[key] = n != null ? numberValue(n) : pb.Value(text: v);
    }
    return drum;
  }

  void _readXml(String xml) {
    final kit = RegExp(r'<kit\b[^>]*>').firstMatch(xml);
    if (kit != null) {
      for (final e in _attrs(kit.group(0)!).entries) {
        final s = _fxByName[e.key];
        if (s == null) continue;
        final n = s.valueType == 'number' ? int.tryParse(e.value) : null;
        _fx[e.key] = n != null ? numberValue(n) : pb.Value(text: e.value);
      }
    }
    final start = xml.indexOf('<soundSources>');
    final end = xml.indexOf('</soundSources>');
    if (start >= 0 && end > start) {
      for (final m in _drumElement.allMatches(xml.substring(start, end))) {
        _drums.add(_drumOf(m, samples));
      }
    }
    final sel = RegExp(r'<selectedDrumIndex>(\d+)<').firstMatch(xml);
    selectedDrum = sel == null ? null : int.parse(sel.group(1)!);
  }
}
