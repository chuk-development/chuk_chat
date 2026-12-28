import 'package:flutter/material.dart';

/// The caller supplies the warning appropriate to the view and selection.
/// Back and barrier dismissal both cancel deletion.
Future<bool> confirmImageDeletion(
  BuildContext context, {
  required String title,
  required Widget content,
  required String cancelLabel,
  required String confirmLabel,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: content,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(cancelLabel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              child: Text(confirmLabel),
            ),
          ],
        ),
      ) ??
      false;
}
