import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter/foundation.dart';

/// How many rolls the roll history keeps, besides "Before rolling" (spec-v2
/// §11.9).
const int kRollHistoryLength = 10;

/// What a roll auditions on the editor: C3 for 1 s (spec-v2 §11.9).
const int kRollAuditionNote = 60;
const Duration kRollAuditionLength = Duration(seconds: 1);

/// The areas of a sound an area roll draws again, in spec-v2 §8.5's order,
/// with the names the menu shows.
const Map<String, String> kRollAreas = {
  'oscillators': 'Oscillators',
  'filter': 'Filter',
  'envelopes': 'Envelopes',
  'modulation': 'Modulation',
  'fx': 'FX',
};

/// The template the GUI offers when a sound wasn't rolled and nothing was
/// rolled yet (spec-v2 §8.5).
const String kBlankTemplate = 'blank';

/// One sound in the roll history (spec-v2 §11.9): a roll, or the sound from
/// before rolling.
class RollEntry {
  RollEntry._({
    required this.label,
    required this.name,
    required this.templateId,
    this.rollNumber,
    this.xml,
    this.sourcePath = '',
    this.edited = false,
  });

  /// What the history shows: `<Template> <Roll number>`, or "Before
  /// rolling".
  final String label;

  /// The template it was rolled from ('' for a sound that wasn't).
  final String templateId;

  /// Its Roll number, null for a sound that wasn't rolled.
  final int? rollNumber;

  /// The sound's name, as `OpenSound` gives it.
  String name;

  /// The sound as it was last seen, or null to open [sourcePath] itself (a
  /// file opened and not edited).
  String? xml;

  /// The card file it came from, empty for a roll not saved.
  String sourcePath;

  /// Whether [xml] holds edits its file doesn't.
  bool edited;

  /// Whether it is "Before rolling", not a roll.
  bool get isBeforeRolling => label == RollEntry.beforeRollingLabel;

  static const String beforeRollingLabel = 'Before rolling';
}

/// A roll asked for and not answered yet.
class PendingRoll {
  const PendingRoll(this.id, this.templateId, this.area, this.generation);

  final String id;
  final String templateId;

  /// The area of an area roll, else null.
  final String? area;

  /// [EditorModel.soundGeneration] when it was asked for: a roll lands only
  /// on the sound it was asked from.
  final int generation;
}

/// Starting sounds (spec-v2 §8, §11.9): the templates the Engine offers,
/// rolls and area rolls, and this session's roll history. It sends `Roll`
/// and takes `Templates`, `RollDone` and `RollFailed`; a roll opens through
/// [EditorModel.open], an area roll edits through [EditorModel.applyEdit].
///
/// Only the newest roll shows: a new `Roll` cancels the one running (the
/// Engine answers it "cancelled"), and a reply is matched by its id, so one
/// for an older roll changes nothing (spec-v2 §10.5).
///
/// [AppModel] owns it and hands it those messages ([handleEvent]).
class StartingSounds extends ChangeNotifier {
  StartingSounds({
    required this.backend,
    required this.editor,
    this.onStatus,
    this.auditionLength = kRollAuditionLength,
  });

  final Backend backend;
  final EditorModel editor;

  /// Shows a line in the status bar (the app's, through [AppModel]).
  final void Function(String message, {bool error})? onStatus;

  final Duration auditionLength;

  bool _disposed = false;
  int _next = 0;

  List<pb.TemplateInfo> _templates = const [];
  PendingRoll? _pending;
  String? _lastTemplate;

  /// The rolls, newest first.
  final List<RollEntry> _history = [];
  RollEntry? _before;

  /// The entry the open sound was opened from, and the editor's
  /// [EditorModel.soundGeneration] it opened as.
  RollEntry? _current;
  int? _currentGeneration;

  Timer? _auditionOff;

  /// The templates from the Engine's last `Templates` (spec-v2 §10.5).
  List<pb.TemplateInfo> get templates => _templates;

  /// Template [id]'s name, or null for one the Engine doesn't offer.
  String? templateName(String id) => _template(id)?.name;

  pb.TemplateInfo? _template(String id) {
    for (final t in _templates) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// The templates whose ranges draw in [area].
  List<pb.TemplateInfo> templatesFor(String area) => [
    for (final t in _templates)
      if (t.areas.contains(area)) t,
  ];

  /// A roll is under way: the newest one asked for.
  bool get rolling => _pending != null;
  PendingRoll? get pending => _pending;

  /// The rolls of this session, newest first, at most [kRollHistoryLength].
  List<RollEntry> get history => List.unmodifiable(_history);

  /// The sound a roll replaced that didn't come from the history, or null.
  RollEntry? get beforeRolling => _before;

  /// The history entry the open sound came from, or null.
  RollEntry? get current => _isCurrent ? _current : null;

  bool get _isCurrent =>
      _current != null &&
      editor.isOpen &&
      editor.soundGeneration == _currentGeneration;

  /// The template of the last roll asked for this session, or null.
  String? get lastTemplate => _lastTemplate;

  /// The template the open sound was rolled from, if the Engine offers it.
  String? get soundTemplate {
    final id = editor.isOpen ? editor.recovery?.template ?? '' : '';
    return _template(id) == null ? null : id;
  }

  /// The template an area roll uses without asking: the one the sound was
  /// rolled from (spec-v2 §8.5). Null: the GUI asks.
  String? get areaTemplate => soundTemplate;

  /// The template the question for an unrolled sound starts on for [area]:
  /// the last used, else Blank (spec-v2 §8.5), among those that roll it.
  String? defaultTemplateFor(String area) {
    final offered = templatesFor(area);
    for (final id in [_lastTemplate, kBlankTemplate]) {
      if (offered.any((t) => t.id == id)) return id;
    }
    return offered.firstOrNull?.id;
  }

  /// The template the Roll number question starts on: the open sound's,
  /// else the last used, else the first.
  String? get defaultRollNumberTemplate {
    for (final id in [soundTemplate, _lastTemplate]) {
      if (id != null && _template(id) != null) return id;
    }
    return _templates.firstOrNull?.id;
  }

  /// Rolls a Starting sound from template [templateId] (spec-v2 §8.3), with
  /// [rollNumber] or one the Engine draws. It opens unsaved, named
  /// `<Template> <Roll number>`, and plays C3 for 1 s. It doesn't ask about
  /// unsaved edits: the history keeps the sound it replaces.
  Future<void> roll(String templateId, {int? rollNumber}) async {
    // The sound it replaces is kept as it is now: an edited one's newest
    // copy comes back before the roll does.
    if (editor.isOpen && editor.edited) unawaited(editor.requestXml());
    await _send(pb.Roll(templateId: templateId, rollNumber: rollNumber));
  }

  /// Rolls area [area] of the open sound again from template [templateId]
  /// (spec-v2 §8.5). The result is one edit, so one undo step.
  Future<void> rollArea(String area, {required String templateId}) async {
    if (!editor.isOpen) return;
    await _send(pb.Roll(templateId: templateId, area: area));
  }

  Future<void> _send(pb.Roll request) async {
    if (_disposed || backend.status != BackendStatus.running) return;
    final id = 'roll-${++_next}';
    request.id = id;
    _lastTemplate = request.templateId;
    _pending = PendingRoll(
      id,
      request.templateId,
      request.hasArea() ? request.area : null,
      editor.soundGeneration,
    );
    notifyListeners();
    try {
      await backend.roll(request);
    } catch (e) {
      if (_disposed || _pending?.id != id) return;
      _pending = null;
      onStatus?.call('Failed to roll: $e', error: true);
      notifyListeners();
    }
  }

  /// Opens history entry [entry]. The sound it replaces, if it came from the
  /// history, keeps its edits there (the caller asks about any other's).
  Future<void> openEntry(RollEntry entry) async {
    _keepCurrent();
    await _open(entry, audition: false);
  }

  /// Whether opening a history entry would lose unsaved edits: the open
  /// sound has some and isn't from the history.
  bool get openingEntryLosesEdits =>
      editor.isOpen && editor.edited && !_isCurrent;

  Future<void> _open(RollEntry entry, {required bool audition}) async {
    final xml = entry.xml;
    void opened() {
      _current = entry;
      _currentGeneration = editor.soundGeneration;
      notifyListeners();
      if (audition) unawaited(_audition());
    }

    if (xml == null) {
      await editor.open(path: entry.sourcePath, onOpened: opened);
    } else {
      await editor.open(
        xml: xml,
        name: entry.name,
        sourcePath: entry.sourcePath,
        template: entry.templateId,
        rollNumber: entry.rollNumber,
        edited: entry.edited,
        onOpened: opened,
      );
    }
  }

  /// C3 on the editor for [auditionLength] (spec-v2 §11.9).
  Future<void> _audition() async {
    _auditionOff?.cancel();
    await editor.playNote(kRollAuditionNote, on: true);
    if (_disposed) return;
    _auditionOff = Timer(auditionLength, () {
      _auditionOff = null;
      if (!_disposed) {
        unawaited(editor.playNote(kRollAuditionNote, on: false));
      }
    });
  }

  /// Keeps the open sound before a roll or a history entry replaces it: in
  /// its own history entry, or as "Before rolling".
  void _keepCurrent() {
    if (!editor.isOpen) return;
    final copy = editor.recoveryFiles.read();
    final r = editor.recovery;
    if (_isCurrent) {
      final entry = _current!;
      entry
        ..name = editor.name
        ..sourcePath = editor.sourcePath
        ..edited = editor.edited
        ..xml = copy ?? (editor.sourcePath.isEmpty ? entry.xml : null);
      return;
    }
    _before = RollEntry._(
      label: RollEntry.beforeRollingLabel,
      name: editor.name,
      templateId: r?.template ?? '',
      rollNumber: r?.rollNumber,
      xml: copy,
      sourcePath: editor.sourcePath,
      edited: editor.edited,
    );
  }

  /// Takes `Templates`, `RollDone` and `RollFailed`.
  void handleEvent(pb.FromEngine msg) {
    if (_disposed) return;
    switch (msg.whichKind()) {
      case pb.FromEngine_Kind.templates:
        _templates = List.unmodifiable(msg.templates.templates);
        notifyListeners();
      case pb.FromEngine_Kind.rollDone:
        final p = _pending;
        if (p == null || msg.rollDone.id != p.id) return;
        _pending = null;
        _onDone(p, msg.rollDone);
        notifyListeners();
      case pb.FromEngine_Kind.rollFailed:
        final p = _pending;
        final f = msg.rollFailed;
        if (p == null || f.id != p.id) return;
        _pending = null;
        if (f.error != 'cancelled') {
          final name = templateName(p.templateId) ?? p.templateId;
          final what = p.area == null
              ? name
              : 'the ${kRollAreas[p.area] ?? p.area} from $name';
          final code = f.freezeCode.isEmpty ? '' : ' (${f.freezeCode})';
          onStatus?.call("Couldn't roll $what$code: ${f.error}", error: true);
        }
        notifyListeners();
      default:
        return;
    }
  }

  void _onDone(PendingRoll p, pb.RollDone done) {
    final name = templateName(done.templateId) ?? done.templateId;
    final area = p.area;
    // Another sound was opened, or one is opening, since it was asked for.
    final moved = editor.soundGeneration != p.generation || editor.opening;
    if (area != null) {
      final areaName = kRollAreas[area] ?? area;
      if (moved || !editor.isOpen) {
        onStatus?.call(
          'The $areaName roll was for a sound no longer open, so it was '
          'dropped',
        );
        return;
      }
      if (!done.hasAreaEdit()) {
        onStatus?.call(
          "Couldn't roll the $areaName: the Engine sent no edit",
          error: true,
        );
        return;
      }
      unawaited(editor.applyEdit(done.areaEdit));
      onStatus?.call(
        'Rolled the $areaName from $name, Roll number ${done.rollNumber}',
      );
      return;
    }
    final label = '$name ${done.rollNumber}';
    final entry = RollEntry._(
      label: label,
      name: label,
      templateId: done.templateId,
      rollNumber: done.rollNumber,
      xml: done.xml,
    );
    _history.insert(0, entry);
    if (_history.length > kRollHistoryLength) _history.removeLast();
    if (moved) {
      onStatus?.call(
        '$label was rolled after another sound opened: it is in Starting '
        "sound's history",
      );
      return;
    }
    _keepCurrent();
    unawaited(_open(entry, audition: true));
  }

  /// The Engine went away (a restart, a crash, a stop): a roll in flight
  /// gets no reply (spec-v2 §10.5).
  void abandon() {
    if (_pending == null) return;
    _pending = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _auditionOff?.cancel();
    super.dispose();
  }
}
