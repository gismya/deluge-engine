import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart';

/// How many undo steps the editor keeps (spec-v2 §11.7).
const int kUndoSteps = 200;

/// One undo step (spec-v2 §11.7): what one `SoundChanged` changed, or a whole
/// drag's replies, with the first old value and the last new value of each
/// Setting and cable.
class UndoStep {
  /// A list change of a Kit's drums (spec-v2 §13.1), or null: then the step
  /// is the Settings and cables below.
  KitStep? kit;

  final Map<String, pb.Value> _old = {};
  final Map<String, pb.Value> _new = {};
  final Map<String, pb.CableChange> _cables = {};

  /// The Settings a reply carried unchanged: those a loaded file may reset,
  /// which the Engine lists so that an undo sets them again after it loads
  /// the old file (spec-v2 §13.2).
  final Set<String> _carried = {};

  /// Adds a reply's changes: a value seen before keeps its first old value.
  void add(pb.SoundChanged c) {
    for (final ch in c.changes) {
      _old.putIfAbsent(ch.name, () => ch.oldValue);
      _new[ch.name] = ch.newValue;
      if (valueText(ch.oldValue) == valueText(ch.newValue)) {
        _carried.add(ch.name);
      }
    }
    for (final cc in c.cableChanges) {
      final key = _cableKey(cc);
      final first = _cables[key];
      if (first == null) {
        _cables[key] = cc.deepCopy();
      } else {
        first
          ..newAmount = cc.newAmount
          ..newPolarity = cc.newPolarity;
      }
    }
  }

  /// Whether going back or forth would change nothing: every value ended
  /// where it started.
  bool get isEmpty =>
      kit == null &&
      _old.keys.every((n) => valueText(_old[n]!) == valueText(_new[n]!)) &&
      _cables.values.every(
        (c) => c.oldAmount == c.newAmount && c.oldPolarity == c.newPolarity,
      );

  /// The `Edit` that sets the step's old values ([back]) or its new ones,
  /// one non-drag edit with sequence number [seq]: those that differ, and
  /// the ones the Engine carried unchanged when the step changed anything. The Settings go in the
  /// order that restores state: synth mode first, then the other choices
  /// (the types and modes that change what shows), then the rest in the
  /// catalogue's order; cables last (spec-v2 §5.4).
  pb.Edit edit({required bool back, required int seq}) {
    final from = back ? _new : _old;
    final to = back ? _old : _new;
    final changed = [
      for (final n in to.keys)
        if (valueText(from[n]!) != valueText(to[n]!)) n,
    ];
    final names = [
      ...changed,
      if (changed.isNotEmpty)
        for (final n in _carried)
          if (!changed.contains(n)) n,
    ]..sort(_settingOrder);
    final edit = pb.Edit(seq: Int64(seq), drag: false);
    for (final n in names) {
      edit.settings.add(pb.SettingValue(name: n, value: to[n]));
    }
    for (final c in _cables.values) {
      final amount = back ? c.oldAmount : c.newAmount;
      final polarity = back ? c.oldPolarity : c.newPolarity;
      if (amount == (back ? c.newAmount : c.oldAmount) &&
          polarity == (back ? c.newPolarity : c.oldPolarity)) {
        continue;
      }
      final cable = pb.PatchCable(
        cable: c.cable,
        amount: amount,
        polarity: polarity,
      );
      if (c.hasDepthOf()) cable.depthOf = c.depthOf;
      edit.cables.add(cable);
    }
    return edit;
  }

  static String _cableKey(pb.CableChange c) =>
      '${c.cable.source}>${c.cable.destination}>'
      '${c.hasDepthOf() ? c.depthOf : ''}';
}

/// A list change as an undo step: [forward] does it (a redo), [back] takes
/// it back (an undo). Each may change when its other way's reply comes: the
/// redo of an add adds the element its undo removed.
class KitStep {
  KitStep({required this.forward, required this.back});

  pb.EditKit forward;
  pb.EditKit back;
}

/// The editor's undo and redo stacks (spec-v2 §11.7), [kUndoSteps] deep.
class UndoStack {
  final List<UndoStep> _undo = [];
  final List<UndoStep> _redo = [];

  bool get canUndo => _undo.any((s) => !s.isEmpty);
  bool get canRedo => _redo.any((s) => !s.isEmpty);

  /// Whether [step] is still on the undo stack.
  bool holds(UndoStep step) => _undo.contains(step);

  /// A new step: it drops the redo stack, and the oldest step past the cap.
  void push(UndoStep step) {
    _undo.add(step);
    if (_undo.length > kUndoSteps) _undo.removeAt(0);
    _redo.clear();
  }

  /// Takes the newest step that changes something onto the redo stack and
  /// returns it, or null.
  UndoStep? undo() => _move(_undo, _redo);

  /// Takes the newest undone step back onto the undo stack and returns it,
  /// or null.
  UndoStep? redo() => _move(_redo, _undo);

  UndoStep? _move(List<UndoStep> from, List<UndoStep> to) {
    while (from.isNotEmpty) {
      final step = from.removeLast();
      if (step.isEmpty) continue;
      to.add(step);
      return step;
    }
    return null;
  }

  /// Puts [step] back on the stack it came from: its undo ([back]) or redo
  /// was refused or never sent.
  void putBack(UndoStep step, {required bool back}) {
    final from = back ? _redo : _undo;
    final to = back ? _undo : _redo;
    if (from.remove(step)) to.add(step);
  }

  void clear() {
    _undo.clear();
    _redo.clear();
  }
}

final Map<String, int> _catalogueIndex = {
  for (var i = 0; i < catalogueSettings.length; i++)
    catalogueSettings[i].name: i,
};

/// A drum's Settings (`soundSources.<i>.…`) rank as a Synth's.
final RegExp _drumPrefix = RegExp(r'^soundSources\.\d+\.');

int _rank(String full) {
  final name = full.replaceFirst(_drumPrefix, '');
  if (name == 'mode') return 0;
  final s = settingNamed(name);
  if (s == null) return 2;
  return isChoice(s) || s.valueType != 'number' ? 1 : 2;
}

int _settingOrder(String a, String b) {
  final r = _rank(a).compareTo(_rank(b));
  if (r != 0) return r;
  return (_catalogueIndex[a.replaceFirst(_drumPrefix, '')] ?? 1 << 30)
      .compareTo(_catalogueIndex[b.replaceFirst(_drumPrefix, '')] ?? 1 << 30);
}
