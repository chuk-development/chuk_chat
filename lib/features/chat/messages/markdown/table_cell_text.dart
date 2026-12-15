import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Compiled once and shared by [ChukTable] and [ChukTableClassic] for inline
/// cell markdown (**bold**, *italic*, `code`, [label](url)).
final RegExp kChukTableInlinePattern = RegExp(
  r'(\*\*(?<b>[^*]+)\*\*)'
  r'|(__(?<b2>[^_]+)__)'
  r'|(`(?<c>[^`]+)`)'
  r'|(\[(?<lt>[^\]]+)\]\((?<lu>[^)]+)\))'
  r'|(\*(?<i>[^*]+)\*)'
  r'|(_(?<i2>[^_]+)_)',
);

/// Both table layouts use the same cell syntax. Measuring a cell passes no
/// callback so it never registers a gesture. The caller disposes recognizers.
TextSpan tableCellText(
  String text,
  TextStyle base, {
  required Color accent,
  required double fontSize,
  required ValueChanged<String>? open,
  required List<TapGestureRecognizer> recognizers,
  required bool classic,
}) {
  final List<InlineSpan> spans = <InlineSpan>[];
  int last = 0;
  for (final RegExpMatch mtch in kChukTableInlinePattern.allMatches(text)) {
    if (mtch.start > last) {
      spans.add(TextSpan(text: text.substring(last, mtch.start), style: base));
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
            fontSize: (base.fontSize ?? fontSize) - 0.5,
            color: accent,
          ),
        ),
      );
    } else if (link != null) {
      TapGestureRecognizer? tap;
      if (open != null && url != null && url.trim().isNotEmpty) {
        final String href = url.trim();
        tap = TapGestureRecognizer()..onTap = () => open(href);
        recognizers.add(tap);
      }
      spans.add(
        TextSpan(
          text: link,
          style: !classic && tap == null
              ? base
              : base.copyWith(
                  color: accent,
                  decoration: tap == null ? null : TextDecoration.underline,
                  decorationColor: classic
                      ? accent.withValues(alpha: 0.5)
                      : accent,
                  decorationThickness: classic ? null : 1.2,
                ),
          recognizer: tap,
          mouseCursor: !classic || tap == null
              ? null
              : SystemMouseCursors.click,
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
