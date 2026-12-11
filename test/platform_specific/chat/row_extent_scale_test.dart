// CHAT-260: rows never laid out are estimated with a scale learned from the
// rows that were, so the chat list's length (and the scrollbar thumb) is
// close to right before the reader has seen every row.

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/platform_specific/chat/row_extent_cache.dart';

void main() {
  test('scale is 1 until a row with an estimate is measured', () {
    final RowExtentCache cache = RowExtentCache();
    expect(cache.estimateScale, 1);
    cache.record('a', 760, 400);
    expect(cache.estimateScale, 1, reason: 'no estimate given');
    expect(cache.extentOr('b', 100), 100);
  });

  test('unmeasured rows follow the measured / estimated ratio', () {
    final RowExtentCache cache = RowExtentCache()
      ..record('a', 760, 400, estimate: 200)
      ..record('b', 760, 200, estimate: 100);
    expect(cache.estimateScale, closeTo(2, 1e-9));
    expect(cache.extentOr('c', 150), closeTo(300, 1e-9));
    // A measured row keeps its own height.
    expect(cache.extentOr('a', 999), 400);
  });

  test('a row laid out again replaces its old share of the scale', () {
    final RowExtentCache cache = RowExtentCache()
      ..record('a', 760, 400, estimate: 200)
      ..record('a', 760, 400, estimate: 200)
      ..record('a', 760, 400, estimate: 200);
    expect(cache.estimateScale, closeTo(2, 1e-9));
    cache.record('a', 760, 300, estimate: 200);
    expect(cache.estimateScale, closeTo(1.5, 1e-9));
  });

  test('scale is clamped and resets with the width and on clear', () {
    final RowExtentCache cache = RowExtentCache()
      ..record('a', 760, 5000, estimate: 100);
    expect(cache.estimateScale, RowExtentCache.maxScale);
    cache.record('b', 500, 10, estimate: 100);
    expect(cache['a'], isNull, reason: 'new width drops old heights');
    expect(cache.estimateScale, RowExtentCache.minScale);
    cache.clear();
    expect(cache.estimateScale, 1);
    expect(cache.length, 0);
  });

  test('a picture adds to the estimate', () {
    final double plain = estimateChatRowExtent(<String, String>{
      'sender': 'user',
      'text': 'look',
    });
    final double withImage = estimateChatRowExtent(<String, String>{
      'sender': 'user',
      'text': 'look',
      'images': '["a/b.enc"]',
    });
    expect(withImage - plain, 280);
  });
}
