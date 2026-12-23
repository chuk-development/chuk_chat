// lib/features/office/widgets/office_unavailable.dart
//
// What the Office screen shows when it cannot show the editor.

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/icons/huge_icon.dart';

enum OfficeUnavailableReason {
  /// assets/office/ is empty: the build did not run
  /// scripts/build_office_bundle.sh.
  noBundle,

  /// No WebView on this device (Linux without WebKitGTK, widget tests).
  noWebView,

  /// The WebView or the bundle server failed to start.
  failed,

  /// The web build of the app.
  web,
}

class OfficeUnavailable extends StatelessWidget {
  const OfficeUnavailable({super.key, required this.reason});

  final OfficeUnavailableReason reason;

  static String messageFor(OfficeUnavailableReason reason, {bool de = true}) =>
      switch (reason) {
        OfficeUnavailableReason.noBundle =>
          de
              ? 'Diese App wurde ohne Office gebaut.'
              : 'This build of the app has no Office.',
        OfficeUnavailableReason.noWebView =>
          de
              ? 'Auf diesem Gerät gibt es keine WebView für Office.'
              : 'This device has no web view for Office.',
        OfficeUnavailableReason.failed =>
          de
              ? 'Office konnte nicht starten. Bitte erneut öffnen.'
              : 'Office could not start. Please open it again.',
        OfficeUnavailableReason.web =>
          de
              ? 'Office gibt es im Web als eigene Seite.'
              : 'On the web, Office is its own site.',
      };

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool de = Localizations.maybeLocaleOf(context)?.languageCode == 'de';
    return Center(
      key: ValueKey<String>('office-unavailable-${reason.name}'),
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            HugeIcon(
              HugeIcons.file01,
              size: 40,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text(
              messageFor(reason, de: de),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
