import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, ScrollCacheExtent, ScrollDirection;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:chuk_chat/features/chat/messages/row_extent_cache.dart';
import 'package:chuk_chat/core/diagnostics/diagnostics_log_service.dart';

/// Shared message-list scroll behaviour for the desktop and mobile chat UIs.
///
/// Both screens drive an identical non-reversed [ListView] whose "bottom" is
/// [ScrollPosition.maxScrollExtent]. This mixin owns the scroll controller, the
/// sticky-to-bottom tracking, the scroll-to-bottom button visibility, and the
/// composer-height feedback — previously copy-pasted into both State classes.
///
/// Members are public (not `_`-prefixed) so they're reachable from the host
/// State, its build method, and any `part`/extension code in the host library.
mixin ChatScrollMixin<T extends StatefulWidget> on State<T> {
  /// Show the scroll-to-bottom FAB once the user is this far from the bottom.
  static const double showScrollButtonDistance = 260.0;

  /// Hide the FAB again once back within this distance of the bottom.
  static const double hideScrollButtonDistance = 140.0;

  /// The list's controller. Its initial offset follows
  /// [transcriptInitialOffset], so a bottom-anchored transcript mounts at its
  /// bottom instead of one composer height short of it.
  late final ScrollController scrollController = _TranscriptScrollController(
    () => transcriptInitialOffset,
    onWheel: _noteWheel,
  );

  Timer? _wheelLogTimer;
  int _wheelSteps = 0;
  double _wheelSmallest = double.infinity;
  double _wheelAsked = 0;
  double _wheelFrom = 0;

  /// With diagnostics logging on, one line per turn of the wheel: what was
  /// asked for and how far the list went. A chat that "does not scroll" shows
  /// either steps with no movement or no line at all (the event never came).
  void _noteWheel(double delta) {
    if (!DiagnosticsLogService.enabledNow) return;
    if (!mounted || !scrollController.hasClients) return;
    if (_wheelSteps == 0) _wheelFrom = scrollController.position.pixels;
    _wheelSteps++;
    _wheelAsked += delta;
    _wheelSmallest = math.min(_wheelSmallest, delta.abs());
    _wheelLogTimer?.cancel();
    _wheelLogTimer = Timer(const Duration(milliseconds: 800), () {
      final int steps = _wheelSteps;
      final double asked = _wheelAsked;
      final double smallest = _wheelSmallest;
      _wheelSteps = 0;
      _wheelAsked = 0;
      _wheelSmallest = double.infinity;
      if (!mounted || !scrollController.hasClients) return;
      final ScrollPosition position = scrollController.position;
      unawaited(
        DiagnosticsLogService.info(
          'chat_ui',
          'Wheel',
          data: {
            'steps': steps,
            'asked': asked.round(),
            'smallest_step': smallest.toStringAsFixed(2),
            'moved': (position.pixels - _wheelFrom).round(),
            'to_bottom': (position.maxScrollExtent - position.pixels).round(),
            'sticky': isStickyBottom,
            'width': context.size?.width.round(),
          },
        ),
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Bottom-anchored transcript (Agents only).
  //
  // A plain `ListView.builder` opens a thread at offset 0 — the TOP — and the
  // jump to the bottom that follows has to lay out every row on the way down:
  // a sliver list cannot place row 400 without first placing rows 0 to 399.
  // For a long thread with tables and charts that was two frames of 100 and
  // 200 ms on every switch, all of it rows nobody looks at.
  //
  // The anchored transcript splits the rows at the moment the thread opens.
  // The rows that were there grow UPWARDS from a center line (the history
  // sliver, row n-1 closest to the line); everything that arrives afterwards
  // grows downwards below it, exactly like the old list. Offset 0 is the
  // center line, so the thread opens at its bottom by construction and only
  // the visible tail is ever built. New rows and a streaming answer still grow
  // at the bottom end, so the follow, the reader who scrolled up, the pinned
  // question and the jump button keep the old list's behaviour.
  // ---------------------------------------------------------------------------

  /// Host opt-in. Upstream chuk_chat (flag off) keeps the plain list.
  bool get anchoredTranscript => false;

  /// The host's message rows. Only their identity and `text` length are used.
  List<Map<String, String>> get transcriptRows => const [];

  /// Whether the last row is being written right now. A streaming row is kept
  /// below the center line, where growth does not move the rows above it.
  bool get transcriptStreaming => false;

  /// Rough height one character of message text takes, in logical pixels, for
  /// the short-thread estimate. Phones wrap sooner than the desktop column.
  double get transcriptPxPerChar => 0.3;

  /// The list's bottom padding without the pin room, written by the host's
  /// build. The bottom of a freshly opened anchored thread sits here.
  double transcriptBottomInset = 0;

  /// The list's top padding, written by the host's build: the room under a
  /// floating header. A pinned message stops under it, not behind it.
  double transcriptTopInset = 0;

  /// Bumped on every thread open and every long jump to the bottom. It keys
  /// the history sliver, so the next layout starts from the newest row instead
  /// of walking there, row by row, from wherever the old children were.
  int transcriptEpoch = 0;

  int _transcriptSplit = 0;
  List<Map<String, String>> _transcriptSnapshot = const [];

  /// Offset a new scroll position starts at: the bottom of the history for an
  /// anchored thread, the top otherwise.
  double get transcriptInitialOffset =>
      anchoredTranscript && _transcriptSplit > 0 ? transcriptBottomInset : 0;

  /// How many rows grow upwards from the center line. Call from build.
  ///
  /// It only ever shrinks after an open. A row of the history that is no
  /// longer the same object (an edit that cut the thread, a regenerate, a
  /// "continue" that replaced it) moves below the line together with every
  /// row after it, and so does a row that starts streaming.
  int resolveTranscriptSplit() {
    if (!anchoredTranscript) return 0;
    int split = _transcriptSplit;
    if (split == 0) return 0;
    final List<Map<String, String>> rows = transcriptRows;
    split = math.min(split, math.min(rows.length, _transcriptSnapshot.length));
    if (transcriptStreaming && split >= rows.length) split = rows.length - 1;
    while (split > 0 &&
        !identical(rows[split - 1], _transcriptSnapshot[split - 1])) {
      split--;
    }
    _transcriptSplit = math.max(0, split);
    return _transcriptSplit;
  }

  /// Whether the rows about to be shown clearly need more than a screen. A
  /// short thread keeps the plain top-aligned list: anchored, it would sit at
  /// the bottom of an empty viewport.
  bool _transcriptLooksLong(List<Map<String, String>> rows) {
    final double viewport = scrollController.hasClients
        ? scrollController.position.viewportDimension
        : 800.0;
    double estimate = 0;
    for (final Map<String, String> row in rows) {
      estimate += 48 + (row['text']?.length ?? 0) * transcriptPxPerChar;
      if (estimate > viewport * 1.5) return true;
    }
    return false;
  }

  /// Open the current rows at their bottom (anchored hosts only).
  void _anchorTranscriptAtBottom() {
    final List<Map<String, String>> rows = transcriptRows;
    int split = rows.length;
    if (transcriptStreaming && split > 0) split--;
    if (!_transcriptLooksLong(rows)) split = 0;
    setState(() {
      _transcriptSplit = split;
      _transcriptSnapshot = List<Map<String, String>>.of(rows.take(split));
      transcriptEpoch++;
    });
    if (scrollController.hasClients) {
      final double target = transcriptInitialOffset;
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        // A thread switch arrives through didUpdateWidget, inside the build.
        // A jump would dispatch scroll notifications from there; setting the
        // offset quietly is enough, because the rebuild lays the list out
        // again anyway. The settle below reports it after the frame.
        scrollController.position.correctPixels(target);
      } else {
        scrollController.jumpTo(target);
      }
    }
    settleScrollToBottom();
    if (split > 0) _collapseShortTranscript();
  }

  /// The estimate said long and the rows fit after all: go back to the plain
  /// top-aligned list. One cheap relayout of a short thread.
  void _collapseShortTranscript() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;
      if (_transcriptSplit == 0) return;
      if (scrollController.position.minScrollExtent < 0) return;
      setState(() {
        _transcriptSplit = 0;
        _transcriptSnapshot = const [];
        transcriptEpoch++;
      });
      scrollController.jumpTo(0);
      settleScrollToBottom();
    });
  }

  /// Height of row `i` as the list last reported it (`extentOf` of
  /// [buildAnchoredTranscript]); a rough default before the first build.
  double Function(int index) _rowExtent = (int _) => 120;

  /// Rough height of the rows below the center line.
  double _rowsBelowLineExtent() {
    final int count = transcriptRows.length;
    double sum = 0;
    for (int i = _transcriptSplit; i < count; i++) {
      sum += _rowExtent(i);
    }
    return sum;
  }

  /// Gap between the list's top padding and a row brought there by
  /// [scrollToRow] (24 px from the top of a list without a header).
  static const double rowJumpGap = 14;

  /// How far before its target a long jump lands, as a share of the
  /// viewport, to glide the last stretch in the direction of travel.
  static const double rowJumpLeadIn = 0.4;

  /// Bring row [index] to the top of the list.
  ///
  /// A row that is built and at most two screens away is animated to. A
  /// far row is not scrolled to at all: a sliver list cannot place row 40
  /// without laying out every row between it and the rows it has, so the
  /// old jump laid out (built, parsed, measured) the whole chat in one frame
  /// (300 ms in a profile build, over a second in debug, for 330 rows).
  /// Instead the transcript is split again AT the row: the row becomes the
  /// first one below the center line, the rows before it grow upwards from
  /// there, and the list lands a little before the row and glides the last
  /// [rowJumpLeadIn] of a screen to it. Only the rows on screen are built.
  ///
  /// [rowKey] is the key the row carries when built (the turn rail's); it
  /// tells a near row from a far one.
  Future<void> scrollToRow(int index, {GlobalKey? rowKey}) async {
    if (!mounted || !scrollController.hasClients) return;
    final ScrollPosition position = scrollController.position;
    final double viewport = position.viewportDimension;
    final double wantedTop = transcriptTopInset + rowJumpGap;

    final RenderObject? row = rowKey?.currentContext?.findRenderObject();
    if (row is RenderBox && row.attached && row.hasSize) {
      final RenderAbstractViewport rowViewport = RenderAbstractViewport.of(row);
      final double exact =
          rowViewport.getOffsetToReveal(row, 0).offset - wantedTop;
      if ((exact - position.pixels).abs() <= viewport * 2 ||
          !anchoredTranscript) {
        await position.animateTo(
          exact.clamp(position.minScrollExtent, position.maxScrollExtent),
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
        return;
      }
    }
    final List<Map<String, String>> rows = transcriptRows;
    if (!anchoredTranscript || index < 0 || index >= rows.length) return;

    // Up or down? Where the row's top lies relative to the center line,
    // by the row heights, against the top of the view.
    double rowTop = 0;
    if (index < _transcriptSplit) {
      for (int i = index; i < _transcriptSplit; i++) {
        rowTop -= _rowExtent(i);
      }
    } else {
      for (int i = _transcriptSplit; i < index; i++) {
        rowTop += _rowExtent(i);
      }
    }
    final double viewTop =
        position.pixels - (_transcriptSplit > 0 ? viewport : 0);
    final bool up = rowTop < viewTop;

    // Split at the row. Its top is the center line, which an anchor of 1
    // puts at the bottom edge of the view at offset 0; the first row of a
    // chat starts the plain top-aligned list instead.
    setState(() {
      _transcriptSplit = index;
      _transcriptSnapshot = List<Map<String, String>>.of(rows.take(index));
      transcriptEpoch++;
    });
    final double target = index > 0 ? viewport - wantedTop : 0;
    final double lead = viewport * rowJumpLeadIn;
    if (position is ScrollPositionWithSingleContext) position.goIdle();
    // Quietly, like a thread switch: the offset belongs to the slivers of
    // the next layout, not to the ones on screen now.
    position.correctPixels(up ? target + lead : math.max(0, target - lead));
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !scrollController.hasClients) return;
    final ScrollPosition after = scrollController.position;
    await after.animateTo(
      target.clamp(after.minScrollExtent, after.maxScrollExtent),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  /// The anchored transcript: history above the center line, new rows below.
  ///
  /// [itemCount] may exceed the rows (a trailing typing row); indices at and
  /// above [split] always go below the line.
  ///
  /// [extentOf] (the row's measured or estimated height, see
  /// `row_extent_cache.dart`) gives both slivers a stable length; without
  /// it Flutter extrapolates from the rows laid out right now, and the
  /// scrollbar thumb changes size on every scroll.
  Widget buildAnchoredTranscript({
    required int split,
    required int itemCount,
    required EdgeInsets padding,
    required IndexedWidgetBuilder itemBuilder,
    required ScrollCacheExtent scrollCacheExtent,
    required bool addAutomaticKeepAlives,
    double Function(int index)? extentOf,
  }) {
    if (extentOf != null) _rowExtent = extentOf;
    SliverChildBuilderDelegate delegate(
      NullableIndexedWidgetBuilder builder,
      int count,
      int Function(int j) row,
    ) {
      final double Function(int index)? extent = extentOf;
      if (extent == null) {
        return SliverChildBuilderDelegate(
          builder,
          childCount: count,
          addAutomaticKeepAlives: addAutomaticKeepAlives,
          addRepaintBoundaries: false,
        );
      }
      return CachedExtentChildDelegate(
        builder,
        childCount: count,
        extentOf: (int j) => extent(row(j)),
        addAutomaticKeepAlives: addAutomaticKeepAlives,
        addRepaintBoundaries: false,
      );
    }

    return CustomScrollView(
      controller: scrollController,
      center: _kTranscriptCenterKey,
      // With history above the line the line sits at the bottom edge; without
      // any, it is the top of an ordinary list.
      anchor: split > 0 ? 1.0 : 0.0,
      scrollCacheExtent: scrollCacheExtent,
      slivers: <Widget>[
        SliverPadding(
          key: ValueKey<String>('chat-transcript-history-$transcriptEpoch'),
          // The far end of an upward sliver is the visual top.
          padding: EdgeInsets.fromLTRB(
            padding.left,
            split > 0 ? padding.top : 0,
            padding.right,
            0,
          ),
          sliver: SliverList(
            delegate: delegate(
              (BuildContext context, int j) =>
                  itemBuilder(context, split - 1 - j),
              split,
              (int j) => split - 1 - j,
            ),
          ),
        ),
        SliverPadding(
          key: _kTranscriptCenterKey,
          padding: EdgeInsets.fromLTRB(
            padding.left,
            split > 0 ? 0 : padding.top,
            padding.right,
            padding.bottom,
          ),
          sliver: SliverList(
            delegate: delegate(
              (BuildContext context, int j) => itemBuilder(context, split + j),
              math.max(0, itemCount - split),
              (int j) => split + j,
            ),
          ),
        ),
      ],
    );
  }

  /// Whether the scroll-to-bottom FAB is currently visible.
  ///
  /// A notifier, not State: the button only appears once the reader is
  /// [showScrollButtonDistance] up, which is a few frames into every scroll
  /// up. A setState there rebuilt the whole chat screen (composer, app bar,
  /// every visible row) in the middle of the drag, the frame the owner felt
  /// as the lag at the start of the scroll. Only the button listens now
  /// (`ValueListenableBuilder` at the button in each screen).
  final ValueNotifier<bool> scrollToBottomVisible = ValueNotifier<bool>(false);

  bool get showScrollToBottom => scrollToBottomVisible.value;
  set showScrollToBottom(bool value) => scrollToBottomVisible.value = value;

  @override
  void dispose() {
    _wheelLogTimer?.cancel();
    scrollToBottomVisible.dispose();
    super.dispose();
  }

  /// Whether the view is pinned to the bottom. When true, new content and a
  /// growing composer keep the latest message in view; when false the user has
  /// scrolled up and is left alone.
  bool isStickyBottom = true;

  /// The reader moved up from the bottom and has not come back to it. Within
  /// the last few pixels the distance alone cannot tell "resting at the
  /// bottom" from "just started to scroll up": a wheel step of 5 px was
  /// called "at the bottom", and the next frame jumped back down. The list
  /// then never moved at all (CHAT-438).
  bool _leftBottom = false;

  /// The message currently pinned to the top of the viewport, if any.
  ///
  /// Sending a message puts that message at the top and leaves it there while
  /// the answer streams in underneath, the way a reader would hold a page
  /// still to read down it. Without the pin the list stays glued to the
  /// bottom and the question the answer belongs to scrolls off the top after
  /// the first few lines.
  final GlobalKey pinnedTopKey = GlobalKey(debugLabel: 'chat pinned message');

  /// True while a message is pinned. The stream must not pull the list back
  /// to the bottom while it is.
  bool hasTopPin = false;

  /// Room added under the last message so the pinned one can actually reach
  /// the top: without it the list has nothing left to scroll and the message
  /// stops halfway. Zero when nothing is pinned.
  double pinnedExtraSpace = 0;

  /// Put the message carrying [pinnedTopKey] at the top of the viewport.
  ///
  /// Call it right after the message is added, inside or straight after the
  /// setState that adds it. The room is reserved first and the scroll happens
  /// a frame later, once the list has been laid out with that room.
  void pinMessageToTop() {
    if (!mounted || !scrollController.hasClients) return;
    setState(() {
      hasTopPin = true;
      // A viewport of slack is all the pin can ever need: the message goes
      // from wherever it is to the top, which is at most one viewport.
      pinnedExtraSpace = scrollController.position.viewportDimension;
      // The stream keeps its hands off the scroll position from here.
      isStickyBottom = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final BuildContext? target = pinnedTopKey.currentContext;
      if (target == null || !scrollController.hasClients) return;
      // Measured, not `Scrollable.ensureVisible`: in the anchored transcript
      // (a center sliver) ensureVisible put the offset at the center line,
      // so a send moved the list UP, away from the new message (CHAT-118).
      // The row's distance from the top of the list's viewport is the
      // distance to scroll.
      final RenderObject? row = target.findRenderObject();
      final RenderObject? list = Scrollable.of(target).context
          .findRenderObject();
      if (row is! RenderBox || list is! RenderBox || !row.attached) return;
      final double dy = row.localToGlobal(Offset.zero, ancestor: list).dy;
      final ScrollPosition position = scrollController.position;
      // The list's top padding is the room under the floating header.
      final double to = (position.pixels + dy - transcriptTopInset).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if ((to - position.pixels).abs() < 0.5) return;
      scrollController.animateTo(
        to,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    });
  }

  /// Drop the pin and the room it reserved.
  void clearTopPin() {
    if (!hasTopPin && pinnedExtraSpace == 0) return;
    if (!mounted) {
      hasTopPin = false;
      pinnedExtraSpace = 0;
      return;
    }
    setState(() {
      hasTopPin = false;
      pinnedExtraSpace = 0;
    });
  }

  /// Real measured height of the composer (search bar + disclaimer + banners),
  /// fed by a `MeasureSize` wrapper so the list's reserved bottom space tracks
  /// the composer as it grows multi-line. 0 until the first layout pass.
  double composerHeight = 0;

  /// Recomputes FAB visibility and sticky-bottom state from current scroll
  /// metrics. Safe to call from a scroll listener or a layout-metrics
  /// notification.
  void onScrollChanged() {
    if (!scrollController.hasClients) return;
    final position = scrollController.position;
    final distanceToBottom = position.maxScrollExtent - position.pixels;
    // If the whole chat fits on screen (nothing to scroll) the button is
    // always useless — hide it unconditionally. Without this guard, a short
    // chat whose maxScrollExtent briefly grows during layout (e.g. when an
    // AI message finishes streaming and the input shifts) can leave the
    // button stuck visible even though the user is already at the end.
    // `> minScrollExtent`, not `> 0`: an anchored transcript keeps its
    // history at negative offsets. For the plain list the minimum is 0.
    final hasScrollableContent =
        position.maxScrollExtent > position.minScrollExtent;

    bool nextShowScrollButton = showScrollToBottom;
    if (!hasScrollableContent) {
      nextShowScrollButton = false;
    } else if (!showScrollToBottom &&
        distanceToBottom > showScrollButtonDistance) {
      nextShowScrollButton = true;
    } else if (showScrollToBottom &&
        distanceToBottom < hideScrollButtonDistance) {
      nextShowScrollButton = false;
    }

    // Sticky-bottom follows the user's INTENT, not just the distance.
    //
    // Distance alone loses the argument against a streaming message. The list
    // grows every frame, so `onScrollChanged` runs every frame; a reader who
    // scrolls up 50px is still inside the 100px band, stays "sticky", and
    // `pinToBottomDuringStream` yanks them back down on the next token. To
    // escape they would have to out-drag the token stream by 100px in a single
    // gesture. That is the jump people report.
    //
    // `userScrollDirection` says who moved the list. In a non-reversed list
    // `forward` means the content moved down — the reader pulled towards
    // earlier messages. One tick of it is enough to let go, at any distance;
    // a growing message never reports it, because growth is not a scroll.
    final pulledTowardsHistory =
        position.userScrollDirection == ScrollDirection.forward;

    if (distanceToBottom < 0.5 ||
        position.userScrollDirection == ScrollDirection.reverse) {
      _leftBottom = false;
    } else if (pulledTowardsHistory) {
      _leftBottom = true;
    }

    bool nextStickyBottom = isStickyBottom;
    if (distanceToBottom < 8 && !_leftBottom) {
      // At the bottom, whatever brought us here (including a fling that ran
      // all the way down): pin again, so new content keeps arriving in view.
      nextStickyBottom = true;
      // And the reader has read past the pinned message, so the room held
      // open for it is no longer doing anything. Dropping it here is the one
      // moment it cannot yank the text out from under them: they are already
      // at the end of it.
      if (hasTopPin) {
        WidgetsBinding.instance.addPostFrameCallback((_) => clearTopPin());
      }
    } else if (pulledTowardsHistory || distanceToBottom > 100) {
      nextStickyBottom = false;
    }

    final buttonChanged = nextShowScrollButton != showScrollToBottom;
    final stickyChanged = nextStickyBottom != isStickyBottom;
    if (!buttonChanged && !stickyChanged) return;

    if (buttonChanged) {
      showScrollToBottom = nextShowScrollButton;
      unawaited(
        DiagnosticsLogService.info(
          'chat_ui',
          'Scroll threshold toggled',
          data: {
            'show_scroll_button': nextShowScrollButton,
            'distance_to_bottom': distanceToBottom.round(),
            'pixels': position.pixels.round(),
            'max_scroll_extent': position.maxScrollExtent.round(),
            'show_threshold': showScrollButtonDistance.round(),
            'hide_threshold': hideScrollButtonDistance.round(),
          },
        ),
      );
    }
    if (stickyChanged) {
      isStickyBottom = nextStickyBottom;
    }
  }

  /// For a [ScrollMetricsNotification]: the list's size or extent changed
  /// without the user scrolling. The keyboard opened, the composer grew, the
  /// disclaimer appeared, a card expanded, an image sized itself.
  ///
  /// A layout change is not the reader's intent, so it never lets go of the
  /// bottom. [onScrollChanged] alone would read the new distance (often more
  /// than 100 px after the keyboard opens) as "scrolled up" and unpin the
  /// list, and the last message stayed behind the composer. Here a list that
  /// was pinned follows the new bottom at once.
  void onScrollMetricsChanged() {
    if (!mounted || !scrollController.hasClients) return;
    final ScrollPosition position = scrollController.position;
    if (isStickyBottom &&
        !hasTopPin &&
        !position.isScrollingNotifier.value &&
        position.maxScrollExtent - position.pixels > 0.5) {
      scrollController.jumpTo(position.maxScrollExtent);
    }
    onScrollChanged();
  }

  /// Fed by `MeasureSize` wrapping the composer. When the input grows
  /// (multi-line text, attachments, banners) the reserved bottom space must
  /// grow with it, and if we're pinned to the bottom we re-scroll so the last
  /// message stays visible above the larger composer.
  void onComposerHeightChanged(Size size) {
    if (!mounted) return;
    if ((size.height - composerHeight).abs() < 0.5) return;
    final bool grew = size.height > composerHeight;
    // Decided now, before the new padding lays out: that layout moves the
    // bottom away by the growth, and the scroll listener would then call the
    // reader "not at the bottom" any more.
    final bool follow = grew && isStickyBottom && !hasTopPin;
    setState(() {
      composerHeight = size.height;
    });
    if (!follow) return;
    // Not scrollChatToBottom: its "near the bottom" test (100 px) fails for
    // exactly the big growths, an attached picture adds about 110 px, and
    // the last message (its sources row) stayed behind the composer.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;
      final ScrollPosition position = scrollController.position;
      if (position.isScrollingNotifier.value) return;
      isStickyBottom = true;
      if ((position.maxScrollExtent - position.pixels).abs() > 0.5) {
        scrollController.jumpTo(position.maxScrollExtent);
      }
    });
  }

  bool _pinPostFrameScheduled = false;
  bool _metricsPostFrameScheduled = false;

  /// Coalesced post-frame wrapper around [onScrollMetricsChanged] for
  /// `NotificationListener<ScrollMetricsNotification>` so multiple layout
  /// notifications in one frame only run a single callback.
  void scheduleScrollMetricsChanged() {
    if (_metricsPostFrameScheduled) return;
    _metricsPostFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _metricsPostFrameScheduled = false;
      if (mounted) onScrollMetricsChanged();
    });
  }

  /// Lightweight per-token pin used during streaming. Unlike
  /// [scrollChatToBottom] (which animates and would stack/jank when fired on
  /// every token) this does a single coalesced post-frame jump to the
  /// freshly-grown bottom, and bails out if the user has scrolled away or is
  /// actively dragging the list.
  void pinToBottomDuringStream() {
    // A message pinned to the top outranks the bottom pin: the reader asked
    // to watch the answer arrive under their question, not to be dragged
    // along behind the last token.
    if (hasTopPin) return;
    if (!isStickyBottom) return;
    if (_pinPostFrameScheduled) return;
    _pinPostFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pinPostFrameScheduled = false;
      if (!mounted || !scrollController.hasClients) return;
      if (!isStickyBottom) return;
      final position = scrollController.position;
      if (position.isScrollingNotifier.value) return;
      // Second guard, for the cases `isScrollingNotifier` misses: it is false
      // between a drag ending and its ballistic starting, and a mouse-wheel
      // tick moves the list without ever being an "activity". Both are moments
      // where a jump would fight the reader.
      if (position.userScrollDirection == ScrollDirection.forward) return;
      if ((position.maxScrollExtent - position.pixels).abs() > 0.5) {
        scrollController.jumpTo(position.maxScrollExtent);
      }
    });
  }

  void scrollChatToBottom({bool animate = true, bool force = false}) {
    if (!mounted) return;
    // Same rule as the stream pin, and for the same reason — except for a
    // forced call, which is the reader pressing the button or opening a chat.
    if (!force && hasTopPin) return;
    if (!force && !isStickyBottom) return;

    // Instant jump (e.g. opening an existing chat): ListView.builder only
    // reports an *estimated* maxScrollExtent from the items laid out so far,
    // and async-sized content (images, code blocks) can grow it over several
    // frames. A single post-frame jump lands short of the real bottom, so
    // settle across a few frames until the extent stops growing.
    if (force && !animate) {
      if (anchoredTranscript) {
        _anchorTranscriptAtBottom();
        return;
      }
      settleScrollToBottom();
      return;
    }

    // The jump button from far up an anchored history: jump, and restart the
    // history sliver at its newest row. Animating (or jumping with the old
    // children kept) would build every row between here and there.
    // After a jump to a row ([scrollToRow]) the newest rows sit below the
    // center line, where reaching the end would walk them all: anchor the
    // thread at its bottom again instead.
    if (force && anchoredTranscript && scrollController.hasClients) {
      final ScrollPosition position = scrollController.position;
      final double distance = position.maxScrollExtent - position.pixels;
      if (distance > position.viewportDimension * 3) {
        if (_rowsBelowLineExtent() > position.viewportDimension * 2) {
          _anchorTranscriptAtBottom();
          return;
        }
        if (_transcriptSplit > 0) {
          setState(() => transcriptEpoch++);
          scrollController.jumpTo(position.maxScrollExtent);
          settleScrollToBottom();
          return;
        }
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;
      // Honour an in-progress scroll only for passive (non-forced) calls; a
      // forced scroll-to-bottom (button press, chat open) must win regardless.
      if (!force && scrollController.position.isScrollingNotifier.value) return;

      final position = scrollController.position;
      final isNearBottom = position.maxScrollExtent - position.pixels < 100;

      if (force || isNearBottom) {
        if (animate) {
          scrollController.animateTo(
            position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        } else {
          scrollController.jumpTo(position.maxScrollExtent);
        }
      }
    });
  }

  /// Settle at the bottom once an answer is finished, for a reader who
  /// followed it there.
  ///
  /// The last token is not the last layout: code blocks measure themselves,
  /// images arrive, the tool cards collapse. A single animated scroll aims at
  /// the estimated extent of that moment and ends up short, which reads as
  /// "it stopped just before the end". Settling re-jumps until the extent
  /// stops growing.
  void settleScrollToBottomIfSticky() {
    if (!mounted || hasTopPin || !isStickyBottom) return;
    settleScrollToBottom();
  }

  /// Jump to the bottom, then keep re-jumping on subsequent frames until the
  /// scroll extent stabilises. ListView.builder grows its *estimated*
  /// maxScrollExtent as it lays out more items / async-sized content, so a
  /// single jump on chat open often stops short of the real bottom.
  void settleScrollToBottom({double lastExtent = -1, int attempt = 0}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;
      // The reader started to scroll up between two of these frames.
      if (attempt > 0 && _leftBottom) return;
      final position = scrollController.position;
      final target = position.maxScrollExtent;

      if ((target - position.pixels).abs() > 0.5) {
        scrollController.jumpTo(target);
      }

      // Stop once the extent stops growing (or after a bounded number of
      // frames, to avoid looping forever on pathological layouts).
      final bool stable = (target - lastExtent).abs() < 0.5;
      if (stable || attempt >= 10) return;
      settleScrollToBottom(lastExtent: target, attempt: attempt + 1);
    });
  }
}

const ValueKey<String> _kTranscriptCenterKey = ValueKey<String>(
  'chat-transcript-center',
);

/// A [ScrollController] whose initial offset is read when a position is
/// created, not fixed at construction, and whose positions glide on a mouse
/// wheel ([SmoothWheelScrollPosition]).
class _TranscriptScrollController extends ScrollController {
  _TranscriptScrollController(this._initialOffset, {this.onWheel});

  final double Function() _initialOffset;
  final ValueChanged<double>? onWheel;

  @override
  double get initialScrollOffset => _initialOffset();

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => SmoothWheelScrollPosition(
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    oldPosition: oldPosition,
    debugLabel: debugLabel,
    onWheel: onWheel,
  );
}

/// Wheel notches shorter than this are passed straight through: they come
/// from a high-resolution wheel or a touchpad that already sends a smooth
/// stream of small steps.
const double kSmoothWheelMinDelta = 12;

/// Time constant of a wheel glide: each frame covers the share
/// `1 - e^(-dt / tau)` of the way left, so a notch is 95 % done after three
/// of these (about 135 ms), close to Chromium's smooth scroll.
const Duration kSmoothWheelTau = Duration(milliseconds: 45);

/// Longest a wheel glide runs before it lands on its target. A notch that
/// arrives mid-glide moves the target, not the clock, so a long turn of the
/// wheel is several glides back to back.
const Duration kSmoothWheelMaxGlide = Duration(milliseconds: 600);

/// A scroll position that glides a mouse-wheel notch instead of jumping.
///
/// Flutter moves the list by the whole notch in one frame: on Linux GTK
/// reports a notch as 53 px, so a turning wheel moved the chat 53 px, stood
/// still for two or three frames, and moved 53 px again (measured: 62 % of
/// the frames inside a wheel scroll did not move at all). Browsers and
/// native apps glide each notch over a few frames. Here a notch moves the
/// glide's target, and every frame closes a fixed share of the gap. A notch
/// that arrives mid-glide only moves the target further, so a turning wheel
/// gives one steady motion: no restart, no standing frame.
class SmoothWheelScrollPosition extends ScrollPositionWithSingleContext {
  SmoothWheelScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
    this.onWheel,
  });

  /// Told about every wheel step before it moves the list.
  final ValueChanged<double>? onWheel;

  @override
  void pointerScroll(double delta) {
    onWheel?.call(delta);
    if (delta.abs() < kSmoothWheelMinDelta) {
      super.pointerScroll(delta);
      return;
    }
    final ScrollActivity? current = activity;
    final double from = current is _WheelGlideActivity
        ? current.target
        : pixels;
    final double target = (from + delta).clamp(
      minScrollExtent,
      maxScrollExtent,
    );
    if ((target - pixels).abs() < 0.5) return;
    // Same direction bookkeeping as the plain wheel: the chat reads it to
    // tell a reader who scrolls up from a list that only grows.
    updateUserScrollDirection(
      delta > 0 ? ScrollDirection.reverse : ScrollDirection.forward,
    );
    if (current is _WheelGlideActivity) {
      current.target = target;
    } else {
      beginActivity(_WheelGlideActivity(this, target, context.vsync));
    }
  }
}

/// The glide of [SmoothWheelScrollPosition]: eases [pixels] towards a
/// target that the next notch may move.
class _WheelGlideActivity extends ScrollActivity {
  _WheelGlideActivity(this._position, this._target, TickerProvider vsync)
    : super(_position) {
    _ticker = vsync.createTicker(_tick)..start();
  }

  final SmoothWheelScrollPosition _position;

  /// Where the glide ends. A new notch moves it and restarts the clock of
  /// [kSmoothWheelMaxGlide].
  double get target => _target;
  double _target;
  set target(double value) {
    _target = value;
    _retargeted = true;
  }

  bool _retargeted = false;
  Duration _legStart = Duration.zero;

  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _velocity = 0;

  void _tick(Duration elapsed) {
    // The first tick of a ticker reports zero time; count it as one frame,
    // or the first frame of every glide would stand still.
    if (_retargeted) {
      _retargeted = false;
      _legStart = elapsed;
    }
    double dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (dt <= 0) dt = 1 / 60;
    final double from = _position.pixels;
    final double tau = kSmoothWheelTau.inMicroseconds / 1e6;
    double next = from + (target - from) * (1 - math.exp(-dt / tau));
    // A glide is a few frames long. One that has not landed after
    // [kSmoothWheelMaxGlide] (layout keeps correcting the offset while rows
    // above get their real height) lands now instead of ticking on.
    final bool done =
        (target - next).abs() < 0.5 ||
        elapsed - _legStart >= kSmoothWheelMaxGlide;
    if (done) next = target;
    _velocity = (next - from) / dt;
    final double overscroll = delegate.setPixels(next);
    if (done || overscroll.abs() > 0) delegate.goBallistic(0);
  }

  @override
  bool get isScrolling => true;

  // A wheel glide never blocks the transcript: hover, clicks and the next
  // notch keep working while it runs. With `true` every row ignored the
  // pointer for as long as a glide lasted, which a reader felt as a frozen
  // chat (Sidekick, both panes folded).
  @override
  bool get shouldIgnorePointer => false;

  @override
  double get velocity => _velocity;

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}
