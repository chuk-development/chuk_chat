// lib/platform_specific/chat/row_extent_cache.dart
//
// Measured row heights for the chat list, kept per message, so the list's
// total length (and with it the scrollbar thumb) stays put while scrolling.
//
// Why: a lazy SliverList only knows the rows it has laid out. Flutter's
// default guess for the rest is "the average height of the rows laid out
// right now, times the rows left". Every scroll changes which rows those are
// (a code block, a short "ok", a folded tool block), so the guess, the
// maxScrollExtent and the scrollbar thumb changed size and place on every
// frame. T3 Code's list (LegendList) keeps each row's measured size by key
// and uses an estimate only for rows it never saw; this is the same idea:
// every row reports its height once laid out, and the rest of the list is
// the sum of those heights, with a per-row estimate only for rows never
// built.

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Heights of laid-out rows by row key, for one list at one width.
///
/// It also learns how far the rough per-row estimate
/// ([estimateChatRowExtent]) is off on this screen (CHAT-260): the font, the
/// column width and the bubble chrome differ between desktop, phone and
/// tests, and a fixed px-per-character guess was half of the real height on
/// the owner's desktop. Rows never laid out are then counted as
/// `estimate * [estimateScale]`, so the list's length is close to right from
/// the first screen on, and the scrollbar thumb stops shrinking while the
/// reader scrolls up through a chat for the first time.
class RowExtentCache {
  final Map<String, double> _extents = <String, double>{};
  final Map<String, double> _estimates = <String, double>{};
  double _width = -1;
  double _measuredSum = 0;
  double _estimateSum = 0;

  /// Bounds of [estimateScale]: one odd row (a huge table, a picture) must
  /// not blow up the guess for the whole rest of the chat.
  static const double minScale = 0.5;
  static const double maxScale = 4;

  /// The measured height of [key], or null when it was never laid out at
  /// the current width.
  double? operator [](String? key) => key == null ? null : _extents[key];

  /// How many rows have a height (tests).
  int get length => _extents.length;

  /// Measured height over estimated height of the rows laid out so far
  /// (only rows recorded with an estimate count); 1 before the first one.
  double get estimateScale {
    if (_estimateSum <= 0 || _measuredSum <= 0) return 1;
    return (_measuredSum / _estimateSum).clamp(minScale, maxScale);
  }

  /// The height of [key]: measured, else [estimate] corrected by
  /// [estimateScale].
  double extentOr(String? key, double estimate) =>
      this[key] ?? estimate * estimateScale;

  /// Record that [key] is [height] tall at [width]. A new width drops every
  /// height measured at the old one: text wraps differently. [estimate] is
  /// what [estimateChatRowExtent] said for the row; it feeds
  /// [estimateScale].
  void record(String key, double width, double height, {double? estimate}) {
    if ((width - _width).abs() > 0.5) {
      _clearHeights();
      _width = width;
    }
    final double? oldHeight = _extents[key];
    final double? oldEstimate = _estimates.remove(key);
    if (oldHeight != null && oldEstimate != null) {
      _measuredSum -= oldHeight;
      _estimateSum -= oldEstimate;
    }
    _extents[key] = height;
    if (estimate != null && estimate > 0) {
      _estimates[key] = estimate;
      _measuredSum += height;
      _estimateSum += estimate;
    }
  }

  void _clearHeights() {
    _extents.clear();
    _estimates.clear();
    _measuredSum = 0;
    _estimateSum = 0;
  }

  /// Forget everything (a different chat opened).
  void clear() {
    _clearHeights();
    _width = -1;
  }
}

/// Rough height of a chat row that was never laid out.
///
/// Only rows the reader has not reached yet use it, and each is replaced by
/// its real height the first time it is built. The numbers: the row's chrome
/// (padding, the action bar), the text at about one line per 95 characters
/// in the 760 px column, a folded tool block and a picture. The caller
/// scales it by [RowExtentCache.estimateScale], so only the proportions
/// between rows matter here.
double estimateChatRowExtent(
  Map<String, String> row, {
  double pxPerChar = 0.3,
}) {
  final int chars = row['text']?.length ?? 0;
  final bool user = row['sender'] == 'user';
  double height = user ? 64 : 72;
  height += chars * pxPerChar;
  final String? tools = row['toolCalls'];
  if (tools != null && tools.length > 2) height += 36;
  // A picture tile is about 280 px tall whatever the text (CHAT-260).
  final String? images = row['images'];
  if (images != null && images.length > 2) height += 280;
  return math.min(height, 4000);
}

/// A [SliverChildBuilderDelegate] that tells the sliver how long the rows
/// after the laid-out ones are: their measured heights from a
/// [RowExtentCache], else [extentOf]'s estimate. With it the list's length
/// only changes when a row is measured for the first time or changes size,
/// not on every scroll.
class CachedExtentChildDelegate extends SliverChildBuilderDelegate {
  CachedExtentChildDelegate(
    super.builder, {
    required int super.childCount,
    required this.extentOf,
    super.addAutomaticKeepAlives,
    super.addRepaintBoundaries,
  });

  /// Height of the child at [index]: measured, or estimated.
  final double Function(int index) extentOf;

  @override
  double? estimateMaxScrollOffset(
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) {
    final int count = childCount ?? 0;
    double rest = 0;
    for (int i = lastIndex + 1; i < count; i++) {
      rest += extentOf(i);
    }
    return trailingScrollOffset + rest;
  }
}

/// Test hook: called with every row height a [RowExtentReporter] records.
/// Tests use it to find rows that change height after their first layout.
@visibleForTesting
void Function(String rowKey, double height)? debugRowExtentObserver;

/// Reports its child's height to [cache] under [rowKey] after each layout.
/// No rebuild, no notification: the height is read by the next layout's
/// [CachedExtentChildDelegate.estimateMaxScrollOffset].
class RowExtentReporter extends SingleChildRenderObjectWidget {
  const RowExtentReporter({
    super.key,
    required this.cache,
    required this.rowKey,
    this.estimate,
    required Widget super.child,
  });

  final RowExtentCache cache;
  final String rowKey;

  /// The row's rough height ([estimateChatRowExtent]), to calibrate
  /// [RowExtentCache.estimateScale]. Null: the row does not count.
  final double? estimate;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderRowExtentReporter(cache, rowKey, estimate: estimate);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderRowExtentReporter renderObject,
  ) {
    renderObject
      ..cache = cache
      ..rowKey = rowKey
      ..estimate = estimate;
  }
}

/// The render object of [RowExtentReporter].
class RenderRowExtentReporter extends RenderProxyBox {
  /// Reports to [cache] under [rowKey].
  RenderRowExtentReporter(this.cache, this.rowKey, {this.estimate});

  /// Where the height goes.
  RowExtentCache cache;

  /// The row's key in [cache].
  String rowKey;

  /// The row's rough height, see [RowExtentReporter.estimate].
  double? estimate;

  @override
  void performLayout() {
    super.performLayout();
    if (constraints.hasBoundedWidth) {
      cache.record(
        rowKey,
        constraints.maxWidth,
        size.height,
        estimate: estimate,
      );
      debugRowExtentObserver?.call(rowKey, size.height);
    }
  }
}
