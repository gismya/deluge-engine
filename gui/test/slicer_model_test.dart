import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/slicer.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';

// The slice view's model (spec-v2 §13.6, G35) on FakeBackend's Kit and its
// fake slicer: equal slices, manual points, a slice heard before slicing,
// Slice into N and its undo and redo.

const _break = 'SAMPLES/Breaks/Break Loop 01.wav'; // 4 s, 176400 frames
const _frames = 176400;

class _Env {
  _Env({bool audition = true})
    : backend = FakeBackend(
        capabilities: [
          if (audition) Capabilities.audition,
          Capabilities.editor,
          Capabilities.save,
          Capabilities.kits,
          Capabilities.samples,
        ],
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      ) {
    model = AppModel(
      backend: backend,
      store: MemoryStateStore(
        initial: const AppDocumentState(cardFolder: '/cards/test'),
      ),
    );
  }

  final FakeBackend backend;
  late final AppModel model;
  EditorModel get e => model.editor;
  SlicerModel get s => e.slicer;

  List<pb.ToEngine> get sent => backend.sentMessages;

  /// New Kit from a sample: one drum playing [_break], the slice view
  /// open on it with its waveform read.
  Future<void> openSlicer() async {
    await model.init();
    await pumpEventQueue();
    await e.openKitFromSample(_break);
    await pumpEventQueue();
    s.open(_break);
    s.frames; // asks for the waveform
    await pumpEventQueue();
  }
}

void main() {
  test('equal slices divide the file as doSlice does, 2 to 256', () async {
    final env = _Env();
    await env.openSlicer();
    final s = env.s;
    expect(s.isOpen, isTrue);
    expect(s.frames, _frames);
    expect(s.count, kDefaultSlices);
    expect(s.startsOf(_frames).take(3), [0, 11025, 22050]);
    expect(s.rangeOf(15, _frames), (165375, _frames));
    s.setCount(1);
    expect(s.count, 2);
    s.setCount(1000);
    expect(s.count, 256);
    s.setCount(3);
    // Rounded down, as doSlice's integer division.
    expect(s.startsOf(_frames), [0, 58800, 117600]);
    expect(s.sliceAt(58799, _frames), 0);
    expect(s.sliceAt(58800, _frames), 1);
  });

  test('a tap on a slice auditions its range of the file', () async {
    final env = _Env();
    await env.openSlicer();
    final s = env.s;
    s.audition(5);
    await pumpEventQueue();
    final a = env.sent.lastWhere((m) => m.hasAudition()).audition;
    expect(a.path, _break);
    expect(a.startFrame, 55125);
    expect(a.endFrame, 66150);
    // 250 ms of slice, a little over so its end isn't cut.
    expect(a.ms, greaterThanOrEqualTo(250));
    expect(s.playing, 5);
    expect(s.current, 5);
  });

  test('manual points: taps add them in order, up to 64, none twice; '
      'transposes stay within ±24; one always stays', () async {
    final env = _Env();
    await env.openSlicer();
    final s = env.s;
    s.setCount(4);
    s.setManual(true);
    // Manual points start from the equal slices shown.
    expect([for (final p in s.points) p.start], [0, 44100, 88200, 132300]);
    expect(s.addPointAt(22050), isNull);
    expect(
      [for (final p in s.points) p.start],
      [0, 22050, 44100, 88200, 132300],
    );
    expect(s.selectedPoint, 1);
    expect(s.addPointAt(22050), 'A point is there already');
    expect(s.addPointAt(_frames), 'That is past the end of the file');
    for (var i = 0; i < 30; i++) {
      s.transposePoint(1, 1);
    }
    expect(s.points[1].transpose, 24);
    for (var i = 0; i < 60; i++) {
      s.transposePoint(1, -1);
    }
    expect(s.points[1].transpose, -24);
    for (var f = 1; s.points.length < kMaxSlicePoints; f += 7) {
      s.addPointAt(100000 + f);
    }
    expect(s.addPointAt(5), 'At most 64 points');
    while (s.points.length > 1) {
      s.removePoint(0);
    }
    s.removePoint(0);
    expect(s.points, hasLength(1));
  });

  test(
    'Slice into N sends SliceSample, closes the view, and one undo '
    'puts the drum back; the redo is set_drums, never a fresh slice',
    () async {
      final env = _Env();
      await env.openSlicer();
      final e = env.e;
      final s = env.s;
      final before = env.backend.editor.kit!.xml();
      s.setCount(8);
      await s.slice();
      await pumpEventQueue();
      final slice = env.sent.lastWhere((m) => m.hasSliceSample()).sliceSample;
      expect(slice.path, _break);
      expect(slice.count, 8);
      expect(slice.points, isEmpty);
      expect(e.drumCount, 8);
      expect(e.drum, 0);
      expect(s.isOpen, isFalse);
      expect(e.edited, isTrue);
      expect(
        env.model.statusMessage,
        startsWith('Sliced into 8 drums, C1 to G1.'),
      );
      final sliced = env.backend.editor.kit!.xml();

      await e.undo();
      await pumpEventQueue();
      expect(e.drumCount, 1);
      expect(env.backend.editor.kit!.xml(), before);
      final undo = env.sent.lastWhere((m) => m.hasEditKit()).editKit;
      expect(undo.hasSetDrums(), isTrue);

      final slices = env.sent.where((m) => m.hasSliceSample()).length;
      await e.redo();
      await pumpEventQueue();
      expect(env.sent.where((m) => m.hasSliceSample()).length, slices);
      expect(env.sent.last.editKit.hasSetDrums(), isTrue);
      expect(e.drumCount, 8);
      expect(env.backend.editor.kit!.xml(), sliced);
    },
  );

  test('manual points slice with their transposes', () async {
    final env = _Env();
    await env.openSlicer();
    final s = env.s;
    s.setCount(4);
    s.setManual(true);
    s.transposePoint(2, 3);
    await s.slice();
    await pumpEventQueue();
    final slice = env.sent.lastWhere((m) => m.hasSliceSample()).sliceSample;
    expect(slice.count, 0);
    expect(
      [for (final p in slice.points) (p.start, p.transpose)],
      [(0, 0), (44100, 0), (88200, 3), (132300, 0)],
    );
    expect(env.e.drumCount, 4);
    env.e.selectDrum(2);
    expect(env.e.value('osc1.transpose')?.number.toInt(), 3);
  });

  test('a refused slice leaves the view open, changes nothing and says '
      'why', () async {
    final env = _Env();
    await env.openSlicer();
    final e = env.e;
    final s = env.s;
    // A point past the file's end: the Engine refuses it.
    await e.sliceSample(_break, points: [(0, 0), (_frames + 10, 0)]);
    await pumpEventQueue();
    expect(e.drumCount, 1);
    expect(e.kitPending, isFalse);
    expect(s.isOpen, isTrue);
    expect(env.model.statusMessage, startsWith("Couldn't slice:"));
    // Nothing to undo.
    expect(e.canUndo, isFalse);
  });

  test('on a Kit with more than one drum nothing is sent', () async {
    final env = _Env();
    await env.openSlicer();
    await env.e.addSynthDrum();
    await pumpEventQueue();
    expect(env.e.drumCount, 2);
    expect(env.s.canSlice, isFalse);
    await env.s.slice();
    await env.e.sliceSample(_break, count: 4);
    await pumpEventQueue();
    expect(env.sent.where((m) => m.hasSliceSample()), isEmpty);
    expect(env.e.drumCount, 2);
  });

  test('the browser and the DX7 picker take the view\'s place, and Kit FX '
      'closes it', () async {
    final env = _Env();
    await env.openSlicer();
    env.e.samples.openBrowser();
    expect(env.s.isOpen, isFalse);
    env.s.open(_break);
    expect(env.e.samples.browser, isNull);
    env.e.selectDrum(kKitFx);
    expect(env.s.isOpen, isFalse);
  });

  test('an undo pressed while the slice waits for its reply takes the '
      'slice back once it comes', () async {
    final env = _Env();
    await env.openSlicer();
    final e = env.e;
    env.backend.holdEdits = true;
    env.s.setCount(4);
    final slicing = env.s.slice();
    await pumpEventQueue();
    expect(e.kitPending, isTrue);
    final undo = e.undo();
    await pumpEventQueue();
    // The undo waits for the slice's reply: nothing more went out.
    expect(env.sent.where((m) => m.hasEditKit()), isEmpty);
    await env.backend.releaseEdits();
    await slicing;
    await undo;
    await pumpEventQueue();
    // (The fake doesn't list what goes out while it releases: the Kit
    // itself says the undo went.)
    expect(env.backend.editor.kit!.drums, hasLength(1));
    expect(e.drumCount, 1);
    expect(e.canRedo, isTrue);
  });

  test(
    'Manual waits for the waveform; without audition nothing is lit',
    () async {
      final env = _Env(audition: false);
      await env.model.init();
      await pumpEventQueue();
      await env.e.openKitFromSample(_break);
      await pumpEventQueue();
      env.s.open(_break);
      // The waveform hasn't come yet.
      env.s.setManual(true);
      expect(env.s.manual, isFalse);
      env.s.frames;
      await pumpEventQueue();
      env.s.setManual(true);
      expect(env.s.points, hasLength(kDefaultSlices));
      env.s.audition(2);
      expect(env.s.playing, isNull);
      expect(env.sent.where((m) => m.hasAudition()), isEmpty);
    },
  );
}
