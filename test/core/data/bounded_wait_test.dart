import 'dart:async';

import 'package:chuk_chat/core/data/bounded_wait.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('returns true as soon as the future completes', () async {
    final Stopwatch sw = Stopwatch()..start();
    final bool done = await waitAtMost(
      Future<void>.delayed(const Duration(milliseconds: 5)),
      const Duration(seconds: 5),
    );
    expect(done, isTrue);
    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('returns false at the cap when the future hangs', () async {
    final Completer<void> never = Completer<void>();
    final Stopwatch sw = Stopwatch()..start();
    final bool done = await waitAtMost(
      never.future,
      const Duration(milliseconds: 20),
    );
    expect(done, isFalse);
    expect(sw.elapsed, greaterThanOrEqualTo(const Duration(milliseconds: 20)));
  });

  test('an error counts as finished and is not rethrown', () async {
    final bool done = await waitAtMost(
      Future<void>.error(StateError('boom')),
      const Duration(seconds: 5),
    );
    expect(done, isTrue);
  });

  test('a late completion after the cap is harmless', () async {
    final Completer<void> late = Completer<void>();
    final bool done = await waitAtMost(
      late.future,
      const Duration(milliseconds: 5),
    );
    expect(done, isFalse);
    late.complete();
    await Future<void>.delayed(const Duration(milliseconds: 5));
  });
}
