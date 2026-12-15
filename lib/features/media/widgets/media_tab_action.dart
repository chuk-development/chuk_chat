import 'package:flutter/widgets.dart';

import 'package:chuk_chat/features/artifacts/preview/media_link.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_scope.dart';

String openInTabLabel(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'de'
    ? 'In Tab öffnen'
    : 'Open in tab';

/// Keep the action in the originating thread even inside a link dialog.
/// A Markdown image can have a URL without a filename, unlike a bare link.
VoidCallback? mediaTabAction(
  BuildContext context,
  String href, {
  String? title,
  bool image = false,
}) {
  final open = WebPreviewScope.maybeOf(context)?.openMedia;
  if (open == null) return null;
  final uri = previewAddress(href);
  if (uri == null) return null;
  final kind = image ? MediaLink.image : MediaLink.fromUrl(uri);
  if (kind == null) return null;
  final label = title?.trim();
  return () {
    if (context.mounted) {
      open(
        uri,
        pdf: kind == MediaLink.pdf,
        title: label == null || label.isEmpty ? null : label,
      );
    }
  };
}

class OpenInTabButton extends StatelessWidget {
  const OpenInTabButton({super.key, required this.onTap, this.size = 32});

  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) => ExpressiveIconButton(
    hugeIcon: HugeIcons.arrowUpRight01,
    tooltip: openInTabLabel(context),
    size: size,
    onTap: onTap,
  );
}

/// A separate target keeps the image itself tappable for the full-screen
/// viewer. No extra layout or hit targets where the panel is unavailable.
Widget imageWithTabAction(Widget image, VoidCallback? open) {
  if (open == null) return image;
  return Stack(
    fit: StackFit.passthrough,
    children: [
      image,
      PositionedDirectional(
        top: 6,
        end: 6,
        child: OpenInTabButton(onTap: open),
      ),
    ],
  );
}
