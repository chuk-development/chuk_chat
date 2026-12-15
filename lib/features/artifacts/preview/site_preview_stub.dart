import 'package:flutter/material.dart';

import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';

/// External sites cannot be inspected through a cross-origin browser iframe.
/// The toolbar only offers this action on native desktop.
class SitePreview extends StatelessWidget {
  const SitePreview({
    super.key,
    required this.chatId,
    required this.request,
    this.onNavigate,
    this.restoredUrl,
    required this.onClose,
  });
  final String chatId;
  final PreviewOpen? request;
  final ValueChanged<Uri>? onNavigate;
  final Uri? restoredUrl;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) =>
      Center(child: CloseButton(onPressed: onClose));
}
