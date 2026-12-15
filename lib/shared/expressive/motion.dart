/// Material 3 Expressive motion: the springs, the press-and-morph surface and
/// the buttons built on it.
///
/// One rule drives the whole language: a tappable surface SPRINGS (scale) and
/// MORPHS (shape) while it is held, and it comes back on a spring, not on a
/// curve. [MorphTap] is that surface; every expressive button in the app wraps
/// it, so a press feels the same everywhere.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/icons/icon_map.dart';

import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/expressive/loading_indicator.dart';
import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart' as mui show Springs;

/// The bouncy spatial spring used for press and selection feedback.
/// The curve for widgets that cannot take a spring.
///
/// [AnimatedContainer], [AnimatedOpacity] and friends interpolate along a
/// [Curve]; they have no place to put a [SpringSimulation]. Left without a
/// `curve:` they run on [Curves.linear], which reads as mechanical next to the
/// spring everything else uses. This is M3's emphasized-decelerate shape: it
/// leaves fast and settles slowly, which is the half of a spring the eye
/// actually reads.
const Cubic kExpressiveDecelerate = Cubic(0.05, 0.7, 0.1, 1.0);

/// The matching duration. Long enough to be seen, short enough not to be
/// waited for.
const Duration kExpressiveShort = Duration(milliseconds: 180);

// The official Material 3 Expressive motion scheme. The values come from
// `Springs` in package:material_ui (the Flutter port of the Compose
// `MotionTokens`), so they follow Google's tokens when the package updates.
// Spatial springs (position, size, shape) may overshoot; effect springs
// (colour, opacity) never do (damping ratio 1).

/// Expressive spatial fast (stiffness 800, ratio 0.6): a press, a thumb, a chip.
const SpringDescription kM3eSpatialFast = mui.Springs.expressiveFastSpatial;

/// Expressive spatial default (380, 0.8): menus, sheets, cards, FAB menu items.
const SpringDescription kM3eSpatialDefault =
    mui.Springs.expressiveDefaultSpatial;

/// Expressive spatial slow (200, 0.8): full-screen and large-container moves.
const SpringDescription kM3eSpatialSlow = mui.Springs.expressiveSlowSpatial;

/// Effects fast (3800, 1): colour and opacity of small parts.
const SpringDescription kM3eEffectsFast = mui.Springs.expressiveFastEffects;

/// Effects default (1600, 1).
const SpringDescription kM3eEffectsDefault =
    mui.Springs.expressiveDefaultEffects;

/// Effects slow (800, 1).
const SpringDescription kM3eEffectsSlow = mui.Springs.expressiveSlowEffects;

/// A [Curve] that follows a spring from 0 to 1, for APIs that only take a
/// curve (route transitions, implicit animations, a repeating controller).
///
/// The spring runs over the first `1 - hold` of the curve and is then held
/// at 1. An under-damped spatial spring overshoots past 1 on the way, the
/// way the real spring would; an effects spring never does.
class SpringCurve extends Curve {
  SpringCurve(SpringDescription spring, {this.hold = 0})
    : assert(hold >= 0 && hold < 1),
      _sim = SpringSimulation(spring, 0, 1, 0),
      _settle = _settleTime(spring);

  /// Fraction of the curve at the end that stays at 1.
  final double hold;

  final SpringSimulation _sim;
  final double _settle;

  static double _settleTime(SpringDescription spring) {
    final SpringSimulation sim = SpringSimulation(spring, 0, 1, 0);
    double t = 0;
    while (t < 5 && !sim.isDone(t)) {
      t += 0.005;
    }
    return t <= 0 ? 1 : t;
  }

  @override
  double transformInternal(double t) {
    final double moveEnd = 1 - hold;
    if (t >= moveEnd) return 1;
    return _sim.x(t / moveEnd * _settle);
  }
}

/// How long a [SpringCurve] of [spring] needs to settle, for a route or an
/// implicit animation that asks for a duration.
Duration springSettleDuration(SpringDescription spring) {
  final SpringSimulation sim = SpringSimulation(spring, 0, 1, 0);
  double t = 0;
  while (t < 5 && !sim.isDone(t)) {
    t += 0.005;
  }
  return Duration(microseconds: (t * 1e6).round());
}

/// The spring for press and selection feedback: M3E spatial fast.
const SpringDescription kSpatialSpring = kM3eSpatialFast;

/// The spring for small effects (icons, indicators): M3E effects fast.
const SpringDescription kEffectSpring = kM3eEffectsFast;

/// A surface that springs and morphs on press. Wrap ANY tappable element.
class MorphTap extends StatefulWidget {
  const MorphTap({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.color,
    this.pressedColor,
    this.shape = const StadiumBorder(),
    this.pressedOutline,
    this.pressedOutlineWidth = 1.5,
    this.padding = EdgeInsets.zero,
    this.pressedScale = 0.93,
    this.instant = false,
    this.hitPadding = EdgeInsets.zero,
  }) : assert(
         hitPadding == EdgeInsets.zero || instant,
         'hitPadding is the area the Listener covers; only instant taps use it',
       );

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;

  /// The colour the surface fades toward while held. Null keeps [color].
  final Color? pressedColor;
  final ShapeBorder shape;

  /// An outline drawn in the current shape while the surface is held. A
  /// surface with no fill of its own needs it: without it a press on such a
  /// surface shows nothing but a scale, and the user cannot see which shape
  /// the target is about to take. It fades in with the press and out with it.
  final Color? pressedOutline;
  final double pressedOutlineWidth;
  final EdgeInsetsGeometry padding;
  final double pressedScale;

  /// Commit the tap on pointer DOWN instead of on a recognised tap.
  ///
  /// An [InkWell] hands its tap to the gesture arena, and the arena gives the
  /// gesture to the scroll view the moment the finger travels a few pixels.
  /// On a segment inside a scrolling page that reads as a control that does
  /// nothing: the press shows, the selection never happens. A control whose
  /// whole job is to switch — the navigation pill, the filter pill — cannot
  /// afford that, so it takes the press itself, from a [Listener], and no
  /// arena can take it back. There is no ink splash in this mode; the spring
  /// and the fill that lands at once are the feedback.
  ///
  /// One physical press calls [onTap] exactly once, whether it ends as a tap,
  /// a drag or a cancel. The screen-reader tap is a semantics action, not a
  /// pointer, so it does not go through the [Listener] and cannot double up.
  final bool instant;

  /// Transparent room around the surface that still takes the press. Only an
  /// [instant] tap has it, because only there does the whole box hit-test.
  /// It lets a capsule paint smaller than the target a finger has to hit.
  final EdgeInsets hitPadding;

  @override
  State<MorphTap> createState() => _MorphTapState();
}

class _MorphTapState extends State<MorphTap>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );

  /// Reduced motion: the press still happens, it just does not travel.
  bool _reducedMotion = false;

  /// The pointer that owns the press in [MorphTap.instant] mode. A second
  /// finger landing on the same segment is not a second selection.
  int? _pointer;

  void _instantDown(PointerDownEvent event) {
    if (_pointer != null) {
      return;
    }
    _pointer = event.pointer;
    _press(true);
    // The selection is committed here, before any arena can claim the
    // gesture. Nothing later in this pointer's life calls it again.
    widget.onTap?.call();
  }

  void _instantRelease(PointerEvent event) {
    if (_pointer != event.pointer) {
      return;
    }
    _pointer = null;
    _press(false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (_reducedMotion && _c.isAnimating) {
      _c.stop();
      _c.value = _c.value >= 0.5 ? 1 : 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _press(bool down) {
    if (_reducedMotion) {
      _c.value = down ? 1 : 0;
      return;
    }
    if (down) {
      _c.animateTo(
        1,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
      );
    } else {
      _c.animateWith(SpringSimulation(kSpatialSpring, _c.value, 0, 0));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (BuildContext context, Widget? _) {
        final double t = _c.value.clamp(0.0, 1.0);
        // The press keeps the shape and only scales. A press that squared
        // the corners off read as a square flash on a round target.
        final ShapeBorder shape = widget.shape;
        final double scale = 1 - (1 - widget.pressedScale) * t;
        final Color resting = widget.color ?? Colors.transparent;
        final Color fill = widget.pressedColor == null
            ? resting
            : Color.lerp(resting, widget.pressedColor, t)!;
        Widget surface = PhysicalShape(
          clipper: ShapeBorderClipper(shape: shape),
          color: fill,
          elevation: 0,
          shadowColor: Colors.transparent,
          child: widget.instant
              // No ink well: its tap is exactly what this mode replaces, and
              // an arena that cannot claim the gesture cannot splash either.
              ? Padding(padding: widget.padding, child: widget.child)
              : Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    customBorder: shape,
                    onTap: widget.onTap,
                    onLongPress: widget.onLongPress,
                    onHighlightChanged: _press,
                    child: Padding(
                      padding: widget.padding,
                      child: widget.child,
                    ),
                  ),
                ),
        );
        final Color? outline = widget.pressedOutline;
        if (outline != null && t > 0) {
          surface = CustomPaint(
            foregroundPainter: _PressOutlinePainter(
              shape: shape,
              color: outline.withValues(alpha: outline.a * t),
              width: widget.pressedOutlineWidth,
            ),
            child: surface,
          );
        }
        if (widget.instant) {
          surface = Semantics(
            button: true,
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            child: Listener(
              // Opaque so the transparent hit padding takes the press too.
              behavior: HitTestBehavior.opaque,
              onPointerDown: _instantDown,
              onPointerUp: _instantRelease,
              onPointerCancel: _instantRelease,
              child: Padding(padding: widget.hitPadding, child: surface),
            ),
          );
        }
        return Transform.scale(scale: scale, child: surface);
      },
    );
  }
}

/// Draws [MorphTap.pressedOutline] along the shape the surface currently has.
///
/// The stroke straddles the path, so the path is taken from a rect deflated by
/// half the stroke: the outline then sits inside the surface and keeps the
/// capsule exactly as wide as the capsule a selection fills.
class _PressOutlinePainter extends CustomPainter {
  const _PressOutlinePainter({
    required this.shape,
    required this.color,
    required this.width,
  });

  final ShapeBorder shape;
  final Color color;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = (Offset.zero & size).deflate(width / 2);
    if (rect.isEmpty) {
      return;
    }
    canvas.drawPath(
      shape.getOuterPath(rect),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_PressOutlinePainter old) =>
      old.color != color || old.width != width || old.shape != shape;
}

/// A fully rounded button that springs and morphs on press.
class ExpressiveButton extends StatelessWidget {
  const ExpressiveButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.color,
    this.onColor,
    this.tonal = false,
    this.dense = false,
  });

  final IconData? icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  final Color? onColor;
  final bool tonal;

  /// The desktop size (docs/DESIGN.md §14.8): a 36 px button for a dialog
  /// under a mouse pointer instead of the 52 px thumb target.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color bg =
        color ?? (tonal ? scheme.secondaryContainer : scheme.primary);
    final Color fg =
        onColor ?? (tonal ? scheme.onSecondaryContainer : scheme.onPrimary);
    return MorphTap(
      onTap: onTap,
      color: bg,
      padding: dense
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 9)
          : const EdgeInsets.symmetric(horizontal: 26, vertical: 16),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            AppIcon(icon, color: fg, size: dense ? 16 : 20),
            SizedBox(width: dense ? 8 : 10),
          ],
          Text(
            label,
            style: TextStyle(
              color: fg,
              fontWeight: FontWeight.w700,
              fontSize: dense ? 14 : 15,
            ),
          ),
        ],
      ),
    );
  }
}

/// The expressive icon target: a soft squircle that squashes a touch more
/// square while held. Used for every round chip in the floating chrome.
///
/// [onTap] null renders the target disabled — dimmed glyph, no ink, no spring.
/// [parked] renders the same dimmed look but keeps the tap, so a feature that
/// does not exist yet can hold its place and say so when it is pressed. That is
/// how the voice-call button in the chat header is shown.
class ExpressiveIconButton extends StatelessWidget {
  const ExpressiveIconButton({
    super.key,
    this.icon,
    this.hugeIcon,
    required this.onTap,
    this.color,
    this.onColor,
    this.size = 48,
    this.width,
    this.tooltip,
    this.semanticsId,
    this.parked = false,
  });

  /// A Material glyph. Kept for the screens that have not been moved over yet;
  /// new code passes [hugeIcon].
  final IconData? icon;

  /// The app's own set (docs/DESIGN.md). Wins when both are given.
  final HugeIconData? hugeIcon;

  /// Null disables the button.
  final VoidCallback? onTap;
  final Color? color;
  final Color? onColor;
  final double size;

  /// The painted width. Null keeps the square target; a wider value makes the
  /// oval the home bar uses, and the oval then carries fully round ends so it
  /// reads as a shorter sibling of the pill beside it.
  final double? width;

  final String? tooltip;
  final String? semanticsId;

  /// A target for a feature that is not available yet: it looks disabled and it
  /// still calls [onTap], which is expected to explain why.
  final bool parked;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool enabled = onTap != null && !parked;
    final Color fill = color ?? scheme.surfaceContainerHighest;
    final Color glyph = onColor ?? scheme.onSurfaceVariant;
    final double boxWidth = width ?? size;
    final bool oval = boxWidth != size;
    Widget button = MorphTap(
      onTap: onTap,
      pressedScale: parked ? 0.98 : 0.93,
      // Half of the fill's OWN alpha. `withValues(alpha: 0.5)` sets it
      // outright, which turned a transparent target (the header's parked
      // call and screen) into a 50 % black square.
      color: enabled ? fill : fill.withValues(alpha: fill.a * 0.5),
      shape: oval
          ? const StadiumBorder()
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(size * 0.34),
            ),
      padding: EdgeInsets.symmetric(
        horizontal: (boxWidth - 22) / 2,
        vertical: (size - 22) / 2,
      ),
      child: hugeIcon != null
          ? HugeIcon(
              hugeIcon!,
              size: 22,
              color: enabled ? glyph : glyph.withValues(alpha: 0.38),
            )
          : AppIcon(
              icon,
              size: 22,
              color: enabled ? glyph : glyph.withValues(alpha: 0.38),
            ),
    );
    if (tooltip != null) {
      button = Tooltip(message: tooltip!, child: button);
    }
    return Semantics(
      identifier: semanticsId,
      button: true,
      enabled: enabled,
      label: tooltip,
      child: button,
    );
  }
}

/// The expressive loader: the official Material 3 Expressive loading
/// indicator ([M3LoadingIndicator]). Use it for short waits of unknown length
/// instead of a plain [CircularProgressIndicator].
class ExpressiveLoader extends StatelessWidget {
  const ExpressiveLoader({
    super.key,
    this.size = 48,
    this.color,
    this.contained = false,
  });

  final double size;
  final Color? color;
  final bool contained;

  @override
  Widget build(BuildContext context) =>
      M3LoadingIndicator(size: size, color: color, contained: contained);
}
