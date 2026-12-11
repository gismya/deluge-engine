import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';

const _capabilities = [
  Capabilities.setups,
  Capabilities.audition,
  Capabilities.editor,
  Capabilities.save,
  Capabilities.kits,
  Capabilities.samples,
];

const _kit = 'KITS/000 TR-808.XML';
const _synth = 'SYNTHS/000 Rich Saw Bass.XML';
const _loose = 'SAMPLES/Tape Snares/Snare Loose.wav';

class _Picker implements SampleFilePicker {
  String? next;
  @override
  Future<String?> pickSample() async => next;
}

class _Env {
  _Env({List<String> capabilities = _capabilities})
    : backend = FakeBackend(
        capabilities: capabilities,
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      ) {
    model = AppModel(
      backend: backend,
      store: MemoryStateStore(
        initial: const AppDocumentState(cardFolder: '/cards/test'),
      ),
    );
    samples.picker = picker;
  }

  final FakeBackend backend;
  late final AppModel model;
  final _Picker picker = _Picker();
  EditorModel get e => model.editor;
  SamplesModel get samples => model.editor.samples;

  List<pb.ToEngine> sent(pb.ToEngine_Kind kind) => [
    for (final m in backend.sentMessages)
      if (m.whichKind() == kind) m,
  ];

  Future<void> open(String path) async {
    await model.init();
    await pumpEventQueue();
    await e.open(path: path);
    await pumpEventQueue();
  }
}

void main() {
  test('a folder is asked for once and its listing kept', () async {
    final env = _Env();
    await env.open(_kit);
    final s = env.samples;
    expect(s.listing('SAMPLES/Tape Snares'), isNull);
    expect(s.listing('SAMPLES/Tape Snares'), isNull);
    await pumpEventQueue();
    final l = s.listing('SAMPLES/Tape Snares')!;
    expect(l.files.map((f) => f.name), contains('Snare Loose.wav'));
    // Sorted by name without case, as the Engine sorts.
    expect(l.files.first.name, 'Snare Brush Hit.wav');
    expect(env.sent(pb.ToEngine_Kind.listFolder), hasLength(1));
    expect(s.sizeOf(_loose), greaterThan(40000));
    final top = s.listing('SAMPLES');
    await pumpEventQueue();
    expect(top, isNull);
    expect(
      s.listing('SAMPLES')!.folders.map((f) => (f.name, f.fileCount)),
      contains(('Tape Snares', 6)),
    );
  });

  test('replies match the asks in order: a refused folder or waveform '
      'is kept as an error, not asked again', () async {
    final env = _Env();
    await env.open(_kit);
    final s = env.samples;
    s.listing('SAMPLES/Nope');
    s.listing('SAMPLES/Hats');
    s.waveform('SAMPLES/Hats/Gone.wav');
    s.waveform(_loose, start: 100, end: 200);
    s.waveform(_loose);
    await pumpEventQueue();
    expect(s.listingError('SAMPLES/Nope'), contains('no folder'));
    expect(s.listing('SAMPLES/Hats'), isNotNull);
    expect(s.waveformError('SAMPLES/Hats/Gone.wav'), isNotNull);
    final range = s.waveform(_loose, start: 100, end: 200)!;
    expect((range.startFrame.toInt(), range.endFrame.toInt()), (100, 200));
    expect(range.peaks, hasLength(100));
    final whole = s.waveform(_loose)!;
    expect(whole.startFrame.toInt(), 0);
    expect(whole.channels, 1);
    expect(whole.peaks, hasLength(2000));
    s.listing('SAMPLES/Nope');
    s.waveform('SAMPLES/Hats/Gone.wav');
    await pumpEventQueue();
    expect(env.sent(pb.ToEngine_Kind.listFolder), hasLength(2));
    expect(env.sent(pb.ToEngine_Kind.getWaveform), hasLength(3));
  });

  test('without `samples` nothing is asked for', () async {
    final env = _Env(
      capabilities: [
        for (final c in _capabilities)
          if (c != Capabilities.samples) c,
      ],
    );
    await env.open(_kit);
    expect(env.samples.listing('SAMPLES'), isNull);
    expect(env.samples.waveform(_loose), isNull);
    await pumpEventQueue();
    expect(env.sent(pb.ToEngine_Kind.listFolder), isEmpty);
    expect(env.sent(pb.ToEngine_Kind.getWaveform), isEmpty);
  });

  test('the browser opens on the drum\'s folder, highlights and plays a '
      'file; Use this sample assigns it as one undo step', () async {
    final env = _Env();
    await env.open(_kit);
    final e = env.e;
    e.selectDrum(1);
    final s = env.samples;
    s.openBrowser();
    expect(s.browser!.folder, 'SAMPLES/Tape Snares');
    expect(s.browser!.highlighted, 'SAMPLES/Tape Snares/Snare Tight.wav');
    s.highlight(_loose);
    await pumpEventQueue();
    final audition = env.sent(pb.ToEngine_Kind.audition).last.audition;
    expect(audition.path, _loose);
    await s.useHighlighted();
    await pumpEventQueue();
    expect(s.browser, isNull);
    final edit = env.sent(pb.ToEngine_Kind.edit).last.edit;
    expect(edit.settings.single.name, 'soundSources.1.osc1.fileName');
    expect(edit.settings.single.value.text, _loose);
    expect(e.value('osc1.fileName')!.text, _loose);
    // The drum takes the file's name (E53), and the list shows its sample.
    expect(e.drumName(1), 'Snare Loose');
    expect(e.drums[1].samplePath, _loose);
    expect(env.model.statusMessage, 'The drum on C#1 plays Snare Loose.wav');
    await e.undo();
    await pumpEventQueue();
    expect(
      e.value('osc1.fileName')!.text,
      'SAMPLES/Tape Snares/Snare Tight.wav',
    );
    expect(e.drumName(1), 'Snare Tight');
    // The undo sets the old file and what the load reset (E53's carried
    // Settings), in one edit.
    final undo = env.sent(pb.ToEngine_Kind.edit).last.edit;
    expect(
      undo.settings.map((sv) => sv.name),
      containsAll([
        'soundSources.1.osc1.fileName',
        'soundSources.1.osc1.zone.endSamplePos',
        'soundSources.1.osc1.loopMode',
      ]),
    );
  });

  test('the browser follows the shown drum and closes on Kit FX or a MIDI '
      'drum, or when another sound opens', () async {
    final env = _Env();
    await env.open(_kit);
    final s = env.samples;
    s.openBrowser();
    env.e.selectDrum(2);
    expect(s.browser, isNotNull);
    env.e.selectDrum(7);
    expect(s.browser, isNull);
    env.e.selectDrum(0);
    s.openBrowser();
    env.e.selectDrum(kKitFx);
    expect(s.browser, isNull);
    s.openBrowser();
    await env.e.open(path: _synth);
    await pumpEventQueue();
    expect(s.browser, isNull);
  });

  test('Add, from a sample: the new drum, then the browser on it', () async {
    final env = _Env();
    await env.open(_kit);
    env.e.selectDrum(3);
    await env.e.addSampleDrum();
    await pumpEventQueue();
    expect(env.e.drum, 4);
    expect(env.e.drums[4].samplePath, '');
    expect(env.samples.browser?.mode, BrowserMode.assign);
    env.samples.highlight(_loose);
    await env.samples.useHighlighted();
    await pumpEventQueue();
    expect(env.e.drums[4].samplePath, _loose);
    expect(env.e.drumName(4), 'Snare Loose');
  });

  test('an import\'s note says why its card name differs', () {
    expect(importRenameNote('/a/Kick.wav', 'SAMPLES/IMPORTED/KICK.WAV'), '');
    expect(
      importRenameNote('/a/Kick.wav', 'SAMPLES/IMPORTED/Kick 2.wav'),
      ' ("Kick.wav" was taken)',
    );
    expect(
      importRenameNote('/a/Kick?.wav', 'SAMPLES/IMPORTED/Kick_.wav'),
      ' (saved as "Kick_.wav")',
    );
    expect(
      importRenameNote('/a/Kick', 'SAMPLES/IMPORTED/Kick.wav'),
      ' (saved as "Kick.wav")',
    );
  });

  test('Add sample… says the drum plays it only once the Engine took it, '
      'and names the drum it was sent to', () async {
    final env = _Env();
    await env.open(_kit);
    env.e.selectDrum(4);
    final s = env.samples;
    env.backend.holdEdits = true;
    env.picker.next = '/Users/me/Downloads/Field Clap.wav';
    await s.addSample();
    await pumpEventQueue();
    expect(s.browser!.message, isNot(contains('plays it')));
    expect(env.model.statusMessage, isNot(contains('plays it')));
    // Another drum shown before the reply: the message is still drum 4's.
    env.e.selectDrum(1);
    await env.backend.releaseEdits();
    await pumpEventQueue();
    expect(env.model.statusMessage, contains('the drum on E1 plays it'));
  });

  test('Add sample… copies the file in under a free name, assigns it and '
      'shows it in IMPORTED, tagged Added', () async {
    final env = _Env();
    await env.open(_kit);
    env.e.selectDrum(4);
    final s = env.samples;
    s.listing(kImportedFolder);
    await pumpEventQueue();
    env.picker.next = '/Users/me/Downloads/Field Clap.wav';
    await s.addSample();
    await pumpEventQueue();
    expect(
      env.sent(pb.ToEngine_Kind.importSample).single.importSample.hostPath,
      '/Users/me/Downloads/Field Clap.wav',
    );
    const landed = 'SAMPLES/IMPORTED/Field Clap 2.wav';
    final b = s.browser!;
    expect(
      (b.folder, b.highlighted, b.added),
      (kImportedFolder, landed, landed),
    );
    expect(b.message, contains('the drum on E1 plays it now'));
    expect(env.e.value('osc1.fileName')!.text, landed);
    expect(env.model.statusMessage, contains('("Field Clap.wav" was taken)'));
    // The folder is listed again, with the new file.
    expect(s.listing(kImportedFolder), isNull);
    await pumpEventQueue();
    expect(
      s.listing(kImportedFolder)!.files.map((f) => f.name),
      contains('Field Clap 2.wav'),
    );
    // A cancelled pick sends nothing.
    env.picker.next = null;
    await s.addSample();
    expect(env.sent(pb.ToEngine_Kind.importSample), hasLength(1));
  });

  test('a refused import says so and assigns nothing', () async {
    final env = _Env();
    await env.open(_kit);
    env.picker.next = '/Users/me/x/';
    final before = env.sent(pb.ToEngine_Kind.edit).length;
    await env.samples.addSample();
    await pumpEventQueue();
    expect(env.model.statusMessage, contains("Couldn't add"));
    expect(env.sent(pb.ToEngine_Kind.edit), hasLength(before));
    expect(env.samples.importing, isFalse);
  });

  test('New Kit from a sample opens an unsaved one-drum Kit on its '
      'Oscillator 1', () async {
    final env = _Env();
    await env.open(_synth);
    final s = env.samples;
    s.openBrowser(mode: BrowserMode.newKit, folder: 'SAMPLES/Breaks');
    s.highlight('SAMPLES/Breaks/Break Loop 02.wav');
    env.e.selectModule('Filters');
    await s.makeKit();
    await pumpEventQueue();
    final open = env.sent(pb.ToEngine_Kind.openSound).last.openSound;
    expect(open.kitFromSample, 'SAMPLES/Breaks/Break Loop 02.wav');
    final e = env.e;
    expect(e.isKit, isTrue);
    expect(e.name, 'Break Loop 02 Kit');
    expect(e.sourcePath, '');
    expect(e.edited, isTrue);
    expect(e.drums, hasLength(1));
    expect(e.drumName(0), 'Break Loop 02');
    expect(e.drum, 0);
    expect(e.module, 'Oscillator 1');
    expect(s.browser, isNull);
    expect(env.model.statusMessage, startsWith('New Kit: one drum playing'));
    // Its recovery copy came at once.
    expect(e.recoveryFiles.read(), contains('Break Loop 02'));
  });

  test('a marker edit is one undo step; markers keep their order', () async {
    final env = _Env();
    await env.open(_kit);
    final e = env.e;
    await e.setValue('osc1.zone.startSamplePos', numberValue(270));
    await pumpEventQueue();
    expect(e.value('osc1.zone.startSamplePos')!.number.toInt(), 270);
    await e.undo();
    await pumpEventQueue();
    expect(e.value('osc1.zone.startSamplePos')!.number.toInt(), 0);
    final end = e.value('osc1.zone.endSamplePos')!.number.toInt();
    await e.setValue('osc1.zone.startSamplePos', numberValue(end));
    await pumpEventQueue();
    expect(e.value('osc1.zone.startSamplePos')!.number.toInt(), 0);
    expect(env.model.statusMessage, contains('in order'));
  });
}
