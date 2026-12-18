// lib/shared/widgets/scroll_fallback_listener.dart
//
// Sends every mouse wheel notch and trackpad pan that nothing else used to
// one scroll position: the chat transcript.
//
// Several things float above a desktop chat: the Sidekick header, the
// composer, the jump button, the message rail and its preview card, the
// voice dock. A wheel over any of them missed the list, so a reader who
// folded both sidebars (and was then pointing at the header or the rail)
// could not scroll up. Each earlier fix (CHAT-274, CHAT-276, aafecb857,
// eddb09515) forwarded one more of these overlays by hand. This widget wraps
// the whole pane instead, so a new overlay cannot bring the bug back.
//
// Nested scrollables still win: a code block, a table or the composer field
// that can scroll registers for the wheel first (they sit deeper in the hit
// path), and the resolver keeps only the first registration. A trackpad pan
// is forwarded only when no vertical viewport is under the pointer, because
// a viewport handles that pan itself through its drag recognizer. Several
// nested fallbacks forward one event once.

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Wraps [child]; unused vertical wheel and trackpad scrolling over it moves
/// the position [position] returns. Returns null: nothing to scroll.
class ScrollFallbackListener extends StatefulWidget {
  const ScrollFallbackListener({
    super.key,
    required this.position,
    required this.child,
  });

  /// The position to move, read on every event (the chat may remount).
  final ScrollPosition? Function() position;

  final Widget child;

  @override
  State<ScrollFallbackListener> createState() => _ScrollFallbackListenerState();
}

/// Events one fallback already forwarded, by the untransformed event (each
/// listener in the hit path gets its own transformed copy). A wheel goes
/// through the pointer signal resolver, which keeps one handler anyway; a
/// trackpad pan does not.
final Expando<bool> _forwarded = Expando<bool>('scroll-fallback');

class _ScrollFallbackListenerState extends State<ScrollFallbackListener> {
  /// Trackpad pans this widget forwards, by pointer: decided at the start.
  final Map<int, bool> _pans = <int, bool>{};

  ScrollPosition? _usable() {
    final ScrollPosition? position = widget.position();
    if (position == null || !position.hasContentDimensions) return null;
    if (!position.physics.shouldAcceptUserOffset(position)) return null;
    return position;
  }

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final double dy = event.scrollDelta.dy;
    // Shift + wheel scrolls sideways (a wide table); leave it alone.
    if (dy == 0 || HardwareKeyboard.instance.isShiftPressed) return;
    if (_forwarded[event.original ?? event] == true) return;
    final ScrollPosition? position = _usable();
    if (position == null) return;
    _forwarded[event.original ?? event] = true;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!position.hasPixels) return;
      position.pointerScroll(dy);
      event.respond(allowPlatformDefault: false);
    });
  }

  void _onPanStart(PointerPanZoomStartEvent event) {
    final HitTestResult result = HitTestResult();
    RendererBinding.instance.hitTestInView(
      result,
      event.position,
      event.viewId,
    );
    final bool overList = result.path.any(
      (HitTestEntry entry) =>
          entry.target is RenderViewportBase &&
          (entry.target as RenderViewportBase).axis == Axis.vertical,
    );
    _pans[event.pointer] = !overList;
  }

  void _onPanUpdate(PointerPanZoomUpdateEvent event) {
    final PointerEvent original = event.original ?? event;
    if (_pans[event.pointer] != true || _forwarded[original] == true) return;
    final double dy = -event.panDelta.dy;
    if (dy == 0) return;
    final ScrollPosition? position = _usable();
    if (position == null) return;
    _forwarded[original] = true;
    position.pointerScroll(dy);
  }

  void _onPanEnd(PointerPanZoomEndEvent event) => _pans.remove(event.pointer);

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: _onSignal,
    onPointerPanZoomStart: _onPanStart,
    onPointerPanZoomUpdate: _onPanUpdate,
    onPointerPanZoomEnd: _onPanEnd,
    child: widget.child,
  );
}
