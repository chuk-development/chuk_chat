/// Expressive feedback: the floating pill toast.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/feedback/app_notification.dart';

/// A floating pill toast — the expressive replacement for a flat SnackBar.
void pillToast(BuildContext context, String message, {IconData? icon}) {
  AppNotifications.show(
    context,
    message,
    icon: icon,
    duration: const Duration(milliseconds: 1800),
  );
}
