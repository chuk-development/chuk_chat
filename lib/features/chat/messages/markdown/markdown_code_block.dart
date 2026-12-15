part of 'markdown_message.dart';

/// Widget that handles async code highlighting to prevent UI jank
class _AsyncCodeBlock extends StatefulWidget {
  final String code;
  final String? language;
  final bool sourceOnly;
  final String? previewLanguage;
  final TextStyle textStyle;
  final Color backgroundColor;
  final Color borderColor;
  final Map<String, TextStyle> theme;
  final Color textColor;

  const _AsyncCodeBlock({
    required this.code,
    this.language,
    this.sourceOnly = false,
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
  /// ([inlineHighlightMaxChars]). A code block that is built again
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
    final List<InlineSpan> spans = highlightSpans(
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

  String _codeForDisplay() => widget.sourceOnly
      ? widget.code
      : _displayedCode ??= _prettifyIfJson(widget.code, widget.language);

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

  /// The arguments [parseHighlightNodes] takes for the current code, or null when the
  /// block is shown as plain text without a parse.
  Map<String, dynamic>? _parseArgs(String code) {
    if (code.trim().isEmpty || mostlyNonAsciiCode(code)) return null;
    final String language = (widget.language ?? '').trim().toLowerCase();
    // A bare HTML fence has the same grammar as a labelled page, including
    // the style and script elements inside it.
    final String normalizedLanguage = language.isEmpty && isHtmlReply(code)
        ? 'html'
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
    if (code.length > inlineHighlightMaxChars) return null;
    final Map<String, dynamic>? args = _parseArgs(code);
    final List<hi.Node> nodes = args == null
        ? const <hi.Node>[]
        : parseHighlightNodes(args);
    _keepParsed(code, widget.language, nodes, generation: _parsedGeneration);
    final List<InlineSpan> spans = highlightSpans(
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
        widget.sourceOnly != oldWidget.sourceOnly ||
        widget.textStyle != oldWidget.textStyle ||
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

    final args = _parseArgs(code);
    if (args == null) {
      setState(() {
        _highlightedSpans = [TextSpan(text: code, style: widget.textStyle)];
      });
      return;
    }
    final String normalizedLanguage = (language ?? '').trim().toLowerCase();

    try {
      // A short block parses faster than an isolate starts; only a long one
      // is worth the spawn.
      final List<hi.Node> nodes = code.length <= inlineHighlightMaxChars
          ? parseHighlightNodes(args)
          : await compute(parseHighlightNodes, args).timeout(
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
      final List<InlineSpan> spans = highlightSpans(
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

  @override
  Widget build(BuildContext context) {
    final String displayCode = _codeForDisplay();
    final List<InlineSpan> content =
        _highlightedSpans ??
        [TextSpan(text: displayCode, style: widget.textStyle)];
    if (widget.sourceOnly) {
      return _ArtifactSourceBody(
        code: displayCode,
        spans: content,
        style: widget.textStyle,
      );
    }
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
                  switch (widget.language) {
                    null || '' => 'code',
                    final language => language,
                  },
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
