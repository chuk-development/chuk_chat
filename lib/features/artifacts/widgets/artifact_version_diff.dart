import 'dart:math' show min;

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/text/word_diff.dart';
import 'package:chuk_chat/features/artifacts/widgets/draft_diff_text.dart';

/// A unified diff for the version pane. Both versions use the full width,
/// with their own line numbers. Source stays selectable, even on a phone.
class ArtifactVersionDiff extends StatefulWidget {
  const ArtifactVersionDiff({
    super.key,
    required this.before,
    required this.after,
    required this.language,
  });

  final String before;
  final String after;
  final String language;

  @override
  State<ArtifactVersionDiff> createState() => _ArtifactVersionDiffState();
}

class _ArtifactVersionDiffState extends State<ArtifactVersionDiff> {
  late _Comparison _diff = _Comparison(widget.before, widget.after);

  @override
  void didUpdateWidget(ArtifactVersionDiff oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.before != oldWidget.before || widget.after != oldWidget.after) {
      _diff = _Comparison(widget.before, widget.after);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final de = Localizations.localeOf(context).languageCode == 'de';
    final removed = colors.error;
    final added = theme.accentForegroundOn(colors.surface);
    final label = theme.textTheme.labelMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );
    Widget note(String text) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Text(text, style: label, textAlign: TextAlign.center),
    );

    if (_diff.rows.isEmpty) {
      final same = widget.before == widget.after;
      return Center(
        child: note(
          same
              ? (de ? 'Keine Änderungen' : 'No changes')
              : (de
                    ? 'Nur die Zeilenenden unterscheiden sich.'
                    : 'Only line endings differ.'),
        ),
      );
    }
    final language = widget.language.trim();
    final summary = SelectionContainer.disabled(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            if (language.isNotEmpty)
              Text(
                language.toUpperCase(),
                style: label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            if (_diff.added > 0)
              Text('+${_diff.added}', style: label?.copyWith(color: added)),
            if (_diff.removed > 0)
              Text('−${_diff.removed}', style: label?.copyWith(color: removed)),
          ],
        ),
      ),
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: colors.surface,
        child: SelectionArea(
          child: ListView.builder(
            key: ObjectKey(_diff),
            primary: false,
            padding: const EdgeInsets.only(bottom: 16),
            itemCount: _diff.rows.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    summary,
                    if (_diff.coarse)
                      note(
                        de
                            ? 'Große Änderung. Der geänderte Abschnitt wird als Block verglichen.'
                            : 'Large change. The edited section is compared as one block.',
                      ),
                  ],
                );
              }
              final row = _diff.rows[index - 1];
              if (row.hidden > 0) {
                final label = row.context
                    ? (de ? 'unverändert' : 'unchanged')
                    : (de ? 'ausgelassen' : 'omitted');
                final lines = row.hidden == 1
                    ? (de ? 'Zeile' : 'line')
                    : (de ? 'Zeilen' : 'lines');
                return SelectionContainer.disabled(
                  child: ColoredBox(
                    color: colors.surfaceContainerLow,
                    child: note('⋯  ${row.hidden} $lines $label'),
                  ),
                );
              }
              final tint = row.context
                  ? colors.onSurfaceVariant
                  : row.before == null
                  ? added
                  : removed;
              return _CodeLine(row: row, tint: tint, digits: _diff.digits);
            },
          ),
        ),
      ),
    );
  }
}

class _CodeLine extends StatelessWidget {
  const _CodeLine({
    required this.row,
    required this.tint,
    required this.digits,
  });

  final _Row row;
  final Color tint;
  final int digits;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final base = TextStyle(
      fontFamily: 'monospace',
      fontSize: 13,
      height: 1.55,
      color: row.context ? colors.onSurfaceVariant : colors.onSurface,
    );
    final sign = row.context
        ? ' '
        : row.before == null
        ? '+'
        : '−';
    String number(int? line) => (line?.toString() ?? '').padLeft(digits);
    final numbers = '${number(row.before)} ${number(row.after)}';
    final parts = row.changes;
    final source = parts == null
        ? Text(row.text, style: base)
        : Text.rich(
            TextSpan(children: draftDiffSpans(parts, colors, base)),
            style: base,
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            constraints.maxWidth < MediaQuery.textScalerOf(context).scale(240);
        final gutter = compact ? number(row.after ?? row.before) : numbers;
        return ColoredBox(
          color: row.context ? colors.surface : tint.withValues(alpha: 0.095),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.42,
                  ),
                  child: SelectionContainer.disabled(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '$gutter $sign ',
                        style: base.copyWith(color: tint),
                      ),
                    ),
                  ),
                ),
                Expanded(child: source),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Row {
  _Row(this.before, this.after, this.text, {this.hidden = 0, this.other});

  final int? before;
  final int? after;
  final String text;
  final String? other;
  final int hidden;

  bool get context => before != null && after != null;

  // Defer detailed word matching until this row scrolls into view.
  late final List<WordDiffSegment>? changes = _changes();

  List<WordDiffSegment>? _changes() {
    final pair = other;
    if (pair == null || pair.length + text.length > 600) return null;
    final added = before == null;
    final segments = added ? wordDiff(pair, text) : wordDiff(text, pair);
    if (!draftDiffWorthShowing(segments)) return null;
    final skip = added ? WordDiffOp.removed : WordDiffOp.inserted;
    return segments.where((s) => s.op != skip).toList();
  }
}

class _Comparison {
  final rows = <_Row>[];
  int added = 0;
  int removed = 0;
  int digits = 1;
  bool coarse = false;

  _Comparison(String before, String after) {
    if (before == after) return;
    final a = _lines(before);
    final b = _lines(after);
    digits = (a.length > b.length ? a.length : b.length).toString().length;
    var head = 0;
    final common = min(a.length, b.length);
    while (head < common && a[head] == b[head]) {
      head++;
    }
    var endA = a.length, endB = b.length;
    while (endA > head && endB > head && a[endA - 1] == b[endB - 1]) {
      endA--;
      endB--;
    }
    if (head == endA && head == endB) return;
    var x = head, y = head;

    // Keep three context lines per edge and both ends of a large rewrite.
    // Preserve the original offsets even across hidden rows.
    void run(int? old, int? next, int length, {int paired = 0}) {
      final context = old != null && next != null;
      final edge = context ? 3 : 40;
      final first = context && old == 0 && next == 0 ? 0 : min(length, edge);
      final last =
          context && old + length == a.length && next + length == b.length
          ? 0
          : min(length - first, edge);
      for (var i = 0; i < length; i++) {
        final oldNo = old == null ? null : old + i + 1;
        final newNo = next == null ? null : next + i + 1;
        if (i == first && i < length - last) {
          rows.add(_Row(oldNo, newNo, '', hidden: length - last - first));
          i = length - last - 1;
          continue;
        }
        final text = old == null ? b[y + i] : a[old + i];
        final other = i >= paired
            ? null
            : old == null
            ? a[x + i]
            : b[y + i];
        rows.add(_Row(oldNo, newNo, _excerpt(text, other), other: other));
      }
    }

    final matches = _matchingLines(a, b, head, endA, endB);
    coarse = matches == null;
    void edit(int old, int next) {
      final paired = coarse ? 0 : min(old - x, next - y);
      run(x, null, old - x, paired: paired);
      run(null, y, next - y, paired: paired);
      removed += old - x;
      added += next - y;
      x = old;
      y = next;
    }

    run(0, 0, head);
    final anchors = matches ?? const [];
    for (int i = 0; i < anchors.length;) {
      final (old, next) = anchors[i];
      edit(old, next);
      var count = 1;
      while (i + count < anchors.length &&
          anchors[i + count] == (old + count, next + count)) {
        count++;
      }
      run(x, y, count);
      x += count;
      y += count;
      i += count;
    }
    edit(endA, endB);
    run(x, y, a.length - endA);
  }

  static List<String> _lines(String source) => source.isEmpty
      ? const []
      : source.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');

  /// A minified document can occupy a single line. Show the area around
  /// its first change rather than shaping half a megabyte of text at once.
  static String _excerpt(String text, String? other) {
    const limit = 640;
    if (text.length <= limit) return text;
    var offset = 0;
    if (other != null) {
      final common = min(text.length, other.length);
      while (offset < common &&
          text.codeUnitAt(offset) == other.codeUnitAt(offset)) {
        offset++;
      }
    }
    // Keep both halves of a supplementary character such as an emoji.
    bool lowSurrogate(int index) =>
        index < text.length && (text.codeUnitAt(index) & 0xFC00) == 0xDC00;
    var start = (offset - 120).clamp(0, text.length - limit);
    var end = start + limit;
    if (start > 0 && lowSurrogate(start)) start--;
    if (lowSurrogate(end)) end++;
    return '${start > 0 ? '…' : ''}${text.substring(start, end)}${end < text.length ? '…' : ''}';
  }
}

/// Longest common subsequence of source lines. A match for one line is a
/// candidate only when it extends an earlier match on both sides. Bound
/// the work on repeated lines such as braces in machine-generated files.
List<(int, int)>? _matchingLines(
  List<String> a,
  List<String> b,
  int start,
  int endA,
  int endB,
) {
  if (start == endA || start == endB) return [];
  if (endA - start + endB - start > 30000) return null;
  final positions = <String, List<int>>{};
  for (int j = start; j < endB; j++) {
    (positions[b[j]] ??= []).add(j);
  }
  var budget = 100000;
  final tails = <_Match>[];
  for (int i = start; i < endA; i++) {
    final candidates = positions[a[i]];
    if (candidates == null) continue;
    budget -= candidates.length;
    if (budget < 0) return null;
    for (final j in candidates.reversed) {
      var low = 0, high = tails.length;
      while (low < high) {
        final mid = (low + high) ~/ 2;
        if (tails[mid].j < j) {
          low = mid + 1;
        } else {
          high = mid;
        }
      }
      final match = _Match(i, j, low == 0 ? null : tails[low - 1]);
      if (low == tails.length) {
        tails.add(match);
      } else {
        tails[low] = match;
      }
    }
  }
  final result = <(int, int)>[];
  for (var m = tails.lastOrNull; m != null; m = m.previous) {
    result.add((m.i, m.j));
  }
  return result.reversed.toList();
}

class _Match {
  const _Match(this.i, this.j, this.previous);
  final int i;
  final int j;
  final _Match? previous;
}
