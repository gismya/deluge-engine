import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/setup/setup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_helper.dart';
import 'piece_helper.dart';

/// The app's minimum window (`MainFlutterWindow.swift`), and the small sizes
/// G7 met on CI runners.
const _sizes = [
  Size(640, 560),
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
  }
}
