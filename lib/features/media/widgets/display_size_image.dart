// lib/features/media/widgets/display_size_image.dart
//
// Decode a picture at the size it is shown, not at its full size (CHAT-246).
//
// A 4000x3000 photo decodes to 48 MB of pixels; shown as a 40 px chip it
// needs 80x80 device pixels. `cacheWidth` alone is not enough for a cropped
// thumbnail: with `BoxFit.cover` a wide photo decoded to the box width is
// too short and is scaled UP (blurry). [DisplaySizeImage] picks the scale
// from the picture's own size once it is known:
// - cover: both sides at least the box (the short side fills it);
// - contain (also fitWidth with no height): the side that limits the fit
//   matches the box.
// It never scales up, and the box is in device pixels, so the shown picture
// is exactly as sharp as the full decode.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// [imageProvider], decoded no larger than needed to fill a
/// [width] x [height] device-pixel box (either may be null: no limit on that
/// side). [cover] picks the scale for `BoxFit.cover`; otherwise for
/// `contain` / `fitWidth` / `fitHeight` / `scaleDown`.
class DisplaySizeImage extends ImageProvider<DisplaySizeImageKey> {
  const DisplaySizeImage(
    this.imageProvider, {
    this.width,
    this.height,
    this.cover = false,
  }) : assert(width != null || height != null),
       assert(width == null || width > 0),
       assert(height == null || height > 0);

  final ImageProvider imageProvider;
  final int? width;
  final int? height;
  final bool cover;

  /// Device pixels are rounded up to this step, so a window that resizes
  /// by a few pixels does not decode the picture again for each width.
  /// Boxes under 256 px (chips, avatars) round to [smallStep] instead: a
  /// 64 px step would decode a 40 px chip 2.5 times over.
  static const int step = 64;
  static const int smallStep = 16;

  /// The provider to draw a [logicalWidth] x [logicalHeight] box at
  /// [devicePixelRatio]; [imageProvider] itself when no side is known.
  static ImageProvider forBox(
    ImageProvider imageProvider, {
    double? logicalWidth,
    double? logicalHeight,
    required double devicePixelRatio,
    bool cover = false,
  }) {
    // Never below 1: a picture sized by its own pixels (no width/height
    // on the Image) must keep the logical size it had at full decode.
    final double dpr = math.max(1.0, devicePixelRatio);
    int? device(double? logical) {
      if (logical == null || !logical.isFinite || logical <= 0) return null;
      final int px = (logical * dpr).ceil();
      final int q = px < 256 ? smallStep : step;
      return ((px + q - 1) ~/ q) * q;
    }

    final int? w = device(logicalWidth);
    final int? h = device(logicalHeight);
    if (w == null && h == null) return imageProvider;
    return DisplaySizeImage(imageProvider, width: w, height: h, cover: cover);
  }

  /// The decoded size for a [intrinsicWidth] x [intrinsicHeight] picture.
  @visibleForTesting
  static ui.TargetImageSize targetSize(
    int intrinsicWidth,
    int intrinsicHeight, {
    int? width,
    int? height,
    bool cover = false,
  }) {
    final List<double> scales = <double>[
      if (width != null) width / intrinsicWidth,
      if (height != null) height / intrinsicHeight,
    ];
    if (scales.isEmpty || intrinsicWidth <= 0 || intrinsicHeight <= 0) {
      return ui.TargetImageSize(width: intrinsicWidth, height: intrinsicHeight);
    }
    final double s = cover ? scales.reduce(math.max) : scales.reduce(math.min);
    if (s >= 1) {
      return ui.TargetImageSize(width: intrinsicWidth, height: intrinsicHeight);
    }
    return ui.TargetImageSize(
      width: math.max(1, (intrinsicWidth * s).ceil()),
      height: math.max(1, (intrinsicHeight * s).ceil()),
    );
  }

  @override
  Future<DisplaySizeImageKey> obtainKey(ImageConfiguration configuration) {
    // Answer synchronously when the inner provider does (a MemoryImage), so
    // a cached picture still shows in the first frame.
    Completer<DisplaySizeImageKey>? completer;
    SynchronousFuture<DisplaySizeImageKey>? result;
    imageProvider.obtainKey(configuration).then((Object key) {
      final DisplaySizeImageKey k = DisplaySizeImageKey._(
        key,
        width,
        height,
        cover,
      );
      if (completer == null) {
        result = SynchronousFuture<DisplaySizeImageKey>(k);
      } else {
        completer.complete(k);
      }
    }, onError: (Object e, StackTrace s) => completer?.completeError(e, s));
    final SynchronousFuture<DisplaySizeImageKey>? sync = result;
    if (sync != null) return sync;
    completer = Completer<DisplaySizeImageKey>();
    return completer.future;
  }

  @override
  ImageStreamCompleter loadImage(
    DisplaySizeImageKey key,
    ImageDecoderCallback decode,
  ) {
    Future<ui.Codec> decodeSized(
      ui.ImmutableBuffer buffer, {
      ui.TargetImageSizeCallback? getTargetSize,
    }) {
      return decode(
        buffer,
        getTargetSize: (int w, int h) =>
            targetSize(w, h, width: width, height: height, cover: cover),
      );
    }

    return imageProvider.loadImage(key._providerKey, decodeSized);
  }

  @override
  String toString() =>
      '${objectRuntimeType(this, 'DisplaySizeImage')}'
      '($imageProvider, ${width}x$height, cover: $cover)';
}

/// Cache key of a [DisplaySizeImage]: the inner key plus the box.
@immutable
class DisplaySizeImageKey {
  const DisplaySizeImageKey._(
    this._providerKey,
    this._width,
    this._height,
    this._cover,
  );

  final Object _providerKey;
  final int? _width;
  final int? _height;
  final bool _cover;

  @override
  bool operator ==(Object other) =>
      other is DisplaySizeImageKey &&
      other._providerKey == _providerKey &&
      other._width == _width &&
      other._height == _height &&
      other._cover == _cover;

  @override
  int get hashCode => Object.hash(_providerKey, _width, _height, _cover);
}
