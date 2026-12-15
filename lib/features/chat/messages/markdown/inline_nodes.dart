import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart'
    show TapGestureRecognizer, PointerEnterEvent, PointerExitEvent;
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as m;
import 'package:markdown_widget/markdown_widget.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/features/chat/services/link_preview_service.dart';
import 'package:chuk_chat/features/chat/messages/link_preview_card.dart';
import 'package:chuk_chat/shared/text/mention_text.dart';

/// Lays [overlay] on top of [base] field by field.
///
/// `TextStyle.merge` cannot be used for this. Every style that comes from a
/// `TextTheme` entry carries `inherit: false`, and `merge` returns its argument
/// unchanged in that case. `markdown_widget` merges inline styles as
/// `inlineStyle.merge(parentStyle)`, so with a theme-derived paragraph style the
/// inline style is thrown away whole — that is why inline code lost its
/// monospace font and its background, and why a link inside a heading dropped
/// back to body size. This helper keeps the surrounding style and applies only
/// the fields the inline element really wants to change.
TextStyle _overlayStyle(TextStyle? base, TextStyle overlay) {
  if (base == null) return overlay;
  return base.copyWith(
    color: overlay.color,
    backgroundColor: overlay.backgroundColor,
    fontFamily: overlay.fontFamily,
    fontSize: overlay.fontSize,
    fontWeight: overlay.fontWeight,
    fontStyle: overlay.fontStyle,
    letterSpacing: overlay.letterSpacing,
    height: overlay.height,
    decoration: overlay.decoration,
    decorationColor: overlay.decorationColor,
    decorationStyle: overlay.decorationStyle,
    decorationThickness: overlay.decorationThickness,
  );
}

/// Inline `` `code` `` that keeps its monospace font, its own colour and its
/// background chip in every context — paragraph, heading, list item and block
/// quote. The size follows the surrounding text so code inside a heading stays
/// heading-sized.
class InlineCodeNode extends SpanNode {
  InlineCodeNode(this.text, this.codeStyle);

  final String text;
  final TextStyle codeStyle;

  @override
  InlineSpan build() => TextSpan(text: text, style: style);

  @override
  TextStyle get style {
    final TextStyle merged = _overlayStyle(parentStyle, codeStyle);
    final double? parentSize = parentStyle?.fontSize;
    if (parentSize == null) return merged;
    return merged.copyWith(fontSize: parentSize * 0.92);
  }
}

/// A link that reads as a link: the accent colour plus an underline in that
/// same colour, without losing the size or the weight of the text around it.
class AccentLinkNode extends LinkNode {
  AccentLinkNode(
    super.attributes,
    super.linkConfig,
    this.accentColor, {
    this.hoverContext,
  });

  final Color accentColor;

  /// When set, the link gets the site icon in front of it, a bare URL reads
  /// as `host/path`, the mouse opens the preview card on hover and a long
  /// press opens it on touch (`lib/features/chat/messages/link_preview_card.dart`).
  final BuildContext? hoverContext;

  @override
  InlineSpan build() {
    final BuildContext? ctx = hoverContext;
    final String url = attributes['href'] ?? '';
    if (ctx == null || !isPreviewableUrl(url)) return super.build();
    final TextStyle linkStyle = style;
    final double fontSize = linkStyle.fontSize ?? 15;
    final TapGestureRecognizer recognizer = linkPreviewRecognizer(ctx, url, () {
      final void Function(String)? onTap = linkConfig.onTap;
      if (onTap != null) {
        onTap(url);
      } else {
        launchUrl(Uri.parse(url));
      }
    });
    final List<InlineSpan> built = <InlineSpan>[
      for (final SpanNode child in children) child.build(),
    ];
    final String text = built.map((InlineSpan s) => s.toPlainText()).join();
    final List<InlineSpan> label = linkTextIsUrl(text, url)
        ? <InlineSpan>[TextSpan(text: shortUrlLabel(url), style: linkStyle)]
        : built;
    return TextSpan(
      children: <InlineSpan>[
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          // No underline under the icon: only the name is underlined.
          style: linkStyle.copyWith(decoration: TextDecoration.none),
          child: Padding(
            padding: EdgeInsets.only(right: fontSize * 0.28),
            child: LinkFavicon(url: url, size: fontSize),
          ),
        ),
        for (final InlineSpan span in label)
          _decorate(span, ctx, url, recognizer),
      ],
    );
  }

  static InlineSpan _decorate(
    InlineSpan span,
    BuildContext ctx,
    String url,
    TapGestureRecognizer recognizer,
  ) {
    if (span is! TextSpan) return span;
    return TextSpan(
      text: span.text,
      children: span.children
          ?.map((InlineSpan c) => _decorate(c, ctx, url, recognizer))
          .toList(),
      style: span.style,
      recognizer: recognizer,
      mouseCursor: SystemMouseCursors.click,
      onEnter: (PointerEnterEvent e) => LinkPreviewHover.enter(ctx, url, e),
      onExit: (PointerExitEvent e) => LinkPreviewHover.exit(),
      semanticsLabel: span.semanticsLabel,
      locale: span.locale,
      spellOut: span.spellOut,
    );
  }

  @override
  TextStyle get style => _overlayStyle(
    parentStyle,
    TextStyle(
      color: accentColor,
      decoration: TextDecoration.underline,
      decorationColor: accentColor,
      decorationThickness: 1.2,
    ),
  );
}

/// Tag used to identify LaTeX elements
const String markdownLatexTag = 'latex';

const String markdownMentionTag = 'chuk-mention';

/// A group's `@handle` (CHAT-286): only the handles it is given, and only
/// where a mention may stand (`mention_text.dart`, [mentionAt]). The node
/// keeps the `@` in its text.
class MentionSyntax extends m.InlineSyntax {
  MentionSyntax(this.handles)
    : cacheSalt = '\u0000mention:${(handles.toList()..sort()).join(',')}\u0000',
      super(r'@[A-Za-z0-9][A-Za-z0-9-]*', startCharacter: 0x40);

  final Set<String> handles;

  /// Keys the shared parse cache apart from a parse without mentions.
  final String cacheSalt;

  @override
  bool tryMatch(m.InlineParser parser, [int? startMatchPos]) {
    final int at = startMatchPos ?? parser.pos;
    final (int, int)? hit = mentionAt(parser.source, at, handles);
    if (hit == null) return false;
    parser.writeText();
    parser.addNode(
      m.Element.text(
        markdownMentionTag,
        parser.source.substring(hit.$1, hit.$2),
      ),
    );
    parser.consume(hit.$2 - hit.$1);
    return true;
  }

  @override
  bool onMatch(m.InlineParser parser, Match match) => false;
}

/// A mention in an answer: the text around it, marked ([mentionStyle]).
class MentionNode extends SpanNode {
  MentionNode(this.text);

  final String text;

  @override
  InlineSpan build() => TextSpan(
    text: text,
    style: mentionStyle(parentStyle ?? const TextStyle()),
  );
}

/// LaTeX inline syntax parser - matches $$...$$ and \(...\) and \[...\].
///
/// Single-dollar math is intentionally unsupported because prose often uses
/// dollar amounts, and pairing those amounts across a sentence hides the
/// currency text inside a math span.
class LatexSyntax extends m.InlineSyntax {
  LatexSyntax()
    : super(r'(\$\$[\s\S]+?\$\$)|(\\\([\s\S]+?\\\))|(\\\[[\s\S]+?\\\])');

  @override
  bool onMatch(m.InlineParser parser, Match match) {
    final String input = match.input.substring(match.start, match.end);
    String content;
    bool isBlock;

    if (input.startsWith(r'\[') && input.endsWith(r'\]')) {
      // Block math: \[...\]
      content = input.substring(2, input.length - 2).trim();
      isBlock = true;
    } else if (input.startsWith(r'\(') && input.endsWith(r'\)')) {
      // Inline math: \(...\)
      content = input.substring(2, input.length - 2).trim();
      isBlock = false;
    } else {
      // Block math: $$...$$ (only remaining alternative the regex can emit)
      content = input.substring(2, input.length - 2).trim();
      isBlock = true;
    }

    final m.Element el = m.Element.text(markdownLatexTag, content);
    el.attributes['isBlock'] = isBlock.toString();
    el.attributes['content'] = content;
    parser.addNode(el);
    return true;
  }
}

/// LaTeX node that renders math using flutter_math_fork
class LatexNode extends SpanNode {
  final Map<String, String> attributes;
  final Color textColor;

  LatexNode(this.attributes, {required this.textColor});

  @override
  InlineSpan build() {
    final String content = attributes['content'] ?? '';
    final bool isBlock = attributes['isBlock'] == 'true';

    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: _buildMathWidget(content, isBlock),
    );
  }

  Widget _buildMathWidget(String tex, bool isBlock) {
    if (tex.isEmpty) {
      return const SizedBox.shrink();
    }

    try {
      // Use Math.tex so selection can flow through via parent SelectionArea
      final mathWidget = Math.tex(
        tex,
        textStyle: TextStyle(color: textColor, fontSize: 14),
        mathStyle: isBlock ? MathStyle.display : MathStyle.text,
        onErrorFallback: (FlutterMathException e) {
          // Fallback shows raw LaTeX in monospace
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            decoration: BoxDecoration(
              color: textColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              tex,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                color: textColor.withValues(alpha: 0.7),
              ),
            ),
          );
        },
      );

      if (isBlock) {
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          margin: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: textColor.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: textColor.withValues(alpha: 0.1)),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: mathWidget,
          ),
        );
      }

      return mathWidget;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('LaTeX rendering error: $e');
      }
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(
          color: textColor.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          tex,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 13,
            color: textColor.withValues(alpha: 0.7),
          ),
        ),
      );
    }
  }
}
