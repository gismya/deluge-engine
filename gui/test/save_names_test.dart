import 'package:deluge_engine_gui/model/own_files.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('saveNameError (spec-v2 §6.1 name rules)', () {
    test('a plain name is fine', () {
      expect(saveNameError('My Bass'), isNull);
      expect(saveNameError('Bass (dark) #2'), isNull);
    });

    test('an empty or blank name is refused', () {
      expect(saveNameError(''), isNotNull);
      expect(saveNameError('   '), isNotNull);
    });

    test(r'the characters / \ : * ? " < > | are refused', () {
      for (final c in const ['/', r'\', ':', '*', '?', '"', '<', '>', '|']) {
        expect(saveNameError('A${c}B'), isNotNull, reason: c);
      }
    });

    test('control characters and .. are refused', () {
      expect(saveNameError('A\tB'), isNotNull);
      expect(saveNameError('A\u0001B'), isNotNull);
      expect(saveNameError('..'), isNotNull);
    });

    test('a name starting with a dot is refused (hidden, ._engine- temps)', () {
      expect(saveNameError('.hidden'), isNotNull);
      expect(saveNameError('._engine-save-1'), isNotNull);
    });

    test('the file name, .XML included, has at most 100 characters', () {
      expect(saveNameError('a' * 96), isNull);
      expect(saveNameError('a' * 97), isNotNull);
    });
  });

  group('nextFreeName', () {
    const taken = [
      'SYNTHS/Bass.XML',
      'SYNTHS/bass 2.xml',
      'SYNTHS/AGENT/Lead.XML',
    ];

    test('a free name stays', () {
      expect(nextFreeName('SYNTHS', 'Lead', taken), 'Lead');
    });

    test(
      'a taken name gets " 2", " 3" …, compared without case as FAT does',
      () {
        expect(nextFreeName('SYNTHS', 'Bass', taken), 'Bass 3');
        expect(nextFreeName('SYNTHS', 'BASS', taken), 'BASS 3');
        expect(nextFreeName('SYNTHS/AGENT', 'Lead', taken), 'Lead 2');
      },
    );

    test('a long name is cut so the numbered one still fits', () {
      final long = 'a' * 96;
      final next = nextFreeName('SYNTHS', long, ['SYNTHS/$long.XML']);
      expect(next, '${'a' * 94} 2');
      expect(saveNameError(next), isNull);
    });
  });

  group('saveAsDefault (spec-v2 §11.8)', () {
    final catalog = ['SYNTHS/000 Rich Saw Bass.XML', 'SYNTHS/MINE/My Bass.XML'];

    test("a factory preset: its name in SYNTHS/, numbered as it's taken", () {
      final d = saveAsDefault(
        name: '000 Rich Saw Bass',
        sourcePath: 'SYNTHS/000 Rich Saw Bass.XML',
        sourceIsOwn: false,
        taken: catalog,
      );
      expect(d.folder, 'SYNTHS');
      expect(d.name, '000 Rich Saw Bass 2');
    });

    test("the user's own file: the folder of its file", () {
      final d = saveAsDefault(
        name: 'My Bass',
        sourcePath: 'SYNTHS/MINE/My Bass.XML',
        sourceIsOwn: true,
        taken: catalog,
      );
      expect(d.folder, 'SYNTHS/MINE');
      expect(d.name, 'My Bass 2');
    });

    test('a file in a subfolder that is not own: SYNTHS/', () {
      final d = saveAsDefault(
        name: 'My Bass',
        sourcePath: 'SYNTHS/MINE/My Bass.XML',
        sourceIsOwn: false,
        taken: catalog,
      );
      expect(d.folder, 'SYNTHS');
      expect(d.name, 'My Bass');
    });

    test('an unsaved sound with a name that has a refused character', () {
      final d = saveAsDefault(
        name: 'Bass: dark',
        sourcePath: '',
        sourceIsOwn: false,
        taken: catalog,
      );
      expect(d.folder, 'SYNTHS');
      expect(d.name, 'Bass dark');
    });
  });

  group('checkSaveAs (spec-v2 §6.2)', () {
    final own = OwnFiles()..add('/cards/a', 'SYNTHS/My Bass.XML');
    final taken = [
      'SYNTHS/000 Rich Saw Bass.XML',
      'SYNTHS/000 Rich Saw Bass 2.XML',
      'SYNTHS/My Bass.XML',
    ];
    SaveAsCheck check(String name, {String folder = 'SYNTHS'}) => checkSaveAs(
      folder: folder,
      name: name,
      taken: taken,
      isOwn: (p) => own.contains('/cards/a', p),
    );

    test('a free name saves without overwrite', () {
      final c = check('New Bass');
      expect(c.verdict, SaveAsVerdict.free);
      expect(c.path, 'SYNTHS/New Bass.XML');
    });

    test("a file the app didn't save is refused, with the next free name", () {
      final c = check('000 rich saw bass');
      expect(c.verdict, SaveAsVerdict.notOwn);
      expect(c.suggestion, '000 rich saw bass 3');
    });

    test('an own file asks first', () {
      final c = check('MY BASS');
      expect(c.verdict, SaveAsVerdict.replaceOwn);
      expect(c.path, 'SYNTHS/MY BASS.XML');
    });

    test('a bad name is invalid', () {
      expect(check('a/b').verdict, SaveAsVerdict.invalid);
      expect(check('a/b').message, isNotEmpty);
    });

    test('a folder part ending in a dot or a space is invalid', () {
      expect(isSynthFolder('SYNTHS/MINE'), isTrue);
      expect(isSynthFolder('SYNTHS/MINE.'), isFalse);
      expect(isSynthFolder('SYNTHS/MINE '), isFalse);
      expect(isSynthFolder('SYNTHS/ MINE'), isTrue);
    });

    test('a folder outside SYNTHS/ is invalid', () {
      expect(check('X', folder: 'KITS').verdict, SaveAsVerdict.invalid);
      expect(
        check('X', folder: 'SYNTHS/../KITS').verdict,
        SaveAsVerdict.invalid,
      );
    });
  });

  group('OwnFiles', () {
    test('per card folder, compared without case', () {
      final own = OwnFiles()..add('/cards/a', 'SYNTHS/My Bass.XML');
      expect(own.contains('/cards/a', 'synths/my bass.xml'), isTrue);
      expect(own.contains('/cards/b', 'SYNTHS/My Bass.XML'), isFalse);
      own.add('/cards/a', 'SYNTHS/MY BASS.XML');
      expect(own.toJson()['/cards/a'], hasLength(1));
    });

    test('round-trips through JSON; junk reads as empty', () {
      final own = OwnFiles()
        ..add('/cards/a', 'SYNTHS/My Bass.XML')
        ..add('/cards/b', 'SYNTHS/X/Lead.XML');
      final back = OwnFiles.fromJson(own.toJson());
      expect(back.contains('/cards/a', 'SYNTHS/My Bass.XML'), isTrue);
      expect(back.contains('/cards/b', 'SYNTHS/X/Lead.XML'), isTrue);
      expect(OwnFiles.fromJson('junk').isEmpty, isTrue);
      expect(OwnFiles.fromJson({'/c': 3}).isEmpty, isTrue);
    });
  });
}
