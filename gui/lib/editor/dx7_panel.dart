import 'dart:math' as math;

import 'package:deluge_engine_gui/catalogue/catalogue.g.dart';
import 'package:deluge_engine_gui/catalogue/values.dart';
import 'package:deluge_engine_gui/editor/controls.dart';
import 'package:deluge_engine_gui/editor/detail_pane.dart';
import 'package:deluge_engine_gui/model/dx7.dart';
import 'package:deluge_engine_gui/model/editor_model.dart';
import 'package:deluge_engine_gui/model/samples.dart';
import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// The envelope drawing's height in the DX7 panel.
const double kDx7EnvelopeHeight = 84;

/// Under this width the six operator tiles take two rows.
const double _kTilesOneRow = 460;

/// The voice's Settings shown after the operators, by section: the
/// catalogue's DX7 subtree (E54) less the operators, the algorithm,
/// feedback and name, which the panel shows its own way.
const List<(String, List<String>)> _kVoiceSections = [
  (
    'LFO',
    [
      '$kDx7Patch.lfoSpeed',
      '$kDx7Patch.lfoDelay',
      '$kDx7Patch.lfoPitchModDepth',
      '$kDx7Patch.lfoAmpModDepth',
      '$kDx7Patch.lfoWaveform',
      '$kDx7Patch.lfoKeySync',
      '$kDx7Patch.pitchModSensitivity',
    ],
  ),
  (
    'Pitch envelope',
    [
      '$kDx7Patch.pitchRate1',
      '$kDx7Patch.pitchRate2',
      '$kDx7Patch.pitchRate3',
      '$kDx7Patch.pitchRate4',
      '$kDx7Patch.pitchLevel1',
      '$kDx7Patch.pitchLevel2',
      '$kDx7Patch.pitchLevel3',
      '$kDx7Patch.pitchLevel4',
    ],
  ),
  (
    'Voice',
    ['$kDx7Patch.transpose', '$kDx7Patch.oscKeySync', 'osc1.dx7randomdetune'],
  ),
];

/// An operator's parameters in the order the panel lists them: level and
/// frequency first, then the envelope, then the scaling.
const List<String> _kOperatorOrder = [
  'outputLevel',
  'oscMode',
  'freqCoarse',
  'freqFine',
  'detune',
  'rate1',
  'rate2',
  'rate3',
  'rate4',
  'level1',
  'level2',
  'level3',
  'level4',
  'breakPoint',
  'leftDepth',
  'rightDepth',
  'leftCurve',
  'rightCurve',
  'rateScaling',
  'ampModSensitivity',
  'velocitySensitivity',
];

/// Operator [k]'s Settings (E54's `op<k>.*`): [_kOperatorOrder]'s first,
/// then any other the catalogue has.
List<CatalogueSetting> dx7OperatorSettings(int k) {
  final all = [
    for (final s in catalogueSettings)
      if (s.name.startsWith('$kDx7Patch.op$k.')) s,
  ];
  int rank(CatalogueSetting s) {
    final i = _kOperatorOrder.indexOf(s.name.split('.').last);
    return i < 0 ? _kOperatorOrder.length : i;
  }

  return all..sort((a, b) => rank(a).compareTo(rank(b)));
}

/// An operator's frequency as the DX7 shows it: `×2`, `×0.5`, `×1.41` for
/// a ratio, `100 Hz` fixed.
String dx7Frequency({
  required bool fixed,
  required int coarse,
  required int fine,
}) {
  if (fixed) {
    final hz = math.pow(10, (coarse % 4) + fine / 100).toDouble();
    return '${hz < 10
        ? hz.toStringAsFixed(2)
        : hz < 100
        ? hz.toStringAsFixed(1)
        : hz.round()} Hz';
  }
  final r = (coarse == 0 ? 0.5 : coarse.toDouble()) * (1 + fine / 100);
  if (r == r.roundToDouble()) return '×${r.round()}';
  var text = r.toStringAsFixed(2);
  while (text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  return '×$text';
}

/// A DX7 oscillator's voice, under its Type (spec-v2 §13.4): the voice
/// (name, bank, voice n of 32) with **Load from a bank…**, Algorithm and
/// Feedback, six operator tiles that select an operator, its envelope
/// drawn from its rates and levels, its settings, then the LFO, the pitch
/// envelope and the rest of the voice. Every value is a Setting row.
class Dx7Panel extends StatelessWidget {
  const Dx7Panel({super.key, required this.editor, this.compact = false});

  final EditorModel editor;
  final bool compact;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: editor.dx7,
    builder: (context, _) => _build(context),
  );

  Widget _row(CatalogueSetting? s) {
    if (s == null) return const SizedBox.shrink();
    return SettingRow(
      key: ValueKey('setting-${s.name}'),
      editor: editor,
      setting: s,
      compact: compact,
      selected: editor.selected == s.name,
      onSelect: () => editor.selectSetting(s.name),
    );
  }

  Widget _build(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final op = e.dx7.op;
    final rows = <Widget>[
      _header(context),
      const SizedBox(height: 8),
      _row(settingNamed('$kDx7Patch.algorithm')),
      _row(settingNamed('$kDx7Patch.feedback')),
      const SizedBox(height: 8),
      const SectionLabel('Operators'),
      const SizedBox(height: 6),
      _OperatorTiles(editor: e),
      const SizedBox(height: 12),
      _Envelope(editor: e, op: op),
      const SizedBox(height: 8),
      for (final s in dx7OperatorSettings(op)) _row(s),
      for (final (title, names) in _kVoiceSections) ...[
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: SectionLabel(title),
        ),
        for (final n in names) _row(settingNamed(n)),
      ],
    ];
    return Container(
      key: const ValueKey('dx7-panel'),
      margin: const EdgeInsets.only(top: 4, bottom: 12),
      padding: EdgeInsets.fromLTRB(12, 12, compact ? 12 : 16, 12),
      decoration: BoxDecoration(
        color: t.bg1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: t.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }

  Widget _header(BuildContext context) {
    final t = AppTokens.of(context);
    final e = editor;
    final name = (e.value('$kDx7Patch.name')?.text ?? '').trimRight();
    final from = e.dx7.loaded;
    final banks = e.dx7.offered;
    return Row(
      children: [
        Icon(Icons.piano_outlined, size: 22, color: t.text3),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                name.isEmpty ? 'Unnamed voice' : name,
                key: const ValueKey('dx7-name'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.bodyM.copyWith(fontWeight: FontWeight.w600),
              ),
              Text(
                from == null
                    ? 'The voice the sound holds'
                    : '${from.path}  ·  voice ${from.index + 1} of '
                          '${e.dx7.bank(from.path)?.length ?? 32}',
                key: const ValueKey('dx7-source'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.cap,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        AppButton(
          compact ? 'Load…' : 'Load from a bank…',
          key: const ValueKey('dx7-load'),
          icon: Icons.folder_outlined,
          tooltip: banks
              ? "Load a voice from a .syx bank in the card's DX7 folder"
              : "This Engine doesn't read DX7 banks",
          onTap: banks ? e.dx7.openPicker : null,
        ),
      ],
    );
  }
}

/// The six operators as tiles: name, level arc and frequency. A tap shows
/// that operator.
class _OperatorTiles extends StatelessWidget {
  const _OperatorTiles({required this.editor});

  final EditorModel editor;

  int _num(String name) => editor.value(name)?.number.toInt() ?? 0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final tiles = [for (var k = 1; k <= 6; k++) _tile(context, k)];
      if (box.maxWidth >= _kTilesOneRow) {
        return Row(
          children: [
            for (var k = 0; k < 6; k++) ...[
              if (k > 0) const SizedBox(width: 6),
              Expanded(child: tiles[k]),
            ],
          ],
        );
      }
      return Column(
        children: [
          for (final row in [tiles.sublist(0, 3), tiles.sublist(3)])
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  for (var k = 0; k < 3; k++) ...[
                    if (k > 0) const SizedBox(width: 6),
                    Expanded(child: row[k]),
                  ],
                ],
              ),
            ),
        ],
      );
    },
  );

  Widget _tile(BuildContext context, int k) {
    final t = AppTokens.of(context);
    final p = '$kDx7Patch.op$k';
    final on = editor.dx7.op == k;
    final level = _num('$p.outputLevel');
    final freq = dx7Frequency(
      fixed: _num('$p.oscMode') == 1,
      coarse: _num('$p.freqCoarse'),
      fine: _num('$p.freqFine'),
    );
    return HoverBox(
      key: ValueKey('dx7-op-$k'),
      tooltip: 'Operator $k: level $level, $freq',
      onTap: () => editor.dx7.selectOp(k),
      builder: (_, hovered) => Container(
        height: 76,
        decoration: BoxDecoration(
          color: on ? t.accentSoft : (hovered ? t.bg3 : t.bg2),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: on ? t.accentLine : t.line),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'Op $k',
              maxLines: 1,
              style: t.bodyM.copyWith(
                fontWeight: FontWeight.w600,
                color: on ? t.text : t.text2,
              ),
            ),
            KnobArc(fraction: level / 99, selected: on, size: 26),
            Text(freq, maxLines: 1, style: t.cap),
          ],
        ),
      ),
    );
  }
}

/// Operator [op]'s envelope, drawn from its four rates and levels: from
/// level 4 to level 1 at rate 1, to level 2, to level 3 where it holds,
/// then back to level 4 at rate 4. A faster rate is a shorter segment.
class _Envelope extends StatelessWidget {
  const _Envelope({required this.editor, required this.op});

  final EditorModel editor;
  final int op;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final p = '$kDx7Patch.op$op';
    int num(String n) => editor.value('$p.$n')?.number.toInt() ?? 0;
    final rates = [for (var i = 1; i <= 4; i++) num('rate$i')];
    final levels = [for (var i = 1; i <= 4; i++) num('level$i')];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: SectionLabel(
                'Operator $op  ·  envelope',
                key: const ValueKey('dx7-envelope-title'),
              ),
            ),
            Flexible(
              child: Text(
                'R ${rates.join(' ')}   L ${levels.join(' ')}',
                key: const ValueKey('dx7-envelope-values'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.numSmall.copyWith(color: t.text3),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          height: kDx7EnvelopeHeight,
          decoration: BoxDecoration(
            color: t.bg0,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: t.line),
          ),
          child: CustomPaint(
            key: const ValueKey('dx7-envelope'),
            painter: Dx7EnvelopePainter(
              rates: rates,
              levels: levels,
              color: t.accent,
            ),
          ),
        ),
      ],
    );
  }
}

/// A DX7 envelope from [rates] and [levels] (four each, 0 to 99).
class Dx7EnvelopePainter extends CustomPainter {
  Dx7EnvelopePainter({
    required this.rates,
    required this.levels,
    required this.color,
  });

  final List<int> rates;
  final List<int> levels;
  final Color color;

  /// The hold at level 3, as a share of a slow segment.
  static const double _hold = 1.2;

  @override
  void paint(Canvas canvas, Size size) {
    double len(int rate) => 0.15 + (99 - rate.clamp(0, 99)) / 99;
    final segments = [len(rates[0]), len(rates[1]), len(rates[2]), _hold];
    segments.add(len(rates[3]));
    final total = segments.fold<double>(0, (a, b) => a + b);
    const pad = 6.0;
    final w = size.width - 2 * pad;
    final h = size.height - 2 * pad;
    double y(int level) => pad + h - level.clamp(0, 99) / 99 * h;
    final points = <Offset>[Offset(pad, y(levels[3]))];
    var x = pad;
    final targets = [levels[0], levels[1], levels[2], levels[2], levels[3]];
    for (var i = 0; i < segments.length; i++) {
      x += segments[i] / total * w;
      points.add(Offset(x, y(targets[i])));
    }
    final line = Path()..addPolygon(points, false);
    final fill = Path()
      ..addPolygon([
        Offset(pad, pad + h),
        ...points,
        Offset(points.last.dx, pad + h),
      ], true);
    canvas.drawPath(fill, Paint()..color = color.withValues(alpha: 0.16));
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(Dx7EnvelopePainter old) =>
      old.color != color ||
      !_same(old.rates, rates) ||
      !_same(old.levels, levels);

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// The name of DX7 bank [path] (`DX7/Hand Made 1.SYX`: `Hand Made 1.SYX`).
String dx7BankName(String path) => sampleFileName(path);
