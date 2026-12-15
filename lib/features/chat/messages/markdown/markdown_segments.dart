part of 'markdown_message.dart';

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
