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
      capabilities: const [Capabilities.editor, Capabilities.save],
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

  test('with no sound open: refused', () async {
    await backend.closeSound();
    await backend.saveSound(path: 'SYNTHS/New.XML');
    await pumpEventQueue();
    expect(saved().single.ok, isFalse);
    expect(catalogs(), isEmpty);
  });
}
