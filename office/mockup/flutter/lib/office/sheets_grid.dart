import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../tokens.dart';
import 'common.dart';

const _cols = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M'];
const _rowCount = 30;
const _colW = 100.0;
const _rowH = 24.0;
const _headW = 44.0;

const _months = [
  'Jan',
  'Feb',
  'Mär',
  'Apr',
  'Mai',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Okt',
  'Nov',
  'Dez',
];
// Revenue sums to 412.300 € (status bar: Mittelwert 34.358 €, Summe 412.300 €).
const _revenue = [
  28400,
  30200,
  31800,
  33500,
  34500,
  35100,
  33900,
  32600,
  36200,
  37800,
  38900,
  39400,
];
const _costs = [
  24100,
  25000,
  26300,
  27400,
  28150,
  28700,
  27900,
  26800,
  29100,
  30200,
  31000,
  31300,
];

/// de-DE currency without decimals: "34.500 €".
String _eur(int v) {
  final s = v.abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return '${v < 0 ? '-' : ''}$b\u00a0€';
}

/// de-DE percent with one decimal: "18,4 %".
String _pct(double v) =>
    '${(v * 100).toStringAsFixed(1).replaceAll('.', ',')}\u00a0%';

typedef _Cell = ({String v, bool num, bool bold});

List<List<_Cell>> _buildData() {
  _Cell c(String v, {bool num = false, bool bold = false}) =>
      (v: v, num: num, bold: bold);
  final rows = <List<_Cell>>[
    [
      for (final h in ['Monat', 'Umsatz', 'Kosten', 'Gewinn', 'Marge'])
        c(h, bold: true),
    ],
  ];
  for (var i = 0; i < 12; i++) {
    final g = _revenue[i] - _costs[i];
    rows.add([
      c(_months[i]),
      c(_eur(_revenue[i]), num: true),
      c(_eur(_costs[i]), num: true),
      c(_eur(g), num: true),
      c(_pct(g / _revenue[i]), num: true),
    ]);
  }
  final r = _revenue.reduce((a, b) => a + b);
  final k = _costs.reduce((a, b) => a + b);
  rows.add([
    c('Summe', bold: true),
    c(_eur(r), num: true, bold: true),
    c(_eur(k), num: true, bold: true),
    c(_eur(r - k), num: true, bold: true),
    c(_pct((r - k) / r), num: true, bold: true),
  ]);
  return rows;
}

final _data = _buildData();
const _selCol = 2; // C
const _selRow = 7;

class SheetsGrid extends StatelessWidget {
  const SheetsGrid({super.key});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return ColoredBox(
      color: pal.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _FormulaBar(),
          Expanded(
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                maxWidth: double.infinity,
                maxHeight: double.infinity,
                child: _Grid(pal: pal, accent: context.accent),
              ),
            ),
          ),
          const _SheetTabs(),
        ],
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({required this.pal, required this.accent});

  final Pal pal;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final head = BoxDecoration(
      color: pal.muted,
      border: Border(
        right: BorderSide(color: pal.border),
        bottom: BorderSide(color: pal.border),
      ),
    );
    final headSel = BoxDecoration(
      color: Color.alphaBlend(accent.withValues(alpha: 0.12), pal.muted),
      border: Border(
        right: BorderSide(color: pal.border),
        bottom: BorderSide(color: pal.border),
      ),
    );
    const cellDeco = BoxDecoration(
      color: PageColors.page,
      border: Border(
        right: BorderSide(color: PageColors.border),
        bottom: BorderSide(color: PageColors.border),
      ),
    );

    Widget headCell(String text, double w, bool sel) => Container(
      width: w,
      height: _rowH,
      alignment: Alignment.center,
      decoration: sel ? headSel : head,
      child: Text(
        text,
        style: xs(
          weight: sel ? 500 : 400,
          color: sel ? accent : pal.mutedForeground,
        ),
      ),
    );

    return SizedBox(
      width: _headW + _cols.length * _colW,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(width: _headW, height: _rowH, decoration: head),
                  for (var i = 0; i < _cols.length; i++)
                    headCell(_cols[i], _colW, i == _selCol),
                ],
              ),
              for (var r = 0; r < _rowCount; r++)
                Row(
                  children: [
                    headCell('${r + 1}', _headW, r + 1 == _selRow),
                    for (var ci = 0; ci < _cols.length; ci++)
                      Builder(
                        builder: (context) {
                          final cell = r < _data.length && ci < _data[r].length
                              ? _data[r][ci]
                              : null;
                          return Container(
                            width: _colW,
                            height: _rowH,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            alignment: cell != null && cell.num
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            decoration: cellDeco,
                            child: cell == null
                                ? null
                                : Text(
                                    cell.v,
                                    softWrap: false,
                                    overflow: TextOverflow.clip,
                                    style: ts(
                                      13,
                                      weight: cell.bold ? 600 : 400,
                                      color: PageColors.foreground,
                                    ),
                                  ),
                          );
                        },
                      ),
                  ],
                ),
            ],
          ),
          // Selection C7: 2px accent border plus fill handle.
          Positioned(
            left: _headW + _selCol * _colW - 1,
            top: _rowH * _selRow - 1,
            width: _colW + 1,
            height: _rowH + 1,
            child: IgnorePointer(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: accent, width: 2),
                      ),
                    ),
                  ),
                  Positioned(
                    right: -2,
                    bottom: -2,
                    width: 6,
                    height: 6,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: accent,
                        border: Border.all(color: PageColors.page),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FormulaBar extends StatelessWidget {
  const _FormulaBar();

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    BoxDecoration box() => BoxDecoration(
      border: Border.all(color: pal.border),
      borderRadius: BorderRadius.circular(6),
    );
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: pal.background,
        border: Border(bottom: BorderSide(color: pal.border)),
      ),
      child: halfPixelDown(
        Row(
          children: [
            Container(
              width: 88,
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              alignment: Alignment.centerLeft,
              decoration: box(),
              child: Text('C7', style: xs(mono: true, color: pal.foreground)),
            ),
            const SizedBox(width: 4),
            const VLine(height: 20, margin: 4),
            const SizedBox(width: 4),
            const IconBtn(LucideIcons.x, label: 'Abbrechen'),
            const SizedBox(width: 4),
            const IconBtn(LucideIcons.check, label: 'Eingeben'),
            const SizedBox(width: 4),
            SizedBox(
              width: 28,
              child: Center(
                child: Text(
                  'fx',
                  style: ts(
                    13,
                    mono: true,
                    italic: true,
                    color: pal.mutedForeground,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.centerLeft,
                decoration: box(),
                child: Text(
                  '=SUMME(C2:C6)',
                  style: xs(mono: true, color: pal.foreground),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetTabs extends StatelessWidget {
  const _SheetTabs();

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final accent = context.accent;
    const tabs = ['Budget 2027', 'Kosten', 'Diagramme'];
    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: 4, right: 12),
      decoration: BoxDecoration(
        color: pal.background,
        border: Border(top: BorderSide(color: pal.border)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(
            child: IconBtn(LucideIcons.plus, label: 'Neues Blatt', size: 24),
          ),
          const SizedBox(width: 4),
          for (var i = 0; i < tabs.length; i++)
            if (i == 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: pal.background,
                  border: Border.symmetric(
                    vertical: BorderSide(color: pal.border),
                  ),
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Text(
                      tabs[i],
                      style: xs(weight: 500, color: pal.foreground),
                    ),
                    // -mt-px: the active tab covers the top border.
                    Positioned(
                      left: -13,
                      right: -13,
                      top: -1,
                      height: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: pal.background,
                          border: Border.symmetric(
                            vertical: BorderSide(color: pal.border),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: -12,
                      right: -12,
                      bottom: 0,
                      height: 2,
                      child: ColoredBox(color: accent),
                    ),
                  ],
                ),
              )
            else
              Hover(
                onTap: () {},
                builder: (context, hovered) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Center(
                    child: Text(
                      tabs[i],
                      style: xs(
                        color: hovered ? pal.foreground : pal.mutedForeground,
                      ),
                    ),
                  ),
                ),
              ),
          const Spacer(),
          Center(
            child: Text(
              'Mittelwert: 34.358 € · Anzahl: 12 · Summe: 412.300 €',
              style: xs(color: pal.mutedForeground),
            ),
          ),
        ],
      ),
    );
  }
}
