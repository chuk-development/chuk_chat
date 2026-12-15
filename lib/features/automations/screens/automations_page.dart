import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/agents/services/agents_webhooks_service.dart';
import 'package:chuk_chat/features/automations/services/automations_source.dart';
import 'package:chuk_chat/features/automations/services/agents_automation.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/features/automations/widgets/automation_card.dart';
import 'package:chuk_chat/features/automations/widgets/automation_editor_sheet.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/features/settings/widgets/settings_list_view.dart';
import 'package:chuk_chat/features/agents/widgets/webhooks_section.dart';

/// Every automation of the host, grouped by the agent that owns it, with
/// Pause / Resume / Cancel. The user manages all of them here; an agent only
/// ever sees its own through its tools.
///
/// The list comes from the host (`automation_list`) when the page opens and on
/// pull-to-refresh; every `automation` event updates a row live. The page
/// carries the same shape as the other settings pages: one heading (the app
/// bar's), one explanation, then groups of equal rows.
class AutomationsPage extends StatefulWidget {
  const AutomationsPage({
    super.key,
    AutomationsSource? source,
    this.sessionKey,
    this.chatName,
    this.webhooks,
  }) : _injectedSource = source;

  final AutomationsSource? _injectedSource;

  /// The server half of webhook automations; defaults to the app's.
  final AgentsWebhooksService? webhooks;

  /// Null is the global account view; chat settings always supply a scope.
  final String? sessionKey;
  final String? chatName;

  @override
  State<AutomationsPage> createState() => _AutomationsPageState();
}

class _AutomationsPageState extends State<AutomationsPage> {
  late final AutomationsSource _source =
      widget._injectedSource ?? AutomationsSource.instance;

  bool _refreshing = false;
  bool _offline = false;
  bool _showFinished = false;

  /// The webhook list, reloaded after a new webhook automation.
  final GlobalKey<WebhooksSectionState> _webhooksKey =
      GlobalKey<WebhooksSectionState>();

  @override
  void initState() {
    super.initState();
    _source.attach();
    _source.addListener(_onChanged);
    _refresh();
  }

  @override
  void dispose() {
    _source.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    final sent = await _source.refresh(sessionKey: widget.sessionKey);
    if (!mounted) return;
    setState(() {
      _refreshing = false;
      _offline = !sent;
    });
  }

  Future<void> _control(AgentsAutomation a, String action) async {
    final sent = await _source.control(a.id, action);
    // A cancelled webhook automation takes its server URL with it
    // (docs/WIRE_CONTRACT.md, "Inbound webhooks", App work 6).
    final String? hookId = a.webhookId;
    if (sent && action == 'cancel' && a.isWebhook && hookId != null) {
      try {
        await (widget.webhooks ?? AgentsWebhooksService.instance).delete(
          hookId,
        );
      } on AgentsWebhookException {
        // The section still lists it; delete stays possible there.
      }
      unawaited(_webhooksKey.currentState?.reload());
    }
    if (!mounted || sent) return;
    AppNotifications.show(
      context,
      AppLocalizations.of(context)?.automationNotConnected ??
          'Not connected to the host',
    );
  }

  // ── F2: automations + cost totals ──
  /// The agents a new automation can belong to on the global page: every
  /// name the host sent, plus every session that already has a row.
  Map<String, String> _agentChoices() {
    final choices = <String, String>{..._source.agentNames};
    for (final a in _source.all) {
      choices.putIfAbsent(a.sessionKey, () => _source.agentName(a.sessionKey));
    }
    return choices;
  }

  Future<void> _create() async {
    final saved = await showAutomationEditor(
      context,
      sessionKey: widget.sessionKey,
      agents: widget.sessionKey == null
          ? _agentChoices()
          : const <String, String>{},
      source: _source,
      webhooks: widget.webhooks,
    );
    if (!mounted || saved == null) return;
    if (saved.isWebhook) unawaited(_webhooksKey.currentState?.reload());
    AppNotifications.show(
      context,
      AppLocalizations.of(context)?.automationSaved ?? 'Saved',
    );
  }

  Future<void> _edit(AgentsAutomation a) async {
    final saved = await showAutomationEditor(
      context,
      existing: a,
      source: _source,
    );
    if (!mounted || saved == null) return;
    AppNotifications.show(
      context,
      AppLocalizations.of(context)?.automationSaved ?? 'Saved',
    );
  }
  // ── end F2 ──

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final AppLocalizations l = l10n ?? AppLocalizations(const Locale('en'));
    // One row per automation. A restarted watcher leaves its old row behind,
    // and showing both is what made the same automation read as two.
    final all = _source.distinct
        .where(
          (a) => widget.sessionKey == null || a.sessionKey == widget.sessionKey,
        )
        .toList();
    final finished = all.where((a) => a.isOver).toList();
    final shown = _showFinished ? all : all.where((a) => !a.isOver).toList();
    final groups = <String, List<AgentsAutomation>>{};
    for (final a in shown) {
      groups.putIfAbsent(a.sessionKey, () => <AgentsAutomation>[]).add(a);
    }
    return FloatingPageScaffold(
      appBar: FloatingAppBar(
        // The bar carries the name of the page. Repeating it as a heading in
        // the body says the same thing twice.
        title: Text(l10n?.automationsTitle ?? 'Automations'),
        actions: <Widget>[
          FloatingHeaderButton(
            key: const ValueKey<String>('automations-new'),
            icon: Icons.add,
            tooltip: l10n?.automationNew ?? 'New automation',
            onPressed: _create,
          ),
          FloatingHeaderButton(
            icon: Icons.refresh,
            tooltip: l10n?.refresh ?? 'Refresh',
            onPressed: _refreshing ? null : _refresh,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        // The house scroll container for a settings page: it lays every row
        // out up front, so the scrollbar does not resize while you scroll.
        child: SettingsListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            // CHAT-199: localised, and it names webhooks too.
            ExpressiveInfoCard(
              key: const ValueKey<String>('automations-intro'),
              icon: Icons.schedule,
              text: widget.sessionKey != null
                  ? l.automationsIntroChat(
                      widget.chatName ?? l.automationsThisChat,
                    )
                  : l.automationsIntroAll,
            ),
            if (_offline) ...[
              const SizedBox(height: 12),
              ExpressiveInfoCard(
                icon: Icons.cloud_off_outlined,
                text: l.automationsOffline,
              ),
            ],
            if (shown.isEmpty && !_refreshing)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  _source.listed(widget.sessionKey)
                      ? l.automationsEmpty
                      : l.automationsWaiting,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final entry in groups.entries) ...[
              ExpressiveSectionHeader(_source.agentName(entry.key)),
              ExpressiveGroup(
                children: [
                  for (final a in entry.value)
                    AutomationCard(
                      key: ValueKey<String>('automation-${a.id}'),
                      automation: a,
                      onPause: () => _control(a, 'pause'),
                      onResume: () => _control(a, 'resume'),
                      onCancel: () => _control(a, 'cancel'),
                      onEdit: a.isOver || a.isWatcher ? null : () => _edit(a),
                    ),
                ],
              ),
            ],
            WebhooksSection(
              key: _webhooksKey,
              sessionKey: widget.sessionKey,
              service: widget.webhooks,
              source: _source,
            ),
            if (finished.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: Center(
                  child: TextButton.icon(
                    onPressed: () =>
                        setState(() => _showFinished = !_showFinished),
                    icon: AppIcon(
                      _showFinished ? Icons.expand_less : Icons.expand_more,
                    ),
                    label: Text(
                      _showFinished
                          ? l.automationsHideFinished
                          : l.automationsShowFinished(finished.length),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
