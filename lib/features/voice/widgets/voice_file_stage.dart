// lib/features/voice/widgets/voice_file_stage.dart
//
// Files a delegated task sent during a call (Agents host `send_file_to_user`,
// a `sandboxArtifact` block with a local blob path):
//
//  * [VoiceArtifactImage] draws a picture from its stored bytes;
//  * [VoiceFileCard] shows any other file (zip, PDF, …) with its name, its
//    size and a Save button (on a phone the save goes through the share
//    sheet).
//
// The cards come from lib/features/voice/voice_image_cards.dart. The bytes are read
// only when the card is on screen.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/core/files/file_save_service.dart';
import 'package:chuk_chat/features/media/services/pdf_attachment_service.dart';
import 'package:chuk_chat/shared/expressive/file_kind.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/text/format_bytes.dart';
import 'package:chuk_chat/features/voice/voice_call_models.dart';
import 'package:chuk_chat/features/voice/voice_image_cards.dart';
import 'package:chuk_chat/shared/feedback/nice_snackbar.dart';

/// Reads the bytes of a stored file (local blob store or the encrypted
/// bucket). A seam so tests need no storage.
Future<Uint8List> Function(String storagePath) voiceArtifactBytes =
    PdfAttachmentService.download;

/// Saves a stored file for the user and says how it went. A seam so tests
/// need no file dialog.
Future<SaveOutcome> Function(Uint8List bytes, String name) voiceArtifactSave =
    (Uint8List bytes, String name) async => (await FileSaveService.save(
      bytes: bytes,
      suggestedName: name,
      dialogTitle: 'Save $name',
    )).outcome;

String _nameOf(VoiceCard card) {
  final String name = (card.text('filename') ?? card.title).trim();
  return name.isEmpty ? 'file' : name;
}

int _sizeOf(VoiceCard card) {
  final Object? size = card.data['sizeBytes'];
  return size is num ? size.toInt() : 0;
}

/// A picture from the blob store, drawn whole ([fit] contain by default):
/// a plan or a render must not be cropped.
class VoiceArtifactImage extends StatefulWidget {
  const VoiceArtifactImage({
    super.key,
    required this.card,
    this.fit = BoxFit.contain,
  });

  final VoiceCard card;
  final BoxFit fit;

  @override
  State<VoiceArtifactImage> createState() => _VoiceArtifactImageState();
}

class _VoiceArtifactImageState extends State<VoiceArtifactImage> {
  late Future<Uint8List> _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = _load();
  }

  @override
  void didUpdateWidget(VoiceArtifactImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.card.text(kVoiceCardStoragePath) !=
        widget.card.text(kVoiceCardStoragePath)) {
      _bytes = _load();
    }
  }

  Future<Uint8List> _load() {
    final String? path = widget.card.text(kVoiceCardStoragePath);
    if (path == null) return Future<Uint8List>.error(StateError('no file'));
    return voiceArtifactBytes(path);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (BuildContext context, AsyncSnapshot<Uint8List> snap) {
        final Uint8List? bytes = snap.data;
        if (bytes != null) {
          return ColoredBox(
            color: scheme.surfaceContainerHighest,
            child: Image.memory(
              bytes,
              fit: widget.fit,
              gaplessPlayback: true,
              semanticLabel: _nameOf(widget.card),
              errorBuilder: (_, _, _) => _ImagePlaceholder(scheme: scheme),
            ),
          );
        }
        if (snap.hasError) {
          if (kDebugMode) {
            debugPrint('[Voice] stored picture: ${snap.error.runtimeType}');
          }
          return _ImagePlaceholder(scheme: scheme);
        }
        return ColoredBox(color: scheme.surfaceContainerHighest);
      },
    );
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder({required this.scheme});

  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: scheme.surfaceContainerHighest,
    child: Center(
      child: HugeIcon(
        HugeIcons.image01,
        size: 24,
        color: scheme.onSurfaceVariant,
      ),
    ),
  );
}

/// A file the task sent: kind tile, name, size and Save.
class VoiceFileCard extends StatefulWidget {
  const VoiceFileCard({super.key, required this.card});

  final VoiceCard card;

  @override
  State<VoiceFileCard> createState() => _VoiceFileCardState();
}

class _VoiceFileCardState extends State<VoiceFileCard> {
  bool _saving = false;

  Future<void> _save() async {
    final String? path = widget.card.text(kVoiceCardStoragePath);
    if (path == null || _saving) return;
    final String name = _nameOf(widget.card);
    setState(() => _saving = true);
    try {
      final Uint8List bytes = await voiceArtifactBytes(path);
      final SaveOutcome outcome = await voiceArtifactSave(bytes, name);
      if (!mounted) return;
      switch (outcome) {
        case SaveOutcome.savedToFolder:
        case SaveOutcome.savedViaPicker:
        case SaveOutcome.savedViaShare:
          NiceSnackBar.show(context, 'Saved $name');
        case SaveOutcome.cancelled:
          break;
        case SaveOutcome.failed:
          NiceSnackBar.showError(context, 'Could not save file');
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[Voice] file save: ${e.runtimeType}');
      if (mounted) NiceSnackBar.showError(context, 'Could not save file');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final String name = _nameOf(widget.card);
    final FileKind kind = FileKind.of(
      name,
      mime: widget.card.text('mime') ?? '',
    );
    final int size = _sizeOf(widget.card);
    return Semantics(
      container: true,
      label: 'File $name',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              FileKindTile(kind: kind, size: 48),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                    if (size > 0)
                      Text(
                        formatBytes(size),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: ExpressiveButton(
              key: const ValueKey<String>('voice-file-save'),
              label: _saving ? 'Saving…' : 'Save',
              icon: Icons.download_rounded,
              tonal: true,
              dense: true,
              onTap: () => unawaited(_save()),
            ),
          ),
        ],
      ),
    );
  }
}
