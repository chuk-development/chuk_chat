// lib/shared/browser/linux_webview.dart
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

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_local_server.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';

enum HtmlFallbackReason { unavailable, renderFailed, serverFailed }

class LinuxWebView extends StatelessWidget {
  const LinuxWebView.html({
    super.key,
    required this.html,
    this.captureKey,
    this.reason = HtmlFallbackReason.unavailable,
  });

  final String html;
  final GlobalKey? captureKey;
  final HtmlFallbackReason reason;

  Future<void> _openInBrowser(BuildContext context, String error) async {
    try {
      final server = await ArtifactLocalServer.shared();
      if (!context.mounted) return;
      final url = server.register(
        html,
        lifetime: ArtifactLocalServer.browserPageLifetime,
      );
      bool launched = false;
      try {
        launched = await launchUrl(url, mode: LaunchMode.externalApplication);
        if (launched) return;
      } finally {
        if (!launched) server.unregister(url);
      }
    } catch (_) {
      // The desktop may have no browser, or the loopback server may be down.
    }
    if (context.mounted) {
      AppNotifications.show(context, error, kind: AppNotificationKind.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (
      label,
      setup,
      failed,
      server,
      error,
    ) = switch (Localizations.localeOf(context).languageCode) {
      'de' => (
        'Im Browser öffnen',
        'Für die Vorschau in der App brauchst du WebKitGTK 4.1. Installiere das passende Paket und starte die App neu.',
        'Die Vorschau konnte nicht geladen werden.',
        'Der lokale Vorschau-Server konnte nicht starten.',
        'Die Seite konnte nicht im Browser geöffnet werden.',
      ),
      'es' => (
        'Abrir en el navegador',
        'La vista previa en la aplicación requiere WebKitGTK 4.1. Instala el paquete de tu sistema y reinicia la aplicación.',
        'No se pudo cargar la vista previa.',
        'No se pudo iniciar el servidor de vista previa local.',
        'No se pudo abrir la página en el navegador.',
      ),
      'fr' => (
        'Ouvrir dans le navigateur',
        'L’aperçu dans l’application nécessite WebKitGTK 4.1. Installez le paquet adapté et relancez l’application.',
        'Impossible de charger l’aperçu.',
        'Impossible de démarrer le serveur d’aperçu local.',
        'Impossible d’ouvrir la page dans le navigateur.',
      ),
      'pt' => (
        'Abrir no navegador',
        'A prévia no aplicativo requer WebKitGTK 4.1. Instale o pacote do seu sistema e reinicie o aplicativo.',
        'Não foi possível carregar a prévia.',
        'Não foi possível iniciar o servidor de prévia local.',
        'Não foi possível abrir a página no navegador.',
      ),
      _ => (
        'Open in browser',
        'In-app preview needs WebKitGTK 4.1. Install the package for your system and restart the app.',
        'The preview could not load.',
        'The local preview server could not start.',
        'Could not open the page in your browser.',
      ),
    };
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              HugeIcon(
                HugeIcons.globe02,
                size: 32,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: ExpressiveButton(
                  dense: true,
                  label: label,
                  onTap: () => unawaited(_openInBrowser(context, error)),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                switch (reason) {
                  HtmlFallbackReason.unavailable => setup,
                  HtmlFallbackReason.renderFailed => failed,
                  HtmlFallbackReason.serverFailed => server,
                },
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              if (reason == HtmlFallbackReason.unavailable) ...[
                const SizedBox(height: 8),
                SelectableText(
                  'Debian / Ubuntu   libwebkit2gtk-4.1-0\n'
                  'Fedora   webkit2gtk4.1\n'
                  'Arch   webkit2gtk-4.1',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
