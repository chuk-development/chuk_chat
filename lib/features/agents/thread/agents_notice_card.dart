// lib/features/agents/thread/agents_notice_card.dart
import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/icons/huge_icon.dart';

/// Shared surface card for Agents notices and banners (budget refusal, host
/// update banner, save-login offer).
///
/// Renders the standard `surfaceContainerHigh` rounded container with a
/// 36×36 `secondaryContainer` icon badge, title, optional detail copy, and
/// optional action buttons wrapped below.
class AgentsNoticeCard extends StatelessWidget {
  const AgentsNoticeCard({
    super.key,
    required this.icon,
    required this.title,
    this.cardKey,
    this.titleKey,
    this.detail,
    this.detailKey,
    this.detailMaxLines,
    this.liveRegion = false,
    this.actions = const <Widget>[],
  });

  final HugeIconData icon;
  final String title;
  final Key? cardKey;
  final Key? titleKey;
  final String? detail;
  final Key? detailKey;
  final int? detailMaxLines;
  final bool liveRegion;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final String? detailText = detail;
    final bool hasDetail = detailText != null && detailText.isNotEmpty;

    return Semantics(
      container: true,
      liveRegion: liveRegion,
      child: Container(
        key: cardKey,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: HugeIcon(
                    icon,
                    size: 20,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        title,
                        key: titleKey,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (hasDetail) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(
                          detailText,
                          key: detailKey,
                          maxLines: detailMaxLines,
                          overflow: detailMaxLines == null
                              ? null
                              : TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (actions.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: actions),
            ],
          ],
        ),
      ),
    );
  }
}
