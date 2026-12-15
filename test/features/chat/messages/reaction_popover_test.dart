import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/messages/reaction_popover.dart';

void main() {
  const Size size = Size(332, 132);
  const Size screen = Size(1280, 800);

  test('sits above the pointer, centred on it', () {
    final Offset at = reactionPopoverOrigin(
      pointer: const Offset(640, 400),
      size: size,
      screen: screen,
    );
    expect(at.dx, 640 - size.width / 2);
    expect(at.dy + size.height, lessThanOrEqualTo(400));
  });

  test('goes below the pointer when there is no room above', () {
    final Offset at = reactionPopoverOrigin(
      pointer: const Offset(640, 40),
      size: size,
      screen: screen,
    );
    expect(at.dy, greaterThan(40));
  });

  test('never leaves the window', () {
    for (final Offset pointer in const <Offset>[
      Offset(0, 0),
      Offset(1280, 0),
      Offset(0, 800),
      Offset(1280, 800),
    ]) {
      final Offset at = reactionPopoverOrigin(
        pointer: pointer,
        size: size,
        screen: screen,
      );
      final Rect box = at & size;
      expect(box.left, greaterThanOrEqualTo(0), reason: '$pointer');
      expect(box.top, greaterThanOrEqualTo(0), reason: '$pointer');
      expect(box.right, lessThanOrEqualTo(screen.width), reason: '$pointer');
      expect(box.bottom, lessThanOrEqualTo(screen.height), reason: '$pointer');
    }
  });
}
