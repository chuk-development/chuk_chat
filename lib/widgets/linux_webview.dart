// lib/widgets/linux_webview.dart
//
// Browser fallback for HTML artifacts, used when no inline WebView is
// available (Linux without WebKitGTK 4.1, or an inline view that failed).
//
// A button opens the artifact in the user's default browser. The page comes
// from the app's token-protected loopback server (ArtifactLocalServer), in
// the same secure wrapper as the inline views: CSP with
// `connect-src 'none'`, the artifact in a sandboxed iframe, the shipped
// libraries from the same server. No `file://` temp file. The page expires
// after ArtifactLocalServer.browserPageLifetime.
//
// The public API — `LinuxWebView.html` — is kept so the old `-full` CEF
// variant (`ci/linux_full/`, retired) still matches the call site.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/widgets/app_notification.dart';
import 'package:chuk_chat/widgets/artifact_html/artifact_local_server.dart';
import 'package:chuk_chat/widgets/icons/icon_map.dart';

class LinuxWebView extends StatelessWidget {
  const LinuxWebView._html({
    required this.htmlContent,
    required this.captureKey,
    required this.reason,
  });

  final String htmlContent;
  final GlobalKey? captureKey;

  /// One line that says why there is no inline view.
  final String reason;

  /// Shows an "Open in browser" button for user-provided HTML.
  static Widget html({
    required String html,
    GlobalKey? captureKey,
    String? reason,
  }) => LinuxWebView._html(
    htmlContent: html,
    captureKey: captureKey,
    reason:
        reason ??
        'No embedded web view is available on this system '
            '(it needs WebKitGTK 4.1). Your default browser shows the page '
            'offline, in the same sandbox.',
  );

  Future<void> _openInBrowser(BuildContext context) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    try {
      final ArtifactLocalServer server = await ArtifactLocalServer.shared();
      final Uri url = server.register(
        htmlContent,
        lifetime: ArtifactLocalServer.browserPageLifetime,
      );
      final bool launched = await launchUrl(
        url,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        server.unregister(url);
        if (messenger != null) {
          AppNotifications.showOn(
            messenger,
            'Could not open the system browser.',
            kind: AppNotificationKind.error,
          );
        }
      }
    } catch (e) {
      if (messenger != null) {
        AppNotifications.showOn(
          messenger,
          'Open failed: ${e.runtimeType}',
          kind: AppNotificationKind.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppIcon(Icons.public, size: 48, color: Colors.grey),
            const SizedBox(height: 12),
            const Text(
              'Open this HTML in your browser',
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              reason,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => unawaited(_openInBrowser(context)),
              icon: const AppIcon(Icons.open_in_browser, size: 18),
              label: const Text('Open in browser'),
            ),
          ],
        ),
      ),
    );
  }
}
