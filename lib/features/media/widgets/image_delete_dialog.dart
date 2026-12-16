import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';

/// The caller supplies the warning appropriate to the view and selection.
/// Only explicit confirmation permits deletion, including on back or dismissal.
Future<bool> confirmImageDeletion(
  BuildContext context, {
  required String title,
  required Widget content,
  required String confirmLabel,
}) async {
  final cancel = AppLocalizations.of(context)!.cancel;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: content,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              child: Text(confirmLabel),
            ),
          ],
        ),
      ) ??
      false;
}
