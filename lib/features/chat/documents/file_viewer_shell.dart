/// The one viewer for a text file the user attached: pasted text, a `.txt`,
/// a code file, a converted document.
///
/// In a desktop chat it fills the area beside the sidebar. On
/// the phone it is a tall bottom sheet. Plain text reads as text: the app's
/// body font, soft wrap, paragraphs kept, selectable. A code file keeps a
/// monospace face but wraps too, so no line runs off the edge.
library;

import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/shared/expressive/file_kind.dart';
import 'package:chuk_chat/shared/text/format_bytes.dart';
import 'package:chuk_chat/features/agents/desktop/desktop_dialog.dart';
import 'package:chuk_chat/features/chat/documents/desktop_document_host.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/components/app_sheet.dart';
import 'package:chuk_chat/shared/widgets/quiet_scrollbar.dart';

/// The widest the viewer dialog gets on a desktop window.
const double kFileViewerMaxWidth = 800;

/// Desktop chats have an inline reader. Other screens use a dialog or sheet.
Future<T?> showFileViewer<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  final reader = DesktopDocumentHost.open<T>(context, builder);
  if (reader != null) return reader;
  final Color scrim = Theme.of(context).colorScheme.scrim
      .withValues(alpha: 0.6);
  if (MobileLayout.isPhone(context)) {
    return showAppSheet<T>(
      context,
      maxHeightFactor: 0.9,
      barrierColor: scrim,
      builder: (BuildContext sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const SizedBox(height: 14),
          const MenuSheetHandle(),
          Flexible(child: builder(sheetContext)),
        ],
      ),
    );
  }
  return showDialog<T>(
    context: context,
    barrierColor: scrim,
    builder: (BuildContext dialogContext) => AgentsDesktopDialog(
      maxWidth: kFileViewerMaxWidth,
      child: builder(dialogContext),
    ),
  );
}

/// How the text of a file is drawn.
enum FileTextKind {
  /// Plain text (`.txt`, pasted text): body font, paragraphs.
  prose,

  /// Markdown (`.md`): rendered as a message is.
  markdown,

  /// Source code, config, logs: monospace, soft-wrapped.
  code,
}

/// The [FileTextKind] of the file [fileName].
FileTextKind fileTextKindOf(String fileName) {
  final String lower = fileName.toLowerCase();
  final int dot = lower.lastIndexOf('.');
  final String ext = dot >= 0 ? lower.substring(dot + 1) : '';
  switch (ext) {
    case '':
    case 'txt':
    case 'text':
    case 'readme':
      return FileTextKind.prose;
    case 'md':
    case 'markdown':
      return FileTextKind.markdown;
    default:
      return FileTextKind.code;
  }
}

final RegExp _wrappedFile = RegExp(
  r'^\*\*File: (.*?)\*\*\n\n```([^\n`]*)\n([\s\S]*)\n```\s*$',
);

/// The raw text of a plain-text attachment.
///
/// A plain-text file travels as `**File: name**` plus a fenced block holding
/// the file (`chat_api_service.dart`). The viewer shows the file, not that
/// wrapper. Returns null when [markdown] is not such a wrapper (a converted
/// PDF or Office document, which is real Markdown).
String? unwrapPlainTextFileMarkdown(String markdown) {
  final RegExpMatch? match = _wrappedFile.firstMatch(markdown);
  return match?.group(3);
}

/// The text style for the body of a file of [kind].
TextStyle fileTextStyle(BuildContext context, FileTextKind kind) {
  final ThemeData theme = Theme.of(context);
  final Color color = theme.colorScheme.onSurface;
  if (kind == FileTextKind.code) {
    return TextStyle(
      color: color.withValues(alpha: 0.92),
      fontFamily: 'monospace',
      fontSize: 13,
      height: 1.55,
    );
  }
  final TextStyle base = theme.textTheme.bodyLarge ?? const TextStyle();
  return base.copyWith(color: color, fontSize: 15, height: 1.6);
}

/// "12.4 KB" for [text], as its UTF-8 size.
String fileTextSizeLabel(String text) => formatBytes(utf8.encode(text).length);

/// The frame of the viewer: one header (kind tile, file name, a quiet
/// subtitle, the actions and close) over the body.
class FileViewerShell extends StatelessWidget {
  const FileViewerShell({
    super.key,
    required this.fileName,
    required this.body,
    this.subtitle,
    this.actions = const <Widget>[],
    this.fillHeight = false,
  });

  final String fileName;
  final String? subtitle;
  final List<Widget> actions;
  final Widget body;

  /// Take the full height the dialog or sheet allows: an editor or a PDF
  /// needs a fixed box. Text that is short leaves it false, so a short file
  /// gets a short dialog.
  final bool fillHeight;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color onSurface = theme.colorScheme.onSurface;
    final closeReader = DesktopDocumentHost.closeAction(context);
    final Widget header = Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
      child: Row(
        children: <Widget>[
          FileKindTile(kind: FileKind.of(fileName), size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  fileName,
                  key: const ValueKey<String>('file-viewer-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle case final String sub)
                  Text(
                    sub,
                    maxLines: 1,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: onSurface.withValues(alpha: 0.6),
                    ),
                  ),
              ],
            ),
          ),
          for (final Widget action in actions) ...<Widget>[
            const SizedBox(width: 4),
            action,
          ],
          const SizedBox(width: 4),
          FloatingHeaderButton(
            icon: Icons.close_rounded,
            tooltip: AppLocalizations.of(context)?.close ?? 'Close',
            onPressed: closeReader ?? () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
    return Column(
      key: const ValueKey<String>('file-viewer'),
      mainAxisSize: fillHeight ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        header,
        Divider(height: 1, color: onSurface.withValues(alpha: 0.1)),
        if (closeReader != null && !fillHeight)
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: kFileViewerMaxWidth,
                ),
                child: body,
              ),
            ),
          )
        else if (fillHeight)
          Expanded(child: body)
        else
          Flexible(child: body),
      ],
    );
  }
}

/// The text of a plain-text or code file: selectable, soft-wrapped.
///
/// Prose keeps its paragraphs: a line break between two long lines (each
/// line a paragraph, as pasted text usually is) gets paragraph space; a
/// break between two short lines (a list, a wrapped mail) stays tight.
class FileTextBody extends StatefulWidget {
  const FileTextBody({super.key, required this.text, required this.kind});

  final String text;
  final FileTextKind kind;

  @override
  State<FileTextBody> createState() => _FileTextBodyState();
}

class _FileTextBodyState extends State<FileTextBody> {
  /// Above this many lines the body builds lazily.
  static const int _lazyAbove = 400;

  /// A line at least this long counts as a paragraph of its own.
  static const int _paragraphChars = 60;

  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final FileTextKind kind = widget.kind;
    final TextStyle style = fileTextStyle(context, kind);
    final List<String> lines = widget.text.replaceAll('\r\n', '\n').split('\n');
    while (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.removeLast();
    }
    final bool prose = kind == FileTextKind.prose;
    final double paragraphGap = (style.fontSize ?? 15) * 0.75;

    Widget lineAt(int i) {
      final String line = lines[i];
      double gap = 0;
      if (prose && i + 1 < lines.length) {
        final String next = lines[i + 1];
        final bool longPair =
            line.length >= _paragraphChars || next.length >= _paragraphChars;
        if (line.trim().isNotEmpty && next.trim().isNotEmpty && longPair) {
          gap = paragraphGap;
        }
      }
      return Padding(
        padding: EdgeInsets.only(bottom: gap),
        // An empty line still takes one line of height.
        child: Text(line.isEmpty ? ' ' : line, style: style, softWrap: true),
      );
    }

    const EdgeInsets padding = EdgeInsets.fromLTRB(24, 18, 24, 24);
    final Widget content = lines.length > _lazyAbove
        ? ListView.builder(
            key: const ValueKey<String>('file-viewer-text'),
            controller: _scroll,
            padding: padding,
            itemCount: lines.length,
            itemBuilder: (BuildContext context, int i) => lineAt(i),
          )
        : SingleChildScrollView(
            key: const ValueKey<String>('file-viewer-text'),
            controller: _scroll,
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (int i = 0; i < lines.length; i++) lineAt(i),
              ],
            ),
          );
    return SelectionArea(
      child: QuietScrollbar(controller: _scroll, child: content),
    );
  }
}
