// Desktop design study. All layouts use the same four-column Markdown input.
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/ui/components/state_surface.dart';
import 'package:chuk_chat/utils/favicon.dart';
import 'package:chuk_chat/widgets/chuk_table.dart';
import 'package:chuk_chat/widgets/chuk_table_classic.dart';

enum OfferLayout {
  classic('Markdown'),
  compact('Mit Favicons'),
  stacked('Zweizeilig'),
  prices('Preis vorne');

  const OfferLayout(this.label);
  final String label;
}

const ink = Color(0xffe6e7e8);
const muted = Color(0xffb5b9bb);
const rule = Color(0xff3e4142);
const accent = Color(0xffedc78d);

class OfferTable extends StatelessWidget {
  const OfferTable({
    super.key,
    required this.table,
    required this.layout,
    required this.iconDirectory,
  });

  final ParsedTable table;
  final OfferLayout layout;
  final Directory iconDirectory;

  static void _open(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
      launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Widget _shop(String cell) {
    final link = chukCellLink(cell);
    final uri = link == null ? null : Uri.tryParse(link.href);
    final name = chukVisibleText(cell);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return Text(name);
    }
    final host = uri.host.replaceFirst(RegExp(r'^www\.'), '');
    final file = File.fromUri(iconDirectory.uri.resolve('$host.png'));
    Widget remote() => FaviconImage(host: host, size: 18, fallbackColor: muted);
    return Tooltip(
      message: host,
      child: StateSurface(
        borderRadius: BorderRadius.circular(4),
        onTap: () => _open(uri.toString()),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.file(
                file,
                width: 18,
                height: 18,
                errorBuilder: (_, _, _) => remote(),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                name,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontFamily: 'Inter',
                  color: ink,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (layout == OfferLayout.classic) {
      return ChukTableClassic(
        table: table,
        textColor: ink,
        accentColor: accent,
        fontFamily: 'Inter',
        onTapLink: _open,
      );
    }
    final stacked = layout == OfferLayout.stacked;
    final prices = layout == OfferLayout.prices;
    final columns = prices ? [3, 0, 1, 2] : [0, if (!stacked) 1, 2, 3];

    Widget cell(int column, List<String> row, bool header) {
      final number = column >= 2;
      final right = number && !(prices && column == 3);
      final isPrice = !header && column == 3;
      final text = header && stacked && column == 0
          ? '${row[0]} / ${row[1]}'
          : row[column];
      return Padding(
        padding: EdgeInsets.fromLTRB(
          prices ? 9 : 0,
          header ? 4 : 10,
          column == columns.last && !prices ? 0 : 10,
          header ? 9 : 10,
        ),
        child: !header && column == 0
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _shop(text),
                  if (stacked)
                    Padding(
                      padding: const EdgeInsets.only(left: 26, top: 3),
                      child: Text(
                        row[1],
                        style: const TextStyle(fontSize: 13, color: muted),
                      ),
                    ),
                ],
              )
            : Text(
                text,
                textAlign: right ? TextAlign.right : TextAlign.left,
                style: TextStyle(
                  fontSize: header
                      ? 12.5
                      : isPrice
                      ? (prices ? 17 : 15)
                      : 14,
                  fontFeatures: number
                      ? const [FontFeature.tabularFigures()]
                      : null,
                  color: header || column == 2
                      ? muted
                      : prices && isPrice
                      ? accent
                      : ink,
                  fontWeight: isPrice
                      ? FontWeight.w700
                      : header
                      ? FontWeight.w500
                      : FontWeight.w400,
                ),
              ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final minWidth = stacked ? 350.0 : 590.0;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: math.max(minWidth, constraints.maxWidth),
            child: Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: {
                columns.indexOf(2): const FixedColumnWidth(88),
                columns.indexOf(3): FixedColumnWidth(prices ? 90 : 68),
                if (!stacked) columns.indexOf(1): const FlexColumnWidth(1.17),
              },
              children: [
                TableRow(
                  decoration: const BoxDecoration(
                    border: Border(bottom: BorderSide(color: rule)),
                  ),
                  children: [
                    for (final col in columns) cell(col, table.header, true),
                  ],
                ),
                for (final (index, row) in table.rows.indexed)
                  TableRow(
                    decoration: BoxDecoration(
                      color: prices && index.isEven
                          ? const Color(0xff2b2e2f)
                          : null,
                      border: !prices && index > 0
                          ? const Border(top: BorderSide(color: rule))
                          : null,
                    ),
                    children: [
                      for (final col in columns) cell(col, row, false),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
