// lib/widgets/chuk_table_classic.dart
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
//    fade on the edge that has more columns and an always-visible thumb.
//  * Only a narrow table that is too wide AND has >= 25 % prose cells
//    (>= 40 characters and >= 5 words) becomes one card per row.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:chuk_chat/constants.dart';
import 'package:chuk_chat/widgets/chuk_table.dart'
    show ParsedTable, chukVisibleText;
import 'package:chuk_chat/widgets/icons/icon_map.dart';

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

/// Height kept free under a panning table for the mouse scrollbar (desktop).
const double _kScrollbarLane = 12;

/// The same lane on a touch screen, for the thin always-visible thumb.
const double _kTouchLane = 6;

/// Width of the fade on an edge that has more columns behind it.
const double _kFadeWidth = 28;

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

/// Below this message width the table is "narrow": compact text and padding,
/// and a prose table that does not fit may stack (see [_kProseShare]).
const double _kStackBelow = 640;

/// Widest label column in the stacked layout.
const double _kStackLabelMax = 120;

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

/// Share of body cells that must be prose before a narrow table that does not
/// fit is stacked instead of panned.
const double _kProseShare = 0.25;

/// Most of the width the pinned first column may take when the table pans.
const double _kPinnedShare = 0.42;

/// A table that fits a wide message grows by at most this factor, so five
/// short columns do not spread a number far from its label.
const double _kMaxGrow = 1.6;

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

enum _Layout { fit, scroll, stack }

/// How the columns of one table are laid out.
class _ColumnPlan {
  const _ColumnPlan(this.layout, this.metrics, {this.widths, this.rowHeights});

  final _Layout layout;
  final _Metrics metrics;

  /// Column widths; null only for an unbounded width (intrinsic columns).
  final List<double>? widths;

  /// Header first, then every body row. Only for [_Layout.scroll], where the
  /// pinned column and the panning part must keep the same row heights.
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
    required this.proseShare,
  });

  /// Effective alignment: a left (default) number column reads right.
  final List<TextAlign> aligns;
  final List<bool> numeric;

  /// The column has at least one prose cell.
  final List<bool> prose;

  /// The column has a cell with a space in it, so it can wrap.
  final List<bool> spaced;

  /// Prose cells over all body cells.
  final double proseShare;
}

_Facts _factsOf(ParsedTable t) {
  final int n = t.columnCount;
  final List<bool> numeric = List<bool>.filled(n, false);
  final List<bool> prose = List<bool>.filled(n, false);
  final List<bool> spaced = List<bool>.filled(n, false);
  int cells = 0;
  int proseCells = 0;
  final RegExp space = RegExp(r'\s');
  for (int c = 0; c < n; c++) {
    if (c < t.header.length && space.hasMatch(chukVisibleText(t.header[c]))) {
      spaced[c] = true;
    }
    int numbers = 0;
    int filled = 0;
    bool allNumeric = true;
    for (final List<String> row in t.rows.take(_kRowsSampled)) {
      final String v = chukVisibleText(c < row.length ? row[c] : '');
      cells++;
      if (v.isEmpty) continue;
      filled++;
      if (space.hasMatch(v)) spaced[c] = true;
      final int words = v.split(RegExp(r'\s+')).length;
      if (v.length >= _kProseChars && words >= _kProseWords) {
        prose[c] = true;
        proseCells++;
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
    proseShare: cells == 0 ? 0 : proseCells / cells,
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
  bool _copied = false;

  /// Shared by the horizontal Scrollbar and its SingleChildScrollView so the
  /// scrollbar thumb is draggable and the two stay in sync.
  final ScrollController _hCtrl = ScrollController();

  /// Bumped when the scroll extent changes, so the edge fades follow it.
  final ValueNotifier<int> _metricsTick = ValueNotifier<int>(0);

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
    _hCtrl.dispose();
    _metricsTick.dispose();
    super.dispose();
  }

  String _asMarkdown() {
    final ParsedTable t = widget.table;
    String pipe(List<String> cells) => '| ${cells.join(' | ')} |';
    final String sep =
        '| ${List<String>.filled(t.columnCount, '---').join(' | ')} |';
    final List<String> out = <String>[pipe(t.header), sep];
    for (final List<String> r in t.rows) {
      out.add(pipe(r));
    }
    return out.join('\n');
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _asMarkdown()));
    if (!mounted) return;
    setState(() => _copied = true);
    Future<void>.delayed(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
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
          copied: _copied,
          color: widget.textColor,
          accent: widget.accentColor,
          onTap: _copy,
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
            _Layout.stack => _stacked(_border, maxW),
            _Layout.scroll => _pinned(context, plan),
            _Layout.fit => _card(_table(plan, 0, widget.table.columnCount)),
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
  Widget _table(_ColumnPlan plan, int first, int last) {
    final ParsedTable t = widget.table;
    final _Facts facts = _cachedFacts(t);
    final List<double>? widths = plan.widths;
    final List<double>? heights = plan.rowHeights;
    final List<TableRow> rows = <TableRow>[
      TableRow(
        decoration: BoxDecoration(
          color: _headerBg,
          border: Border(bottom: BorderSide(color: _headerRule)),
        ),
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
    for (int r = 0; r < t.rows.length; r++) {
      final List<String> row = t.rows[r];
      rows.add(
        TableRow(
          decoration: r == 0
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

  /// A table too wide for a narrow message: one section per row. The first
  /// cell is the section title; every other cell is a line with its column
  /// header as the label. Nothing pans, so every value is on screen.
  Widget _stacked(Color border, double maxW) {
    final ParsedTable t = widget.table;
    final Color muted = widget.textColor.withValues(alpha: 0.62);
    final _Metrics m = _Metrics(widget.fontSize, _kCellPadH, _kCellPadV);
    final TextStyle title = _cellStyle(
      m,
      header: false,
      column: 0,
      facts: _cachedFacts(t),
    );
    final TextStyle value = _cellStyle(
      m,
      header: false,
      column: 1,
      facts: _cachedFacts(t),
    ).copyWith(fontFeatures: const <FontFeature>[]);
    final TextStyle label = value.copyWith(
      color: muted,
      fontSize: widget.fontSize - 1.5,
      fontWeight: FontWeight.w500,
    );
    final double labelW = (maxW * 0.34).clamp(72.0, _kStackLabelMax);

    String clean(String raw) {
      final String s = raw.trim();
      if (s.length >= 4 && s.startsWith('**') && s.endsWith('**')) {
        return s.substring(2, s.length - 2).trim();
      }
      return s;
    }

    final List<Widget> sections = <Widget>[];
    for (int r = 0; r < t.rows.length; r++) {
      final List<String> row = t.rows[r];
      final List<Widget> lines = <Widget>[];
      final String head = row.isEmpty ? '' : clean(row[0]);
      if (head.isNotEmpty) {
        lines.add(Text.rich(_inlineSpans(head, title, tappable: true)));
      }
      for (int c = 1; c < t.columnCount; c++) {
        final String cell = c < row.length ? clean(row[c]) : '';
        if (cell.isEmpty) continue;
        final String name = c < t.header.length ? clean(t.header[c]) : '';
        lines.add(
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                SizedBox(
                  width: labelW,
                  child: Text.rich(_inlineSpans(name, label)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text.rich(_inlineSpans(cell, value, tappable: true)),
                ),
              ],
            ),
          ),
        );
      }
      sections.add(
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(_kCellPadH, 11, _kCellPadH, 11),
          decoration: BoxDecoration(
            border: r == 0
                ? null
                : Border(top: BorderSide(color: border, width: 1)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: lines,
          ),
        ),
      );
    }
    return Container(
      key: const ValueKey<String>('chuk-table-stacked'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kRadiusMd),
        border: Border.all(color: border, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: sections,
      ),
    );
  }

  /// A table wider than the message: the first column stands still, the
  /// rest pans under it. Both halves come from one plan with measured row
  /// heights, so a row is one line across the seam.
  Widget _pinned(BuildContext context, _ColumnPlan plan) {
    final ParsedTable t = widget.table;
    final _Facts facts = _cachedFacts(t);
    final List<double> heights = plan.rowHeights ?? const <double>[];
    final bool touch = _isTouchPlatform(Theme.of(context).platform);
    final double lane = touch ? _kTouchLane : _kScrollbarLane;

    final List<Widget> pinned = <Widget>[];
    for (int r = 0; r < heights.length; r++) {
      final bool header = r == 0;
      final String raw = header
          ? (t.header.isEmpty ? '' : t.header[0])
          : (t.rows[r - 1].isEmpty ? '' : t.rows[r - 1][0]);
      pinned.add(
        DecoratedBox(
          decoration: BoxDecoration(
            color: header ? _headerBg : null,
            border: header
                ? Border(bottom: BorderSide(color: _headerRule))
                : r == 1
                ? null
                : Border(top: BorderSide(color: _rule)),
          ),
          child: _cell(
            raw,
            plan.metrics,
            column: 0,
            facts: facts,
            header: header,
            height: heights[r],
          ),
        ),
      );
    }
    pinned.add(SizedBox(height: lane));

    return _card(
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          DecoratedBox(
            key: const ValueKey<String>('chuk-table-pinned'),
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border(right: BorderSide(color: _headerRule)),
            ),
            child: SizedBox(
              width: plan.widths?.first,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: pinned,
              ),
            ),
          ),
          Expanded(
            child: _scroller(
              context,
              _table(plan, 1, t.columnCount),
              touch: touch,
              lane: lane,
            ),
          ),
        ],
      ),
    );
  }

  /// The panning part. The scrollbar has a lane of its own under the rows
  /// (thin on touch, draggable with a mouse), and an edge that has more
  /// columns behind it fades out.
  Widget _scroller(
    BuildContext context,
    Widget table, {
    required bool touch,
    required double lane,
  }) {
    final Widget view = SingleChildScrollView(
      controller: _hCtrl,
      scrollDirection: Axis.horizontal,
      child: Padding(
        // The thumb is painted at the bottom of the viewport; the lane
        // keeps it under the rows instead of across the last one.
        padding: EdgeInsets.only(bottom: lane),
        child: table,
      ),
    );
    final Widget scrollable = ScrollConfiguration(
      // Mouse drag pans too: on desktop the wheel scrolls the page, so
      // without it a wide table could only be panned through the thumb.
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: <PointerDeviceKind>{
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        },
        scrollbars: false,
      ),
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          _metricsTick.value++;
          return false;
        },
        child: Scrollbar(
          controller: _hCtrl,
          thumbVisibility: true,
          interactive: !touch,
          thickness: touch ? 3 : null,
          radius: touch ? const Radius.circular(3) : null,
          child: view,
        ),
      ),
    );
    // The first layout sends no scroll notification: read the extent once
    // it exists, so the right-hand fade is there before the first pan.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _metricsTick.value++;
    });
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[_hCtrl, _metricsTick]),
      child: scrollable,
      builder: (context, child) {
        final ScrollPosition? pos = _hCtrl.hasClients ? _hCtrl.position : null;
        final bool known = pos != null && pos.hasContentDimensions;
        final bool moreLeft = known && pos.pixels > 0.5;
        final bool moreRight = !known || pos.pixels < pos.maxScrollExtent - 0.5;
        return ShaderMask(
          key: const ValueKey<String>('chuk-table-fade'),
          blendMode: BlendMode.dstIn,
          shaderCallback: (Rect rect) {
            final double f = rect.width <= 0
                ? 0
                : (_kFadeWidth / rect.width).clamp(0.0, 0.45);
            return LinearGradient(
              colors: <Color>[
                moreLeft ? Colors.transparent : Colors.white,
                Colors.white,
                Colors.white,
                moreRight ? Colors.transparent : Colors.white,
              ],
              stops: <double>[0, f, 1 - f, 1],
            ).createShader(rect);
          },
          child: child,
        );
      },
    );
  }

  static bool _isTouchPlatform(TargetPlatform p) =>
      p == TargetPlatform.android ||
      p == TargetPlatform.iOS ||
      p == TargetPlatform.fuchsia;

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

  /// Decides between a real table that fits, a real table that pans with
  /// its first column pinned, and (rarely) one card per row.
  ///
  /// 1. Every column at its one-line width fits: a table as wide as its
  ///    columns (grown by up to [_kMaxGrow], on a phone to the full width).
  /// 2. Otherwise columns with spaces wrap. A wrapping column keeps at least
  ///    its longest word and [_kWrapMin] ([_kProseMin] for a prose column);
  ///    a number column and a one-word column never wrap. Those floors fit:
  ///    a table that fills the width, the wide columns wrapped.
  /// 3. Still too wide on a narrow message, and at least [_kProseShare] of
  ///    the body cells are prose (>= [_kProseChars] characters and
  ///    >= [_kProseWords] words): one card per row, because a sentence in a
  ///    panned column is unreadable on a phone.
  /// 4. Anything else pans, first column pinned.
  _ColumnPlan _planColumns(
    ParsedTable t,
    double maxW,
    TextScaler scaler,
    TextStyle ambient,
  ) {
    final int n = t.columnCount;
    final bool narrow = maxW < _kStackBelow;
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
    void measure(int c, String raw, {required bool header}) {
      final TextStyle style = ambient.merge(
        _cellStyle(m, header: header, column: c, facts: facts),
      );
      final String trimmed = raw.trim();
      final String text = header ? trimmed : (_highlightOf(trimmed) ?? trimmed);
      final bool chip = !header && _highlightOf(trimmed) != null;
      final TextPainter tp = TextPainter(
        text: _inlineSpans(text, style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final double extra = chip ? 16 : 0;
      if (tp.width + extra > natural[c]) natural[c] = tp.width + extra;
      tp.dispose();
      for (final String w in chukVisibleText(trimmed).split(RegExp(r'\s+'))) {
        if (w.isEmpty) continue;
        final TextPainter wp = TextPainter(
          text: TextSpan(
            text: w,
            style: style.copyWith(fontWeight: FontWeight.w700),
          ),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        if (wp.width + extra > word[c]) word[c] = wp.width + extra;
        wp.dispose();
      }
    }

    for (int c = 0; c < n; c++) {
      measure(c, c < t.header.length ? t.header[c] : '', header: true);
      for (final List<String> row in t.rows.take(_kRowsSampled)) {
        if (c < row.length) measure(c, row[c], header: false);
      }
    }

    double sum(List<double> v) =>
        v.fold<double>(0, (double a, double b) => a + b);
    final double pad = m.padH * 2;
    final List<double> nat = <double>[
      for (int c = 0; c < n; c++) (natural[c] + pad).ceilToDouble(),
    ];
    final double sumNat = sum(nat);

    if (sumNat <= avail) {
      final double grow = narrow
          ? avail / sumNat
          : (avail / sumNat).clamp(1.0, _kMaxGrow);
      return _ColumnPlan(
        _Layout.fit,
        m,
        widths: <double>[for (final double w in nat) w * grow],
      );
    }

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
      return _ColumnPlan(
        _Layout.fit,
        m,
        widths: <double>[
          for (int c = 0; c < n; c++)
            floor[c] + (giveTotal <= 0 ? 0 : spare * give[c] / giveTotal),
        ],
      );
    }

    if (narrow && facts.proseShare >= _kProseShare) {
      return _ColumnPlan(_Layout.stack, m);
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
    final double pinCap = avail * _kPinnedShare;
    if (widths[0] > pinCap) widths[0] = pinCap;
    return _ColumnPlan(
      _Layout.scroll,
      m,
      widths: widths,
      rowHeights: _rowHeights(t, m, widths, facts, scaler, ambient),
    );
  }

  /// The height of every row (header first) at [widths]: the tallest cell,
  /// laid out the way [_cell] lays it out.
  List<double> _rowHeights(
    ParsedTable t,
    _Metrics m,
    List<double> widths,
    _Facts facts,
    TextScaler scaler,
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
      final double room = widths[c] - m.padH * 2 - (chip != null ? 16 : 0);
      final TextPainter tp = TextPainter(
        text: _inlineSpans(chip ?? trimmed, style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout(maxWidth: room < 1 ? 1 : room);
      final double h = tp.height + (chip != null ? 6 : 0) + m.padV * 2;
      tp.dispose();
      return h;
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
  TextSpan _inlineSpans(String text, TextStyle base, {bool tappable = false}) {
    final List<InlineSpan> spans = <InlineSpan>[];
    final RegExp pattern = RegExp(
      r'(\*\*(?<b>[^*]+)\*\*)'
      r'|(__(?<b2>[^_]+)__)'
      r'|(`(?<c>[^`]+)`)'
      r'|(\[(?<lt>[^\]]+)\]\((?<lu>[^)]+)\))'
      r'|(\*(?<i>[^*]+)\*)'
      r'|(_(?<i2>[^_]+)_)',
    );
    int last = 0;
    for (final RegExpMatch mtch in pattern.allMatches(text)) {
      if (mtch.start > last) {
        spans.add(
          TextSpan(text: text.substring(last, mtch.start), style: base),
        );
      }
      final String? b = mtch.namedGroup('b') ?? mtch.namedGroup('b2');
      final String? code = mtch.namedGroup('c');
      final String? link = mtch.namedGroup('lt');
      final String? url = mtch.namedGroup('lu');
      final String? italic = mtch.namedGroup('i') ?? mtch.namedGroup('i2');
      if (b != null) {
        spans.add(
          TextSpan(
            text: b,
            style: base.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      } else if (code != null) {
        spans.add(
          TextSpan(
            text: code,
            style: base.copyWith(
              fontFamily: 'monospace',
              fontSize: base.fontSize! - 0.5,
              color: widget.accentColor,
            ),
          ),
        );
      } else if (link != null) {
        final ValueChanged<String>? open = widget.onTapLink;
        TapGestureRecognizer? tap;
        if (tappable && open != null && url != null && url.trim().isNotEmpty) {
          final String href = url.trim();
          tap = TapGestureRecognizer()..onTap = () => open(href);
          _recognizers.add(tap);
        }
        spans.add(
          TextSpan(
            text: link,
            style: base.copyWith(
              color: widget.accentColor,
              decoration: tap == null ? null : TextDecoration.underline,
              decorationColor: widget.accentColor.withValues(alpha: 0.5),
            ),
            recognizer: tap,
            mouseCursor: tap == null ? null : SystemMouseCursors.click,
          ),
        );
      } else if (italic != null) {
        spans.add(
          TextSpan(
            text: italic,
            style: base.copyWith(fontStyle: FontStyle.italic),
          ),
        );
      }
      last = mtch.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last), style: base));
    }
    if (spans.isEmpty) spans.add(TextSpan(text: text, style: base));
    return TextSpan(children: spans);
  }
}

class _CopyButton extends StatelessWidget {
  const _CopyButton({
    required this.copied,
    required this.color,
    required this.accent,
    required this.onTap,
  });

  final bool copied;
  final Color color;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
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
