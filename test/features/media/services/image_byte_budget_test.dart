import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:chuk_chat/features/media/services/image_byte_budget.dart';
import 'package:chuk_chat/features/media/services/image_compression_service.dart';

/// A noisy picture: noise compresses badly, so the size steps are real.
Uint8List _noisyPng(int width, int height) {
  final img.Image image = img.Image(width: width, height: height);
  final math.Random rng = math.Random(7);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      image.setPixelRgb(
        x,
        y,
        rng.nextInt(256),
        rng.nextInt(256),
        rng.nextInt(256),
      );
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('ImageByteBudget.forImage', () {
    test('one picture on a wide link keeps the old 2 MB target', () {
      final ImageByteTarget t = ImageByteBudget.forImage(
        imagesInRequest: 1,
        constrained: false,
      );
      expect(t.targetBytes, ImageByteBudget.wideImageTarget);
      expect(t.hardCapBytes, t.targetBytes + t.targetBytes ~/ 2);
      expect(t, ImageByteBudget.fallback);
    });

    test('a phone gets a smaller target for the same picture', () {
      final ImageByteTarget wide = ImageByteBudget.forImage(
        imagesInRequest: 1,
        constrained: false,
      );
      final ImageByteTarget phone = ImageByteBudget.forImage(
        imagesInRequest: 1,
        constrained: true,
      );
      expect(phone.targetBytes, ImageByteBudget.mobileImageTarget);
      expect(phone.targetBytes, lessThan(wide.targetBytes));
    });

    test('pictures of one message share the request budget', () {
      for (final bool constrained in <bool>[false, true]) {
        final int budget = constrained
            ? ImageByteBudget.mobileRequestBudget
            : ImageByteBudget.wideRequestBudget;
        for (int n = 1; n <= 10; n++) {
          final ImageByteTarget t = ImageByteBudget.forImage(
            imagesInRequest: n,
            constrained: constrained,
          );
          final bool atFloor = t.targetBytes == ImageByteBudget.minImageTarget;
          if (!atFloor) {
            expect(t.targetBytes * n, lessThanOrEqualTo(budget), reason: '$n');
          }
          expect(t.hardCapBytes, greaterThanOrEqualTo(t.targetBytes));
        }
      }
      final ImageByteTarget six = ImageByteBudget.forImage(
        imagesInRequest: 6,
        constrained: true,
      );
      expect(six.targetBytes, ImageByteBudget.mobileRequestBudget ~/ 6);
    });

    test('never under the floor, and a count of 0 counts as 1', () {
      final ImageByteTarget many = ImageByteBudget.forImage(
        imagesInRequest: 500,
        constrained: true,
      );
      expect(many.targetBytes, ImageByteBudget.minImageTarget);
      expect(
        ImageByteBudget.forImage(imagesInRequest: 0, constrained: false),
        ImageByteBudget.forImage(imagesInRequest: 1, constrained: false),
      );
    });
  });

  group('ImageByteBudget.runWith', () {
    test('sets the target for the code inside only', () async {
      const ImageByteTarget t = ImageByteTarget(
        targetBytes: 1000,
        hardCapBytes: 1500,
      );
      expect(ImageByteBudget.current, isNull);
      final ImageByteTarget? inside = await ImageByteBudget.runWith(
        t,
        () async {
          await Future<void>.delayed(Duration.zero);
          return ImageByteBudget.current;
        },
      );
      expect(inside, t);
      expect(ImageByteBudget.current, isNull);
    });
  });

  group('compressImage with a byte budget', () {
    test('the hard cap holds for a picture that compresses badly', () async {
      final Uint8List png = _noisyPng(900, 700);
      const ImageByteTarget tight = ImageByteTarget(
        targetBytes: 40 * 1024,
        hardCapBytes: 60 * 1024,
      );
      final Uint8List out = await ImageCompressionService.compressImage(
        png,
        target: tight,
      );
      expect(out.length, lessThanOrEqualTo(tight.hardCapBytes));
      expect(ImageCompressionService.detectImageFormat(out), 'jpeg');
    });

    test('the budget of runWith reaches the compressor', () async {
      final Uint8List png = _noisyPng(900, 700);
      const ImageByteTarget tight = ImageByteTarget(
        targetBytes: 40 * 1024,
        hardCapBytes: 60 * 1024,
      );
      final Uint8List out = await ImageByteBudget.runWith(
        tight,
        () => ImageCompressionService.compressImage(png),
      );
      expect(out.length, lessThanOrEqualTo(tight.hardCapBytes));
      final Uint8List loose = await ImageCompressionService.compressImage(png);
      expect(loose.length, greaterThan(out.length));
    });
  });
}
