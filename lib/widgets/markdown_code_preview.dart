part of 'markdown_message.dart';

/// Open an explicitly requested preview, including for a page that could
/// not be saved. Both routes use the same sandbox as inline code blocks.
void openWebCodePreview(BuildContext context, String html) {
  final pane = WebPreviewScope.maybeOf(context);
  if (pane != null) {
    pane.openHtml(html);
    return;
  }
  final de = Localizations.localeOf(context).languageCode == 'de';
  Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => ExpressiveScreen(
        title: de ? 'Vorschau' : 'Preview',
        builder: (_) => SafeArea(child: HtmlArtifactView(html: html)),
      ),
    ),
  );
}

/// The first tap loads the page. A quick look at the source keeps the
/// document, form values and both scroll positions intact.
class _WebCodePreview extends StatefulWidget {
  const _WebCodePreview({
    required this.language,
    required this.code,
    required this.source,
    required this.backgroundColor,
    required this.textColor,
    required this.borderColor,
  });

  final String language;
  final String code;
  final Widget source;
  final Color backgroundColor;
  final Color textColor;
  final Color borderColor;

  @override
  State<_WebCodePreview> createState() => _WebCodePreviewState();
}

class _WebCodePreviewState extends State<_WebCodePreview> {
  String? _document;
  bool _preview = false;

  bool get _de => Localizations.localeOf(context).languageCode == 'de';

  @override
  void didUpdateWidget(_WebCodePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A regenerated reply or a recycled row always starts with source.
    if (widget.code != oldWidget.code ||
        widget.language != oldWidget.language) {
      _document = null;
      _preview = false;
    }
  }

  void _select(int tab) {
    final bool preview = tab == 0;
    if (preview == _preview) return;
    setState(() {
      if (preview) _document ??= previewDocument(widget.language, widget.code);
      _preview = preview && _document != null;
    });
  }

  void _expand() {
    final String? html =
        _document ?? previewDocument(widget.language, widget.code);
    if (html == null) return;
    // The Linux view is a GTK overlay. Never leave it on top of a new
    // Flutter route, or run two copies of the same script side by side.
    if (_document != null) {
      setState(() {
        _document = null;
        _preview = false;
      });
    }
    openWebCodePreview(context, html);
  }

  @override
  Widget build(BuildContext context) {
    final WebPreviewScope? pane = WebPreviewScope.maybeOf(context);
    final Widget tabs = ConnectedGroup(
      labels: [_de ? 'Vorschau' : 'Preview', 'Code'],
      selected: _preview ? 0 : 1,
      onSelected: _select,
      margin: EdgeInsets.zero,
    );
    final Widget language = Text(
      widget.language == 'javascript'
          ? 'JavaScript'
          : widget.language.toUpperCase(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: widget.textColor.withValues(alpha: 0.8),
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );
    final List<Widget> buttons = [
      _CopyButton(
        code: widget.code,
        textColor: widget.textColor,
        compact: true,
      ),
      const SizedBox(width: 4),
      ExpressiveIconButton(
        hugeIcon: pane == null
            ? HugeIcons.maximize01
            : HugeIcons.arrowUpRight01,
        tooltip: pane == null
            ? (_de ? 'Vollbild' : 'Full screen')
            : (_de ? 'Im Seitenbereich öffnen' : 'Open in panel'),
        onTap: _expand,
      ),
    ];
    // The artifact panel uses 184 px for the same two labels at 14 sp.
    final double tabWidth =
        184 * MediaQuery.textScalerOf(context).scale(14) / 14;
    final double height = (MediaQuery.sizeOf(context).height * 0.45).clamp(
      320,
      460,
    );
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: widget.backgroundColor,
        borderRadius: BorderRadius.circular(kRadiusLg),
        border: Border.all(color: widget.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
            child: LayoutBuilder(
              builder: (_, box) {
                // Leave enough room for the language and two 48 px targets.
                final bool narrow = box.maxWidth < tabWidth + 208;
                final header = Row(
                  children: [
                    Expanded(child: language),
                    if (!narrow) ...[
                      SizedBox(width: tabWidth, child: tabs),
                      const SizedBox(width: 8),
                    ],
                    ...buttons,
                  ],
                );
                return narrow
                    ? Column(
                        children: [header, const SizedBox(height: 4), tabs],
                      )
                    : header;
              },
            ),
          ),
          RetainedPreview(
            visible: !_preview,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: height),
              child: SingleChildScrollView(
                primary: false,
                child: widget.source,
              ),
            ),
          ),
          if (_document case final String html)
            RetainedPreview(
              visible: _preview,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: SizedBox(
                  height: height,
                  child: HtmlArtifactView(html: html),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
