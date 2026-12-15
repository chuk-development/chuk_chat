import 'package:flutter/material.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

/// Editing or replying to a message above the input.
class ComposerNotice extends StatelessWidget {
  const ComposerNotice({
    super.key,
    required this.icon,
    required this.label,
    required this.actionLabel,
    required this.onAction,
  });
  final IconData icon;
  final String label;
  final String actionLabel;
  final VoidCallback onAction;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final Color color = theme.colorScheme.primary.withValues(alpha: 0.75);

    return Padding(
      padding: const EdgeInsets.only(bottom: 4, right: 6),
      child: Row(
        children: [
          AppIcon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: onAction,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                actionLabel,
                style: TextStyle(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
