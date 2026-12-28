// lib/shared/widgets/quiet_scrollbar.dart
//
// The one scrollbar for content that pans inside a page: a wide table, a
// spreadsheet, a source file (docs/DESIGN.md, section 11).
//
// Why not Material's [Scrollbar]: it insets itself by the ambient
// `MediaQuery.padding`. That is right for a page, whose edge is the screen's
// edge. A table inside a chat still sees the phone's bottom safe area, so
// its bar moved up by that much, out of its own strip and across the text of
// the last row. On Android the idle thumb is also the theme's opaque
// highlight colour, a near-white line on a dark bubble.

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Whether [platform] is driven by a finger, not by a pointer that hovers.
bool isTouchScrollPlatform(TargetPlatform platform) =>
    platform == TargetPlatform.android ||
    platform == TargetPlatform.iOS ||
    platform == TargetPlatform.fuchsia;

/// A thin, low-contrast bar at the edge of the scroll view [child].
///
/// On touch it shows only while the content moves. With a mouse it also
/// shows while the pointer is over [child], and the thumb can be dragged.
class QuietScrollbar extends StatefulWidget {
  const QuietScrollbar({
    super.key,
    required this.controller,
    required this.child,
    this.axis = Axis.vertical,
    this.mainAxisMargin = 4,
  });

  /// Thickness of the thumb, on touch and with a mouse.
  static const double touchThickness = 2;
  static const double pointerThickness = 3;

  /// Gap between the thumb and the edge.
  static const double edgeGap = 1.5;

  /// How far from the edge a mouse can still grab the thumb. The thumb it
  /// sees stays [pointerThickness] thin.
  static const double pointerGrab = 10;

  /// Height of the strip a horizontal thumb needs under the content.
  static double laneOf(TargetPlatform platform) =>
      (isTouchScrollPlatform(platform) ? touchThickness : pointerThickness) +
      edgeGap * 2;

  /// The thumb: the quiet text colour, never white.
  static Color thumbColorOf(ColorScheme scheme) =>
      scheme.onSurfaceVariant.withValues(alpha: 0.4);

  final ScrollController controller;
  final Widget child;

  /// The axis this bar is for. Scroll views on the other axis inside
  /// [child] do not move it.
  final Axis axis;

  /// Keeps the ends of the thumb clear of rounded corners.
  final double mainAxisMargin;

  @override
  State<QuietScrollbar> createState() => _QuietScrollbarState();
}

class _QuietScrollbarState extends State<QuietScrollbar> {
  bool _hovered = false;

  void _hover(bool value) {
    if (_hovered != value) setState(() => _hovered = value);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool touch = isTouchScrollPlatform(theme.platform);
    final double thickness = touch
        ? QuietScrollbar.touchThickness
        : QuietScrollbar.pointerThickness;
    return MouseRegion(
      opaque: false,
      onEnter: (_) => _hover(true),
      onExit: (_) => _hover(false),
      child: RawScrollbar(
        controller: widget.controller,
        notificationPredicate: (ScrollNotification n) =>
            n.metrics.axis == widget.axis,
        thumbVisibility: _hovered,
        interactive: !touch,
        thickness: touch
            ? thickness + QuietScrollbar.edgeGap
            : QuietScrollbar.pointerGrab,
        shape: _ThinThumb(axis: widget.axis, thickness: thickness),
        minThumbLength: 32,
        thumbColor: QuietScrollbar.thumbColorOf(theme.colorScheme),
        mainAxisMargin: widget.mainAxisMargin,
        // The content's own edge, not the screen's safe area.
        padding: EdgeInsets.zero,
        child: widget.child,
      ),
    );
  }
}

/// Draws a thin rounded thumb at the outer edge of the thumb's rectangle,
/// which is as deep as a mouse can grab it.
class _ThinThumb extends OutlinedBorder {
  const _ThinThumb({required this.axis, required this.thickness});

  final Axis axis;
  final double thickness;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    const double gap = QuietScrollbar.edgeGap;
    final Rect thumb = axis == Axis.horizontal
        ? Rect.fromLTRB(
            rect.left,
            rect.bottom - gap - thickness,
            rect.right,
            rect.bottom - gap,
          )
        : Rect.fromLTRB(
            rect.right - gap - thickness,
            rect.top,
            rect.right - gap,
            rect.bottom,
          );
    return Path()..addRRect(
      RRect.fromRectAndRadius(thumb, Radius.circular(thickness / 2)),
    );
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  OutlinedBorder copyWith({BorderSide? side}) => this;

  @override
  ShapeBorder scale(double t) => this;

  @override
  bool operator ==(Object other) =>
      other is _ThinThumb && other.axis == axis && other.thickness == thickness;

  @override
  int get hashCode => Object.hash(axis, thickness);
}

/// Content wider than its box: it pans sideways, with a [QuietScrollbar] in
/// a strip of its own under [child], and the right edge fades out while
/// there is more behind it.
class QuietHorizontalScroll extends StatefulWidget {
  const QuietHorizontalScroll({
    super.key,
    required this.child,
    this.controller,
    this.fadeKey,
  });

  final Widget child;
  final ScrollController? controller;

  /// Key of the fading edge (tests).
  final Key? fadeKey;

  @override
  State<QuietHorizontalScroll> createState() => _QuietHorizontalScrollState();
}

class _QuietHorizontalScrollState extends State<QuietHorizontalScroll> {
  ScrollController? _own;

  ScrollController get _controller =>
      widget.controller ?? (_own ??= ScrollController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ScrollController controller = _controller;
    return ScrollConfiguration(
      // A mouse drag pans too: the wheel scrolls the page, so without it a
      // wide table could only be panned through the thumb.
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: const <PointerDeviceKind>{
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        },
        scrollbars: false,
      ),
      child: QuietScrollbar(
        controller: controller,
        axis: Axis.horizontal,
        mainAxisMargin: 8,
        child: _MoreToTheRight(
          key: widget.fadeKey,
          controller: controller,
          child: SingleChildScrollView(
            controller: controller,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.only(
              bottom: QuietScrollbar.laneOf(Theme.of(context).platform),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Fades the right edge of a horizontal scroll view while it has more there.
class _MoreToTheRight extends SingleChildRenderObjectWidget {
  const _MoreToTheRight({
    super.key,
    required this.controller,
    required Widget super.child,
  });

  final ScrollController controller;

  @override
  RenderQuietEdgeFade createRenderObject(BuildContext context) =>
      RenderQuietEdgeFade(controller);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderQuietEdgeFade renderObject,
  ) => renderObject.controller = controller;
}

/// The render object of the fading edge. It listens to the scroll position
/// itself, so a pan repaints the edge and rebuilds nothing, and at the end
/// of the content it is out of the way: no mask, no extra layer.
class RenderQuietEdgeFade extends RenderProxyBox {
  RenderQuietEdgeFade(this._controller);

  /// The last pixels before the edge show nothing at all, so no letter is
  /// cut in half there; it melts away over [_ramp] before that.
  static const double _clear = 8;
  static const double _ramp = 32;

  ScrollController _controller;
  set controller(ScrollController value) {
    if (identical(value, _controller)) return;
    if (attached) _controller.removeListener(_read);
    _controller = value;
    if (attached) _controller.addListener(_read);
    markNeedsLayout();
  }

  /// How strong the fade is, 0 (none, at the end) to 1. It goes with the
  /// last pixels of the pan instead of switching off at the end.
  double get strength => _strength;
  double _strength = 0;

  double _target() {
    if (!_controller.hasClients) return 0;
    final ScrollPosition position = _controller.position;
    if (!position.hasContentDimensions || !position.hasPixels) return 0;
    final double rest = position.maxScrollExtent - position.pixels;
    return rest < 0.5 ? 0 : math.min(1, rest / _ramp);
  }

  void _read() {
    final double next = _target();
    if (next == _strength) return;
    final bool layerChanged = (next > 0) != (_strength > 0);
    _strength = next;
    if (layerChanged) markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller.addListener(_read);
  }

  @override
  void detach() {
    _controller.removeListener(_read);
    super.detach();
  }

  @override
  void performLayout() {
    super.performLayout();
    // The scroll view inside has its extent now: the fade is right on the
    // first frame, before any scroll notification.
    _read();
  }

  @override
  bool get alwaysNeedsCompositing => child != null && _strength > 0;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || _strength <= 0 || size.isEmpty) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final double width = size.width;
    final double clear = math.min(_clear, width / 4);
    final double ramp = math.min(_ramp, width / 2);
    Color at(double visible) =>
        Color.fromRGBO(255, 255, 255, 1 - _strength * (1 - visible));
    final ContainerLayer? last = layer;
    final ShaderMaskLayer mask = last is ShaderMaskLayer
        ? last
        : ShaderMaskLayer();
    layer = mask;
    mask
      ..shader = LinearGradient(
        colors: <Color>[at(1), at(1), at(0.5), at(0), at(0)],
        stops: <double>[
          0,
          (width - clear - ramp) / width,
          (width - clear - ramp * 0.45) / width,
          (width - clear) / width,
          1,
        ],
      ).createShader(Offset.zero & size)
      ..maskRect = offset & size
      ..blendMode = BlendMode.dstIn;
    context.pushLayer(mask, super.paint, offset);
  }
}
