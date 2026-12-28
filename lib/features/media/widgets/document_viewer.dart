// lib/features/media/widgets/document_viewer.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/features/chat/documents/file_viewer_shell.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';
import 'package:chuk_chat/shared/widgets/quiet_scrollbar.dart';

/// The viewer for a sent file attachment: a centred dialog on a desktop
/// window, a tall sheet on the phone (see [showFileViewer]).
///
/// A plain-text file (pasted text, `.txt`, code) shows the file itself, not
/// the `**File: …**` wrapper it travels in. A converted document (PDF,
/// Office) is real Markdown and renders as a message does.
class DocumentViewer extends StatefulWidget {
  const DocumentViewer({
    super.key,
    required this.fileName,
    required this.markdownContent,
  });

  final String fileName;
  final String markdownContent;

  /// Opens the viewer for [fileName] over the current route.
  static Future<void> open(
    BuildContext context, {
    required String fileName,
    required String markdownContent,
  }) {
    return showFileViewer<void>(
      context,
      builder: (BuildContext context) =>
          DocumentViewer(fileName: fileName, markdownContent: markdownContent),
    );
  }

  @override
  State<DocumentViewer> createState() => _DocumentViewerState();
}

class _DocumentViewerState extends State<DocumentViewer> {
  bool _isEditing = false;
  late final String? _plainText;
  late final String _content;
  late final FileTextKind _kind;
  late final TextEditingController _controller;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _plainText = unwrapPlainTextFileMarkdown(widget.markdownContent);
    _content = _plainText ?? widget.markdownContent;
    _kind = _plainText != null
        ? fileTextKindOf(widget.fileName)
        : FileTextKind.markdown;
    _controller = TextEditingController(text: _content);
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _copyToClipboard() {
    Clipboard.setData(ClipboardData(text: _content));
    AppNotifications.show(
      context,
      'Content copied to clipboard',
      duration: const Duration(seconds: 2),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FileViewerShell(
      fileName: widget.fileName,
      subtitle: fileTextSizeLabel(_content),
      fillHeight: _isEditing,
      actions: <Widget>[
        if (!_isEditing)
          FloatingHeaderButton(
            hugeIcon: HugeIcons.copy01,
            onPressed: _copyToClipboard,
            tooltip: 'Copy to clipboard',
          ),
        FloatingHeaderButton(
          hugeIcon: _isEditing ? HugeIcons.view : HugeIcons.edit02,
          onPressed: () => setState(() => _isEditing = !_isEditing),
          tooltip: _isEditing ? 'View mode' : 'Edit mode',
        ),
      ],
      body: _isEditing ? _buildEditView() : _buildView(),
    );
  }

  Widget _buildView() {
    if (_kind != FileTextKind.markdown) {
      return FileTextBody(text: _content, kind: _kind);
    }
    final ThemeData theme = Theme.of(context);
    return QuietScrollbar(
      controller: _scrollController,
      child: SingleChildScrollView(
        controller: _scrollController,
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
        child: MarkdownMessage(
          text: _content,
          textColor: theme.colorScheme.onSurface,
          backgroundColor:
              theme.dialogTheme.backgroundColor ??
              theme.colorScheme.surfaceContainerHigh,
        ),
      ),
    );
  }

  Widget _buildEditView() {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: TextField(
        controller: _controller,
        maxLines: null,
        expands: true,
        textAlignVertical: TextAlignVertical.top,
        style: fileTextStyle(
          context,
          _kind == FileTextKind.code ? FileTextKind.code : FileTextKind.prose,
        ),
        decoration: InputDecoration(
          border: InputBorder.none,
          filled: true,
          fillColor: Theme.of(context).colorScheme.onSurface
              .withValues(alpha: 0.04),
          contentPadding: const EdgeInsets.all(16),
        ),
      ),
    );
  }
}
