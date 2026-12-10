import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';

/// The fake saves as the Engine will (spec-v2 §6.1, E45): the path checks,
/// `exists` without overwrite, then `SoundSaved` and a `Catalog` with the
/// new file.
void main() {
  late FakeBackend backend;
  late List<pb.FromEngine> got;

  setUp(() async {
    backend = FakeBackend(
      capabilities: const [
        Capabilities.editor,
        Capabilities.save,
        Capabilities.playLive,
      ],
      stepDelay: Duration.zero,
    );
    got = [];
    backend.events.listen(got.add);
    await backend.start();
    await backend.setCard('/cards/test');
    await pumpEventQueue();
    await backend.openSound(
      pb.OpenSound(
        path: 'SYNTHS/000 Rich Saw Bass.XML',
        name: '000 Rich Saw Bass',
        sourcePath: 'SYNTHS/000 Rich Saw Bass.XML',
      ),
    );
    await pumpEventQueue();
    got.clear();
  });

  tearDown(() => backend.dispose());

  List<pb.SoundSaved> saved() => [
    for (final m in got)
      if (m.hasSoundSaved()) m.soundSaved,
  ];
  List<pb.Catalog> catalogs() => [
    for (final m in got)
      if (m.hasCatalog()) m.catalog,
  ];

  test('a new file: SoundSaved, then a Catalog that lists it', () async {
    await backend.saveSound(path: 'SYNTHS/MINE/My Bass.XML');
    await pumpEventQueue();
    expect(got.first.hasSoundSaved(), isTrue);
    expect(saved().single.ok, isTrue);
    expect(saved().single.path, 'SYNTHS/MINE/My Bass.XML');
    final entry = catalogs().single.synths.where(
      (s) => s.path == 'SYNTHS/MINE/My Bass.XML',
    );
    expect(entry.single.name, 'My Bass');
  });

  test('an existing file without overwrite: exists, nothing written', () async {
    await backend.saveSound(path: 'synths/000 rich saw bass.xml');
    await pumpEventQueue();
    expect(saved().single.ok, isFalse);
    expect(saved().single.error, 'exists');
    expect(catalogs(), isEmpty);
  });

  test('an existing file with overwrite: saved, listed once', () async {
    await backend.saveSound(
      path: 'SYNTHS/000 Rich Saw Bass.XML',
      overwrite: true,
    );
    await pumpEventQueue();
    expect(saved().single.ok, isTrue);
    expect(
      catalogs().single.synths.where(
        (s) => s.path == 'SYNTHS/000 Rich Saw Bass.XML',
      ),
      hasLength(1),
    );
  });

  test(
    'a path outside SYNTHS/, without .XML, or with a bad name is refused',
    () async {
      for (final path in const [
        'KITS/A.XML',
        'SYNTHS/A.wav',
        'SYNTHS/../A.XML',
        'SYNTHS/A:B.XML',
      ]) {
        got.clear();
        await backend.saveSound(path: path);
        await pumpEventQueue();
        expect(saved().single.ok, isFalse, reason: path);
        expect(saved().single.error, isNot('exists'), reason: path);
        expect(catalogs(), isEmpty, reason: path);
      }
    },
  );

  List<pb.ErrorReply> errors() => [
    for (final m in got)
      if (m.hasError()) m.error,
  ];

  test('the saved sound takes the file\'s name and path, as serve\'s '
      'does', () async {
    await backend.saveSound(path: 'SYNTHS/My Bass.XML');
    await pumpEventQueue();
    expect(backend.editor.asPick!.name, 'My Bass');
    // A reload after a live Piece names it so (E44).
    backend.reloadFailsAfterPiece = 'out of memory';
    await backend.playPiece(pb.Recipe());
    await backend.stopPiece();
    await pumpEventQueue();
    final dropped = got.lastWhere((m) => m.hasSoundOpened()).soundOpened;
    expect(dropped.ok, isFalse);
    expect(dropped.name, 'My Bass');
    expect(dropped.sourcePath, 'SYNTHS/My Bass.XML');
  });

  test('with no sound open: ErrorReply{save_sound}', () async {
    await backend.closeSound();
    await backend.saveSound(path: 'SYNTHS/New.XML');
    await pumpEventQueue();
    expect(saved(), isEmpty);
    expect(errors().single.command, 'save_sound');
    expect(catalogs(), isEmpty);
  });

  test(
    'while a Piece plays live: ErrorReply{save_sound} (spec-v2 §5.8)',
    () async {
      await backend.playPiece(pb.Recipe());
      await backend.saveSound(path: 'SYNTHS/New.XML');
      await pumpEventQueue();
      expect(saved(), isEmpty);
      expect(errors().single.command, 'save_sound');

      got.clear();
      await backend.stopPiece();
      await backend.saveSound(path: 'SYNTHS/New.XML');
      await pumpEventQueue();
      expect(saved().single.ok, isTrue);
    },
  );
}
