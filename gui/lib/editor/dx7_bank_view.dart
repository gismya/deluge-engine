import 'dart:async';

import 'package:deluge_engine_gui/model/dx7.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// From this width the banks sit left of the voices; under it, above.
const double _kBanksBeside = 640;

/// A voice tile's height (a 44 dp control in a 48 dp row).
const double _kVoiceHeight = 48;

/// The narrowest a voice tile gets before the grid drops a column.
const double _kVoiceMinWidth = 220;

/// Load from a bank… (spec-v2 §13.4), in the editing area: the `DX7/`
/// folder's banks on the left, the picked bank's voices as a grid. A tap
/// loads the voice at once (one undo step) and plays it, so the user can
/// tap through a bank. Done closes it.
class Dx7BankView extends StatelessWidget {
  const Dx7BankView({super.key, required this.editor});

  final EditorModel editor;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([editor.dx7, editor.samples]),
    builder: (context, _) {
      final p = editor.dx7.picker;
      if (p == null) return const SizedBox.shrink();
      return LayoutBuilder(builder: (context, box) => _build(context, p, box));
    },
  );

  Widget _build(BuildContext context, Dx7Picker p, BoxConstraints box) {
    final t = AppTokens.of(context);
    final e = editor;
    final beside = box.maxWidth >= _kBanksBeside;
    final side = beside ? 20.0 : 16.0;
    final listing = e.samples.listing(p.folder);
    final bank = e.dx7.shownBank(listing);
    final banks = _Banks(editor: e, picker: p, listing: listing, bank: bank);
    final voices = _Voices(editor: e, bank: bank);
    final d = e.drum;
    return Container(
      key: const ValueKey('dx7-bank-view'),
      color: t.bg0,
      padding: EdgeInsets.fromLTRB(side, 16, side, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.piano_outlined, size: 24, color: t.text3),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Load a DX7 voice',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.title.copyWith(fontSize: 20),
                    ),
                    Text(
                      'into ${d != null ? e.drumName(d) : e.name}  ·  '
                      "Oscillator 1  ·  from the card's DX7 folder",
                      key: const ValueKey('dx7-bank-for'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.cap,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AppButton(
                'Done',
                key: const ValueKey('dx7-done'),
                kind: BtnKind.primary,
                onTap: e.dx7.closePicker,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: beside
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: box.maxWidth >= 1000 ? 240 : 200,
                        child: banks,
                      ),
                      const SizedBox(width: 20),
                      Expanded(child: voices),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: 170, child: banks),
                      const SizedBox(height: 8),
                      Expanded(child: voices),
                    ],
                  ),
          ),
          const SizedBox(height: 8),
          Text(
            d == null
                ? 'A tap loads the voice into the oscillator and plays C3, so '
                      'you can tap through a bank. Each load is one undo step.'
                : 'A tap loads the voice into the drum and plays it, so you '
                      'can tap through a bank. Each load is one undo step.',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.cap,
          ),
        ],
      ),
    );
  }
}

/// The folder's banks (and its folders): a tap shows a bank's voices.
class _Banks extends StatelessWidget {
  const _Banks({
    required this.editor,
    required this.picker,
    required this.listing,
    required this.bank,
  });

  final EditorModel editor;
  final Dx7Picker picker;
  final pb.FolderListing? listing;
  final String? bank;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final s = editor.samples;
    final folder = picker.folder;
    final l = listing;
    final files = [
      for (final f in l?.files ?? const <pb.FileEntry>[])
        if (isDx7BankFile(f.name)) f,
    ];
    final Widget body;
    if (l == null) {
      final error = s.listingError(folder);
      body = Text(
        error == null
            ? 'Reading $folder…'
            : folder == kDx7Folder
            ? 'The card has no DX7 folder: put .syx banks in DX7/ ($error)'
            : "Couldn't list $folder: $error",
        key: const ValueKey('dx7-listing-note'),
        style: t.small.copyWith(color: error == null ? null : t.err),
      );
    } else {
      body = ListView(
        primary: false,
        children: [
          if (folder != kDx7Folder)
            _BankRow(
              key: const ValueKey('dx7-up'),
              icon: Icons.arrow_upward_rounded,
              label: folderOf(folder).split('/').last,
              on: false,
              onTap: () => editor.dx7.goTo(folderOf(folder)),
            ),
          for (final f in l.folders)
            _BankRow(
              key: ValueKey('dx7-folder-${f.name}'),
              icon: Icons.folder_outlined,
              label: f.name,
              on: false,
              onTap: () => editor.dx7.goTo('$folder/${f.name}'),
            ),
          for (final f in files)
            _BankRow(
              key: ValueKey('dx7-bank-${f.name}'),
              icon: Icons.inventory_2_outlined,
              label: f.name,
              on: bank == '$folder/${f.name}',
              onTap: () => editor.dx7.pickBank('$folder/${f.name}'),
            ),
          if (files.isEmpty && l.folders.isEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text('No .syx banks in $folder', style: t.small),
            ),
        ],
      );
    }
    final n = files.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(
          '${folder.split('/').last}  ·  ${n == 1 ? '1 bank' : '$n banks'}',
        ),
        const SizedBox(height: 6),
        Expanded(child: body),
      ],
    );
  }
}

class _BankRow extends StatelessWidget {
  const _BankRow({
    super.key,
    required this.icon,
    required this.label,
    required this.on,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return HoverBox(
      onTap: onTap,
      builder: (_, hovered) => Container(
        height: 48,
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: on ? t.bg3 : (hovered ? t.bg2 : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: on ? t.text : t.text3),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.body.copyWith(color: on ? t.text : t.text2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bank [bank]'s voices as a grid, the voice the sound plays lit.
class _Voices extends StatelessWidget {
  const _Voices({required this.editor, required this.bank});

  final EditorModel editor;
  final String? bank;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final path = bank;
    if (path == null) {
      return Text('Pick a bank', style: t.small);
    }
    final names = editor.dx7.bank(path);
    final error = editor.dx7.bankError(path);
    final title = SectionLabel(
      '${sampleFileName(path)}  ·  '
      '${names == null ? '' : '${names.length} voices'}',
    );
    if (names == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          const SizedBox(height: 8),
          Text(
            error == null
                ? 'Reading ${sampleFileName(path)}…'
                : "Couldn't read ${sampleFileName(path)}: $error",
            key: const ValueKey('dx7-bank-note'),
            style: t.small.copyWith(color: error == null ? null : t.err),
          ),
        ],
      );
    }
    final loaded = editor.dx7.loaded;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        const SizedBox(height: 8),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final columns = (box.maxWidth / _kVoiceMinWidth).floor().clamp(
                1,
                4,
              );
              final rows = (names.length / columns).ceil();
              return ListView.builder(
                primary: false,
                itemCount: rows,
                itemExtent: _kVoiceHeight + 6,
                itemBuilder: (context, r) => Row(
                  children: [
                    for (var c = 0; c < columns; c++) ...[
                      if (c > 0) const SizedBox(width: 6),
                      Expanded(
                        child: r * columns + c < names.length
                            ? _Voice(
                                editor: editor,
                                bank: path,
                                index: r * columns + c,
                                name: names[r * columns + c],
                                on:
                                    loaded?.path == path &&
                                    loaded?.index == r * columns + c,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Voice extends StatelessWidget {
  const _Voice({
    required this.editor,
    required this.bank,
    required this.index,
    required this.name,
    required this.on,
  });

  final EditorModel editor;
  final String bank;
  final int index;
  final String name;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return HoverBox(
      key: ValueKey('dx7-voice-$index'),
      tooltip: 'Load ${name.isEmpty ? 'voice ${index + 1}' : name} and play it',
      onTap: () => unawaited(editor.dx7.load(bank, index)),
      builder: (_, hovered) => Container(
        height: _kVoiceHeight,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: on ? t.accentSoft : (hovered ? t.bg3 : t.bg1),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: on ? t.accentLine : t.line),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 26,
              child: Text(
                '${index + 1}',
                maxLines: 1,
                style: t.numSmall.copyWith(color: t.text3),
              ),
            ),
            Expanded(
              child: Text(
                name.isEmpty ? '—' : name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.bodyM.copyWith(
                  fontWeight: FontWeight.w600,
                  color: on ? t.text : t.text2,
                ),
              ),
            ),
            if (on) Icon(Icons.volume_up_rounded, size: 18, color: t.accent),
          ],
        ),
      ),
    );
  }
}
