import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../tokens.dart';

/// A lucide icon with a given stroke width.
///
/// The lucide font ships fixed strokes (0.5 steps: 1.5 = Lucide300,
/// 2.0 = Lucide400, 2.5 = Lucide500). The web uses 1.6, 1.75 and 2.25 too.
/// For those, the thinner weight is drawn on top of the thicker weight at
/// partial opacity, which gives the same ink coverage as the stroke between.
class Ico extends StatelessWidget {
  const Ico(
    this.icon, {
    super.key,
    this.size = 16,
    this.stroke = 1.75,
    this.color,
  });

  final IconData icon;
  final double size;
  final double stroke;
  final Color? color;

  static const _families = [
    'Lucide100',
    'Lucide200',
    'Lucide300',
    'Lucide400',
    'Lucide500',
    'Lucide600',
  ];

  /// One glyph of the font with the given stroke (a multiple of 0.5).
  Widget _glyph(double s, Color c) => Text(
    String.fromCharCode(icon.codePoint),
    textScaler: TextScaler.noScaling,
    style: TextStyle(
      inherit: false,
      color: c,
      fontSize: size,
      height: 1,
      fontFamily: _families[(s * 2).round().clamp(1, 6) - 1],
      package: 'lucide_icons_flutter',
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c =
        color ??
        DefaultTextStyle.of(context).style.color ??
        context.pal.foreground;
    final lo = (stroke * 2).floorToDouble() / 2;
    final hi = lo + 0.5;
    final t = (stroke - lo) / 0.5;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (t >= 0.01) _glyph(hi, c.withValues(alpha: c.a * t)),
          _glyph(lo, c),
        ],
      ),
    );
  }
}

/// Hover state for a box (no ripple, no Material).
class Hover extends StatefulWidget {
  const Hover({
    super.key,
    required this.builder,
    this.onTap,
    this.cursor = SystemMouseCursors.basic,
  });

  final Widget Function(BuildContext context, bool hovered) builder;
  final VoidCallback? onTap;
  final MouseCursor cursor;

  @override
  State<Hover> createState() => _HoverState();
}

class _HoverState extends State<Hover> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: widget.cursor,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: widget.builder(context, _hover),
      ),
    );
  }
}

/// shadcn tooltip around a control.
class Tip extends StatelessWidget {
  const Tip({super.key, required this.label, required this.child});

  final String? label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (label == null) return child;
    final pal = context.pal;
    return ShadTooltip(
      waitDuration: const Duration(milliseconds: 400),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: ShadDecoration(
        color: pal.primary,
        border: ShadBorder.all(
          radius: BorderRadius.circular(6),
          width: 0,
          color: pal.primary,
        ),
      ),
      builder: (_) => Text(label!, style: xs(color: pal.primaryForeground)),
      child: child,
    );
  }
}

/// Ghost icon button: the icon sits centered in a square box.
class IconBtn extends StatelessWidget {
  const IconBtn(
    this.icon, {
    super.key,
    this.label,
    this.size = 28,
    this.iconSize = 16,
    this.stroke = 1.75,
    this.active = false,
    this.onTap,
    this.color,
  });

  final IconData icon;
  final String? label;
  final double size;
  final double iconSize;
  final double stroke;
  final bool active;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Tip(
      label: label,
      child: Hover(
        onTap: onTap ?? () {},
        builder: (context, hovered) => Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active || hovered ? pal.accent : null,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Ico(
            icon,
            size: iconSize,
            stroke: stroke,
            color: color ?? pal.foreground,
          ),
        ),
      ),
    );
  }
}

const _personColors = {
  'AB': Color(0xFF0F766E),
  'JK': Color(0xFF57534E),
  'DU': Color(0xFF3F3F46),
};

/// A 2px ring in the background color around an avatar (outside the box).
BoxDecoration _ringed(BoxDecoration d, Pal pal, bool ring) => ring
    ? d.copyWith(boxShadow: [BoxShadow(color: pal.background, spreadRadius: 2)])
    : d;

/// Round avatar with initials (neutral, non-AI).
class PersonAvatar extends StatelessWidget {
  const PersonAvatar(
    this.initials, {
    super.key,
    this.size = 28,
    this.ring = false,
  });

  final String initials;
  final double size;
  final bool ring;

  @override
  Widget build(BuildContext context) {
    final fontSize = (size * 0.39).roundToDouble();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: _ringed(
        BoxDecoration(
          color: _personColors[initials] ?? const Color(0xFF52525B),
          shape: BoxShape.circle,
        ),
        context.pal,
        ring,
      ),
      child: Text(
        initials,
        style: ts(
          fontSize,
          lh: fontSize * 1.5,
          weight: 500,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}

/// The AI has no own color: muted background, foreground Sparkles.
class AiAvatar extends StatelessWidget {
  const AiAvatar({
    super.key,
    this.size = 28,
    this.iconSize = 14,
    this.ring = false,
  });

  final double size;
  final double iconSize;
  final bool ring;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: _ringed(
        BoxDecoration(
          color: pal.muted,
          shape: BoxShape.circle,
          border: Border.all(color: pal.border),
        ),
        pal,
        ring,
      ),
      child: Ico(LucideIcons.sparkles, size: iconSize, color: pal.foreground),
    );
  }
}

/// 1px line in the border color.
class VLine extends StatelessWidget {
  const VLine({super.key, required this.height, this.margin = 0});

  final double height;
  final double margin;

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: height,
    margin: EdgeInsets.symmetric(horizontal: margin),
    color: context.pal.border,
  );
}

/// shadcn Button (default = primary, or outline). Height and padding as in
/// the web classes; text 13px medium.
class Btn extends StatelessWidget {
  const Btn(
    this.label, {
    super.key,
    this.outline = false,
    this.height = 32,
    this.padX = 12,
    this.icon,
    this.onTap,
    this.expand = false,
    this.fontSize = 13,
  });

  final String label;
  final bool outline;
  final double height;
  final double padX;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool expand;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final fg = outline ? pal.foreground : pal.primaryForeground;
    final bg = outline ? pal.outlineBg : pal.primary;
    final hoverBg = outline ? pal.accent : pal.primary.withValues(alpha: 0.9);
    return ShadButton.raw(
      variant: outline ? ShadButtonVariant.outline : ShadButtonVariant.primary,
      onPressed: onTap ?? () {},
      // The outline border is drawn outside the button height.
      height: outline ? height - 2 : height,
      width: expand ? double.infinity : null,
      padding: EdgeInsets.symmetric(horizontal: padX),
      gap: 6,
      backgroundColor: bg,
      hoverBackgroundColor: hoverBg,
      pressedBackgroundColor: hoverBg,
      foregroundColor: fg,
      hoverForegroundColor: fg,
      shadows: outline ? kShadowXs : const [],
      decoration: ShadDecoration(
        border: outline
            ? ShadBorder.all(
                color: pal.border,
                radius: BorderRadius.circular(8),
                width: 1,
              )
            : ShadBorder.all(
                radius: BorderRadius.circular(8),
                width: 0,
                color: const Color(0x00000000),
              ),
        disableSecondaryBorder: true,
      ),
      leading: icon == null ? null : Ico(icon!, size: 16, color: fg),
      textStyle: ts(fontSize, lh: 20, weight: 500, color: fg),
      child: Text(label),
    );
  }
}

/// Chrome snaps a box that a flex row centers at y.5 to the next pixel; Flutter
/// paints it on the half pixel (blurred 1px borders). Bars with an odd content
/// height (1px border) and even-sized controls use this to match the web.
Widget halfPixelDown(Widget child) =>
    Transform.translate(offset: const Offset(0, 0.5), child: child);
