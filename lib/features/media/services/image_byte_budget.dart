// lib/features/media/services/image_byte_budget.dart
//
// How many bytes one attached picture may have (deepseek-harness idea 101,
// docs/OFFLINE_SEND.md "Image byte budget").
//
// The pictures of one message share one budget per request. Each picture
// gets a target size (the compressor aims for it) and a hard cap (it always
// ends at or under it). On a phone the budget is smaller: a phone is often
// on mobile data, where every megabyte costs time and a weak link drops
// large uploads.
//
// The size is set when the picture is attached: the compressed bytes are
// stored, and the same bytes go out with this message and with every later
// request of the chat (prompt cache). Nothing is compressed again at send
// time.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Target size and hard cap for one picture, in bytes.
@immutable
class ImageByteTarget {
  const ImageByteTarget({required this.targetBytes, required this.hardCapBytes})
    : assert(targetBytes > 0 && hardCapBytes >= targetBytes);

  final int targetBytes;
  final int hardCapBytes;

  @override
  bool operator ==(Object other) =>
      other is ImageByteTarget &&
      other.targetBytes == targetBytes &&
      other.hardCapBytes == hardCapBytes;

  @override
  int get hashCode => Object.hash(targetBytes, hardCapBytes);

  @override
  String toString() => 'ImageByteTarget($targetBytes, cap $hardCapBytes)';
}

abstract final class ImageByteBudget {
  static const int _mb = 1024 * 1024;
  static const int _kb = 1024;

  /// Bytes of all pictures of one request on a wide link (desktop, web).
  static const int wideRequestBudget = 8 * _mb;

  /// Bytes of all pictures of one request on a phone.
  static const int mobileRequestBudget = 3 * _mb;

  /// Most bytes one picture aims for on a wide link (the old fixed target).
  static const int wideImageTarget = 2 * _mb;

  /// Most bytes one picture aims for on a phone.
  static const int mobileImageTarget = 1 * _mb;

  /// A picture never aims below this, however many share the budget: under
  /// it, text in a photo stops being readable for the model.
  static const int minImageTarget = 200 * _kb;

  /// The default when no budget is set: one picture on a wide link.
  static const ImageByteTarget fallback = ImageByteTarget(
    targetBytes: wideImageTarget,
    hardCapBytes: wideImageTarget + wideImageTarget ~/ 2,
  );

  /// Whether this device counts as being on a constrained link. A phone is
  /// assumed to be on mobile data (the app has no reliable link type).
  static bool get constrainedLink =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// The target and hard cap of one picture when [imagesInRequest] pictures
  /// go out with the same message.
  ///
  /// target = request budget / pictures, between [minImageTarget] and the
  /// per-picture maximum. Hard cap = target * 1.5. The hard caps of all
  /// pictures together stay within 1.5 times the request budget, and the
  /// targets within the budget, while no picture falls under the floor.
  static ImageByteTarget forImage({
    required int imagesInRequest,
    bool? constrained,
  }) {
    final bool tight = constrained ?? constrainedLink;
    final int budget = tight ? mobileRequestBudget : wideRequestBudget;
    final int perImageMax = tight ? mobileImageTarget : wideImageTarget;
    final int count = math.max(1, imagesInRequest);
    final int target = (budget ~/ count).clamp(minImageTarget, perImageMax);
    return ImageByteTarget(
      targetBytes: target,
      hardCapBytes: target + target ~/ 2,
    );
  }

  static final Object _zoneKey = Object();

  /// The target set by [runWith] for the code running now, or null.
  static ImageByteTarget? get current {
    final Object? value = Zone.current[_zoneKey];
    return value is ImageByteTarget ? value : null;
  }

  /// Runs [body] with [target] as the size for every picture it compresses
  /// (`ImageCompressionService.compressImage`). The attach step of the
  /// composers wraps its upload in this, so the upload and offline-store
  /// seams keep their one-argument form.
  static Future<T> runWith<T>(
    ImageByteTarget target,
    Future<T> Function() body,
  ) => runZoned(body, zoneValues: <Object, Object>{_zoneKey: target});
}
