import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/modules.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';
import 'package:deluge_engine_gui/editor/module_list.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';

/// The stretch goal's Not saved values (spec-v2 §15): the Song's reverb and
/// the clip's bend ranges, edited through the same `Edit`, never into undo,
/// the recovery copy or the file.

const _withUnsaved = [
  Capabilities.setups,
  Capabilities.audition,
  Capabilities.pieces,
  Capabilities.render,
  Capabilities.editor,
  Capabilities.tryUnsaved,
];

const _room = 'song.reverb.roomSize';
const _bend = 'clip.bendRange';
const _res = 'defaultParams.lpfResonance';

class _Env {
  _Env({List<String> capabilities = _withUnsaved})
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
  }

  final FakeBackend backend;
  late final AppModel model;
  EditorModel get editor => model.editor;

  Future<void> open() async {
    await model.init();
    await pumpEventQueue();
    await editor.open(path: 'SYNTHS/Night Bass 2.XML');
    await pumpEventQueue();
  }

  Future<void> set(String name, int shown) async {
    await editor.setValue(
      name,
      numberValue(storedNumber(settingNamed(name)!, shown)),
    );
    await pumpEventQueue();
  }

  int shown(String name) =>
      shownNumber(settingNamed(name)!, editor.value(name)!.number.toInt());
}

void main() {
  group('the model', () {
    test('a Not saved edit changes the value but leaves no undo step and '
        "doesn't make the sound Edited", () async {
      final env = _Env();
      await env.open();
      expect(env.editor.tryUnsaved, isTrue);
      await env.set(_room, 41);
      expect(env.shown(_room), 41);
      expect(env.editor.canUndo, isFalse);
      expect(env.editor.edited, isFalse);
      await env.set(_bend, 12);
      expect(env.shown(_bend), 12);
      expect(env.editor.canUndo, isFalse);
      expect(env.editor.edited, isFalse);
    });

    test('an edit that sets a saved and a Not saved value is a step that '
        'undoes only the saved one', () async {
      final env = _Env();
      await env.open();
      final res = env.shown(_res);
      final res2 = res == 30 ? 31 : 30;
      final edit = pb.Edit(seq: Int64(99))
        ..settings.addAll([
          pb.SettingValue(
            name: _res,
            value: numberValue(storedNumber(settingNamed(_res)!, res2)),
          ),
          pb.SettingValue(
            name: _room,
            value: numberValue(storedNumber(settingNamed(_room)!, 44)),
          ),
        ]);
      // One Edit holding both, sent past the model as an area roll's is.
      await env.backend.send(pb.ToEngine(edit: edit));
      await pumpEventQueue();
      expect(env.shown(_room), 44);
      expect(env.editor.edited, isTrue);
      await env.editor.undo();
      await pumpEventQueue();
      final undo = env.backend.sentMessages.lastWhere((m) => m.hasEdit()).edit;
      expect(undo.settings.map((x) => x.name), [_res]);
      expect(env.shown(_res), res);
      expect(env.shown(_room), 44);
      expect(env.editor.canUndo, isFalse);
    });

    test('a Not saved edit between two saved ones leaves undo with the '
        'saved ones', () async {
      final env = _Env();
      await env.open();
      final res = env.shown(_res);
      await env.set(_res, res == 30 ? 31 : 30);
      await env.set(_room, 44);
      await env.set(_res, 40);
      await env.editor.undo();
      await pumpEventQueue();
      expect(env.shown(_res), res == 30 ? 31 : 30);
      await env.editor.undo();
      await pumpEventQueue();
      expect(env.shown(_res), res);
      expect(env.editor.canUndo, isFalse);
      expect(env.shown(_room), 44);
    });

    test('a drag of a Not saved value leaves no step', () async {
      final env = _Env();
      await env.open();
      final room = settingNamed(_room)!;
      for (final v in [32, 36, 40]) {
        env.editor.dragValue(_room, numberValue(storedNumber(room, v)));
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      env.editor.endDrag();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await pumpEventQueue();
      expect(env.shown(_room), 40);
      expect(env.editor.canUndo, isFalse);
      expect(env.editor.edited, isFalse);
    });

    test('a SoundChanged the Engine sends by itself (the reverb going back '
        'at an FX song change) shows and is no step', () async {
      final env = _Env();
      await env.open();
      await env.set(_room, 44);
      final room = settingNamed(_room)!;
      env.backend.emitEvent(
        pb.FromEngine(
          soundChanged: pb.SoundChanged(
            seq: Int64.ZERO,
            changes: [
              pb.SettingChange(
                name: _room,
                oldValue: numberValue(storedNumber(room, 44)),
                newValue: numberValue(storedNumber(room, 30)),
              ),
            ],
          ),
        ),
      );
      await pumpEventQueue();
      expect(env.shown(_room), 30);
      expect(env.editor.canUndo, isFalse);
      expect(env.editor.edited, isFalse);
    });

    test('a SoundChanged the Engine sends by itself that moves a saved '
        'Setting (the reload after a Piece) shows, is no step and leaves the '
        'sound Saved', () async {
      final env = _Env();
      await env.open();
      final res = settingNamed(_res)!;
      final before = env.shown(_res);
      final after = before == 30 ? 31 : 30;
      env.backend.emitEvent(
        pb.FromEngine(
          soundChanged: pb.SoundChanged(
            seq: Int64.ZERO,
            changes: [
              pb.SettingChange(
                name: _res,
                oldValue: numberValue(storedNumber(res, before)),
                newValue: numberValue(storedNumber(res, after)),
              ),
            ],
          ),
        ),
      );
      await pumpEventQueue();
      expect(env.shown(_res), after);
      expect(env.editor.canUndo, isFalse);
      expect(env.editor.edited, isFalse);
      // The user's next edit is still a step of its own.
      await env.set(_res, before == 45 || after == 45 ? 46 : 45);
      expect(env.editor.canUndo, isTrue);
      expect(env.editor.edited, isTrue);
    });

    test('the recovery copy never holds the Not saved values', () async {
      final env = _Env();
      await env.open();
      await env.set(_res, 33);
      await env.set(_room, 44);
      await env.set(_bend, 7);
      final xml = env.editor.recoveryFiles.read();
      expect(xml, isNotNull);
      expect(xml, contains(_res));
      expect(xml, isNot(contains('song.reverb')));
      expect(xml, isNot(contains('clip.')));
    });

    test('without try_unsaved the fake has no Not saved values and refuses '
        'them', () async {
      final env = _Env(
        capabilities: [
          for (final c in _withUnsaved)
            if (c != Capabilities.tryUnsaved) c,
        ],
      );
      await env.open();
      expect(env.editor.tryUnsaved, isFalse);
      expect(env.editor.value(_room), isNull);
      await env.set(_room, 44);
      expect(env.editor.value(_room), isNull);
    });
  });

  group('the fake (spec-v2 §11.12)', () {
    test('it hides the reverb filters for the Freeverb and the ducking '
        'times while ducking is Auto', () async {
      final env = _Env();
      await env.open();
      final hidden = env.editor.hidden;
      expect(hidden, isNot(contains('song.reverb.hpf')));
      expect(hidden, contains('song.reverb.compressor.attack'));
      await env.set('song.reverb.compressor.volume', 20);
      expect(
        env.editor.hidden,
        isNot(contains('song.reverb.compressor.attack')),
      );
      await env.editor.setValue('song.reverb.model', numberValue(0));
      await pumpEventQueue();
      expect(env.editor.hidden, contains('song.reverb.hpf'));
    });
  });

  group('the modules (spec-v2 §15)', () {
    test('Not saved holds the Song reverb and the bend ranges, not the play '
        'direction, and no saved module holds them', () {
      expect(notSavedModules.map((m) => m.key), ['Song reverb', 'Bend range']);
      final names = {
        for (final m in notSavedModules)
          for (final s in m.settings) s.name,
      };
      expect(names, {
        for (final s in catalogueSettings)
          if (s.notInPreset && s.name != 'clip.sequenceDirection') s.name,
      });
      expect(names, hasLength(14));
      expect(moduleFor(_room)!.key, 'Song reverb');
      expect(moduleFor(_bend)!.key, 'Bend range');
      expect(moduleNamed('Song reverb'), same(notSavedModules.first));
      expect(moduleFor('clip.sequenceDirection'), isNull);
      // The module is the menu's Reverb: only the sidechain is a section.
      expect(sectionOf(settingNamed(_room)!), isNull);
      expect(
        sectionOf(settingNamed('song.reverb.compressor.attack')!),
        'Sidechain',
      );
    });

    test("the reverb's ducking volume shows Auto below 0, as the Deluge's "
        'menu does', () {
      final volume = settingNamed('song.reverb.compressor.volume')!;
      expect(formatValue(volume, numberValue(-1), null), 'Auto');
      expect(formatValue(volume, numberValue(20), null), '20');
    });
  });

  group('the Not saved group (spec-v2 §15)', () {
    const header = ValueKey('editor-group-not-saved');
    const reverb = ValueKey('editor-module-Song reverb');

    Future<void> scrollToGroup(EditorEnv env) async {
      await env.tester.scrollUntilVisible(
        find.byKey(header),
        200,
        scrollable: find.descendant(
          of: find.byType(ModuleList),
          matching: find.byType(Scrollable),
        ),
      );
      await env.settle();
    }

    testWidgets('is hidden without try_unsaved', (tester) async {
      final env = await pumpEditor(tester, open: 'SYNTHS/Night Bass 2.XML');
      await tester.drag(find.byType(ModuleList), const Offset(0, -3000));
      await env.settle();
      expect(find.byKey(header), findsNothing);
      expect(find.byKey(reverb), findsNothing);
    });

    testWidgets('is collapsed at first, marked, and opens to its modules', (
      tester,
    ) async {
      final env = await pumpEditor(
        tester,
        capabilities: [...editorScreenCapabilities, Capabilities.tryUnsaved],
        open: 'SYNTHS/Night Bass 2.XML',
      );
      await scrollToGroup(env);
      expect(
        find.descendant(
          of: find.byKey(header),
          matching: find.text('For trying only: not saved'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(reverb), findsNothing);
      expect(
        tester.getSize(find.byKey(header)).height,
        greaterThanOrEqualTo(48),
      );

      await env.tap(find.byKey(header));
      await scrollToGroup(env);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('editor-module-Bend range')),
        100,
        scrollable: find.descendant(
          of: find.byType(ModuleList),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.byKey(reverb), findsOneWidget);

      await env.tap(find.byKey(reverb));
      expect(env.model.editor.module, 'Song reverb');
      final note = find.byKey(const ValueKey('not-saved-note'));
      expect(note, findsOneWidget);
      final text = tester.widget<Text>(
        find.descendant(of: note, matching: find.byType(Text)),
      );
      expect(text.data, contains('For trying only: not saved'));
      expect(text.data, contains("Setup's Bindings"));
      expect(
        find.byKey(const ValueKey('setting-song.reverb.roomSize')),
        findsOneWidget,
      );

      // Collapsing it leaves the pane on the module.
      await scrollToGroup(env);
      await env.tap(find.byKey(header));
      expect(find.byKey(reverb), findsNothing);
      expect(env.model.editor.module, 'Song reverb');
    });
  });

  group('the pad grid (spec-v2 §15)', () {
    Future<String> tapRoomPad(WidgetTester tester, List<String> caps) async {
      final env = await pumpEditor(
        tester,
        capabilities: caps,
        open: 'SYNTHS/Night Bass 2.XML',
      );
      env.model.editor.setPadView(true);
      await env.settle();
      await env.tap(find.byKey(const ValueKey('pad-13-7')));
      return tester.widget<Text>(find.byKey(const ValueKey('pad-note'))).data ??
          '';
    }

    testWidgets('a Song reverb pad points to Not saved with try_unsaved', (
      tester,
    ) async {
      final note = await tapRoomPad(tester, [
        ...editorScreenCapabilities,
        Capabilities.tryUnsaved,
      ]);
      expect(note, contains('Not saved'));
      expect(note, isNot(contains('leaves it out')));
    });

    testWidgets('and says the editor leaves it out without', (tester) async {
      final note = await tapRoomPad(tester, editorScreenCapabilities);
      expect(note, contains('leaves it out'));
    });
  });
}
