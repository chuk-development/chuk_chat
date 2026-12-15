/// Horizontal swipe between chats on the phone, over ONE live chat view.
///
/// The phone has no drawer and no bottom bar. The user stays in one chat UI
/// and swipes sideways to reach the previous or the next chat. This is not a
/// [PageView]: the chat view owns sockets, streams and a composer, so there is
/// exactly one of it, at one place in the tree, for the whole life of the
/// pager. A swipe only moves that one child out, tells the shell to select the
/// neighbour, and moves the same child back in, now showing the new chat.
///
/// The drag position is published as "progress in pages" through
/// [SwipeChatPagerController.progress], so the title strip above the chat can
/// slide its titles with the finger.
///
/// Motion (owner, CHAT-18): the swipe follows the finger 1:1, and a release
/// ends in ONE short physical settle, started with the finger's speed. A
/// committed switch selects the neighbour at the moment of release, and the
/// same settle goes on from there without a jump: there is no second
/// animation after the release, and no fade.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import 'package:chuk_chat/shared/expressive/motion.dart';

/// One chat (or agent, or sentinel page like 'home' / 'new') the pager and
/// the title strip can show.
@immutable
class SwipeChatEntry {
  const SwipeChatEntry({
    required this.id,
    required this.title,
    this.subtitle,
    this.leading,
    this.unread = false,
    this.working = false,
  });

  /// Chat id, agent id, or a sentinel like 'home' / 'new'.
  final String id;
  final String title;

  /// The last line or a status. One line.
  final String? subtitle;

  /// A face or an icon. Null draws none.
  final Widget? leading;
  final bool unread;

  /// A run is in flight: the strip and the sheet show working dots.
  final bool working;

  @override
  bool operator ==(Object other) =>
      other is SwipeChatEntry &&
      other.id == id &&
      other.title == title &&
      other.subtitle == subtitle &&
      other.leading == leading &&
      other.unread == unread &&
      other.working == working;

  @override
  int get hashCode =>
      Object.hash(id, title, subtitle, leading, unread, working);
}

/// The index of [id] in [entries], or -1.
int swipeChatIndexOf(List<SwipeChatEntry> entries, String? id) {
  if (id == null) return -1;
  for (int i = 0; i < entries.length; i++) {
    if (entries[i].id == id) return i;
  }
  return -1;
}

/// Shares the pager's drag position with other widgets (the title strip).
///
/// [progress] is in pages: 0 = at rest, -0.4 = the chat is 40 % of the way
/// out to the left, that is 40 % towards the NEXT entry (index + 1). +0.4 is
/// 40 % towards the previous entry. It is always relative to the selected
/// entry: when a release commits a switch, the selection changes and the
/// value moves by one page in the same frame (-0.4 to the next becomes +0.6
/// from it), so a picture drawn as "entry index at progress" does not jump.
class SwipeChatPagerController {
  SwipeChatPagerController();

  final ValueNotifier<double> _progress = ValueNotifier<double>(0);

  /// The drag progress in pages. See the class comment for the sign.
  ValueListenable<double> get progress => _progress;

  /// The width of one page in logical pixels, set by the widget that draws
  /// the motion when the pager's child stays still
  /// ([SwipeChatPager.moveChild] false): the title strip. A finger's travel
  /// is divided by it, so the titles follow the finger 1:1. Null: the
  /// pager's own width.
  double? pageExtent;

  _SwipeChatPagerState? _attached;

  /// Animates to the next entry, like a swipe to the left. No-op when there
  /// is no next entry or the pager is not mounted.
  void next() => _attached?._commit(-1, velocity: 0);

  /// Animates to the previous entry, like a swipe to the right.
  void previous() => _attached?._commit(1, velocity: 0);

  /// Drives the pager from a drag that starts outside it: the title strip
  /// above the chat is the main swipe surface. The chat and the strip move
  /// together, exactly as for a drag on the chat itself.
  void dragStart() => _attached?._onStart(DragStartDetails());

  /// [dx] is the finger's travel since the last update, in logical pixels.
  void dragUpdate(double dx) => _attached?._onUpdate(
    DragUpdateDetails(globalPosition: Offset.zero, delta: Offset(dx, 0)),
  );

  /// [velocity] is the release speed along x, in px/s.
  void dragEnd(double velocity) => _attached?._onEnd(
    DragEndDetails(
      velocity: Velocity(pixelsPerSecond: Offset(velocity, 0)),
      primaryVelocity: velocity,
    ),
  );

  void dragCancel() => _attached?._onCancel();

  void dispose() {
    _progress.dispose();
  }
}

/// Fraction of the width a release must pass to commit a switch.
const double kSwipeChatCommitFraction = 0.22;

/// Fling speed (px/s) that commits a switch whatever the distance.
const double kSwipeChatFlingVelocity = 700;

/// How far (in pages) the rubber band can stretch at an end, at most.
const double _kRubberMax = 0.12;

/// Wraps the single live chat view and turns horizontal drags into
/// "previous / next entry".
class SwipeChatPager extends StatefulWidget {
  const SwipeChatPager({
    super.key,
    required this.entries,
    required this.selectedId,
    required this.onSelected,
    required this.child,
    this.enabled = true,
    this.controller,
    this.clipBehavior = Clip.hardEdge,
    this.moveChild = true,
  });

  /// entries[0] is the leftmost. A swipe to the left goes to index + 1.
  final List<SwipeChatEntry> entries;
  final String? selectedId;

  /// Called once per committed switch, with the id of the new entry, at the
  /// moment of release. Update [selectedId] synchronously in it (a plain
  /// setState): the settle that follows is drawn relative to the new entry
  /// from the next frame on. A selection that does not change by the end of
  /// that frame (the shell refused it) puts the pager back at rest.
  final ValueChanged<String> onSelected;

  /// The one live chat view. It keeps its State across every switch.
  final Widget child;

  /// False turns the swipe off (the child stays where it is).
  final bool enabled;
  final SwipeChatPagerController? controller;

  /// Clips the child while it is moved. [Clip.none] lets it paint outside.
  final Clip clipBehavior;

  /// False keeps the child still: the swipe only switches the chat, and the
  /// motion is the title strip's alone (owner, 2026-11-05, the phone).
  final bool moveChild;

  @override
  State<SwipeChatPager> createState() => _SwipeChatPagerState();
}

class _SwipeChatPagerState extends State<SwipeChatPager>
    with SingleTickerProviderStateMixin {
  /// Progress in pages, see [SwipeChatPagerController.progress].
  late final AnimationController _anim = AnimationController.unbounded(
    vsync: this,
  )..addListener(_publish);

  double _width = 0;

  /// The finger's travel in pages, before the rubber band.
  double _raw = 0;
  bool _dragging = false;

  /// The id this pager asked the shell to select. A [selectedId] change to
  /// this id is ours, not an outside jump.
  String? _expectedId;

  @override
  void initState() {
    super.initState();
    widget.controller?._attached = this;
  }

  @override
  void didUpdateWidget(SwipeChatPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller?._attached == this) {
        oldWidget.controller!._attached = null;
      }
      widget.controller?._attached = this;
      _publish();
    }
    if (oldWidget.selectedId != widget.selectedId &&
        widget.selectedId != _expectedId) {
      // Selected from outside (the sheet, a new chat): no slide, just rest.
      _expectedId = null;
      _dragging = false;
      _raw = 0;
      _anim.stop();
      _anim.value = 0;
    }
  }

  @override
  void dispose() {
    if (widget.controller?._attached == this) {
      widget.controller!._attached = null;
      widget.controller!._progress.value = 0;
    }
    _recognizer?.dispose();
    _anim.dispose();
    super.dispose();
  }

  void _publish() {
    widget.controller?._progress.value = _anim.value;
  }

  /// One page in logical pixels: the strip's page when the child stays
  /// still (the titles are what moves), else the pager's width.
  double get _extent {
    final double? strip = widget.controller?.pageExtent;
    if (!widget.moveChild && strip != null && strip > 0) return strip;
    return _width;
  }

  int get _index => swipeChatIndexOf(widget.entries, widget.selectedId);
  bool get _hasNext {
    final int i = _index;
    return i >= 0 && i < widget.entries.length - 1;
  }

  bool get _hasPrev => _index > 0;

  bool get _reducedMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// A drag that starts on a text field belongs to the text field (caret,
  /// selection), even where the field itself would not claim it.
  bool _allowPointer(PointerDownEvent event) {
    if (!widget.enabled) return false;
    final HitTestResult result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, event.position, event.viewId);
    for (final HitTestEntry entry in result.path) {
      final HitTestTarget target = entry.target;
      if (target is RenderEditable) return false;
      // A code block or table that scrolls sideways keeps its own drag: the
      // pager accepts earlier than a scrollable would, so it must not even
      // enter the arena for a finger that lands on one.
      if (target is RenderViewportBase && target.axis == Axis.horizontal) {
        return false;
      }
    }
    return true;
  }

  double _rubber(double raw) {
    final double a = raw.abs();
    final double r = _kRubberMax * (1 - 1 / (1 + a / _kRubberMax * 0.5));
    return raw.isNegative ? -r : r;
  }

  double _displayFor(double raw) {
    if (raw < 0 && !_hasNext) return _rubber(raw);
    if (raw > 0 && !_hasPrev) return _rubber(raw);
    return raw.clamp(-1.0, 1.0);
  }

  void _onStart(DragStartDetails details) {
    if (_extent <= 0) return;
    _anim.stop();
    _dragging = true;
    // Picking up a strip that is still settling continues from where it
    // is, not from zero.
    _raw = _anim.value;
  }

  void _onUpdate(DragUpdateDetails details) {
    if (!_dragging || _extent <= 0) return;
    _raw += details.delta.dx / _extent;
    _anim.value = _displayFor(_raw);
  }

  void _onEnd(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    final double v = details.primaryVelocity ?? 0;
    final double r = _raw;
    _raw = 0;
    if (v <= -kSwipeChatFlingVelocity && _hasNext && r <= 0) {
      _commit(-1, velocity: v);
    } else if (v >= kSwipeChatFlingVelocity && _hasPrev && r >= 0) {
      _commit(1, velocity: v);
    } else if (r <= -kSwipeChatCommitFraction &&
        _hasNext &&
        v < kSwipeChatFlingVelocity) {
      _commit(-1, velocity: v);
    } else if (r >= kSwipeChatCommitFraction &&
        _hasPrev &&
        v > -kSwipeChatFlingVelocity) {
      _commit(1, velocity: v);
    } else {
      _settle(velocity: v);
    }
  }

  void _onCancel() {
    if (!_dragging) return;
    _dragging = false;
    _raw = 0;
    _settle(velocity: 0);
  }

  /// The one motion after a release: a critically damped spring from where
  /// the strip is to rest (0), started with the finger's speed [velocity]
  /// in px/s. Critically damped, because an overshoot past zero would flash
  /// the neighbour's edge.
  void _settle({required double velocity}) {
    final double extent = _extent;
    if (_reducedMotion || extent <= 0) {
      _anim.value = 0;
      return;
    }
    final double from = _anim.value;
    if (from == 0) return;
    final SpringDescription spring = SpringDescription.withDampingRatio(
      mass: kSpatialSpring.mass,
      stiffness: kSpatialSpring.stiffness,
    );
    _anim
        .animateWith(
          SpringSimulation(spring, from, 0, velocity / extent)
            ..tolerance = const Tolerance(distance: 0.001, velocity: 0.01),
        )
        .then((_) {
          // The spring stops within its tolerance; land exactly on zero so
          // the strip does not rest a fraction of a pixel off.
          if (mounted && !_dragging) _anim.value = 0;
        });
  }

  /// [direction] -1 = next (content leaves to the left), +1 = previous.
  ///
  /// The neighbour is selected now, at the release. The progress moves by
  /// one page in the same step (relative to the new entry, the old one is
  /// one page away), so the picture stays where the finger left it, and the
  /// same settle as a cancelled drag carries it to rest.
  void _commit(int direction, {required double velocity}) {
    final int index = _index;
    final int target = index - direction;
    if (index < 0 || target < 0 || target >= widget.entries.length) {
      _settle(velocity: 0);
      return;
    }
    final String id = widget.entries[target].id;
    _dragging = false;
    _raw = 0;
    _expectedId = id;
    _anim.stop();
    if (_reducedMotion) {
      _anim.value = 0;
    } else {
      _anim.value = _anim.value - direction;
      _settle(velocity: velocity);
    }
    widget.onSelected(id);
    // The shell may refuse (a chat still loading): then there is no new
    // entry to settle onto, and the pager goes back to rest on the old one.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _expectedId != id || widget.selectedId == id) return;
      _expectedId = null;
      _anim.stop();
      _anim.value = 0;
    });
  }

  /// The recognizer gets the pointer through [_PointerFirst], not through a
  /// [RawGestureDetector], so it is first in line for every move event.
  _ChatSwipeRecognizer? _recognizer;

  _ChatSwipeRecognizer _ensureRecognizer() {
    return (_recognizer ??= _ChatSwipeRecognizer(
        debugOwner: this,
        allowPointer: _allowPointer,
      ))
      ..allowPointer = _allowPointer
      ..onStart = _onStart
      ..onUpdate = _onUpdate
      ..onEnd = _onEnd
      ..onCancel = _onCancel;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!widget.enabled) return;
    _ensureRecognizer().addPointer(event);
  }

  @override
  Widget build(BuildContext context) {
    // The tree below is the same shape whatever [enabled] says, so the child
    // never moves to another place in the tree and keeps its State.
    return _PointerFirst(
      onPointerDown: _onPointerDown,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          _width = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : MediaQuery.sizeOf(context).width;
          if (!widget.moveChild) return widget.child;
          return ClipRect(
            clipBehavior: widget.clipBehavior,
            child: AnimatedBuilder(
              animation: _anim,
              child: widget.child,
              builder: (BuildContext context, Widget? child) {
                return Transform.translate(
                  offset: Offset(_anim.value * _width, 0),
                  child: child,
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// Puts itself in the hit-test path BEFORE its children.
///
/// Pointer events go to the hit-test entries in path order, and a
/// recognizer sees move events in the order the recognizers were given the
/// pointer. Normally the deepest widget is first. The transcript's
/// [SelectionArea] adds a `TapAndHorizontalDragGestureRecognizer` that
/// declares victory on the first move past the touch slop, so when one move
/// event jumps past both slops at once (a quick fling: touch reports 10-20 px
/// per event) the text selection took the swipe and the chat did not move.
/// Entered first, the pager decides first on that same event.
class _PointerFirst extends SingleChildRenderObjectWidget {
  const _PointerFirst({required this.onPointerDown, required super.child});

  final ValueChanged<PointerDownEvent> onPointerDown;

  @override
  _RenderPointerFirst createRenderObject(BuildContext context) =>
      _RenderPointerFirst(onPointerDown);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPointerFirst renderObject,
  ) {
    renderObject.onPointerDown = onPointerDown;
  }
}

class _RenderPointerFirst extends RenderProxyBox {
  _RenderPointerFirst(this.onPointerDown);

  ValueChanged<PointerDownEvent> onPointerDown;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    // Translucent: the pager is always in the path, its children decide
    // whether the point is a hit.
    result.add(BoxHitTestEntry(this, position));
    return hitTestChildren(result, position: position);
  }

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent) onPointerDown(event);
  }
}

/// A horizontal drag that stays out of the arena for pointers that land on
/// a text field, and that wins a clearly sideways move before the text
/// selection underneath does.
///
/// Why the lower slop: the transcript sits in a [SelectionArea]. On touch,
/// its [SelectableRegion] adds a `TapAndHorizontalDragGestureRecognizer`
/// that declares victory as soon as the finger passes the device's touch
/// slop (about 8 px on Android, from `MediaQuery.gestureSettings`). It is
/// deeper in the tree, so it sees the pointer first, and with the same or a
/// lower slop it took every swipe: on a phone the chat never moved, while
/// widget tests (default slop 18 for both) passed. This recognizer accepts a
/// little earlier, but only for a move that is mostly sideways, so a
/// vertical scroll with some jitter still belongs to the list.
class _ChatSwipeRecognizer extends HorizontalDragGestureRecognizer {
  _ChatSwipeRecognizer({super.debugOwner, required this.allowPointer});

  bool Function(PointerDownEvent event) allowPointer;

  /// The share of the device slop at which a sideways move is ours.
  static const double _slopFactor = 0.6;

  /// Never accept below this many logical pixels.
  static const double _minSlop = 4;

  /// How much more sideways than vertical a move must be.
  static const double _dominance = 1.5;

  Offset? _downPosition;
  Offset _lastPosition = Offset.zero;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (!super.isPointerAllowed(event)) return false;
    if (event is PointerDownEvent) return allowPointer(event);
    return true;
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _downPosition = event.position;
    _lastPosition = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) _lastPosition = event.position;
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final Offset? down = _downPosition;
    if (down == null) {
      return super.hasSufficientGlobalDistanceToAccept(
        pointerDeviceKind,
        deviceTouchSlop,
      );
    }
    final Offset moved = _lastPosition - down;
    final double slop = math.max(
      _minSlop,
      computeHitSlop(pointerDeviceKind, gestureSettings) * _slopFactor,
    );
    return moved.dx.abs() > slop &&
        moved.dx.abs() > moved.dy.abs() * _dominance;
  }
}
