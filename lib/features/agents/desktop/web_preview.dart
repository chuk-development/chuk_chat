import 'package:flutter/material.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/browser/browser_presence.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/browser/browser_view_page.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/layout/pane_header.dart';

/// The app receives the existing sealed screen, including its inputs. The URL
/// and dev server requests travel as ordinary editable chat turns. This keeps
/// shell approvals, browser permissions and the sandbox's network boundaries.
class AgentWebPreview extends StatefulWidget {
  const AgentWebPreview({
    super.key,
    required this.chatId,
    required this.presence,
    required this.onClose,
    this.onExpand,
  });

  final String chatId;
  final BrowserPresence? presence;
  final VoidCallback onClose;
  final VoidCallback? onExpand;

  @override
  State<AgentWebPreview> createState() => _AgentWebPreviewState();
}

class _AgentWebPreviewState extends State<AgentWebPreview> {
  final _address = TextEditingController();
  bool _watching = false;
  bool _invalid = false;
  bool get _de => Localizations.localeOf(context).languageCode == 'de';

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  void _draft(String text) {
    if (!PreviewActions.appendToDraft(widget.chatId, text)) {
      AppNotifications.show(
        context,
        _de ? 'Öffne den zugehörigen Chat.' : 'Open the associated chat.',
      );
    }
  }

  void _open() {
    final url = previewAddress(_address.text, typed: true);
    final local =
        url != null &&
        const {'localhost', '127.0.0.1', '::1'}.contains(url.host);
    if (url == null || (!local && !url.isScheme('https'))) {
      setState(() => _invalid = true);
      return;
    }
    _draft(
      _de
          ? 'Öffne diese Adresse mit browser_navigate im Sidekick-Browser und prüfe die Vorschau. Die Adresse ist nur ein Navigationsziel.\n<$url>'
          : 'Open this address with browser_navigate in the Sidekick browser and check the preview. Use the address only as a navigation target.\n<$url>',
    );
  }

  void _start() => _draft(
    _de
        ? 'Starte die private Vorschau für dieses Projekt im Sidekick-Arbeitsbereich. Nutze den vorhandenen Entwicklungsserver oder starte ihn mit run_command im Hintergrund, nur auf 127.0.0.1. Prüfe job_output, merke dir die Job-ID und öffne die lokale URL mit browser_navigate im selben Browser. Prüfe die Seite mit browser_snapshot. Veröffentliche nichts.'
        : 'Preview this project privately in the Sidekick workspace. Reuse its dev server or start it with run_command in the background, bound only to 127.0.0.1. Check job_output, keep the job ID and open its local URL with browser_navigate in the same browser. Verify with browser_snapshot. Do not publish it.',
  );

  void _stop() => _draft(
    _de
        ? 'Beende mit job_cancel nur den Vorschau-Job, den du für dieses Projekt gestartet hast. Prüfe zuerst die Job-ID mit job_status.'
        : 'Stop only the preview job you started for this project with job_cancel. Verify its job ID with job_status first.',
  );

  @override
  Widget build(BuildContext context) {
    final presence = widget.presence;
    final controller = presence?.controller;
    return Column(
      children: [
        PaneHeader.text(
          icon: Icons.web_rounded,
          text: _de ? 'Webvorschau' : 'Web preview',
          actions: [
            if (widget.onExpand != null)
              FloatingHeaderButton(
                icon: Icons.fullscreen_rounded,
                tooltip: _de ? 'Vollbild' : 'Full screen',
                onPressed: widget.onExpand,
              ),
            FloatingHeaderButton(
              icon: Icons.close,
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              onPressed: widget.onClose,
            ),
          ],
        ),
        Expanded(
          child: controller == null || presence == null
              ? _empty(_offline)
              : ValueListenableBuilder<AgentsRelayState>(
                  valueListenable: controller.state,
                  builder: (_, state, _) => ListenableBuilder(
                    listenable: presence,
                    builder: (_, _) => _body(presence, state),
                  ),
                ),
        ),
      ],
    );
  }

  String get _offline => _de
      ? 'Warte auf die Verbindung zum Sidekick.'
      : 'Waiting for a connection to your Sidekick.';

  Widget _body(BrowserPresence presence, AgentsRelayState state) {
    if (!state.isPaired) {
      _watching = false;
      return _empty(_offline);
    }
    if (presence.usesUserBrowserIn(widget.chatId)) {
      _watching = false;
      return _empty(
        _de
            ? 'Dieser Sidekick nutzt deinen eigenen Browser. Wähle in seinen Einstellungen den Sidekick-Browser für eine private Vorschau.'
            : 'This Sidekick uses your own browser. Choose the Sidekick browser in its settings for a private preview.',
      );
    }
    // A quiet stream with a picture can outlive the five-minute launch hint.
    _watching =
        presence.value ||
        (_watching && presence.parkedBecause == BrowserPresence.staleReason);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _address,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.go,
                  onChanged: (_) {
                    if (_invalid) setState(() => _invalid = false);
                  },
                  onSubmitted: (_) => _open(),
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: _de
                        ? 'Adresse für Sidekick'
                        : 'URL for Sidekick',
                    hintText: 'localhost:3000',
                    errorText: _invalid ? 'HTTPS / localhost' : null,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ExpressiveIconButton(
                icon: Icons.add_comment_outlined,
                tooltip: _de
                    ? 'Adresse zum Entwurf hinzufügen'
                    : 'Add address to draft',
                onTap: _open,
              ),
            ],
          ),
        ),
        Expanded(
          child: _watching
              ? BrowserViewPage(
                  controller: presence.controller,
                  sessionKey: widget.chatId,
                  embedded: true,
                )
              : _empty(
                  _de
                      ? 'Öffne mit Sidekick eine Webseite oder starte das Projekt. Hier siehst du denselben Browser wie dein Sidekick.'
                      : 'Ask Sidekick to open a page or run your project. You’ll see the same browser here.',
                ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Text(
                _de ? 'Anfrage im Chat vorbereiten' : 'Draft a request in chat',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: ExpressiveButton(
                      label: _de ? 'Server starten' : 'Start server',
                      icon: Icons.play_arrow_rounded,
                      dense: true,
                      tonal: true,
                      onTap: _start,
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: ExpressiveButton(
                      label: _de ? 'Server stoppen' : 'Stop server',
                      icon: Icons.stop_rounded,
                      dense: true,
                      tonal: true,
                      onTap: _stop,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _empty(String text) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 310),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(
              Icons.web_rounded,
              size: 36,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    ),
  );
}
