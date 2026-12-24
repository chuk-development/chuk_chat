// lib/features/media/widgets/encrypted_image_widget.dart
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/media/services/image_display_loader.dart';
import 'package:chuk_chat/features/media/services/image_storage_service.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

/// Widget that downloads, decrypts, and displays an encrypted image from storage.
///
/// It loads the picture in the size it is laid out at (CHAT-236): a display
/// copy of [ImageDisplayLoader], sharp at the box times the device pixel
/// ratio, not the full picture decoded for a grid cell.
class EncryptedImageWidget extends StatefulWidget {
  const EncryptedImageWidget({
    super.key,
    required this.storagePath,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
  });

  final String storagePath;
  final BoxFit fit;
  final double? width;
  final double? height;

  @override
  State<EncryptedImageWidget> createState() => _EncryptedImageWidgetState();
}

class _EncryptedImageWidgetState extends State<EncryptedImageWidget> {
  Uint8List? _imageBytes;
  bool _isLoading = true;
  String? _error;
  bool _isDeleted = false;
  StreamSubscription<String>? _deletionSubscription;

  /// The size the bytes were requested for (device pixels), or null before
  /// the first layout.
  ImageDisplaySize? _requested;
  Size? _requestedBox;

  @override
  void initState() {
    super.initState();
    _listenForDeletion();
  }

  @override
  void dispose() {
    _deletionSubscription?.cancel();
    super.dispose();
  }

  void _listenForDeletion() {
    _deletionSubscription = ImageStorageService.onImageDeleted.listen((
      deletedPath,
    ) {
      if (deletedPath == widget.storagePath && mounted) {
        setState(() {
          _imageBytes = null;
          _isDeleted = true;
          _isLoading = false;
          _error = null;
        });
      }
    });
  }

  @override
  void didUpdateWidget(EncryptedImageWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storagePath != widget.storagePath ||
        oldWidget.fit != widget.fit) {
      _isDeleted = false;
      _imageBytes = null;
      _error = null;
      _isLoading = true;
      _requested = null;
      _requestedBox = null;
    }
  }

  /// Picks up the box this widget is laid out in. The first time (or when
  /// the box changes) it takes the bytes from memory at once when they are
  /// there, otherwise it starts the load.
  void _ensureRequested(BoxConstraints constraints, double dpr) {
    final double w =
        widget.width ??
        (constraints.hasBoundedWidth ? constraints.maxWidth : 0);
    final double h =
        widget.height ??
        (constraints.hasBoundedHeight ? constraints.maxHeight : 0);
    final Size box = Size(w, h);
    if (_requestedBox == box) return;
    _requestedBox = box;
    // An unbounded box: the full picture, as before.
    final ImageDisplaySize size = w <= 0 || h <= 0
        ? const ImageDisplaySize.cover(1e9, 1e9)
        : (widget.fit == BoxFit.contain
              ? ImageDisplaySize.contain(w * dpr, h * dpr)
              : ImageDisplaySize.cover(w * dpr, h * dpr));
    _requested = size;
    if (_isDeleted) return;
    final Uint8List? ready = ImageDisplayLoader.peek(widget.storagePath, size);
    if (ready != null) {
      _imageBytes = ready;
      _isLoading = false;
      _error = null;
      return;
    }
    if (_imageBytes == null) _isLoading = true;
    unawaited(_loadImage(size));
  }

  Future<void> _loadImage(ImageDisplaySize size) async {
    // Skip loading if already marked as deleted
    if (_isDeleted) return;

    try {
      final bytes = await ImageDisplayLoader.load(
        widget.storagePath,
        size,
        onPreview: (Uint8List preview) {
          if (!mounted || !identical(_requested, size) || !_isLoading) return;
          setState(() {
            _imageBytes = preview;
            _isLoading = false;
          });
        },
      );
      if (mounted && identical(_requested, size)) {
        setState(() {
          _imageBytes = bytes;
          _isLoading = false;
        });
      }
    } catch (e, st) {
      logUserError(e, st, 'encrypted image');
      // A preview on screen stays rather than turning into an error.
      if (mounted && identical(_requested, size) && _imageBytes == null) {
        final Object cause = ImageStorageException.unwrap(e);
        final errorStr = e.toString().toLowerCase();
        // Check if the error indicates the image was deleted/not found
        final isNotFound =
            classifyError(cause).kind == UserErrorKind.notFound ||
            errorStr.contains('not found') ||
            errorStr.contains('404') ||
            errorStr.contains('does not exist') ||
            errorStr.contains('object not found');

        setState(() {
          _isDeleted = isNotFound;
          // Never the raw error on screen (CHAT-434).
          _error = isNotFound ? null : describeError(context, cause);
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final double dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        _ensureRequested(constraints, dpr);
        return _buildContent(context, dpr);
      },
    );
  }

  Widget _buildContent(BuildContext context, double dpr) {
    if (_isLoading) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: Center(
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation(
              Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
      );
    }

    // Show "Image deleted" placeholder when image was not found
    if (_isDeleted) {
      return Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.3),
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                Icons.image_not_supported_outlined,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                size: 32,
              ),
              const SizedBox(height: 8),
              Text(
                'Image deleted',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final String? error = _error;
    if (error != null) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                Icons.error_outline,
                color: Theme.of(context).colorScheme.error,
                size: 32,
              ),
              const SizedBox(height: 8),
              Tooltip(
                message: error,
                child: Text(
                  'Image did not load',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_imageBytes == null) {
      return SizedBox(width: widget.width, height: widget.height);
    }

    // A display copy is already at the drawn size. A full picture decodes
    // to the box's device pixels (width only, so BoxFit keeps the ratio).
    final Uint8List bytes = _imageBytes!;
    final bool copy = ImageDisplayLoader.isDisplayCopy(bytes);
    final double? boxWidth = widget.width ?? _requestedBox?.width;
    final int? cw = !copy && boxWidth != null && boxWidth > 0
        ? (boxWidth * dpr).round()
        : null;

    return Image.memory(
      bytes,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      cacheWidth: cw,
      gaplessPlayback: true,
    );
  }
}
