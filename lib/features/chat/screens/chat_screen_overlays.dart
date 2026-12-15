// lib/features/chat/screens/chat_screen_overlays.dart
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/chat/widgets/chat_stats_row.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

/// Floating circular scroll-to-bottom button centered above the composer.
///
/// Subscribes to [visible] on its own so showing/hiding it during a scroll
/// never rebuilds the surrounding chat screen.
class ChatScrollToBottomButton extends StatelessWidget {
  const ChatScrollToBottomButton({
    super.key,
    required this.visible,
    required this.onTap,
    this.centerKey,
  });

  final ValueListenable<bool> visible;
  final VoidCallback onTap;
  final Key? centerKey;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: visible,
      builder: (BuildContext context, bool isVisible, _) {
        if (!isVisible) return const SizedBox.shrink();
        final ThemeData theme = Theme.of(context);
        return Center(
          key: centerKey,
          child: Material(
            elevation: 4,
            shape: const CircleBorder(),
            color: theme.colorScheme.surfaceContainerHighest,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: AppIcon(
                  Icons.keyboard_arrow_down,
                  size: 24,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Shared composer footer: optional [ChatStatsRow] above the AI disclaimer.
class ChatDisclaimerFooter extends StatelessWidget {
  const ChatDisclaimerFooter({
    super.key,
    required this.showStats,
    required this.chatId,
    required this.modelId,
    required this.providerSlug,
    required this.textColor,
  });

  final bool showStats;
  final String? chatId;
  final String modelId;
  final String? providerSlug;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations? l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (showStats)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: ChatStatsRow(
              chatId: chatId,
              modelId: modelId,
              providerSlug: providerSlug,
            ),
          ),
        const SizedBox(height: 8),
        if (l10n != null)
          Text(
            l10n.aiDisclaimer,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: textColor.withValues(alpha: 0.7),
              fontSize: 11,
            ),
          ),
      ],
    );
  }
}
