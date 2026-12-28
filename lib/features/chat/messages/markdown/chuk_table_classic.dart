// lib/features/chat/messages/markdown/chuk_table_classic.dart
//
// The markdown table of every chat answer (both builds, phone and desktop).
// The parse ([ParsedTable], [parseTable]) is shared and lives in
// chuk_table.dart.
//
// Layout rule (CHAT-292), the same widget at every width:
//  * Fits: a real table, header once on top, number columns right-aligned
//    with tabular figures, the first column left and bold, thin row rules.
//    On a narrow message (< 640 px) text is 1 px smaller and cells tighter.
//    Columns with spaces may wrap down to their longest word (and 96 px, or
//    230 px for a prose column) before the table counts as too wide.
//  * Too wide: the same table pans sideways, the first column pinned, with a
//    fade on the right edge while there is more, and the quiet scrollbar
//    (quiet_scrollbar.dart) in a strip of its own under the last row.
//    There is no card-per-row view: a table is always a table, also on a
//    phone with long prose cells.

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:chuk_chat/features/chat/messages/markdown/table_cell_text.dart';
import 'package:chuk_chat/features/chat/messages/markdown/staged_box.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/answer_blocks_parser.dart'
    show statusDomain;
import 'package:chuk_chat/core/network/favicon.dart';
import 'package:chuk_chat/features/chat/messages/markdown/chuk_table.dart'
    show ParsedTable, TableCopyButton, chukCellLink, chukVisibleText;
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/widgets/quiet_scrollbar.dart';

/// Upstream's rounded-card table: a shaded, bold header row, thin row
/// separators, first-column emphasis, accent chips for fully-bold cells, a
/// copy-the-table button and horizontal scrolling.
class ChukTableClassic extends StatefulWidget {
  const ChukTableClassic({
    super.key,
    required this.table,
    required this.textColor,
    required this.accentColor,
    this.fontFamily,
    this.fontSize = 13.5,
    this.onTapLink,
  });

  final ParsedTable table;
  final Color textColor;
  final Color accentColor;
  final String? fontFamily;
  final double fontSize;

  /// Opens a `[text](url)` link in a cell. Null: links are drawn in the
  /// accent colour but do not react to a tap.
  final ValueChanged<String>? onTapLink;

  @override
  State<ChukTableClassic> createState() => _ChukTableClassicState();
}

/// A table with more rows than this is built in blocks of [_kBlockRows]
/// rows, so it can come into view without stopping the scroll.
const int _kBlocksAbove = 12;
const int _kBlockRows = 8;

/// Cell padding at desktop width.
const double _kCellPadH = 12;
const double _kCellPadV = 9;

/// Cell padding and text size step on a narrow (phone) message.
const double _kCompactPadH = 8;
const double _kCompactPadV = 7;
const double _kCompactShrink = 1;

/// Widest column a long text gets before it wraps, in a table that pans.
const double _kMaxColumn = 260;

/// Widest column a single long word (a file name, a URL) may claim before it
/// breaks inside the word.
const double _kMaxWord = 360;

/// Below this message width the table is "narrow": compact text and padding.
const double _kNarrowBelow = 640;

/// How many rows are measured to plan the column widths, as in `ChukTable`.
/// The widest cell is almost always in the first screenful; a row past this
/// still draws and still wraps inside its column.
const int _kRowsSampled = 200;

/// Narrowest text width a wrapping column is squeezed to (short labels such
/// as "Qwen3.8 2.4T A95B" may take two lines, not five).
const double _kWrapMin = 96;

/// Narrowest text width a column of prose is squeezed to: about 35
/// characters a line. Narrower than that a sentence is unreadable.
const double _kProseMin = 230;

/// A cell is prose when it has at least this many visible characters...
const int _kProseChars = 40;

/// ...and at least this many words.
const int _kProseWords = 5;

/// Most of the width the pinned first column may take when the table pans.
const double _kPinnedShare = 0.42;

/// A table that fits a wide message grows by at most this factor, so five
/// short columns do not spread a number far from its label.
const double _kMaxGrow = 1.6;

const double _iconSize = 16;
const double _iconSpace = _iconSize + 6;

/// Only decorate a cell whose entire value is a web link. Send the favicon
/// service the host alone, never the path, query, credentials or label.
({String host, String href})? _siteLink(String text) {
  if (!text.startsWith('[')) return null;
  final link = chukCellLink(text);
  if (link == null) return null;
  final uri = Uri.tryParse(link.href);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  final host = statusDomain(uri.host);
  if (host.isEmpty || host.endsWith('.internal') || host.endsWith('.lan')) {
    return null;
  }
  return (host: host, href: link.href);
}

/// A number cell: `32,4`, `~41,7`, `0,25 €`, `-3 %`, `1.200`, `128k`, `2x`.
final RegExp _kNumberCell = RegExp(
  r'^[~≈<>≤≥±+\-−]?\s?[$€£¥]?\s?\d[\d.,'
  "'"
  r'   ]*\s?(%|‰|€|\$|£|¥|×|[A-Za-zµ]{1,3}\.?)?$',
);

/// A placeholder in a number column: a dash, n/a, a question mark.
final RegExp _kPlaceholderCell = RegExp(r'^(–|—|-|−|n/?a|N/?A|\?|…|\.\.\.)$');

/// True for a cell that holds a number (or a placeholder for one).
bool chukIsNumberCell(String raw) {
  final String s = chukVisibleText(raw);
  return _kNumberCell.hasMatch(s) || _kPlaceholderCell.hasMatch(s);
}

/// Text size and padding of one table.
class _Metrics {
  const _Metrics(this.fontSize, this.padH, this.padV);
  final double fontSize;
  final double padH;
  final double padV;
}

enum _Layout { fit, scroll }

/// How the columns of one table are laid out.
class _ColumnPlan {
  const _ColumnPlan(this.layout, this.metrics, {this.widths, this.rowHeights});

  final _Layout layout;
  final _Metrics metrics;

  /// Column widths; null only for an unbounded width (intrinsic columns).
  final List<double>? widths;

  /// Header first, then every body row. For [_Layout.scroll], where the
  /// pinned column and the panning part must keep the same row heights, and
  /// for a long table, whose blocks need their height before their rows.
  final List<double>? rowHeights;

  double? get total => widths?.fold<double>(0, (double a, double b) => a + b);
}

/// What a table is, independent of the width it gets.
class _Facts {
  const _Facts({
    required this.aligns,
    required this.numeric,
    required this.prose,
    required this.spaced,
  });

  /// Effective alignment: a left (default) number column reads right.
  final List<TextAlign> aligns;
  final List<bool> numeric;

  /// The column has at least one prose cell.
  final List<bool> prose;

  /// The column has a cell with a space in it, so it can wrap.
  final List<bool> spaced;
}

final RegExp _kSingleSpaceRe = RegExp(r'\s');
final RegExp _kWhitespaceRunRe = RegExp(r'\s+');

_Facts _factsOf(ParsedTable t) {
  final int n = t.columnCount;
  final List<bool> numeric = List<bool>.filled(n, false);
  final List<bool> prose = List<bool>.filled(n, false);
  final List<bool> spaced = List<bool>.filled(n, false);
  for (int c = 0; c < n; c++) {
    if (c < t.header.length &&
        _kSingleSpaceRe.hasMatch(chukVisibleText(t.header[c]))) {
      spaced[c] = true;
    }
    int numbers = 0;
    int filled = 0;
    bool allNumeric = true;
    for (final List<String> row in t.rows.take(_kRowsSampled)) {
      final String v = chukVisibleText(c < row.length ? row[c] : '');
      if (v.isEmpty) continue;
      filled++;
      if (_kSingleSpaceRe.hasMatch(v)) spaced[c] = true;
      final int words = v.split(_kWhitespaceRunRe).length;
      if (v.length >= _kProseChars && words >= _kProseWords) {
        prose[c] = true;
      }
      if (_kNumberCell.hasMatch(v)) {
        numbers++;
      } else if (!_kPlaceholderCell.hasMatch(v)) {
        allNumeric = false;
      }
    }
    // The first column is the subject of the row and always reads left.
    numeric[c] = c > 0 && allNumeric && numbers > 0 && numbers * 2 >= filled;
  }
  return _Facts(
    aligns: <TextAlign>[
      for (int c = 0; c < n; c++)
        numeric[c] && t.alignments[c] == TextAlign.left
            ? TextAlign.right
            : t.alignments[c],
    ],
    numeric: numeric,
    prose: prose,
    spaced: spaced,
  );
}

/// The text inside a fully bold cell (`**x**`), drawn as an accent chip.
String? _highlightOf(String trimmed) {
  if (trimmed.length < 4 ||
      !trimmed.startsWith('**') ||
      !trimmed.endsWith('**')) {
    return null;
  }
  final String inner = trimmed.substring(2, trimmed.length - 2);
  return inner.trim().isEmpty ? null : inner;
}

class _ChukTableClassicState extends State<ChukTableClassic> {
  /// Tap handlers of the link spans of the last build. Rebuilt every build.
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  void _disposeRecognizers() {
    for (final TapGestureRecognizer r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  Color get _border => widget.textColor.withValues(alpha: 0.12);
  Color get _rule => widget.textColor.withValues(alpha: 0.08);
  Color get _headerRule => widget.textColor.withValues(alpha: 0.16);
  Color get _headerBg => widget.accentColor.withValues(alpha: 0.08);

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final Widget copy = Padding(
      // Copy control sits below the table, right-aligned, instead of
      // floating over the top-right corner where it covered header text.
      padding: const EdgeInsets.only(top: 4),
      child: Align(
        alignment: Alignment.centerRight,
        child: _CopyButton(
          table: widget.table,
          color: widget.textColor,
          accent: widget.accentColor,
        ),
      ),
    );

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final double maxW = constraints.maxWidth;
          final _ColumnPlan plan = _cachedPlan(
            widget.table,
            maxW,
            MediaQuery.textScalerOf(context),
            DefaultTextStyle.of(context).style,
          );
          final Widget body = switch (plan.layout) {
            _Layout.scroll => _pinned(plan),
            _Layout.fit => _fitting(plan),
          };
          final double? total = plan.total;
          // A fitting table is as wide as its columns (plus the card
          // border); the copy button sits under its right edge.
          final double? width = plan.layout == _Layout.fit && total != null
              ? (total + 2).clamp(0, maxW).toDouble()
              : null;
          return Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[body, copy],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _card(Widget child) => Container(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(kRadiusMd),
      border: Border.all(color: _border, width: 1),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  /// The rows of columns `[first, last)` as one [Table]. With
  /// [ChukTableClassic] panning, every cell gets the measured row height so
  /// the pinned column and the panning part line up.
  ///
  /// [ruled] false leaves out the header fill and the row rules: a panning
  /// table paints them once behind both halves ([_RowRules]).
  ///
  /// [from] and [to] pick a block of rows; the header is row 0.
  Widget _table(
    _ColumnPlan plan,
    int first,
    int last, {
    bool ruled = true,
    int from = 0,
    int? to,
  }) {
    final ParsedTable t = widget.table;
    final _Facts facts = _cachedFacts(t);
    final List<double>? widths = plan.widths;
    final List<double>? heights = plan.rowHeights;
    final List<TableRow> rows = <TableRow>[
      if (from == 0)
        TableRow(
          decoration: ruled
              ? BoxDecoration(
                  color: _headerBg,
                  border: Border(bottom: BorderSide(color: _headerRule)),
                )
              : null,
          children: <Widget>[
            for (int c = first; c < last; c++)
              _cell(
                c < t.header.length ? t.header[c] : '',
                plan.metrics,
                column: c,
                facts: facts,
                header: true,
                height: heights?[0],
              ),
          ],
        ),
    ];
    for (
      int r = from == 0 ? 0 : from - 1;
      r < (to ?? t.rows.length + 1) - 1;
      r++
    ) {
      final List<String> row = t.rows[r];
      rows.add(
        TableRow(
          decoration: r == 0 || !ruled
              ? null
              : BoxDecoration(
                  border: Border(top: BorderSide(color: _rule)),
                ),
          children: <Widget>[
            for (int c = first; c < last; c++)
              _cell(
                c < row.length ? row[c] : '',
                plan.metrics,
                column: c,
                facts: facts,
                header: false,
                height: heights?[r + 1],
              ),
          ],
        ),
      );
    }
    return Table(
      columnWidths: widths == null
          ? null
          : <int, TableColumnWidth>{
              for (int c = first; c < last; c++)
                c - first: FixedColumnWidth(widths[c]),
            },
      defaultColumnWidth: const IntrinsicColumnWidth(),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: rows,
    );
  }

  /// [block] for every run of rows `[from, to)`, one under the other, each
  /// in a [StagedBox] when the table is long.
  Widget _blocks(
    List<double> heights,
    Widget Function(int from, int to) block,
  ) {
    if (heights.length <= _kBlocksAbove + 1) return block(0, heights.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (int from = 0; from < heights.length; from += _kBlockRows)
          StagedBox(
            height: _sum(heights, from, from + _kBlockRows),
            builder: (_) =>
                block(from, (from + _kBlockRows).clamp(0, heights.length)),
          ),
      ],
    );
  }

  static double _sum(List<double> heights, int from, int to) => heights
      .skip(from)
      .take(to - from)
      .fold<double>(0, (double a, double b) => a + b);

  /// A table that fits its message.
  Widget _fitting(_ColumnPlan plan) {
    final int columns = widget.table.columnCount;
    final List<double>? heights = plan.rowHeights;
    if (heights == null) return _card(_table(plan, 0, columns));
    return _card(
      CustomPaint(
        painter: _rules(heights),
        child: _blocks(
          heights,
          (int from, int to) =>
              _table(plan, 0, columns, ruled: false, from: from, to: to),
        ),
      ),
    );
  }

  _RowRules _rules(List<double> heights) => _RowRules(
    heights: heights,
    headerFill: _headerBg,
    headerRule: _headerRule,
    rule: _rule,
  );

  /// A table wider than the message: the first column stands still, the
  /// rest pans under it. Both halves come from one plan with measured row
  /// heights, so a row is one line across the seam. The header fill and the
  /// rules stand still behind both, so the fading edge takes only the text.
  Widget _pinned(_ColumnPlan plan) {
    final ParsedTable t = widget.table;
    final _Facts facts = _cachedFacts(t);
    final List<double> heights = plan.rowHeights ?? const <double>[];

    return _card(
      CustomPaint(
        painter: _rules(heights),
        // The pinned rule runs the whole height, the scrollbar strip too.
        child: SizedBox(
          height:
              _sum(heights, 0, heights.length) +
              QuietScrollbar.laneOf(Theme.of(context).platform),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              DecoratedBox(
                key: const ValueKey<String>('chuk-table-pinned'),
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  border: Border(right: BorderSide(color: _headerRule)),
                ),
                child: SizedBox(
                  width: plan.widths?.first,
                  child: _blocks(
                    heights,
                    (int from, int to) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        for (int r = from; r < to; r++)
                          _cell(
                            r == 0
                                ? (t.header.isEmpty ? '' : t.header[0])
                                : (t.rows[r - 1].isEmpty
                                      ? ''
                                      : t.rows[r - 1][0]),
                            plan.metrics,
                            column: 0,
                            facts: facts,
                            header: r == 0,
                            height: heights[r],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: QuietHorizontalScroll(
                  fadeKey: const ValueKey<String>('chuk-table-fade'),
                  child: SizedBox(
                    width: plan.widths
                        ?.skip(1)
                        .fold<double>(0, (double a, double b) => a + b),
                    child: _blocks(
                      heights,
                      (int from, int to) => _table(
                        plan,
                        1,
                        t.columnCount,
                        ruled: false,
                        from: from,
                        to: to,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  _Facts _cachedFacts(ParsedTable t) {
    final _Facts? known = _facts;
    if (known != null && identical(_factsTable, t)) return known;
    final _Facts facts = _factsOf(t);
    _facts = facts;
    _factsTable = t;
    return facts;
  }

  _Facts? _facts;
  ParsedTable? _factsTable;

  _ColumnPlan _cachedPlan(
    ParsedTable t,
    double maxW,
    TextScaler scaler,
    TextStyle ambient,
  ) {
    // The LayoutBuilder asks again on every relayout at the same width (a
    // streaming bubble above it grew). Same table, width, text scale and
    // styles: same plan, with no TextPainter run at all.
    final Object key = (
      maxW,
      scaler,
      ambient,
      widget.textColor,
      widget.fontSize,
      widget.fontFamily,
    );
    final _ColumnPlan? last = _lastPlan;
    if (last != null && identical(_lastPlanTable, t) && _lastPlanKey == key) {
      return last;
    }
    final _ColumnPlan plan = _planColumns(t, maxW, scaler, ambient);
    _lastPlan = plan;
    _lastPlanTable = t;
    _lastPlanKey = key;
    return plan;
  }

  _ColumnPlan? _lastPlan;
  ParsedTable? _lastPlanTable;
  Object? _lastPlanKey;

  /// Decides between a real table that fits and a real table that pans
  /// with its first column pinned.
  ///
  /// 1. Every column at its one-line width fits: a table as wide as its
  ///    columns (grown by up to [_kMaxGrow], on a phone to the full width).
  /// 2. Otherwise columns with spaces wrap. A wrapping column keeps at least
  ///    its longest word and [_kWrapMin] ([_kProseMin] for a prose column);
  ///    a number column and a one-word column never wrap. Those floors fit:
  ///    a table that fills the width, the wide columns wrapped.
  /// 3. Anything else pans, first column pinned (on a phone too, also with
  ///    long prose cells: a table always stays a table).
  _ColumnPlan _planColumns(
    ParsedTable t,
    double maxW,
    TextScaler scaler,
    TextStyle ambient,
  ) {
    final int n = t.columnCount;
    final bool narrow = maxW < _kNarrowBelow;
    final _Metrics m = narrow
        ? _Metrics(
            widget.fontSize - _kCompactShrink,
            _kCompactPadH,
            _kCompactPadV,
          )
        : _Metrics(widget.fontSize, _kCellPadH, _kCellPadV);
    if (!maxW.isFinite || n == 0) return _ColumnPlan(_Layout.fit, m);

    final _Facts facts = _cachedFacts(t);
    final double avail = maxW - 2; // the card border
    final List<double> natural = List<double>.filled(n, 0);
    final List<double> word = List<double>.filled(n, 0);

    // One text layout per DIFFERENT text of a style. A long table says the
    // same thing in row after row, and laying out every cell and every word
    // of it was most of the frame in which it scrolled into view (CHAT-445).
    final _Lines lines = _Lines(scaler);
    void forEachCell(
      void Function(int c, String raw, {required bool header}) visit,
    ) {
      for (int c = 0; c < n; c++) {
        visit(c, c < t.header.length ? t.header[c] : '', header: true);
        for (final List<String> row in t.rows.take(_kRowsSampled)) {
          if (c < row.length) visit(c, row[c], header: false);
        }
      }
    }

    final List<TextStyle> bodyStyle = <TextStyle>[
      for (int c = 0; c < n; c++)
        ambient.merge(_cellStyle(m, header: false, column: c, facts: facts)),
    ];
    final List<TextStyle> headerStyle = <TextStyle>[
      for (int c = 0; c < n; c++)
        ambient.merge(_cellStyle(m, header: true, column: c, facts: facts)),
    ];
    // Room a cell needs next to its text: the chip's padding, the site icon.
    double extraOf(String text, {required bool chip}) =>
        (chip ? 16.0 : 0.0) + (_siteLink(text) == null ? 0 : _iconSpace);

    forEachCell((int c, String raw, {required bool header}) {
      final String trimmed = raw.trim();
      final String? chip = header ? null : _highlightOf(trimmed);
      final String text = chip ?? trimmed;
      final TextStyle style = (header ? headerStyle : bodyStyle)[c];
      final double width =
          lines.of(text, style, () => _inlineSpans(text, style)).width +
          extraOf(text, chip: chip != null);
      if (width > natural[c]) natural[c] = width;
    });

    double sum(List<double> v) =>
        v.fold<double>(0, (double a, double b) => a + b);
    final double pad = m.padH * 2;
    final List<double> nat = <double>[
      for (int c = 0; c < n; c++) (natural[c] + pad).ceilToDouble(),
    ];
    final double sumNat = sum(nat);

    // A long table is built in blocks, and a block needs its height first.
    _ColumnPlan fit(List<double> widths) => _ColumnPlan(
      _Layout.fit,
      m,
      widths: widths,
      rowHeights: t.rows.length > _kBlocksAbove
          ? _rowHeights(t, m, widths, facts, lines, ambient)
          : null,
    );

    if (sumNat <= avail) {
      final double grow = narrow
          ? avail / sumNat
          : (avail / sumNat).clamp(1.0, _kMaxGrow);
      return fit(<double>[for (final double w in nat) w * grow]);
    }

    List<TextStyle> bold(List<TextStyle> styles) => <TextStyle>[
      for (final TextStyle style in styles)
        style.copyWith(fontWeight: FontWeight.w700),
    ];
    final List<TextStyle> bodyBold = bold(bodyStyle);
    final List<TextStyle> headerBold = bold(headerStyle);
    // The longest word of each column that may wrap: only a table that does
    // not fit needs it.
    forEachCell((int c, String raw, {required bool header}) {
      if (facts.numeric[c] || !facts.spaced[c]) return;
      final String trimmed = raw.trim();
      final String? chip = header ? null : _highlightOf(trimmed);
      final double extra = extraOf(chip ?? trimmed, chip: chip != null);
      final TextStyle style = (header ? headerBold : bodyBold)[c];
      for (final String w in chukVisibleText(
        trimmed,
      ).split(_kWhitespaceRunRe)) {
        if (w.isEmpty) continue;
        final double width =
            lines.of(w, style, () => TextSpan(text: w, style: style)).width +
            extra;
        if (width > word[c]) word[c] = width;
      }
    });

    final List<double> floor = <double>[
      for (int c = 0; c < n; c++)
        if (facts.numeric[c] || !facts.spaced[c])
          (nat[c]).clamp(0, _kMaxWord + pad).toDouble()
        else
          (word[c].clamp(0, _kMaxWord) >
                      natural[c].clamp(
                        0,
                        facts.prose[c] ? _kProseMin : _kWrapMin,
                      )
                  ? word[c].clamp(0, _kMaxWord)
                  : natural[c].clamp(
                      0,
                      facts.prose[c] ? _kProseMin : _kWrapMin,
                    )) +
              pad,
    ];
    final double sumFloor = sum(floor);
    if (sumFloor <= avail) {
      final List<double> give = <double>[
        for (int c = 0; c < n; c++) nat[c] - floor[c],
      ];
      final double giveTotal = sum(give);
      final double spare = avail - sumFloor;
      return fit(<double>[
        for (int c = 0; c < n; c++)
          floor[c] + (giveTotal <= 0 ? 0 : spare * give[c] / giveTotal),
      ]);
    }

    final List<double> widths = <double>[
      for (int c = 0; c < n; c++)
        nat[c]
            .clamp(
              floor[c],
              floor[c] > _kMaxColumn + pad ? floor[c] : _kMaxColumn + pad,
            )
            .toDouble(),
    ];
    // Never negative: the first frame of a bubble can be ~0 px wide.
    final double pinCap = avail <= 0 ? 0 : avail * _kPinnedShare;
    if (widths[0] > pinCap) widths[0] = pinCap;
    return _ColumnPlan(
      _Layout.scroll,
      m,
      widths: widths,
      rowHeights: _rowHeights(t, m, widths, facts, lines, ambient),
    );
  }

  /// The height of every row (header first) at [widths]: the tallest cell,
  /// laid out the way [_cell] lays it out.
  List<double> _rowHeights(
    ParsedTable t,
    _Metrics m,
    List<double> widths,
    _Facts facts,
    _Lines lines,
    TextStyle ambient,
  ) {
    final int n = t.columnCount;
    double cellHeight(int c, String raw, {required bool header}) {
      final String trimmed = raw.trim();
      final String? chip = header ? null : _highlightOf(trimmed);
      TextStyle style = ambient.merge(
        _cellStyle(m, header: header, column: c, facts: facts),
      );
      if (chip != null) style = style.copyWith(fontWeight: FontWeight.w700);
      final bool icon = _siteLink(chip ?? trimmed) != null;
      final double room =
          widths[c] -
          m.padH * 2 -
          (chip != null ? 16 : 0) -
          (icon ? _iconSpace : 0);
      final String text = chip ?? trimmed;
      // On one line in most cells, and that height is known already.
      final Size line = lines.of(text, style, () => _inlineSpans(text, style));
      double textHeight = line.height;
      if (line.width > room) {
        final TextPainter tp = TextPainter(
          text: _inlineSpans(text, style),
          textDirection: TextDirection.ltr,
          textScaler: lines.scaler,
        )..layout(maxWidth: room < 1 ? 1 : room);
        textHeight = tp.height;
        tp.dispose();
      }
      if (chip != null) textHeight += 6;
      return (icon && textHeight < _iconSize ? _iconSize : textHeight) +
          m.padV * 2;
    }

    final List<double> out = <double>[];
    double tallest(List<String> cells, {required bool header}) {
      double h = 0;
      for (int c = 0; c < n; c++) {
        final double ch = cellHeight(
          c,
          c < cells.length ? cells[c] : '',
          header: header,
        );
        if (ch > h) h = ch;
      }
      return h.ceilToDouble();
    }

    out.add(tallest(t.header, header: true));
    for (final List<String> row in t.rows) {
      out.add(tallest(row, header: false));
    }
    return out;
  }

  TextStyle _cellStyle(
    _Metrics m, {
    required bool header,
    required int column,
    required _Facts facts,
  }) => TextStyle(
    color: header ? widget.textColor.withValues(alpha: 0.72) : widget.textColor,
    fontSize: m.fontSize,
    height: 1.35,
    fontFamily: widget.fontFamily,
    fontWeight: header || column == 0 ? FontWeight.w600 : FontWeight.w400,
    fontFeatures: column < facts.numeric.length && facts.numeric[column]
        ? const <FontFeature>[FontFeature.tabularFigures()]
        : null,
  );

  Widget _cell(
    String raw,
    _Metrics m, {
    required int column,
    required _Facts facts,
    required bool header,
    double? height,
  }) {
    final String trimmed = raw.trim();
    final TextAlign align = column < facts.aligns.length
        ? facts.aligns[column]
        : TextAlign.left;
    // A fully-bold cell is a highlight: strip the ** and draw an accent chip.
    final String? chip = header ? null : _highlightOf(trimmed);
    final TextStyle base = _cellStyle(
      m,
      header: header,
      column: column,
      facts: facts,
    );

    Widget content;
    if (chip != null) {
      content = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: widget.accentColor.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(kRadiusXs),
        ),
        child: Text.rich(
          _inlineSpans(
            chip,
            base.copyWith(
              color: widget.accentColor,
              fontWeight: FontWeight.w700,
            ),
            tappable: true,
          ),
          textAlign: align,
        ),
      );
    } else {
      content = Text.rich(
        _inlineSpans(trimmed, base, tappable: true),
        textAlign: align,
      );
    }

    final link = _siteLink(chip ?? trimmed);
    if (link != null) {
      final open = widget.onTapLink;
      // Padding can shrink all the way to zero on the first frame of a
      // streaming bubble. Keep wrapped text aligned beside the icon.
      content = Stack(
        alignment: Alignment.centerLeft,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: _iconSpace),
            child: content,
          ),
          ExcludeSemantics(
            child: MouseRegion(
              cursor: open == null
                  ? MouseCursor.defer
                  : SystemMouseCursors.click,
              child: GestureDetector(
                onTap: open == null ? null : () => open(link.href),
                child: FaviconImage(
                  host: link.host,
                  size: _iconSize,
                  borderRadius: 4,
                  fallbackColor: widget.textColor.withValues(alpha: 0.55),
                ),
              ),
            ),
          ),
        ],
      );
    }

    Alignment boxAlign = Alignment.centerLeft;
    if (align == TextAlign.center) boxAlign = Alignment.center;
    if (align == TextAlign.right) boxAlign = Alignment.centerRight;

    final Widget cell = Padding(
      padding: EdgeInsets.symmetric(horizontal: m.padH, vertical: m.padV),
      child: Align(alignment: boxAlign, child: content),
    );
    return height == null ? cell : SizedBox(height: height, child: cell);
  }

  /// Minimal inline markdown for cells: **bold**, *italic*, `code`, [t](url).
  /// Links render as accent-coloured text; with [tappable] and
  /// [ChukTableClassic.onTapLink] set they open on tap. Measuring passes
  /// `tappable: false`, so it creates no recognizers.
  TextSpan _inlineSpans(String text, TextStyle base, {bool tappable = false}) =>
      tableCellText(
        text,
        base,
        accent: widget.accentColor,
        fontSize: widget.fontSize,
        open: tappable ? widget.onTapLink : null,
        recognizers: _recognizers,
        classic: true,
      );
}

/// The size of each different text on one line, for one plan.
class _Lines {
  _Lines(this.scaler);

  final TextScaler scaler;
  final Map<TextStyle, Map<String, Size>> _known =
      <TextStyle, Map<String, Size>>{};

  Size of(String text, TextStyle style, TextSpan Function() span) =>
      (_known[style] ??= <String, Size>{})[text] ??= _layout(span());

  Size _layout(TextSpan span) {
    final TextPainter painter = TextPainter(
      text: span,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final Size size = painter.size;
    painter.dispose();
    return size;
  }
}

/// The header fill and the row rules of a panning table, across its whole
/// width, behind the cells.
class _RowRules extends CustomPainter {
  const _RowRules({
    required this.heights,
    required this.headerFill,
    required this.headerRule,
    required this.rule,
  });

  /// Height of every row, header first.
  final List<double> heights;
  final Color headerFill;
  final Color headerRule;
  final Color rule;

  @override
  void paint(Canvas canvas, Size size) {
    if (heights.isEmpty) return;
    double y = heights.first;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, y),
      Paint()..color = headerFill,
    );
    canvas.drawRect(
      Rect.fromLTWH(0, y - 1, size.width, 1),
      Paint()..color = headerRule,
    );
    final Paint line = Paint()..color = rule;
    for (int r = 1; r < heights.length - 1; r++) {
      y += heights[r];
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), line);
    }
  }

  @override
  bool shouldRepaint(_RowRules old) =>
      !identical(heights, old.heights) ||
      headerFill != old.headerFill ||
      headerRule != old.headerRule ||
      rule != old.rule;
}

class _CopyButton extends TableCopyButton {
  const _CopyButton({
    required super.table,
    required this.color,
    required this.accent,
  });

  final Color color;
  final Color accent;

  @override
  Widget buildButton(BuildContext context, bool copied, VoidCallback onTap) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: AppIcon(
            copied ? Icons.check_rounded : Icons.copy_rounded,
            size: 15,
            color: copied ? accent : color.withValues(alpha: 0.55),
          ),
        ),
      ),
    );
  }
}
