import 'dart:convert';
import 'dart:io';

import 'package:deluge_engine_gui/model/own_files.dart';
import 'package:deluge_engine_gui/model/recovery_copy.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:path/path.dart' as p;

/// Metadata for a saved Piece Render, persisted inside `state.json` (spec §6.5, §7.3).
class RenderRecord {
  const RenderRecord({
    required this.id,
    required this.wavPath,
    required this.genreId,
    required this.seed,
    required this.durationS,
    required this.peakVoices,
    required this.kept,
    required this.createdAt,
  });

  final String id;
  final String wavPath;
  final String genreId;
  final int seed;
  final double durationS;
  final int peakVoices;
  final bool kept;
  final DateTime createdAt;

  RenderRecord copyWith({bool? kept}) => RenderRecord(
        id: id,
        wavPath: wavPath,
        genreId: genreId,
        seed: seed,
        durationS: durationS,
        peakVoices: peakVoices,
        kept: kept ?? this.kept,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'wavPath': wavPath,
        'genreId': genreId,
        'seed': seed,
        'durationS': durationS,
        'peakVoices': peakVoices,
        'kept': kept,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  static RenderRecord? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final id = raw['id'];
    final wavPath = raw['wavPath'];
    final genreId = raw['genreId'];
    final seed = raw['seed'];
    final durationS = raw['durationS'];
    final peakVoices = raw['peakVoices'];
    final kept = raw['kept'];
    final createdAtStr = raw['createdAt'];
    if (id is! String ||
        wavPath is! String ||
        genreId is! String ||
        seed is! num ||
        durationS is! num ||
        peakVoices is! num ||
        kept is! bool ||
        createdAtStr is! String) {
      return null;
    }
    final createdAt = DateTime.tryParse(createdAtStr);
    if (createdAt == null) return null;
    return RenderRecord(
      id: id,
      wavPath: wavPath,
      genreId: genreId,
      seed: seed.toInt(),
      durationS: durationS.toDouble(),
      peakVoices: peakVoices.toInt(),
      kept: kept,
      createdAt: createdAt,
    );
  }
}

/// Persistent GUI documents stored in `state.json` (spec §7.3).
class AppDocumentState {
  const AppDocumentState({
    this.cardFolder,
    this.setupBindings = const {},
    this.fxSong,
    this.editorChannel = 0,
    this.genreId,
    this.seed = 12345,
    this.lengthSeconds = 60,
    this.picks = const {},
    this.xmlPicks = const {},
    this.autoRender = true,
    this.audioOutput = '',
    this.midiInputs = const [],
    this.delugePort = '',
    this.voiceWarningThreshold,
    this.renders = const [],
    this.slotAId,
    this.slotBId,
    this._ownFiles,
    this.editorRecovery,
  });

  static const int currentSchemaVersion = 1;

  final String? cardFolder;
  final Map<int, String> setupBindings;

  /// The Setup's FX song (spec §5.1), a card path; null for None.
  final String? fxSong;

  /// The editor channel (spec-v2 §5.2): 0 Auto, 1..16 a channel.
  final int editorChannel;

  final String? genreId;
  final int seed;
  final int lengthSeconds;
  final Map<String, String> picks;

  /// The XML of each XML pick in [picks], by its token (spec-v2 §9).
  final Map<String, pb.SoundPickXml> xmlPicks;
  final bool autoRender;
  final String audioOutput;
  final List<String> midiInputs;

  /// The MIDI port Send to Deluge uses (spec-v2 §7.1): '' for Auto.
  final String delugePort;

  /// Optional voice count threshold (null by default per spec §8, G6).
  final int? voiceWarningThreshold;

  final List<RenderRecord> renders;
  final String? slotAId;
  final String? slotBId;

  /// The files the app saved, per card folder (spec-v2 §6.2).
  OwnFiles get ownFiles => _ownFiles ?? OwnFiles();
  final OwnFiles? _ownFiles;
  /// The Editor sound beside its recovery copy (spec-v2 §11.8), or null
  /// when no sound is open.
  final EditorRecovery? editorRecovery;

  Map<String, dynamic> toJson() => {
        'version': currentSchemaVersion,
        'cardFolder': cardFolder,
        'setupBindings': {
          for (final e in setupBindings.entries) '${e.key}': e.value,
        },
        'setupFxSong': fxSong,
        'setupEditorChannel': editorChannel,
        'piece': {
          'genreId': genreId,
          'seed': seed,
          'lengthSeconds': lengthSeconds,
          'picks': picks,
          'xmlPicks': {
            for (final e in xmlPicks.entries)
              e.key: {'name': e.value.name, 'xml': e.value.xml},
          },
          'autoRender': autoRender,
        },
        'devices': {
          'audioOutput': audioOutput,
          'midiInputs': midiInputs,
          'delugePort': delugePort,
        },
        'settings': {
          'voiceWarningThreshold': voiceWarningThreshold,
        },
        'renders': [for (final r in renders) r.toJson()],
        'slotAId': slotAId,
        'slotBId': slotBId,
        'ownFiles': ownFiles.toJson(),
        'editor': editorRecovery?.toJson(),
      };

  static AppDocumentState? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final cardFolder = raw['cardFolder'] is String ? raw['cardFolder'] as String : null;

    final bindings = <int, String>{};
    final rawBindings = raw['setupBindings'];
    if (rawBindings is Map) {
      for (final e in rawBindings.entries) {
        final ch = int.tryParse('${e.key}');
        final path = e.value;
        if (ch != null && ch >= 1 && ch <= 16 && path is String && path.isNotEmpty) {
          bindings[ch] = path;
        }
      }
    }

    final rawFxSong = raw['setupFxSong'];
    final fxSong = rawFxSong is String && rawFxSong.isNotEmpty ? rawFxSong : null;

    final rawEditor = raw['setupEditorChannel'];
    final editorChannel = rawEditor is int && rawEditor >= 0 && rawEditor <= 16
        ? rawEditor
        : 0;

    final piece = raw['piece'] is Map<String, dynamic>
        ? raw['piece'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final genreId = piece['genreId'] is String ? piece['genreId'] as String : null;
    final seed = piece['seed'] is num ? (piece['seed'] as num).toInt() : 12345;
    final lengthSeconds =
        piece['lengthSeconds'] is num ? (piece['lengthSeconds'] as num).toInt() : 60;
    final autoRender = piece['autoRender'] is bool ? piece['autoRender'] as bool : true;
    final picks = <String, String>{};
    if (piece['picks'] is Map) {
      for (final e in (piece['picks'] as Map).entries) {
        if (e.key is String && e.value is String) {
          picks[e.key as String] = e.value as String;
        }
      }
    }
    final xmlPicks = <String, pb.SoundPickXml>{};
    if (piece['xmlPicks'] is Map) {
      for (final e in (piece['xmlPicks'] as Map).entries) {
        final v = e.value;
        if (e.key is String &&
            v is Map &&
            v['name'] is String &&
            v['xml'] is String) {
          xmlPicks[e.key as String] = pb.SoundPickXml(
            name: v['name'] as String,
            xml: v['xml'] as String,
          );
        }
      }
    }

    final devices = raw['devices'] is Map<String, dynamic>
        ? raw['devices'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final audioOutput =
        devices['audioOutput'] is String ? devices['audioOutput'] as String : '';
    final midiInputs = <String>[
      if (devices['midiInputs'] is List)
        for (final item in devices['midiInputs'] as List)
          if (item is String) item,
    ];

    final delugePort =
        devices['delugePort'] is String ? devices['delugePort'] as String : '';

    final settings = raw['settings'] is Map<String, dynamic>
        ? raw['settings'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final voiceWarningThreshold = settings['voiceWarningThreshold'] is num
        ? (settings['voiceWarningThreshold'] as num).toInt()
        : null;

    final renders = <RenderRecord>[];
    if (raw['renders'] is List) {
      for (final item in raw['renders'] as List) {
        final parsed = RenderRecord.fromJson(item);
        if (parsed != null) renders.add(parsed);
      }
    }

    final slotAId = raw['slotAId'] is String ? raw['slotAId'] as String : null;
    final slotBId = raw['slotBId'] is String ? raw['slotBId'] as String : null;

    return AppDocumentState(
      cardFolder: cardFolder,
      setupBindings: bindings,
      fxSong: fxSong,
      editorChannel: editorChannel,
      genreId: genreId,
      seed: seed,
      lengthSeconds: lengthSeconds,
      picks: picks,
      xmlPicks: xmlPicks,
      autoRender: autoRender,
      audioOutput: audioOutput,
      midiInputs: midiInputs,
      delugePort: delugePort,
      voiceWarningThreshold: voiceWarningThreshold,
      renders: renders,
      slotAId: slotAId,
      slotBId: slotBId,
      ownFiles: OwnFiles.fromJson(raw['ownFiles']),
      editorRecovery: EditorRecovery.fromJson(raw['editor']),
    );
  }
}

/// Persistence interface for `state.json` (spec §7.3).
abstract class StateStore {
  Future<AppDocumentState?> load();
  Future<void> save(AppDocumentState state);
}

/// Atomic JSON file store targeting `~/Library/Application Support/deluge-engine/state.json`
/// on macOS (spec §7.3), with portable fallbacks on Linux and Windows.
class FileStateStore implements StateStore {
  FileStateStore([String? path]) : filePath = path ?? defaultStatePath();

  final String filePath;
  Future<void> _pendingSave = Future<void>.value();
  int _writeSequence = 0;

  static String defaultStatePath() {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    if (Platform.isMacOS) {
      return p.join(
        home,
        'Library',
        'Application Support',
        'deluge-engine',
        'state.json',
      );
    }
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'] ?? home;
      return p.join(appData, 'deluge-engine', 'state.json');
    }
    final xdg =
        Platform.environment['XDG_DATA_HOME'] ?? p.join(home, '.local', 'share');
    return p.join(xdg, 'deluge-engine', 'state.json');
  }

  @override
  Future<AppDocumentState?> load() async {
    final file = File(filePath);
    if (!file.existsSync()) return null;
    try {
      final raw = await file.readAsString();
      return AppDocumentState.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(AppDocumentState state) {
    final next = _pendingSave.catchError((Object _) {}).then(
          (_) => _writeAtomically(state),
        );
    _pendingSave = next;
    return next;
  }

  Future<void> _writeAtomically(AppDocumentState state) async {
    final file = File(filePath);
    await file.parent.create(recursive: true);
    final tmp = File('$filePath.$pid.${++_writeSequence}.tmp');
    final encoded = const JsonEncoder.withIndent('  ').convert(state.toJson());
    try {
      await tmp.writeAsString('$encoded\n', flush: true);
      await tmp.rename(filePath);
    } catch (_) {
      if (tmp.existsSync()) {
        try {
          tmp.deleteSync();
        } catch (_) {}
      }
      rethrow;
    }
  }
}

/// In-memory [StateStore] for unit and widget tests.
class MemoryStateStore implements StateStore {
  MemoryStateStore({AppDocumentState? initial}) : saved = initial;

  AppDocumentState? saved;

  @override
  Future<AppDocumentState?> load() async => saved;

  @override
  Future<void> save(AppDocumentState state) async {
    saved = state;
  }
}
