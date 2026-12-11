import 'dart:async';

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

const editorCapabilities = [
  Capabilities.setups,
  Capabilities.audition,
  Capabilities.pieces,
  Capabilities.render,
  Capabilities.editor,
];

const nightBass = 'SYNTHS/Night Bass 2.XML';

/// A FakeBackend that notes when each drag edit was sent, on [now]'s clock.
class _TimedBackend extends FakeBackend {
  _TimedBackend(this.now)
    : super(
        capabilities: editorCapabilities,
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      );

  final Duration Function() now;
  final List<Duration> dragSentAt = [];

  @override
  Future<void> send(pb.ToEngine message) {
    if (message.hasEdit() && message.edit.drag) dragSentAt.add(now());
    return super.send(message);
  }
}

/// A FakeBackend whose OpenSound sends fail.
class _FailingOpenBackend extends FakeBackend {
  _FailingOpenBackend()
    : super(
        capabilities: editorCapabilities,
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      );

  @override
  Future<void> send(pb.ToEngine message) {
    if (message.hasOpenSound()) {
      return Future<void>.error(StateError('socket closed'));
    }
    return super.send(message);
  }
}

class _Env {
  _Env({
    Map<int, String> bindings = const {},
    int editorChannel = 0,
    FakeBackend? using,
  }) : backend =
           using ??
           FakeBackend(
             capabilities: editorCapabilities,
             stepDelay: Duration.zero,
             restartDelay: Duration.zero,
           ) {
    model = AppModel(
      backend: backend,
      store: MemoryStateStore(
        initial: AppDocumentState(
          cardFolder: '/cards/test',
          setupBindings: bindings,
          editorChannel: editorChannel,
        ),
      ),
    );
  }

  final FakeBackend backend;
  late final AppModel model;
  EditorModel get editor => model.editor;

  Future<void> start() async {
    await model.init();
    await pumpEventQueue();
  }

  List<pb.Edit> get edits => [
    for (final m in backend.sentMessages)
      if (m.hasEdit()) m.edit,
  ];

  List<pb.SetSetup> get setups => [
    for (final m in backend.sentMessages)
      if (m.hasSetSetup()) m.setSetup,
  ];
}

void main() {
  group('EditorModel (spec-v2 §11.2-§11.4)', () {
    test(
      'opening sends OpenSound and shows what SoundOpened reports',
      () async {
        final env = _Env();
        await env.start();
        expect(env.editor.isOpen, isFalse);
        await env.editor.open(path: nightBass);
        await pumpEventQueue();

        final sent = env.backend.sentMessages.lastWhere(
          (m) => m.hasOpenSound(),
        );
        expect(sent.openSound.path, nightBass);
        expect(sent.openSound.name, 'Night Bass 2');
        expect(sent.openSound.sourcePath, nightBass);
        expect(env.editor.isOpen, isTrue);
        expect(env.editor.name, 'Night Bass 2');
        expect(env.editor.sourcePath, nightBass);
        expect(env.editor.edited, isFalse);
        expect(env.editor.value('lpfMode')!.text, '24dB');
        expect(env.editor.hidden, contains('modulator1.transpose'));
        expect(env.editor.optionsFor('osc1.type'), hasLength(12));
      },
    );

    test('an edit sends Edit and shows the SoundChanged values', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      final s = settingNamed('defaultParams.lpfResonance')!;

      await env.editor.setValue(s.name, numberValue(storedNumber(s, 30)));
      final edit = env.edits.single;
      expect(edit.drag, isFalse);
      expect(edit.seq.toInt(), 1);
      expect(edit.settings.single.name, s.name);
      await pumpEventQueue();
      expect(shownNumber(s, env.editor.value(s.name)!.number.toInt()), 30);
      expect(env.editor.edited, isTrue);

      await env.editor.setValue(s.name, numberValue(storedNumber(s, 31)));
      expect(env.edits.last.seq.toInt(), 2);
    });

    test('hidden Settings follow SoundChanged', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      expect(env.editor.hidden, isNot(contains('defaultParams.lpfFrequency')));
      await env.editor.setValue('lpfMode', pb.Value(text: 'Off'));
      await pumpEventQueue();
      expect(env.editor.hidden['defaultParams.lpfFrequency'], isNotEmpty);
    });

    test('a refused edit shows its error in the status line', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      await env.editor.setValue('modulator1.transpose', numberValue(3));
      await pumpEventQueue();
      expect(env.model.statusMessage, contains('modulator1.transpose'));
    });

    test('the keyboard plays the editor on channel 0 (spec-v2 §5.2)', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      await env.editor.playNote(45, on: true, velocity: 92);
      final note = env.backend.sentMessages.lastWhere((m) => m.hasNote()).note;
      expect(note.channel, 0);
      expect(note.note, 45);
      expect(note.on, isTrue);
      expect(env.editor.lastNote, 45);
      expect(env.editor.lastVelocity, 92);
    });

    test('closing sends CloseSound and clears the sound', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      await env.editor.close();
      expect(env.backend.sentMessages.last.hasCloseSound(), isTrue);
      expect(env.editor.isOpen, isFalse);
    });

    test(
      'after an Engine restart the sound opens again (spec-v2 §5.7)',
      () async {
        final env = _Env();
        await env.start();
        await env.editor.open(path: nightBass);
        await pumpEventQueue();
        await env.backend.simulateFreeze();
        await pumpEventQueue();
        expect(env.backend.editor.isOpen, isTrue);
        expect(env.editor.isOpen, isTrue);
        expect(env.editor.name, 'Night Bass 2');
      },
    );

    test('drags are sent at most 60 a second, combining the ones between', () {
      fakeAsync((async) {
        final backend = _TimedBackend(() => async.elapsed);
        final env = _Env(using: backend);
        env.start();
        async.flushMicrotasks();
        env.editor.open(path: nightBass);
        async.flushMicrotasks();
        final s = settingNamed('defaultParams.lpfFrequency')!;

        // 102 drag steps, 1 ms apart. The timed sends go out at 0, 16.667,
        // ... 100.002 ms, and the drag ends at 102 ms, 2 ms after the last.
        for (var i = 0; i < 102; i++) {
          env.editor.dragValue(s.name, numberValue(storedNumber(s, i % 50)));
          async.elapse(const Duration(milliseconds: 1));
        }
        env.editor.endDrag();
        async.elapse(const Duration(milliseconds: 50));

        final drags = env.edits.where((e) => e.drag).toList();
        // Every drag edit, the one after the drag ends too, waits a 60th of a
        // second after the one before.
        final sentAt = backend.dragSentAt;
        expect(sentAt.length, drags.length);
        for (var i = 1; i < sentAt.length; i++) {
          expect(
            sentAt[i] - sentAt[i - 1],
            greaterThanOrEqualTo(kDragInterval),
            reason: 'drag edit $i',
          );
        }
        // 102 ms at 60 a second is 7 sends and the last value's, never one
        // per step.
        expect(drags.length, 8);
        // The last value always goes out.
        final last = drags.last.settings.single.value.number.toInt();
        expect(shownNumber(s, last), 101 % 50);
        // Each send is the newest value, so no two in a row are the same.
        final sentShown = [
          for (final d in drags)
            shownNumber(s, d.settings.single.value.number.toInt()),
        ];
        for (var i = 1; i < sentShown.length; i++) {
          expect(sentShown[i], isNot(sentShown[i - 1]));
        }
        env.model.dispose();
      });
    });

    test('a drag value still waiting goes to its own sound, not the next '
        'one opened', () {
      fakeAsync((async) {
        final env = _Env();
        env.start();
        async.flushMicrotasks();
        env.editor.open(path: nightBass);
        async.flushMicrotasks();
        final s = settingNamed('defaultParams.lpfFrequency')!;
        env.editor.dragValue(s.name, numberValue(storedNumber(s, 10)));
        async.elapse(const Duration(milliseconds: 2));
        env.editor.dragValue(s.name, numberValue(storedNumber(s, 30)));
        env.editor.endDrag();
        env.editor.open(path: 'SYNTHS/001 Sync Bass.XML');
        async.elapse(const Duration(milliseconds: 50));

        final sent = env.backend.sentMessages;
        final secondOpen = sent.lastIndexWhere((m) => m.hasOpenSound());
        expect(sent.skip(secondOpen + 1).where((m) => m.hasEdit()), isEmpty);
        final drags = sent.where((m) => m.hasEdit()).toList();
        expect(
          shownNumber(s, drags.last.edit.settings.single.value.number.toInt()),
          30,
        );
        env.model.dispose();
      });
    });

    test('the bar follows a drag before the Engine answers', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      final s = settingNamed('defaultParams.lpfFrequency')!;
      env.editor.dragValue(s.name, numberValue(storedNumber(s, 40)));
      expect(shownNumber(s, env.editor.value(s.name)!.number.toInt()), 40);
      env.editor.endDrag();
      await pumpEventQueue();
      expect(shownNumber(s, env.editor.value(s.name)!.number.toInt()), 40);
      env.model.dispose();
    });
  });

  group('the editor channel (spec-v2 §5.2)', () {
    test('the menu offers Auto and the channels with no Binding', () async {
      final env = _Env(
        bindings: {1: 'SYNTHS/165 Acid Arp.XML', 16: 'KITS/003 TR-909.XML'},
      );
      await env.start();
      final choices = env.model.editorChannelChoices;
      expect(choices.first, 0);
      expect(choices, isNot(contains(1)));
      expect(choices, isNot(contains(16)));
      expect(choices, contains(15));
    });

    test('a channel choice sends the whole Setup with it', () async {
      final env = _Env(bindings: {1: 'SYNTHS/165 Acid Arp.XML'});
      await env.start();
      await env.model.setEditorChannel(5);
      await pumpEventQueue();
      expect(env.setups.last.editorChannel, 5);
      expect(env.setups.last.bindings.single.channel, 1);
      expect(env.model.editorChannel, 5);
      expect(env.model.editorChannelApplied, 5);
    });

    test("binding the editor's channel moves the editor to Auto", () async {
      final env = _Env(editorChannel: 5);
      await env.start();
      await env.model.setBinding(5, 'SYNTHS/165 Acid Arp.XML');
      await pumpEventQueue();
      expect(env.model.editorChannel, 0);
      final last = env.setups.last;
      expect(last.editorChannel, 0);
      // The GUI never sends a clash.
      for (final s in env.setups) {
        expect(
          s.bindings.map((b) => b.channel),
          isNot(contains(s.editorChannel == 0 ? -1 : s.editorChannel)),
        );
      }
    });

    test('a bound channel is refused as the editor channel', () async {
      final env = _Env(bindings: {3: 'SYNTHS/165 Acid Arp.XML'});
      await env.start();
      final before = env.setups.length;
      await env.model.setEditorChannel(3);
      expect(env.model.editorChannel, 0);
      expect(env.setups.length, before);
    });

    test('Auto with an empty Setup plays from every channel', () async {
      final env = _Env();
      await env.start();
      await env.model.setEditorChannel(0);
      await pumpEventQueue();
      expect(env.model.editorAllChannels, isTrue);
      expect(env.model.editorChannelApplied, 16);
    });

    test('with all 16 channels bound the editor plays from the keyboard only, '
        'on channel 0', () async {
      final env = _Env(
        bindings: {for (var c = 1; c <= 16; c++) c: 'SYNTHS/165 Acid Arp.XML'},
      );
      await env.start();
      await pumpEventQueue();
      expect(env.model.editorChannelChoices, [0]);
      expect(env.model.editorChannelApplied, 0);
      expect(env.model.editorKeyboardOnly, isTrue);
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      await env.editor.playNote(60, on: true);
      final note = env.backend.sentMessages.lastWhere((m) => m.hasNote()).note;
      expect(note.channel, 0);
      await pumpEventQueue();
      expect(env.model.lastError, isNull);
    });

    test('"keyboard only" follows SetupApplied.editor_channel, not the '
        'count of Bindings', () async {
      final env = _Env(bindings: {1: 'SYNTHS/165 Acid Arp.XML'});
      env.backend.editorChannelOverride = 0;
      await env.start();
      await pumpEventQueue();
      expect(env.model.editorChannelApplied, 0);
      expect(env.model.editorKeyboardOnly, isTrue);

      final full = _Env(
        bindings: {for (var c = 1; c <= 16; c++) c: 'SYNTHS/165 Acid Arp.XML'},
      );
      full.backend.editorChannelOverride = 5;
      await full.start();
      await pumpEventQueue();
      expect(full.model.editorChannelApplied, 5);
      expect(full.model.editorKeyboardOnly, isFalse);
    });

    test('the editor channel is kept in state.json', () async {
      final doc = AppDocumentState.fromJson(
        const AppDocumentState(editorChannel: 7).toJson(),
      )!;
      expect(doc.editorChannel, 7);
      expect(
        AppDocumentState.fromJson(const <String, dynamic>{})!.editorChannel,
        0,
      );
    });
  });

  group('a sound the Engine drops after a live Piece (#228)', () {
    _Env liveEnv() => _Env(
      using: FakeBackend(
        capabilities: [...editorCapabilities, Capabilities.playLive],
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      ),
    );

    Future<_Env> openedThenPiece(String error) async {
      final env = liveEnv();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      await env.editor.setValue('lpfMode', pb.Value(text: 'Off'));
      await pumpEventQueue();
      env.backend.reloadFailsAfterPiece = error;
      await env.backend.playPiece(pb.Recipe());
      await pumpEventQueue();
      return env;
    }

    test('a failed reload clears the sound and shows the error', () async {
      final env = await openedThenPiece('out of memory');
      final generation = env.editor.soundGeneration;
      expect(env.editor.isOpen, isTrue);
      expect(env.editor.recovery, isNotNull);

      await env.backend.stopPiece();
      await pumpEventQueue();

      expect(env.editor.isOpen, isFalse);
      expect(env.editor.opening, isFalse);
      expect(env.editor.name, isEmpty);
      expect(env.editor.canUndo, isFalse);
      expect(env.editor.soundGeneration, greaterThan(generation));
      expect(env.model.statusMessage, contains('Night Bass 2'));
      expect(env.model.statusMessage, contains('out of memory'));
    });

    test('a failed reload names the recovery copy, which a restart doesn\'t '
        'open again', () async {
      final env = await openedThenPiece('out of memory');
      expect(env.model.recoveryFiles.read(), isNotNull);
      await env.backend.stopPiece();
      await pumpEventQueue();
      expect(env.editor.recovery, isNull);
      // The last copy stays on disk, so its edits can be found.
      expect(env.model.recoveryFiles.read(), isNotNull);
      expect(env.model.statusMessage, contains(env.model.recoveryFiles.path));

      await env.backend.simulateFreeze();
      await pumpEventQueue();
      expect(env.backend.editor.isOpen, isFalse);
      expect(env.editor.isOpen, isFalse);
    });

    test(
      'a user open sent before the reload fails still opens its sound',
      () async {
        final env = await openedThenPiece('out of memory');
        // StopPiece and OpenSound both go before either answer arrives: the
        // reload's failure comes first, while the open waits.
        final stop = env.backend.stopPiece();
        final open = env.editor.open(path: 'SYNTHS/FM Bell.XML');
        await stop;
        await open;
        await pumpEventQueue();
        expect(env.editor.isOpen, isTrue);
        expect(env.editor.name, 'FM Bell');
        expect(env.editor.canUndo, isFalse);
      },
    );

    test(
      'a user open waiting when the reload fails ends when it fails',
      () async {
        final env = await openedThenPiece('out of memory');
        env.backend.editor.failOpens.add('not a Synth');
        final stop = env.backend.stopPiece();
        final open = env.editor.open(path: 'SYNTHS/FM Bell.XML');
        await stop;
        await open;
        await pumpEventQueue();
        expect(env.editor.isOpen, isFalse);
        expect(env.editor.opening, isFalse);
        expect(env.model.statusMessage, contains('not a Synth'));
      },
    );

    test('a failed user open keeps the sound open before', () async {
      final env = liveEnv();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      final generation = env.editor.soundGeneration;
      env.backend.editor.failOpens.add('not a Synth');
      await env.editor.open(path: 'SYNTHS/FM Bell.XML');
      await pumpEventQueue();
      expect(env.editor.isOpen, isTrue);
      expect(env.editor.opening, isFalse);
      expect(env.editor.name, 'Night Bass 2');
      expect(env.editor.soundGeneration, generation);
      expect(env.model.statusMessage, contains("Couldn't open FM Bell"));
      expect(env.model.statusMessage, contains('not a Synth'));
    });

    test('the open waiting when the reload fails keeps its Binding', () async {
      final env = await openedThenPiece('out of memory');
      const bell = 'SYNTHS/FM Bell.XML';
      // The reload's failure comes first and names Night Bass 2: it isn't the
      // open's reply, so the open (and the pad it came from) still waits.
      final stop = env.backend.stopPiece();
      final open = env.editor.open(
        path: bell,
        fromBinding: const BindingOrigin(3, bell),
      );
      await stop;
      await open;
      await pumpEventQueue();
      expect(env.editor.name, 'FM Bell');
      expect(env.editor.fromBinding?.channel, 3);
    });

    test('two opens that fail keep the sound open before', () async {
      final env = liveEnv();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      env.backend.editor.failOpens.addAll(['not a Synth', 'no such file']);
      final a = env.editor.open(path: 'SYNTHS/FM Bell.XML');
      final b = env.editor.open(path: 'SYNTHS/Acid Lead.XML');
      await a;
      await b;
      await pumpEventQueue();
      expect(env.editor.isOpen, isTrue);
      expect(env.editor.opening, isFalse);
      expect(env.editor.name, 'Night Bass 2');
      expect(env.model.statusMessage, contains("Couldn't open Acid Lead"));
    });

    test('of two opens, the first failing, the second opens', () async {
      final env = liveEnv();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      env.backend.editor.failOpens.add('not a Synth');
      final a = env.editor.open(path: 'SYNTHS/FM Bell.XML');
      final b = env.editor.open(
        path: 'SYNTHS/Acid Lead.XML',
        fromBinding: const BindingOrigin(5, 'SYNTHS/Acid Lead.XML'),
      );
      await a;
      await b;
      await pumpEventQueue();
      expect(env.editor.opening, isFalse);
      expect(env.editor.name, 'Acid Lead');
      expect(env.editor.fromBinding?.channel, 5);
    });

    test('a reload that works sends nothing, and the sound stays', () async {
      final env = liveEnv();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      await env.backend.playPiece(pb.Recipe());
      await env.backend.stopPiece();
      await pumpEventQueue();
      expect(env.editor.isOpen, isTrue);
      expect(env.editor.name, 'Night Bass 2');
    });
  });

  group('opens and edits that cross (E62)', () {
    _Env liveEnv() => _Env(
      using: FakeBackend(
        capabilities: [...editorCapabilities, Capabilities.playLive],
        stepDelay: Duration.zero,
        restartDelay: Duration.zero,
      ),
    );

    test('an open of the same file sent before the reload fails opens it, '
        'with its Binding', () async {
      final env = liveEnv();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      env.backend.reloadFailsAfterPiece = 'out of memory';
      await env.backend.playPiece(pb.Recipe());
      await pumpEventQueue();
      // The reload's failure names Night Bass 2, as the open does: only its
      // engine_initiated tells it apart from the open's reply.
      final stop = env.backend.stopPiece();
      final open = env.editor.open(
        path: nightBass,
        fromBinding: const BindingOrigin(3, nightBass),
      );
      await stop;
      await open;
      await pumpEventQueue();
      expect(env.editor.isOpen, isTrue);
      expect(env.editor.opening, isFalse);
      expect(env.editor.name, 'Night Bass 2');
      expect(env.editor.fromBinding?.channel, 3);
      expect(env.model.statusMessage, isNot(contains("Couldn't open")));
    });

    test('an Engine-initiated failure with no sound open opens nothing and '
        'leaves an open waiting', () async {
      final env = liveEnv();
      await env.start();
      final open = env.editor.open(path: nightBass);
      env.editor.handleEvent(
        pb.FromEngine(
          soundOpened: pb.SoundOpened(
            ok: false,
            engineInitiated: true,
            name: 'Night Bass 2',
            sourcePath: nightBass,
            error: "it didn't load again after the Piece: out of memory",
          ),
        ),
      );
      expect(env.editor.opening, isTrue);
      await open;
      await pumpEventQueue();
      expect(env.editor.isOpen, isTrue);
      expect(env.editor.name, 'Night Bass 2');
    });

    test('edits while a sound opens are refused: none goes out', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      final sent = env.edits.length;
      final open = env.editor.open(path: 'SYNTHS/FM Bell.XML');
      expect(env.editor.opening, isTrue);
      // All before the open's reply can land.
      final edits = [
        env.editor.setValue('lpfMode', pb.Value(text: 'Off')),
        env.editor.applyEdit(
          pb.Edit(
            settings: [
              pb.SettingValue(
                name: 'lpfMode',
                value: pb.Value(text: 'Off'),
              ),
            ],
          ),
        ),
        env.editor.setCablePolarity(
          cableKey('lfo1', 'defaultParams.volume'),
          'unipolar',
        ),
      ];
      env.editor.dragValue('lpfMode', pb.Value(text: '12dB'));
      env.editor.endDrag();
      expect(env.editor.opening, isTrue);
      await Future.wait(edits);
      expect(env.edits, hasLength(sent));
      await open;
      await pumpEventQueue();
      expect(env.edits, hasLength(sent));
      expect(env.editor.name, 'FM Bell');
      expect(env.editor.canUndo, isFalse);
      expect(env.editor.edited, isFalse);
    });

    test(
      'a SoundChanged with a seq from before the open makes no undo step',
      () async {
        final env = _Env();
        await env.start();
        await env.editor.open(path: nightBass);
        await pumpEventQueue();
        await env.editor.setValue('lpfMode', pb.Value(text: 'Off'));
        await pumpEventQueue();
        final staleSeq = env.editor.editSeq;
        await env.editor.open(path: 'SYNTHS/FM Bell.XML');
        await pumpEventQueue();
        expect(env.editor.canUndo, isFalse);
        env.editor.handleEvent(
          pb.FromEngine(
            soundChanged: pb.SoundChanged(
              seq: Int64(staleSeq),
              changes: [
                pb.SettingChange(
                  name: 'lpfMode',
                  oldValue: pb.Value(text: '24dB'),
                  newValue: pb.Value(text: '12dB'),
                ),
              ],
            ),
          ),
        );
        expect(env.editor.value('lpfMode')!.text, '12dB');
        expect(env.editor.canUndo, isFalse);
        expect(env.editor.edited, isFalse);
      },
    );

    test(
      'of two opens back to back, the second keeps its place: an edit '
      'after the first reply sends nothing, and it keeps its Binding',
      () async {
        final env = _Env();
        await env.start();
        await env.editor.open(path: nightBass);
        await pumpEventQueue();
        final sent = env.edits.length;
        const acid = 'SYNTHS/Acid Lead.XML';
        final a = env.editor.open(
          path: 'SYNTHS/FM Bell.XML',
          // Runs once FM Bell has opened, while Acid Lead's open still waits.
          onOpened: () {
            expect(env.editor.opening, isTrue);
            unawaited(env.editor.setValue('lpfMode', pb.Value(text: 'Off')));
          },
        );
        final b = env.editor.open(
          path: acid,
          fromBinding: const BindingOrigin(5, acid),
        );
        await a;
        await b;
        await pumpEventQueue();
        expect(env.edits, hasLength(sent));
        expect(env.editor.opening, isFalse);
        expect(env.editor.name, 'Acid Lead');
        expect(env.editor.fromBinding?.channel, 5);
        expect(env.editor.canUndo, isFalse);
        expect(env.editor.edited, isFalse);
      },
    );

    test('a close while an open waits: nothing ends up open', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      final open = env.editor.open(path: 'SYNTHS/FM Bell.XML');
      final close = env.editor.close();
      expect(env.editor.opening, isFalse);
      await open;
      await close;
      await pumpEventQueue();
      expect(env.backend.editor.isOpen, isFalse);
      expect(env.editor.isOpen, isFalse);
      expect(env.editor.opening, isFalse);
      expect(env.editor.recovery, isNull);
    });

    test('an open after a close that crossed an open opens', () async {
      final env = _Env();
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      final a = env.editor.open(path: 'SYNTHS/FM Bell.XML');
      final close = env.editor.close();
      const acid = 'SYNTHS/Acid Lead.XML';
      final b = env.editor.open(
        path: acid,
        fromBinding: const BindingOrigin(5, acid),
      );
      await a;
      await close;
      await b;
      await pumpEventQueue();
      expect(env.editor.isOpen, isTrue);
      expect(env.editor.name, 'Acid Lead');
      expect(env.editor.fromBinding?.channel, 5);
    });

    test('an open that isn\'t sent doesn\'t wait', () async {
      final env = _Env();
      // Not started: the Backend isn't running.
      await env.editor.open(path: nightBass);
      expect(env.editor.opening, isFalse);
    });

    test('an open whose send fails doesn\'t wait', () async {
      final env = _Env(using: _FailingOpenBackend());
      await env.start();
      await env.editor.open(path: nightBass);
      await pumpEventQueue();
      expect(env.editor.opening, isFalse);
      expect(env.model.statusMessage, contains('socket closed'));
    });
  });
}
