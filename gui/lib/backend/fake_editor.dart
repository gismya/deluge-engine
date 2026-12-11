import 'package:deluge_engine_gui/backend/fake_kit.dart';
import 'package:deluge_engine_gui/backend/fake_samples.dart';
import 'package:deluge_engine_gui/catalogue/cables.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';

/// The Editor sound for [FakeBackend] (spec-v2 §11.12): one in-memory Synth
/// that edits apply to with the catalogue's rules, a hand reading of the
/// firmware's: hidden Settings, options per mode, a synth mode change that
/// resets a few values. It also fakes rolls; [FakeBackend] fakes saves (they
/// change its Catalog) and `FakeDeluge` sends.
///
/// [handle] takes one editor command and returns what the Engine would send.
/// The data uses factory preset names only, never factory audio.
class FakeEditor {
  FakeEditor({FakeSamples? samples}) : samples = samples ?? FakeSamples();

  /// The card's samples an `osc<n>.fileName` loads (spec-v2 §13.2).
  final FakeSamples samples;

  final Map<String, pb.Value> _values = {};
  final List<pb.PatchCable> _cables = [];
  bool _open = false;
  String _name = '';
  String _sourcePath = '';
  int _lastSeq = 0;
  int _rollNumber = 4120;

  /// The templates of Starting sounds, as E50's `Templates` sends them: in
  /// spec-v2 §8.1's order, Blank first, each with the areas its ranges draw
  /// in (§8.5; from `templates/*.ranges.json`).
  static final List<pb.TemplateInfo> templates = [
    for (final (id, name, areas) in const [
      ('blank', 'Blank', ['oscillators', 'filter', 'envelopes']),
      ('bass', 'Bass', ['oscillators', 'filter', 'envelopes', 'modulation']),
      ('lead', 'Lead', _allAreas),
      ('pad', 'Pad', _allAreas),
      ('pluck', 'Pluck', _allAreas),
      ('keys', 'Keys', ['oscillators', 'envelopes', 'modulation', 'fx']),
      ('bell', 'Bell', ['oscillators', 'envelopes', 'modulation', 'fx']),
      ('texture', 'Texture/Drone', _allAreas),
      ('fx', 'FX/Noise', _allAreas),
    ])
      pb.TemplateInfo(id: id, name: name, areas: areas),
  ];

  static const List<String> _allAreas = [
    'oscillators',
    'filter',
    'envelopes',
    'modulation',
    'fx',
  ];

  /// Cables every sound the fake opens holds beyond its own, as read from
  /// the file: kept whether or not the firmware allows them (spec-v2 §5.3).
  /// For tests.
  final List<pb.PatchCable> fileCables = [];

  /// Whether the fake offers `try_unsaved` (spec-v2 §15): the sound's
  /// values then hold the Song's reverb and the clip's bend ranges too
  /// ([isNotSaved]), edits may set them, and they never reach its XML.
  /// [FakeBackend] sets it from its capabilities.
  bool tryUnsaved = false;

  /// Whether a sound is open.
  bool get isOpen => _open || _kit != null;

  /// The open Kit (spec-v2 §13.1), or null for a Synth or none.
  FakeKit? get kit => _kit;
  FakeKit? _kit;

  /// Whether the open sound is a Kit.
  bool get isKit => _kit != null;

  /// Why a Kit can't do what takes a Synth (Try in a Piece, an area roll;
  /// spec-v2 §10.7).
  static const String kitRefusal =
      'the open sound is a Kit: this takes a Synth';

  /// The sound as an XML pick, as serve replaces an `editor` pick with it
  /// (spec-v2 §9); null with no sound open.
  pb.SoundPickXml? get asPick =>
      _open ? pb.SoundPickXml(name: _name, xml: _xml()) : null;

  /// The value of Setting [name] now, for tests.
  pb.Value? valueOf(String name) => _values[name];

  /// Errors for the next OpenSounds, one each, as a preset the firmware
  /// can't load fails: `SoundOpened{ok: false}` with the request's name and
  /// source path, and the sound open before stays. For tests.
  final List<String> failOpens = [];

  /// The sound was saved to card [path]: it takes the file's name and path,
  /// as serve's SaveSound does (E45).
  void saved(String path) {
    final file = path.substring(path.lastIndexOf('/') + 1);
    final name = file.substring(0, file.length - 4); // the path ends in .XML
    final kit = _kit;
    if (kit != null) {
      kit
        ..name = name
        ..sourcePath = path;
      return;
    }
    if (!_open) return;
    _name = name;
    _sourcePath = path;
  }

  /// The sound fails to load again after a live Piece (E44): it is gone, and
  /// the Engine says so with `SoundOpened{ok: false}` and the sound's name
  /// and source path. Null with no sound open.
  pb.SoundOpened? dropAfterPiece(String error) {
    if (!isOpen) return null;
    final dropped = pb.SoundOpened(
      ok: false,
      engineInitiated: true,
      name: _kit?.name ?? _name,
      sourcePath: _kit?.sourcePath ?? _sourcePath,
      error: "it didn't load again after the Piece: $error",
    );
    reset();
    return dropped;
  }

  /// Forgets the sound, as an Engine restart does.
  void reset() {
    _kit = null;
    _open = false;
    _values.clear();
    _cables.clear();
  }

  /// Answers one editor command ([pb.ToEngine] of an editor kind).
  List<pb.FromEngine> handle(pb.ToEngine msg) {
    switch (msg.whichKind()) {
      case pb.ToEngine_Kind.openSound:
        return [pb.FromEngine(soundOpened: _openSound(msg.openSound))];
      case pb.ToEngine_Kind.closeSound:
        reset();
        return const [];
      case pb.ToEngine_Kind.edit:
        if (_kit case final kit?) {
          return [pb.FromEngine(soundChanged: kit.edit(msg.edit))];
        }
        if (!_open) return [_error('edit', 'no sound is open')];
        return [pb.FromEngine(soundChanged: _edit(msg.edit))];
      case pb.ToEngine_Kind.editKit:
        if (_kit case final kit?) return [kit.editKit(msg.editKit)];
        return [
          _error(
            'edit_kit',
            _open ? "the open sound isn't a Kit" : 'no sound is open',
          ),
        ];
      case pb.ToEngine_Kind.sliceSample:
        if (_kit case final kit?) return [kit.slice(msg.sliceSample)];
        return [
          _error(
            'slice_sample',
            _open ? "the open sound isn't a Kit" : 'no sound is open',
          ),
        ];
      case pb.ToEngine_Kind.getSoundXml:
        if (_kit case final kit?) return [kit.soundXml()];
        if (!_open) return [_error('get_sound_xml', 'no sound is open')];
        return [
          pb.FromEngine(
            soundXml: pb.SoundXml(xml: _xml(), seq: Int64(_lastSeq)),
          ),
        ];
      case pb.ToEngine_Kind.loadDx7Patch:
        final load = msg.loadDx7Patch;
        if (_kit case final kit?) return [kit.loadDx7Patch(load)];
        if (!_open) return [_error('load_dx7_patch', 'no sound is open')];
        final error = dx7LoadError(load);
        if (error != null) return [_error('load_dx7_patch', error)];
        return [pb.FromEngine(soundChanged: _edit(dx7LoadEdit(load)))];
      case pb.ToEngine_Kind.roll:
        return [roll(msg.roll)];
      default:
        return const [];
    }
  }

  /// Why [load] is refused before anything changes (E54), or null.
  String? dx7LoadError(pb.LoadDx7Patch load) {
    if (load.osc != 1) return 'only oscillator 1 can be DX7';
    if (_text('osc1.type') != 'dx7') return 'oscillator 1 isn\'t DX7';
    final bank = FakeSamples.dx7Bank(load.path);
    if (bank == null) return "${load.path} isn't a DX7 bank";
    if (load.index >= bank.names.length) {
      return 'no voice ${load.index} in ${load.path}';
    }
    return null;
  }

  /// [load] as the `Edit` of the DX7 Settings its voice sets, with its seq:
  /// the fake's reply lists what the voice changed, as E54's does.
  static pb.Edit dx7LoadEdit(pb.LoadDx7Patch load, {String prefix = ''}) =>
      pb.Edit(
        seq: load.seq,
        settings: [
          for (final e in fakeDx7Voice(load.path, load.index).entries)
            pb.SettingValue(name: '$prefix${e.key}', value: e.value),
        ],
      );

  pb.FromEngine _error(String command, String message) => pb.FromEngine(
    error: pb.ErrorReply(command: command, message: message),
  );

  // ---- Opening ----

  pb.SoundOpened _openSound(pb.OpenSound req) {
    final path = req.hasPath() ? req.path : '';
    final name = req.name.isNotEmpty ? req.name : _nameOf(path);
    if (failOpens.isNotEmpty) {
      final fail = failOpens.removeAt(0);
      return pb.SoundOpened(
        ok: false,
        name: req.name,
        sourcePath: req.sourcePath,
        error: fail,
      );
    }
    final kitPath = path.toUpperCase().startsWith('KITS/');
    if (req.hasKitFromSample() && samples.file(req.kitFromSample) == null) {
      // The sound open before stays (spec-v2 §10.8).
      return pb.SoundOpened(
        ok: false,
        error: "the card hasn't got ${req.kitFromSample}",
      );
    }
    if (kitPath ||
        req.hasKitFromSample() ||
        (req.hasXml() && FakeKit.isKitXml(req.xml))) {
      reset();
      final kit = _kit = FakeKit.open(req, samples);
      return kit.opened();
    }
    _kit = null;
    final fm =
        '$path $name'.toUpperCase().contains('FM') ||
        (req.hasXml() && req.xml.contains('mode="fm"'));
    // A new sound starts with the FX song's reverb and the clip's own bend
    // ranges: the stretch values go when a sound closes (spec-v2 §15).
    _values
      ..clear()
      ..addAll(_defaults(fm: fm))
      ..addAll(tryUnsaved ? _notSavedDefaults() : const {});
    _cables
      ..clear()
      ..addAll(_defaultCables())
      ..addAll([for (final c in fileCables) c.deepCopy()]);
    if (req.hasXml()) _readXml(req.xml);
    _open = true;
    _name = name;
    _sourcePath = req.sourcePath;
    _lastSeq = 0;
    return snapshot();
  }

  /// The open sound as a `SoundOpened` would report it now: its values,
  /// cables, hidden Settings and options. [FakeKit] reads each drum so.
  pb.SoundOpened snapshot() => pb.SoundOpened(
    ok: true,
    name: _name,
    sourcePath: _sourcePath,
    kind: 'synth',
    values: [
      for (final e in _values.entries)
        pb.SettingValue(name: e.key, value: e.value),
    ],
    cables: _cables,
    hidden: _hiddenList(_hidden()),
    options: [
      for (final e in _options().entries)
        pb.SettingOptions(name: e.key, choices: e.value),
    ],
  );

  static String _nameOf(String path) {
    final file = path.split('/').last;
    final dot = file.lastIndexOf('.');
    return dot > 0 ? file.substring(0, dot) : file;
  }

  /// What a fake preset holds, as shown values where the display scales.
  static Map<String, Object> _shape({required bool fm}) => {
    'mode': fm ? 'fm' : 'subtractive',
    'osc1.type': 'analogSaw',
    'osc2.type': 'square',
    'osc2.transpose': fm ? 7 : -12,
    'defaultParams.volume': 40,
    'defaultParams.oscAVolume': 50,
    'defaultParams.oscBVolume': 32,
    'defaultParams.noiseVolume': 0,
    'defaultParams.modulator1Amount': 30,
    'defaultParams.modulator2Amount': 12,
    'modulator1.transpose': 12,
    'modulator2.transpose': 19,
    'lpfMode': '24dB',
    'defaultParams.lpfFrequency': 20,
    'defaultParams.lpfResonance': 22,
    'defaultParams.lpfMorph': 0,
    'hpfMode': 'Off',
    'defaultParams.hpfFrequency': 0,
    'filterRoute': 'H2L',
    'defaultParams.envelope1.attack': 0,
    'defaultParams.envelope1.decay': 20,
    'defaultParams.envelope1.sustain': 35,
    'defaultParams.envelope1.release': 8,
    'defaultParams.envelope2.attack': 0,
    'defaultParams.envelope2.decay': 14,
    'defaultParams.envelope2.sustain': 0,
    'defaultParams.envelope2.release': 10,
    'polyphonic': 'poly',
    'maxVoices': 8,
    'arpeggiator.arpMode': 'off',
    'modFXType': 'none',
    'defaultParams.delayFeedback': 0,
    'defaultParams.reverbAmount': 10,
    'defaultParams.portamento': 0,
    'defaultParams.bitCrush': 0,
    'defaultParams.sampleRateReduction': 0,
    'defaultParams.waveFold': 0,
    'defaultParams.equalizer.bass': 25,
    'defaultParams.equalizer.treble': 25,
  };

  static Map<String, pb.Value> _defaults({required bool fm}) {
    final shape = _shape(fm: fm);
    final out = <String, pb.Value>{};
    for (final s in catalogueSettings) {
      if (s.notInPreset || s.storedIn == 'cable') continue;
      final want = shape[s.name];
      if (want is String) {
        out[s.name] = pb.Value(text: want);
      } else if (want is int) {
        out[s.name] = numberValue(storedNumber(s, want));
      } else {
        out[s.name] = _plainDefault(s);
      }
    }
    return out;
  }

  /// The Not saved values as the blank song holds them (`Song::Song`) and a
  /// new clip's bend ranges, as the menus show them.
  static Map<String, pb.Value> _notSavedDefaults() {
    const shown = {
      'song.reverb.roomSize': 30,
      'song.reverb.dampening': 36,
      'song.reverb.width': 50,
      'song.reverb.model': 1,
      'song.reverb.pan': 0,
      'song.reverb.hpf': 0,
      'song.reverb.lpf': 50,
      'song.reverb.compressor.volume': -1,
      'song.reverb.compressor.shape': 18,
      'song.reverb.compressor.attack': 7,
      'song.reverb.compressor.release': 28,
      'clip.bendRange': 2,
      'clip.bendRangeMPE': 48,
    };
    return {
      for (final s in catalogueSettings)
        if (isNotSaved(s))
          s.name: s.display == 'sync'
              ? pb.Value(text: '0:6')
              : numberValue(storedNumber(s, shown[s.name]!)),
    };
  }

  /// [s]'s value in a new fake sound: its first option, or the middle of
  /// its range. [FakeKit] starts Kit FX so.
  static pb.Value plainDefault(CatalogueSetting s) => _plainDefault(s);

  static pb.Value _plainDefault(CatalogueSetting s) {
    if (s.display == 'sync') return pb.Value(text: '0:0');
    final options = s.options;
    if (options != null && options.isNotEmpty) {
      final v = options.first.value;
      return v is int ? numberValue(v) : pb.Value(text: '$v');
    }
    if (s.valueType == 'text') return pb.Value(text: '');
    if (s.display == 'phase' || s.display == 'midi_channel') {
      return numberValue(storedNumber(s, s.display == 'phase' ? -1 : 0));
    }
    final range = shownRange(s);
    if (range == null) return numberValue(0);
    final (lo, hi) = range;
    final mid =
        s.display == 'std50' ||
            s.display == 'std50_named' ||
            s.display == 'half50'
        ? 25
        : (lo <= 0 && hi >= 0 ? 0 : lo);
    return numberValue(storedNumber(s, mid));
  }

  static List<pb.PatchCable> _defaultCables() => [
    _cable('envelope2', 'defaultParams.lpfFrequency', 1800, 'unipolar'),
    _cable('velocity', 'defaultParams.lpfFrequency', 1200, 'unipolar'),
    _cable('velocity', 'defaultParams.volume', 2500, 'unipolar'),
  ];

  static pb.PatchCable _cable(
    String source,
    String destination,
    int shown,
    String polarity,
  ) => pb.PatchCable(
    cable: pb.Cable(source: source, destination: destination),
    amount: Int64((shown * 1073741824 / 5000).round()),
    polarity: polarity,
  );

  // ---- The rules: what hides, what's offered ----

  String _text(String name) => _values[name]?.text ?? '';

  /// Oscillator [n]'s DX7 Settings in the catalogue (only oscillator 1 has any).
  static Iterable<String> _dx7Settings(int n) => catalogueSettings
      .map((s) => s.name)
      .where((name) => name.startsWith('osc$n.dx7'));

  /// Hidden Settings and why, a hand reading of each item's isRelevant().
  Map<String, String> _hidden() {
    final hide = <String>{};
    final mode = _text('mode');
    final fm = mode == 'fm';
    const fixedTypes = {'sample', 'dx7', 'inLeft', 'inRight', 'inStereo'};
    final types = [_text('osc1.type'), _text('osc2.type')];
    for (final n in [1, 2]) {
      final type = types[n - 1];
      final ab = n == 1 ? 'A' : 'B';
      final sample = type == 'sample';
      final input = type.startsWith('in');
      // The DX7 voice's Settings (E54): osc1.dx7patch.*, dx7enginemode and dx7randomdetune.
      final dx7 = _dx7Settings(n);
      if (fm) {
        hide.addAll([
          'osc$n.type',
          'defaultParams.osc${ab}WavetablePosition',
          'defaultParams.osc${ab}PulseWidth',
          ...dx7,
        ]);
      } else {
        if (type != 'dx7') {
          hide.addAll(['defaultParams.carrier${n}Feedback', ...dx7]);
        }
        // A Wavetable's wave index needs its file (E54).
        if (type != 'wavetable' || _text('osc$n.fileName').isEmpty) {
          hide.add('defaultParams.osc${ab}WavetablePosition');
        }
        if (sample || input) hide.add('defaultParams.osc${ab}PulseWidth');
        if (sample) hide.add('osc$n.retrigPhase');
      }
      // A sample Setting shows only with a file loaded (spec-v2 §5.5).
      final loaded = sample && _text('osc$n.fileName').isNotEmpty;
      if (fm || !loaded) {
        hide.addAll([
          'osc$n.reversed',
          'osc$n.loopMode',
          'osc$n.timeStretchAmount',
          'osc$n.timeStretchEnable',
          'osc$n.zone.startSamplePos',
          'osc$n.zone.endSamplePos',
          'osc$n.zone.startLoopPos',
          'osc$n.zone.endLoopPos',
        ]);
        if (fm || !input) hide.add('osc$n.linearInterpolation');
      }
      // A Sample or a Wavetable needs a file for its transpose.
      final needsFile = sample || type == 'wavetable';
      if (needsFile && _text('osc$n.fileName').isEmpty) {
        hide.addAll(['osc$n.transpose', 'osc$n.cents']);
      }
      // The File browser: Subtractive, or Ringmod's Wavetable.
      if (fm || (mode == 'ringmod' && type != 'wavetable')) {
        hide.addAll(['osc$n.fileName', 'osc$n.sampleRanges']);
      }
    }
    if (!fm) {
      for (final s in catalogueSettings) {
        if (s.name.startsWith('modulator')) hide.add(s.name);
      }
      hide.addAll([
        'defaultParams.modulator1Feedback',
        'defaultParams.modulator2Feedback',
        'defaultParams.modulator1Amount',
        'defaultParams.modulator2Amount',
      ]);
    }
    if (mode == 'ringmod') {
      hide.addAll(['defaultParams.oscAVolume', 'defaultParams.oscBVolume']);
    }
    if (fm) hide.add('defaultParams.noiseVolume');
    if (fm || types.contains('sample')) hide.add('osc2.oscillatorSync');
    if (types.any(fixedTypes.contains)) hide.add('mode');
    for (final f in ['lpf', 'hpf']) {
      if (_text('${f}Mode') == 'Off') {
        hide.addAll([
          'defaultParams.${f}Frequency',
          'defaultParams.${f}Resonance',
          'defaultParams.${f}Morph',
        ]);
      }
    }
    final modFx = _text('modFXType');
    const depth = {
      'chorus',
      'StereoChorus',
      'grainFX',
      'phaser',
      'TapeWarble',
      'dimension',
    };
    const feedback = {'flanger', 'phaser', 'grainFX', 'TapeWarble'};
    const offset = {
      'chorus',
      'StereoChorus',
      'grainFX',
      'TapeWarble',
      'dimension',
    };
    if (!depth.contains(modFx)) hide.add('defaultParams.modFXDepth');
    if (modFx == 'none') hide.add('defaultParams.modFXRate');
    if (!feedback.contains(modFx)) hide.add('defaultParams.modFXFeedback');
    if (!offset.contains(modFx)) hide.add('defaultParams.modFXOffset');
    if (_text('arpeggiator.arpMode') != 'arp') {
      const always = {
        'defaultParams.spreadVelocity',
        'defaultParams.noteProbability',
        'defaultParams.reverseProbability',
      };
      for (final s in catalogueSettings) {
        if (s.menuPath.first == 'Randomizer' &&
            s.name.startsWith('defaultParams.') &&
            !always.contains(s.name)) {
          hide.add(s.name);
        }
      }
    }
    if (_text('polyphonic') != 'poly') hide.add('maxVoices');
    if (tryUnsaved) {
      // The Freeverb has no filters; an Auto ducking has no shape or times.
      if (_values['song.reverb.model']?.number == Int64.ZERO) {
        hide.addAll(['song.reverb.hpf', 'song.reverb.lpf']);
      }
      if ((_values['song.reverb.compressor.volume']?.number ?? Int64.ZERO) <
          0) {
        hide.addAll([
          for (final x in ['shape', 'attack', 'release', 'sync'])
            'song.reverb.compressor.$x',
        ]);
      }
    }
    return {
      for (final name in hide)
        if (settingNamed(name) != null)
          name: settingNamed(name)!.hiddenReason ?? 'Not used by this sound',
    };
  }

  static List<pb.HiddenSetting> _hiddenList(Map<String, String> hidden) => [
    for (final s in catalogueSettings)
      if (hidden.containsKey(s.name))
        pb.HiddenSetting(name: s.name, reason: hidden[s.name]),
  ];

  /// The options each choice Setting offers now, as `getOptions()` would.
  Map<String, List<pb.OptionChoice>> _options() {
    final ring = _text('mode') == 'ringmod';
    final out = <String, List<pb.OptionChoice>>{};
    for (final s in catalogueSettings) {
      if (s.notInPreset && !(tryUnsaved && isNotSaved(s))) continue;
      if (s.display == 'sync') {
        out[s.name] = _syncOptions(
          s.name == 'sidechain.sync' || s.name == 'song.reverb.compressor.sync'
              ? 10
              : null,
        );
        continue;
      }
      var options = s.options;
      if (options == null || options.isEmpty) continue;
      if (ring && s.name.endsWith('.type') && s.name.startsWith('osc')) {
        options = options.sublist(0, 7);
      }
      out[s.name] = [
        for (final o in options)
          pb.OptionChoice(value: '${o.value}', label: o.label),
      ];
    }
    return out;
  }

  /// A sync's options, the first [count] (all with null).
  static List<pb.OptionChoice> syncOptions(int? count) => _syncOptions(count);

  static List<pb.OptionChoice> _syncOptions(int? count) {
    const levels = [
      ('0:0', 'Off'),
      ('0:1', '4 bars'),
      ('0:2', '2 bars'),
      ('0:3', '1 bar'),
      ('0:4', '2nd'),
      ('0:5', '4th'),
      ('0:6', '8th'),
      ('0:7', '16th'),
      ('0:8', '32nd'),
      ('0:9', '64th'),
      ('10:4', '2nd triplet'),
      ('10:5', '4th triplet'),
      ('10:6', '8th triplet'),
      ('10:7', '16th triplet'),
      ('19:4', '2nd dotted'),
      ('19:5', '4th dotted'),
      ('19:6', '8th dotted'),
      ('19:7', '16th dotted'),
    ];
    final list = count == null ? levels : levels.take(count);
    return [for (final (v, l) in list) pb.OptionChoice(value: v, label: l)];
  }

  // ---- Edits ----

  /// The Settings that change what shows: the catalogue's changesShown, which
  /// the Engine's tests hold against the firmware's isRelevant() (E43).
  static final Set<String> showsFirst = {
    for (final s in catalogueSettings)
      if (s.changesShown) s.name,
  };

  pb.SoundChanged _edit(pb.Edit edit) {
    _lastSeq = edit.seq.toInt();
    final hiddenBefore = _hidden();
    final optionsBefore = _options();
    final before = Map<String, pb.Value>.of(_values);
    // Any change to a cutsVoices Setting releases the voices first, even
    // where the firmware wouldn't and even if the Setting is then refused
    // (spec-v2 §5.5): the editor builds sounds.
    final released = edit.settings.any(
      (sv) =>
          (settingNamed(sv.name)?.cutsVoices ?? false) &&
          valueText(before[sv.name] ?? pb.Value()) != valueText(sv.value),
    );

    // The first pass: the Settings that change what shows. Each is tried
    // against what shows now, in the edit's order, and one refused is tried
    // again once the others have applied, so a Setting another one shows
    // applies whichever comes first. Where two can't both hold, the one that
    // can apply first, in the edit's order, wins (spec-v2 §5.4).
    final refused = <String, String>{};
    void applied(pb.SettingValue sv) => refused.remove(sv.name);

    var pending = [
      for (final sv in edit.settings)
        if (showsFirst.contains(sv.name)) sv,
    ];
    while (pending.isNotEmpty) {
      final next = <pb.SettingValue>[];
      for (final sv in pending) {
        final error = _apply(sv);
        if (error == null) {
          applied(sv);
        } else {
          refused[sv.name] = error;
          next.add(sv);
        }
      }
      if (next.length == pending.length) break;
      pending = next;
    }
    // Then the rest, in the order given, against what shows after the pass.
    // One oscillator's markers apply together and keep their order as a
    // whole, or none applies (E53).
    for (final e in _markerGroups(edit).entries) {
      final error = _applyMarkers(e.key, e.value);
      for (final sv in e.value) {
        if (error == null) {
          applied(sv);
        } else {
          refused[sv.name] = error;
        }
      }
    }
    for (final sv in edit.settings) {
      if (showsFirst.contains(sv.name) || _markerOsc(sv.name) != null) {
        continue;
      }
      final error = _apply(sv);
      if (error == null) {
        applied(sv);
      } else {
        refused[sv.name] = error;
      }
    }
    final errors = [
      for (final sv in edit.settings)
        if (refused.remove(sv.name) case final message?)
          pb.EditError(name: sv.name, message: message),
    ];

    final cablesBefore = [for (final c in _cables) c.deepCopy()];
    for (final c in edit.cables) {
      final error = _applyCable(c);
      if (error != null) {
        errors.add(
          pb.EditError(
            name: cableKey(
              c.cable.source,
              c.cable.destination,
              c.hasDepthOf() ? c.depthOf : null,
            ),
            message: error,
          ),
        );
      }
    }
    final cableChanges = _cableDiff(cablesBefore, _cables);

    final hiddenAfter = _hidden();
    final optionsAfter = _options();
    final hiddenChanged = !_sameKeys(hiddenBefore, hiddenAfter);
    // A changed file carries what a load resets, changed or not (E53).
    final carried = <String>{
      for (final n in [1, 2])
        if (valueText(before['osc$n.fileName'] ?? pb.Value()) !=
            valueText(_values['osc$n.fileName'] ?? pb.Value()))
          ...loadResets(n),
    };
    return pb.SoundChanged(
      seq: edit.seq,
      changes: [
        for (final s in catalogueSettings)
          if (_values.containsKey(s.name) &&
              (carried.contains(s.name) ||
                  valueText(before[s.name] ?? pb.Value()) !=
                      valueText(_values[s.name]!)))
            pb.SettingChange(
              name: s.name,
              oldValue: before[s.name],
              newValue: _values[s.name],
            ),
      ],
      cableChanges: cableChanges,
      hiddenChanged: hiddenChanged,
      hidden: hiddenChanged ? _hiddenList(hiddenAfter) : const [],
      options: [
        for (final e in optionsAfter.entries)
          if (!_sameChoices(optionsBefore[e.key], e.value))
            pb.SettingOptions(name: e.key, choices: e.value),
      ],
      voicesReleased: released,
      errors: errors,
    );
  }

  /// Applies one Setting against what shows now; returns why it was refused,
  /// or null. `_edit` calls it for the Settings that change what shows until
  /// none more applies, then for the rest, so a Setting is refused as hidden
  /// only if it's hidden after the first pass (spec-v2 §5.4).
  String? _apply(pb.SettingValue sv) {
    final s = settingNamed(sv.name);
    if (s == null ||
        (s.notInPreset && !(tryUnsaved && isNotSaved(s))) ||
        s.storedIn == 'cable') {
      return 'unknown Setting';
    }
    final v = sv.value;
    // A read-only Setting set to the value it has is no error (E53).
    if (s.readOnly) {
      return valueText(_values[s.name] ?? pb.Value()) == valueText(v)
          ? null
          : 'not editable in the app yet';
    }
    if (s.route == 'sample_file') return _loadFile(s.name, v.text);
    final hiddenReason = _hidden()[s.name];
    if (hiddenReason != null &&
        valueText(_values[s.name] ?? pb.Value()) != valueText(v)) {
      return 'hidden: $hiddenReason';
    }
    if (isChoice(s)) {
      final choices = _options()[s.name] ?? const [];
      if (!choices.any((c) => c.value == valueText(v))) {
        return 'not an option: ${valueText(v)}';
      }
      _values[s.name] = v;
    } else if (s.valueType == 'number') {
      if (!v.hasNumber()) return 'needs a number';
      var n = v.number.toInt();
      final inMap = s.displayMap?.containsKey(n) ?? false;
      if (!inMap && s.min != null && s.max != null) n = n.clamp(s.min!, s.max!);
      _values[s.name] = numberValue(n);
    } else {
      if (!v.hasText()) return 'needs text';
      _values[s.name] = v;
    }
    if (s.name == 'mode') _resetForMode();
    return null;
  }

  /// What loading a file into oscillator [n] resets, which its reply
  /// carries changed or not (E53's `addLoadResets`).
  static List<String> loadResets(int n) => [
    'osc$n.loopMode',
    'osc$n.transpose',
    'osc$n.cents',
    for (final m in kMarkerNames) 'osc$n.zone.$m',
    'defaultParams.osc${n == 1 ? 'A' : 'B'}Volume',
  ];

  /// The four markers' names after `osc<n>.zone.`, in their order.
  static const List<String> kMarkerNames = [
    'startSamplePos',
    'startLoopPos',
    'endLoopPos',
    'endSamplePos',
  ];

  /// The oscillator [name] is a marker of, or null.
  static int? _markerOsc(String name) {
    final m = RegExp(r'^osc([12])\.zone\.(\w+)$').firstMatch(name);
    if (m == null || !kMarkerNames.contains(m.group(2))) return null;
    return int.parse(m.group(1)!);
  }

  static Map<int, List<pb.SettingValue>> _markerGroups(pb.Edit edit) {
    final out = <int, List<pb.SettingValue>>{};
    for (final sv in edit.settings) {
      final n = _markerOsc(sv.name);
      if (n != null) out.putIfAbsent(n, () => []).add(sv);
    }
    return out;
  }

  /// Oscillator [n]'s markers [group], as E53 applies them: clamped into
  /// the file, and in order as a whole (start < end; a loop point 0 or
  /// strictly between them, loop start before loop end), or none applies.
  String? _applyMarkers(int n, List<pb.SettingValue> group) {
    final file = samples.file(_text('osc$n.fileName'));
    final now = {
      for (final m in kMarkerNames)
        m: (_values['osc$n.zone.$m']?.number ?? Int64.ZERO).toInt(),
    };
    if (group.every(
      (sv) => now[sv.name.split('.').last] == sv.value.number.toInt(),
    )) {
      return null;
    }
    if (_text('osc$n.type') != 'sample' || file == null) {
      return 'hidden: Only a Sample oscillator';
    }
    for (final sv in group) {
      now[sv.name.split('.').last] = sv.value.number.toInt().clamp(
        0,
        file.frames,
      );
    }
    final start = now['startSamplePos']!, end = now['endSamplePos']!;
    final ls = now['startLoopPos']!, le = now['endLoopPos']!;
    bool inside(int p) => p == 0 || (p > start && p < end);
    if (start >= end ||
        !inside(ls) ||
        !inside(le) ||
        (ls != 0 && le != 0 && ls >= le)) {
      return 'the markers must stay in order: start, loop start, loop end, '
          'end';
    }
    for (final m in kMarkerNames) {
      _values['osc$n.zone.$m'] = numberValue(now[m]!);
    }
    return null;
  }

  /// Sets `osc<n>.fileName` ([name]) to card [path] as E53 does: the file
  /// loads as a Sample, its markers take the whole file and its repeat mode
  /// follows the browser's rule; an empty path takes the sample out.
  String? _loadFile(String name, String path) {
    final n = int.parse(name.substring(3, 4));
    if ((_values['osc$n.sampleRanges']?.number ?? Int64.ZERO) > 1) {
      return 'Multisample, ${_values['osc$n.sampleRanges']!.number} zones: '
          'edit on the Deluge';
    }
    if (path.isEmpty) {
      _values[name] = pb.Value(text: '');
      // A Wavetable keeps its one range (E54).
      _values['osc$n.sampleRanges'] = numberValue(
        _text('osc$n.type') == 'wavetable' ? 1 : 0,
      );
      for (final m in kMarkerNames) {
        _values['osc$n.zone.$m'] = numberValue(0);
      }
      return null;
    }
    final file = samples.file(path);
    if (file == null) return "the card hasn't got $path";
    if (_text('osc$n.type') == 'wavetable') return _loadWavetable(n, file);
    _values['osc$n.type'] = pb.Value(text: 'sample');
    _values[name] = pb.Value(text: path);
    _values['osc$n.sampleRanges'] = numberValue(1);
    for (final m in kMarkerNames) {
      _values['osc$n.zone.$m'] = numberValue(
        m == 'endSamplePos' ? file.frames : 0,
      );
    }
    final mode = (_values['osc$n.loopMode']?.number ?? Int64.ZERO).toInt();
    if (mode != 2 && mode != 3) {
      _values['osc$n.loopMode'] = numberValue(file.ms < 2002 ? 1 : 0);
    }
    _values['osc$n.transpose'] = numberValue(0);
    _values['osc$n.cents'] = numberValue(0);
    final volume = 'defaultParams.osc${n == 1 ? 'A' : 'B'}Volume';
    if ((_values[volume]?.number ?? Int64.ZERO) == Int64(-2147483648)) {
      _values[volume] = numberValue(2147483647);
    }
    return null;
  }

  /// Loads [file] into Wavetable oscillator [n] as E54 does: the type
  /// stays, and a file that isn't a wavetable (stereo, or not whole cycles)
  /// is refused.
  String? _loadWavetable(int n, FakeSampleFile file) {
    if (file.cycles == 0 || file.channels != 1) {
      return "${file.name} isn't a wavetable: it needs one channel and a "
          'clm chunk or whole 2048-frame cycles';
    }
    _values['osc$n.fileName'] = pb.Value(text: file.path);
    _values['osc$n.sampleRanges'] = numberValue(1);
    final volume = 'defaultParams.osc${n == 1 ? 'A' : 'B'}Volume';
    if ((_values[volume]?.number ?? Int64.ZERO) == Int64(-2147483648)) {
      _values[volume] = numberValue(2147483647);
    }
    return null;
  }

  /// Loads card [path] into oscillator [n] as an edit would, for the
  /// fake's own sounds (a new drum, New Kit from a sample).
  void loadFile(int n, String path) => _loadFile('osc$n.fileName', path);

  /// A synth mode change resets a few values, as the firmware's does.
  void _resetForMode() {
    _values['osc2.oscillatorSync'] = numberValue(0);
    if (_text('mode') == 'fm') {
      final noise = settingNamed('defaultParams.noiseVolume')!;
      _values[noise.name] = numberValue(storedNumber(noise, 0));
    }
  }

  /// One cable of an edit, as E42's Engine applies it (`applyCable`,
  /// spec-v2 §5.4): returns why it was refused, or null.
  String? _applyCable(pb.PatchCable c) {
    final source = c.cable.source;
    final dest = c.cable.destination;
    final depthOf = c.hasDepthOf() && c.depthOf.isNotEmpty ? c.depthOf : null;
    bool known(String s) => patchSources.any((p) => p.name == s);
    if (!known(source) || (depthOf != null && !known(depthOf))) {
      return 'unknown cable source';
    }
    if (cableTarget(dest, depthOf ?? source) == null) {
      return 'unknown cable: no destination of that name takes this source';
    }
    final given = c.polarity;
    if (given.isNotEmpty && given != 'bipolar' && given != 'unipolar') {
      return 'wrong value: polarity is "bipolar" or "unipolar"';
    }
    final amount = c.amount.toInt().clamp(-kCableMax, kCableMax);
    final key = cableKey(source, dest, depthOf);
    final i = _cables.indexWhere((x) => keyOf(x) == key);
    final polarityChanges =
        given.isNotEmpty &&
        hasPolarity(source) &&
        (i < 0 || _cables[i].polarity != given);
    if (amount == 0) {
      // Deleting is allowed even for a cable the firmware refuses.
      if (i >= 0) _cables.removeAt(i);
      return null;
    }
    final refused =
        cableRefusal(
          source,
          dest,
          depthOf: depthOf,
          valueOf: (n) => _values[n],
        ) !=
        null;
    if (i < 0) {
      if (refused) return "the firmware doesn't allow this cable";
      if (depthOf != null &&
          !_cables.any((x) => keyOf(x) == cableKey(depthOf, dest))) {
        return 'no cable $depthOf->$dest to control the depth of';
      }
      final made = pb.PatchCable(
        cable: pb.Cable(source: source, destination: dest),
        amount: Int64(amount),
        polarity: given.isNotEmpty && hasPolarity(source)
            ? given
            : defaultPolarity(source),
      );
      if (depthOf != null) made.depthOf = depthOf;
      _cables.add(made);
      return null;
    }
    final old = _cables[i];
    if (refused && (amount != old.amount.toInt() || polarityChanges)) {
      return "the firmware doesn't allow this cable: only deleting it "
          '(amount 0) is allowed';
    }
    _cables[i] = old.deepCopy()
      ..amount = Int64(amount)
      ..polarity = polarityChanges ? given : old.polarity;
    return null;
  }

  /// What changed between two cable lists, as the Engine's diff lists it:
  /// changed and deleted cables in [before]'s order, then new ones.
  static List<pb.CableChange> _cableDiff(
    List<pb.PatchCable> before,
    List<pb.PatchCable> after,
  ) {
    pb.CableChange change(
      pb.PatchCable c,
      Int64 oldAmount,
      Int64 newAmount,
      String oldPolarity,
      String newPolarity,
    ) {
      final cc = pb.CableChange(
        cable: c.cable,
        oldAmount: oldAmount,
        newAmount: newAmount,
        oldPolarity: oldPolarity,
        newPolarity: newPolarity,
      );
      if (c.hasDepthOf()) cc.depthOf = c.depthOf;
      return cc;
    }

    final afterByKey = {for (final c in after) keyOf(c): c};
    final beforeKeys = {for (final c in before) keyOf(c)};
    return [
      for (final b in before)
        if (afterByKey[keyOf(b)] case final a?)
          if (a.amount != b.amount || a.polarity != b.polarity)
            change(b, b.amount, a.amount, b.polarity, a.polarity)
          else
            ...[]
        else
          change(b, b.amount, Int64.ZERO, b.polarity, ''),
      for (final a in after)
        if (!beforeKeys.contains(keyOf(a)))
          change(a, Int64.ZERO, a.amount, '', a.polarity),
    ];
  }

  static bool _sameKeys(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.keys.every(b.containsKey);

  static bool _sameChoices(List<pb.OptionChoice>? a, List<pb.OptionChoice> b) {
    if (a == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].value != b[i].value) return false;
    }
    return true;
  }

  // ---- XML and rolls ----

  /// The fake's own file form, not the firmware's: every Setting as an
  /// attribute by its name, and each cable as a `patchCable` element. It
  /// reads back through [_readXml], so a recovery copy reopens the same.
  String _xml() => _xmlOf(_values, _cables);

  static String _xmlOf(
    Map<String, pb.Value> values,
    List<pb.PatchCable> cableList,
  ) {
    // The Not saved values never reach the file or the recovery copy
    // (spec-v2 §15).
    final attrs = [
      for (final e in values.entries)
        if (!isNotSavedName(e.key)) '${e.key}="${_esc(valueText(e.value))}"',
    ];
    final cables = [
      for (final c in cableList)
        '  <patchCable source="${_esc(c.cable.source)}" '
            'destination="${_esc(c.cable.destination)}" '
            '${c.hasDepthOf() ? 'depthOf="${_esc(c.depthOf)}" ' : ''}'
            'amount="${c.amount}" polarity="${_esc(c.polarity)}"/>',
    ];
    return '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<sound ${attrs.join(' ')}>\n${cables.join('\n')}\n</sound>\n';
  }

  static String _esc(String v) => v
      .replaceAll('&', '&amp;')
      .replaceAll('"', '&quot;')
      .replaceAll('<', '&lt;');

  static String _unesc(String v) => v
      .replaceAll('&lt;', '<')
      .replaceAll('&quot;', '"')
      .replaceAll('&amp;', '&');

  static final _attr = RegExp(r'([\w.]+)="([^"]*)"');

  static Map<String, String> _attrs(String tag) => {
    for (final m in _attr.allMatches(tag)) m.group(1)!: _unesc(m.group(2)!),
  };

  /// Takes the values [_xml] wrote.
  void _readXml(String xml) {
    final sound = RegExp(r'<sound\b[^>]*>').firstMatch(xml);
    if (sound == null) return;
    for (final e in _attrs(sound.group(0)!).entries) {
      final s = settingNamed(e.key);
      if (s == null || s.notInPreset || s.storedIn == 'cable') continue;
      final n = s.valueType == 'number' ? int.tryParse(e.value) : null;
      _values[e.key] = n != null ? numberValue(n) : pb.Value(text: e.value);
    }
    final cables = RegExp(r'<patchCable\b[^>]*>').allMatches(xml).toList();
    if (cables.isEmpty) return;
    _cables.clear();
    for (final m in cables) {
      final a = _attrs(m.group(0)!);
      final c = pb.PatchCable(
        cable: pb.Cable(source: a['source'], destination: a['destination']),
        amount: Int64(int.tryParse(a['amount'] ?? '') ?? 0),
        polarity: a['polarity'] ?? '',
      );
      if (a['depthOf'] case final depthOf?) c.depthOf = depthOf;
      _cables.add(c);
    }
  }

  /// Answers a `Roll` once [FakeBackend] has checked the card (spec-v2
  /// §8.3, §8.5, §10.5): a whole roll's XML, or an area roll's edit of the
  /// open sound. The draws are the fake's own, from the Roll number, so the
  /// same number gives the same sound.
  pb.FromEngine roll(pb.Roll roll) {
    pb.FromEngine failed(String error) => pb.FromEngine(
      rollFailed: pb.RollFailed(id: roll.id, error: error),
    );
    final template = templates
        .where((t) => t.id == roll.templateId)
        .firstOrNull;
    // E50's refusals (spec-v2 §10.5), in serve's order.
    if (template == null) {
      return failed("unknown template '${roll.templateId}'");
    }
    if (roll.hasArea()) {
      if (!_allAreas.contains(roll.area)) {
        return failed(
          "unknown area '${roll.area}': oscillators, filter, envelopes, "
          'modulation or fx',
        );
      }
      if (!template.areas.contains(roll.area)) {
        return failed(
          "the template '${template.id}' draws nothing in the ${roll.area} "
          'area',
        );
      }
      if (_kit != null) return failed(kitRefusal);
      if (!_open) return failed('no sound is open');
    }
    final number = roll.hasRollNumber() ? roll.rollNumber : _rollNumber++;
    final done = pb.RollDone(
      id: roll.id,
      templateId: roll.templateId,
      rollNumber: number,
      draws: 1 + number % 3,
      metrics: pb.RollMetrics(
        peakDbfs: -6.0,
        rmsDbfs: -18.0,
        minNoteRmsDbfs: -24.0,
        tailRmsDbfs: -70.0,
      ),
    );
    if (roll.hasArea()) {
      // The area's Settings, and the cable edits that turn the sound's
      // cables into the rolled ones (spec-v2 §8.5). The XML is the sound
      // with the edit, as the Engine's.
      final edit = _areaEdit(roll.area, number, _text('mode') == 'fm');
      done.areaEdit = edit;
      final values = Map.of(_values);
      for (final sv in edit.settings) {
        values[sv.name] = sv.value;
      }
      done.xml = _xmlOf(values, _withCables(_cables, edit.cables));
    } else {
      final fm = roll.templateId == 'bell';
      final values = _defaults(fm: fm);
      var cables = _defaultCables();
      for (final area in template.areas) {
        final edit = _areaEdit(area, number, fm);
        for (final sv in edit.settings) {
          values[sv.name] = sv.value;
        }
        cables = _withCables(cables, edit.cables);
      }
      done.xml = _xmlOf(values, cables);
    }
    return pb.FromEngine(rollDone: done);
  }

  /// What the fake's rolls draw in each area: a Setting and its display
  /// range. An FM sound's oscillators are its modulators.
  static const Map<String, List<(String, int, int)>> _rollDraws = {
    'oscillators': [
      ('defaultParams.oscAVolume', 30, 50),
      ('defaultParams.oscBVolume', 0, 40),
    ],
    'oscillators-fm': [
      ('defaultParams.modulator1Amount', 10, 40),
      ('defaultParams.modulator2Amount', 0, 30),
    ],
    'filter': [
      ('defaultParams.lpfFrequency', 12, 40),
      ('defaultParams.lpfResonance', 0, 25),
    ],
    'envelopes': [
      ('defaultParams.envelope1.attack', 0, 20),
      ('defaultParams.envelope1.release', 5, 35),
      ('defaultParams.envelope2.decay', 10, 40),
    ],
    'modulation': [('defaultParams.lfo1Rate', 10, 40)],
    'fx': [
      ('defaultParams.reverbAmount', 0, 25),
      ('defaultParams.delayFeedback', 0, 20),
    ],
  };

  /// Area [area] drawn again from Roll number [number] over [_cables]: the
  /// modulation keeps one envelope 2 cable to the filter and deletes the
  /// other envelope and LFO cables.
  pb.Edit _areaEdit(String area, int number, bool fm) {
    final edit = pb.Edit();
    final draws =
        _rollDraws[area == 'oscillators' && fm ? 'oscillators-fm' : area];
    for (final (name, lo, hi) in draws ?? const <(String, int, int)>[]) {
      final s = settingNamed(name)!;
      edit.settings.add(
        pb.SettingValue(
          name: name,
          value: numberValue(storedNumber(s, _draw(number, name, lo, hi))),
        ),
      );
    }
    if (area == 'modulation') {
      final rolled = _cable(
        'envelope2',
        'defaultParams.lpfFrequency',
        _draw(number, 'envelope2', 5, 30) * 100,
        '',
      );
      edit.cables.add(rolled);
      for (final c in _open ? _cables : _defaultCables()) {
        final source = c.cable.source;
        final same =
            source == rolled.cable.source &&
            c.cable.destination == rolled.cable.destination &&
            !c.hasDepthOf();
        if (same ||
            !(source.startsWith('lfo') || source.startsWith('envelope'))) {
          continue;
        }
        edit.cables.add(c.deepCopy()..amount = Int64.ZERO);
      }
    }
    return edit;
  }

  /// [cables] with cable [edits] applied: amount 0 deletes.
  static List<pb.PatchCable> _withCables(
    List<pb.PatchCable> cables,
    List<pb.PatchCable> edits,
  ) {
    bool same(pb.PatchCable a, pb.PatchCable b) =>
        a.cable.source == b.cable.source &&
        a.cable.destination == b.cable.destination &&
        a.hasDepthOf() == b.hasDepthOf() &&
        a.depthOf == b.depthOf;
    final out = [for (final c in cables) c.deepCopy()];
    for (final e in edits) {
      final i = out.indexWhere((c) => same(c, e));
      if (e.amount == 0) {
        if (i >= 0) out.removeAt(i);
      } else if (i >= 0) {
        out[i].amount = e.amount;
      } else {
        out.add(e.deepCopy()..polarity = 'unipolar');
      }
    }
    return out;
  }

  /// A display value in [lo, hi] for [name], from Roll number [number].
  static int _draw(int number, String name, int lo, int hi) {
    var h = number & 0xffffffff;
    for (final c in name.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    h = (h * 1103515245 + 12345) & 0x7fffffff;
    return lo + h % (hi - lo + 1);
  }
}

/// Voice [index] of fake bank [path] as `osc1.dx7patch.*` values: invented
/// from the two numbers, the same each time, named as the bank lists it
/// (ten characters, padded with spaces, as E54's `name`).
Map<String, pb.Value> fakeDx7Voice(String path, int index) {
  final bank = FakeSamples.dx7Bank(path);
  final seed = (path.length * 31 + index * 17) & 0x7fffffff;
  int pick(int salt, int lo, int hi) =>
      lo + ((seed * 2654435761 + salt * 40503) & 0xffff) % (hi - lo + 1);
  final name = (bank == null ? 'INIT VOICE' : bank.names[index]).padRight(10);
  const p = 'osc1.dx7patch';
  return {
    '$p.algorithm': numberValue(pick(1, 0, 31)),
    '$p.feedback': numberValue(pick(2, 0, 7)),
    '$p.lfoSpeed': numberValue(pick(3, 10, 60)),
    '$p.lfoPitchModDepth': numberValue(pick(4, 0, 20)),
    '$p.transpose': numberValue(24),
    '$p.name': pb.Value(text: name.substring(0, 10)),
    for (var k = 1; k <= 6; k++) ...{
      '$p.op$k.outputLevel': numberValue(k == 1 ? 99 : pick(10 + k, 50, 99)),
      '$p.op$k.freqCoarse': numberValue(pick(20 + k, 0, 7)),
      '$p.op$k.freqFine': numberValue(0),
      '$p.op$k.rate1': numberValue(pick(30 + k, 60, 99)),
      '$p.op$k.rate2': numberValue(pick(40 + k, 20, 80)),
      '$p.op$k.rate3': numberValue(pick(50 + k, 10, 70)),
      '$p.op$k.rate4': numberValue(pick(60 + k, 30, 80)),
      '$p.op$k.level1': numberValue(99),
      '$p.op$k.level2': numberValue(pick(70 + k, 60, 95)),
      '$p.op$k.level3': numberValue(pick(80 + k, 0, 80)),
      '$p.op$k.level4': numberValue(0),
    },
  };
}
