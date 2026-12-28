// lib/features/chat/messages/markdown/markdown_message.dart

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder, Uint8List;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter/services.dart';
import 'package:highlight/highlight_core.dart' as hi;
import 'package:http/http.dart' as http;
import 'package:chuk_chat/features/chat/messages/highlight_registry.dart'
    as highlight_registry;
import 'package:markdown/markdown.dart' as m;
import 'package:markdown_widget/markdown_widget.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/features/artifacts/preview/preview_document.dart';
import 'package:chuk_chat/features/authentication/services/current_user.dart';
import 'package:chuk_chat/shared/expressive/connected_group.dart';
import 'package:chuk_chat/shared/expressive/expressive_screen.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_image.dart';
import 'package:chuk_chat/features/chat/messages/markdown/inline_nodes.dart';
import 'package:chuk_chat/features/chat/messages/markdown/code_highlighting.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/answer_blocks_parser.dart';
import 'package:chuk_chat/core/network/host_lookup.dart';
import 'package:chuk_chat/core/data/input_validator.dart';
import 'package:chuk_chat/core/data/lru_byte_cache.dart';
import 'package:chuk_chat/core/network/non_public_ip.dart';
import 'package:chuk_chat/shared/text/phone_linkify.dart';
import 'package:chuk_chat/features/tools/parsing/tool_parser.dart'
    show clearToolProtocolScanCache;
import 'package:chuk_chat/features/chat/messages/markdown/chuk_table.dart';
import 'package:chuk_chat/features/chat/messages/markdown/chuk_table_classic.dart';
import 'package:chuk_chat/core/network/favicon.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/theme/constants.dart'
    show kRadiusLg, kRadiusSm, innerRadius;
import 'package:chuk_chat/features/media/widgets/display_size_image.dart';
import 'package:chuk_chat/features/artifacts/preview/html_artifact_view.dart';
import 'package:chuk_chat/features/media/widgets/media_tab_action.dart';
import 'package:chuk_chat/features/artifacts/preview/retained_preview.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_scope.dart';
import 'package:chuk_chat/shared/widgets/quiet_scrollbar.dart';

export 'package:chuk_chat/features/chat/messages/markdown/inline_nodes.dart'
    show
        InlineCodeNode,
        AccentLinkNode,
        MentionSyntax,
        MentionNode,
        LatexSyntax,
        LatexNode;

part '../answer_blocks/answer_blocks.dart';
part 'markdown_code_block.dart';
part 'markdown_segments.dart';
part 'artifact_source_view.dart';
part 'markdown_code_preview.dart';
part '../answer_blocks/answer_charts.dart';
part '../answer_blocks/answer_cards.dart';
part '../answer_blocks/answer_card_image.dart';
part '../answer_blocks/visual_answer_blocks.dart';
part '../answer_blocks/visual_answer_blocks_more.dart';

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
              child: Text(MaterialLocalizations.of(context).closeButtonLabel),
            ),
          ],
        ),
      );
      return;
    }

    if (await _confirmExternalLink(context, href)) {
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
    // Keep unclassified text neutral so it does not blend into attributes.
    final Color defaultCodeColor = theme.brightness == Brightness.dark
        ? const Color(0xFFD4D4D4)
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
              MarkdownImage(url: url, alt: attributes['alt'] ?? ''),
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
        // link in a heading dropped to body size (see [InlineCodeNode]).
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
          tag: markdownMentionTag,
          generator: (e, config, visitor) => MentionNode(e.textContent),
        ),
        SpanNodeGeneratorWithTag(
          tag: markdownLatexTag,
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

  static Map<String, TextStyle> _getSyntaxTheme(Brightness brightness) =>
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
    'name': TextStyle(color: Color(0xFF70B7FA)),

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
    'keyword': TextStyle(color: Color(0xFF843B92), fontWeight: FontWeight.w600),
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
    'string': TextStyle(color: Color(0xFF116A4C)),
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
    'attr': TextStyle(color: Color(0xFF914D13)),
    'attribute': TextStyle(color: Color(0xFF914D13)),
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
    'name': TextStyle(color: Color(0xFF155CA2)),

    // Meta and preprocessing - ORANGE
    'meta': TextStyle(color: Color(0xFFCB4B16)),
    'meta-keyword': TextStyle(color: Color(0xFF859900)),
    'meta-string': TextStyle(color: Color(0xFF2AA198)),

    // Tags (HTML, XML).
    'tag': TextStyle(color: Color(0xFF496572)),
    'tag-name': TextStyle(color: Color(0xFF155CA2)),

    // Decorators and annotations - BLUE
    'decorator': TextStyle(color: Color(0xFF268BD2)),
    'annotation': TextStyle(color: Color(0xFF268BD2)),

    // Comments - LIGHT GRAY
    'comment': TextStyle(color: Color(0xFF617179), fontStyle: FontStyle.italic),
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
