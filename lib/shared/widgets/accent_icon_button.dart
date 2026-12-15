import 'package:flutter/material.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

/// A round, accent-filled icon button — one shared widget so the "new chat"
/// control looks identical wherever it appears (the mobile sidebar row and
/// the floating top bar). Icon only, no label.
///
/// [accent] defaults to the theme's primary colour; the glyph takes the
/// app's own icon colour via [ThemeDataIconColorX.accentButtonForeground], so
/// it matches every other icon on screen instead of flipping to flat black.
/// Callers only pass a colour when they have their own accent token.
class AccentIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;
  final String? semanticsId;

  /// Fill colour. Null → theme primary.
  final Color? accent;

  /// Outer diameter of the circle.
  final double diameter;

  /// Icon glyph size.
  final double iconSize;

  const AccentIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.semanticsId,
    this.accent,
    this.diameter = 42,
    this.iconSize = 22,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color fill = accent ?? theme.colorScheme.primary;
    final Color on = theme.accentButtonForeground(fill);
    final double pad = (diameter - iconSize) / 2;

    final Widget button = Material(
      color: fill,
      shape: const CircleBorder(),
      // No elevation: the button ends hard at its edge, no soft shadow
      // bleeding into the background around it.
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.all(pad),
          child: AppIcon(icon, size: iconSize, color: on),
        ),
      ),
    );

    return Semantics(
      identifier: semanticsId,
      button: true,
      child: Tooltip(message: tooltip, child: button),
    );
  }
}
