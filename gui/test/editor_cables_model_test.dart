import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/catalogue/cables.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fake_async/fake_async.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

/// EditorModel's patch cables (spec-v2 §11.5): every cable edit goes out as
/// `Edit.cables[]`, drags through the drag API.

const _nightBass = 'SYNTHS/Night Bass 2.XML';

class _Env {
  _Env()
    : backend = FakeBackend(
        capabilities: const [
          Capabilities.setups,
          Capabilities.audition,
          Capabilities.pieces,
          Capabilities.render,
          Capabilities.editor,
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
  EditorModel get editor => model.editor;

  List<pb.Edit> get edits => [
    for (final m in backend.sentMessages)
      if (m.hasEdit()) m.edit,
  ];
}

Future<_Env> _opened() async {
  final env = _Env();
  await env.model.init();
  await pumpEventQueue();
  await env.editor.open(path: _nightBass);
  await pumpEventQueue();
  return env;
}

void main() {
  group('undo', undoTests);

  test('making a cable sends one non-drag edit with no polarity, so the '
      'Engine gives the source\'s default', () async {
    final env = await _opened();
    final key = cableKey('lfo1', 'defaultParams.oscBPulseWidth');
    await env.editor.makeCable('lfo1', 'defaultParams.oscBPulseWidth');
    final edit = env.edits.single;
    expect(edit.drag, isFalse);
    final c = edit.cables.single;
    expect(c.cable.source, 'lfo1');
    expect(c.cable.destination, 'defaultParams.oscBPulseWidth');
    expect(c.hasDepthOf(), isFalse);
    expect(c.amount.toInt(), kNewCableAmount);
    expect(c.polarity, '');
    await pumpEventQueue();
    expect(env.editor.cableNamed(key)!.polarity, 'bipolar');
    expect(env.editor.cableAmount(key), kNewCableAmount);
    // The row then edits it.
    expect(env.editor.editingCable, key);
  });

  test('a depth cable names the cable it controls', () async {
    final env = await _opened();
    await env.editor.makeCable(
      'lfo1',
      'defaultParams.volume',
      depthOf: 'velocity',
    );
    final c = env.edits.single.cables.single;
    expect(c.depthOf, 'velocity');
    await pumpEventQueue();
    expect(
      env.editor.cableNamed(
        cableKey('lfo1', 'defaultParams.volume', 'velocity'),
      ),
      isNotNull,
    );
  });

  test('a typed amount and a polarity go out as cable edits', () async {
    final env = await _opened();
    final key = cableKey('velocity', 'defaultParams.lpfFrequency');
    await env.editor.setValue(key, numberValue(-300000000));
    var c = env.edits.last.cables.single;
    expect(env.edits.last.drag, isFalse);
    expect(c.amount.toInt(), -300000000);
    await pumpEventQueue();
    expect(env.editor.cableAmount(key), -300000000);

    await env.editor.setCablePolarity(key, 'bipolar');
    c = env.edits.last.cables.single;
    expect(c.amount.toInt(), -300000000);
    expect(c.polarity, 'bipolar');
    await pumpEventQueue();
    expect(env.editor.cableNamed(key)!.polarity, 'bipolar');
  });

  test('delete sends amount 0 and the cable goes', () async {
    final env = await _opened();
    final key = cableKey('velocity', 'defaultParams.volume');
    env.editor.editCable(key);
    await env.editor.deleteCable(key);
    expect(env.edits.last.cables.single.amount.toInt(), 0);
    expect(env.edits.last.drag, isFalse);
    await pumpEventQueue();
    expect(env.editor.cableNamed(key), isNull);
    expect(env.editor.editingCable, isNull);
  });

  test('a drag sends only the amount, and never 0, which would delete the '
      'cable', () {
    fakeAsync((async) {
      final env = _Env();
      env.model.init();
      async.flushMicrotasks();
      env.editor.open(path: _nightBass);
      async.flushMicrotasks();
      final key = cableKey('velocity', 'defaultParams.lpfFrequency');
      for (final a in [3000, 1000, 0, -1000, 0]) {
        env.editor.dragValue(key, numberValue(a));
        async.elapse(const Duration(milliseconds: 20));
      }
      env.editor.endDrag();
      async.elapse(const Duration(milliseconds: 50));
      final sent = [
        for (final e in env.edits)
          if (e.drag) e.cables.single,
      ];
      expect(sent, hasLength(5));
      expect(sent.every((c) => c.polarity.isEmpty), isTrue);
      expect(
        [for (final c in sent) c.amount.toInt()],
        [3000, 1000, 1, -1000, -1],
      );
      expect(env.editor.cableNamed(key), isNotNull);
      env.model.dispose();
    });
  });

  test('a cable-row Setting\'s drag never sends 0 either', () {
    fakeAsync((async) {
      final env = _Env();
      env.model.init();
      async.flushMicrotasks();
      env.editor.open(path: _nightBass);
      async.flushMicrotasks();
      env.editor.dragValue('lfo1->cable.pitch', numberValue(0));
      env.editor.endDrag();
      async.elapse(const Duration(milliseconds: 50));
      expect(env.edits.single.cables.single.amount, Int64(1));
      env.model.dispose();
    });
  });

  test('a disallowed cable kept from a file is refused for edits', () async {
    final env = _Env();
    env.backend.editor.fileCables.add(
      pb.PatchCable(
        cable: pb.Cable(
          source: 'envelope2',
          destination: 'defaultParams.volume',
        ),
        amount: Int64(214748000),
        polarity: 'bipolar',
      ),
    );
    await env.model.init();
    await pumpEventQueue();
    await env.editor.open(path: _nightBass);
    await pumpEventQueue();
    final key = cableKey('envelope2', 'defaultParams.volume');
    expect(env.editor.cableNamed(key), isNotNull);
    expect(env.editor.cableRefusal(key), isNotNull);
    expect(
      env.editor.cableRefusal(cableKey('velocity', 'defaultParams.volume')),
      isNull,
    );
  });

  test('the sources a row offers follow the sound', () async {
    final env = await _opened();
    expect(
      env.editor.sourcesInto('defaultParams.lpfResonance'),
      contains('envelope1'),
    );
    await env.editor.setValue('lpfMode', pb.Value(text: 'Off'));
    await pumpEventQueue();
    expect(env.editor.sourcesInto('defaultParams.lpfResonance'), isEmpty);
  });
}

/// Undo (G23, spec-v2 §11.7): making and deleting a cable are one step
/// each, and a drag of its amount is one step.
void undoTests() {
  test('making a cable is one undo step; undo deletes it, redo makes it '
      'again', () async {
    final env = await _opened();
    final key = cableKey('lfo1', 'defaultParams.oscBPulseWidth');
    await env.editor.makeCable('lfo1', 'defaultParams.oscBPulseWidth');
    await pumpEventQueue();
    expect(env.editor.canUndo, isTrue);
    await env.editor.undo();
    await pumpEventQueue();
    final back = env.edits.last;
    expect(back.drag, isFalse);
    expect(back.cables.single.amount.toInt(), 0);
    expect(env.editor.cableNamed(key), isNull);
    expect(env.editor.canUndo, isFalse);
    await env.editor.redo();
    await pumpEventQueue();
    final again = env.edits.last;
    expect(again.drag, isFalse);
    expect(again.cables.single.amount.toInt(), kNewCableAmount);
    // Redo sends the polarity the Engine gave the cable.
    expect(again.cables.single.polarity, 'bipolar');
    expect(env.editor.cableNamed(key)!.polarity, 'bipolar');
    expect(env.editor.canRedo, isFalse);
  });

  test('deleting a cable is one undo step; undo makes it again with its '
      'amount and polarity', () async {
    final env = await _opened();
    final key = cableKey('velocity', 'defaultParams.lpfFrequency');
    final before = env.editor.cableNamed(key)!.deepCopy();
    await env.editor.deleteCable(key);
    await pumpEventQueue();
    expect(env.editor.cableNamed(key), isNull);
    await env.editor.undo();
    await pumpEventQueue();
    final again = env.editor.cableNamed(key)!;
    expect(again.amount, before.amount);
    expect(again.polarity, before.polarity);
    expect(env.editor.canUndo, isFalse);
  });

  test('a drag of a cable\'s amount is one undo step', () {
    fakeAsync((async) {
      final env = _Env();
      env.model.init();
      async.flushMicrotasks();
      env.editor.open(path: _nightBass);
      async.flushMicrotasks();
      final key = cableKey('velocity', 'defaultParams.lpfFrequency');
      final start = env.editor.cableAmount(key);
      for (final a in [30000000, 20000000, 10000000, 0, -10000000]) {
        env.editor.dragValue(key, numberValue(a));
        async.elapse(const Duration(milliseconds: 20));
      }
      env.editor.endDrag();
      async.elapse(const Duration(milliseconds: 50));
      expect(env.editor.cableAmount(key), -10000000);
      final sentBefore = env.edits.length;
      env.editor.undo();
      async.elapse(const Duration(milliseconds: 50));
      // The whole drag goes back in one non-drag edit, to where it began.
      final undo = env.edits.sublist(sentBefore);
      expect(undo, hasLength(1));
      expect(undo.single.drag, isFalse);
      expect(undo.single.cables.single.amount.toInt(), start);
      expect(env.editor.cableAmount(key), start);
      expect(env.editor.canUndo, isFalse);
      env.model.dispose();
    });
  });
}
