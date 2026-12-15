import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:chuk_chat/features/media/widgets/display_size_image.dart';
import 'package:chuk_chat/features/media/widgets/media_tab_action.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

/// Polished markdown image: full-width on mobile bubbles (capped at 540px wide
/// on large screens), preserves aspect ratio (max-height 320), rounded corners,
/// loading shimmer, broken-image fallback, tap → fullscreen viewer.
class MarkdownImage extends StatelessWidget {
  const MarkdownImage({super.key, required this.url, required this.alt});

  final String url;
  final String alt;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isNet = url.startsWith('http://') || url.startsWith('https://');

    // Decoded no larger than the frame below (540 x 320 at most, never
    // wider than the screen) at this screen's density; the fullscreen
    // viewer loads the full picture (CHAT-246).
    final image = isNet
        ? Image(
            image: DisplaySizeImage.forBox(
              NetworkImage(url),
              logicalWidth: math.min(540.0, MediaQuery.sizeOf(context).width),
              logicalHeight: 320,
              devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
            ),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _errorTile(colorScheme),
            loadingBuilder: (ctx, child, progress) {
              if (progress == null) return child;
              return AspectRatio(
                aspectRatio: 16 / 9,
                child: Container(
                  color: colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              );
            },
          )
        : Image.asset(
            url,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _errorTile(colorScheme),
          );

    final framed = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 540, maxHeight: 320),
      child: ClipRRect(borderRadius: BorderRadius.circular(12), child: image),
    );

    final tappable = InkWell(
      onTap: isNet ? () => _openFullscreen(context) : null,
      borderRadius: BorderRadius.circular(12),
      child: framed,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          imageWithTabAction(
            tappable,
            isNet
                ? mediaTabAction(context, url, image: true, title: alt)
                : null,
          ),
          if (alt.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 2),
              child: Text(
                alt,
                style: TextStyle(
                  fontSize: 11,
                  fontStyle: FontStyle.italic,
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }

  Widget _errorTile(ColorScheme colorScheme) {
    return Container(
      width: 220,
      height: 140,
      color: colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: AppIcon(
        Icons.broken_image_outlined,
        color: colorScheme.onSurfaceVariant,
        size: 36,
      ),
    );
  }

  void _openFullscreen(BuildContext context) {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: Colors.black.withValues(alpha: 0.92),
        pageBuilder: (_, _, _) => _NetworkImageViewer(url: url),
      ),
    );
  }
}

class _NetworkImageViewer extends StatelessWidget {
  const _NetworkImageViewer({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context).pop(),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          fit: StackFit.expand,
          children: [
            InteractiveViewer(
              minScale: 0.5,
              maxScale: 4,
              child: Center(
                child: Image.network(
                  url,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const AppIcon(
                    Icons.broken_image_outlined,
                    color: Colors.white70,
                    size: 64,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 16,
              right: 16,
              child: SafeArea(
                child: IconButton(
                  icon: const AppIcon(Icons.close, color: Colors.white),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
