import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../tokens.dart';
import 'common.dart';

const _pageW = 794.0;
const _margin = 96.0;
const _pxPerCm = _pageW / 21;

/// Comment column right of the page; page and ruler shift left to make room,
/// like Word's markup view.
const _commentGap = 12.0;
const _commentW = 136.0;
const _sheetW = _pageW + _commentGap + _commentW;

class _Ruler extends StatelessWidget {
  const _Ruler();

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final ticks = <Widget>[];
    final startCm = -(_margin / _pxPerCm).floor();
    final endCm = ((_pageW - _margin) / _pxPerCm).floor();
    const inner = _pageW - 2; // border-x
    for (var cm = startCm; cm <= endCm; cm++) {
      final x = _margin + cm * _pxPerCm;
      if (x < 2 || x > inner) continue;
      final showNumber = cm != 0 && cm.isEven;
      if (showNumber) {
        ticks.add(
          Positioned(
            left: x - 20,
            width: 40,
            top: 0,
            bottom: 0,
            child: Center(
              child: Text(
                '${cm.abs()}',
                style: ts(10, lh: 10, color: pal.mutedForeground),
              ),
            ),
          ),
        );
      } else {
        ticks.add(
          Positioned(
            left: x,
            top: (23 - 6) / 2,
            child: Container(
              width: 1,
              height: 6,
              color: pal.mutedForeground.withValues(alpha: 0.5),
            ),
          ),
        );
      }
      final hx = x + _pxPerCm / 2;
      if (hx < inner) {
        ticks.add(
          Positioned(
            left: hx,
            top: (23 - 4) / 2,
            child: Container(
              width: 1,
              height: 4,
              color: pal.mutedForeground.withValues(alpha: 0.3),
            ),
          ),
        );
      }
    }
    final marginColor = pal.dark ? pal.background : pal.muted;
    return Container(
      height: 24,
      decoration: BoxDecoration(
        color: pal.canvas,
        border: Border(bottom: BorderSide(color: pal.border)),
      ),
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: _sheetW,
        child: Align(
          alignment: Alignment.topLeft,
          child: Container(
            width: _pageW,
            decoration: BoxDecoration(
              color: pal.dark ? pal.muted : pal.background,
              border: Border.symmetric(vertical: BorderSide(color: pal.border)),
            ),
            clipBehavior: Clip.hardEdge,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: _margin,
                  child: ColoredBox(color: marginColor),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: _margin,
                  child: ColoredBox(color: marginColor),
                ),
                ...ticks,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const _rows = [
  ('Konzept und UX', '6 Tage', '5.400 €'),
  ('Design', '8 Tage', '7.200 €'),
  ('Entwicklung', '14 Tage', '12.600 €'),
  ('Launch und Schulung', '2 Tage', '1.800 €'),
];

class DocsCanvas extends StatelessWidget {
  const DocsCanvas({super.key});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return ColoredBox(
      color: pal.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Ruler(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: SizedBox(
                  width: _sheetW,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      const Align(alignment: Alignment.topLeft, child: _Page()),
                      Positioned(
                        left: _pageW + _commentGap,
                        top: 524,
                        width: _commentW,
                        child: Container(
                          padding: const EdgeInsets.only(
                            left: 6,
                            right: 8,
                            top: 6,
                            bottom: 6,
                          ),
                          decoration: BoxDecoration(
                            color: pal.background,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: pal.border),
                            boxShadow: kShadowSm,
                          ),
                          child: Row(
                            children: [
                              const PersonAvatar('AB', size: 18),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Rabatt prüfen?',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: xs(color: pal.foreground),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page();

  @override
  Widget build(BuildContext context) {
    const fg = PageColors.foreground;
    final body = ts(15, lh: 24, color: fg);
    final h2 = ts(19, lh: 28, weight: 600, color: fg);
    const cellBorder = BorderSide(color: PageColors.border);

    // border-collapse: every row is 37px (1px line + 8 + 20 + 8), the text
    // sits 1px after the line. Flutter paints table borders over the cells.
    Widget cell(
      String text, {
      bool right = false,
      int weight = 400,
      bool last = false,
    }) => Padding(
      padding: EdgeInsets.fromLTRB(13, 9, last ? 13 : 12, 8),
      child: Text(
        text,
        textAlign: right ? TextAlign.right : TextAlign.left,
        style: ts(14, lh: 20, weight: weight, color: fg),
      ),
    );

    TableRow row(String a, String b, String c, {int weight = 400, Color? bg}) =>
        TableRow(
          decoration: bg == null ? null : BoxDecoration(color: bg),
          children: [
            cell(a, weight: weight),
            cell(b, right: true, weight: weight),
            cell(c, right: true, weight: weight, last: true),
          ],
        );

    Widget bullet(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(
            width: 24,
            height: 24,
            child: Stack(
              children: [
                Positioned(
                  left: 7,
                  top: 10,
                  width: 5,
                  height: 5,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: PageColors.muted,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: Text(text, style: body)),
        ],
      ),
    );

    return Container(
      width: _pageW,
      constraints: const BoxConstraints(minHeight: 1123),
      padding: const EdgeInsets.all(_margin),
      decoration: BoxDecoration(
        color: PageColors.page,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: PageColors.border),
        boxShadow: kShadowSm,
      ),
      child: DefaultTextStyle(
        style: body,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Angebot: Website-Relaunch',
              style: ts(
                28,
                lh: 36,
                weight: 600,
                color: fg,
                letterSpacing: -0.7,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Für Muster GmbH · Stand 22.12.2026 · Version 3',
              style: ts(13, lh: 20, color: PageColors.muted),
            ),
            const SizedBox(height: 32),
            Text('1. Ausgangslage', style: h2),
            const SizedBox(height: 8),
            Text(
              'Die aktuelle Website der Muster GmbH ist sieben Jahre alt, lädt langsam und ist auf dem Smartphone kaum '
              'bedienbar. Anfragen kommen fast nur noch per Telefon. Ziel ist ein schneller, klarer Auftritt, der '
              'Anfragen direkt online möglich macht.',
              style: body,
            ),
            const SizedBox(height: 24),
            Text('2. Leistungen', style: h2),
            const SizedBox(height: 8),
            bullet('Konzept, Seitenstruktur und Texte für alle Hauptseiten'),
            bullet('Neues Design für Desktop und Smartphone'),
            bullet('Umsetzung mit Redaktionssystem und Kontaktformular'),
            bullet('Launch, Weiterleitungen und eine Schulung für Ihr Team'),
            const SizedBox(height: 22),
            Text('3. Preise', style: h2),
            const SizedBox(height: 8),
            Stack(
              clipBehavior: Clip.none,
              children: [
                Text.rich(
                  TextSpan(
                    style: body,
                    children: [
                      const TextSpan(
                        text: 'Alle Preise verstehen sich netto zuzüglich Umsatzsteuer. ',
                      ),
                      TextSpan(
                        text: 'Die Abrechnung erfolgt monatlich nach tatsächlichem Aufwand auf Basis der vereinbarten Stundensätze.',
                        style: body.copyWith(
                          color: kRed,
                          backgroundColor: kRed.withValues(alpha: 0.1),
                          decoration: TextDecoration.lineThrough,
                          decorationColor: kRed,
                        ),
                      ),
                      const TextSpan(text: ' '),
                      TextSpan(
                        text: 'Wir rechnen pauschal ab: 50 % bei Auftrag, 50 % nach Abnahme.',
                        style: body.copyWith(
                          color: kGreenText,
                          backgroundColor: kGreen.withValues(alpha: 0.1),
                          decoration: TextDecoration.underline,
                          decorationColor: kGreen,
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: -32,
                  top: 4,
                  child: Container(
                    width: 20,
                    height: 20,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: PageColors.subtle,
                      shape: BoxShape.circle,
                      border: Border.all(color: PageColors.border),
                    ),
                    child: const Ico(LucideIcons.sparkles, size: 12, color: fg),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Table(
              border: const TableBorder(
                top: cellBorder,
                bottom: cellBorder,
                left: cellBorder,
                right: cellBorder,
                horizontalInside: cellBorder,
                verticalInside: cellBorder,
              ),
              // The last column also holds the table's right border line.
              columnWidths: const {
                1: FixedColumnWidth(128),
                2: FixedColumnWidth(129),
              },
              children: [
                row(
                  'Leistung',
                  'Aufwand',
                  'Preis',
                  weight: 500,
                  bg: PageColors.subtle,
                ),
                for (final (a, b, c) in _rows) row(a, b, c),
                row('Summe', '30 Tage', '27.000 €', weight: 600),
              ],
            ),
            const SizedBox(height: 32),
            Text('4. Zeitplan', style: h2),
            const SizedBox(height: 8),
            Text(
              'Start im Januar 2027, Launch Ende März 2027. Die genauen Termine stimmen wir im ersten Workshop ab.',
              style: body,
            ),
          ],
        ),
      ),
    );
  }
}
