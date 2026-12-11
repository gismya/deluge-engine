import 'dart:async';

import 'package:deluge_engine_gui/editor/waveform.dart';
import 'package:deluge_engine_gui/editor/wavetable_panel.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// From this width the browser shows the highlighted file beside the list;
/// under it, below.
const double _kSideBySide = 760;

/// The sample browser in the editing area (spec-v2 §13.0, §13.2): the card
/// folder's breadcrumbs, its folders (with their file counts) and files
/// (with a small waveform and their size), and the highlighted file's
/// waveform. A tap on a file highlights and plays it; Use this sample
/// assigns it. In New Kit mode, Make a Kit opens a one-drum Kit that plays
/// it (spec-v2 §13.3), after [confirmDiscard] says yes.
class SampleBrowserView extends StatelessWidget {
  const SampleBrowserView({
    super.key,
    required this.editor,
    required this.confirmDiscard,
  });

  final EditorModel editor;

  /// Asks about the open sound's unsaved edits; true to go on.
  final Future<bool> Function() confirmDiscard;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: editor.samples,
    builder: (context, _) {
      final b = editor.samples.browser;
      if (b == null) return const SizedBox.shrink();
      return LayoutBuilder(builder: (context, box) => _build(context, b, box));
    },
  );

  Widget _build(BuildContext context, SampleBrowser b, BoxConstraints box) {
    final t = AppTokens.of(context);
    final s = editor.samples;
    final wide = box.maxWidth >= _kSideBySide;
    final side = wide ? 20.0 : 16.0;
    final list = _FileList(editor: editor, browser: b);
    final preview = _Preview(
      editor: editor,
      browser: b,
      confirmDiscard: confirmDiscard,
    );
    return Container(
      key: const ValueKey('sample-browser'),
      color: t.bg0,
      padding: EdgeInsets.fromLTRB(side, 16, side, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context, b, wide),
          const SizedBox(height: 10),
          _Crumbs(samples: s, folder: b.folder),
          if (b.message != null) ...[
            const SizedBox(height: 8),
            Text(
              b.message!,
              key: const ValueKey('browser-message'),
              style: t.small.copyWith(color: t.ok),
            ),
          ],
          const SizedBox(height: 8),
          Expanded(
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 5, child: list),
                      const SizedBox(width: 16),
                      Expanded(flex: 4, child: preview),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: list),
                      const SizedBox(height: 12),
                      SizedBox(height: 250, child: preview),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, SampleBrowser b, bool wide) {
    final t = AppTokens.of(context);
    final e = editor;
    final newKit = b.mode == BrowserMode.newKit;
    final wavetable = b.mode == BrowserMode.wavetable;
    final d = e.drum;
    final forWhat = newKit
        ? 'a Kit with one drum that plays it, ready to slice'
        : 'for ${d != null ? e.drumName(d) : e.name}  ·  Oscillator ${b.osc}';
    return Row(
      children: [
        Icon(
          wavetable ? Icons.view_in_ar_outlined : Icons.photo_library_outlined,
          size: 24,
          color: t.text3,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                newKit
                    ? 'New Kit from a sample'
                    : wavetable
                    ? 'Choose a wavetable'
                    : 'Choose a sample',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.title.copyWith(fontSize: 20),
              ),
              Text(
                forWhat,
                key: const ValueKey('browser-for'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.cap,
              ),
            ],
          ),
        ),
        if (b.mode == BrowserMode.assign)
          AppButton(
            wide ? 'Add sample…' : 'Add…',
            key: const ValueKey('browser-add'),
            icon: Icons.upload_file_outlined,
            tooltip: 'Copy a WAV from this computer into the card and use it',
            onTap: e.samples.importing
                ? null
                : () => unawaited(e.samples.addSample(osc: b.osc)),
          ),
        const SizedBox(width: 4),
        AppIconButton(
          Icons.close_rounded,
          key: const ValueKey('browser-close'),
          filled: true,
          tooltip: 'Close the browser',
          onTap: e.samples.closeBrowser,
        ),
      ],
    );
  }
}

/// The folder's path as crumbs: a tap on one goes up to it.
class _Crumbs extends StatelessWidget {
  const _Crumbs({required this.samples, required this.folder});

  final SamplesModel samples;
  final String folder;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final parts = folder.split('/');
    final children = <Widget>[];
    for (var i = 0; i < parts.length; i++) {
      final last = i == parts.length - 1;
      final at = parts.sublist(0, i + 1).join('/');
      if (i > 0) {
        children.add(
          Icon(Icons.chevron_right_rounded, size: 18, color: t.text3),
        );
      }
      children.add(
        last
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  parts[i],
                  key: ValueKey('browser-crumb-$i'),
                  maxLines: 1,
                  style: t.bodyM.copyWith(fontWeight: FontWeight.w600),
                ),
              )
            : HoverBox(
                key: ValueKey('browser-crumb-$i'),
                onTap: () => samples.goTo(at),
                builder: (_, hovered) => hitBox(
                  Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: hovered ? t.bg3 : t.bg2,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      parts[i],
                      maxLines: 1,
                      style: t.bodyM.copyWith(color: t.text2),
                    ),
                  ),
                ),
              ),
      );
    }
    return SingleChildScrollView(
      primary: false,
      scrollDirection: Axis.horizontal,
      child: Row(children: children),
    );
  }
}

/// The folder's folders, then its files.
class _FileList extends StatelessWidget {
  const _FileList({required this.editor, required this.browser});

  final EditorModel editor;
  final SampleBrowser browser;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = editor.samples;
    final folder = browser.folder;
    final listing = s.listing(folder);
    if (listing == null) {
      final error = s.listingError(folder);
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          error == null ? 'Reading $folder…' : "Couldn't list $folder: $error",
          key: const ValueKey('browser-listing-note'),
          style: t.small.copyWith(color: error == null ? null : t.err),
        ),
      );
    }
    if (listing.folders.isEmpty && listing.files.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text('No samples in $folder', style: t.small),
      );
    }
    final rows = [
      for (final f in listing.folders)
        _FolderRow(samples: s, folder: folder, entry: f),
      for (final f in listing.files)
        _FileRow(
          samples: s,
          path: '$folder/${f.name}',
          entry: f,
          on: browser.highlighted == '$folder/${f.name}',
          added: browser.added == '$folder/${f.name}',
        ),
    ];
    return ListView(primary: false, children: rows);
  }
}

class _FolderRow extends StatelessWidget {
  const _FolderRow({
    required this.samples,
    required this.folder,
    required this.entry,
  });

  final SamplesModel samples;
  final String folder;
  final pb.FolderEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final n = entry.fileCount;
    return _Row(
      key: ValueKey('browser-folder-${entry.name}'),
      on: false,
      onTap: () => samples.goTo('$folder/${entry.name}'),
      children: [
        Icon(Icons.folder_outlined, size: 20, color: t.text3),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            entry.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.body,
          ),
        ),
        Text(n == 1 ? '1 file' : '$n files', style: t.cap),
        const SizedBox(width: 6),
        Icon(Icons.chevron_right_rounded, size: 20, color: t.text3),
      ],
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.samples,
    required this.path,
    required this.entry,
    required this.on,
    required this.added,
  });

  final SamplesModel samples;
  final String path;
  final pb.FileEntry entry;
  final bool on;
  final bool added;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return _Row(
      key: ValueKey('browser-file-${entry.name}'),
      on: on,
      onTap: () => samples.highlight(path),
      children: [
        Icon(
          on ? Icons.volume_up_rounded : Icons.audio_file_outlined,
          size: 20,
          color: on ? t.accent : t.text3,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            entry.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.body.copyWith(color: on ? t.text : t.text2),
          ),
        ),
        if (added) ...[
          Tag('Added', key: const ValueKey('browser-added'), color: t.ok),
          const SizedBox(width: 8),
        ],
        MiniWaveform(samples: samples, path: path, width: 64, on: on),
        SizedBox(
          width: 76,
          child: Text(
            sampleSize(entry.size.toInt()),
            textAlign: TextAlign.right,
            maxLines: 1,
            style: t.numSmall,
          ),
        ),
      ],
    );
  }
}

/// A browser row, lit when [on].
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.on,
    required this.onTap,
    required this.children,
  });

  final bool on;
  final VoidCallback onTap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return HoverBox(
      onTap: onTap,
      builder: (_, hovered) => Container(
        height: 52,
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: on ? t.accentSoft : (hovered ? t.bg2 : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: on ? t.accentLine : Colors.transparent),
        ),
        child: Row(children: children),
      ),
    );
  }
}

/// The highlighted file: its name and facts, its waveform, Play again, and
/// Use this sample (Done after Add sample…, Make a Kit in New Kit mode).
class _Preview extends StatelessWidget {
  const _Preview({
    required this.editor,
    required this.browser,
    required this.confirmDiscard,
  });

  final EditorModel editor;
  final SampleBrowser browser;
  final Future<bool> Function() confirmDiscard;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = editor.samples;
    final path = browser.highlighted;
    final wave = path == null ? null : s.waveform(path);
    final newKit = browser.mode == BrowserMode.newKit;
    final wavetable = browser.mode == BrowserMode.wavetable;
    final done = path != null && path == browser.added;
    final Widget action;
    if (newKit) {
      action = AppButton(
        'Make a Kit',
        key: const ValueKey('browser-make-kit'),
        icon: Icons.grid_view_rounded,
        kind: BtnKind.primary,
        onTap: path == null
            ? null
            : () async {
                if (await confirmDiscard()) await s.makeKit();
              },
      );
    } else if (done) {
      action = AppButton(
        'Done',
        key: const ValueKey('browser-done'),
        icon: Icons.check_rounded,
        kind: BtnKind.primary,
        onTap: s.closeBrowser,
      );
    } else {
      action = AppButton(
        wavetable ? 'Use this wavetable' : 'Use this sample',
        key: const ValueKey('browser-use'),
        icon: Icons.check_rounded,
        kind: BtnKind.primary,
        onTap: path == null ? null : () => unawaited(s.useHighlighted()),
      );
    }
    return Container(
      key: const ValueKey('browser-preview'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: t.bg1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: t.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            path == null ? 'No file chosen' : sampleFileName(path),
            key: const ValueKey('browser-preview-name'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.title,
          ),
          Text(
            path == null
                ? 'Tap a file to hear it'
                : s.waveformError(path) != null
                ? 'No waveform: ${s.waveformError(path)}'
                : wavetable
                ? wavetableFacts(wave, s.sizeOf(path))
                : sampleFacts(wave, s.sizeOf(path)),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.cap,
          ),
          const SizedBox(height: 10),
          Expanded(
            // A wavetable shows its cycles, the oscillator's wave index lit.
            child: wavetable && path != null && cyclesOf(wave) > 0
                ? WavetableView(
                    samples: s,
                    path: path,
                    fraction: waveIndexFraction(editor, browser.osc),
                  )
                : Container(
                    decoration: BoxDecoration(
                      color: t.bg0,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: t.line),
                    ),
                    child: CustomPaint(
                      painter: WaveformPainter(
                        wave: wave,
                        from: 0,
                        to: wave?.frames.toInt() ?? 0,
                        color: t.accent,
                        centreLine: t.line,
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              AppButton(
                'Play again',
                key: const ValueKey('browser-play-again'),
                icon: Icons.play_arrow_rounded,
                kind: BtnKind.ghost,
                onTap: path == null ? null : s.playAgain,
              ),
              const Spacer(),
              action,
            ],
          ),
        ],
      ),
    );
  }
}
