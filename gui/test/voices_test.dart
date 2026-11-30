import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/state_store.dart';
import 'package:deluge_engine_gui/shell/settings_screen.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_helper.dart';
import 'piece_helper.dart';

/// The peak voice count shown under [key].
PeakVoices _count(WidgetTester tester, String key) =>
    tester.widget<PeakVoices>(byKey(key));

/// Renders A, then B, which peak at the counts the [env]'s backend was
/// given.
Future<void> _renderAB(PieceEnv env) async {
  await renderA(env);
  await env.tap(byKey('piece-render'));
  expect(env.model.slotBId, isNotNull);
}

void main() {
  setUpAll(loadTestFonts);

  test('a Render is over the threshold only when its peak passes it', () {
    final model = AppModel(backend: FakeBackend(), store: MemoryStateStore());
    addTearDown(model.dispose);
    expect(model.voicesOver(64), isFalse, reason: 'no threshold yet');
    model.setVoiceWarningThreshold(12);
    expect(model.voicesOver(16), isTrue);
    expect(model.voicesOver(12), isFalse);
    expect(model.voicesOver(9), isFalse);
    model.setVoiceWarningThreshold(null);
    expect(model.voicesOver(16), isFalse);
  });

  testWidgets('each Render shows its peak voice count, on both tabs', (
    tester,
  ) async {
    final env = await pumpPiece(tester, peakVoices: [16, 9]);
    await _renderAB(env);

    expect(_count(tester, 'compare-voices-A').count, 16);
    expect(_count(tester, 'compare-voices-B').count, 9);
    expect(find.text('16 voices'), findsOneWidget);
    expect(find.text('9 voices'), findsOneWidget);

    await env.tap(byKey('tab-timeline'));
    expect(_count(tester, 'timeline-voices-A').count, 16);
    expect(_count(tester, 'timeline-voices-B').count, 9);
  });

  testWidgets('with no threshold nothing is highlighted', (tester) async {
    final env = await pumpPiece(tester, peakVoices: [16, 9]);
    await _renderAB(env);

    expect(env.model.voiceWarningThreshold, isNull);
    expect(_count(tester, 'compare-voices-A').over, isFalse);
    expect(_count(tester, 'compare-voices-B').over, isFalse);
    expect(byKey('compare-voice-warning'), findsNothing);
    expect(find.textContaining('may cull'), findsNothing);

    await env.tap(byKey('tab-timeline'));
    expect(_count(tester, 'timeline-voices-A').over, isFalse);
    expect(find.textContaining('may cull'), findsNothing);
  });

  testWidgets('with a threshold of 12, a Render of 16 is highlighted and one '
      'of 9 is not', (tester) async {
    final env = await pumpPiece(
      tester,
      peakVoices: [16, 9],
      voiceThreshold: 12,
    );
    await _renderAB(env);

    expect(_count(tester, 'compare-voices-A').over, isTrue);
    expect(_count(tester, 'compare-voices-B').over, isFalse);
    expect(
      find.descendant(
        of: byKey('compare-voice-warning'),
        matching: find.text(
          'Render 1 peaks at 16 voices, over your threshold of 12: it may '
          'cull voices on the Deluge.',
        ),
      ),
      findsOneWidget,
    );

    await env.tap(byKey('tab-timeline'));
    expect(_count(tester, 'timeline-voices-A').over, isTrue);
    expect(_count(tester, 'timeline-voices-B').over, isFalse);
    expect(
      find.descendant(
        of: byKey('timeline-render-A'),
        matching: find.textContaining('may cull voices on the Deluge'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: byKey('timeline-render-B'),
        matching: find.textContaining('may cull'),
      ),
      findsNothing,
    );
  });

  testWidgets('the threshold is set in Settings, from the top bar', (
    tester,
  ) async {
    final env = await pumpPiece(tester, peakVoices: [16, 9]);
    await _renderAB(env);

    await env.tap(byKey('open-settings'));
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.text('Not set'), findsOneWidget);

    await tester.enterText(byKey('settings-voice-threshold'), '12');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await env.settle();
    expect(env.model.voiceWarningThreshold, 12);

    // Touch only: the buttons step it.
    await env.tap(byKey('settings-voice-plus'));
    expect(env.model.voiceWarningThreshold, 13);
    await env.tap(byKey('settings-voice-minus'));
    expect(env.model.voiceWarningThreshold, 12);

    await env.tap(byKey('settings-close'));
    expect(find.byType(SettingsScreen), findsNothing);
    expect(_count(tester, 'compare-voices-A').over, isTrue);

    // Clearing it turns the highlight off again.
    await env.tap(byKey('open-settings'));
    await env.tap(byKey('settings-voice-clear'));
    expect(env.model.voiceWarningThreshold, isNull);
    expect(find.text('Not set'), findsOneWidget);
  });

  testWidgets('with no threshold, + starts the stepper at 16', (tester) async {
    final env = await pumpPiece(tester);
    await env.tap(byKey('open-settings'));
    await env.tap(byKey('settings-voice-plus'));
    expect(env.model.voiceWarningThreshold, 16);
  });

  testWidgets('Done keeps a number typed without Enter', (tester) async {
    final env = await pumpPiece(tester);
    await env.tap(byKey('open-settings'));
    await tester.enterText(byKey('settings-voice-threshold'), '14');
    await env.settle();
    await env.tap(byKey('settings-close'));
    expect(find.byType(SettingsScreen), findsNothing);
    expect(env.model.voiceWarningThreshold, 14);
  });

  testWidgets('Done after emptying the field clears the threshold', (
    tester,
  ) async {
    final env = await pumpPiece(tester, voiceThreshold: 12);
    await env.tap(byKey('open-settings'));
    await tester.enterText(byKey('settings-voice-threshold'), '');
    await env.settle();
    await env.tap(byKey('settings-close'));
    expect(find.byType(SettingsScreen), findsNothing);
    expect(env.model.voiceWarningThreshold, isNull);
  });

  testWidgets('a bad entry leaves the threshold as it was', (tester) async {
    final env = await pumpPiece(tester, voiceThreshold: 12);
    await env.tap(byKey('open-settings'));
    await tester.enterText(byKey('settings-voice-threshold'), '0');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await env.settle();
    expect(env.model.voiceWarningThreshold, 12);
    expect(
      tester
          .widget<TextField>(byKey('settings-voice-threshold'))
          .controller!
          .text,
      '12',
    );
  });

  testWidgets('Piece or Setup in the top bar closes Settings', (tester) async {
    final env = await pumpPiece(tester);
    await env.tap(byKey('open-settings'));
    expect(find.byType(SettingsScreen), findsOneWidget);
    await env.tap(find.text('Setup'));
    expect(find.byType(SettingsScreen), findsNothing);
    expect(env.model.mode, AppMode.setup);
  });

  testWidgets('the threshold survives a restart of the app', (tester) async {
    final store = MemoryStateStore(
      initial: const AppDocumentState(
        cardFolder: '~/Music/Deluge card',
        genreId: 'techno-acid',
      ),
    );
    final first = await pumpPiece(tester, store: store);
    await first.tap(byKey('open-settings'));
    await tester.enterText(byKey('settings-voice-threshold'), '12');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await first.settle();
    expect(store.saved?.voiceWarningThreshold, 12);

    // A new app on the same state.json.
    await tester.pumpWidget(const SizedBox());
    final second = await pumpPiece(tester, store: store, peakVoices: [16, 9]);
    expect(second.model.voiceWarningThreshold, 12);
    await _renderAB(second);
    expect(_count(tester, 'compare-voices-A').over, isTrue);
    expect(_count(tester, 'compare-voices-B').over, isFalse);
    await second.tap(byKey('open-settings'));
    expect(
      tester
          .widget<TextField>(byKey('settings-voice-threshold'))
          .controller!
          .text,
      '12',
    );
  });
}
