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
    this.fromBinding,
  });

  /// What the history shows: `<Template> <Roll number>`, "Before
  /// rolling", or the name of a sound kept from before an earlier roll.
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

  /// The Setup Binding the sound was opened from (Edit on a Setup pad).
  BindingOrigin? fromBinding;

  /// Whether dropping it from the history would lose something: edits, or
  /// a sound that is neither a file nor a roll the Roll number makes again.
  bool get _precious => edited || (rollNumber == null && sourcePath.isEmpty);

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
  /// A roll is under way: asked for and not answered, or answered and still
  /// landing (keeping the sound it replaces, which can wait on the Engine).
  bool get rolling => _pending != null || _landingCount > 0;

  /// The newest roll under way, or null.
  PendingRoll? get pending => _pending ?? _landingRoll;

  /// The rolls answered and still landing, one at a time, in order.
  Future<void> _landing = Future<void>.value();
  int _landingCount = 0;
  PendingRoll? _landingRoll;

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
  Future<void> roll(String templateId, {int? rollNumber}) =>
      _send(pb.Roll(templateId: templateId, rollNumber: rollNumber));

  /// Rolls area [area] of the open sound again from template [templateId]
  /// (spec-v2 §8.5). The result is one edit, so one undo step.
  Future<void> rollArea(String area, {required String templateId}) async {
    if (!editor.isOpen) return;
    await _send(pb.Roll(templateId: templateId, area: area));
  }

  Future<void> _send(pb.Roll request) async {
    if (_disposed) return;
    if (backend.status != BackendStatus.running) {
      onStatus?.call("Can't roll: the Engine isn't running", error: true);
      return;
    }
    final id = 'roll-${++_next}';
    request.id = id;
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
  /// history, keeps its edits there; any other sound isn't kept (the caller
  /// asks about its edits first, [openingEntryLosesEdits]).
  Future<void> openEntry(RollEntry entry) async {
    final generation = editor.soundGeneration;
    await _keepCurrent(fromRoll: false);
    if (_disposed || editor.soundGeneration != generation) return;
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
      await editor.open(
        path: entry.sourcePath,
        template: entry.templateId,
        rollNumber: entry.rollNumber,
        fromBinding: entry.fromBinding,
        onOpened: opened,
      );
    } else {
      await editor.open(
        xml: xml,
        name: entry.name,
        sourcePath: entry.sourcePath,
        template: entry.templateId,
        rollNumber: entry.rollNumber,
        edited: entry.edited,
        fromBinding: entry.fromBinding,
        onOpened: opened,
      );
    }
  }

  /// C3 on the editor for [auditionLength] (spec-v2 §11.9).
  Future<void> _audition() async {
    // A roll's note still sounding ends first.
    if (_auditionOff != null) {
      _auditionOff!.cancel();
      _auditionOff = null;
      await editor.playNote(kRollAuditionNote, on: false);
    }
    await editor.playNote(kRollAuditionNote, on: true);
    if (_disposed) return;
    _auditionOff = Timer(auditionLength, () {
      _auditionOff = null;
      if (!_disposed) {
        unawaited(editor.playNote(kRollAuditionNote, on: false));
      }
    });
  }

  /// Keeps the open sound before a roll or a history entry replaces it, as
  /// the Engine holds it now ([EditorModel.currentXml]): in its own history
  /// entry, or, before a roll, as "Before rolling". A history tap keeps only
  /// a sound from the history: the user was asked about any other's edits.
  Future<void> _keepCurrent({required bool fromRoll}) async {
    if (!editor.isOpen) return;
    final wasCurrent = _isCurrent;
    if (!wasCurrent && !fromRoll) return;
    final generation = editor.soundGeneration;
    final xml = await editor.currentXml();
    if (_disposed || !editor.isOpen || editor.soundGeneration != generation) {
      return;
    }
    if (wasCurrent) {
      final entry = _current!;
      entry
        ..name = editor.name
        ..sourcePath = editor.sourcePath
        ..edited = editor.edited
        ..fromBinding = editor.fromBinding
        ..xml = xml ?? (editor.sourcePath.isEmpty ? entry.xml : null);
      return;
    }
    final r = editor.recovery;
    final old = _before;
    if (old != null && old._precious) {
      // An earlier "Before rolling" with something to lose stays, under its
      // own name.
      _history.insert(
        0,
        RollEntry._(
          label: old.name,
          name: old.name,
          templateId: old.templateId,
          rollNumber: old.rollNumber,
          xml: old.xml,
          sourcePath: old.sourcePath,
          edited: old.edited,
          fromBinding: old.fromBinding,
        ),
      );
    }
    _before = RollEntry._(
      label: RollEntry.beforeRollingLabel,
      name: editor.name,
      templateId: r?.template ?? '',
      rollNumber: r?.rollNumber,
      xml: xml,
      sourcePath: editor.sourcePath,
      edited: editor.edited,
      fromBinding: editor.fromBinding,
    );
    // While the sound stays open, it is this entry: a later keep (a second
    // roll landing before this one opened) updates it, not a new one.
    _current = _before;
    _currentGeneration = generation;
  }

  /// Drops the oldest entries past [kRollHistoryLength] that lose nothing
  /// (not edited; a file, or a roll its Roll number makes again) and aren't
  /// open, nor [keep], the roll just in. Entries that would lose something
  /// stay, and the status says so.
  void _trimHistory({required RollEntry keep}) {
    while (_history.length > kRollHistoryLength) {
      final i = _history.lastIndexWhere(
        (e) =>
            !e._precious &&
            !identical(e, keep) &&
            !(identical(e, _current) && _isCurrent),
      );
      if (i < 0) {
        if (!_overfullSaid) {
          _overfullSaid = true;
          onStatus?.call(
            'The roll history keeps more than $kRollHistoryLength sounds: '
            'each has unsaved edits or isn\'t saved anywhere',
          );
        }
        return;
      }
      _history.removeAt(i);
    }
    _overfullSaid = false;
  }

  /// The status said the history holds more than [kRollHistoryLength].
  bool _overfullSaid = false;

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
        _lastTemplate = msg.rollDone.templateId;
        // One lands at a time: two keeping the same sound at once would put
        // it in the history twice.
        _landingCount++;
        _landingRoll = p;
        final before = _landing;
        final done = msg.rollDone;
        _landing = () async {
          await before;
          try {
            await _onDone(p, done);
          } finally {
            _landingCount--;
            if (_landingCount == 0) _landingRoll = null;
            if (!_disposed) notifyListeners();
          }
        }();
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

  Future<void> _onDone(PendingRoll p, pb.RollDone done) async {
    final name = templateName(done.templateId) ?? done.templateId;
    final area = p.area;
    // Another sound was opened, or one is opening, or the sound was closed,
    // since it was asked for.
    bool moved() => editor.soundGeneration != p.generation || editor.opening;
    if (area != null) {
      final areaName = kRollAreas[area] ?? area;
      if (moved() || !editor.isOpen) {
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
    // A newer roll was asked for: only the newest opens (spec-v2 §10.5).
    bool superseded() => p.id != 'roll-$_next';
    final wasOpen = editor.isOpen;
    if (!moved() && !superseded()) await _keepCurrent(fromRoll: true);
    if (_disposed) return;
    _history.insert(0, entry);
    _trimHistory(keep: entry);
    notifyListeners();
    if (superseded()) {
      onStatus?.call(
        "$label is in Starting sound's history: a newer roll was asked for",
      );
      return;
    }
    // The Engine restarted (or stopped) while the open sound was kept: it
    // forgot the sound, and the app reopens its recovery copy itself.
    if ((wasOpen && !editor.isOpen) ||
        backend.status != BackendStatus.running) {
      onStatus?.call(
        '$label was rolled as the Engine restarted: it is in Starting '
        "sound's history",
      );
      return;
    }
    if (moved()) {
      onStatus?.call(
        editor.isOpen || editor.opening
            ? '$label was rolled after another sound opened: it is in '
                  "Starting sound's history"
            : '$label was rolled after the sound was closed: it is in '
                  "Starting sound's history",
      );
      return;
    }
    await _open(entry, audition: true);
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
