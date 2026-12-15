// lib/features/chat/composer/chip_text_controller.dart
//
// The composer's text controller with atomic chips (deepseek-harness idea
// 68). An item picked from the `/` or `@` menu becomes a chip: its text stays
// in [text] as it is sent ("/deep-research", "@Project notes"), so every send
// path reads the message unchanged, but the field draws the range as one pill
// ([buildTextSpan], a WidgetSpan) and edits treat it as one character:
//
// * the caret never stops inside a chip;
// * the first Backspace at the end of a chip selects it, the second deletes
//   it (Delete before a chip does the same from the other side);
// * an edit that cuts into a chip turns it back into plain text.
import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/theme/constants.dart' show kRadiusXs;
import 'package:chuk_chat/core/data/json_helpers.dart' show tryDecodeJsonObject;
import 'package:chuk_chat/features/tools/parsing/tool_parser.dart'
    show extractBalancedObject;
import 'package:chuk_chat/features/artifacts/html/artifact_preview_controller.dart'
    show ArtifactElement;
import 'package:chuk_chat/shared/icons/element_inspect_icon.dart';

/// What a chip stands for. Drives its glyph.
enum ComposerChipKind {
  skill,
  mode,
  file,
  agent,
  workspace,
  chat,
  command,
  element,
}

/// One chip: the range [start, end) of the controller's text.
@immutable
class ComposerChip {
  const ComposerChip({
    required this.start,
    required this.end,
    required this.label,
    this.kind = ComposerChipKind.file,
    this.selector,
  });

  final int start;
  final int end;
  final String label;
  final ComposerChipKind kind;
  final String? selector;

  int get length => end - start;

  ComposerChip shift(int delta) => ComposerChip(
    start: start + delta,
    end: end + delta,
    label: label,
    kind: kind,
    selector: selector,
  );

  bool containsInside(int offset) => offset > start && offset < end;

  static final _page = RegExp(r'Page \[[a-zA-Z0-9_.:/-]{1,256}\] ');

  /// Stored drafts and messages contain the send text alone. Recognize only
  /// exact picks emitted by the preview, at a line start or after a pick.
  /// A quoted example, an extra JSON key or a malformed pick stays visible.
  static List<ComposerChip> pageElements(String text) {
    if (!text.contains(ArtifactElement.promptPrefix)) return const [];
    final chips = <ComposerChip>[];
    int start = 0;
    bool fenced = false;
    while (start < text.length) {
      if (text.startsWith('```', start)) fenced = !fenced;
      final pick = fenced ? null : _pageElementAt(text, start);
      if (pick != null) {
        chips.add(pick);
        start = pick.end + 1;
        continue;
      }
      final line = text.indexOf('\n', start);
      if (line < 0) break;
      start = line + 1;
    }
    return chips;
  }

  static ComposerChip? _pageElementAt(String text, int start) {
    final marker = _page.matchAsPrefix(text, start)?.end ?? start;
    if (!text.startsWith(ArtifactElement.promptPrefix, marker)) return null;
    final offset = marker + ArtifactElement.promptPrefix.length;
    // Includes room for JSON escaping in all of the bounded page fields.
    final raw = extractBalancedObject(text, offset, maxLength: 8192);
    if (raw == null) return null;
    final end = offset + raw.length;
    if (end < text.length && text[end] != ' ' && text[end] != '\n') return null;
    final element = ArtifactElement.fromJson(tryDecodeJsonObject(raw));
    if (element == null || element.promptText != text.substring(marker, end)) {
      return null;
    }
    return ComposerChip(
      start: start,
      end: end,
      label: '<${element.tag.toLowerCase()}>',
      kind: ComposerChipKind.element,
      selector: element.selector,
    );
  }
}

class ChipTextEditingController extends TextEditingController {
  ChipTextEditingController({super.text});

  List<ComposerChip> _chips = <ComposerChip>[];

  /// The chips, ordered by position.
  List<ComposerChip> get chips => List<ComposerChip>.unmodifiable(_chips);

  /// Only for opening a saved draft or an edit. Pasting remains plain text.
  void restoreText(String saved) {
    _chips = ComposerChip.pageElements(saved);
    super.value = TextEditingValue(
      text: saved,
      selection: TextSelection.collapsed(offset: saved.length),
    );
  }

  /// The chip that covers [offset] strictly inside, or null.
  ComposerChip? chipInside(int offset) {
    for (final ComposerChip c in _chips) {
      if (c.containsInside(offset)) return c;
    }
    return null;
  }

  /// Whether [offset] lies in a chip, its first character included.
  bool isInChip(int offset) =>
      _chips.any((ComposerChip c) => offset >= c.start && offset < c.end);

  /// Consecutive picks share one line. Each chip still owns its complete
  /// page reference in [text] and its own selector for inspection.
  void appendElementReference(String reference, String selector) {
    final previous = _chips.lastOrNull;
    if (previous != null &&
        previous.kind == ComposerChipKind.element &&
        text.substring(previous.end).trim().isEmpty) {
      if (previous.end == text.length) {
        replaceRangePlain(text.length, text.length, ' ');
      }
    } else if (text.isNotEmpty && !text.endsWith('\n')) {
      replaceRangePlain(text.length, text.length, '\n');
    }
    insertChip(
      start: text.length,
      end: text.length,
      literal: reference,
      label: _elementLabel(reference, selector),
      kind: ComposerChipKind.element,
      selector: selector,
    );
  }

  // An ID like #search doesn't reveal the tag. Read it once from the
  // page pick, never from arbitrary text typed or pasted into the field.
  static String _elementLabel(String reference, String selector) {
    final pick = ComposerChip._pageElementAt(reference, 0);
    if (pick != null && pick.selector == selector) return pick.label;
    // A Sidekick browser sends a CSS path alone.
    final leaf = selector.split(' > ').last;
    final tag = RegExp(r'^[a-zA-Z][\w-]*(?=[:.#\[]|$)').stringMatch(leaf);
    if (tag != null) return '<${tag.toLowerCase()}>';
    return leaf.characters.length > 24
        ? '…${leaf.characters.takeLast(23)}'
        : leaf;
  }

  /// Replaces [start, end) with [literal] plus one space and makes
  /// [literal] a chip drawn as [label]. The caret goes after the space.
  void insertChip({
    required int start,
    required int end,
    required String literal,
    required String label,
    ComposerChipKind kind = ComposerChipKind.file,
    String? selector,
  }) {
    final String old = text;
    final int s = start.clamp(0, old.length);
    final int e = end.clamp(s, old.length);
    final String inserted = '$literal ';
    final String next = old.replaceRange(s, e, inserted);
    final int delta = inserted.length - (e - s);
    final List<ComposerChip> kept = <ComposerChip>[
      for (final ComposerChip c in _chips)
        if (c.end <= s) c else if (c.start >= e) c.shift(delta),
      ComposerChip(
        start: s,
        end: s + literal.length,
        label: label,
        kind: kind,
        selector: selector,
      ),
    ]..sort((ComposerChip a, ComposerChip b) => a.start.compareTo(b.start));
    _chips = kept;
    super.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: s + inserted.length),
    );
  }

  /// Replaces [start, end) with [replacement] as plain text, moving the
  /// chips after it (the menu removes its trigger token this way).
  void replaceRangePlain(int start, int end, String replacement) {
    final String old = text;
    final int s = start.clamp(0, old.length);
    final int e = end.clamp(s, old.length);
    final int delta = replacement.length - (e - s);
    _chips = <ComposerChip>[
      for (final ComposerChip c in _chips)
        if (c.end <= s) c else if (c.start >= e) c.shift(delta),
    ];
    super.value = TextEditingValue(
      text: old.replaceRange(s, e, replacement),
      selection: TextSelection.collapsed(offset: s + replacement.length),
    );
  }

  @override
  set value(TextEditingValue newValue) {
    if (_chips.isEmpty) {
      super.value = newValue;
      return;
    }
    super.value = _applyAtomic(super.value, newValue);
  }

  TextEditingValue _applyAtomic(TextEditingValue old, TextEditingValue next) {
    if (old.text == next.text) {
      return next.copyWith(selection: _snapSelection(old.selection, next));
    }

    final _Edit edit = _Edit.between(old, next);

    // Backspace at the end of a chip, or Delete at its start: select the
    // chip first instead of cutting one character out of it.
    if (old.selection.isCollapsed && edit.inserted == 0 && edit.removed == 1) {
      final int caret = old.selection.baseOffset;
      for (final ComposerChip c in _chips) {
        final bool backspace = edit.start == caret - 1 && c.end == caret;
        final bool delete = edit.start == caret && c.start == caret;
        if (backspace || delete) {
          return old.copyWith(
            selection: TextSelection(baseOffset: c.start, extentOffset: c.end),
            composing: TextRange.empty,
          );
        }
      }
    }

    final int removedEnd = edit.start + edit.removed;
    final int delta = edit.inserted - edit.removed;
    _chips = <ComposerChip>[
      for (final ComposerChip c in _chips)
        if (c.end <= edit.start)
          c
        else if (c.start >= removedEnd)
          c.shift(delta),
    ];
    return next.copyWith(selection: _snapSelection(old.selection, next));
  }

  /// Keeps a collapsed caret out of chips: it goes to the chip edge in the
  /// direction it moved. A range selection grows to whole chips.
  TextSelection _snapSelection(TextSelection before, TextEditingValue next) {
    final TextSelection sel = next.selection;
    if (!sel.isValid || _chips.isEmpty) return sel;
    if (sel.isCollapsed) {
      final ComposerChip? c = chipInside(sel.baseOffset);
      if (c == null) return sel;
      final bool movingLeft =
          before.isValid && sel.baseOffset < before.baseOffset;
      return TextSelection.collapsed(offset: movingLeft ? c.start : c.end);
    }
    int base = sel.baseOffset;
    int extent = sel.extentOffset;
    final ComposerChip? atBase = chipInside(base);
    final ComposerChip? atExtent = chipInside(extent);
    if (atBase != null) base = base <= extent ? atBase.start : atBase.end;
    if (atExtent != null) {
      extent = extent >= base ? atExtent.end : atExtent.start;
    }
    return TextSelection(baseOffset: base, extentOffset: extent);
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final String t = text;
    final List<ComposerChip> chips = <ComposerChip>[
      for (final ComposerChip c in _chips)
        if (c.start >= 0 && c.end <= t.length && c.length > 0) c,
    ];
    if (chips.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final TextRange composing = value.composing;
    final bool showComposing =
        withComposing && composing.isValid && !composing.isCollapsed;
    final List<InlineSpan> children = <InlineSpan>[];

    void plain(int from, int to) {
      if (to <= from) return;
      if (showComposing && composing.start < to && composing.end > from) {
        final int cs = composing.start.clamp(from, to);
        final int ce = composing.end.clamp(from, to);
        if (cs > from) children.add(TextSpan(text: t.substring(from, cs)));
        children.add(
          TextSpan(
            text: t.substring(cs, ce),
            style: const TextStyle(decoration: TextDecoration.underline),
          ),
        );
        if (to > ce) children.add(TextSpan(text: t.substring(ce, to)));
        return;
      }
      children.add(TextSpan(text: t.substring(from, to)));
    }

    int at = 0;
    for (final ComposerChip c in chips) {
      if (c.start < at) continue;
      plain(at, c.start);
      // One placeholder for the chip's first character; the rest of the
      // chip's text is laid out with no width, so every offset still maps
      // to the text and the caret skips across it.
      children.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: c.kind == ComposerChipKind.element
              ? ElementChip(
                  chip: c,
                  selected:
                      selection.start <= c.start && selection.end >= c.end,
                )
              : ComposerChipPill(chip: c, textStyle: style),
        ),
      );
      if (c.length > 1) {
        children.add(
          TextSpan(
            text: t.substring(c.start + 1, c.end),
            semanticsLabel: c.kind == ComposerChipKind.element ? c.label : null,
            style: const TextStyle(
              fontSize: 0.01,
              letterSpacing: 0,
              color: Color(0x00000000),
            ),
          ),
        );
      }
      at = c.end;
    }
    plain(at, t.length);
    return TextSpan(style: style, children: children);
  }
}

class ElementChip extends StatelessWidget {
  const ElementChip({super.key, required this.chip, required this.selected});

  final ComposerChip chip;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFF93C5FD) : const Color(0xFF175EAE);
    return Tooltip(
      message: chip.selector ?? chip.label,
      constraints: const BoxConstraints(maxWidth: 320),
      preferBelow: false,
      child: Container(
        key: ValueKey<String>('composer-chip-${chip.start}'),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        decoration: BoxDecoration(
          color: ink.withValues(alpha: dark ? .19 : .10),
          borderRadius: BorderRadius.circular(kRadiusXs),
        ),
        foregroundDecoration: selected
            ? BoxDecoration(
                border: Border.all(color: ink),
                borderRadius: BorderRadius.circular(kRadiusXs),
              )
            : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          textDirection: TextDirection.ltr,
          children: [
            ElementInspectIcon(color: ink, size: 13),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                chip.label,
                textDirection: TextDirection.ltr,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  height: 1.25,
                  letterSpacing: 0,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The pill a chip is drawn as.
class ComposerChipPill extends StatelessWidget {
  const ComposerChipPill({super.key, required this.chip, this.textStyle});

  final ComposerChip chip;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final double size = (textStyle?.fontSize ?? 14) * 0.92;
    return Container(
      key: ValueKey<String>('composer-chip-${chip.start}'),
      margin: const EdgeInsets.symmetric(horizontal: 1),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        // Below 28 px tall: the compact-chip corner (docs/DESIGN.md §6.1).
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        chip.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: scheme.onSecondaryContainer,
          fontSize: size,
          fontWeight: FontWeight.w600,
          height: 1.2,
        ),
      ),
    );
  }
}

/// One edit between two texts: at [start], [removed] characters went and
/// [inserted] came.
class _Edit {
  const _Edit(this.start, this.removed, this.inserted);

  final int start;
  final int removed;
  final int inserted;

  static _Edit between(TextEditingValue old, TextEditingValue next) {
    final String a = old.text;
    final String b = next.text;
    // The selection tells where a keystroke happened; prefer it, because a
    // repeated character makes the plain prefix/suffix diff ambiguous.
    final TextSelection os = old.selection;
    final TextSelection ns = next.selection;
    if (os.isValid && ns.isValid && ns.isCollapsed) {
      final int from = os.start;
      final int to = os.end;
      final int caret = ns.baseOffset;
      final int inserted = caret - from;
      if (from >= 0 &&
          to <= a.length &&
          inserted >= 0 &&
          b.length - inserted == a.length - (to - from) &&
          b.startsWith(a.substring(0, from)) &&
          b.substring(caret) == a.substring(to)) {
        return _Edit(from, to - from, inserted);
      }
      // Backspace with a collapsed caret: one character before it went.
      if (os.isCollapsed &&
          caret == from - 1 &&
          a.length - b.length == 1 &&
          b == a.replaceRange(from - 1, from, '')) {
        return _Edit(from - 1, 1, 0);
      }
    }
    int p = 0;
    final int max = a.length < b.length ? a.length : b.length;
    while (p < max && a.codeUnitAt(p) == b.codeUnitAt(p)) {
      p++;
    }
    int s = 0;
    while (s < max - p &&
        a.codeUnitAt(a.length - 1 - s) == b.codeUnitAt(b.length - 1 - s)) {
      s++;
    }
    return _Edit(p, a.length - p - s, b.length - p - s);
  }
}
