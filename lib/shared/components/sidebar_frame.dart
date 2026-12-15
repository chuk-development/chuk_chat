import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/documents/desktop_document_host.dart';

/// Builds the layers of a [SidebarFrame] that need the open/close value.
///
/// [progress] runs from 0 (folded) to 1 (open) on the frame's one curve.
typedef SidebarLayersBuilder = List<Widget> Function(
  BuildContext context,
  Animation<double> progress,
);

/// The desktop sidebar's open and close: the one mechanism both halves of
/// the app use (chuk's Chats and the Agents roster).
///
/// One controller ([duration], [curve]) drives every frame of it:
///
///  * the [content] slides: its left edge glides from [collapsedInset] to
///    [expandedInset] (default: [panelWidth]);
///  * the [panel] fades in and out at its full width, pinned to the left
///    edge, above the content. It is built the first time the sidebar
///    opens, stays in place while it fades out, and then goes off stage
///    (kept mounted, so its scroll position and fields survive);
///  * pointers pass through the panel as soon as it starts to close.
///
/// [behindPanel] layers sit between the content and the panel (a folded
/// rail, a side panel); [abovePanel] layers sit on top (a menu button, a
/// gear that flies with the panel). Both get the same progress value, so
/// whatever moves with the sidebar moves in step with it.
///
/// The owner keeps the open/closed state and passes it as [expanded]; a
/// change animates. A frame whose tickers are off (the half of the app that
/// is not in front) takes a change at once, with no glide: the Chats and
/// Agents halves share one open/closed state, and the half switched to is
/// already in its place when it shows (CHAT-262). A new copy of this animation elsewhere is a bug: use
/// this widget.
class SidebarFrame extends StatefulWidget {
  const SidebarFrame({
    super.key,
    required this.expanded,
    required this.panelWidth,
    required this.panel,
    required this.content,
    this.conversation,
    this.collapsedInset = 0,
    this.expandedInset,
    this.contentRight = 0,
    this.contentMinWidth,
    this.behindPanel,
    this.abovePanel,
  });

  /// How long the sidebar takes to open or close.
  static const Duration duration = Duration(milliseconds: 300);

  /// The one curve of the open and the close.
  static const Curve curve = Curves.easeInOutCubic;

  /// Whether the sidebar is open (or opening).
  final bool expanded;

  /// The open panel's width.
  final double panelWidth;

  /// The open sidebar.
  final Widget panel;

  /// What the sidebar sits next to (the chat, the thread).
  final Widget content;

  /// The reader closes when this conversation changes.
  final Object? conversation;

  /// The content's left edge while the sidebar is folded.
  final double collapsedInset;

  /// The content's left edge while the sidebar is open; [panelWidth] when
  /// null.
  final double? expandedInset;

  /// The content's right edge, from the right of the frame.
  final double contentRight;

  /// The narrowest the content is laid out, mid-glide included. A slot that
  /// is narrower for a moment (the sidebar still closing, or something else
  /// already took its room) lays the content out at this width, held to
  /// the slot's RIGHT edge, and clips what runs past the slot's left edge
  /// (under the fading panel), instead of squeezing it. A pane docked at
  /// the content's right end stays where it is while the sidebar folds
  /// (CHAT-274: held to the left edge, the Agents details pane slid in from
  /// the window's right edge on every fold). Null: the content always takes
  /// the slot's width.
  final double? contentMinWidth;

  final SidebarLayersBuilder? behindPanel;
  final SidebarLayersBuilder? abovePanel;

  @override
  State<SidebarFrame> createState() => _SidebarFrameState();
}

class _SidebarFrameState extends State<SidebarFrame>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: SidebarFrame.duration,
    value: widget.expanded ? 1 : 0,
  )..addStatusListener(_onStatus);

  late final Animation<double> _progress = CurvedAnimation(
    parent: _controller,
    curve: SidebarFrame.curve,
  );

  /// The panel is built on the first open, not at startup.
  late bool _panelMounted = widget.expanded;

  /// The panel leaves the stage once the close has run; layers that wait
  /// for the open to finish rebuild then too.
  void _onStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.dismissed ||
        status == AnimationStatus.completed) {
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Sent off stage mid-glide: finish it now, so the frame is in place
    // when it comes back.
    if (!TickerMode.valuesOf(context).enabled) _snapToExpanded();
  }

  @override
  void didUpdateWidget(SidebarFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded == oldWidget.expanded) return;
    if (!TickerMode.valuesOf(context).enabled) {
      _snapToExpanded();
      return;
    }
    if (widget.expanded) {
      _panelMounted = true;
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  /// Jumps to [SidebarFrame.expanded] without the glide.
  void _snapToExpanded() {
    final double target = widget.expanded ? 1 : 0;
    if (widget.expanded) _panelMounted = true;
    if (_controller.value == target && !_controller.isAnimating) return;
    _controller.value = target;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// The content at no less than [SidebarFrame.contentMinWidth]. The tree
  /// keeps one shape in every frame, so the content is never remounted.
  Widget _minWidth(Widget content) {
    final double? min = widget.contentMinWidth;
    if (min == null) return content;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints slot) {
        final bool squeezed = slot.maxWidth < min;
        final double width = squeezed ? min : slot.maxWidth;
        return ClipRect(
          clipBehavior: squeezed ? Clip.hardEdge : Clip.none,
          child: OverflowBox(
            alignment: Alignment.topRight,
            minWidth: width,
            maxWidth: width,
            child: content,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final double expandedInset = widget.expandedInset ?? widget.panelWidth;
    final double collapsedInset = widget.collapsedInset;
    final frame = Stack(
      children: <Widget>[
        // The content moves with the sidebar: its left edge follows the
        // same value as the panel's fade, so opening or closing glides it
        // over instead of jumping it in the first frame.
        AnimatedBuilder(
          animation: _progress,
          child: widget.content,
          builder: (BuildContext context, Widget? content) => Positioned.fill(
            left:
                collapsedInset +
                (expandedInset - collapsedInset) * _progress.value,
            right: widget.contentRight,
            child: _minWidth(content ?? const SizedBox.shrink()),
          ),
        ),
        ...?widget.behindPanel?.call(context, _progress),
        if (_panelMounted)
          Positioned(
            key: const ValueKey<String>('sidebar-frame-panel'),
            left: 0,
            top: 0,
            bottom: 0,
            width: widget.panelWidth,
            // Kept in place until the closing fade has run, then off stage.
            child: Offstage(
              offstage: !widget.expanded && _controller.isDismissed,
              child: FadeTransition(
                opacity: _progress,
                child: IgnorePointer(
                  ignoring: !widget.expanded,
                  child: widget.panel,
                ),
              ),
            ),
          ),
        ...?widget.abovePanel?.call(context, _progress),
      ],
    );
    return DesktopDocumentHost(
      conversation: widget.conversation,
      left: widget.expanded ? expandedInset : collapsedInset,
      child: frame,
    );
  }
}
