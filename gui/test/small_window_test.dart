import 'dart:io';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/editor/module_list.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/setup/setup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_helper.dart';
import 'golden_helper.dart';
import 'piece_helper.dart';

/// The app's minimum content size, the Flutter view without the title bar
/// (`contentMinSize` in `MainFlutterWindow.swift`).
const _minSize = Size(640, 560);

/// The minimum, and the small sizes G7 met on CI runners.
const _sizes = [
  _minSize,
  Size(640, 720),
  Size(900, 600),
  Size(1024, 640),
  Size(1100, 560),
];

String _name(Size s) => '${s.width.toInt()} × ${s.height.toInt()}';

/// Collects the overflows (and any other error) of each state it is shown,
/// so a failure names every state that overflowed.
class _Overflows {
  _Overflows(this.tester);
  final WidgetTester tester;
  final _found = <String>[];

  void check(String state) {
    final e = tester.takeException();
    if (e != null) _found.add('$state: ${e is FlutterError ? e.message : e}');
  }

  void expectNone() => expect(_found, isEmpty);
}

void main() {
  // The real fonts: Inter's lines are taller than the test font's, and the
  // overflows G8 fixes were found with them.
  setUpAll(loadTestFonts);

  for (final size in _sizes) {
    testWidgets('Setup lays out without overflow at ${_name(size)}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final backend = FakeBackend(
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      )..setupErrors[2] = 'The preset failed to load';
      final model = AppModel(
        backend: backend,
        store: MemoryStateStore(
          initial: AppDocumentState(
            cardFolder: '~/Music/Deluge card',
            setupBindings: const {
              1: 'SYNTHS/165 Acid Arp.XML',
              2: 'SYNTHS/148 Warm 5th Pad.XML',
              10: 'KITS/003 TR-909.XML',
            },
          ),
        ),
      )..setMode(AppMode.setup);
      await tester.pumpWidget(DelugeEngineApp(model: model, ownsModel: true));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      expect(find.byType(SetupScreen), findsOneWidget);
      final overflows = _Overflows(tester)..check('a Synth channel');
      // A Kit channel's picker opens on the Kits tab.
      model.selectChannel(10);
      await tester.pump();
      overflows.check('a Kit channel');
      model.selectChannel(3);
      await tester.pump();
      overflows
        ..check('an empty channel')
        ..expectNone();
      // However short the picker, its list can be scrolled to.
      const first = ValueKey('preset-row-SYNTHS/001 Sync Bass.XML');
      await tester.ensureVisible(find.byKey(first));
      await tester.pump();
      expect(tester.getRect(find.byKey(first)).bottom, lessThanOrEqualTo(size.height));
    });

    for (final live in [false, true]) {
      final withLive = live ? ', with Play live' : '';
      testWidgets(
        'the Piece screen lays out without overflow at ${_name(size)}$withLive',
        (tester) async {
          final env = await pumpPiece(
            tester,
            size: size,
            capabilities: [
              'setups',
              'audition',
              'pieces',
              'render',
              if (live) 'play_live',
            ],
          );
          await renderA(env);
          final model = env.model;
          final overflows = _Overflows(tester)..check('after a Render');
          for (final tab in PieceTab.values) {
            model.setPieceTab(tab);
            // A Synth Part's picker has its Palette and the list; a Kit
            // lane's, its Palette and a note.
            for (final slot in ['part:1', 'lane:0']) {
              model.selectSlot(slot);
              model.setPickerOpen(true);
              await env.settle();
              overflows.check('${tab.name}, $slot, picker open');
            }
            model.setPickerOpen(false);
            await env.settle();
            overflows.check('${tab.name}, picker closed');
          }
          overflows.expectNone();
          expect(byKey('piece-render'), findsOneWidget);
          if (live) expect(byKey('piece-live'), findsOneWidget);
          await tester.pump(const Duration(seconds: 1));
        },
      );
    }

    testWidgets('the Piece screen\'s lists can be scrolled to at ${_name(size)}', (
      tester,
    ) async {
      final env = await pumpPiece(
        tester,
        size: size,
        capabilities: const [
          'setups',
          'audition',
          'pieces',
          'render',
          'play_live',
        ],
      );
      await renderA(env);
      final model = env.model;
      final row = model.slots.first.key;
      final lastRow = model.slots.last.key;
      Future<void> reach(String key) async {
        final f = byKey(key);
        await tester.ensureVisible(f);
        await tester.pump();
        final r = tester.getRect(f);
        expect(r.top, greaterThanOrEqualTo(0), reason: key);
        expect(r.bottom, lessThanOrEqualTo(size.height), reason: key);
      }

      for (final tab in PieceTab.values) {
        model.setPieceTab(tab);
        model.selectSlot('part:1');
        model.setPickerOpen(true);
        await env.settle();
        await reach('picker-search');
        await reach('preset-row-SYNTHS/001 Sync Bass.XML');
        final prefix = tab == PieceTab.compare ? 'slot-row-' : 'timeline-row-';
        await reach('$prefix$row');
        // The rows' own list (the nearest Scrollable; held by its widget, as
        // the first row leaves the tree on the way) scrolls to the last row.
        final list = find.byWidget(
          tester.widget(
            find
                .ancestor(of: byKey('$prefix$row'), matching: find.byType(Scrollable))
                .first,
          ),
        );
        await tester.scrollUntilVisible(
          byKey('$prefix$lastRow'),
          40,
          scrollable: list,
        );
        await reach('$prefix$lastRow');
      }
      await tester.pump(const Duration(seconds: 1));
    });
  }

  for (final size in _sizes) {
    testWidgets('the Editor lays out without overflow at ${_name(size)}', (
      tester,
    ) async {
      final env = await pumpEditor(tester, size: size);
      final model = env.model;
      final e = model.editor;
      final overflows = _Overflows(tester)..check('nothing open');
      e.setPickerOpen(true);
      await env.settle();
      overflows.check('nothing open, picker open');
      e.setPickerOpen(false);
      await env.open('SYNTHS/Night Bass 2.XML');
      overflows.check('Night Bass 2');
      // A try's strip under the preset bar (spec-v2 §11.10).
      env.backend.holdRenders = true;
      await model.tryInPiece('part:0');
      await env.settle();
      overflows.check('a try rendering A');
      env.backend.holdRenders = false;
      env.backend.releaseRender(env.backend.heldRenderIds.single);
      await env.settle();
      await tester.pump(const Duration(milliseconds: 700));
      await env.settle();
      overflows.check('a try done');
      for (final module in ['Filters', 'Oscillator 1', 'Arpeggiator', 'Sidechain']) {
        e.selectModule(module);
        await env.settle();
        overflows.check(module);
      }
      e.setShowHidden(true);
      await env.settle();
      overflows.check('Show hidden');
      // The pad grid view (spec-v2 §11.6), with its narrow pane.
      e.setPadView(true);
      await env.settle();
      overflows.check('Pads');
      e.selectSetting('defaultParams.lpfFrequency', module: 'Filters');
      await env.settle();
      overflows.check('Pads, LPF Frequency');
      await e.makeCable('lfo1', 'defaultParams.lpfFrequency');
      await env.settle();
      overflows.check('Pads, a cable open');
      for (final module in ['Patch cables', 'Envelope 1', 'Oscillator 1']) {
        e.selectModule(module);
        await env.settle();
        overflows.check('Pads, $module');
      }
      e.setPickerOpen(true);
      await env.settle();
      overflows
        ..check('a sound open, picker open')
        ..expectNone();
      e.setPickerOpen(false);
      await env.settle();
      // However short the window, the keyboard can be scrolled to.
      const key = ValueKey('editor-keyboard');
      await tester.ensureVisible(find.byKey(key));
      await tester.pump();
      expect(
        tester.getRect(find.byKey(key)).bottom,
        lessThanOrEqualTo(size.height),
      );
    });
  }

  for (final size in _sizes) {
    testWidgets('the Not saved group lays out without overflow at '
        '${_name(size)}', (tester) async {
      final env = await pumpEditor(
        tester,
        size: size,
        capabilities: [...editorScreenCapabilities, Capabilities.tryUnsaved],
        open: 'SYNTHS/Night Bass 2.XML',
      );
      final e = env.model.editor;
      final overflows = _Overflows(tester);
      final list = find.descendant(
        of: find.byType(ModuleList),
        matching: find.byType(Scrollable),
      );
      Future<void> toEnd() async {
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('editor-group-not-saved')),
          100,
          scrollable: list,
        );
        await env.settle();
      }

      await toEnd();
      overflows.check('Not saved, collapsed');
      e.setNotSavedOpen(true);
      await env.settle();
      await toEnd();
      overflows.check('Not saved, open');
      for (final module in ['Song reverb', 'Bend range']) {
        e.selectModule(module);
        await env.settle();
        overflows.check(module);
      }
      e
        ..selectModule('Song reverb')
        ..setShowHidden(true);
      await env.settle();
      overflows
        ..check('Song reverb, Show hidden')
        ..expectNone();
    });
  }

  test('the macOS window\'s content minimum is the minimum tested', () {
    final swift = File('macos/Runner/MainFlutterWindow.swift').readAsStringSync();
    const min = _minSize;
    expect(
      swift,
      contains(
        'contentMinSize = NSSize(width: ${min.width.toInt()}, '
        'height: ${min.height.toInt()})',
      ),
    );
  });
}
