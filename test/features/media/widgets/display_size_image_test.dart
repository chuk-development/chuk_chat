// Thumbnails decode at the size they are shown (CHAT-246).
//
// `DisplaySizeImage` decodes a picture for its box at the screen's density:
// for `cover` the short side still fills the box (no upscaled, blurry
// crop), for `contain` the limiting side matches, and it never scales up.

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:chuk_chat/features/media/widgets/display_size_image.dart';

Uint8List _png(int w, int h) =>
    img.encodePng(img.Image(width: w, height: h), level: 1);

void main() {
  group('targetSize', () {
    test('cover: the short side fills the box', () {
      final ui.TargetImageSize wide = DisplaySizeImage.targetSize(
        4000,
        3000,
        width: 80,
        height: 80,
        cover: true,
      );
      expect(wide.width, 107);
      expect(wide.height, 80);
      final ui.TargetImageSize tall = DisplaySizeImage.targetSize(
        3000,
        4000,
        width: 80,
        height: 80,
        cover: true,
      );
      expect(tall.width, 80);
      expect(tall.height, 107);
    });

    test('contain: the limiting side matches the box', () {
      final ui.TargetImageSize s = DisplaySizeImage.targetSize(
        4000,
        3000,
        width: 1088,
        height: 640,
      );
      expect(s.height, 640);
      expect(s.width, 854);
    });

    test('width only (fitWidth)', () {
      final ui.TargetImageSize s = DisplaySizeImage.targetSize(
        4000,
        3000,
        width: 1472,
      );
      expect(s.width, 1472);
      expect(s.height, 1104);
    });

    test('never scales up', () {
      final ui.TargetImageSize s = DisplaySizeImage.targetSize(
        60,
        40,
        width: 128,
        height: 128,
        cover: true,
      );
      expect(s.width, 60);
      expect(s.height, 40);
    });
  });

  test('forBox rounds device pixels up to the step and keeps dpr >= 1', () {
    final ImageProvider p = DisplaySizeImage.forBox(
      MemoryImage(Uint8List(0)),
      logicalWidth: 40,
      logicalHeight: 40,
      devicePixelRatio: 2.625,
      cover: true,
    );
    expect(p, isA<DisplaySizeImage>());
    expect((p as DisplaySizeImage).width, 112); // 105 -> 112 (16 px step)
    expect(p.height, 112);
    final DisplaySizeImage low = DisplaySizeImage.forBox(
      MemoryImage(Uint8List(0)),
      logicalWidth: 100,
      devicePixelRatio: 0.75,
    ) as DisplaySizeImage;
    expect(low.width, 112); // 100 at dpr 1, not 75
    final ImageProvider none = DisplaySizeImage.forBox(
      MemoryImage(Uint8List(0)),
      logicalWidth: double.infinity,
      devicePixelRatio: 2,
    );
    expect(none, isA<MemoryImage>());
  });

  testWidgets('a 4000x3000 photo in a 40 px chip decodes to cover its '
      'device pixels, not to 4000x3000', (WidgetTester tester) async {
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final Uint8List photo =
        await tester.runAsync(() async => _png(4000, 3000)) as Uint8List;
    final ImageProvider provider = DisplaySizeImage.forBox(
      MemoryImage(photo),
      logicalWidth: 40,
      logicalHeight: 40,
      devicePixelRatio: 2,
      cover: true,
    );
    await tester.pumpWidget(
      Center(
        child: Image(image: provider, width: 40, height: 40, fit: BoxFit.cover),
      ),
    );
    await tester.runAsync(() async {
      final ImageStream stream = provider.resolve(ImageConfiguration.empty);
      final Completer<void> done = Completer<void>();
      stream.addListener(ImageStreamListener((_, _) => done.complete()));
      await done.future;
    });
    await tester.pump();
    final RenderImage render = tester.renderObject(find.byType(RawImage));
    final ui.Image decoded = render.image!;
    // 80 device px (a 16 px step); the short side fills it.
    expect(decoded.height, 80);
    expect(decoded.width, 107);
    expect(decoded.height, greaterThanOrEqualTo(40 * 2));
    expect(decoded.width * decoded.height * 4, lessThan(100 * 1024));
  });
}
