import 'dart:io';

import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/compare/compare.dart';
import 'package:deluge_engine_gui/main.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/piece_slots.dart';
import 'package:deluge_engine_gui/model/render_files.dart';
import 'package:deluge_engine_gui/model/sound_paths.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/shell/folder_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_helper.dart';

const _darkFm = 'SYNTHS/126 Dark FM Pad.XML';
const _coldPad = 'SYNTHS/149 Cold 5th Pad.XML';
const _warmPad = 'SYNTHS/148 Warm 5th Pad.XML';

class _Env {
  _Env(this.tester, this.backend, this.model);
  final WidgetTester tester;
  final FakeBackend backend;
  final AppModel model;

  Iterable<pb.ToEngine> sent(pb.ToEngine_Kind kind) =>
      backend.sentMessages.where((m) => m.whichKind() == kind);

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
  }

  Future<void> tap(Finder f) async {
    await tester.tap(f);
    await settle();
  }

  /// Taps [f] and waits for a popup menu to open or close.
  Future<void> tapMenu(Finder f) async {
    await tap(f);
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
  }
}

class _SavePicker implements SaveFilePicker {
  _SavePicker(this.path);
  final String path;
  @override
  Future<String?> pickSavePath({String? prompt, String? defaultName}) async =>
      path;
}

Future<_Env> _pump(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  List<String>? capabilities,
  Duration stepDelay = Duration.zero,
  bool autoRender = true,
  bool writeFiles = false,
  RenderFiles? files,
  SaveFilePicker? savePicker,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = FakeBackend(
    stepDelay: stepDelay,
    cardBuildSteps: 1,
    capabilities: capabilities,
    writeRenderFiles: writeFiles,
  );
  final model = AppModel(
    backend: backend,
    store: MemoryStateStore(
      initial: AppDocumentState(
        cardFolder: '~/Music/Deluge card',
        genreId: 'techno-acid',
        autoRender: autoRender,
      ),
    ),
    renderFiles: files,
  );
  await tester.pumpWidget(
    DelugeEngineApp(
      model: model,
      ownsModel: true,
      savePicker: savePicker ?? _SavePicker('/dev/null'),
    ),
  );
  final env = _Env(tester, backend, model);
  for (var i = 0; i < 10 && model.cardState != CardState.ready; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  await env.settle();
  expect(find.byType(PieceScreen), findsOneWidget);
  return env;
}

Finder _key(String k) => find.byKey(ValueKey(k));

/// Renders A by tapping Render B, then waits out the audition timer.
Future<void> _renderA(_Env env) async {
  await env.tap(_key('piece-render'));
  await env.tester.pump(const Duration(milliseconds: 700));
  await env.settle();
  expect(env.model.slotAId, isNotNull);
}

void main() {
  // The real fonts: the Piece bar is laid out for Inter, not Ahem.
  setUpAll(loadTestFonts);

  testWidgets('a genre change renders and fills the working picks', (
    tester,
  ) async {
    final env = await _pump(tester);
    await env.tapMenu(_key('piece-genre'));
    await env.tapMenu(find.text('Melodic techno').last);
    final req = env.sent(pb.ToEngine_Kind.renderPiece).single.renderPiece;
    expect(req.recipe.genre, 'techno-melodic');
    expect(req.recipe.picks, isEmpty);
    expect(env.model.picks, isNotEmpty);
    // The rows show the new genre and its picks.
    expect(find.text('BASS'), findsOneWidget);
    final bass = env.model.picks['part:0']!;
    expect(
      find.descendant(
        of: _key('slot-row-part:0'),
        matching: find.textContaining(
          splitSoundName(bass).$2,
          findRichText: true,
        ),
      ),
      findsWidgets,
    );
  });

  testWidgets('a Palette pick with Auto-render on renders B and auditions', (
    tester,
  ) async {
    final env = await _pump(tester);
    await _renderA(env);
    await env.tap(_key('slot-row-part:1'));
    final pick = env.model.picks['part:1'] == _coldPad ? _warmPad : _coldPad;
    await env.tap(_key('palette-pad-$pick'));
    final req = env.sent(pb.ToEngine_Kind.renderPiece).last.renderPiece;
    expect(picksOf(req.recipe)['part:1'], pick);
    expect(env.model.slotBId, req.id);
    expect(env.sent(pb.ToEngine_Kind.audition).last.audition.path, pick);
    // The row differs from A now.
    expect(_key('copy-from-a-part:1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a second pick cancels the first auto-render', (tester) async {
    final env = await _pump(
      tester,
      stepDelay: const Duration(milliseconds: 10),
    );
    await env.tap(_key('piece-render'));
    await tester.pump(const Duration(milliseconds: 100));
    await env.settle();
    await env.tap(_key('slot-row-part:1'));
    await env.tap(_key('palette-pad-$_coldPad'));
    final first = env.sent(pb.ToEngine_Kind.renderPiece).last.renderPiece.id;
    await tester.pump(const Duration(milliseconds: 15));
    expect(find.textContaining('Rendering…'), findsOneWidget);
    await env.tap(_key('palette-pad-$_warmPad'));
    final second = env.sent(pb.ToEngine_Kind.renderPiece).last.renderPiece.id;
    expect(
      env.sent(pb.ToEngine_Kind.cancelRender).map((m) => m.cancelRender.id),
      [first],
    );
    await tester.pump(const Duration(milliseconds: 100));
    await env.settle();
    expect(env.model.slotBId, second);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('A/B switches the playing Render at the same position', (
    tester,
  ) async {
    final env = await _pump(tester);
    await _renderA(env);
    await env.tap(_key('slot-row-part:1'));
    await env.tap(_key('palette-pad-$_darkFm'));
    await tester.pump(const Duration(seconds: 1));
    final a = env.model.slotADone!.wavPath;
    final b = env.model.slotBDone!.wavPath;

    await env.tap(_key('compare-key-A'));
    await env.tap(_key('compare-play'));
    expect(env.sent(pb.ToEngine_Kind.play).last.play.wavPath, a);
    // A tap on the upper (A) half seeks.
    final waves = tester.getRect(_key('compare-waves'));
    await tester.tapAt(Offset(waves.left + waves.width / 4, waves.top + 4));
    await env.settle();
    final at = env.model.playheadPositionS;
    expect(at, closeTo(15, 0.6));
    expect(find.text('0:${at.floor()}'), findsOneWidget);

    await env.tap(_key('compare-key-B'));
    final play = env.sent(pb.ToEngine_Kind.play).last.play;
    expect(play.wavPath, b);
    expect(play.positionS, at);

    await env.tap(_key('compare-play'));
    expect(env.sent(pb.ToEngine_Kind.stop), isNotEmpty);
    expect(env.model.playingWavPath, isNull);
  });

  testWidgets('Keep B as A, Revert to A and the copy-back arrow', (
    tester,
  ) async {
    final env = await _pump(tester, autoRender: false);
    await _renderA(env);
    final aPicks = Map.of(env.model.picks);
    await env.tap(_key('slot-row-part:1'));
    final pick = aPicks['part:1'] == _coldPad ? _warmPad : _coldPad;
    await env.tap(_key('palette-pad-$pick'));
    expect(find.text('1 differs'), findsOneWidget);

    await env.tap(_key('copy-from-a-part:1'));
    expect(env.model.picks['part:1'], aPicks['part:1']);
    expect(find.text('same as A'), findsOneWidget);

    await env.tap(_key('reroll-part:0'));
    expect(env.model.selectedSlotKey, 'part:0');
    await env.tap(_key('slot-row-part:1'));
    await env.tap(_key('palette-pad-$pick'));
    await env.tap(_key('compare-revert'));
    expect(env.model.picks, aPicks);

    await env.tap(_key('palette-pad-$pick'));
    await env.tap(_key('piece-render'));
    final b = env.model.slotBId!;
    expect(find.text('Candidate'), findsOneWidget);
    await env.tap(_key('compare-keep-b'));
    expect(env.model.slotAId, b);
    expect(find.text('same as A'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a failed render shows its code', (tester) async {
    final env = await _pump(tester);
    env.backend.nextRenderFailure = pb.RenderFailed(
      error: 'the firmware froze',
      freezeCode: 'E380',
    );
    await env.tap(_key('piece-render'));
    expect(find.text('Failed (E380)'), findsOneWidget);
    expect(find.textContaining('E380'), findsWidgets);
  });

  testWidgets('while A is another genre, Revert and the arrows are off', (
    tester,
  ) async {
    final env = await _pump(tester, autoRender: false);
    await _renderA(env);
    env.backend.nextRenderFailure = pb.RenderFailed(error: 'froze');
    await env.tapMenu(_key('piece-genre'));
    await env.tapMenu(find.text('Melodic techno').last);
    expect(find.text('another genre'), findsOneWidget);
    await env.tap(_key('slot-row-part:0'));
    await env.tap(
      _key('palette-pad-${env.model.slots.first.palette.first.path}'),
    );
    expect(find.byKey(const ValueKey('copy-from-a-part:0')), findsNothing);
    final revert = tester.widget<Opacity>(
      find
          .descendant(
            of: _key('compare-revert'),
            matching: find.byType(Opacity),
          )
          .first,
    );
    expect(revert.opacity, lessThan(1));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('warnings from RenderDone are shown', (tester) async {
    final env = await _pump(tester);
    env.backend.renderWarnings.add('GEN Riser.XML: missing sample');
    await env.tap(_key('piece-render'));
    expect(_key('compare-warnings'), findsOneWidget);
    expect(
      find.textContaining('1 warning: GEN Riser.XML: missing sample'),
      findsWidgets,
    );
  });

  group('Render files', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('de_piece_'));
    tearDown(() => dir.deleteSync(recursive: true));

    List<String> wavs() => [
      for (final f in dir.listSync())
        if (f.path.endsWith('.wav')) f.uri.pathSegments.last,
    ]..sort();

    testWidgets('with 12 Renders the two outside the keep rule are deleted', (
      tester,
    ) async {
      final env = await _pump(
        tester,
        writeFiles: true,
        files: FileRenderFiles(dir.path),
      );
      for (var i = 0; i < 12; i++) {
        await env.tap(_key('piece-render'));
      }
      expect(wavs(), hasLength(11)); // A (r1) and the 10 newest
      await env.tap(_key('compare-keep-b'));
      expect(wavs(), hasLength(10));
      expect(wavs(), isNot(contains('r1.wav')));
      expect(wavs(), isNot(contains('r2.wav')));
    });

    testWidgets('quitting leaves only kept Renders', (tester) async {
      final export = '${dir.path}/out.wav';
      final env = await _pump(
        tester,
        writeFiles: true,
        files: FileRenderFiles(dir.path),
        savePicker: _SavePicker(export),
      );
      for (var i = 0; i < 3; i++) {
        await env.tap(_key('piece-render'));
      }
      // Keep A (r1) from its menu, export B (r3).
      await env.tapMenu(_key('render-menu-A'));
      await env.tapMenu(_key('render-keep-A'));
      await env.tapMenu(_key('render-menu-B'));
      await env.tapMenu(_key('render-export-B'));
      // The copy is real async IO, which fake time doesn't run.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await env.settle();
      expect(File(export).existsSync(), isTrue);

      await env.model.quit();
      expect(wavs(), ['out.wav', 'r1.wav', 'r3.wav']);
    });
  });

  testWidgets('without audition and play_live their buttons are hidden', (
    tester,
  ) async {
    await _pump(tester, capabilities: const ['pieces', 'render']);
    expect(_key('piece-live'), findsNothing);
    expect(_key('picker-audition'), findsNothing);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget); // transport
  });

  testWidgets('Play live shows with play_live', (tester) async {
    final env = await _pump(
      tester,
      capabilities: const ['pieces', 'render', 'audition', 'play_live'],
    );
    await env.tap(_key('piece-live'));
    expect(env.sent(pb.ToEngine_Kind.playPiece), hasLength(1));
    expect(find.text('Stop live'), findsOneWidget);
  });

  testWidgets('the closed picker opens on the row it names', (tester) async {
    final env = await _pump(tester, size: const Size(1100, 720));
    await _renderA(env);
    await env.tap(_key('picker-close'));
    expect(env.model.pickerOpen, isFalse);
    expect(_key('picker-closed'), findsOneWidget);
    await env.tap(_key('change-sound-part:1'));
    expect(env.model.pickerOpen, isTrue);
    expect(env.model.selectedSlotKey, 'part:1');
    expect(_key('palette-pad-$_darkFm'), findsOneWidget);
  });

  testWidgets('a Kit lane offers its Palette, not the preset list', (
    tester,
  ) async {
    final env = await _pump(tester);
    await _renderA(env);
    await env.tap(_key('slot-row-lane:0'));
    expect(_key('palette-pad-SAMPLES/DRUMS/909 Kick.wav'), findsOneWidget);
    expect(_key('picker-search'), findsNothing);
    expect(find.textContaining('plays a sample'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the Timeline tab is empty and keeps the selection', (
    tester,
  ) async {
    final env = await _pump(tester);
    await _renderA(env);
    await env.tap(_key('slot-row-part:1'));
    await env.tap(_key('tab-timeline'));
    expect(find.byType(CompareTab), findsNothing);
    await env.tap(_key('tab-compare'));
    expect(env.model.selectedSlotKey, 'part:1');
    await tester.pump(const Duration(seconds: 1));
  });
}
