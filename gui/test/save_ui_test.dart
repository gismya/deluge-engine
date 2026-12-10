import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/editor.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';

const _richSaw = 'SYNTHS/000 Rich Saw Bass.XML';
const _acidArp = 'SYNTHS/165 Acid Arp.XML';

Finder _key(String k) => find.byKey(ValueKey(k));

bool _enabled(WidgetTester tester, String key) =>
    tester.widget<AppButton>(_key(key)).onTap != null;

Future<void> _edit(EditorEnv env, [int resonance = 30]) async {
  final s = settingNamed('defaultParams.lpfResonance')!;
  await env.model.editor.setValue(
    s.name,
    numberValue(storedNumber(s, resonance)),
  );
  await env.settle();
}

/// Opens the Save as dialog and waits for it.
Future<void> _openSaveAs(EditorEnv env) async {
  await env.tester.tap(_key('editor-save-as'));
  await env.tester.pumpAndSettle();
}

String _nameField(WidgetTester tester) => tester
    .widget<TextField>(
      find.descendant(
        of: _key('save-as-name'),
        matching: find.byType(TextField),
      ),
    )
    .controller!
    .text;

List<pb.SaveSound> _saves(EditorEnv env) => [
  for (final m in env.sent(pb.ToEngine_Kind.saveSound)) m.saveSound,
];

void main() {
  // The real fonts: the preset bar and the dialog are laid out for Inter.
  setUpAll(loadTestFonts);

  testWidgets(
    'a factory preset: Save is off; Save as saves a new file, then Save is on',
    (tester) async {
      final env = await pumpEditor(tester, open: _richSaw);
      await _edit(env);
      expect(_enabled(tester, 'editor-save'), isFalse);
      expect(_enabled(tester, 'editor-save-as'), isTrue);

      await _openSaveAs(env);
      expect(_nameField(tester), '000 Rich Saw Bass 2');
      expect(find.text('SYNTHS/'), findsOneWidget);
      await tester.tap(_key('save-as-ok'));
      await tester.pumpAndSettle();

      expect(_saves(env).single.path, 'SYNTHS/000 Rich Saw Bass 2.XML');
      expect(_saves(env).single.overwrite, isFalse);
      expect(find.byType(SaveAsDialog), findsNothing);
      expect(
        tester.widget<Text>(_key('editor-file')).data,
        'SYNTHS/000 Rich Saw Bass 2.XML',
      );
      expect(_key('editor-saved'), findsOneWidget);
      await _edit(env, 31);
      expect(_enabled(tester, 'editor-save'), isTrue);

      await tester.tap(_key('editor-save'));
      await tester.pumpAndSettle();
      expect(_saves(env).last.overwrite, isTrue);
      expect(_saves(env).last.path, 'SYNTHS/000 Rich Saw Bass 2.XML');
    },
  );

  testWidgets(
    "a file the app didn't save is refused, and the next free name offered",
    (tester) async {
      final env = await pumpEditor(tester, open: _richSaw);
      await _edit(env);
      await _openSaveAs(env);
      await tester.enterText(
        find.descendant(
          of: _key('save-as-name'),
          matching: find.byType(TextField),
        ),
        '001 Sync Bass',
      );
      await tester.pump();
      expect(_enabled(tester, 'save-as-ok'), isFalse);
      expect(find.textContaining('didn’t save'), findsOneWidget);

      await tester.tap(_key('save-as-ok'));
      await tester.pumpAndSettle();
      expect(_saves(env), isEmpty);

      await tester.tap(_key('save-as-suggestion'));
      await tester.pump();
      expect(_nameField(tester), '001 Sync Bass 2');
      expect(_enabled(tester, 'save-as-ok'), isTrue);
    },
  );

  testWidgets('replacing an own file asks first', (tester) async {
    final env = await pumpEditor(
      tester,
      open: _richSaw,
      ownFiles: const ['SYNTHS/001 Sync Bass.XML'],
    );
    await _edit(env);
    await _openSaveAs(env);
    await tester.enterText(
      find.descendant(
        of: _key('save-as-name'),
        matching: find.byType(TextField),
      ),
      '001 Sync Bass',
    );
    await tester.pump();
    expect(find.text('Replace…'), findsOneWidget);

    await tester.tap(_key('save-as-ok'));
    await tester.pumpAndSettle();
    expect(find.text('Replace 001 Sync Bass?'), findsOneWidget);
    await tester.tap(_key('save-as-replace-cancel'));
    await tester.pumpAndSettle();
    expect(_saves(env), isEmpty);
    expect(find.byType(SaveAsDialog), findsOneWidget);

    await tester.tap(_key('save-as-ok'));
    await tester.pumpAndSettle();
    await tester.tap(_key('save-as-replace-ok'));
    await tester.pumpAndSettle();
    expect(_saves(env).single.path, 'SYNTHS/001 Sync Bass.XML');
    expect(_saves(env).single.overwrite, isTrue);
  });

  testWidgets(
    'Edit on a Setup pad opens a copy; after Save as, "Use in Setup channel '
    '1?" points the Binding at the file',
    (tester) async {
      final env = await pumpEditor(tester, mode: AppMode.setup);
      expect(_key('setup-pad-edit-10'), findsNothing, reason: 'a Kit');
      await env.tap(_key('setup-pad-edit-1'));
      await tester.pumpAndSettle();

      expect(env.model.mode, AppMode.editor);
      final open = env.sent(pb.ToEngine_Kind.openSound).single.openSound;
      expect(open.path, _acidArp);
      expect(env.model.editor.name, '165 Acid Arp');
      expect(env.model.setupBindings[1], _acidArp);

      await _edit(env);
      await _openSaveAs(env);
      await tester.tap(_key('save-as-ok'));
      await tester.pumpAndSettle();
      expect(find.text('Use in Setup channel 1?'), findsOneWidget);
      await tester.tap(_key('setup-offer-yes'));
      await tester.pumpAndSettle();
      expect(env.model.setupBindings[1], 'SYNTHS/165 Acid Arp 2.XML');
      final setup = env.sent(pb.ToEngine_Kind.setSetup).last.setSetup;
      expect(
        setup.bindings.firstWhere((b) => b.channel == 1).path,
        'SYNTHS/165 Acid Arp 2.XML',
      );
    },
  );

  testWidgets(
    "at 640 × 560 the pads have no room: the Audition panel's Edit opens "
    'the selected channel',
    (tester) async {
      final env = await pumpEditor(
        tester,
        size: const Size(640, 560),
        mode: AppMode.setup,
      );
      expect(_key('setup-pad-edit-1'), findsNothing);
      await env.tap(_key('setup-audition-edit'));
      await tester.pumpAndSettle();
      expect(env.model.mode, AppMode.editor);
      expect(env.model.editor.fromBinding?.channel, 1);
      expect(env.model.editor.sourcePath, _acidArp);
    },
  );

  testWidgets('Edit asks before it drops unsaved edits', (tester) async {
    final env = await pumpEditor(tester, open: _richSaw);
    await _edit(env);
    env.model.setMode(AppMode.setup);
    await env.settle();
    await env.tap(_key('setup-pad-edit-2'));
    await tester.pumpAndSettle();
    expect(
      find.text('Discard unsaved changes to 000 Rich Saw Bass?'),
      findsOneWidget,
    );
    await tester.tap(_key('discard-cancel'));
    await tester.pumpAndSettle();
    expect(env.model.mode, AppMode.setup);
    expect(env.sent(pb.ToEngine_Kind.openSound), hasLength(1));
  });

  testWidgets('the window becoming active sends the same card again', (
    tester,
  ) async {
    var now = DateTime(2026, 12, 10, 12);
    final env = await pumpEditor(tester, now: () => now);
    final before = env.sent(pb.ToEngine_Kind.setCard).length;
    now = now.add(AppModel.cardRefreshInterval);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await env.settle();
    final cards = env.sent(pb.ToEngine_Kind.setCard);
    expect(cards, hasLength(before + 1));
    expect(cards.last.setCard.folder, editorTestCard);
    expect(env.model.cardState, CardState.ready);
  });

  testWidgets('the Save as dialog follows a new Catalog', (tester) async {
    final env = await pumpEditor(tester, open: _richSaw);
    await _edit(env);
    await _openSaveAs(env);
    await tester.enterText(
      find.descendant(
        of: _key('save-as-name'),
        matching: find.byType(TextField),
      ),
      'Agent Bass',
    );
    await tester.pump();
    expect(_enabled(tester, 'save-as-ok'), isTrue);

    // An agent's file reaches the Catalog while the dialog is open.
    env.backend.addCardFile('SYNTHS/Agent Bass.XML');
    env.backend.emitEvent(pb.FromEngine(catalog: env.backend.catalog));
    await env.settle();
    expect(_enabled(tester, 'save-as-ok'), isFalse);
    expect(_key('save-as-suggestion'), findsOneWidget);
  });

  testWidgets('the Save as dialog fits the 640 × 560 window', (tester) async {
    final env = await pumpEditor(
      tester,
      size: const Size(640, 560),
      open: _richSaw,
    );
    await _edit(env);
    await tester.ensureVisible(_key('editor-save-as'));
    await _openSaveAs(env);
    await tester.enterText(
      find.descendant(
        of: _key('save-as-name'),
        matching: find.byType(TextField),
      ),
      '001 Sync Bass',
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(_key('save-as-suggestion').hitTestable(), findsOneWidget);
    expect(_key('save-as-ok').hitTestable(), findsOneWidget);
  });
}
