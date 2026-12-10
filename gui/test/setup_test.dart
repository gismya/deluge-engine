import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/picker/picker.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/setup/setup.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _acid = 'SYNTHS/165 Acid Arp.XML';
const _warmPad = 'SYNTHS/148 Warm 5th Pad.XML';
const _tr909 = 'KITS/003 TR-909.XML';
const _syncBass = 'SYNTHS/001 Sync Bass.XML';
const _cr78 = 'KITS/014 CR-78.XML';

/// Made-up songs on the FakeBackend's card (no factory content).
const _tapeRoom = 'SONGS/Tape Room.XML';
const _glassHall = 'SONGS/Glass Hall.XML';

class _Env {
  _Env(this.backend, this.model);
  final FakeBackend backend;
  final AppModel model;

  Iterable<pb.ToEngine> sent(pb.ToEngine_Kind kind) =>
      backend.sentMessages.where((m) => m.whichKind() == kind);

  Map<int, String> lastSetup() => {
    for (final b in sent(pb.ToEngine_Kind.setSetup).last.setSetup.bindings)
      b.channel: b.path,
  };
}

/// Pumps the app on the Setup screen against a ready [FakeBackend].
Future<_Env> _pumpSetup(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  Map<int, String> bindings = const {1: _acid, 2: _warmPad, 10: _tr909},
  List<String>? capabilities,
  Map<int, String> setupErrors = const {},
  String? fxSong,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final backend = FakeBackend(
    stepDelay: Duration.zero,
    restartDelay: Duration.zero,
    capabilities: capabilities,
  )..setupErrors.addAll(setupErrors);
  final model = AppModel(
    backend: backend,
    store: MemoryStateStore(
      initial: AppDocumentState(
        cardFolder: '~/Music/Deluge card',
        setupBindings: bindings,
        fxSong: fxSong,
      ),
    ),
  )..setMode(AppMode.setup);

  // ownsModel: the model (and its audition timer) goes with the widget tree.
  await tester.pumpWidget(DelugeEngineApp(model: model, ownsModel: true));
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  expect(find.byType(SetupScreen), findsOneWidget);
  return _Env(backend, model);
}

Finder _pad(int channel) => find.byKey(ValueKey('setup-pad-$channel'));
Finder _inPad(int channel, String text) =>
    find.descendant(of: _pad(channel), matching: find.text(text));
Finder _row(String path) => find.byKey(ValueKey('preset-row-$path'));
Finder get _fxControl => find.byKey(const ValueKey('setup-fx-song'));
Finder _inFx(String text) =>
    find.descendant(of: _fxControl, matching: find.text(text));
Finder _fxItem(String path) => find.byKey(ValueKey('fx-song-item-$path'));
Finder _rowPlay(String path) => find.byKey(ValueKey('preset-audition-$path'));

void main() {
  // A CI runner's small screen gives a window near 1024 × 640 (G7: the integration test failed there with 16 pads
  // overflowing by 7 px). The pads and the header lay out without overflowing in small windows, picker beside
  // (≥ 900 wide) or below, down to the window's 640 × 560 minimum (G8; small_window_test checks it with Inter).
  for (final size in const [Size(1024, 640), Size(900, 600), Size(1100, 560), Size(640, 720), Size(640, 560)]) {
    testWidgets('the pads fit at ${size.width.toInt()} × ${size.height.toInt()}, with an error showing', (
      tester,
    ) async {
      final env = await _pumpSetup(tester, size: size, setupErrors: {2: 'The preset failed to load'});
      env.model.selectChannel(1);
      await tester.pump();
      final overflow = tester.takeException();
      expect(overflow, isNull, reason: overflow is FlutterError ? overflow.toStringDeep() : '$overflow');
      for (var c = 1; c <= 16; c++) {
        expect(_pad(c), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('setup-pad-activity-1')), findsOneWidget);
    });
  }

  // The pad's own tooltips, not its clear button's.
  Iterable<String> padTips(WidgetTester tester, int channel) => tester
      .widgetList<Tooltip>(find.ancestor(of: find.byKey(ValueKey('setup-pad-clear-$channel')), matching: find.byType(Tooltip)))
      .map((t) => t.message ?? '')
      .where((m) => !m.startsWith('Clear'));

  testWidgets('a pad too short for its name names its preset (and error) in a tooltip', (tester) async {
    // 1100 × 560: the pads show their header line only.
    await _pumpSetup(tester, size: const Size(1100, 560), setupErrors: {2: 'The preset failed to load'});
    expect(_inPad(1, 'Acid Arp'), findsNothing);
    expect(padTips(tester, 1), ['Acid Arp']);
    expect(padTips(tester, 2), ['Warm 5th Pad\nThe preset failed to load']);
  });

  testWidgets('a pad that shows its name has a tooltip for its error only', (tester) async {
    await _pumpSetup(tester, setupErrors: {2: 'The preset failed to load'});
    expect(_inPad(1, 'Acid Arp'), findsOneWidget);
    expect(padTips(tester, 1), isEmpty);
    expect(padTips(tester, 2), ['The preset failed to load']);
  });

  testWidgets('shows 16 pads with preset, kind and the bound count', (
    tester,
  ) async {
    await _pumpSetup(tester);
    for (var c = 1; c <= 16; c++) {
      expect(_pad(c), findsOneWidget);
      expect(_inPad(c, c.toString().padLeft(2, '0')), findsOneWidget);
    }
    expect(find.text('3 of 16 MIDI channels play a preset'), findsOneWidget);
    expect(_inPad(1, 'Acid Arp'), findsOneWidget);
    expect(_inPad(1, 'Synth'), findsOneWidget);
    expect(_inPad(10, 'TR-909'), findsOneWidget);
    expect(_inPad(10, 'Kit'), findsOneWidget);
    expect(_inPad(3, 'Empty'), findsOneWidget);
  });

  testWidgets('tapping a pad selects it; tapping a row binds it there', (
    tester,
  ) async {
    final env = await _pumpSetup(tester);
    env.backend.sentMessages.clear();

    await tester.tap(_pad(3));
    await tester.pump();
    expect(env.model.selectedChannel, 3);
    expect(_inPad(3, 'Pick a preset'), findsOneWidget);
    expect(find.text('CHANNEL 3  ·  EMPTY'), findsOneWidget);

    await tester.tap(_row(_syncBass));
    await tester.pump();
    await tester.pump();

    // The whole Setup goes out, not an edit (spec §7.3).
    expect(env.lastSetup(), {1: _acid, 2: _warmPad, 3: _syncBass, 10: _tr909});
    expect(_inPad(3, 'Sync Bass'), findsOneWidget);
    expect(find.text('4 of 16 MIDI channels play a preset'), findsOneWidget);
    // A tap picks and auditions (spec §8).
    expect(env.sent(pb.ToEngine_Kind.audition).single.audition.path, _syncBass);
    expect(env.model.toDocumentState().setupBindings[3], _syncBass);
  });

  testWidgets('binding the 16th channel picks without an audition', (
    tester,
  ) async {
    final env = await _pumpSetup(
      tester,
      bindings: {for (var c = 1; c <= 15; c++) c: _acid},
    );
    await tester.tap(_pad(16));
    await tester.pump();
    await tester.tap(_row(_syncBass));
    await tester.pump();
    await tester.pump();

    expect(env.lastSetup()[16], _syncBass);
    // Every channel is bound, so an audition could only fail.
    expect(env.sent(pb.ToEngine_Kind.audition), isEmpty);
    expect(env.model.lastError, isNull);
    // The row's own play button still tries.
    await tester.tap(_rowPlay(_syncBass));
    await tester.pump();
    expect(env.sent(pb.ToEngine_Kind.audition), hasLength(1));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('binds a Kit from the Kits tab', (tester) async {
    final env = await _pumpSetup(tester);
    await tester.tap(_pad(4));
    await tester.pump();

    expect(_row(_cr78), findsNothing);
    await tester.tap(find.text('Kits  11'));
    await tester.pump();
    await tester.tap(_row(_cr78));
    await tester.pump();

    expect(env.lastSetup()[4], _cr78);
    expect(_inPad(4, 'Kit'), findsOneWidget);
    expect(_inPad(4, 'CR-78'), findsOneWidget);
  });

  testWidgets('selecting a channel shows the tab of its preset', (
    tester,
  ) async {
    await _pumpSetup(tester);
    await tester.tap(_pad(10));
    await tester.pump();
    expect(_row(_tr909), findsOneWidget);
    expect(_row(_syncBass), findsNothing);

    await tester.tap(_pad(1));
    await tester.pump();
    expect(_row(_syncBass), findsOneWidget);
  });

  testWidgets('the clear buttons empty a channel and send the Setup', (
    tester,
  ) async {
    final env = await _pumpSetup(tester);
    env.backend.sentMessages.clear();

    await tester.tap(find.byKey(const ValueKey('setup-pad-clear-2')));
    await tester.pump();
    expect(env.lastSetup(), {1: _acid, 10: _tr909});
    expect(_inPad(2, 'Empty'), findsOneWidget);
    expect(find.byKey(const ValueKey('setup-pad-clear-2')), findsNothing);

    // The picker's clear button clears the selected channel (1).
    await tester.tap(find.byKey(const ValueKey('picker-clear')));
    await tester.pump();
    expect(env.lastSetup(), {10: _tr909});
    expect(find.text('1 of 16 MIDI channels play a preset'), findsOneWidget);
  });

  testWidgets('a per-channel SetupApplied error shows on its pad', (
    tester,
  ) async {
    final env = await _pumpSetup(
      tester,
      setupErrors: {2: 'Missing sample: SAMPLES/PAD/warm.wav'},
    );
    expect(env.model.channelErrors[2], isNotNull);
    expect(_inPad(2, 'Missing sample: SAMPLES/PAD/warm.wav'), findsOneWidget);
    expect(find.text('Missing sample: SAMPLES/PAD/warm.wav'), findsOneWidget);

    // Rebinding the channel clears the error once the Engine accepts it.
    env.backend.setupErrors.clear();
    await tester.tap(_pad(2));
    await tester.pump();
    await tester.tap(_row(_syncBass));
    await tester.pump();
    await tester.pump();
    expect(find.text('Missing sample: SAMPLES/PAD/warm.wav'), findsNothing);
    expect(_inPad(2, 'Sync Bass'), findsOneWidget);
  });

  testWidgets('a row play button auditions without binding', (tester) async {
    final env = await _pumpSetup(tester);
    env.backend.sentMessages.clear();

    await tester.tap(_rowPlay(_syncBass));
    await tester.pump();
    final a = env.sent(pb.ToEngine_Kind.audition).single.audition;
    expect(a.path, _syncBass);
    expect(a.note, 60);
    expect(env.sent(pb.ToEngine_Kind.setSetup), isEmpty);
    expect(env.model.auditioningPath, _syncBass);
    // While it plays, the row shows a speaker instead of its play button.
    expect(_rowPlay(_syncBass), findsNothing);

    await tester.pump(const Duration(milliseconds: kAuditionMs + 50));
    expect(env.model.auditioningPath, isNull);
    expect(_rowPlay(_syncBass), findsOneWidget);

    // The header's play button auditions the selected channel's preset.
    await tester.tap(find.byKey(const ValueKey('picker-audition')));
    await tester.pump();
    expect(env.sent(pb.ToEngine_Kind.audition).last.audition.path, _acid);
  });

  testWidgets('without the audition capability there are no play buttons', (
    tester,
  ) async {
    await _pumpSetup(tester, capabilities: const ['setups']);
    expect(_row(_syncBass), findsOneWidget);
    expect(_rowPlay(_syncBass), findsNothing);
    expect(find.byKey(const ValueKey('picker-audition')), findsNothing);
  });

  testWidgets('the search filters presets and says when nothing matches', (
    tester,
  ) async {
    await _pumpSetup(tester);
    await tester.enterText(find.byKey(const ValueKey('picker-search')), 'pad');
    await tester.pump();
    expect(_row('SYNTHS/148 Warm 5th Pad.XML'), findsOneWidget);
    expect(_row('SYNTHS/126 Dark FM Pad.XML'), findsOneWidget);
    expect(_row(_syncBass), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('picker-search')), '165');
    await tester.pump();
    expect(_row(_acid), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('picker-search')), 'zzz');
    await tester.pump();
    expect(find.text('Nothing matches "zzz".'), findsOneWidget);

    // The search applies to the Kits tab too.
    await tester.enterText(find.byKey(const ValueKey('picker-search')), '909');
    await tester.tap(find.text('Kits  11'));
    await tester.pump();
    expect(_row(_tr909), findsOneWidget);
    expect(_row('KITS/000 TR-808.XML'), findsNothing);
  });

  testWidgets('the keyboard sends Note on and off on the selected channel', (
    tester,
  ) async {
    final env = await _pumpSetup(tester);
    await tester.tap(_pad(2));
    await tester.pump();
    env.backend.sentMessages.clear();

    // C3 (48) is the first white key of a Synth.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('key-48'))),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump();
    // C#3 (49), a black key.
    await tester.tap(find.byKey(const ValueKey('key-49')));
    await tester.pump();

    final notes = [
      for (final m in env.sent(pb.ToEngine_Kind.note))
        (m.note.channel, m.note.note, m.note.on),
    ];
    expect(notes, [
      (2, 48, true),
      (2, 48, false),
      (2, 49, true),
      (2, 49, false),
    ]);

    // A Kit's keyboard starts at note 36, its first drum (spec §5).
    await tester.tap(_pad(10));
    await tester.pump();
    expect(find.byKey(const ValueKey('key-36')), findsOneWidget);
    expect(find.byKey(const ValueKey('key-48')), findsOneWidget);
  });

  testWidgets('the keyboard is off on an empty channel', (tester) async {
    final env = await _pumpSetup(tester);
    await tester.tap(_pad(5));
    await tester.pump();
    env.backend.sentMessages.clear();
    await tester.tap(find.byKey(const ValueKey('key-48')), warnIfMissed: false);
    await tester.pump();
    expect(env.sent(pb.ToEngine_Kind.note), isEmpty);
  });

  testWidgets('MIDI activity lights the pad and fades', (tester) async {
    final env = await _pumpSetup(tester);
    int lit() => tester
        .widget<Meter>(
          find.descendant(
            of: find.byKey(const ValueKey('setup-pad-activity-1')),
            matching: find.byType(Meter),
          ),
        )
        .value;
    expect(lit(), 0);
    env.backend.emitMidiActivity(1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(lit(), greaterThan(0));
    await tester.pump(const Duration(seconds: 1));
    expect(lit(), 0);
  });

  testWidgets('MIDI input and audio output menus send SetDevices', (
    tester,
  ) async {
    final env = await _pumpSetup(tester);
    env.backend.sentMessages.clear();

    await tester.tap(find.byKey(const ValueKey('setup-midi-input')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Launchkey Mini').last);
    await tester.pumpAndSettle();
    var d = env.sent(pb.ToEngine_Kind.setDevices).last.setDevices;
    expect(d.midiInputs, ['Launchkey Mini']);
    expect(d.audioOutput, '');

    await tester.tap(find.byKey(const ValueKey('setup-audio-output')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('External Headphones').last);
    await tester.pumpAndSettle();
    d = env.sent(pb.ToEngine_Kind.setDevices).last.setDevices;
    expect(d.audioOutput, 'External Headphones');
    expect(d.midiInputs, ['Launchkey Mini']);

    // Back to every input.
    await tester.tap(find.byKey(const ValueKey('setup-midi-input')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every input').last);
    await tester.pumpAndSettle();
    d = env.sent(pb.ToEngine_Kind.setDevices).last.setDevices;
    expect(d.midiInputs, isEmpty);
    expect(env.model.toDocumentState().audioOutput, 'External Headphones');
  });

  testWidgets('an unplugged device stays chosen and is marked', (tester) async {
    final env = await _pumpSetup(tester);
    await env.model.setDevices(midiInputs: ['KeyStep 37']);
    env.backend.emitDevices(
      audioOutputs: const ['MacBook Pro Speakers'],
      midiInputs: const ['IAC Bus 1'],
    );
    await tester.pump();
    expect(find.text('KeyStep 37 (not connected)'), findsOneWidget);
  });

  for (final (size, beside) in [
    (const Size(1440, 900), true),
    (const Size(1100, 720), true),
    (const Size(1280, 800), true),
    (const Size(800, 1280), false),
  ]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('layout at $tag: picker ${beside ? 'beside' : 'below'}, '
        'touch-sized keys and buttons', (tester) async {
      await _pumpSetup(tester, size: size);
      expect(tester.takeException(), isNull);

      final grid = tester.getRect(_pad(16));
      final picker = tester.getRect(find.byType(SoundPicker));
      if (beside) {
        expect(picker.left, greaterThanOrEqualTo(grid.right));
      } else {
        expect(picker.top, greaterThanOrEqualTo(grid.bottom));
      }

      // Black keys at least 48 dp wide (spec §8 fixes the prototype's gap).
      final blacks = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('key-') &&
            isBlackKey(
              int.parse((w.key! as ValueKey<String>).value.substring(4)),
            ),
      );
      expect(blacks, findsWidgets);
      var blackBottom = 0.0;
      for (final e in blacks.evaluate()) {
        final s = e.size!;
        expect(s.width, greaterThanOrEqualTo(48));
        expect(s.height, greaterThanOrEqualTo(48));
        final box = e.renderObject! as RenderBox;
        blackBottom = box.localToGlobal(Offset(0, s.height)).dy;
      }
      final white = tester.getRect(find.byKey(const ValueKey('key-48')));
      expect(white.width, greaterThanOrEqualTo(48));
      // Below the black keys a white key keeps a 48 dp strip of its own.
      expect(white.bottom - blackBottom, greaterThanOrEqualTo(48));

      // Pad clear buttons and row play buttons have 48 dp hit areas.
      for (final f in [
        find.byKey(const ValueKey('setup-pad-clear-1')),
        _rowPlay(_syncBass),
      ]) {
        final r = tester.getSize(f);
        expect(r.width, greaterThanOrEqualTo(48));
        expect(r.height, greaterThanOrEqualTo(48));
      }
    });
  }

  testWidgets('without the setups capability the screen says so', (
    tester,
  ) async {
    await _pumpSetup(tester, capabilities: const ['pieces', 'render']);
    expect(_pad(1), findsNothing);
    expect(find.text("This Backend doesn't offer Setups."), findsOneWidget);
  });

  group('Song FX', () {
    testWidgets('choosing a song sends it in SetSetup with the bindings unchanged, and the list closes', (
      tester,
    ) async {
      final env = await _pumpSetup(tester);
      env.backend.sentMessages.clear();

      await tester.tap(_fxControl);
      await tester.pumpAndSettle();
      expect(_fxItem(''), findsOneWidget);
      await tester.tap(_fxItem(_tapeRoom));
      await tester.pumpAndSettle();

      final sent = env.sent(pb.ToEngine_Kind.setSetup).last.setSetup;
      expect(sent.fxSong, _tapeRoom);
      expect(env.lastSetup(), {1: _acid, 2: _warmPad, 10: _tr909});
      expect(_fxItem(_tapeRoom), findsNothing);
      expect(_inFx('Tape Room'), findsOneWidget);
      expect(env.model.fxSong, _tapeRoom);
    });

    testWidgets('choosing None sends an empty fx_song', (tester) async {
      final env = await _pumpSetup(tester, fxSong: _glassHall);
      expect(_inFx('Glass Hall'), findsOneWidget);
      env.backend.sentMessages.clear();

      await tester.tap(_fxControl);
      await tester.pumpAndSettle();
      await tester.tap(_fxItem(''));
      await tester.pumpAndSettle();

      final sent = env.sent(pb.ToEngine_Kind.setSetup).last.setSetup;
      expect(sent.fxSong, isEmpty);
      expect(env.lastSetup(), {1: _acid, 2: _warmPad, 10: _tr909});
      expect(_inFx('None'), findsOneWidget);
      expect(env.model.fxSong, isNull);
    });

    testWidgets('an fx_song_result error shows on the control; the bindings are unaffected', (tester) async {
      final env = await _pumpSetup(tester);
      const why = "couldn't open as a song file: $_tapeRoom";
      env.backend.fxSongErrors[_tapeRoom] = why;

      await tester.tap(_fxControl);
      await tester.pumpAndSettle();
      await tester.tap(_fxItem(_tapeRoom));
      await tester.pumpAndSettle();

      expect(env.model.fxSongError, why);
      expect(env.model.channelErrors, isEmpty);
      expect(_inFx('Tape Room'), findsOneWidget);
      expect(
        find.descendant(of: _fxControl, matching: find.byIcon(Icons.error_outline)),
        findsOneWidget,
      );
      expect(find.byTooltip(why), findsOneWidget);
      expect(_inPad(1, 'Acid Arp'), findsOneWidget);

      // Another song clears it once the Engine reads it.
      await tester.tap(_fxControl);
      await tester.pumpAndSettle();
      await tester.tap(_fxItem(_glassHall));
      await tester.pumpAndSettle();
      expect(env.model.fxSongError, isNull);
      expect(
        find.descendant(of: _fxControl, matching: find.byIcon(Icons.error_outline)),
        findsNothing,
      );
    });

    testWidgets('a saved song no longer on the card keeps its name, with the Engine\'s error', (tester) async {
      const gone = 'SONGS/OLD/Gone Song.XML';
      final env = await _pumpSetup(tester, fxSong: gone);

      expect(env.sent(pb.ToEngine_Kind.setSetup).last.setSetup.fxSong, gone);
      expect(env.model.fxSong, gone);
      expect(env.model.fxSongError, 'song not found on card image: $gone');
      expect(_inFx('OLD/Gone Song'), findsOneWidget);
      expect(find.byTooltip('song not found on card image: $gone'), findsOneWidget);

      // The list names it too, chosen, after the card's songs.
      await tester.tap(_fxControl);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: _fxItem(gone), matching: find.text('OLD/Gone Song (not on the card)')),
        findsOneWidget,
      );
      expect(find.descendant(of: _fxItem(gone), matching: find.byIcon(Icons.check)), findsOneWidget);
      expect(_fxItem(_tapeRoom), findsOneWidget);
    });
  });

  // G6: the top bar is full at 1100 in the test font. The Editor tab (spec-v2
  // §11.2) must fit there too.
  testWidgets('the top bar fits at 1100 with the Editor tab', (tester) async {
    tester.view.physicalSize = const Size(1100, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final model = AppModel(
      backend: FakeBackend(
        capabilities: const [
          Capabilities.setups,
          Capabilities.audition,
          Capabilities.pieces,
          Capabilities.render,
          Capabilities.editor,
        ],
        stepDelay: Duration.zero,
      ),
      store: MemoryStateStore(
        initial: const AppDocumentState(cardFolder: '~/Music/Deluge card'),
      ),
    )..setMode(AppMode.setup);
    await tester.pumpWidget(DelugeEngineApp(model: model, ownsModel: true));
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(find.text('Editor'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
