import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/model/undo_stack.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

const _capabilities = [
  Capabilities.setups,
  Capabilities.audition,
  Capabilities.pieces,
  Capabilities.render,
  Capabilities.editor,
];

const _nightBass = 'SYNTHS/Night Bass 2.XML';

/// A FakeBackend that answers every Edit with `ErrorReply{edit}` while
/// [refuseEdits] is set, as the Engine does while a Piece plays live
/// (spec-v2 §5.8).
class _RefusingBackend extends FakeBackend {
  _RefusingBackend()
    : super(
        capabilities: _capabilities,
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      );

  bool refuseEdits = false;

  @override
  Future<void> send(pb.ToEngine message) async {
    if (refuseEdits && message.hasEdit()) {
      sentMessages.add(message);
      emitEvent(
        pb.FromEngine(
          error: pb.ErrorReply(command: 'edit', message: 'a Piece plays live'),
        ),
      );
      return;
    }
    return super.send(message);
  }
}

class _Env {
  _Env({FakeBackend? using})
    : backend =
          using ??
          FakeBackend(
            capabilities: _capabilities,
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

  /// Starts the app and opens Night Bass.
  Future<void> openNightBass() async {
    await model.init();
    await pumpEventQueue();
    await editor.open(path: _nightBass);
    await pumpEventQueue();
  }
}

CatalogueSetting _s(String name) => settingNamed(name)!;

int _shown(_Env env, String name) =>
    shownNumber(_s(name), env.editor.value(name)!.number.toInt());

Future<void> _set(_Env env, String name, int shown) async {
  await env.editor.setValue(name, numberValue(storedNumber(_s(name), shown)));
  await pumpEventQueue();
}

const _res = 'defaultParams.lpfResonance';
const _freq = 'defaultParams.lpfFrequency';

void main() {
  group('undo and redo (spec-v2 §11.7)', () {
    test('each SoundChanged with changes is one step; undo sends the old '
        'values as one non-drag Edit', () async {
      final env = _Env();
      await env.openNightBass();
      final before = _shown(env, _res);
      expect(env.editor.canUndo, isFalse);

      await _set(env, _res, 30);
      expect(env.editor.canUndo, isTrue);
      expect(env.editor.canRedo, isFalse);

      await env.editor.undo();
      final undo = env.edits.last;
      expect(undo.drag, isFalse);
      expect(undo.settings.single.name, _res);
      expect(
        shownNumber(_s(_res), undo.settings.single.value.number.toInt()),
        before,
      );
      await pumpEventQueue();
      expect(_shown(env, _res), before);
      expect(env.editor.canUndo, isFalse);
      expect(env.editor.canRedo, isTrue);

      await env.editor.redo();
      final redo = env.edits.last;
      expect(redo.drag, isFalse);
      expect(
        shownNumber(_s(_res), redo.settings.single.value.number.toInt()),
        30,
      );
      await pumpEventQueue();
      expect(_shown(env, _res), 30);
      expect(env.editor.canUndo, isTrue);
      expect(env.editor.canRedo, isFalse);
    });

    test("the Engine's reply to an undo isn't a new step", () async {
      final env = _Env();
      await env.openNightBass();
      await _set(env, _res, 30);
      await _set(env, _res, 35);
      await env.editor.undo();
      await pumpEventQueue();
      expect(_shown(env, _res), 30);
      await env.editor.undo();
      await pumpEventQueue();
      expect(env.editor.canUndo, isFalse);
      expect(env.editor.canRedo, isTrue);
    });

    test('an edit with no changes is no step', () async {
      final env = _Env();
      await env.openNightBass();
      await _set(env, _res, _shown(env, _res));
      expect(env.editor.canUndo, isFalse);
    });

    test('an undo of a sample replacement sets again the Settings the '
        'Engine carried unchanged (spec-v2 §13.2)', () {
      pb.SettingChange change(String name, pb.Value from, pb.Value to) =>
          pb.SettingChange(name: name, oldValue: from, newValue: to);
      final step = UndoStep()
        ..add(
          pb.SoundChanged(
            changes: [
              change(
                'osc1.fileName',
                pb.Value(text: 'SAMPLES/A.wav'),
                pb.Value(text: 'SAMPLES/B.wav'),
              ),
              change('osc1.loopMode', numberValue(1), numberValue(1)),
            ],
          ),
        );
      final back = step.edit(back: true, seq: 7);
      expect(back.settings.map((s) => s.name).toSet(), {
        'osc1.fileName',
        'osc1.loopMode',
      });
      expect(
        back.settings.firstWhere((s) => s.name == 'osc1.fileName').value.text,
        'SAMPLES/A.wav',
      );
      expect(
        back.settings
            .firstWhere((s) => s.name == 'osc1.loopMode')
            .value
            .number
            .toInt(),
        1,
      );

      // Carried values alone change nothing: no step, no Edit.
      final carriedOnly = UndoStep()
        ..add(
          pb.SoundChanged(
            changes: [change('osc1.loopMode', numberValue(1), numberValue(1))],
          ),
        );
      expect(carriedOnly.isEmpty, isTrue);
      expect(carriedOnly.edit(back: true, seq: 8).settings, isEmpty);
    });

    test('a new edit after an undo drops the redo', () async {
      final env = _Env();
      await env.openNightBass();
      await _set(env, _res, 30);
      await env.editor.undo();
      await pumpEventQueue();
      await _set(env, _res, 12);
      expect(env.editor.canRedo, isFalse);
    });

    test('a drag is one step that keeps the first old value, though its '
        'last edit goes out after the drag ends', () {
      fakeAsync((async) {
        final env = _Env();
        env.model.init();
        async.flushMicrotasks();
        env.editor.open(path: _nightBass);
        async.flushMicrotasks();
        final s = _s(_freq);
        final before = _shown(env, _freq);

        for (var i = 0; i < 40; i++) {
          env.editor.dragValue(s.name, numberValue(storedNumber(s, i)));
          async.elapse(const Duration(milliseconds: 1));
        }
        env.editor.endDrag();
        // The drag timer still holds the last value: no reply for it yet.
        async.elapse(const Duration(milliseconds: 50));
        final drags = env.edits.where((e) => e.drag).length;
        expect(drags, greaterThan(1));
        expect(_shown(env, _freq), 39);

        env.editor.undo();
        async.flushMicrotasks();
        final undo = env.edits.last;
        expect(undo.drag, isFalse);
        expect(
          shownNumber(s, undo.settings.single.value.number.toInt()),
          before,
        );
        expect(_shown(env, _freq), before);
        expect(env.editor.canUndo, isFalse);

        env.editor.redo();
        async.flushMicrotasks();
        expect(
          shownNumber(s, env.edits.last.settings.single.value.number.toInt()),
          39,
        );
        env.model.dispose();
      });
    });

    test('two drags are two steps', () {
      fakeAsync((async) {
        final env = _Env();
        env.model.init();
        async.flushMicrotasks();
        env.editor.open(path: _nightBass);
        async.flushMicrotasks();
        final s = _s(_freq);
        for (final target in [25, 35]) {
          env.editor.dragValue(
            s.name,
            numberValue(storedNumber(s, target - 1)),
          );
          async.elapse(const Duration(milliseconds: 1));
          env.editor.dragValue(s.name, numberValue(storedNumber(s, target)));
          env.editor.endDrag();
          // The next drag starts before the timer sends this one's last value.
          async.elapse(const Duration(milliseconds: 2));
        }
        async.elapse(const Duration(milliseconds: 50));
        expect(_shown(env, _freq), 35);
        env.editor.undo();
        async.flushMicrotasks();
        expect(_shown(env, _freq), 25);
        expect(env.editor.canUndo, isTrue);
        env.model.dispose();
      });
    });

    test('a cable edit undoes to the old amount, a made cable to 0', () async {
      final env = _Env();
      await env.openNightBass();
      final vibrato = catalogueSettings.firstWhere(
        (s) => s.storedIn == 'cable' && s.cableSource == 'lfo1',
      );
      expect(env.editor.value(vibrato.name)!.number.toInt(), 0);
      await env.editor.setValue(vibrato.name, numberValue(214748 * 10));
      await pumpEventQueue();
      expect(env.editor.value(vibrato.name)!.number.toInt(), 214748 * 10);

      await env.editor.undo();
      final undo = env.edits.last;
      expect(undo.settings, isEmpty);
      expect(undo.cables.single.cable.source, 'lfo1');
      expect(undo.cables.single.amount.toInt(), 0);
      await pumpEventQueue();
      expect(env.editor.value(vibrato.name)!.number.toInt(), 0);

      await env.editor.redo();
      expect(env.edits.last.cables.single.amount.toInt(), 214748 * 10);
      expect(env.edits.last.cables.single.polarity, isNotEmpty);
    });

    test('undoing a synth mode change restores the mode first, then the '
        'values it reset, in one Edit (spec-v2 §5.4)', () async {
      final env = _Env();
      await env.openNightBass();
      await env.editor.setValue('osc2.oscillatorSync', numberValue(1));
      await pumpEventQueue();
      expect(env.editor.value('osc2.oscillatorSync')!.number.toInt(), 1);
      await env.editor.setValue('mode', pb.Value(text: 'fm'));
      await pumpEventQueue();
      expect(env.editor.value('osc2.oscillatorSync')!.number.toInt(), 0);

      await env.editor.undo();
      final undo = env.edits.last;
      expect(undo.settings.first.name, 'mode');
      expect(undo.settings.first.value.text, 'subtractive');
      expect(undo.settings.map((s) => s.name), contains('osc2.oscillatorSync'));
      await pumpEventQueue();
      expect(env.editor.value('mode')!.text, 'subtractive');
      expect(env.editor.value('osc2.oscillatorSync')!.number.toInt(), 1);
    });

    test('an undo before the last edit is answered waits for its reply, '
        'then takes back that edit', () async {
      final env = _Env();
      await env.openNightBass();
      final before = _shown(env, _res);
      await _set(env, _res, 30);
      final s = _s(_res);
      // No await: the undo comes before the Engine answers the edit to 35.
      unawaited(env.editor.setValue(_res, numberValue(storedNumber(s, 35))));
      final undone = env.editor.undo();
      await undone;
      await pumpEventQueue();
      final undo = env.edits.last;
      expect(shownNumber(s, undo.settings.single.value.number.toInt()), 30);
      expect(_shown(env, _res), 30);
      expect(env.editor.canRedo, isTrue);

      await env.editor.undo();
      await pumpEventQueue();
      expect(_shown(env, _res), before);
      expect(env.editor.canUndo, isFalse);
      await env.editor.redo();
      await pumpEventQueue();
      await env.editor.redo();
      await pumpEventQueue();
      expect(_shown(env, _res), 35);
    });

    test('an undo right after a drag ends takes back the whole drag, though '
        'its last value still waits on the timer', () {
      fakeAsync((async) {
        final env = _Env();
        env.model.init();
        async.flushMicrotasks();
        env.editor.open(path: _nightBass);
        async.flushMicrotasks();
        final s = _s(_freq);
        final before = _shown(env, _freq);
        for (var i = 30; i <= 39; i++) {
          env.editor.dragValue(s.name, numberValue(storedNumber(s, i)));
          async.elapse(const Duration(milliseconds: 1));
        }
        env.editor.endDrag();
        env.editor.undo();
        async.elapse(const Duration(milliseconds: 50));
        expect(_shown(env, _freq), before);
        expect(env.editor.canUndo, isFalse);
        expect(env.editor.canRedo, isTrue);

        env.editor.redo();
        async.elapse(const Duration(milliseconds: 50));
        expect(_shown(env, _freq), 39);
        env.model.dispose();
      });
    });

    test('an undo during a drag is ignored; the drag stays one step', () {
      fakeAsync((async) {
        final env = _Env();
        env.model.init();
        async.flushMicrotasks();
        env.editor.open(path: _nightBass);
        async.flushMicrotasks();
        final s = _s(_freq);
        final before = _shown(env, _freq);
        env.editor.dragValue(s.name, numberValue(storedNumber(s, 25)));
        async.elapse(const Duration(milliseconds: 20));
        env.editor.dragValue(s.name, numberValue(storedNumber(s, 16)));
        async.elapse(const Duration(milliseconds: 20));
        final sent = env.edits.length;
        env.editor.undo();
        async.elapse(const Duration(milliseconds: 20));
        expect(env.edits.where((e) => !e.drag), isEmpty);
        expect(env.edits.length, sent);
        env.editor.dragValue(s.name, numberValue(storedNumber(s, 35)));
        env.editor.endDrag();
        async.elapse(const Duration(milliseconds: 50));
        expect(_shown(env, _freq), 35);

        env.editor.undo();
        async.elapse(const Duration(milliseconds: 50));
        expect(_shown(env, _freq), before);
        expect(env.editor.canUndo, isFalse);
        env.model.dispose();
      });
    });

    test('a refused undo leaves its step on the undo stack', () async {
      final backend = _RefusingBackend();
      final env = _Env(using: backend);
      await env.openNightBass();
      final before = _shown(env, _res);
      await _set(env, _res, 30);

      backend.refuseEdits = true;
      await env.editor.undo();
      await pumpEventQueue();
      expect(_shown(env, _res), 30);
      expect(env.editor.canUndo, isTrue);
      expect(env.editor.canRedo, isFalse);

      backend.refuseEdits = false;
      await env.editor.undo();
      await pumpEventQueue();
      expect(_shown(env, _res), before);
      expect(env.editor.canRedo, isTrue);

      backend.refuseEdits = true;
      await env.editor.redo();
      await pumpEventQueue();
      expect(env.editor.canRedo, isTrue);
      expect(env.editor.canUndo, isFalse);
    });

    test('an undo waiting for a reply never goes to a sound opened after '
        'it', () async {
      final env = _Env();
      await env.openNightBass();
      await _set(env, _res, 30);
      final s = _s(_res);
      unawaited(env.editor.setValue(_res, numberValue(storedNumber(s, 35))));
      unawaited(env.editor.undo());
      unawaited(env.editor.open(path: 'SYNTHS/001 Sync Bass.XML'));
      await pumpEventQueue();

      final sent = env.backend.sentMessages;
      final open = sent.lastIndexWhere((m) => m.hasOpenSound());
      expect(sent.skip(open + 1).where((m) => m.hasEdit()), isEmpty);
      expect(env.editor.name, '001 Sync Bass');
      expect(env.editor.canUndo, isFalse);
    });

    test('the stack keeps 200 steps', () async {
      final env = _Env();
      await env.openNightBass();
      for (var i = 0; i < 205; i++) {
        await _set(env, _res, i % 2 == 0 ? 30 : 31);
      }
      var undone = 0;
      while (env.editor.canUndo) {
        await env.editor.undo();
        await pumpEventQueue();
        undone++;
      }
      expect(undone, 200);
    });

    test('opening a sound clears the stack', () async {
      final env = _Env();
      await env.openNightBass();
      await _set(env, _res, 30);
      await env.editor.undo();
      await pumpEventQueue();
      await _set(env, _res, 33);
      await env.editor.open(path: 'SYNTHS/001 Sync Bass.XML');
      await pumpEventQueue();
      expect(env.editor.canUndo, isFalse);
      expect(env.editor.canRedo, isFalse);
    });
  });
}
