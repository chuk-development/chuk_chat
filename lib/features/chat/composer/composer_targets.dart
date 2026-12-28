/// The targets of the composer's action row, and the panel they open.
///
/// ```
/// ( + ) ( icon  Standard  Low v )                 ( mic ) ( send )
/// ```
///
/// Chats, Sidekicks and groups draw the same row (CHAT-448). Only the pill
/// says something different: a chat names its model, a Sidekick or a group
/// names itself. Each of them opens one panel over the composer, as wide as
/// the composer, so no menu of the composer has its own look.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/features/chat/composer/composer_metrics.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/widgets/anchored_menu.dart';

/// Builds the pill of the action row. [frame] is the composer box its panel
/// opens above.
typedef ComposerPillBuilder = Widget Function(
  BuildContext context,
  GlobalKey frame,
);

/// Room between the edge of a composer panel and what is in it.
const double kComposerPanelInset = 8;

/// The quiet fill of a composer target: one step up from the box it is in.
Color composerTargetFill(ThemeData theme) =>
    theme.colorScheme.onSurface.withValues(alpha: 0.07);

/// The tap area of a composer target. A finger gets 48 dp: the area reaches
/// [ComposerMetrics.tapSlop] past the painted shape at the top and at the
/// bottom, and the ink stays inside the shape. The composer box takes the
/// slop out of its own padding, so nothing moves.
class _ComposerTap extends StatelessWidget {
  const _ComposerTap({
    required this.color,
    required this.shape,
    required this.child,
    this.onTap,
    this.onLongPress,
  });

  final Color color;
  final OutlinedBorder shape;
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final double slop = ComposerMetrics.tapSlop;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        customBorder: _SlopBorder(shape, slop),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: slop),
          child: Ink(
            decoration: ShapeDecoration(color: color, shape: shape),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// [shape] drawn [slop] inside the top and the bottom of its box: the ink of
/// a target whose tap area is higher than its paint.
class _SlopBorder extends ShapeBorder {
  const _SlopBorder(this.shape, this.slop);

  final ShapeBorder shape;
  final double slop;

  Rect _paint(Rect rect) =>
      Rect.fromLTRB(rect.left, rect.top + slop, rect.right, rect.bottom - slop);

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      shape.getInnerPath(_paint(rect), textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      shape.getOuterPath(_paint(rect), textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => _SlopBorder(shape.scale(t), slop * t);
}

/// A round target with one glyph: plus, microphone, stop, full screen.
class ComposerIconTarget extends StatelessWidget {
  const ComposerIconTarget({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.semanticsId,
    this.color,
    this.filled = false,
    this.iconSize = 22,
    this.size = ComposerMetrics.targetSize,
  });

  final IconData icon;

  /// What a screen reader says.
  final String label;
  final VoidCallback? onTap;
  final String? semanticsId;

  /// The glyph. Null is the theme's icon colour. With [filled] the fill
  /// takes a tint of it.
  final Color? color;

  /// Draws the quiet fill behind the glyph.
  final bool filled;
  final double iconSize;
  final double size;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color? tint = color;
    return Semantics(
      identifier: semanticsId,
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: _ComposerTap(
        color: !filled
            ? Colors.transparent
            : tint?.withValues(alpha: 0.15) ?? composerTargetFill(theme),
        shape: const CircleBorder(),
        onTap: onTap,
        child: SizedBox.square(
          dimension: size,
          child: Center(
            child: AppIcon(
              icon,
              size: iconSize,
              color: tint ?? theme.resolvedIconColor,
            ),
          ),
        ),
      ),
    );
  }
}

/// The pill of the action row: a glyph or a face, a name, a quiet detail
/// and the arrow that says "this opens something".
class ComposerPill extends StatelessWidget {
  const ComposerPill({
    super.key,
    required this.leading,
    required this.label,
    required this.onTap,
    this.detail,
    this.semanticsLabel,
    this.semanticsId,
    this.onLongPress,
    this.height = ComposerMetrics.targetSize,
    this.leadingInset = 11,
    this.maxLabelWidth = 200,
  });

  final Widget leading;
  final String label;

  /// Said after the label in the quiet colour ("Low").
  final String? detail;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? semanticsLabel;
  final String? semanticsId;
  final double height;

  /// Room before [leading]. A round face sits closer to the round end.
  final double leadingInset;
  final double maxLabelWidth;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color fg = theme.resolvedIconColor;
    final String? detail = this.detail;
    return Semantics(
      identifier: semanticsId,
      button: true,
      label: semanticsLabel ?? label,
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: _ComposerTap(
        color: composerTargetFill(theme),
        shape: const StadiumBorder(),
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: EdgeInsetsDirectional.only(start: leadingInset, end: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                leading,
                const SizedBox(width: 7),
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxLabelWidth),
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                ),
                if (detail != null) ...<Widget>[
                  const SizedBox(width: 6),
                  Text(
                    detail,
                    maxLines: 1,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.m3.onSurfaceVariant,
                      fontWeight: FontWeight.w400,
                      letterSpacing: 0,
                    ),
                  ),
                ],
                const SizedBox(width: 3),
                AppIcon(
                  Icons.keyboard_arrow_down,
                  size: 16,
                  color: theme.m3.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens [panel] right above the composer box [frame], at its width and with
/// its corner. The keyboard stays as it is. Without a laid-out [frame] the
/// panel hangs at [context].
Future<T?> showComposerPanel<T>(
  BuildContext context, {
  required GlobalKey frame,
  required Widget panel,
}) {
  final RenderObject? box = frame.currentContext?.findRenderObject();
  final bool laidOut = box is RenderBox && box.hasSize;
  final double width = laidOut
      ? box.size.width
      : MediaQuery.sizeOf(context).width - 16;
  return showAnchoredMenu<T>(
    context,
    panel: panel,
    anchorPoint: laidOut ? box.localToGlobal(Offset.zero) : null,
    preferAbove: true,
    alignRight: false,
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    minWidth: width,
    maxWidth: width,
    borderRadius: kRadiusXxl,
  );
}

/// The inside of a composer panel: [children] stacked, scrolling when the
/// room above the composer is short.
class ComposerPanelBody extends StatelessWidget {
  const ComposerPanelBody({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    primary: false,
    padding: const EdgeInsets.symmetric(vertical: kComposerPanelInset),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

/// One row of a composer panel: a glyph, a logo or a face, the label, a
/// quiet second line, and what stands at its end. The model menu, the attach
/// panel and the Sidekick panel all stack this row, so their glyphs and
/// labels stand on the same two lines.
class ComposerPanelRow extends StatelessWidget {
  const ComposerPanelRow({
    super.key,
    required this.leading,
    required this.label,
    required this.onTap,
    this.detail,
    this.trailing,
    this.selected = false,
    this.enabled = true,
  });

  /// Drawn in a 20 px slot; a face may be larger and stays centred on it.
  final Widget leading;
  final String label;
  final String? detail;
  final Widget? trailing;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  /// 40 under a pointer, 52 under a finger.
  static double get height => MobileLayout.isTouchPlatform ? 52 : 40;

  /// What the second line adds to a row under a pointer; a touch row has
  /// the room already.
  static double get detailHeight => MobileLayout.isTouchPlatform ? 0 : 10;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color fg =
        (selected ? theme.m3.onSelection : theme.colorScheme.onSurface)
            .withValues(alpha: enabled ? 1 : 0.38);
    final String? detail = this.detail;
    final bool two = detail != null && detail.isNotEmpty;
    return Semantics(
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: kComposerPanelInset),
        child: StateSurface(
          borderRadius: BorderRadius.circular(
            innerRadius(kRadiusXxl, kComposerPanelInset),
          ),
          selected: selected,
          selectedColor: theme.m3.selection,
          enabled: enabled,
          onTap: enabled ? onTap : null,
          minHeight: height + (two ? detailHeight : 0),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: <Widget>[
              SizedBox.square(
                dimension: 20,
                child: OverflowBox(maxWidth: 32, maxHeight: 32, child: leading),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          (MobileLayout.isTouchPlatform
                                  ? theme.textTheme.bodyLarge
                                  : theme.textTheme.bodyMedium)
                              ?.copyWith(
                                color: fg,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.1,
                                height: 1.25,
                              ),
                    ),
                    if (two)
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: fg.withValues(alpha: 0.72),
                          height: 1.25,
                        ),
                      ),
                  ],
                ),
              ),
              if (selected) ...<Widget>[
                const SizedBox(width: 8),
                HugeIcon(HugeIcons.tickBold, color: fg, size: 19),
              ],
              if (trailing case final Widget end) ...<Widget>[
                const SizedBox(width: 8),
                end,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The line between two parts of a composer panel.
class ComposerPanelDivider extends StatelessWidget {
  const ComposerPanelDivider({super.key});

  /// The height it takes.
  static const double extent = 13;

  @override
  Widget build(BuildContext context) => Divider(
    height: extent,
    thickness: 1,
    indent: 20,
    endIndent: 20,
    color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08),
  );
}
