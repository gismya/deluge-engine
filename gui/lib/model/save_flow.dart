import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/model/app_model.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/flow_outcome.dart';
import 'package:deluge_engine_gui/model/own_files.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter/foundation.dart';

export 'package:deluge_engine_gui/model/flow_outcome.dart';

/// What a [SaveFlow.save] or [SaveFlow.saveAs] came to. [path] is the card
/// path saved to, or asked for; [error] the Engine's (`exists`, …), or why
/// nothing was sent.
class SaveOutcome extends FlowOutcome {
  const SaveOutcome(
    super.end, {
    super.path,
    super.error,
    this.check,
    this.offer,
  });

  /// Save as's check, when it stopped the save: a file that isn't the user's
  /// own ([SaveAsVerdict.notOwn]), an own file to confirm
  /// ([SaveAsVerdict.replaceOwn]), or a bad name.
  final SaveAsCheck? check;

  /// The Binding to offer to point at the saved file: "Use in Setup channel
  /// N?" (spec-v2 §6.2, §11.8), or null.
  final BindingOrigin? offer;
}

/// Saving the Editor sound (spec-v2 §6.2, §11.8): Save, Save as, the
/// own-files list, and the offer to point a Binding at the saved file.
///
/// [AppModel] owns it, hands it `SoundSaved` ([handleSaved]) and keeps
/// [own] in `state.json`. One save waits for its reply at a time.
class SaveFlow extends ChangeNotifier {
  SaveFlow(this._app);

  final AppModel _app;

  /// The files the app saved, per card folder.
  OwnFiles own = OwnFiles();

  Completer<SaveOutcome>? _waiting;
  String _waitingPath = '';
  bool _disposed = false;

  EditorModel get _editor => _app.editor;

  /// Whether a save waits for the Engine's reply.
  bool get busy => _waiting != null;

  /// Whether the app saved card [path] on this card.
  bool isOwn(String path) => own.contains(_app.cardFolder, path);

  /// Whether the open sound's file is the user's own (Save is offered).
  bool get soundIsOwn => _editor.isOpen && isOwn(_editor.sourcePath);

  /// Whether Save does something now: an own file with unsaved edits.
  bool get canSave => soundIsOwn && _editor.edited && !busy && _running;

  bool get _running => _app.backend.status == BackendStatus.running;

  /// The card folder the open sound saves under: `KITS` for a Kit
  /// (spec-v2 §13.1), else `SYNTHS`.
  String get root => _editor.isKit ? kKitsFolder : kSynthsFolder;

  /// The files of the open sound's kind on the card: the Catalog's, and the
  /// files the app saved since it came.
  List<String> get takenPaths => [
    for (final s in _editor.isKit ? _app.catalog.kits : _app.catalog.synths)
      s.path,
  ];

  /// The folders Save as offers: [root] and its subfolders on the card.
  List<String> get folders {
    final top = root;
    final out = <String>[top];
    final seen = {top.toUpperCase()};
    for (final p in takenPaths) {
      final f = folderOfPath(p);
      if (isPresetFolder(f, top) && seen.add(f.toUpperCase())) out.add(f);
    }
    final rest = out.sublist(1)..sort((a, b) => a.compareTo(b));
    return [top, ...rest];
  }

  /// Save as's folder and name for the open sound (spec-v2 §11.8).
  ({String folder, String name}) defaultSaveAs() => saveAsDefault(
    name: _editor.name,
    sourcePath: _editor.sourcePath,
    sourceIsOwn: soundIsOwn,
    taken: takenPaths,
    root: root,
  );

  /// Checks Save as's [folder] and [name] (spec-v2 §6.2).
  SaveAsCheck check(String folder, String name) => checkSaveAs(
    folder: folder,
    name: name,
    taken: takenPaths,
    isOwn: isOwn,
    root: root,
  );

  /// Overwrites the sound's own file (spec-v2 §6.2): `overwrite: true`. A
  /// file that isn't on the list is never sent.
  Future<SaveOutcome> save() {
    final path = _editor.sourcePath;
    if (!soundIsOwn) {
      return Future.value(
        SaveOutcome(
          FlowEnd.refused,
          path: path,
          error: 'Only files the app saved can be overwritten: use Save as',
        ),
      );
    }
    return _send(path, overwrite: true);
  }

  /// Saves the sound as [name] in [folder]. A file the app didn't save is
  /// never overwritten, and an own file only with [replace] (the user said
  /// yes): otherwise the outcome carries the check and nothing is sent.
  Future<SaveOutcome> saveAs(
    String folder,
    String name, {
    bool replace = false,
  }) {
    final c = check(folder, name.trim());
    switch (c.verdict) {
      case SaveAsVerdict.free:
        return _send(c.path, overwrite: false);
      case SaveAsVerdict.replaceOwn when replace:
        return _send(c.path, overwrite: true);
      case SaveAsVerdict.replaceOwn:
        return Future.value(
          SaveOutcome(FlowEnd.clash, path: c.path, error: c.message, check: c),
        );
      case SaveAsVerdict.notOwn:
      case SaveAsVerdict.invalid:
        return Future.value(
          SaveOutcome(
            FlowEnd.refused,
            path: c.path,
            error: c.message,
            check: c,
          ),
        );
    }
  }

  Future<SaveOutcome> _send(String path, {required bool overwrite}) async {
    if (!_editor.isOpen || busy || !_running) {
      return SaveOutcome(
        FlowEnd.refused,
        path: path,
        error: 'Nothing to save now',
      );
    }
    final waiting = _waiting = Completer<SaveOutcome>();
    _waitingPath = path;
    _notify();
    try {
      await _app.backend.saveSound(path: path, overwrite: overwrite);
    } catch (e) {
      _finish(SaveOutcome(FlowEnd.failed, path: path, error: '$e'));
      _app.showStatus("Couldn't save $path: $e", error: true);
    }
    return waiting.future;
  }

  /// Takes the Engine's `SoundSaved`.
  void handleSaved(pb.SoundSaved s) {
    // One save waits at a time; the Engine may write the path's case its own
    // way.
    if (_waiting == null ||
        s.path.toUpperCase() != _waitingPath.toUpperCase()) {
      return;
    }
    if (!s.ok) {
      _app.showStatus(
        s.error == 'exists'
            ? '${s.path} is already on the card: pick another name'
            : "Couldn't save ${s.path}: ${s.error}",
        error: true,
      );
      _finish(SaveOutcome(FlowEnd.failed, path: s.path, error: s.error));
      return;
    }
    final card = _app.cardFolder;
    if (card != null) own.add(card, s.path);
    _editor.markSaved(s.path);
    // The Deluge has the file as it was before this save (G27's "Sent").
    _app.delugeSend.fileSaved();
    _app.showStatus('Saved ${s.path}');
    unawaited(_app.saveDocumentState());
    _finish(SaveOutcome(FlowEnd.done, path: s.path, offer: _offerFor(s.path)));
  }

  /// The Binding to offer after saving [path]: the sound came from it, it
  /// still plays the file the sound came from, and that isn't [path].
  BindingOrigin? _offerFor(String path) {
    final from = _editor.fromBinding;
    if (from == null) return null;
    final now = _app.setupBindings[from.channel];
    if (now == null || now.toUpperCase() != from.path.toUpperCase()) {
      return null;
    }
    if (now.toUpperCase() == path.toUpperCase()) return null;
    return from;
  }

  /// "Use in Setup channel N?": yes. The Binding plays [path] from now on.
  Future<void> useInSetup(BindingOrigin offer, String path) async {
    _editor.setFromBinding(BindingOrigin(offer.channel, path));
    await _app.setBinding(offer.channel, path);
  }

  /// "Use in Setup channel N?": no. It isn't asked again for this sound.
  void declineSetup() => _editor.setFromBinding(null);

  /// The Engine refused the save outright (`ErrorReply{save_sound}`): a Piece
  /// plays live (spec-v2 §5.8), the command isn't implemented (§10.1), or no
  /// sound is open. The waiting save ends with [message]; AppModel has shown
  /// it in the status line.
  void failed(String message) {
    if (_waiting == null) return;
    _finish(SaveOutcome(FlowEnd.failed, path: _waitingPath, error: message));
  }

  /// The Engine went away: a save waiting for its reply gets none.
  void abandon() {
    if (_waiting == null) return;
    _finish(
      SaveOutcome(
        FlowEnd.abandoned,
        path: _waitingPath,
        error: 'The Engine stopped before saving',
      ),
    );
  }

  void _finish(SaveOutcome outcome) {
    final w = _waiting;
    _waiting = null;
    _waitingPath = '';
    w?.complete(outcome);
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    abandon();
    super.dispose();
  }
}
