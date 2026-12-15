import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/features/agents/desktop/desktop_dialog.dart';
import 'package:chuk_chat/features/agents/desktop/desktop_metrics.dart';

/// A short form in the agent creation flow. The computer list scrolls within
/// the available height, while the name field uses its intrinsic height.
class AgentSetupDialog extends StatelessWidget {
  const AgentSetupDialog({
    super.key,
    required this.title,
    required this.subtitle,
    required this.submitLabel,
    required this.onSubmit,
    required this.child,
    this.submitKey,
    this.scrollable = false,
  });

  final String title;
  final String subtitle;
  final String submitLabel;
  final VoidCallback onSubmit;
  final Widget child;
  final Key? submitKey;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextTheme text = theme.textTheme;
    // A desktop window gets the desktop dialog (docs/DESIGN.md §14.6): the
    // same surface, sized for a mouse — a smaller title, a 44 px field and
    // 36 px buttons. The phone keeps its thumb-sized one.
    final bool desk = isAgentsDesktop(context);
    return Dialog(
      backgroundColor: scheme.surfaceContainerHigh,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
          desk ? kDeskDialogRadius : kRadiusDialog,
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: desk
              ? const EdgeInsets.fromLTRB(22, 20, 22, 18)
              : const EdgeInsets.fromLTRB(24, 24, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                title,
                style: desk
                    ? text.titleLarge?.copyWith(fontWeight: FontWeight.w700)
                    : text.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                      ),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                style: text.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              SizedBox(height: scrollable ? 16 : 18),
              if (scrollable)
                Flexible(child: SingleChildScrollView(child: child))
              else
                child,
              SizedBox(height: scrollable ? 18 : 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  ExpressiveButton(
                    label: 'Cancel',
                    color: scheme.surfaceContainerHighest,
                    onColor: scheme.onSurfaceVariant,
                    dense: desk,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 10),
                  ExpressiveButton(
                    key: submitKey,
                    label: submitLabel,
                    dense: desk,
                    onTap: onSubmit,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
