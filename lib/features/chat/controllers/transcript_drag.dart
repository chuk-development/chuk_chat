// lib/features/chat/controllers/transcript_drag.dart
//
// The chat list gets a finger that moves mostly up or down, always.
//
// Flutter gives a drag to the first recognizer whose own axis passes the
// touch slop (8 px on Android), and asks the deepest widget first. A thumb
// that scrolls a chat does not move straight: it starts with a few pixels
// sideways, and a quick one covers 20 to 40 px in its first event. So a wide
// table, a code block or the text selection under the finger won drags that
// went up, and the finger moved over a list that stood still (CHAT-445).
//
// [VerticalDragFirst] looks at the whole move instead of one axis, and looks
// first. What is clearly sideways it leaves alone: the table pans, the pager
// switches the chat.

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// How much more sideways than vertical a move must be to be no scroll. The
/// chat pager uses the same number from the other side, so each move belongs
/// to exactly one of the two.
const double kSidewaysDominance = 1.5;

/// The devices [VerticalDragFirst] drives the list for. The list's own
/// recognizer keeps the others.
const Set<PointerDeviceKind> kVerticalDragFirstDevices = <PointerDeviceKind>{
  PointerDeviceKind.touch,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
};

/// Scrolls the list of [controller] (inside [child]) with the finger. Give
/// that list [behaviorOf], or it takes the same drag a second time.
class VerticalDragFirst extends StatefulWidget {
  const VerticalDragFirst({
    super.key,
    required this.controller,
    required this.child,
  });

  final ScrollController controller;
  final Widget child;

  /// The ambient scroll behaviour without [kVerticalDragFirstDevices].
  static ScrollBehavior behaviorOf(BuildContext context) {
    final ScrollBehavior ambient = ScrollConfiguration.of(context);
    return ambient.copyWith(
      dragDevices: ambient.dragDevices.difference(kVerticalDragFirstDevices),
    );
  }

  @override
  State<VerticalDragFirst> createState() => _VerticalDragFirstState();
}

class _VerticalDragFirstState extends State<VerticalDragFirst> {
  _MostlyVerticalDragRecognizer? _recognizer;
  ScrollHoldController? _hold;
  Drag? _drag;

  ScrollPosition? get _position =>
      widget.controller.hasClients ? widget.controller.position : null;

  void _onPointerDown(PointerDownEvent event) {
    final ScrollPosition? position = _position;
    if (position == null || !position.hasContentDimensions) return;
    final ScrollPhysics physics = position.physics;
    // As the list itself: one that fits its view does not take the finger.
    if (!physics.shouldAcceptUserOffset(position)) return;
    final ScrollBehavior behavior = ScrollConfiguration.of(context);
    final _MostlyVerticalDragRecognizer recognizer = _recognizer ??=
        _MostlyVerticalDragRecognizer(
          debugOwner: this,
          supportedDevices: kVerticalDragFirstDevices,
        );
    recognizer
      ..onDown = _onDown
      ..onStart = _onStart
      ..onUpdate = _onUpdate
      ..onEnd = _onEnd
      ..onCancel = _onCancel
      ..minFlingDistance = physics.minFlingDistance
      ..minFlingVelocity = physics.minFlingVelocity
      ..maxFlingVelocity = physics.maxFlingVelocity
      ..velocityTrackerBuilder = behavior.velocityTrackerBuilder(context)
      ..multitouchDragStrategy = behavior.getMultitouchDragStrategy(context)
      ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
      ..addPointer(event);
  }

  void _onDown(DragDownDetails details) {
    _hold = _position?.hold(() => _hold = null);
  }

  void _onStart(DragStartDetails details) {
    _drag = _position?.drag(details, () => _drag = null);
    _hold = null;
  }

  void _onUpdate(DragUpdateDetails details) => _drag?.update(details);

  void _onEnd(DragEndDetails details) => _drag?.end(details);

  void _onCancel() {
    _hold?.cancel();
    _drag?.cancel();
    _hold = null;
    _drag = null;
  }

  @override
  void dispose() {
    // The list goes with this widget, and its activity with it.
    _hold = null;
    _drag = null;
    _recognizer
      ?..onCancel = null
      ..onEnd = null
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      PointerDownFirst(onPointerDown: _onPointerDown, child: widget.child);
}

/// A vertical drag that accepts by the whole way the finger went.
class _MostlyVerticalDragRecognizer extends VerticalDragGestureRecognizer {
  _MostlyVerticalDragRecognizer({super.debugOwner, super.supportedDevices});

  Offset _down = Offset.zero;
  Offset _last = Offset.zero;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _down = event.position;
    _last = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) _last = event.position;
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final Offset moved = _last - _down;
    return moved.distance >
            computeHitSlop(pointerDeviceKind, gestureSettings) &&
        moved.dx.abs() <= moved.dy.abs() * kSidewaysDominance;
  }
}

/// Hears of a pointer BEFORE the widgets inside [child].
///
/// Pointer events go to the hit-test entries in path order, and recognizers
/// see each move in the order they were given the pointer. Normally the
/// deepest widget is first and wins every tie.
class PointerDownFirst extends SingleChildRenderObjectWidget {
  const PointerDownFirst({
    super.key,
    required this.onPointerDown,
    required Widget super.child,
  });

  final ValueChanged<PointerDownEvent> onPointerDown;

  @override
  RenderPointerDownFirst createRenderObject(BuildContext context) =>
      RenderPointerDownFirst(onPointerDown);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderPointerDownFirst renderObject,
  ) => renderObject.onPointerDown = onPointerDown;
}

/// The render object of [PointerDownFirst].
class RenderPointerDownFirst extends RenderProxyBox {
  RenderPointerDownFirst(this.onPointerDown);

  ValueChanged<PointerDownEvent> onPointerDown;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    // Translucent: always in the path; the children decide about the hit.
    result.add(BoxHitTestEntry(this, position));
    return hitTestChildren(result, position: position);
  }

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent) onPointerDown(event);
  }
}
