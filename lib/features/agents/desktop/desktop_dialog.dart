/// Sheets and centred dialogs of the Agents half.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/shared/components/app_sheet.dart';

/// Whether [context] is laid out as the desktop (not the phone).
bool isAgentsDesktop(BuildContext context) => !MobileLayout.isPhone(context);

/// The app's sheet ([showAppSheet]) for a widget that builds its own
/// [AppSheetFrame].
Future<T?> showAgentsSheetOrDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) => showAppSheet<T>(context, builder: builder);

/// The dialog frame of the app's sheet, under its old name.
typedef AgentsDesktopDialog = AppSheetDialog;
