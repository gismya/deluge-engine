// PROTOTYPE — throwaway. What the Kits screens do to the fake state. Each comment names the
// message the real GUI would send (spec-v2 §13); nothing here talks to an Engine.

import 'dart:math';

import 'kit_model.dart';
import 'model.dart';

extension KitActions on EditorModel {
  // ---------------------------------------------------------------------------------------------
  // Opening sounds

  void _reset() {
    browser = null;
    dx7Bank = false;
    slicing = null;
    addingDrum = false;
    cableSource = null;
    choosingSource = false;
    newCableSource = null;
    undo.clear();
    redo.clear();
    padPage = 0;
    lastPad = null;
    sending = null;
    marker = Marker.start;
    zoom = 1;
    card['SAMPLES/IMPORTED'] = ([], [const SampleFile('Field Clap.wav', 58800, 0.33, Wave.clap, seed: 9)]);
  }

  /// A Synth (OpenSound → SoundOpened{kind: synth}).
  void openSynth(String name, SoundState s, {String module = 'Oscillator 1', String? selected}) {
    _reset();
    kit = null;
    cur = s;
    this.name = name;
    folder = 'SYNTHS';
    saved = true;
    userMade = true;
    dirty = false;
    this.module = module;
    this.selected = selected ?? 'source0TransposeMenu';
    status = 'Opened $name';
    changed();
  }

  /// A Kit (SoundOpened{kind: kit}); the first drum selected.
  void openKit(String name, KitState k, {int sel = 0}) {
    _reset();
    kit = k;
    this.name = name;
    folder = 'KITS';
    saved = true;
    userMade = true;
    dirty = false;
    drillIn = true;
    module = 'Oscillator 1';
    selectDrum(sel, quiet: true);
    status = 'Opened $name: ${k.drums.length} drums. MIDI note 36 (C1) plays the first.';
    changed();
  }

  // ---------------------------------------------------------------------------------------------
  // The drum list (EditKit, KitChanged)

  static const _fxModules = ['KFX Master', 'KFX Filters', 'KFX EQ', 'KFX Delay', 'KFX Reverb', 'KFX Mod-FX', 'KFX Distortion', 'KFX Stutter', 'KFX Comp', 'KFX Sidechain', 'KFX Arp'];

  void selectDrum(int i, {bool quiet = false}) {
    final k = kit!;
    k.sel = i;
    browser = null;
    dx7Bank = false;
    addingDrum = false;
    cableSource = null;
    choosingSource = false;
    drillIn = true;
    if (i < 0) {
      cur = k.fx;
      if (!_fxModules.contains(module)) module = 'KFX Filters';
      selected = 'kfx.globalLPFFreqMenu';
      if (!quiet) status = 'Kit FX: the effects on the whole Kit, after every drum';
    } else {
      cur = k.drums[i].sound;
      if (_fxModules.contains(module) || module == 'Synth') module = 'Oscillator 1';
      selected = 'sample0RepeatMenu';
      if (!quiet) status = k.drums[i].kind == DrumKind.sound ? '${k.drums[i].name}: drum ${i + 1}, note ${EditorModel.noteName(36 + i)}' : '${k.drums[i].name} is a MIDI drum: the app plays and saves it, and doesn\'t edit it';
    }
    changed();
  }

  void _step(String what, void Function() undoIt, void Function() redoIt) {
    undo.add((what, undoIt));
    redo.clear();
    dirty = true;
    _redoOf[what] = redoIt;
  }

  static final _redoOf = <String, void Function()>{};

  void doUndo() {
    if (undo.isEmpty) return;
    final (what, f) = undo.removeLast();
    f();
    redo.add((what, _redoOf[what] ?? () {}));
    status = 'Undid: $what';
    changed();
  }

  void doRedo() {
    if (redo.isEmpty) return;
    final (what, f) = redo.removeLast();
    f();
    undo.add((what, () {}));
    status = 'Redid: $what';
    changed();
  }

  void toggleAddDrum() {
    addingDrum = !addingDrum;
    changed();
  }

  /// EditKit{add_drum{after, xml?}}: [how] is 'sample' (then the browser), 'copy' or 'empty'.
  void addDrum(String how) {
    final k = kit!;
    final at = k.sel + 1;
    final from = k.sel >= 0 ? k.drums[k.sel] : null;
    final Drum d;
    switch (how) {
      case 'copy':
        final s = drumSound(from?.sample?.path);
        s.v.addAll(from!.sound.v);
        d = Drum('${from.name} copy', sound: s);
      case 'sample':
        d = Drum('New drum', sound: drumSound(null));
      default:
        d = Drum('Synth drum', sound: SoundState()..v['env1DecayMenu'] = 18);
    }
    k.drums.insert(at, d);
    _step('add ${d.name}', () {
      k.drums.remove(d);
      selectDrum(min(at - 1, k.drums.length - 1), quiet: true);
    }, () {});
    addingDrum = false;
    selectDrum(at, quiet: true);
    status = 'Added ${d.name} after ${from?.name ?? 'Kit FX'}: drum ${at + 1}, note ${EditorModel.noteName(36 + at)}. The drums after it move up a note.';
    if (how == 'sample') openBrowser(Browse.sample, 0);
    changed();
  }

  /// EditKit{remove_drum{index}}; KitChanged gives back its XML, so undo puts it back.
  void removeDrum() {
    final k = kit!;
    if (k.sel < 0 || k.drums.length < 2) return;
    final at = k.sel;
    final d = k.drums.removeAt(at);
    _step('remove ${d.name}', () {
      k.drums.insert(at, d);
      selectDrum(at, quiet: true);
    }, () {});
    selectDrum(min(at, k.drums.length - 1), quiet: true);
    status = 'Removed ${d.name}. Undo puts it back. The drums after it move down a note.';
    changed();
  }

  /// EditKit{move_drum{from, to}}: up (−1) or down (+1).
  void moveDrum(int by) {
    final k = kit!;
    final from = k.sel;
    final to = from + by;
    if (from < 0 || to < 0 || to >= k.drums.length) return;
    final d = k.drums.removeAt(from);
    k.drums.insert(to, d);
    _step('move ${d.name}', () {
      k.drums.removeAt(to);
      k.drums.insert(from, d);
      selectDrum(from, quiet: true);
    }, () {});
    selectDrum(to, quiet: true);
    status = 'Moved ${d.name} to drum ${to + 1}: it plays on ${EditorModel.noteName(36 + to)} now';
    changed();
  }

  void renameDrum() {
    status = 'Rename: a text field that sets soundSources.${kit!.sel}.name (not in this prototype)';
    changed();
  }

  /// ⌘⇧D, or the column's own button: the drum column becomes a rail and back.
  void toggleDrums() {
    drumsCollapsed = !drumsCollapsed;
    status = drumsCollapsed ? 'Drum list as a rail (⌘⇧D shows it again)' : 'Drum list shown (⌘⇧D makes it a rail)';
    changed();
  }

  /// ⌘⇧U, the dock's minimize button, or the top bar's send trigger.
  void toggleDock() {
    dockCollapsed = !dockCollapsed;
    changed();
  }

  /// Starting sound › New Kit from a sample…: pick a WAV; a one-drum Kit plays it.
  void newKitFromSample() {
    browser = BrowserState(Browse.newKit, 0, 'SAMPLES/Breaks');
    dx7Bank = false;
    slicing = null;
    status = 'New Kit from a sample: pick the WAV its one drum plays';
    changed();
  }

  void drill(bool into) {
    drillIn = into;
    changed();
  }

  /// A drum pad in the play strip: MIDI note 36 + i on the editor channel.
  void playPad(int i) {
    lastPad = i;
    lastNote = 36 + i;
    lastVelocity = 100;
    final d = kit!.drums[i];
    status = 'Played ${d.name} (${EditorModel.noteName(36 + i)})';
    if (slicing == null && kit!.drums.length > 1 && d.name.contains('·')) status = 'Played slice ${i + 1} through its drum (${EditorModel.noteName(36 + i)})';
    changed();
  }

  void setPadPage(int p) {
    padPage = p;
    changed();
  }

  // ---------------------------------------------------------------------------------------------
  // The sample browser (ListFolder → FolderListing; Audition; an edit of `osc<n>.fileName`)

  void openBrowser(Browse purpose, int osc) {
    final s = cur.samples[osc];
    var folder = purpose == Browse.wavetable ? 'SAMPLES/WAVETABLES' : 'SAMPLES';
    if (s != null) folder = s.path.substring(0, s.path.lastIndexOf('/'));
    browser = BrowserState(purpose, osc, folder)..highlight = s?.name;
    dx7Bank = false;
    slicing = null;
    status = 'ListFolder $folder';
    changed();
  }

  void closeBrowser() {
    browser = null;
    changed();
  }

  void browseTo(String folder) {
    browser!
      ..folder = folder
      ..highlight = null
      ..playing = false
      ..justAdded = null;
    status = 'ListFolder $folder';
    changed();
  }

  /// A tap on a file: highlight it, fetch its waveform, audition it.
  void highlightFile(String name) {
    final b = browser!;
    b.highlight = name;
    b.playing = true;
    status = 'Audition ${b.folder}/$name (v1\'s Audition, on the editor\'s output)';
    changed();
  }

  /// Use the highlighted file: an edit of `osc<n>.fileName`; the Engine loads it.
  void assignHighlighted() {
    final b = browser!;
    final path = '${b.folder}/${b.highlight}';
    final f = fileAt(path)!;
    if (b.purpose == Browse.newKit) {
      // OpenSound{kit_from_sample: path} → SoundOpened{kind: kit}: unsaved, one drum.
      final base = f.name.replaceAll('.wav', '');
      openKit('$base Kit', KitState([Drum(base, sound: drumSound(path)..v['sample0RepeatMenu'] = 0)]));
      saved = false;
      userMade = false;
      dirty = true;
      template = null;
      status = 'New Kit: one drum playing ${f.name}, on C1. Not saved yet. Slice it into drums, or add more.';
      changed();
      return;
    }
    final old = cur.samples[b.osc];
    final s = cur;
    s.samples[b.osc] = SampleRef(path, f);
    s.v[b.osc == 0 ? 'osc0TypeMenu' : 'osc1TypeMenu'] = oscIndex(b.purpose == Browse.wavetable ? 'Wavetable' : 'Sample');
    _step('sample ${f.name}', () {
      if (old == null) {
        s.samples.remove(b.osc);
      } else {
        s.samples[b.osc] = old;
      }
    }, () {});
    final d = drum;
    if (d != null && (d.name == 'New drum' || old == null)) d.name = f.name.replaceAll('.wav', '');
    browser = null;
    status = 'Osc ${b.osc + 1} plays $path${d != null ? ' (${d.name})' : ''}';
    changed();
  }

  /// "Add sample…": the macOS picker, then ImportSample{host_path} → SampleImported{card_path},
  /// then the GUI assigns it.
  void importSample({String host = '~/Downloads/Field Clap.wav'}) {
    final b = browser ?? (BrowserState(Browse.sample, 0, 'SAMPLES')..let((x) => browser = x));
    final base = host.split('/').last;
    final entry = card['SAMPLES/IMPORTED']!;
    var name = base;
    var n = 2;
    while (entry.$2.any((f) => f.name == name)) {
      name = base.replaceFirst('.wav', ' $n.wav');
      n++;
    }
    entry.$2.add(SampleFile(name, 58800, 0.33, Wave.clap, seed: 11));
    b
      ..folder = 'SAMPLES/IMPORTED'
      ..highlight = name
      ..justAdded = name;
    final path = 'SAMPLES/IMPORTED/$name';
    cur.samples[b.osc] = SampleRef(path, fileAt(path)!);
    cur.v[b.osc == 0 ? 'osc0TypeMenu' : 'osc1TypeMenu'] = oscIndex('Sample');
    dirty = true;
    status = 'Copied $host to $path${name != base ? ' ("$base" was taken)' : ''}, and ${drum?.name ?? name} plays it';
    changed();
  }

  // ---------------------------------------------------------------------------------------------
  // Markers on the waveform (LoopPoint items: start, end; loop start and end when Repeat is Loop)

  void setMarker(Marker m) {
    marker = m;
    status = '${markerNames[m]}: tap the waveform to place it, or use − and +';
    changed();
  }

  double _markerAt(SampleRef s, Marker m) => switch (m) {
        Marker.start => s.start,
        Marker.end => s.end,
        Marker.loopStart => s.loopStart ?? s.start,
        Marker.loopEnd => s.loopEnd ?? s.end,
      };

  void placeMarker(int osc, double at) {
    final s = cur.samples[osc]!;
    at = at.clamp(0.0, 1.0);
    switch (marker) {
      case Marker.start:
        s.start = min(at, s.end - 0.005);
      case Marker.end:
        s.end = max(at, s.start + 0.005);
      case Marker.loopStart:
        s.loopStart = at.clamp(s.start, (s.loopEnd ?? s.end) - 0.005);
      case Marker.loopEnd:
        s.loopEnd = at.clamp((s.loopStart ?? s.start) + 0.005, s.end);
    }
    dirty = true;
    final f = s.file;
    final v = _markerAt(s, marker);
    status = '${markerNames[marker]}: ${secs(v * f.seconds)}, sample ${(v * f.frames).round()}';
    changed();
  }

  /// − and +: one millisecond, or one sample at the deepest zoom.
  void nudgeMarker(int osc, int by) {
    final s = cur.samples[osc]!;
    final step = zoom >= 64 ? 1 / s.file.frames : 0.001 / s.file.seconds;
    placeMarker(osc, _markerAt(s, marker) + by * step);
  }

  void setZoom(int z) {
    zoom = z;
    changed();
  }

  // ---------------------------------------------------------------------------------------------
  // DX7 (ListFolder DX7 → ListDx7Bank → Dx7Bank{names}; LoadDx7Patch{osc, path, index})

  void openDx7Bank() {
    dx7Bank = true;
    browser = null;
    final r = cur.dx7[0];
    if (r != null) dx7BankFile = r.bank;
    status = 'ListDx7Bank DX7/$dx7BankFile: 32 voices';
    changed();
  }

  void closeDx7Bank() {
    dx7Bank = false;
    changed();
  }

  void pickBank(String file) {
    dx7BankFile = file;
    status = 'ListDx7Bank DX7/$file: 32 voices';
    changed();
  }

  /// A tap loads the voice at once (one undo step) and plays C3, so tapping through a bank
  /// auditions it.
  void loadDx7(int index) {
    final old = cur.dx7[0];
    final s = cur;
    s.dx7[0] = Dx7Ref(dx7BankFile, index);
    fillDx7(s, index * 31 + dx7BankFile.length);
    _step('DX7 ${s.dx7[0]!.name}', () {
      if (old == null) {
        s.dx7.remove(0);
      } else {
        s.dx7[0] = old;
      }
    }, () {});
    if (kit == null && name.startsWith('DX7 ')) name = 'DX7 ${s.dx7[0]!.name}';
    lastNote = 60;
    status = 'LoadDx7Patch osc 1, DX7/$dx7BankFile, voice ${index + 1}: ${s.dx7[0]!.name}. Played C3.';
    changed();
  }

  void setDx7Op(int k) {
    dx7Op = k;
    changed();
  }

  // ---------------------------------------------------------------------------------------------
  // Sending with samples (SendToDeluge → SendProgress … SendDone; CancelSend)

  List<SendFile> _sendFiles({bool clash = false}) {
    final k = kit;
    final paths = <String>{};
    if (k != null) {
      for (final d in k.drums) {
        if (d.sample != null) paths.add(d.sample!.path);
      }
    } else {
      for (final s in cur.samples.values) {
        paths.add(s.path);
      }
    }
    final files = <SendFile>[];
    var i = 0;
    for (final p in paths) {
      final f = fileAt(p)!;
      final there = i == 0 || i == 3 || i == 5;
      final other = clash && (i == 1 || i == 4) ? f.bytes - 3100 * (i + 1) : null;
      files.add(SendFile(p, f.bytes, onDeluge: there && !clash, delugeBytes: other));
      i++;
    }
    files.add(SendFile('$folder/$name.XML', 9400));
    return files;
  }

  /// Send: the samples the Deluge lacks, then the preset last.
  void startSend({double at = 0.42, bool clash = false}) {
    final s = SendState(name, _sendFiles(clash: clash));
    sending = s;
    if (clash) {
      s.phase = SendPhase.clash;
      status = 'Nothing sent: ${s.files.where((f) => f.clash).length} samples on the Deluge have the same path and another size';
      changed();
      return;
    }
    setSendProgress(at);
  }

  /// The fake progress: [at] of every byte sent, files in order.
  void setSendProgress(double at) {
    final s = sending!;
    var left = (s.total * at).round();
    for (final f in s.toSend) {
      f.sent = min(left, f.bytes);
      left -= f.sent;
    }
    s.elapsed = (s.done / 37000).round();
    s.phase = at >= 1 ? SendPhase.done : SendPhase.sending;
    final current = s.toSend.firstWhere((f) => f.sent < f.bytes, orElse: () => s.toSend.last);
    status = s.phase == SendPhase.done ? 'Sent $name and ${s.toSend.length - 1} samples to the Deluge' : 'Sending ${current.path.split('/').last} to the Deluge';
    changed();
  }

  /// CancelSend{id}: stops between requests. What's on the Deluge stays there.
  void cancelSend() {
    final s = sending!;
    for (final f in s.toSend) {
      if (f.sent < f.bytes) f.sent = 0;
    }
    s.phase = SendPhase.cancelled;
    final whole = s.toSend.where((f) => f.sent == f.bytes).length;
    status = 'Cancelled: $whole of ${s.toSend.length - 1} samples sent; $name wasn\'t';
    changed();
  }

  void closeSend() {
    sending = null;
    changed();
  }

  void toggleSendFiles() {
    sending!.showFiles = !sending!.showFiles;
    changed();
  }

  // ---------------------------------------------------------------------------------------------
  // The slicer (SliceSample{path, count | points[]{start, transpose}} on a one-drum Kit)

  void openSlicer() {
    final s = drum?.sample;
    if (s == null) return;
    slicing = SliceState(s.path, s.file);
    browser = null;
    status = 'Slice ${s.name} into drums: equal slices, or your own points';
    changed();
  }

  void closeSlicer() {
    slicing = null;
    changed();
  }

  void setSliceManual(bool manual) {
    final s = slicing!;
    s.manual = manual;
    if (manual && s.points.isEmpty) s.points.add((0, 0));
    s.selPoint = manual ? 0 : null;
    changed();
  }

  void setSliceCount(int n) {
    slicing!.count = n.clamp(2, 256);
    status = '${slicing!.count} equal slices of ${secs(slicing!.file.seconds / slicing!.count)}';
    changed();
  }

  /// A tap on the waveform: in manual mode, a new point there (sorted, at most 64).
  void tapSlice(double at) {
    final s = slicing!;
    if (!s.manual) return;
    if (s.points.length >= 64) {
      status = 'At most 64 points (MAX_MANUAL_SLICES)';
      changed();
      return;
    }
    if (s.points.any((p) => (p.$1 - at).abs() < 0.0005)) {
      status = 'Two points at the same place make an empty slice';
      changed();
      return;
    }
    s.points.add((at, 0));
    s.points.sort((a, b) => a.$1.compareTo(b.$1));
    s.selPoint = s.points.indexWhere((p) => p.$1 == at);
    status = 'Point ${s.selPoint! + 1} at ${secs(at * s.file.seconds)}';
    changed();
  }

  /// Audition{path, note, velocity, ms, start_frame, end_frame}: hear one slice before slicing.
  void auditionSlice(int i) {
    final s = slicing!;
    final n = s.manual ? s.points.length : s.count;
    if (n == 0) return;
    i = i.clamp(0, n - 1);
    final starts = s.manual ? [for (final p in s.points) p.$1] : [for (var k = 0; k < n; k++) k / n];
    final a = starts[i], e = i + 1 < n ? starts[i + 1] : 1.0;
    s.auditioned = i;
    if (s.manual) s.selPoint = i;
    status = 'Audition ${s.path}, frames ${(a * s.file.frames).round()} to ${(e * s.file.frames).round()} (slice ${i + 1})';
    changed();
  }

  /// A tap on the waveform in equal mode plays the slice under it.
  void auditionAt(double at) {
    final s = slicing!;
    if (s.manual) return tapSlice(at);
    auditionSlice((at * s.count).floor());
  }

  void selectPoint(int i) {
    slicing!.selPoint = i;
    changed();
  }

  void transposePoint(int i, int by) {
    final s = slicing!;
    s.points[i] = (s.points[i].$1, (s.points[i].$2 + by).clamp(-24, 24));
    s.selPoint = i;
    changed();
  }

  void removePoint(int i) {
    final s = slicing!;
    if (s.points.length <= 1) return;
    s.points.removeAt(i);
    s.selPoint = min(i, s.points.length - 1);
    changed();
  }

  /// Slice: the one drum becomes one drum per slice. One undo step puts the one drum back.
  void doSlice() {
    final k = kit!;
    final s = slicing!;
    final before = List<Drum>.of(k.drums);
    final starts = s.manual ? [for (final p in s.points) p.$1] : [for (var i = 0; i < s.count; i++) i / s.count];
    final base = s.file.name.replaceAll('.wav', '');
    k.drums
      ..clear()
      ..addAll([
        for (var i = 0; i < starts.length; i++)
          Drum('$base · ${i + 1}', sound: drumSound(s.path, transpose: s.manual ? s.points[i].$2 : 0)
            ..samples[0]!.start = starts[i]
            ..samples[0]!.end = i + 1 < starts.length ? starts[i + 1] : 1
            ..v['sample0RepeatMenu'] = s.file.seconds / starts.length < 2.002 ? 1 : 0),
      ]);
    _step('slice into ${starts.length}', () {
      k.drums
        ..clear()
        ..addAll(before);
      selectDrum(0, quiet: true);
    }, () {});
    slicing = null;
    selectDrum(0, quiet: true);
    module = 'Oscillator 1';
    status = 'Sliced $base into ${starts.length} drums, C1 up. Undo puts the one drum back.';
    changed();
  }
}

extension<T> on T {
  void let(void Function(T) f) => f(this);
}
