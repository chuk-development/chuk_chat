// lib/shared/feedback/app_notification.dart
//
// The one thing the app uses to say something to the reader.
//
// Before this there were a hundred-odd bare `showSnackBar` calls, each
// building its own SnackBar, and they had drifted: some floating, some glued
// to the bottom edge as a full-bleed rectangle, different radii, different
// text weights. A shared *style* is not enough to stop that — the next call
// site writes its own SnackBar again. So the pill is a widget, and every
// message goes through it.
//
// The SnackBar underneath is only the mechanism: it is made transparent and
// flat, and [AppNotification] paints everything that is visible.

import 'package:flutter/material.dart';

import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/layout/floating_chrome_surface.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

/// What kind of thing happened. Picks the glyph and the accent down the side.
enum AppNotificationKind {
  /// Something happened, nothing is wrong.
  info,

  /// It worked.
  success,

  /// It did not work.
  error,
}

/// The floating pill the app talks to the reader in.
///
/// Same language as the rest of the floating chrome: a fill one step off the
/// page, a large radius, no border and no shadow. The only thing added is a
/// coloured glyph, because a message that reports a failure has to be
/// recognisable as one before it is read.
class AppNotification extends StatelessWidget {
  const AppNotification({
    super.key,
    required this.message,
    this.kind = AppNotificationKind.info,
    this.icon,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final AppNotificationKind kind;
  final IconData? icon;

  /// The one thing the reader can do about it — "Undo", "Retry". Null for a
  /// message that is only a message.
  final String? actionLabel;
  final VoidCallback? onAction;

  IconData get _glyph => switch (kind) {
    AppNotificationKind.info => Icons.info_outline_rounded,
    AppNotificationKind.success => Icons.check_circle_outline_rounded,
    AppNotificationKind.error => Icons.error_outline_rounded,
  };

  Color _glyphColor(ThemeData theme) => switch (kind) {
    AppNotificationKind.info => theme.resolvedIconColor.withValues(alpha: 0.7),
    AppNotificationKind.success => theme.m3.success,
    AppNotificationKind.error => theme.colorScheme.error,
  };

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final action = actionLabel;
    return FloatingChromeSurface(
      radius: 16,
      baseColor: theme.m3.surfaceContainerHigh,
      fillAlpha: 1,
      padding: action == null
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 9)
          : const EdgeInsets.fromLTRB(12, 3, 5, 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(icon ?? _glyph, size: 17, color: _glyphColor(theme)),
          const SizedBox(width: 8),
          Expanded(
            child: OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              spacing: 8,
              overflowAlignment: OverflowBarAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(
                    vertical: action == null ? 0 : 6,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.25,
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      child: Text(
                        message,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.resolvedIconColor,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ),
                ),
                if (action != null)
                  TextButton(
                    onPressed: onAction,
                    style: TextButton.styleFrom(
                      foregroundColor: theme.accentForegroundOn(
                        theme.m3.surfaceContainerHigh,
                      ),
                      textStyle: theme.textTheme.labelLarge,
                      minimumSize: const Size(40, 34),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: const StadiumBorder(),
                    ),
                    child: Text(action),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Scaffold gives the bar the full window width. Shrink the actual Material
/// and its swipe target, so the space beside the notice still takes taps.
class _CompactBar extends SnackBar {
  const _CompactBar({
    super.key,
    super.animation,
    required super.content,
    required super.duration,
  }) : super(behavior: SnackBarBehavior.floating);

  @override
  SnackBar withAnimation(Animation<double> newAnimation, {Key? fallbackKey}) =>
      _CompactBar(
        key: key ?? fallbackKey,
        animation: newAnimation,
        content: content,
        duration: duration,
      );

  @override
  State<SnackBar> createState() => _CompactBarState();
}

class _CompactBarState extends State<SnackBar> {
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final phone = MobileLayout.isPhoneWidth(size.width);
    final inset = kSidebarCardInset + (phone ? kPhoneSidebarExtraInset : 0);
    // Keep the open panel's edges even while the sidebar folds to a rail.
    return Align(
      alignment: Alignment.bottomLeft,
      heightFactor: 1,
      child: SizedBox(
        width: phone ? double.infinity : kDesktopSidebarWidth,
        child: SnackBar(
          animation: widget.animation,
          duration: widget.duration,
          behavior: SnackBarBehavior.floating,
          // Leave the account row and composer controls reachable.
          margin: EdgeInsets.fromLTRB(
            inset,
            0,
            inset,
            phone || size.height < 400 ? 12 : 76,
          ),
          backgroundColor: Colors.transparent,
          elevation: 0,
          padding: EdgeInsets.zero,
          dismissDirection: DismissDirection.horizontal,
          content: widget.content,
        ),
      ),
    );
  }
}

/// The SnackBar an [AppNotification] travels in.
///
/// Exposed for the handful of callers that hold a messenger captured before
/// an await and build the bar themselves. Everything else goes through
/// [AppNotifications].
SnackBar appNotificationSnackBar({
  required String message,
  AppNotificationKind kind = AppNotificationKind.info,
  Duration duration = const Duration(seconds: 2),
  IconData? icon,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  return _CompactBar(
    content: AppNotification(
      icon: icon,
      message: message,
      kind: kind,
      actionLabel: actionLabel,
      onAction: onAction,
    ),
    duration: duration,
  );
}

/// How a message reaches the screen.
///
/// Always through here, never by building a SnackBar at the call site.
abstract final class AppNotifications {
  /// Show [message]. Anything already on screen is dismissed first, so two
  /// messages in a row do not queue up behind each other while the reader
  /// waits for the second one.
  static ScaffoldFeatureController<SnackBar, SnackBarClosedReason> show(
    BuildContext context,
    String message, {
    AppNotificationKind kind = AppNotificationKind.info,
    Duration duration = const Duration(seconds: 2),
    IconData? icon,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return showOn(
      ScaffoldMessenger.of(context),
      message,
      kind: kind,
      icon: icon,
      duration: duration,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// [show] for a caller that captured the messenger before an await, where
  /// touching the [BuildContext] again would be unsafe.
  static ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showOn(
    ScaffoldMessengerState messenger,
    String message, {
    AppNotificationKind kind = AppNotificationKind.info,
    Duration duration = const Duration(seconds: 2),
    IconData? icon,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    messenger.clearSnackBars();
    return messenger.showSnackBar(
      appNotificationSnackBar(
        message: message,
        kind: kind,
        icon: icon,
        duration: duration,
        actionLabel: actionLabel,
        onAction: onAction,
      ),
    );
  }

  /// A failure. Longer on screen, because there is usually something to read.
  static ScaffoldFeatureController<SnackBar, SnackBarClosedReason> error(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 4),
    String? actionLabel,
    VoidCallback? onAction,
  }) => show(
    context,
    message,
    kind: AppNotificationKind.error,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
  );

  /// It worked.
  static ScaffoldFeatureController<SnackBar, SnackBarClosedReason> success(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 2),
  }) => show(
    context,
    message,
    kind: AppNotificationKind.success,
    duration: duration,
  );
}
