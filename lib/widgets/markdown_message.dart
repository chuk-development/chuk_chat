// lib/widgets/markdown_message.dart

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder, Uint8List;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/material.dart';

import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:highlight/highlight.dart' as hi;
import 'package:http/http.dart' as http;
import 'package:chuk_chat/utils/highlight_registry.dart' as highlight_registry;
import 'package:markdown/markdown.dart' as m;
import 'package:markdown_widget/markdown_widget.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/services/artifacts/preview_document.dart';
import 'package:chuk_chat/services/current_user.dart';
import 'package:chuk_chat/ui/expressive/connected_group.dart';
import 'package:chuk_chat/ui/expressive/expressive_screen.dart';
import 'package:chuk_chat/ui/expressive/motion.dart';
import 'package:chuk_chat/utils/answer_blocks_parser.dart';
import 'package:chuk_chat/utils/host_lookup.dart';
import 'package:chuk_chat/utils/input_validator.dart';
import 'package:chuk_chat/utils/lru_byte_cache.dart';
import 'package:chuk_chat/utils/non_public_ip.dart';
import 'package:chuk_chat/utils/phone_linkify.dart';
import 'package:chuk_chat/utils/tool_parser.dart'
    show clearToolProtocolScanCache;
import 'package:chuk_chat/widgets/chuk_table.dart';
import 'package:chuk_chat/widgets/chuk_table_classic.dart';
import 'package:chuk_chat/services/link_preview_service.dart'
    show linkTextIsUrl, shortUrlLabel;
import 'package:chuk_chat/widgets/link_preview_card.dart';
import 'package:chuk_chat/utils/favicon.dart';
import 'package:chuk_chat/widgets/icons/huge_icon.dart';
import 'package:chuk_chat/widgets/icons/icon_map.dart';
import 'package:chuk_chat/constants.dart'
    show kRadiusLg, kRadiusSm, innerRadius;
import 'package:chuk_chat/widgets/display_size_image.dart';
import 'package:chuk_chat/widgets/html_artifact_view.dart';
import 'package:chuk_chat/widgets/mention_text.dart';
import 'package:chuk_chat/widgets/web_preview_scope.dart';

part 'answer_blocks.dart';
part 'markdown_code_preview.dart';
part 'visual_answer_blocks.dart';
part 'visual_answer_blocks_more.dart';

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
  /// press opens it on touch (`lib/widgets/link_preview_card.dart`).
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

/// One slice of a message: plain markdown, a GFM table block, or an answer
/// block (`::: steps`, `::: timeline`, `::: scale`, a `> [!NOTE]` alert).
class _MdSegment {
  const _MdSegment(
    this.text, {
    required this.isTable,
    this.table,
    this.block,
    this.tableSource = '',
  });
  final String text;
  final bool isTable;
  final ParsedTable? table;
  final AnswerBlockSegment? block;

  /// The lines a table was parsed from, to tell two tables apart.
  final String tableSource;
}

/// Splits raw markdown into alternating plain-markdown and table segments so
/// tables can render with the native [ChukTable] while everything else flows
/// through `markdown_widget`. Tables inside fenced code blocks are left alone.
/// Parse results by message text, shared by every [MarkdownMessage].
///
/// A bubble parses its text when its state is created. In the Agents build the
/// chat screen, and with it every bubble, is created again on each agent
/// switch, so the same transcript was split and parsed again every time. The
/// split and the markdown parse depend on the text alone, so they are kept
/// here; the widgets are still built fresh for the current theme and bubble.
/// Insertion order makes the eviction oldest-first.
///
/// Only settled text is stored ([keep]): a streaming answer changes its text
/// on every chunk, and storing each partial would push the transcript out.
/// The texts are one account's plaintext, so the cache empties when the
/// signed-in user changes.
class _MdParseCache {
  static const int _max = 400;
  static final Map<String, List<_MdSegment>> _segments =
      <String, List<_MdSegment>>{};
  static final Map<String, List<m.Node>> _nodes = <String, List<m.Node>>{};
  static String? _owner;

  static void _syncOwner() {
    final String? user = CurrentUser.id;
    if (user == _owner) return;
    _owner = user;
    _segments.clear();
    _nodes.clear();
  }

  /// Drops every kept parse. Sign-out calls this, so the plaintext does not
  /// wait in memory for the next user to be noticed by [_syncOwner].
  static void clear() {
    _segments.clear();
    _nodes.clear();
    _owner = null;
  }

  static void _put<V>(Map<String, V> map, String key, V value) {
    if (map.length >= _max) map.remove(map.keys.first);
    map[key] = value;
  }

  static List<_MdSegment> segmentsFor(String text, {required bool keep}) {
    _syncOwner();
    final List<_MdSegment>? hit = _segments[text];
    if (hit != null) return hit;
    final List<_MdSegment> built = List<_MdSegment>.unmodifiable(
      _splitSegments(text),
    );
    if (keep) _put(_segments, text, built);
    return built;
  }

  /// The same parse `MarkdownGenerator.buildWidgets` runs, with the
  /// generator's own syntaxes. The cache is keyed by text alone, so every
  /// caller must hand in the same syntaxes; there is one generator setup.
  static List<m.Node> nodesFor(
    String data, {
    required bool keep,
    required MarkdownGenerator generator,
  }) {
    _syncOwner();
    // A group's mention syntax parses the same text differently, so its
    // parse is kept under its own key.
    final String key = _syntaxSalt(generator) + data;
    final List<m.Node>? hit = _nodes[key];
    if (hit != null) return hit;
    final m.Document document = m.Document(
      extensionSet: generator.extensionSet ?? m.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
      inlineSyntaxes: generator.inlineSyntaxList,
      blockSyntaxes: generator.blockSyntaxList,
    );
    final List<m.Node> parsed = List<m.Node>.unmodifiable(
      document.parseLines(data.split(WidgetVisitor.defaultSplitRegExp)),
    );
    if (keep) _put(_nodes, key, parsed);
    return parsed;
  }

  static String _syntaxSalt(MarkdownGenerator generator) {
    for (final m.InlineSyntax s in generator.inlineSyntaxList) {
      if (s is MentionSyntax) return s.cacheSalt;
    }
    return '';
  }
}

/// `MarkdownGenerator.buildWidgets` of markdown_widget 2.3, with the parse
/// taken from [_MdParseCache]. The visitor only reads the nodes, so one parse
/// serves every build of the same text.
List<Widget> _buildMarkdownWidgets(
  MarkdownGenerator generator,
  String data,
  MarkdownConfig config, {
  required bool keepParse,
  List<m.Node>? nodes,
  _ReusePool? reuse,
}) {
  final WidgetVisitor visitor = WidgetVisitor(
    config: config,
    generators: generator.generators,
    textGenerator: generator.textGenerator,
    richTextBuilder: generator.richTextBuilder,
    splitRegExp: WidgetVisitor.defaultSplitRegExp,
  );
  final List<m.Node> parsed =
      nodes ??
      _MdParseCache.nodesFor(data, keep: keepParse, generator: generator);
  Widget line(SpanNode span) => Padding(
    padding: generator.linesMargin,
    child:
        generator.richTextBuilder?.call(span.build()) ??
        Text.rich(span.build()),
  );
  if (reuse != null) {
    // One top-level node at a time (the visitor starts each node afresh),
    // so an unchanged node keeps the widget it had.
    return <Widget>[
      for (final m.Node node in parsed)
        reuse.take(node, () => line(visitor.visit(<m.Node>[node]).single)),
    ];
  }
  final List<SpanNode> spans = visitor.visit(parsed);
  return <Widget>[for (final SpanNode span in spans) line(span)];
}

/// The widgets of the last update, offered again to the next one in order
/// (CHAT-228). The open tail of a streaming text is built on every update;
/// a block that did not change (same node tree, same table, same answer
/// block) takes its old widget, the same object, so Flutter skips it. Only
/// the block being written gets a new widget.
///
/// Every widget made here is wrapped in a [RepaintBoundary]: the only
/// difference of an incrementally rendered text from a whole render. It
/// does not change layout or pixels; without it each flush repainted every
/// paragraph of the answer (O(n) per flush).
class _ReusePool {
  _ReusePool(this._previous);

  final List<(Object, Widget)> _previous;
  final List<(Object, Widget)> built = <(Object, Widget)>[];
  int _next = 0;

  /// The widget for the item with [key]: the old one when the item at this
  /// place had an equal key, else a new one from [build]. Matching stops at
  /// the first item that changed.
  Widget take(Object key, Widget Function() build) {
    if (_next < _previous.length && _sameKey(_previous[_next].$1, key)) {
      final Widget old = _previous[_next++].$2;
      built.add((key, old));
      return old;
    }
    _next = _previous.length;
    // Each block paints into its own layer while the text grows: a new
    // token repaints the block it lands in, not every block above it.
    final Widget made = RepaintBoundary(child: build());
    built.add((key, made));
    return made;
  }

  /// A position to go back to when a build is thrown away.
  (int, int) mark() => (_next, built.length);

  void reset((int, int) at) {
    _next = at.$1;
    built.removeRange(at.$2, built.length);
  }

  static bool _sameKey(Object a, Object b) {
    if (a is m.Node && b is m.Node) return _sameNode(a, b);
    if (a is AnswerBlockSegment && b is AnswerBlockSegment) {
      return a.kind == b.kind &&
          a.arg == b.arg &&
          a.closed == b.closed &&
          listEquals(a.lines, b.lines);
    }
    if (a is _TableKey && b is _TableKey) return a.source == b.source;
    return false;
  }
}

/// A table by the lines it came from.
class _TableKey {
  const _TableKey(this.source);
  final String source;
}

/// Answer blocks first, then the tables inside the Markdown between them.
/// Both splits skip fenced code, so a `:::` or a `|` in code stays code.
///
/// [sawBlockBefore]: [text] is the end of a longer text whose earlier part
/// had an answer block (see [splitAnswerBlocks]).
List<_MdSegment> _splitSegments(String text, {bool sawBlockBefore = false}) {
  final List<_MdSegment> out = <_MdSegment>[];
  for (final AnswerSegment seg in splitAnswerBlocks(
    text,
    sawBlockBefore: sawBlockBefore,
  )) {
    switch (seg) {
      case AnswerTextSegment(:final String text):
        out.addAll(_splitMarkdownTables(text));
      case AnswerBlockSegment():
        out.add(_MdSegment('', isTable: false, block: seg));
    }
  }
  return out;
}

List<_MdSegment> _splitMarkdownTables(String text) {
  final List<String> lines = text.split('\n');
  final List<_MdSegment> segments = <_MdSegment>[];
  final StringBuffer textBuf = StringBuffer();
  bool inFence = false;

  void flushText() {
    if (textBuf.isNotEmpty) {
      segments.add(_MdSegment(textBuf.toString(), isTable: false));
      textBuf.clear();
    }
  }

  int i = 0;
  while (i < lines.length) {
    final String line = lines[i];
    final String trimmed = line.trimLeft();
    if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
      inFence = !inFence;
      textBuf.writeln(line);
      i++;
      continue;
    }

    final bool couldBeHeader =
        !inFence &&
        line.contains('|') &&
        i + 1 < lines.length &&
        isTableDelimiterRow(lines[i + 1]) &&
        splitTableRow(line).length == splitTableRow(lines[i + 1]).length;

    if (couldBeHeader) {
      int j = i + 2;
      while (j < lines.length &&
          lines[j].trim().isNotEmpty &&
          lines[j].contains('|') &&
          !lines[j].trimLeft().startsWith('```') &&
          !lines[j].trimLeft().startsWith('~~~')) {
        j++;
      }
      final ParsedTable? parsed = parseTable(lines.sublist(i, j));
      if (parsed != null) {
        flushText();
        segments.add(
          _MdSegment(
            '',
            isTable: true,
            table: parsed,
            tableSource: lines.sublist(i, j).join('\n'),
          ),
        );
        i = j;
        continue;
      }
    }

    textBuf.writeln(line);
    i++;
  }
  flushText();
  return segments;
}

/// The markdown setup of one render: theme, styles and the generator.
class _MdEnv {
  const _MdEnv({
    required this.theme,
    required this.config,
    required this.generator,
    required this.fallbackStyle,
    required this.accentColor,
    required this.proseFontFamily,
    required this.baseFontSize,
  });

  final ThemeData theme;
  final MarkdownConfig config;
  final MarkdownGenerator generator;
  final TextStyle fallbackStyle;
  final Color accentColor;
  final String? proseFontFamily;
  final double baseFontSize;
}

/// The state of the incremental render of a growing text (CHAT-228).
///
/// A streaming answer used to be parsed whole on every UI flush: O(n) per
/// flush, O(n^2) per answer. This keeps the text before [committedEnd] as
/// finished chunks with their widgets ([stable]) and reads each line once.
///
/// A chunk ends before a line L where every stage starts fresh, so
/// render(chunk) followed by render(rest) equals render(whole):
/// - L follows a blank line, is not indented and does not start with `<` or
///   `:` ([canStartChunk]). While L is still being typed, only a letter or
///   `#` start counts ([canStartChunkEarly]).
/// - [splitAnswerBlocks] is at its top level there ([AnswerSplitTracker]),
///   so its segments of the two parts are the segments of the whole; the
///   table split shares its fence rule, and a table ends at a blank line.
/// - The phone-link scan of the chunk's last markdown segment has no open
///   region (`phoneLinkScanIsSettled`), and the Markdown parser starts a new
///   block at L: the segment parsed with L appended gives the same nodes as
///   the two parsed apart (`_commitChunk`). A list item that would join the
///   list before, a line an open fence or HTML block would take, a quote
///   that would go on: all fail this check.
/// - Document-wide state: a link reference or footnote definition makes the
///   parse of every chunk depend on the others, so a text that may hold one
///   is rendered whole ([scanGlobals]). So is a text with `\r`, which the
///   splitters and the parser break lines on differently.
///
/// The tests in `test/widgets/markdown_incremental_render_test.dart` compare
/// the incremental render with a whole render at every step of many
/// streams.
class _MdIncremental {
  /// `text[0, committedEnd)` is cut into finished chunks.
  int committedEnd = 0;

  /// A line start where a cut before the line was typed to its end failed.
  int earlyFailedAt = -1;

  /// Whether the finished chunks hold an answer block (see
  /// [AnswerSplitTracker.sawBlock]).
  bool committedSawBlock = false;

  /// The widgets of the finished chunks, in order. The same objects on
  /// every update.
  final List<Widget> stable = <Widget>[];

  /// `text[0, scanPos)` is read line by line; [tracker] and [prevBlank]
  /// describe the state at [scanPos].
  int scanPos = 0;
  bool prevBlank = false;
  final AnswerSplitTracker tracker = AnswerSplitTracker();

  /// The text of the last update.
  String lastText = '';

  /// The open tail's items (key, widget) of the last update, offered to the
  /// next one through a [_ReusePool].
  List<(Object, Widget)> tailItems = const <(Object, Widget)>[];

  int _crFrom = 0;
  int _defFrom = 0;

  /// Whether this state goes on with [text]: only when [text] is the last
  /// text with more at its end. A cut may rest on the start of the line
  /// being typed, so any other change starts over.
  bool adopt(String text) =>
      identical(text, lastText) || text.startsWith(lastText);

  /// Checks the new part of [text] for what rules out cutting: a `\r`, or
  /// a `]:` that may end a link reference or footnote definition (a line
  /// starting with `[` before it in the same paragraph). False when found.
  bool scanGlobals(String text) {
    if (text.indexOf('\r', _crFrom) >= 0) return false;
    _crFrom = text.length;
    int i = _defFrom > 0 ? _defFrom - 1 : 0;
    while (true) {
      final int hit = text.indexOf(']:', i);
      if (hit < 0) break;
      if (_mayBeDefinition(text, hit)) return false;
      i = hit + 1;
    }
    _defFrom = text.length;
    return true;
  }

  static final RegExp _defStart = RegExp(r'^ {0,3}\[');

  static bool _mayBeDefinition(String text, int hit) {
    int lineEnd = hit;
    for (int n = 0; n < 50; n++) {
      final int lineStart = text.lastIndexOf('\n', lineEnd - 1) + 1;
      final String line = text.substring(
        lineStart,
        n == 0
            ? (text.indexOf('\n', hit) < 0
                  ? text.length
                  : text.indexOf('\n', hit))
            : lineEnd,
      );
      if (_defStart.hasMatch(line)) return true;
      if (n > 0 && isBlankLine(line)) return false;
      if (lineStart == 0) return false;
      lineEnd = lineStart - 1;
    }
    // A very long paragraph: assume the worst.
    return true;
  }

  /// Whether [line] may begin a chunk (see the class comment).
  static bool canStartChunk(String line) {
    if (line.isEmpty) return false;
    final int c = line.codeUnitAt(0);
    // Not indented (whether a list item or code goes on is up to the
    // indent), not HTML (the parser prefixes an HTML block that follows
    // another block, so a cut before one never checks out) and not an
    // answer-block marker (an unknown block is rewritten into the text
    // around it). Everything else is up to `_commitChunk`'s parser check:
    // a list item that would join the list before, a fence that would
    // close one, a quote that would go on, all fail it.
    if (c <= 0x20 || c == 0xA0 || c == 0x3000 || c == 0xFEFF) return false;
    if (c == 0x3C || c == 0x3A) return false; // < :
    return !(c >= 0x80 && line.trimLeft().length != line.length);
  }

  /// Whether a line still being typed that starts with [c] may begin a
  /// chunk: an ASCII letter or `#` (a heading or a paragraph whatever
  /// follows; never a list marker, fence, quote, table or answer block).
  static bool canStartChunkEarly(int c) =>
      (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x23;

  /// A blank line for every stage: only spaces and tabs.
  static bool isBlankLine(String line) {
    for (int i = 0; i < line.length; i++) {
      final int c = line.codeUnitAt(i);
      if (c != 0x20 && c != 0x09) return false;
    }
    return true;
  }
}

/// Whether two parses are the same tree.
bool _sameNodes(List<m.Node> a, List<m.Node> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (!_sameNode(a[i], b[i])) return false;
  }
  return true;
}

bool _sameNode(m.Node a, m.Node b) {
  if (a.runtimeType != b.runtimeType) return false;
  if (a is m.Text) return a.text == (b as m.Text).text;
  if (a is m.Element) {
    final m.Element e = b as m.Element;
    if (a.tag != e.tag ||
        a.generatedId != e.generatedId ||
        a.footnoteLabel != e.footnoteLabel ||
        !mapEquals(a.attributes, e.attributes)) {
      return false;
    }
    final List<m.Node>? ac = a.children;
    final List<m.Node>? ec = e.children;
    if (ac == null || ec == null) return ac == null && ec == null;
    return _sameNodes(ac, ec);
  }
  return a.textContent == b.textContent;
}

class MarkdownMessage extends StatefulWidget {
  const MarkdownMessage({
    super.key,
    required this.text,
    required this.textColor,
    required this.backgroundColor,
    this.wrapWithSelectionArea = true,
    this.allowWebPreviews = true,
    this.paragraphFontSize,
    this.paragraphHeight,
    this.paragraphFontWeight,
    this.fontFamily,
    this.onFollowUp,
    this.mentions = const <String>{},
  });

  /// Empties the shared parse and highlight caches. They hold one account's
  /// decrypted text, so sign-out drops them instead of leaving them in
  /// memory until the next user is noticed.
  static void clearCaches() {
    _MdParseCache.clear();
    _AsyncCodeBlockState.clearParsed();
    clearToolProtocolScanCache();
  }

  /// Turns the incremental render of a growing text off, so every update
  /// renders the whole text. For tests that compare the two.
  @visibleForTesting
  static bool debugDisableIncremental = false;

  /// How many updates were rendered incrementally and how many whole, for
  /// the benchmark.
  @visibleForTesting
  static int debugIncrementalUpdates = 0;
  @visibleForTesting
  static int debugFullRenders = 0;

  /// Time spent in incremental updates, in microseconds (debug builds).
  @visibleForTesting
  static int debugIncrementalMicros = 0;

  /// How many markdown parses are kept, for tests.
  @visibleForTesting
  static int get debugCachedParseCount =>
      _MdParseCache._segments.length + _MdParseCache._nodes.length;

  /// How many code highlights are kept, for tests.
  @visibleForTesting
  static int get debugCachedHighlightCount =>
      _AsyncCodeBlockState._parsedNodes.length;

  final String text;
  final Color textColor;
  final Color backgroundColor;
  final bool wrapWithSelectionArea;

  /// Off while a reply is streaming and in an artifact's own code tab.
  /// Enabling the switch never runs a script until the reader asks.
  final bool allowWebPreviews;
  final double? paragraphFontSize;
  final double? paragraphHeight;

  /// Weight of paragraph text. Answer blocks use it for step titles.
  final FontWeight? paragraphFontWeight;
  final String? fontFamily;

  /// Called with the label when the reader taps a follow-up chip of an
  /// `::: ask` block. The chat bubble passes its send-message callback here;
  /// `null` leaves the chips visible but inert (documents, agents).
  final ValueChanged<String>? onFollowUp;

  /// A group's handles, lower case (`mention_text.dart`): an `@handle` of
  /// one of them is marked in the text. Empty (every one-to-one chat): no
  /// mention syntax at all.
  final Set<String> mentions;

  @override
  State<MarkdownMessage> createState() => _MarkdownMessageState();
}

class _MarkdownMessageState extends State<MarkdownMessage> {
  List<Widget>? _cachedContent;
  Brightness? _lastBrightness;

  /// The markdown setup of the last render; reused while only the text
  /// grows.
  _MdEnv? _env;

  /// The incremental render of a growing text (CHAT-228), or null.
  _MdIncremental? _inc;

  /// The text holds something the incremental render cannot cut around (a
  /// link reference definition, a carriage return). Every update renders
  /// the whole text until the text is replaced.
  bool _incDisabled = false;

  /// Links, inline code chips and the answer blocks paint in the accent, so
  /// a new accent without a brightness change must rebuild too.
  Color? _lastAccent;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ThemeData theme = Theme.of(context);
    final Brightness currentBrightness = theme.brightness;
    if (_lastBrightness != currentBrightness ||
        _lastAccent != theme.colorScheme.primary) {
      _rebuildCache();
    }
  }

  @override
  void didUpdateWidget(covariant MarkdownMessage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text ||
        widget.allowWebPreviews != oldWidget.allowWebPreviews ||
        widget.textColor != oldWidget.textColor ||
        widget.backgroundColor != oldWidget.backgroundColor ||
        widget.paragraphFontSize != oldWidget.paragraphFontSize ||
        widget.paragraphHeight != oldWidget.paragraphHeight ||
        widget.paragraphFontWeight != oldWidget.paragraphFontWeight ||
        widget.fontFamily != oldWidget.fontFamily ||
        !setEquals(widget.mentions, oldWidget.mentions) ||
        // Only the null state matters (null keeps the follow-up chips
        // inert): comparing identity would rebuild every block on each
        // parent build for callers that pass a fresh closure.
        (widget.onFollowUp == null) != (oldWidget.onFollowUp == null)) {
      final bool onlyText =
          widget.allowWebPreviews == oldWidget.allowWebPreviews &&
          widget.textColor == oldWidget.textColor &&
          widget.backgroundColor == oldWidget.backgroundColor &&
          widget.paragraphFontSize == oldWidget.paragraphFontSize &&
          widget.paragraphHeight == oldWidget.paragraphHeight &&
          widget.paragraphFontWeight == oldWidget.paragraphFontWeight &&
          widget.fontFamily == oldWidget.fontFamily &&
          setEquals(widget.mentions, oldWidget.mentions) &&
          (widget.onFollowUp == null) == (oldWidget.onFollowUp == null);
      // A growing text is a stream in progress: only its new part is parsed.
      if (onlyText && _updateIncremental(oldWidget.text)) return;
      // A text that changes under a live bubble is a stream in progress: parse
      // it, but do not keep the partial in the shared parse cache.
      _rebuildCache(keepParse: widget.text == oldWidget.text);
    }
  }

  /// Renders a text that grew from [oldText] by parsing only what is new
  /// (CHAT-228). Returns false when the text did not grow or cannot be cut;
  /// the caller then renders the whole text.
  ///
  /// The text is cut into chunks at lines where every stage of the render
  /// starts fresh (see [_MdIncremental]). A finished chunk keeps its widgets,
  /// the same objects on every later update, so Flutter skips them; only the
  /// open tail after the last cut is parsed and built again. The widgets in
  /// order are the ones the whole text gives.
  bool _updateIncremental(String oldText) {
    if (MarkdownMessage.debugDisableIncremental) return false;
    if (widget.allowWebPreviews &&
        (isHtmlReply(widget.text) || isHtmlReply(oldText))) {
      return false;
    }
    final Stopwatch? clock = kDebugMode ? (Stopwatch()..start()) : null;
    try {
      return _updateIncrementalTimed(oldText);
    } finally {
      if (clock != null) {
        MarkdownMessage.debugIncrementalMicros += clock.elapsedMicroseconds;
      }
    }
  }

  bool _updateIncrementalTimed(String oldText) {
    final String text = widget.text;
    final _MdEnv? env = _env;
    if (env == null) return false;
    if (_incDisabled) {
      if (text.startsWith(oldText)) return false;
      _incDisabled = false;
    }
    _MdIncremental? inc = _inc;
    if (inc != null && !inc.adopt(text)) inc = null;
    if (inc == null) {
      if (!text.startsWith(oldText)) return false;
      inc = _MdIncremental();
    }
    if (!inc.scanGlobals(text)) {
      _incDisabled = true;
      return false;
    }
    // The tail of the last update starts at the old cut, so its widgets
    // line up with what is built now: first new chunks, then the new tail.
    final _ReusePool reuse = _ReusePool(inc.tailItems);
    while (true) {
      final int nl = text.indexOf('\n', inc.scanPos);
      if (nl < 0) break;
      final String line = text.substring(inc.scanPos, nl);
      if (inc.prevBlank &&
          inc.tracker.atTopLevel &&
          inc.scanPos > inc.committedEnd &&
          _MdIncremental.canStartChunk(line)) {
        _commitChunk(inc, env, text, inc.scanPos, nl + 1, reuse);
      }
      inc.tracker.addLine(line);
      inc.prevBlank = _MdIncremental.isBlankLine(line);
      inc.scanPos = nl + 1;
    }
    // The line being typed may start a chunk already: a paragraph is often
    // one long line, and waiting for its end kept the block before it in
    // the re-parsed tail. Its first character must rule out a fence, a
    // list marker and every other container (a letter or `#`); then the
    // parser check below decides from what is there, because a block that
    // would take this line in takes it whatever the rest of the line is.
    if (inc.prevBlank &&
        inc.tracker.atTopLevel &&
        inc.scanPos > inc.committedEnd &&
        inc.scanPos < text.length &&
        inc.scanPos != inc.earlyFailedAt &&
        _MdIncremental.canStartChunkEarly(text.codeUnitAt(inc.scanPos))) {
      if (!_commitChunk(inc, env, text, inc.scanPos, text.length, reuse)) {
        // Not again for this line; its end decides.
        inc.earlyFailedAt = inc.scanPos;
      }
    }
    inc.lastText = text;

    final int tailFrom = reuse.built.length;
    final List<Widget>? tail = _buildSegmentWidgets(
      env,
      _splitSegments(
        text.substring(inc.committedEnd),
        sawBlockBefore: inc.committedSawBlock,
      ),
      keepParse: false,
      strict: true,
      reuse: reuse,
    );
    if (tail == null) return false;
    inc.tailItems = reuse.built.sublist(tailFrom);
    final List<Widget> all = <Widget>[...inc.stable, ...tail];
    _cachedContent = all.isEmpty ? _emptyFallback(env) : all;
    _inc = inc;
    if (kDebugMode) MarkdownMessage.debugIncrementalUpdates++;
    return true;
  }

  /// Makes `text[committedEnd, start)` a finished chunk when the render of
  /// the text before [start] and of the text from [start] on together equal
  /// the render of the whole. Returns whether it did.
  ///
  /// [start] begins a line after a blank line, at the top level of the
  /// answer-block split; [lineEnd] is the end of that line (after its
  /// newline), or the end of the text while the line is being typed.
  ///
  /// Two checks remain: the phone-link scan of the chunk's last markdown
  /// segment must have no open region, and the Markdown parser must start a
  /// new block at [start]: parsing the segment with the first line appended
  /// gives the same nodes as parsing both apart. A line the parser would
  /// take into an open block (an unclosed fence, an HTML block) fails that.
  bool _commitChunk(
    _MdIncremental inc,
    _MdEnv env,
    String text,
    int start,
    int lineEnd,
    _ReusePool reuse,
  ) {
    final List<_MdSegment> segments = _splitSegments(
      text.substring(inc.committedEnd, start),
    );
    final _MdSegment? last = segments.isEmpty ? null : segments.last;
    final String lastText = last != null && last.block == null && !last.isTable
        ? last.text
        : '';
    if (!phoneLinkScanIsSettled(lastText)) return false;
    final String x = linkifyPhoneNumbers(lastText);
    final String y = linkifyPhoneNumbers(text.substring(start, lineEnd));
    final List<m.Node> nx = _parse(env, x);
    if (!_sameNodes(_parse(env, x + y), <m.Node>[...nx, ..._parse(env, y)])) {
      return false;
    }
    final (int, int) mark = reuse.mark();
    final List<Widget>? widgets = _buildSegmentWidgets(
      env,
      segments,
      keepParse: false,
      strict: true,
      nodes: <String, List<m.Node>>{x: nx},
      reuse: reuse,
    );
    if (widgets == null) {
      reuse.reset(mark);
      return false;
    }
    inc.stable.addAll(widgets);
    inc.committedEnd = start;
    // The tracker has read exactly the lines before [start].
    inc.committedSawBlock = inc.tracker.sawBlock;
    return true;
  }

  static List<m.Node> _parse(_MdEnv env, String data) =>
      _MdParseCache.nodesFor(data, keep: false, generator: env.generator);

  /// URL schemes the markdown renderer is allowed to open. Anything else
  /// (javascript:, file:, intent:, data:, etc.) is rejected regardless of
  /// whether the user taps "Open" on the confirmation dialog — AI-rendered
  /// markdown must not be able to launch arbitrary URI handlers.
  static const Set<String> _allowedLinkSchemes = {
    'http',
    'https',
    'mailto',
    'tel',
    'sms',
  };

  static final RegExp _kNonDigitsRe = RegExp(r'[^0-9]');

  Future<void> _onTapLink(String href) async {
    final Uri? parsed = Uri.tryParse(href);
    final String scheme = parsed?.scheme.toLowerCase() ?? '';

    // A `tel:` or `sms:` tap only hands the number to the dialer / messaging
    // app — it never places the call by itself, so a confirm dialog buys
    // nothing and costs a tap. The number still goes through the validator:
    // it must be a plain number, never a USSD/MMI string like `*#06#`.
    if (parsed != null && (scheme == 'tel' || scheme == 'sms')) {
      final String raw = Uri.decodeComponent(parsed.path);
      final String digits = raw.replaceAll(_kNonDigitsRe, '');
      if (InputValidator.safeTelUri(raw) != null &&
          digits.length >= 3 &&
          digits.length <= 15) {
        final String prefix = raw.trimLeft().startsWith('+') ? '+' : '';
        await launchUrl(
          Uri(scheme: scheme, path: '$prefix$digits'),
          mode: LaunchMode.externalApplication,
        );
        return;
      }
    }

    if (parsed == null ||
        !_allowedLinkSchemes.contains(parsed.scheme.toLowerCase())) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Link blocked'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'This link uses an unsupported URL scheme and was blocked '
                'for your safety:',
              ),
              const SizedBox(height: 12),
              // A long unbreakable URL scrolls instead of overflowing.
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SelectableText(href),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    final bool? shouldOpen = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Open Link'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Do you really want to leave the app and open:'),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(href),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Open'),
          ),
        ],
      ),
    );

    if (shouldOpen == true) {
      if (await canLaunchUrl(parsed)) {
        await launchUrl(parsed);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_cachedContent == null) {
      _rebuildCache();
    }

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: _cachedContent!,
    );

    if (!widget.wrapWithSelectionArea) {
      return body;
    }
    return SelectionArea(child: body);
  }

  /// Renders the whole text again (the path every settled message takes)
  /// and forgets the incremental state.
  void _rebuildCache({bool keepParse = true}) {
    if (kDebugMode) MarkdownMessage.debugFullRenders++;
    _inc = null;
    final _MdEnv env = _env = _makeEnv();
    _lastBrightness = env.theme.brightness;
    _lastAccent = env.theme.colorScheme.primary;
    if (widget.allowWebPreviews && isHtmlReply(widget.text)) {
      // Hand over the exact source. Synthetic fences would break on a
      // closing fence in a script, and phone linkification can change JS.
      final code = env.config.pre.builder;
      if (code != null) {
        _cachedContent = <Widget>[code(widget.text, 'html')];
        return;
      }
    }
    final List<Widget> builtWidgets =
        _buildSegmentWidgets(
          env,
          _MdParseCache.segmentsFor(widget.text, keep: keepParse),
          keepParse: keepParse,
        ) ??
        const <Widget>[];
    _cachedContent = builtWidgets.isEmpty ? _emptyFallback(env) : builtWidgets;
  }

  /// The markdown setup for the current theme and widget: styles, the
  /// generator and its syntaxes.
  _MdEnv _makeEnv() {
    final ThemeData theme = Theme.of(context);
    final Color codeBackground = _codeBackground();
    final Map<String, TextStyle> syntaxTheme = _getSyntaxTheme(
      theme.brightness,
    );
    // Use light blue as default for unrecognized tokens (like VS Code)
    // This ensures ALL code elements have some color
    final Color defaultCodeColor = theme.brightness == Brightness.dark
        ? const Color(0xFF9CDCFE) // Light blue - same as variables in VS Code
        : const Color(0xFF2E3440); // Dark for light mode
    final TextStyle codeTextStyle = TextStyle(
      fontFamily: 'monospace',
      fontSize: 13,
      height: 1.4,
      color: defaultCodeColor,
    );
    final Color codeBorderColor = widget.textColor.withValues(alpha: 0.2);
    final Color accentColor = theme.colorScheme.primary;
    final String? proseFontFamily = widget.fontFamily;
    final double baseFontSize = widget.paragraphFontSize ?? 14;

    // Inline code keeps its own font and colour; the size is decided per
    // context by [InlineCodeNode].
    final TextStyle inlineCodeStyle = codeTextStyle.copyWith(
      backgroundColor: codeBackground,
    );

    // Heading sizes are derived from the reading size instead of taken from
    // the text theme. The theme sizes are not monotonic — `titleSmall` (h4) is
    // smaller than `bodyLarge` (h5), and `titleMedium` (h3) is no bigger than
    // h5 — so `#### x` used to render smaller than `##### x`. Deriving them
    // also lets the headings follow the chat font size the user picked. Both
    // builds use it: the inverted hierarchy was a bug, not an upstream look.
    double headingSize(double factor) => baseFontSize * factor;

    final MarkdownConfig config = MarkdownConfig(
      configs: [
        PConfig(
          textStyle:
              (theme.textTheme.bodyMedium?.copyWith(
                color: widget.textColor,
                height: widget.paragraphHeight ?? 1.45,
                fontSize: widget.paragraphFontSize ?? 14,
                fontWeight: widget.paragraphFontWeight,
                fontFamily: proseFontFamily,
              )) ??
              TextStyle(
                color: widget.textColor,
                height: widget.paragraphHeight ?? 1.45,
                fontSize: widget.paragraphFontSize ?? 14,
                fontWeight: widget.paragraphFontWeight,
                fontFamily: proseFontFamily,
              ),
        ),
        H1Config(
          style:
              (theme.textTheme.headlineSmall?.copyWith(
                color: widget.textColor,
                height: 1.3,
                fontSize: headingSize(1.72),
                fontWeight: FontWeight.w700,
                fontFamily: proseFontFamily,
              )) ??
              TextStyle(
                color: widget.textColor,
                height: 1.3,
                fontSize: headingSize(1.72),
                fontWeight: FontWeight.w700,
                fontFamily: proseFontFamily,
              ),
        ),
        H2Config(
          style:
              (theme.textTheme.titleLarge?.copyWith(
                color: widget.textColor,
                height: 1.3,
                fontSize: headingSize(1.46),
                fontWeight: FontWeight.w700,
                fontFamily: proseFontFamily,
              )) ??
              TextStyle(
                color: widget.textColor,
                height: 1.3,
                fontSize: headingSize(1.46),
                fontWeight: FontWeight.w700,
                fontFamily: proseFontFamily,
              ),
        ),
        H3Config(
          style:
              (theme.textTheme.titleMedium?.copyWith(
                color: widget.textColor,
                height: 1.3,
                fontSize: headingSize(1.26),
                fontWeight: FontWeight.w700,
                fontFamily: proseFontFamily,
              )) ??
              TextStyle(
                color: widget.textColor,
                height: 1.3,
                fontSize: headingSize(1.26),
                fontWeight: FontWeight.w700,
                fontFamily: proseFontFamily,
              ),
        ),
        H4Config(
          style:
              (theme.textTheme.titleSmall?.copyWith(
                color: widget.textColor,
                height: 1.35,
                fontSize: headingSize(1.12),
                fontWeight: FontWeight.w600,
                fontFamily: proseFontFamily,
              )) ??
              TextStyle(
                color: widget.textColor,
                height: 1.35,
                fontSize: headingSize(1.12),
                fontWeight: FontWeight.w600,
                fontFamily: proseFontFamily,
              ),
        ),
        H5Config(
          style:
              (theme.textTheme.bodyLarge?.copyWith(
                color: widget.textColor,
                height: 1.35,
                fontSize: headingSize(1.0),
                fontWeight: FontWeight.w600,
                fontFamily: proseFontFamily,
              )) ??
              TextStyle(
                color: widget.textColor,
                height: 1.35,
                fontSize: headingSize(1.0),
                fontWeight: FontWeight.w600,
                fontFamily: proseFontFamily,
              ),
        ),
        H6Config(
          style:
              (theme.textTheme.bodyMedium?.copyWith(
                color: widget.textColor,
                height: 1.35,
                fontSize: headingSize(0.92),
                fontWeight: FontWeight.w600,
                fontFamily: proseFontFamily,
              )) ??
              TextStyle(
                color: widget.textColor,
                height: 1.35,
                fontSize: headingSize(0.92),
                fontWeight: FontWeight.w600,
                fontFamily: proseFontFamily,
              ),
        ),
        CodeConfig(style: inlineCodeStyle),
        PreConfig(
          padding: EdgeInsets.zero,
          margin: EdgeInsets.zero,
          textStyle: codeTextStyle,
          styleNotMatched: codeTextStyle,
          theme: syntaxTheme,
          builder: (code, language) => _AsyncCodeBlock(
            code: code,
            language: language,
            previewLanguage: widget.allowWebPreviews
                ? webPreviewLanguage(language, code)
                : null,
            textStyle: codeTextStyle,
            backgroundColor: codeBackground,
            borderColor: codeBorderColor,
            theme: syntaxTheme,
            textColor: widget.textColor,
          ),
        ),
        // The style here is only the fallback for a link with no surrounding
        // style; [AccentLinkNode] is what actually paints a link, so that the
        // underline and the accent colour survive inside a heading or bold
        // text instead of resetting the text to body size.
        LinkConfig(
          style:
              (theme.textTheme.bodyMedium?.copyWith(
                color: accentColor,
                decoration: TextDecoration.underline,
                fontFamily: proseFontFamily,
              )) ??
              TextStyle(
                color: accentColor,
                decoration: TextDecoration.underline,
                fontFamily: proseFontFamily,
              ),
          onTap: (url) {
            _onTapLink(url);
          },
        ),
        BlockquoteConfig(
          textColor: widget.textColor,
          sideColor: widget.textColor.withValues(alpha: 0.35),
          sideWith: 3.0,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        ),
        TableConfig(
          columnWidths: const <int, TableColumnWidth>{0: FlexColumnWidth()},
          border: TableBorder.all(
            color: widget.textColor.withValues(alpha: 0.2),
            width: 1,
          ),
          defaultColumnWidth: const FlexColumnWidth(),
          headerStyle:
              (theme.textTheme.bodyMedium?.copyWith(
                color: widget.textColor,
                fontWeight: FontWeight.w600,
                fontFamily: proseFontFamily,
              )) ??
              TextStyle(
                color: widget.textColor,
                fontWeight: FontWeight.w600,
                fontFamily: proseFontFamily,
              ),
          bodyStyle:
              (theme.textTheme.bodyMedium?.copyWith(
                color: widget.textColor,
                fontFamily: proseFontFamily,
              )) ??
              TextStyle(color: widget.textColor, fontFamily: proseFontFamily),
        ),
        ListConfig(),
        HrConfig(color: widget.textColor.withValues(alpha: 0.2), height: 1),
        CheckBoxConfig(
          builder: (checked) => AppIcon(
            checked ? Icons.check_box : Icons.check_box_outline_blank,
            size: 16,
            color: widget.textColor.withValues(alpha: 0.85),
          ),
        ),
        ImgConfig(
          builder: (url, attributes) =>
              _MarkdownImage(url: url, alt: attributes['alt'] ?? ''),
        ),
      ],
    );

    final MarkdownGenerator generator = MarkdownGenerator(
      linesMargin: const EdgeInsets.symmetric(vertical: 4),
      inlineSyntaxList: [
        LatexSyntax(),
        if (widget.mentions.isNotEmpty) MentionSyntax(widget.mentions),
      ],
      generators: [
        SpanNodeGeneratorWithTag(
          tag: MarkdownTag.pre.name,
          generator: (e, config, visitor) =>
              _SafeCodeBlockNode(e, config.pre, visitor),
        ),
        // Both builds: without these nodes a themed paragraph style swallows
        // the inline style, so `code` lost its monospace font and chip and a
        // link in a heading dropped to body size (see [_overlayStyle]).
        SpanNodeGeneratorWithTag(
          tag: MarkdownTag.a.name,
          generator: (e, config, visitor) => AccentLinkNode(
            e.attributes,
            config.a,
            accentColor,
            hoverContext: context,
          ),
        ),
        SpanNodeGeneratorWithTag(
          tag: MarkdownTag.code.name,
          generator: (e, config, visitor) =>
              InlineCodeNode(e.textContent, inlineCodeStyle),
        ),
        SpanNodeGeneratorWithTag(
          tag: _mentionTag,
          generator: (e, config, visitor) => MentionNode(e.textContent),
        ),
        SpanNodeGeneratorWithTag(
          tag: _latexTag,
          generator: (e, config, visitor) =>
              LatexNode(e.attributes, textColor: widget.textColor),
        ),
      ],
      richTextBuilder: (span) {
        final TextSpan textSpan = span is TextSpan
            ? span
            : TextSpan(children: <InlineSpan>[span]);
        return Text.rich(textSpan, textAlign: TextAlign.left);
      },
    );

    final TextStyle fallbackStyle =
        (theme.textTheme.bodyMedium?.copyWith(
          color: widget.textColor,
          height: 1.45,
          fontSize: 14,
        )) ??
        TextStyle(color: widget.textColor, height: 1.45, fontSize: 14);

    return _MdEnv(
      theme: theme,
      config: config,
      generator: generator,
      fallbackStyle: fallbackStyle,
      accentColor: accentColor,
      proseFontFamily: proseFontFamily,
      baseFontSize: baseFontSize,
    );
  }

  /// The widgets of [segments], in order.
  ///
  /// A segment whose markdown fails to parse shows its plain text. With
  /// [strict] the method returns null instead: the incremental render then
  /// falls back to the whole text, whose segment texts the fallback must use.
  /// [nodes] hands in a parse that is already there (by segment text after
  /// the phone links).
  List<Widget>? _buildSegmentWidgets(
    _MdEnv env,
    List<_MdSegment> segments, {
    required bool keepParse,
    bool strict = false,
    Map<String, List<m.Node>>? nodes,
    _ReusePool? reuse,
  }) {
    final ThemeData theme = env.theme;
    final Color accentColor = env.accentColor;
    final String? proseFontFamily = env.proseFontFamily;
    final TextStyle fallbackStyle = env.fallbackStyle;
    final List<Widget> builtWidgets = <Widget>[];
    for (final _MdSegment segment in segments) {
      final AnswerBlockSegment? block = segment.block;
      if (block != null) {
        try {
          Widget build() => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: _buildAnswerBlock(
              block,
              _AnswerBlockStyle(
                textColor: widget.textColor,
                backgroundColor: widget.backgroundColor,
                accent: accentColor,
                onAccent: theme.colorScheme.onPrimary,
                fontFamily: proseFontFamily,
                baseFontSize: env.baseFontSize,
              ),
              onFollowUp: _followUpForwarder,
            ),
          );
          builtWidgets.add(reuse == null ? build() : reuse.take(block, build));
        } catch (error) {
          if (kDebugMode) {
            debugPrint('Answer block error: ${error.runtimeType}');
          }
          builtWidgets.add(Text(block.lines.join('\n'), style: fallbackStyle));
        }
        continue;
      }
      if (segment.isTable && segment.table != null) {
        Widget build() => ChukTableClassic(
          table: segment.table!,
          textColor: widget.textColor,
          accentColor: accentColor,
          fontFamily: proseFontFamily,
          onTapLink: _onTapLink,
        );
        builtWidgets.add(
          reuse == null
              ? build()
              : reuse.take(_TableKey(segment.tableSource), build),
        );
        continue;
      }
      if (segment.text.trim().isEmpty) continue;
      try {
        final String data = linkifyPhoneNumbers(segment.text);
        builtWidgets.addAll(
          _buildMarkdownWidgets(
            env.generator,
            data,
            env.config,
            keepParse: keepParse,
            nodes: nodes?[data],
            reuse: reuse,
          ),
        );
      } catch (error, stackTrace) {
        if (kDebugMode) {
          debugPrint('Markdown parsing error: $error');
          debugPrint('Stack trace: $stackTrace');
        }
        if (strict) return null;
        builtWidgets.add(Text(segment.text, style: fallbackStyle));
      }
    }
    return builtWidgets;
  }

  /// What a text with no widget at all shows: the raw text.
  List<Widget> _emptyFallback(_MdEnv env) => <Widget>[
    Text(
      widget.text,
      style:
          (env.theme.textTheme.bodyMedium?.copyWith(
            color: widget.textColor,
            height: 1.45,
            fontSize: 14,
          )) ??
          TextStyle(color: widget.textColor, height: 1.45, fontSize: 14),
    ),
  ];

  /// The follow-up callback as the cached blocks hold it: a forwarder that
  /// reads the CURRENT widget at tap time, so a rebuilt parent's new callback
  /// is used without rebuilding every block (only null vs non-null rebuilds).
  ValueChanged<String>? get _followUpForwarder => widget.onFollowUp == null
      ? null
      : (String label) => widget.onFollowUp?.call(label);

  Color _codeBackground() {
    final HSLColor hsl = HSLColor.fromColor(widget.backgroundColor);
    final double luminance = widget.backgroundColor.computeLuminance();
    if (luminance > 0.6) {
      return hsl
          .withLightness((hsl.lightness - 0.1).clamp(0.0, 1.0))
          .toColor()
          .withValues(alpha: 0.6);
    }
    return hsl
        .withLightness((hsl.lightness + 0.2).clamp(0.0, 1.0))
        .toColor()
        .withValues(alpha: 0.6);
  }

  Map<String, TextStyle> _getSyntaxTheme(Brightness brightness) =>
      brightness == Brightness.dark ? _darkSyntaxTheme : _lightSyntaxTheme;

  // VS Code Dark+ Theme
  static const Map<String, TextStyle> _darkSyntaxTheme = <String, TextStyle>{
    // Keywords: if, for, return, while, let, const, var, etc. - PURPLE/MAGENTA
    'keyword': TextStyle(color: Color(0xFFC586C0)),
    'control': TextStyle(color: Color(0xFFC586C0)),
    'repeat': TextStyle(color: Color(0xFFC586C0)),
    'conditional': TextStyle(color: Color(0xFFC586C0)),
    'exception': TextStyle(color: Color(0xFFC586C0)),

    // Function keyword: function, def - BLUE
    'keyword.function': TextStyle(color: Color(0xFF569CD6)),
    'keyword.return': TextStyle(color: Color(0xFFC586C0)),

    // Built-in types: String, Number, Boolean, etc. - YELLOW
    'built_in': TextStyle(color: Color(0xFFDCDCAA)),
    'type.builtin': TextStyle(color: Color(0xFFDCDCAA)),

    // Function names - YELLOW
    'function': TextStyle(color: Color(0xFFDCDCAA)),
    'title': TextStyle(color: Color(0xFFDCDCAA)),
    'title.function': TextStyle(color: Color(0xFFDCDCAA)),
    'def': TextStyle(color: Color(0xFFDCDCAA)),

    // Class names - TEAL/CYAN
    'type': TextStyle(color: Color(0xFF4EC9B0)),
    'class': TextStyle(color: Color(0xFF4EC9B0)),
    'title.class': TextStyle(color: Color(0xFF4EC9B0)),
    'constructor': TextStyle(color: Color(0xFF4EC9B0)),

    // Strings - ORANGE/CORAL
    'string': TextStyle(color: Color(0xFFCE9178)),
    'char': TextStyle(color: Color(0xFFCE9178)),
    'quote': TextStyle(color: Color(0xFFCE9178)),

    // Numbers - LIGHT GREEN
    'number': TextStyle(color: Color(0xFFB5CEA8)),
    'literal': TextStyle(color: Color(0xFFB5CEA8)),

    // Booleans and constants: true, false, null, None, NaN - BLUE
    'boolean': TextStyle(color: Color(0xFF569CD6)),
    'constant': TextStyle(color: Color(0xFF569CD6)),
    'literal.boolean': TextStyle(color: Color(0xFF569CD6)),

    // Variables and identifiers - LIGHT BLUE
    'variable': TextStyle(color: Color(0xFF9CDCFE)),
    'identifier': TextStyle(color: Color(0xFF9CDCFE)),
    'variable.language': TextStyle(color: Color(0xFF9CDCFE)),

    // Parameters - LIGHT BLUE
    'params': TextStyle(color: Color(0xFF9CDCFE)),
    'param': TextStyle(color: Color(0xFF9CDCFE)),
    'argument': TextStyle(color: Color(0xFF9CDCFE)),
    'variable.parameter': TextStyle(color: Color(0xFF9CDCFE)),

    // Properties and attributes - LIGHT BLUE
    'property': TextStyle(color: Color(0xFF9CDCFE)),
    'attr': TextStyle(color: Color(0xFF9CDCFE)),
    'attribute': TextStyle(color: Color(0xFF9CDCFE)),
    'field': TextStyle(color: Color(0xFF9CDCFE)),

    // Operators: =, +, -, *, ==, etc. - WHITE
    'operator': TextStyle(color: Color(0xFFD4D4D4)),
    'assignment': TextStyle(color: Color(0xFFD4D4D4)),
    'keyword.operator': TextStyle(color: Color(0xFFD4D4D4)),

    // Punctuation: (), {}, [], :, ,, ; - WHITE
    'punctuation': TextStyle(color: Color(0xFFD4D4D4)),
    'bracket': TextStyle(color: Color(0xFFD4D4D4)),
    'delimiter': TextStyle(color: Color(0xFFD4D4D4)),

    // Symbols - WHITE
    'symbol': TextStyle(color: Color(0xFFD4D4D4)),

    // Function/method calls - YELLOW
    'call': TextStyle(color: Color(0xFFDCDCAA)),
    'title.function.call': TextStyle(color: Color(0xFFDCDCAA)),
    'builtin.function': TextStyle(color: Color(0xFFDCDCAA)),
    'function.builtin': TextStyle(color: Color(0xFFDCDCAA)),

    // Special values - LIGHT BLUE
    'subst': TextStyle(color: Color(0xFF9CDCFE)),
    'name': TextStyle(color: Color(0xFF9CDCFE)),

    // Comments - GREEN
    'comment': TextStyle(color: Color(0xFF6A9955), fontStyle: FontStyle.italic),
    'doctag': TextStyle(color: Color(0xFF6A9955), fontStyle: FontStyle.italic),
    'doc': TextStyle(color: Color(0xFF6A9955), fontStyle: FontStyle.italic),

    // Meta and preprocessing - PURPLE
    'meta': TextStyle(color: Color(0xFFC586C0)),
    'meta-keyword': TextStyle(color: Color(0xFFC586C0)),
    'meta-string': TextStyle(color: Color(0xFFCE9178)),

    // Decorators and annotations - YELLOW
    'decorator': TextStyle(color: Color(0xFFDCDCAA)),
    'annotation': TextStyle(color: Color(0xFFDCDCAA)),

    // HTML/XML Tags - TEAL
    'tag': TextStyle(color: Color(0xFF4EC9B0)),
    'tag-name': TextStyle(color: Color(0xFF4EC9B0)),

    // Regex - ORANGE
    'regexp': TextStyle(color: Color(0xFFCE9178)),
    'escape': TextStyle(color: Color(0xFFD7BA7D)),

    // CSS Selectors
    'selector-tag': TextStyle(color: Color(0xFF4EC9B0)),
    'selector-id': TextStyle(color: Color(0xFFDCDCAA)),
    'selector-class': TextStyle(color: Color(0xFFD7BA7D)),
    'selector-attr': TextStyle(color: Color(0xFF9CDCFE)),
    'selector-pseudo': TextStyle(color: Color(0xFF4EC9B0)),

    // Additional
    'template-tag': TextStyle(color: Color(0xFFC586C0)),
    'template-variable': TextStyle(color: Color(0xFF9CDCFE)),
    'addition': TextStyle(color: Color(0xFF6A9955)),
    'deletion': TextStyle(color: Color(0xFFF48771)),
    'link': TextStyle(color: Color(0xFF569CD6)),
    'section': TextStyle(color: Color(0xFFDCDCAA)),
    'emphasis': TextStyle(fontStyle: FontStyle.italic),
    'strong': TextStyle(fontWeight: FontWeight.bold),

    // Module and namespace
    'module': TextStyle(color: Color(0xFF4EC9B0)),
    'namespace': TextStyle(color: Color(0xFF4EC9B0)),

    // Keys - LIGHT BLUE
    'key': TextStyle(color: Color(0xFF9CDCFE)),
    'literal.string.key': TextStyle(color: Color(0xFF9CDCFE)),

    // Labels - LIGHT BLUE
    'label': TextStyle(color: Color(0xFF9CDCFE)),
  };

  // Solarized Light inspired - RICH colors with STRONG contrast
  static const Map<String, TextStyle> _lightSyntaxTheme = <String, TextStyle>{
    // Keywords: if, for, return, class, def, while, import, from, etc.
    'keyword': TextStyle(color: Color(0xFF859900), fontWeight: FontWeight.w600),
    'control': TextStyle(color: Color(0xFF859900), fontWeight: FontWeight.w600),
    'repeat': TextStyle(color: Color(0xFF859900), fontWeight: FontWeight.w600),
    'conditional': TextStyle(
      color: Color(0xFF859900),
      fontWeight: FontWeight.w600,
    ),

    // Built-in functions: print, len, range, input, etc.
    'built_in': TextStyle(
      color: Color(0xFFCB4B16),
      fontWeight: FontWeight.w500,
    ),

    // Function definitions and calls - BLUE
    'function': TextStyle(color: Color(0xFF268BD2)),
    'title': TextStyle(color: Color(0xFF268BD2)),
    'def': TextStyle(color: Color(0xFF268BD2)),

    // Types, classes, and constructors - YELLOW
    'type': TextStyle(color: Color(0xFFB58900)),
    'class': TextStyle(color: Color(0xFFB58900), fontWeight: FontWeight.w600),
    'constructor': TextStyle(color: Color(0xFFB58900)),

    // Strings - CYAN/TEAL
    'string': TextStyle(color: Color(0xFF2AA198)),
    'char': TextStyle(color: Color(0xFF2AA198)),
    'quote': TextStyle(color: Color(0xFF2AA198)),

    // Numbers - MAGENTA
    'number': TextStyle(color: Color(0xFFD33682)),
    'literal': TextStyle(color: Color(0xFFD33682)),
    'boolean': TextStyle(color: Color(0xFFD33682)),

    // Parameters and function arguments - GRAY
    'params': TextStyle(color: Color(0xFF657B83)),
    'param': TextStyle(color: Color(0xFF657B83)),
    'argument': TextStyle(color: Color(0xFF657B83)),

    // Variables and identifiers - BLUE
    'variable': TextStyle(color: Color(0xFF268BD2)),
    'identifier': TextStyle(color: Color(0xFF268BD2)),

    // Properties and attributes - BLUE
    'property': TextStyle(color: Color(0xFF268BD2)),
    'attr': TextStyle(color: Color(0xFF268BD2)),
    'attribute': TextStyle(color: Color(0xFF268BD2)),
    'field': TextStyle(color: Color(0xFF268BD2)),

    // Operators: =, +, -, *, /, ==, !=, etc. - GREEN
    'operator': TextStyle(color: Color(0xFF859900)),
    'assignment': TextStyle(color: Color(0xFF859900)),

    // Punctuation: (), {}, [], :, ,, . - DARK GRAY
    'punctuation': TextStyle(color: Color(0xFF586E75)),
    'bracket': TextStyle(color: Color(0xFF586E75)),
    'delimiter': TextStyle(color: Color(0xFF586E75)),

    // Symbols - GREEN
    'symbol': TextStyle(color: Color(0xFF859900)),

    // Special values and constants - MAGENTA
    'subst': TextStyle(color: Color(0xFF586E75)),
    'constant': TextStyle(color: Color(0xFFD33682)),
    'name': TextStyle(color: Color(0xFF268BD2)),

    // Meta and preprocessing - ORANGE
    'meta': TextStyle(color: Color(0xFFCB4B16)),
    'meta-keyword': TextStyle(color: Color(0xFF859900)),
    'meta-string': TextStyle(color: Color(0xFF2AA198)),

    // Tags (HTML, XML) - GREEN
    'tag': TextStyle(color: Color(0xFF859900)),
    'tag-name': TextStyle(color: Color(0xFF859900)),

    // Decorators and annotations - BLUE
    'decorator': TextStyle(color: Color(0xFF268BD2)),
    'annotation': TextStyle(color: Color(0xFF268BD2)),

    // Comments - LIGHT GRAY
    'comment': TextStyle(color: Color(0xFF93A1A1), fontStyle: FontStyle.italic),
    'doctag': TextStyle(color: Color(0xFF93A1A1), fontStyle: FontStyle.italic),
    'doc': TextStyle(color: Color(0xFF93A1A1), fontStyle: FontStyle.italic),

    // Regex and special strings - CYAN
    'regexp': TextStyle(color: Color(0xFF2AA198)),
    'escape': TextStyle(color: Color(0xFFD33682)),

    // CSS/HTML Selectors
    'selector-tag': TextStyle(color: Color(0xFF859900)),
    'selector-id': TextStyle(color: Color(0xFF268BD2)),
    'selector-class': TextStyle(color: Color(0xFF268BD2)),
    'selector-attr': TextStyle(color: Color(0xFF268BD2)),
    'selector-pseudo': TextStyle(color: Color(0xFFCB4B16)),

    // Additional language-specific
    'template-tag': TextStyle(color: Color(0xFF859900)),
    'template-variable': TextStyle(color: Color(0xFF268BD2)),
    'addition': TextStyle(color: Color(0xFF859900)),
    'deletion': TextStyle(color: Color(0xFFDC322F)),
    'link': TextStyle(color: Color(0xFF268BD2)),
    'section': TextStyle(color: Color(0xFFB58900)),
    'emphasis': TextStyle(fontStyle: FontStyle.italic),
    'strong': TextStyle(fontWeight: FontWeight.bold),
  };
}

/// Widget that handles async code highlighting to prevent UI jank
class _AsyncCodeBlock extends StatefulWidget {
  final String code;
  final String? language;
  final String? previewLanguage;
  final TextStyle textStyle;
  final Color backgroundColor;
  final Color borderColor;
  final Map<String, TextStyle> theme;
  final Color textColor;

  const _AsyncCodeBlock({
    required this.code,
    this.language,
    required this.previewLanguage,
    required this.textStyle,
    required this.backgroundColor,
    required this.borderColor,
    required this.theme,
    required this.textColor,
  });

  @override
  State<_AsyncCodeBlock> createState() => _AsyncCodeBlockState();
}

class _AsyncCodeBlockState extends State<_AsyncCodeBlock> {
  List<InlineSpan>? _highlightedSpans;
  Timer? _debounceTimer;
  String? _displayedCode;

  /// Highlight results by language and code, shared by every code block.
  ///
  /// A long block is highlighted in a fresh isolate, a short one on the spot
  /// ([_kInlineHighlightMaxChars]). A code block that is built again
  /// (the chat screen mounts again on every agent switch in the Agents build,
  /// and a scrolled-away bubble is rebuilt when it comes back) used to spawn
  /// that isolate again for the same code. The result depends only on the
  /// code and the language, so it is kept; the spans are still made from it
  /// with the current theme. Insertion order makes the eviction oldest-first.
  ///
  /// As with [_MdParseCache], only a block that is not changing under a
  /// stream is stored ([_keepHighlight]), and the cache empties when the
  /// signed-in user changes.
  static final Map<String, List<hi.Node>> _parsedNodes =
      <String, List<hi.Node>>{};
  static const int _parsedNodesMax = 300;
  static String? _parsedNodesOwner;

  /// Bumped whenever [_parsedNodes] is emptied. A highlight that started
  /// before the bump belongs to the text of the user who left, so it must
  /// not be kept (see [_highlightCode]).
  static int _parsedGeneration = 0;

  static void _syncParsedOwner() {
    final String? user = CurrentUser.id;
    if (user == _parsedNodesOwner) return;
    _parsedNodesOwner = user;
    _parsedNodes.clear();
    _parsedGeneration++;
  }

  /// Drops every kept highlight. See [MarkdownMessage.clearCaches].
  static void clearParsed() {
    _parsedNodes.clear();
    _parsedNodesOwner = null;
    _parsedGeneration++;
  }

  /// False once the code changed under this block (a stream in progress).
  bool _keepHighlight = true;

  static String _parsedKey(String code, String? language) =>
      '${(language ?? '').trim().toLowerCase()}\u0000$code';

  /// Applies a kept result for the current code, if there is one. Returns
  /// whether it did.
  bool _applyParsedFromCache({required bool rebuild}) {
    _syncParsedOwner();
    final String code = _codeForDisplay();
    final List<hi.Node>? nodes =
        _parsedNodes[_parsedKey(code, widget.language)];
    if (nodes == null) return false;
    final List<InlineSpan> spans = _convertNodesSafely(
      nodes,
      widget.theme,
      widget.textStyle,
    );
    if (spans.isEmpty) return false;
    if (rebuild) {
      setState(() => _highlightedSpans = spans);
    } else {
      _highlightedSpans = spans;
    }
    return true;
  }

  static void _keepParsed(
    String code,
    String? language,
    List<hi.Node> nodes, {
    required int generation,
  }) {
    if (nodes.isEmpty) return;
    _syncParsedOwner();
    if (generation != _parsedGeneration) return;
    if (_parsedNodes.length >= _parsedNodesMax) {
      _parsedNodes.remove(_parsedNodes.keys.first);
    }
    _parsedNodes[_parsedKey(code, language)] = nodes;
  }

  /// Returns a pretty-printed version of [code] if the language is `json`
  /// (or auto-detected as JSON from the content) and the current
  /// formatting is a single long line. Otherwise returns [code] verbatim.
  String _prettifyIfJson(String code, String? language) {
    final normalized = (language ?? '').trim().toLowerCase();
    final looksLikeJson =
        normalized == 'json' || normalized == 'jsonc' || _autoDetectJson(code);
    if (!looksLikeJson) return code;
    // Already has meaningful newlines — leave it alone.
    final newlineCount = '\n'.allMatches(code).length;
    if (newlineCount > 3 && code.length / (newlineCount + 1) < 200) {
      return code;
    }
    try {
      final decoded = jsonDecode(code);
      const encoder = JsonEncoder.withIndent('  ');
      return encoder.convert(decoded);
    } catch (_) {
      return code;
    }
  }

  bool _autoDetectJson(String code) {
    final trimmed = code.trim();
    if (trimmed.length < 8) return false;
    final head = trimmed.codeUnitAt(0);
    final tail = trimmed.codeUnitAt(trimmed.length - 1);
    // Must start with { or [ and end with } or ]
    if (!((head == 0x7B && tail == 0x7D) || (head == 0x5B && tail == 0x5D))) {
      return false;
    }
    return true;
  }

  String _codeForDisplay() =>
      _displayedCode ??= _prettifyIfJson(widget.code, widget.language);

  @override
  void initState() {
    super.initState();
    if (_applyParsedFromCache(rebuild: false)) return;
    // A short block is highlighted right here, so its first frame is already
    // coloured and it is laid out once. Spawning an isolate for it cost more
    // on the UI thread than the parse itself: one spawn per code block that
    // scrolled into view, a 15-30 ms frame each in the scroll-up benchmark.
    final List<InlineSpan>? spans = _highlightInline();
    if (spans != null) {
      _highlightedSpans = spans;
      return;
    }
    _scheduleHighlight();
  }

  /// The arguments [_parseCode] takes for the current code, or null when the
  /// block is shown as plain text without a parse.
  Map<String, dynamic>? _parseArgs(String code) {
    if (code.trim().isEmpty || _isMostlyNonAscii(code)) return null;
    final String language = (widget.language ?? '').trim().toLowerCase();
    // XML is the registry's HTML grammar, including nested CSS and JS.
    final String normalizedLanguage = language == 'html' || language == 'htm'
        ? 'xml'
        : language;
    // Only a language from our registry is highlighted; anything else would
    // fall back to the highlight package's auto-detection and its
    // "get language error" spam.
    final bool isKnownLanguage =
        normalizedLanguage.isNotEmpty &&
        highlight_registry.isKnownLanguage(normalizedLanguage);
    return <String, dynamic>{
      'code': code,
      'language': isKnownLanguage ? normalizedLanguage : null,
      'skipHighlighting': !isKnownLanguage && normalizedLanguage.isEmpty,
    };
  }

  /// Highlights a short block on the spot and keeps the result like the
  /// deferred path does; a block with nothing to highlight gets its plain
  /// text, as the deferred path gives it. Null when the block is too long for
  /// that (it goes to an isolate).
  ///
  /// Only called from [initState]: a block that grows under a stream is
  /// kept here at most once, with its first chunk, and every later chunk goes
  /// through [didUpdateWidget], which stops keeping it.
  List<InlineSpan>? _highlightInline() {
    final String code = _codeForDisplay();
    if (code.length > _kInlineHighlightMaxChars) return null;
    final Map<String, dynamic>? args = _parseArgs(code);
    final List<hi.Node> nodes = args == null
        ? const <hi.Node>[]
        : _parseCode(args);
    _keepParsed(code, widget.language, nodes, generation: _parsedGeneration);
    final List<InlineSpan> spans = _convertNodesSafely(
      nodes,
      widget.theme,
      widget.textStyle,
    );
    return spans.isEmpty
        ? <InlineSpan>[TextSpan(text: code, style: widget.textStyle)]
        : spans;
  }

  @override
  void didUpdateWidget(covariant _AsyncCodeBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.code != oldWidget.code ||
        widget.language != oldWidget.language ||
        widget.theme != oldWidget.theme) {
      _displayedCode = null;
      _highlightedSpans = null;
      _debounceTimer?.cancel();
      if (widget.code != oldWidget.code) _keepHighlight = false;
      if (_applyParsedFromCache(rebuild: false)) return;
      _scheduleHighlight();
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }

  void _scheduleHighlight() {
    _debounceTimer?.cancel();
    // Use a short delay to debounce rapid updates (e.g. streaming)
    // Reduced to 50ms for faster highlighting without sacrificing performance
    _debounceTimer = Timer(const Duration(milliseconds: 50), () {
      _highlightCode();
    });
  }

  Future<void> _highlightCode() async {
    if (!mounted) return;
    _syncParsedOwner();
    final int generation = _parsedGeneration;

    final String code = _codeForDisplay();
    final String? language = widget.language;

    // Skip highlighting for empty code
    if (code.trim().isEmpty) {
      setState(() {
        _highlightedSpans = [TextSpan(text: code, style: widget.textStyle)];
      });
      return;
    }

    // Skip highlighting for text that's mostly non-ASCII (CJK, Arabic, etc.)
    // These cause errors in the highlight package and aren't code anyway
    if (_isMostlyNonAscii(code)) {
      setState(() {
        _highlightedSpans = [TextSpan(text: code, style: widget.textStyle)];
      });
      return;
    }

    // Normalize and validate language
    final String normalizedLanguage = (language ?? '').trim().toLowerCase();
    final Map<String, dynamic> args = _parseArgs(code)!;

    try {
      // A short block parses faster than an isolate starts; only a long one
      // is worth the spawn.
      final List<hi.Node> nodes = code.length <= _kInlineHighlightMaxChars
          ? _parseCode(args)
          : await compute(_parseCode, args).timeout(
              const Duration(seconds: 2),
              onTimeout: () {
                if (kDebugMode) {
                  debugPrint(
                    'Highlight timeout for language: ${normalizedLanguage.isEmpty ? '(auto-detect)' : normalizedLanguage}',
                  );
                }
                return <hi.Node>[];
              },
            );

      if (_keepHighlight) {
        _keepParsed(code, language, nodes, generation: generation);
      }
      if (!mounted ||
          code != _codeForDisplay() ||
          language != widget.language) {
        return;
      }

      // Convert nodes to TextSpans on the main thread (fast)
      final List<InlineSpan> spans = _convertNodesSafely(
        nodes,
        widget.theme,
        widget.textStyle,
      );

      if (mounted) {
        setState(() {
          _highlightedSpans = spans.isEmpty
              ? [TextSpan(text: code, style: widget.textStyle)]
              : spans;
        });
      }
    } catch (e, stackTrace) {
      final String langDesc = normalizedLanguage.isEmpty
          ? '(auto-detect)'
          : normalizedLanguage;
      if (kDebugMode) {
        debugPrint('Highlight error for language "$langDesc": $e');
      }
      if (e is! TimeoutException) {
        if (kDebugMode) {
          debugPrint('Stack trace: $stackTrace');
        }
      }
      // Fallback to plain text
      if (mounted && code == _codeForDisplay() && language == widget.language) {
        setState(() {
          _highlightedSpans = [TextSpan(text: code, style: widget.textStyle)];
        });
      }
    }
  }

  /// Check if text is mostly non-ASCII characters (CJK, Arabic, Cyrillic, etc.)
  /// These cause parsing errors in the highlight package and are unlikely to be code
  bool _isMostlyNonAscii(String text) {
    if (text.isEmpty) return false;

    int nonAsciiCount = 0;
    int totalChars = 0;

    for (final int codeUnit in text.runes) {
      // Skip whitespace and common punctuation
      if (codeUnit <= 32 ||
          (codeUnit >= 33 && codeUnit <= 47) ||
          (codeUnit >= 58 && codeUnit <= 64) ||
          (codeUnit >= 91 && codeUnit <= 96) ||
          (codeUnit >= 123 && codeUnit <= 126)) {
        continue;
      }
      totalChars++;
      // Non-ASCII is anything above 127
      if (codeUnit > 127) {
        nonAsciiCount++;
      }
    }

    // If more than 50% of meaningful characters are non-ASCII, skip highlighting
    return totalChars > 0 && (nonAsciiCount / totalChars) > 0.5;
  }

  @override
  Widget build(BuildContext context) {
    final String displayCode = _codeForDisplay();
    final List<InlineSpan> content =
        _highlightedSpans ??
        [TextSpan(text: displayCode, style: widget.textStyle)];
    final Widget source = Padding(
      padding: const EdgeInsets.all(12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Text.rich(TextSpan(children: content), style: widget.textStyle),
      ),
    );

    final String? language = widget.previewLanguage;
    if (language != null) {
      return _WebCodePreview(
        language: language,
        code: widget.code,
        backgroundColor: widget.backgroundColor,
        textColor: widget.textColor,
        borderColor: widget.borderColor,
        source: source,
      );
    }
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: widget.backgroundColor,
        borderRadius: BorderRadius.circular(kRadiusSm),
        border: Border.all(color: widget.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header with language and copy button
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: widget.textColor.withValues(alpha: 0.05),
              // Inside the 1 px border: inner = outer − inset.
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(innerRadius(kRadiusSm, 1)),
                topRight: Radius.circular(innerRadius(kRadiusSm, 1)),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  (widget.language?.isEmpty ?? true)
                      ? 'code'
                      : widget.language!,
                  style: TextStyle(
                    color: widget.textColor.withValues(alpha: 0.7),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                _CopyButton(code: displayCode, textColor: widget.textColor),
              ],
            ),
          ),
          source,
        ],
      ),
    );
  }
}

// Top-level function for compute
/// Code blocks up to this many characters are highlighted on the UI isolate
/// (well under a millisecond for a typical answer's snippet); longer ones in
/// a background isolate.
const int _kInlineHighlightMaxChars = 3000;

List<hi.Node> _parseCode(Map<String, dynamic> args) {
  try {
    final String code = args['code'] as String? ?? '';
    final String? language = args['language'] as String?;
    final bool skipHighlighting = args['skipHighlighting'] as bool? ?? false;

    // Skip highlighting if explicitly requested (unknown language or empty)
    if (skipHighlighting || code.isEmpty) {
      return [];
    }

    // Skip highlighting for text that's mostly non-ASCII (CJK, Arabic, etc.)
    // These cause errors in the highlight package and aren't code anyway
    if (_isMostlyNonAsciiCode(code)) {
      return [];
    }

    // If no language specified, return empty to render as plain text
    // This avoids auto-detection which causes "get language error" spam
    if (language == null || language.isEmpty) {
      return [];
    }

    // Register the language (and the ones it embeds) with this isolate's
    // highlighter. Only those grammars are built: building all of them was
    // most of the cost of a highlight, on every isolate spawn and, now that
    // short blocks parse on the UI isolate, on the first code block there.
    try {
      highlight_registry.registerLanguageWithEmbeds(hi.highlight, language);
    } catch (e) {
      // Language registration failed, return empty to fall back to plain text
      // Silently fail - this is expected in some environments
      return [];
    }

    // Replace Windows line endings for consistency
    final String normalizedCode = code.replaceAll('\r\n', '\n');

    // Double-check language is registered (should be, since we validated before calling)
    if (!highlight_registry.isKnownLanguage(language)) {
      return [];
    }

    try {
      final hi.Result result = hi.highlight.parse(
        normalizedCode,
        language: language,
        autoDetection:
            false, // Never use auto-detection to avoid "get language error"
      );
      return result.nodes ?? [];
    } on FormatException catch (_) {
      // FormatException can occur when the highlighter encounters unexpected syntax
      // Fall back to plain text rendering
      return [];
    } catch (e) {
      // If the highlighter fails (e.g. parsing error, null check operator used on null),
      // return an empty list which will be handled gracefully by the UI
      // falling back to plain text.
      return [];
    }
  } on FormatException catch (_) {
    // Handle FormatException at the top level too
    return [];
  } catch (e) {
    // Catch any unexpected errors in the isolate, including null check errors
    // Silently return empty to fall back to plain text
    return [];
  }
}

/// Top-level helper for checking if text is mostly non-ASCII (for isolate use)
bool _isMostlyNonAsciiCode(String text) {
  if (text.isEmpty) return false;

  int nonAsciiCount = 0;
  int totalChars = 0;

  for (final int codeUnit in text.runes) {
    // Skip whitespace and common punctuation
    if (codeUnit <= 32 ||
        (codeUnit >= 33 && codeUnit <= 47) ||
        (codeUnit >= 58 && codeUnit <= 64) ||
        (codeUnit >= 91 && codeUnit <= 96) ||
        (codeUnit >= 123 && codeUnit <= 126)) {
      continue;
    }
    totalChars++;
    // Non-ASCII is anything above 127
    if (codeUnit > 127) {
      nonAsciiCount++;
    }
  }

  // If more than 50% of meaningful characters are non-ASCII, skip highlighting
  return totalChars > 0 && (nonAsciiCount / totalChars) > 0.5;
}

// Helper to convert nodes to spans (Main thread)
List<TextSpan> _convertNodesSafely(
  List<hi.Node>? nodes,
  Map<String, TextStyle> theme,
  TextStyle baseStyle,
) {
  if (nodes == null || nodes.isEmpty) {
    return <TextSpan>[];
  }

  final List<TextSpan> spans = <TextSpan>[];
  try {
    for (final hi.Node node in nodes) {
      try {
        spans.addAll(_collectSpans(node, theme, baseStyle, null));
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Error converting node: $e');
        }
        // Skip problematic nodes
        continue;
      }
    }
  } catch (e) {
    if (kDebugMode) {
      debugPrint('Error in _convertNodesSafely: $e');
    }
    return <TextSpan>[];
  }
  return spans;
}

List<TextSpan> _collectSpans(
  hi.Node? node,
  Map<String, TextStyle> theme,
  TextStyle baseStyle,
  TextStyle? parentThemeStyle,
) {
  if (node == null) {
    return <TextSpan>[];
  }

  try {
    final String className = node.className ?? '';

    // DEBUG: Log unknown classNames
    if (className.isNotEmpty && !theme.containsKey(className)) {
      if (kDebugMode) {
        debugPrint(
          '⚠️ Unknown syntax className: "$className" - value: "${node.value}"',
        );
      }
    }

    TextStyle? themeStyle = className.isNotEmpty
        ? theme[className]
        : parentThemeStyle;

    // FALLBACK: If no theme style found, give it a default colorful style
    // This ensures ALL tokens get some color, not just recognized ones
    if (themeStyle == null && className.isNotEmpty) {
      // Use a pleasant color for unrecognized tokens
      themeStyle = const TextStyle(
        color: Color(0xFF9AEDFE), // Light cyan for dark mode (default)
      );
    }

    final TextStyle effectiveStyle = (themeStyle != null
        ? baseStyle.merge(themeStyle)
        : baseStyle);

    if (node.value != null && node.value!.isNotEmpty) {
      return <TextSpan>[TextSpan(text: node.value, style: effectiveStyle)];
    }

    final List<hi.Node>? children = node.children;
    if (children == null || children.isEmpty) {
      return <TextSpan>[];
    }

    final List<TextSpan> childSpans = <TextSpan>[];
    for (final hi.Node child in children) {
      try {
        childSpans.addAll(
          _collectSpans(
            child,
            theme,
            baseStyle,
            themeStyle ?? parentThemeStyle,
          ),
        );
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Error collecting child spans: $e');
        }
        // Skip problematic child nodes
        continue;
      }
    }

    if (childSpans.isEmpty) {
      return <TextSpan>[];
    }

    return <TextSpan>[TextSpan(children: childSpans, style: effectiveStyle)];
  } catch (error) {
    if (kDebugMode) {
      debugPrint('Error in _collectSpans: $error');
    }
    // Return a safe fallback span
    final String fallbackText = node.value ?? '';
    return fallbackText.isNotEmpty
        ? <TextSpan>[TextSpan(text: fallbackText, style: baseStyle)]
        : <TextSpan>[];
  }
}

/// Tag used to identify LaTeX elements
const String _latexTag = 'latex';

const String _mentionTag = 'chuk-mention';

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
      m.Element.text(_mentionTag, parser.source.substring(hit.$1, hit.$2)),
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

    final m.Element el = m.Element.text(_latexTag, content);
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

/// Copy button widget for code blocks
class _CopyButton extends StatefulWidget {
  final String code;
  final Color textColor;
  final bool compact;

  const _CopyButton({
    required this.code,
    required this.textColor,
    this.compact = false,
  });

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  bool _copied = false;

  Future<void> _copyToClipboard() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() {
      _copied = true;
    });

    // Reset after 2 seconds
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() {
          _copied = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      return ExpressiveIconButton(
        hugeIcon: _copied ? HugeIcons.tick02 : HugeIcons.copy01,
        tooltip: _copied
            ? 'Copied!'
            : MaterialLocalizations.of(context).copyButtonLabel,
        onTap: _copyToClipboard,
      );
    }
    return InkWell(
      onTap: _copyToClipboard,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: widget.textColor.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(
              _copied ? Icons.check : Icons.content_copy,
              size: 14,
              color: widget.textColor.withValues(alpha: 0.8),
            ),
            const SizedBox(width: 4),
            Text(
              _copied ? 'Copied!' : 'Copy',
              style: TextStyle(
                color: widget.textColor.withValues(alpha: 0.8),
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Replacement for markdown_widget's CodeBlockNode that avoids noisy
/// "get language error" logs when fenced code blocks have no class attr.
class _SafeCodeBlockNode extends ElementNode {
  _SafeCodeBlockNode(this.element, this.preConfig, this.visitor);

  final m.Element element;
  final PreConfig preConfig;
  final WidgetVisitor visitor;

  String get content => element.textContent;

  @override
  InlineSpan build() {
    final String language = _extractLanguage(element);
    final CodeBuilder? codeBuilder = preConfig.builder;
    if (codeBuilder != null) {
      return WidgetSpan(child: codeBuilder.call(content, language));
    }

    final splitContents = content.trim().split(
      visitor.splitRegExp ?? WidgetVisitor.defaultSplitRegExp,
    );
    if (splitContents.isNotEmpty && splitContents.last.isEmpty) {
      splitContents.removeLast();
    }

    final widget = Container(
      decoration: preConfig.decoration,
      margin: preConfig.margin,
      padding: preConfig.padding,
      width: double.infinity,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: List.generate(splitContents.length, (index) {
            final currentContent = splitContents[index];
            return ProxyRichText(
              TextSpan(
                children: highLightSpans(
                  currentContent,
                  language: language.isEmpty ? preConfig.language : language,
                  theme: preConfig.theme,
                  textStyle: style,
                  styleNotMatched: preConfig.styleNotMatched,
                ),
              ),
              richTextBuilder: visitor.richTextBuilder,
            );
          }),
        ),
      ),
    );

    return WidgetSpan(
      child: preConfig.wrapper?.call(widget, content, language) ?? widget,
    );
  }

  @override
  TextStyle get style => preConfig.textStyle.merge(parentStyle);

  static String _extractLanguage(m.Element element) {
    final List<m.Node>? children = element.children;
    if (children == null || children.isEmpty) {
      return '';
    }

    final m.Node first = children.first;
    if (first is! m.Element) {
      return '';
    }

    final String? classValue = first.attributes['class'];
    if (classValue == null || classValue.isEmpty) {
      return '';
    }

    // A name like "escaped-html" must never opt into an HTML preview.
    const String prefix = 'language-';
    return (classValue.startsWith(prefix)
            ? classValue.substring(prefix.length)
            : classValue)
        .trim();
  }
}

/// Polished markdown image: full-width on mobile bubbles (capped at 540px wide
/// on large screens), preserves aspect ratio (max-height 320), rounded corners,
/// loading shimmer, broken-image fallback, tap → fullscreen viewer.
class _MarkdownImage extends StatelessWidget {
  const _MarkdownImage({required this.url, required this.alt});

  final String url;
  final String alt;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isNet = url.startsWith('http://') || url.startsWith('https://');

    // Decoded no larger than the frame below (540 x 320 at most, never
    // wider than the screen) at this screen's density; the fullscreen
    // viewer loads the full picture (CHAT-246).
    final image = isNet
        ? Image(
            image: DisplaySizeImage.forBox(
              NetworkImage(url),
              logicalWidth: math.min(540.0, MediaQuery.sizeOf(context).width),
              logicalHeight: 320,
              devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
            ),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _errorTile(colorScheme),
            loadingBuilder: (ctx, child, progress) {
              if (progress == null) return child;
              return AspectRatio(
                aspectRatio: 16 / 9,
                child: Container(
                  color: colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              );
            },
          )
        : Image.asset(
            url,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _errorTile(colorScheme),
          );

    final framed = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 540, maxHeight: 320),
      child: ClipRRect(borderRadius: BorderRadius.circular(12), child: image),
    );

    final tappable = InkWell(
      onTap: isNet ? () => _openFullscreen(context) : null,
      borderRadius: BorderRadius.circular(12),
      child: framed,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          tappable,
          if (alt.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 2),
              child: Text(
                alt,
                style: TextStyle(
                  fontSize: 11,
                  fontStyle: FontStyle.italic,
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }

  Widget _errorTile(ColorScheme colorScheme) {
    return Container(
      width: 220,
      height: 140,
      color: colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: AppIcon(
        Icons.broken_image_outlined,
        color: colorScheme.onSurfaceVariant,
        size: 36,
      ),
    );
  }

  void _openFullscreen(BuildContext context) {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: Colors.black.withValues(alpha: 0.92),
        pageBuilder: (_, _, _) => _NetworkImageViewer(url: url),
      ),
    );
  }
}

class _NetworkImageViewer extends StatelessWidget {
  const _NetworkImageViewer({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context).pop(),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          fit: StackFit.expand,
          children: [
            InteractiveViewer(
              minScale: 0.5,
              maxScale: 4,
              child: Center(
                child: Image.network(
                  url,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const AppIcon(
                    Icons.broken_image_outlined,
                    color: Colors.white70,
                    size: 64,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 16,
              right: 16,
              child: SafeArea(
                child: IconButton(
                  icon: const AppIcon(Icons.close, color: Colors.white),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
