// lib/features/chat/composer/composer_metrics.dart

import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';

/// The numbers that make the mobile composer's action row read as one family.
class ComposerMetrics {
  const ComposerMetrics._();

  /// One size for every target in the composer action row: the plus, the mode
  /// pill, the microphone and send. The row reads as one family only if they
  /// share a number — a 36 here and a 38 there is visible, and the microphone
  /// turning into the stop target must not resize anything. Change this one
  /// constant, never a single call site.
  static const double targetSize = 40;

  /// The gap between two targets of that row. One number, so the spacing is
  /// even from the plus to send.
  static const double targetGap = 6;

  /// How far the tap area of a target reaches past its paint, at the top and
  /// at the bottom: 48 dp under a finger, nothing under a pointer.
  static double get tapSlop =>
      MobileLayout.isTouchPlatform ? (48 - targetSize) / 2 : 0;

  /// Room between the text and the action row, as painted.
  static const double rowGap = 6;

  /// Room between the last message of a thread and the top of the composer,
  /// so the last message never sits flush against the input. The phone chat
  /// and the group thread share it.
  static const double transcriptGap = 16;
}
