// A file delivered by a chat or Sidekick. Only raster images are fetched
// eagerly. Other files stay compact until the user opens or saves them.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';

import 'package:chuk_chat/shared/theme/constants.dart' show kRadiusMd;
import 'package:chuk_chat/features/chat/models/content_block.dart'
    show SandboxArtifactPayload;
import 'package:chuk_chat/features/media/services/pdf_attachment_service.dart';
import 'package:chuk_chat/shared/expressive/file_kind.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/text/format_bytes.dart';
import 'package:chuk_chat/features/chat/documents/chat_document_inline.dart';
import 'package:chuk_chat/features/chat/documents/chat_document_view.dart';
import 'package:chuk_chat/features/chat/documents/chat_file_card.dart';
import 'package:chuk_chat/features/chat/documents/chat_file_viewer.dart';
import 'package:chuk_chat/features/media/widgets/image_viewer.dart';

class SandboxArtifactBlock extends StatefulWidget {
  const SandboxArtifactBlock({
    super.key,
    required this.payload,
    this.borderRadius,
  });

  final SandboxArtifactPayload payload;

  /// The corners this block draws. A file that follows an answer from the same
  /// agent is one more block of that run, so the thread hands it the run's
  /// geometry: small radii where it touches the block above, full radii on the
  /// outside. Null keeps the standalone shape.
  final BorderRadius? borderRadius;

  @override
  State<SandboxArtifactBlock> createState() => _SandboxArtifactBlockState();
}

class _SandboxArtifactBlockState extends State<SandboxArtifactBlock> {
  Uint8List? _bytes;
  bool _loading = true;
  String? _error;

  bool get _shouldEagerLoad {
    final mime = widget.payload.mime.split(';').first.trim().toLowerCase();
    return mime.startsWith('image/') && mime != 'image/svg+xml';
  }

  @override
  void initState() {
    super.initState();
    if (_shouldEagerLoad) {
      _load();
    } else {
      _loading = false;
    }
  }

  @override
  void didUpdateWidget(SandboxArtifactBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.payload.storagePath != widget.payload.storagePath) {
      _bytes = null;
      _error = null;
      if (_shouldEagerLoad) {
        _load();
      } else {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _load() async {
    final path = widget.payload.storagePath;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final bytes = await PdfAttachmentService.download(path);
      if (!mounted || widget.payload.storagePath != path) return;
      setState(() {
        _bytes = bytes;
        _loading = false;
      });
    } catch (e, st) {
      logUserError(e, st, 'SandboxArtifactBlock.load');
      if (!mounted || widget.payload.storagePath != path) return;
      setState(() {
        _error = describeError(context, e);
        _loading = false;
      });
    }
  }

  Future<void> _save() => _handleFile(save: true);

  Future<void> _handleFile({bool save = false}) async {
    final payload = widget.payload;
    final Uint8List bytes;
    try {
      bytes =
          _bytes ?? await PdfAttachmentService.download(payload.storagePath);
    } catch (e, st) {
      if (mounted && widget.payload.storagePath == payload.storagePath) {
        showErrorNotice(
          context,
          e,
          stack: st,
          what: 'The file could not be loaded.',
          onRetry: () => _handleFile(save: save),
        );
      }
      return;
    }
    if (!mounted || widget.payload.storagePath != payload.storagePath) return;
    if (save) {
      await saveChatFile(context, filename: payload.filename, bytes: bytes);
      return;
    }
    await openChatFile(
      context,
      filename: payload.filename,
      mime: payload.mime,
      bytes: bytes,
    );
  }

  @override
  Widget build(BuildContext context) {
    final document = widget.payload.document;
    if (document != null) {
      // A document the agent wrote IS the message: the thread draws its
      // table, its prose or its bars, not a link to them. A payload that
      // carries only a reference — an older row, a snapshot without its body —
      // keeps the compact row, because a block with nothing in it is worse
      // than a line that opens the reader.
      if (inlineDocumentHasContent(document)) {
        return InlineChatDocument(
          document: document,
          borderRadius: widget.borderRadius,
        );
      }
      return _documentRow(context, document);
    }
    if (_shouldEagerLoad) return _buildImage(context);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: 1,
      child: ChatFileCard(
        filename: widget.payload.filename,
        mime: widget.payload.mime,
        sizeBytes: widget.payload.sizeBytes,
        borderRadius: widget.borderRadius,
        onOpen: _handleFile,
        onSave: _save,
      ),
    );
  }

  /// The compact row a document falls back to when its payload carries no body
  /// to draw: a title, what it is, and the tap that opens the reader.
  Widget _documentRow(BuildContext context, Map<String, dynamic> document) {
    return Material(
      color: Colors.transparent,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        leading: AppIcon(
          document['kind'] == 'table'
              ? Icons.table_chart_outlined
              : Icons.description_outlined,
        ),
        title: Text(
          (document['title'] as String?)?.trim().isNotEmpty == true
              ? document['title'] as String
              : widget.payload.filename,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          document['version'] == null
              ? 'Saved document'
              : 'Version ${document['version']} · Saved document',
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        trailing: const AppIcon(Icons.chevron_right_rounded, size: 22),
        onTap: () => ChatDocumentView.open(context, document),
      ),
    );
  }

  Widget _buildImage(BuildContext context) {
    return _ImageCard(
      payload: widget.payload,
      borderRadius: widget.borderRadius,
      onSave: _save,
      child: _content(
        builder: (bytes) {
          return GestureDetector(
            onTap: () {
              final dataUrl =
                  'data:${widget.payload.mime};base64,${base64Encode(bytes)}';
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ImageViewer(imageDataUrl: dataUrl),
                ),
              );
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Common loading/error shell around the typed-content builder.
  Widget _content({required Widget Function(Uint8List bytes) builder}) {
    if (_loading) {
      return const SizedBox(
        height: 120,
        child: Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.4),
          ),
        ),
      );
    }
    if (_error != null) {
      return _ArtifactErrorRow(
        message: 'The file could not be loaded. $_error',
        onSave: _save,
      );
    }
    final bytes = _bytes;
    if (bytes == null) return const SizedBox.shrink();
    return builder(bytes);
  }
}

class _ImageCard extends StatelessWidget {
  const _ImageCard({
    required this.payload,
    required this.onSave,
    required this.child,
    this.borderRadius,
  });

  final SandboxArtifactPayload payload;
  final BorderRadius? borderRadius;
  final Future<void> Function() onSave;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final human = formatBytes(payload.sizeBytes);
    final kind = FileKind.of(payload.filename, mime: payload.mime);
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.55),
        borderRadius: borderRadius ?? BorderRadius.circular(kRadiusMd),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  HugeIcon(
                    kind.glyph,
                    size: 22,
                    color: kind.glyphColor(scheme),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ChatFileName(filename: payload.filename),
                        const SizedBox(height: 2),
                        Text(
                          human,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: onSave,
                    icon: HugeIcon(
                      HugeIcons.download01,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                    tooltip: 'Download',
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _ArtifactErrorRow extends StatelessWidget {
  const _ArtifactErrorRow({required this.message, required this.onSave});

  final String message;
  final Future<void> Function() onSave;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const AppIcon(Icons.error_outline, size: 18, color: Colors.redAccent),
        const SizedBox(width: 8),
        Expanded(
          child: Text(message, style: Theme.of(context).textTheme.bodySmall),
        ),
        TextButton(onPressed: onSave, child: const Text('Retry / Save')),
      ],
    );
  }
}
