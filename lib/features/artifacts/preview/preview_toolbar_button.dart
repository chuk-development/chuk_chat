import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/icons/element_inspect_icon.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';

/// Shared controls for the browser and the artifact workspace. Keep the
/// outline of an active tool recognizable while its highlight is on the page.
class PreviewToolbarButton extends StatelessWidget {
  const PreviewToolbarButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    this.icon,
    this.label,
    this.inspect = false,
    this.selected = false,
    this.busy = false,
  }) : assert(icon != null || label != null || inspect);

  final String tooltip;
  final VoidCallback? onPressed;
  final HugeIconData? icon;
  final String? label;
  final bool inspect;
  final bool selected;
  final bool busy;

  static double extent(BuildContext context) =>
      switch (Theme.of(context).platform) {
        TargetPlatform.iOS || TargetPlatform.android => 44,
        _ => 34,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onPressed != null && !busy;
    final dark = theme.brightness == Brightness.dark;
    final size = extent(context);
    final color = selected
        ? (dark ? const Color(0xFF93C5FD) : const Color(0xFF175EAE))
        : theme.resolvedIconColor.withValues(
            alpha: enabled || busy ? .84 : .34,
          );
    final text = label;
    final symbol = icon;
    final glyph = busy
        ? SizedBox.square(
            dimension: 15,
            child: CircularProgressIndicator(strokeWidth: 1.6, color: color),
          )
        : inspect
        ? ElementInspectIcon(color: color, size: 18)
        : symbol != null
        ? HugeIcon(symbol, color: color, size: 19)
        : null;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      child: Tooltip(
        message: tooltip,
        preferBelow: false,
        waitDuration: const Duration(milliseconds: 550),
        child: StateSurface(
          borderRadius: BorderRadius.circular(7),
          selected: selected,
          selectedColor: const Color(0xFF449AFF)
              .withValues(alpha: dark ? .19 : .13),
          onTap: enabled ? onPressed : null,
          child: Container(
            height: size,
            constraints: BoxConstraints(minWidth: size),
            padding: EdgeInsets.symmetric(horizontal: text == null ? 0 : 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ?glyph,
                if (text != null) ...[
                  if (glyph != null) const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
