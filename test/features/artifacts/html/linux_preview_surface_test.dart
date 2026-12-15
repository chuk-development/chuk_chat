import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/html/linux_preview_surface.dart';

void main() {
  test('hiding GTK keeps the last viewport, clip and rounded geometry', () {
    final frames = PreviewGeometry();
    const right = Rect.fromLTWH(655, 103, 604, 597);
    const clip = Rect.fromLTWH(655, 111, 600, 580);
    final rounded = [RRect.fromRectAndRadius(clip, const Radius.circular(8))];
    PreviewFrame? hide() =>
        frames.resolve(Rect.zero, Rect.zero, const [], visible: false);
    expect(hide(), isNull);
    final visible = frames.resolve(right, clip, rounded, visible: true);
    expect(visible?.visible, isTrue);
    final covered = hide();
    expect(covered?.bounds, right);
    expect(covered?.clip, clip);
    expect(covered?.rounded, rounded);
    expect(covered?.visible, isFalse);
    expect(hide(), isNull);

    const resized = Rect.fromLTWH(472, 98, 783, 544);
    expect(
      frames.resolve(resized, resized, const [], visible: true)?.visible,
      isTrue,
    );
    expect(hide()?.bounds, resized);
  });

  test('a detached or clipped view cannot reset another tab to the origin', () {
    final a = PreviewGeometry();
    final b = PreviewGeometry();
    const first = Rect.fromLTWH(531, 61, 481, 240);
    const second = Rect.fromLTWH(531, 315, 481, 240);
    a.resolve(first, first, const [], visible: true);
    b.resolve(second, second, const [], visible: true);
    expect(
      a.resolve(Rect.zero, Rect.zero, const [], visible: true)?.bounds,
      first,
    );
    final hidden = b.resolve(second, first, const [], visible: true);
    expect(hidden?.bounds, second);
    expect(hidden?.visible, isFalse);
  });
}
