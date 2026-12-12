import 'dart:async';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:flutter/foundation.dart';

/// Equal slices: the firmware's region mode, 2 to 256 (spec-v2 §13.6).
const int kMinSlices = 2;
const int kMaxSlices = 256;

/// Manual points: at most the firmware's `MAX_MANUAL_SLICES`.
const int kMaxSlicePoints = 64;

/// A point's transpose, as `verticalEncoderAction` clamps it.
const int kMaxSliceTranspose = 24;

/// The count the slice view opens on.
const int kDefaultSlices = 16;

/// The counts offered beside − and +.
const List<int> kSliceCounts = [4, 8, 16, 32, 64];

/// One manual point: a slice from [start] (the file's own frames) to the
/// next point, its drum shifted by [transpose] semitones.
@immutable
class SlicePoint {
  const SlicePoint(this.start, {this.transpose = 0});
  final int start;
  final int transpose;

  SlicePoint withTranspose(int t) => SlicePoint(start, transpose: t);
}

/// The slice view (spec-v2 §13.6, G35): Slice… on a one-drum Kit's sample
/// replaces the editing area with it. Equal slices or manual points, a
/// slice heard before slicing (`Audition` with a frame range), and Slice
/// into N (`SliceSample`, one undo step through [EditorModel]).
/// [EditorModel] owns it.
class SlicerModel extends ChangeNotifier {
  SlicerModel(this.editor);

  final EditorModel editor;

  /// Plays frames [start] to [end] of card sample [path] for [ms] (v1's
  /// `Audition` with a range); [AppModel] sets it.
  void Function(String path, int ms, int start, int end)? onAudition;

  String? _path;
  bool _manual = false;
  int _count = kDefaultSlices;
  List<SlicePoint> _points = const [];
  int? _selectedPoint;
  int? _playing;
  int? _last;
  int _plays = 0;
  Timer? _playTimer;
  bool _disposed = false;

  /// The file being sliced, or null when the view is closed.
  String? get path => _path;
  bool get isOpen => _path != null;

  /// Manual points rather than equal slices.
  bool get manual => _manual;

  /// Equal slices' count.
  int get count {
    final m = maxCount;
    return _count > m ? (m < kMinSlices ? kMinSlices : m) : _count;
  }

  /// The manual points, in order.
  List<SlicePoint> get points => _points;

  /// The point selected (lit on the waveform), or null.
  int? get selectedPoint => _selectedPoint;

  /// The slice playing, or null.
  int? get playing => _playing;

  /// Counts the auditions, so a view can restart its playhead.
  int get plays => _plays;

  /// The file's length in frames, once its waveform has come.
  int? get frames {
    final p = _path;
    if (p == null) return null;
    final n = editor.samples.waveform(p)?.frames.toInt();
    return n == null || n <= 0 ? null : n;
  }

  /// Its sample rate, once its waveform has come.
  int get sampleRate {
    final p = _path;
    final r = p == null ? null : editor.samples.waveform(p)?.sampleRate;
    return r == null || r <= 0 ? 44100 : r;
  }

  /// How many slices Slice into N makes.
  int get sliceCount => _manual ? _points.length : count;

  /// The slices' starts in the file's frames: equal slices as `doSlice`
  /// divides ([frames] × i / count, rounded down), or the points.
  List<int> startsOf(int frames) => _manual
      ? [for (final p in _points) p.start]
      : [for (var i = 0; i < count; i++) frames * i ~/ count];

  /// Slice [i]'s frames, its end exclusive: to the next start, the last to
  /// the file's end (as `doSlice` and the manual block end them).
  (int, int) rangeOf(int i, int frames) {
    final s = startsOf(frames);
    return (s[i], i + 1 < s.length ? s[i + 1] : frames);
  }

  /// The slice frame [frame] falls in.
  int sliceAt(int frame, int frames) {
    final s = startsOf(frames);
    var i = 0;
    while (i + 1 < s.length && s[i + 1] <= frame) {
      i++;
    }
    return i;
  }

  /// Opens the view on [path], oscillator 1's file. Closes the browser and
  /// the DX7 bank picker, whose place it takes.
  void open(String path) {
    if (path.isEmpty) return;
    editor.samples.closeBrowser();
    editor.dx7.closePicker();
    _path = path;
    _manual = false;
    _count = kDefaultSlices;
    _points = const [];
    _selectedPoint = null;
    _stopPlaying();
    notifyListeners();
  }

  void close() {
    if (_path == null) return;
    _path = null;
    _stopPlaying();
    notifyListeners();
  }

  /// Equal slices or manual points. Manual points start from the equal
  /// slices shown, when there are no more than 64 of them.
  void setManual(bool manual) {
    // Manual points start from the file's frames: not before its waveform.
    if (manual == _manual || frames == null) return;
    _manual = manual;
    _stopPlaying();
    final n = frames;
    if (manual && _points.isEmpty && n != null) {
      final c = count;
      final starts = c <= kMaxSlicePoints
          ? [for (var i = 0; i < c; i++) n * i ~/ c]
          : const [0];
      _points = [for (final s in starts) SlicePoint(s)];
      _selectedPoint = 0;
    }
    notifyListeners();
  }

  /// The largest count: 256, and no more than the file's frames (an empty
  /// slice's end 0 would read back as the whole file).
  int get maxCount {
    final n = frames;
    return n == null || n >= kMaxSlices ? kMaxSlices : n;
  }

  void setCount(int n) {
    final next = n.clamp(
      kMinSlices,
      maxCount < kMinSlices ? kMinSlices : maxCount,
    );
    if (next == count) return;
    _count = next;
    _stopPlaying();
    notifyListeners();
  }

  /// Why a point can't go at [frame], or null: up to 64, inside the file,
  /// none where one is already.
  String? pointRefusal(int frame) {
    final n = frames;
    if (n == null) return null;
    if (_points.length >= kMaxSlicePoints) {
      return 'At most $kMaxSlicePoints points';
    }
    if (frame < 0 || frame >= n) return 'That is past the end of the file';
    if (_points.any((p) => p.start == frame)) {
      return 'A point is there already';
    }
    return null;
  }

  /// A tap on the waveform in manual mode: a point at [frame], in order,
  /// selected. Returns why it couldn't, or null.
  String? addPointAt(int frame) {
    final why = pointRefusal(frame);
    if (why != null || frames == null) return why;
    final at = _points.indexWhere((p) => p.start > frame);
    final i = at < 0 ? _points.length : at;
    _points = List.unmodifiable([..._points]..insert(i, SlicePoint(frame)));
    _selectedPoint = i;
    _stopPlaying();
    notifyListeners();
    return null;
  }

  /// Takes point [i] away; one point always stays (the firmware's manual
  /// mode keeps one).
  void removePoint(int i) {
    if (_points.length <= 1 || i < 0 || i >= _points.length) return;
    _points = List.unmodifiable([..._points]..removeAt(i));
    final s = _selectedPoint;
    if (s != null && s >= _points.length) _selectedPoint = _points.length - 1;
    _stopPlaying();
    notifyListeners();
  }

  /// Point [i]'s transpose up or down by [by], within ±24.
  void transposePoint(int i, int by) {
    if (i < 0 || i >= _points.length) return;
    final p = _points[i];
    final t = (p.transpose + by).clamp(-kMaxSliceTranspose, kMaxSliceTranspose);
    if (t == p.transpose) return;
    _points = List.unmodifiable([..._points]..[i] = p.withTranspose(t));
    _selectedPoint = i;
    notifyListeners();
  }

  void selectPoint(int i) {
    if (i < 0 || i >= _points.length || i == _selectedPoint) return;
    _selectedPoint = i;
    notifyListeners();
  }

  /// Plays slice [i]'s range of the file (no transpose: that is heard
  /// after slicing), lit with a playhead while it plays.
  void audition(int i) {
    final p = _path;
    final n = frames;
    if (p == null || n == null || i < 0 || i >= sliceCount) return;
    // Nothing would play: nothing is lit.
    if (!editor.backend.capabilities.contains(Capabilities.audition)) return;
    final (start, end) = rangeOf(i, n);
    final ms = ((end - start) * 1000 / sampleRate).ceil();
    _playTimer?.cancel();
    _playing = i;
    _last = i;
    _plays++;
    if (_manual) _selectedPoint = i;
    _playTimer = Timer(Duration(milliseconds: ms.clamp(1, 30000)), () {
      _playTimer = null;
      _playing = null;
      if (!_disposed) notifyListeners();
    });
    onAudition?.call(p, (ms + 20).clamp(50, 30000), start, end);
    notifyListeners();
  }

  /// `ErrorReply{audition}`: nothing plays, so nothing is lit.
  void auditionFailed() {
    if (_playing == null) return;
    _stopPlaying(forget: false);
    notifyListeners();
  }

  /// The slice the bar's Play slice N plays: the one playing, else the
  /// selected point (manual), else the last played, else the first.
  int get current {
    final s = _manual ? _selectedPoint : null;
    for (final c in [_playing, s, _last]) {
      if (c != null && c < sliceCount) return c;
    }
    return 0;
  }

  /// Whether Slice into N can go: a one-drum Kit, the file read, no list
  /// change waiting.
  bool get canSlice =>
      _path != null &&
      frames != null &&
      editor.drumCount == 1 &&
      editor.canEditKit &&
      sliceCount >= (_manual ? 1 : kMinSlices);

  /// Slice into N: `SliceSample` on the Editor Kit; its `KitChanged`
  /// closes the view, its refusal leaves it open.
  Future<void> slice() async {
    final p = _path;
    if (!canSlice || p == null) return;
    _stopPlaying();
    await editor.sliceSample(
      p,
      count: _manual ? 0 : count,
      points: _manual
          ? [for (final pt in _points) (pt.start, pt.transpose)]
          : const [],
      then: (_) => close(),
    );
  }

  /// Stops the playhead; with [forget] the bar starts again from slice 1
  /// (the slices changed).
  void _stopPlaying({bool forget = true}) {
    _playTimer?.cancel();
    _playTimer = null;
    _playing = null;
    if (forget) _last = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _playTimer?.cancel();
    super.dispose();
  }
}
