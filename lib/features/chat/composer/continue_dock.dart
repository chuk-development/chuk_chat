// lib/features/chat/composer/continue_dock.dart
//
// "Continue generating" above the composer field (deepseek-harness idea 108).
// Shown when the last turn ended on a transient failure and nothing else
// waits (`TurnContinuation.eligible`). One row in the look of the queue dock:
// what happened, and one Continue button.
import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

class ContinueDock extends StatelessWidget {
  const ContinueDock({
    super.key,
    required this.visible,
    required this.onContinue,
    this.trailingInset = 0,
  });

  final bool visible;
  final VoidCallback onContinue;

  /// Space kept free on the right, for a send button floating over the
  /// composer's top right corner (desktop).
  final double trailingInset;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final AppLocalizations l =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    return Padding(
      key: const ValueKey<String>('composer-continue-dock'),
      padding: EdgeInsets.only(bottom: 6, right: trailingInset),
      child: Container(
        padding: const EdgeInsets.only(left: 10, right: 4, top: 4, bottom: 4),
        constraints: const BoxConstraints(minHeight: 36),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(kRadiusMd),
        ),
        child: Row(
          children: <Widget>[
            AppIcon(
              Icons.error_outline,
              size: 16,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l.composerContinueLabel,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            ExpressiveButton(
              key: const ValueKey<String>('composer-continue-button'),
              label: l.composerContinueAction,
              icon: Icons.play_arrow_rounded,
              tonal: true,
              dense: true,
              onTap: onContinue,
            ),
          ],
        ),
      ),
    );
  }
}
