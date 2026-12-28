part of 'markdown_message.dart';

/// Read-only source for a desktop tab. The exact document goes straight to
/// the same syntax highlighter as chat. A Markdown fence around it would
/// break on embedded examples and could reformat JSON before selection.
class ArtifactSourceView extends StatelessWidget {
  const ArtifactSourceView({
    super.key,
    required this.code,
    required this.language,
  });

  final String code;
  final String language;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return _AsyncCodeBlock(
      sourceOnly: true,
      code: code,
      language: language,
      previewLanguage: null,
      textStyle: TextStyle(
        fontFamily: 'monospace',
        fontSize: 13,
        height: 1.6,
        color: colors.onSurface,
      ),
      theme: _MarkdownMessageState._getSyntaxTheme(theme.brightness),
      backgroundColor: colors.surface,
      borderColor: colors.outlineVariant,
      textColor: colors.onSurface,
    );
  }
}

class _ArtifactSourceBody extends StatefulWidget {
  const _ArtifactSourceBody({
    required this.code,
    required this.spans,
    required this.style,
  });

  final String code;
  final List<InlineSpan> spans;
  final TextStyle style;

  @override
  State<_ArtifactSourceBody> createState() => _ArtifactSourceBodyState();
}

class _ArtifactSourceBodyState extends State<_ArtifactSourceBody> {
  final _vertical = ScrollController();
  final _horizontal = ScrollController();
  late String _lines = _lineNumbers();

  String _lineNumbers() {
    final numbers = StringBuffer('1');
    int line = 1;
    for (final _ in RegExp(r'\r\n?|\n').allMatches(widget.code)) {
      numbers.write('\n${++line}');
    }
    return numbers.toString();
  }

  @override
  void didUpdateWidget(_ArtifactSourceBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.code != oldWidget.code) _lines = _lineNumbers();
  }

  @override
  void dispose() {
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // Both columns use the same baseline even with emoji or fallback fonts.
    final strut = StrutStyle.fromTextStyle(
      widget.style,
      forceStrutHeight: true,
    );
    final gutter = ExcludeSemantics(
      child: SelectionContainer.disabled(
        child: Container(
          constraints: const BoxConstraints(minWidth: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            border: Border(right: BorderSide(color: colors.outlineVariant)),
          ),
          child: Text(
            _lines,
            textAlign: TextAlign.end,
            style: widget.style.copyWith(color: colors.onSurfaceVariant),
            strutStyle: strut,
            softWrap: false,
          ),
        ),
      ),
    );
    final code = SingleChildScrollView(
      controller: _horizontal,
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 14, 24, 14),
      child: SelectionArea(
        child: Text.rich(
          TextSpan(children: widget.spans),
          style: widget.style,
          strutStyle: strut,
          softWrap: false,
        ),
      ),
    );
    // Only the source pans horizontally. The numbers share the vertical
    // scroll, and both thumbs sit at the viewport edge.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: colors.surface,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: QuietScrollbar(
            controller: _horizontal,
            axis: Axis.horizontal,
            // The bar's own strip: never on the last line of code.
            child: Padding(
              padding: EdgeInsets.only(
                bottom: QuietScrollbar.laneOf(Theme.of(context).platform),
              ),
              child: QuietScrollbar(
                controller: _vertical,
                child: SingleChildScrollView(
                  controller: _vertical,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      gutter,
                      Expanded(child: code),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
