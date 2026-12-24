// lib/features/connectors/screens/mcp_connectors_page.dart
//
// Connectors: the servers this app can borrow tools from, and the one
// screen that connects them. A connector is a URL plus a sign-in, so the
// list is the catalogue, the registry search, and a field to paste any
// other MCP address into.
//
// One page for both builds. With FEATURE_AGENTS on, one connector serves two
// kinds of chat: an Agents thread has the paired host dial the server, and a
// chuk_chat chat calls it from this device, as in the plain build. So the page
// shows both views: it asks the host to check the servers ([McpService.probe])
// and shows what the host found, and it checks from this device too.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';

import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/features/settings/widgets/settings_list_view.dart';
import 'package:chuk_chat/features/settings/widgets/settings_search_bar.dart';
// Carries both PlatformException and the Uint8List the icon cache hands back.
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/features/connectors/screens/chukdoo_connector_page.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/connectors/chukdoo/chukdoo_connector.dart';
import 'package:chuk_chat/features/connectors/chukdoo/chukdoo_tool_bridge.dart'
    show isOfferedChukdooTool;
import 'package:chuk_chat/features/connectors/mcp/mcp_catalogue.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_connection.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_icon_cache.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_service.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

class McpConnectorsPage extends StatefulWidget {
  const McpConnectorsPage({super.key});

  @override
  State<McpConnectorsPage> createState() => _McpConnectorsPageState();
}

class _McpConnectorsPageState extends State<McpConnectorsPage> {
  final TextEditingController _search = TextEditingController();
  List<McpCatalogueEntry> _registryHits = const [];
  bool _searchingRegistry = false;

  /// The query the shown hits belong to. Without it an empty result and a
  /// registry never asked look the same, and the reader is offered a button
  /// they already pressed.
  String? _searchedQuery;

  /// The query of the search still in flight. An older answer arriving late
  /// must not take the spinner down from under the newer one.
  String? _inFlightQuery;

  @override
  void initState() {
    super.initState();
    if (agentsChatCore) {
      // Agents: ask the host what the connectors hold. The host speaks to
      // them for an Agents thread, and it is the side that lists their
      // tools; without asking, this list can only show what the last task
      // reported.
      unawaited(McpService.probe());
    }
    // Ask every stored server whether it is still there, so the list is
    // about the servers as they are and not about the tokens we kept. In the
    // Agents build too: a chuk_chat chat there calls them from this device.
    unawaited(
      McpService.load().then((_) => McpService.verifyAllReachable()).catchError(
        (Object error) {
          // The rows keep their last known state; a later open checks again.
          if (kDebugMode) {
            debugPrint(
              '[McpConnectors] reachability check failed: '
              '${error.runtimeType}',
            );
          }
        },
      ),
    );
  }

  /// What a connected row says in the Agents build, in words a reader who
  /// is not technical can act on. One line, never the technical reason (that
  /// is behind "Details" on the connector's own page).
  ///
  /// The states must not look alike: a sign-in that is running, a sign-in
  /// that worked but the host has not confirmed yet, a confirmed one, a
  /// sign-in the provider revoked (only a new sign-in helps), and a server
  /// that does not answer (nothing to do but wait).
  static _RowStatus _hostStatusOf(
    BuildContext context,
    McpConnection connection, {
    required bool connecting,
    required bool checking,
  }) {
    final AppLocalizations strings = _stringsOf(context);
    if (connecting) return _RowStatus(badge: strings.mcpStatusConnecting);
    switch (connection.errorKind) {
      case McpErrorKind.auth:
        return _RowStatus(
          line: strings.mcpStatusSignInExpired,
          action: strings.mcpActionSignInAgain,
        );
      case McpErrorKind.network:
        return _RowStatus(line: strings.mcpStatusNoAnswer);
      case McpErrorKind.other:
        return _RowStatus(line: strings.mcpStatusHostError);
      case null:
        break;
    }
    if (checking || connection.checkedAt == null) {
      // The sign-in worked; the host's confirmation is still out (or the host
      // is offline). Optimistic on purpose: this is not an error.
      return _RowStatus(
        badge: strings.mcpStatusSignedIn,
        badgeIcon: Icons.check_rounded,
        line: strings.mcpStatusChecking,
      );
    }
    return _RowStatus(
      badge: strings.mcpStatusSignedIn,
      badgeIcon: Icons.check_rounded,
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String get _query => _search.text.trim().toLowerCase();

  /// The registry is only asked once the catalogue runs dry, so typing
  /// stays instant for the names that are offered anyway.
  Future<void> _searchRegistry() async {
    final query = _query;
    if (query.length < 3) return;
    _inFlightQuery = query;
    setState(() => _searchingRegistry = true);
    final hits = await searchMcpRegistry(query);
    if (!mounted || _inFlightQuery != query) return;
    // The flag has to fall even when the reader typed on: leaving it up
    // pins a spinner over the section and the button never comes back.
    setState(() {
      _searchingRegistry = false;
      if (_query == query) {
        _registryHits = hits;
        _searchedQuery = query;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return FloatingPageScaffold(
      appBar: FloatingAppBar(
        title: const Text('Connectors'),
        // Pinned under the header, like the models page: the list scrolls
        // behind it instead of carrying the field away with it.
        bottom: PinnedSettingsSearchBar(
          controller: _search,
          hintText: 'Search connectors…',
          textInputAction: TextInputAction.search,
          onChanged: (_) => setState(() {
            _registryHits = const [];
            _searchingRegistry = false;
            _searchedQuery = null;
            _inFlightQuery = null;
          }),
          onSubmitted: (_) => _searchRegistry(),
        ),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[
          McpService.connecting,
          McpService.checking,
          ChukdooConnector.instance.state,
        ]),
        builder: (context, _) => ValueListenableBuilder<Set<String>>(
          valueListenable: McpService.unreachable,
          builder: (context, unreachable, _) => ValueListenableBuilder<List<McpConnection>>(
            valueListenable: McpService.connections,
            builder: (context, connections, _) {
              final connectedIds = {for (final c in connections) c.id};
              // The connectors our own server fronts come first: they are the
              // ones that need no browser sign-in.
              final catalogue = [...firstPartyConnectors(), ...kMcpCatalogue]
                  .where(
                    (entry) =>
                        !connectedIds.contains(entry.id) &&
                        (_query.isEmpty ||
                            entry.name.toLowerCase().contains(_query) ||
                            entry.description.toLowerCase().contains(_query)),
                  )
                  .toList();

              // Catalogue descriptions keyed by id, so a connected connector can
              // show the same subtitle line the recommended ones do (its stored
              // description is often empty).
              final descriptions = <String, String>{
                for (final e in [...firstPartyConnectors(), ...kMcpCatalogue])
                  e.id: e.description,
              };
              String? subtitleFor(McpConnection c) {
                if (c.description.isNotEmpty) return c.description;
                final d = descriptions[c.id];
                return (d != null && d.isNotEmpty) ? d : null;
              }

              // The query searches what is connected as well. A reader looking
              // for "canva" wants the one they already added, not only the ones
              // they could add — and with nothing of theirs matching, the
              // Connected section drops out instead of standing there empty.
              final List<McpConnection> visibleConnections = _query.isEmpty
                  ? connections
                  : connections
                        .where(
                          (c) =>
                              c.name.toLowerCase().contains(_query) ||
                              c.description.toLowerCase().contains(_query) ||
                              (subtitleFor(c) ?? '').toLowerCase().contains(
                                _query,
                              ),
                        )
                        .toList(growable: false);

              // The built-in Chukdoo connector: hidden when the build has no
              // chukdoo project, listed with the connected ones once paired.
              final AppLocalizations strings = _stringsOf(context);
              final chukdoo = ChukdooConnector.instance.state.value;
              final bool showChukdoo =
                  ChukdooConnector.isAvailable &&
                  (_query.isEmpty ||
                      'chukdoo'.contains(_query) ||
                      strings.chukdooConnectorSubtitle.toLowerCase().contains(
                        _query,
                      ));
              final Widget? chukdooRow = showChukdoo
                  ? _chukdooRow(strings, chukdoo)
                  : null;

              return SettingsListView(
                extraHeaderInset: kSettingsSearchBarHeight,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  if (_query.isEmpty) ...[
                    Text(
                      'Connectors let the assistant use tools and data from other '
                      'services.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.resolvedIconColor.withValues(alpha: 0.7),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],

                  if (chukdooRow != null && !chukdoo.connected) ...[
                    const ExpressiveSectionHeader('Built in'),
                    ExpressiveGroup(children: [chukdooRow]),
                  ],

                  if (visibleConnections.isNotEmpty ||
                      (chukdooRow != null && chukdoo.connected)) ...[
                    const ExpressiveSectionHeader('Connected'),
                    ExpressiveGroup(
                      children: [
                        if (chukdooRow != null && chukdoo.connected) chukdooRow,
                        for (final connection in visibleConnections)
                          if (agentsChatCore)
                            _agentsRow(
                              connection,
                              status: _hostStatusOf(
                                context,
                                connection,
                                connecting: McpService.connecting.value
                                    .contains(connection.id),
                                checking: McpService.checking.value.contains(
                                  connection.id,
                                ),
                              ),
                              // The host's line wins: it is the side that uses
                              // the connector for an Agents thread. This
                              // device's own check (a chuk_chat chat) shows
                              // only when the host has nothing to say.
                              deviceLine: unreachable.contains(connection.id)
                                  ? 'This device cannot reach the server'
                                  : null,
                              description: subtitleFor(connection),
                            )
                          else
                            _row(
                              url: connection.url,
                              icon: connection.iconUrl,
                              assetPath: bundledIconAsset(connection.id),
                              name: connection.name,
                              subtitle: unreachable.contains(connection.id)
                                  ? 'The server did not answer'
                                  : subtitleFor(connection),
                              trailing: unreachable.contains(connection.id)
                                  ? 'Offline'
                                  : '${connection.tools.length} tools',
                              onTap: () => _open(connection.id, null),
                            ),
                      ],
                    ),
                  ],

                  for (final category in kMcpCategories)
                    if (catalogue.any((e) => e.category == category)) ...[
                      ExpressiveSectionHeader(category),
                      ExpressiveGroup(
                        children: [
                          for (final entry in catalogue.where(
                            (e) => e.category == category,
                          ))
                            _row(
                              url: entry.url,
                              icon: entry.iconUrl,
                              assetPath: bundledIconAsset(entry.id),
                              name: entry.name,
                              subtitle: entry.description,
                              trailing: 'Connect',
                              onTap: () => _open(entry.id, entry),
                            ),
                        ],
                      ),
                    ],

                  if (_query.length >= 3) ...[
                    const ExpressiveSectionHeader(
                      'Verified in the MCP registry',
                    ),
                    if (_searchingRegistry)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_registryHits.isEmpty)
                      _searchedQuery == _query
                          ? Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                              child: Text(
                                'No server whose own publisher serves it. Only '
                                'servers hosted by the domain that published '
                                'them are offered here; anything else can be '
                                'added under "Add by URL".',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.resolvedIconColor.withValues(
                                    alpha: 0.7,
                                  ),
                                ),
                              ),
                            )
                          : TextButton(
                              onPressed: _searchRegistry,
                              child: const Text('Search the registry'),
                            )
                    else
                      ExpressiveGroup(
                        children: [
                          for (final entry in _registryHits)
                            if (!connectedIds.contains(entry.id))
                              _row(
                                url: entry.url,
                                name: entry.name,
                                // The publisher leads the line: the reader is
                                // about to sign in to whoever runs that domain,
                                // and the name alone does not say who that is.
                                subtitle: [
                                  if (entry.publisher != null) entry.publisher!,
                                  if (entry.description.isNotEmpty)
                                    entry.description,
                                ].join(' · '),
                                trailing: 'Connect',
                                onTap: () => _open(entry.id, entry),
                              ),
                        ],
                      ),
                  ],

                  const ExpressiveSectionHeader('Own server'),
                  ExpressiveGroup(
                    children: [
                      ExpressiveRow(
                        icon: Icons.add_link,
                        title: 'Add by URL',
                        subtitle: 'Any server that speaks MCP',
                        onTap: _addByUrl,
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _row({
    required String url,
    required String name,
    required String trailing,
    required VoidCallback onTap,
    String? icon,
    String? assetPath,
    String? subtitle,
  }) {
    return ExpressiveRow(
      title: name,
      subtitle: subtitle,
      leading: McpConnectorIcon(
        url: icon,
        assetPath: assetPath,
        serverUrl: url,
        name: name,
        size: 42,
      ),
      trailing: trailing.isEmpty ? null : ExpressiveBadge(trailing),
      onTap: onTap,
    );
  }

  /// The built-in Chukdoo connector's row: the same look as an MCP row,
  /// opening its own page.
  Widget _chukdooRow(AppLocalizations strings, ChukdooConnectorState state) {
    return ExpressiveRow(
      title: ChukdooConnector.displayName,
      subtitle: state.revoked && !state.connected
          ? strings.chukdooRevoked
          : strings.chukdooConnectorSubtitle,
      leading: McpConnectorIcon(
        assetPath: bundledIconAsset(kChukdooConnectorId),
        name: ChukdooConnector.displayName,
        size: 42,
      ),
      trailing: ExpressiveBadge(
        state.connected
            ? strings.chukdooToolsCount(
                ChukdooConnector.instance.specs
                    .where((s) => isOfferedChukdooTool(s.name))
                    .length,
              )
            : strings.chukdooConnect,
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const ChukdooConnectorPage()),
      ),
    );
  }

  /// A connected row in the Agents build: the status line under the name,
  /// and on the right either the "Signed in" badge or the one action that
  /// helps ("Sign in again", which opens the browser sign-in at once).
  Widget _agentsRow(
    McpConnection connection, {
    required _RowStatus status,
    required String? deviceLine,
    required String? description,
  }) {
    final Widget? trailing = status.action != null
        ? FilledButton.tonal(
            onPressed: () => _open(connection.id, null, reconnect: true),
            child: Text(status.action!),
          )
        : (status.badge != null
              ? ExpressiveBadge(status.badge!, icon: status.badgeIcon)
              : null);
    return ExpressiveRow(
      title: connection.name,
      subtitle: status.line ?? deviceLine ?? description,
      leading: McpConnectorIcon(
        url: connection.iconUrl,
        assetPath: bundledIconAsset(connection.id),
        serverUrl: connection.url,
        name: connection.name,
        size: 42,
      ),
      trailing: trailing,
      onTap: () => _open(connection.id, null),
    );
  }

  Future<void> _open(
    String id,
    McpCatalogueEntry? entry, {
    bool reconnect = false,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => McpConnectorDetailPage(
          id: id,
          entry: entry,
          reconnectOnOpen: reconnect,
        ),
      ),
    );
  }

  Future<void> _addByUrl() async {
    // The dialog owns its text controller, so the controller is disposed only
    // after the dialog route is gone. Disposing it here, right after
    // showDialog returns, would free it while the exit animation still paints
    // the field, which throws "used after disposed".
    final url = await showDialog<String>(
      context: context,
      builder: (dialogContext) => const _AddByUrlDialog(),
    );
    if (url == null || url.trim().isEmpty || !mounted) return;

    final canceler = McpConnectCanceler();
    final result = await _withProgress(
      context,
      () => McpService.connectByUrl(url, canceler: canceler),
      canceler: canceler,
    );
    if (!mounted) return;
    _report(result);
  }

  void _report(McpConnectResult result) {
    final message = switch (result.status) {
      McpConnectStatus.connected =>
        '${result.connection?.name ?? 'The server'} is connected.',
      McpConnectStatus.cancelled => 'Sign-in was cancelled.',
      McpConnectStatus.failed =>
        result.message ?? 'The connector was not connected.',
    };
    AppNotifications.show(context, message);
  }
}

/// One connector: connect or disconnect it, and see what it can do.
class McpConnectorDetailPage extends StatefulWidget {
  const McpConnectorDetailPage({
    super.key,
    required this.id,
    this.entry,
    this.reconnectOnOpen = false,
  });

  final String id;
  final McpCatalogueEntry? entry;

  /// Start the browser sign-in as soon as the page opens: the "Sign in
  /// again" button of the list and the tap on a "sign-in expired"
  /// notification both mean exactly that, so a second tap would be noise.
  final bool reconnectOnOpen;

  @override
  State<McpConnectorDetailPage> createState() => _McpConnectorDetailPageState();
}

class _McpConnectorDetailPageState extends State<McpConnectorDetailPage> {
  bool _busy = false;
  McpConnectCanceler? _canceler;

  /// What the connector is, kept across a disconnect.
  ///
  /// A connector opened from the connected list has no catalogue entry — it
  /// is only known through its live connection. Reading the name and the URL
  /// straight off that connection meant disconnecting erased the page: the
  /// details went blank and the Connect button greyed out, because there was
  /// no URL left to connect to. The reader had to go back and add the server
  /// again. So the last known details are remembered here instead.
  String? _name;
  String? _url;
  String? _description;
  String? _iconUrl;

  /// Null while the check is still running, then what it found.
  bool? _reachable;

  @override
  void initState() {
    super.initState();
    unawaited(_checkReachable());
    if (widget.reconnectOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _busy) return;
        final connection = McpService.connectionFor(widget.id);
        final url = connection?.url ?? widget.entry?.url ?? '';
        if (url.isEmpty) return;
        unawaited(
          _connect(
            url,
            connection?.name ?? widget.entry?.name ?? '',
            forceSignIn: connection != null,
          ),
        );
      });
    }
  }

  Future<void> _checkReachable() async {
    // Both builds. In the Agents build the host dials the connector for an
    // Agents thread, but a chuk_chat chat calls it from this device, so this
    // device's answer counts there too.
    if (McpService.connectionFor(widget.id) == null) return;
    final alive = await McpService.verifyReachable(widget.id);
    if (!mounted) return;
    setState(() => _reachable = alive);
  }

  /// Whether the last check says the stored connector does not work.
  ///
  /// chuk asks the server from this device, so the answer is [_reachable].
  /// The Agents build has two users of the connector: the host dials it for
  /// an Agents thread and reports a failure through
  /// [McpConnection.lastError] (the field the connected row reads for "not
  /// reachable"), and this device calls it for a chuk_chat chat. Either one
  /// failing is a connector that does not work for one kind of chat. Without
  /// the host's report the page offered Disconnect for a connector the list
  /// had just called broken.
  bool _checkFailed(McpConnection? connection) {
    if (connection == null) return false;
    if (agentsChatCore && connection.lastError != null) return true;
    return _reachable == false;
  }

  /// What the failed check found, in words.
  String _failureText(McpConnection connection) {
    if (agentsChatCore) {
      final AppLocalizations strings = _stringsOf(context);
      // Plain words and the one action. The technical reason is behind
      // "Details" ([_technicalReason]).
      return <String>[
        if (connection.lastError != null)
          switch (connection.errorKind) {
            McpErrorKind.auth => strings.mcpSignInExpiredNamed(connection.name),
            McpErrorKind.network => strings.mcpStatusNoAnswer,
            _ => strings.mcpStatusHostError,
          },
        if (_reachable == false) 'This device could not reach the server.',
      ].join('\n');
    }
    return 'The server did not answer. The sign-in may have expired.';
  }

  void _remember(McpConnection? connection) {
    if (connection == null) return;
    _name = connection.name;
    _url = connection.url;
    _description = connection.description;
    _iconUrl = connection.iconUrl;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ValueListenableBuilder<List<McpConnection>>(
      valueListenable: McpService.connections,
      builder: (context, _, _) {
        final connection = McpService.connectionFor(widget.id);
        _remember(connection);
        final bool failed = _checkFailed(connection);
        final name =
            connection?.name ?? widget.entry?.name ?? _name ?? 'Connector';
        final url = connection?.url ?? widget.entry?.url ?? _url ?? '';
        final description =
            connection?.description ??
            widget.entry?.description ??
            _description ??
            '';

        return FloatingPageScaffold(
          appBar: FloatingAppBar(title: Text(name)),
          body: SettingsListView(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 32),
            children: [
              Center(
                child: McpConnectorIcon(
                  url: connection?.iconUrl ?? widget.entry?.iconUrl ?? _iconUrl,
                  assetPath: bundledIconAsset(widget.id),
                  serverUrl: url,
                  name: name,
                  size: 72,
                ),
              ),
              const SizedBox(height: 16),
              Center(child: Text(name, style: theme.textTheme.titleLarge)),
              if (description.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  description,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.resolvedIconColor.withValues(alpha: 0.7),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              // Before the button, not after it: a disclosure the reader
              // meets only once they have already signed in is no
              // disclosure at all.
              if (connection == null) _legalNote(theme, url),
              const SizedBox(height: 12),
              SizedBox(
                height: 52,
                child: _busy
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          ),
                          const SizedBox(width: 16),
                          TextButton(
                            onPressed: _cancelConnect,
                            child: const Text('Cancel'),
                          ),
                        ],
                      )
                    : FilledButton(
                        style: FilledButton.styleFrom(
                          shape: const StadiumBorder(),
                        ),
                        onPressed: url.isEmpty
                            ? null
                            : (connection == null || failed
                                  ? () => _connect(
                                      url,
                                      name,
                                      // Reconnect: the stored sign-in did not
                                      // work, so it must not be reused.
                                      forceSignIn: connection != null,
                                    )
                                  : _disconnect),
                        child: Text(
                          connection == null
                              ? 'Connect'
                              : (failed
                                    ? _stringsOf(context).mcpActionSignInAgain
                                    : 'Disconnect'),
                        ),
                      ),
              ),
              // A connection is a stored token and a stored URL, not a live
              // socket, so a server that has gone away still reads as
              // connected. Say so, and offer the one thing that helps.
              if (connection != null && failed) ...[
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AppIcon(
                      Icons.cloud_off_rounded,
                      size: 16,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        _failureText(connection),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ),
                // The host's raw reason is for developers only (CHAT-434):
                // debug builds show it behind "Details", release never.
                if (kDebugMode &&
                    agentsChatCore &&
                    connection.lastError != null)
                  Theme(
                    // No divider lines around the disclosure.
                    data: theme.copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      title: Text(
                        _stringsOf(context).mcpDetails,
                        style: theme.textTheme.bodySmall,
                      ),
                      dense: true,
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.only(bottom: 8),
                      children: <Widget>[
                        SelectableText(
                          connection.lastError!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.resolvedIconColor.withValues(
                              alpha: 0.7,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 4),
                Center(
                  child: TextButton(
                    onPressed: _busy ? null : _disconnect,
                    child: const Text('Remove this connector'),
                  ),
                ),
              ],
              const SizedBox(height: 28),
              Text(
                'Details',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.resolvedIconColor.withValues(alpha: 0.6),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.3,
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Server URL',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.resolvedIconColor.withValues(alpha: 0.6),
                      ),
                    ),
                    const SizedBox(height: 4),
                    SelectableText(url, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
              if (connection != null && connection.tools.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text(
                  'Tools',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.resolvedIconColor.withValues(alpha: 0.6),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tool in connection.tools)
                      Chip(
                        label: Text(tool.name),
                        backgroundColor: theme
                            .colorScheme
                            .surfaceContainerHighest
                            .withValues(alpha: 0.4),
                        side: BorderSide.none,
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  /// Who the reader is about to hand their data to, and where their terms
  /// are. Connecting signs in to another company's service: whatever the
  /// assistant sends through this connector leaves our servers and lands
  /// under that company's terms, so the name and the link belong on the
  /// screen before the button, not in a help page afterwards.
  Widget _legalNote(ThemeData theme, String url) {
    final entry = widget.entry;
    final host = Uri.tryParse(url)?.host ?? '';
    final party = entry?.publisher ?? McpCatalogueEntry.brandDomain(host);
    if (party.isEmpty) return const SizedBox.shrink();

    final legal = entry?.legalUrl ?? (host.isEmpty ? null : 'https://$party');
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.resolvedIconColor.withValues(alpha: 0.7),
    );

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        children: [
          Text(
            'Connecting signs you in to $party. What you send through this '
            'connector is handled by them, under their terms and privacy '
            'policy.',
            textAlign: TextAlign.center,
            style: muted,
          ),
          // The two documents by name where they are known, and only the
          // publisher's own page where they are not — a guessed `/terms`
          // that 404s reads as if we made the promise up.
          if (entry?.termsUrl != null || entry?.privacyUrl != null)
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                if (entry?.termsUrl != null)
                  TextButton(
                    onPressed: () => _openLegal(entry!.termsUrl!),
                    child: const Text('Terms'),
                  ),
                if (entry?.privacyUrl != null)
                  TextButton(
                    onPressed: () => _openLegal(entry!.privacyUrl!),
                    child: const Text('Privacy policy'),
                  ),
              ],
            )
          else if (legal != null)
            TextButton(
              onPressed: () => _openLegal(legal),
              child: Text('Terms and privacy at $party'),
            ),
        ],
      ),
    );
  }

  Future<void> _openLegal(String url) async {
    // The address can come from the registry, which is written by strangers.
    // Anything but https would hand the platform a scheme of their choosing —
    // a deep link into another app, a dialler, a mail composer.
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      if (mounted) {
        AppNotifications.show(context, 'Could not open legal information.');
      }
      return;
    }
    // A missing browser reaches us as a thrown PlatformException, not as a
    // false — both mean the same thing to the reader, so both end up in the
    // same message rather than in an uncaught error.
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on PlatformException {
      opened = false;
    }
    if (!opened && mounted) {
      AppNotifications.show(context, 'Could not open $url');
    }
  }

  void _cancelConnect() => _canceler?.cancel();

  Future<void> _connect(
    String url,
    String name, {
    bool forceSignIn = false,
  }) async {
    final entry = widget.entry;
    final fields = entry?.credentials ?? const <McpCredentialField>[];

    // An API-key server needs the reader's credentials, not a browser sign-in:
    // collect them, then reach the server with them on the URL.
    if (fields.isNotEmpty) {
      final values = await showMcpCredentialDialog(context, fields, name);
      if (values == null || !mounted) return;
      setState(() => _busy = true);
      final result = await McpService.connectWithCredentials(
        id: widget.id,
        name: name,
        url: url,
        description: entry?.description ?? '',
        iconUrl: entry?.iconUrl,
        credentials: values,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _reachable = result.status == McpConnectStatus.connected ? true : null;
      });
      if (result.status != McpConnectStatus.connected) {
        AppNotifications.error(
          context,
          result.message ?? 'The connector was not connected.',
          duration: const Duration(seconds: 7),
          actionLabel: _stringsOf(context).errActionTryAgain,
          onAction: () => _connect(url, name, forceSignIn: forceSignIn),
        );
      }
      return;
    }

    final canceler = McpConnectCanceler();
    setState(() {
      _busy = true;
      _canceler = canceler;
    });
    final result = await McpService.connect(
      id: widget.id,
      name: name,
      url: url,
      description: widget.entry?.description ?? '',
      iconUrl: widget.entry?.iconUrl,
      // A stored connector opened from the list has no catalogue entry:
      // keep the kind of sign-in it was made with.
      auth:
          widget.entry?.auth ??
          McpService.connectionFor(widget.id)?.auth ??
          McpAuth.oauth,
      canceler: canceler,
      forceSignIn: forceSignIn,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _canceler = null;
      _reachable = result.status == McpConnectStatus.connected ? true : null;
    });
    if (result.status == McpConnectStatus.cancelled) {
      AppNotifications.show(context, 'Sign-in was cancelled.');
    } else if (result.status != McpConnectStatus.connected) {
      AppNotifications.error(
        context,
        result.message ?? 'The connector was not connected.',
        duration: const Duration(seconds: 7),
        actionLabel: _stringsOf(context).errActionTryAgain,
        onAction: () => _connect(url, name, forceSignIn: forceSignIn),
      );
    }
  }

  Future<void> _disconnect() async {
    setState(() => _busy = true);
    await McpService.disconnect(widget.id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      // Nothing is connected, so there is nothing to call unreachable. The
      // page keeps the name and the URL it remembered, so Connect is right
      // there instead of sending the reader back to add the server again.
      _reachable = null;
    });
  }
}

/// Collect a reader's own credentials for an [McpAuth.apiKey] server. Returns
/// the values keyed by their query-parameter name, or null if cancelled.
/// Shared by the detail page and the inline connect card, so both reach an
/// API-key server the same way.
Future<Map<String, String>?> showMcpCredentialDialog(
  BuildContext context,
  List<McpCredentialField> fields,
  String name,
) {
  final controllers = {for (final f in fields) f.key: TextEditingController()};
  return showDialog<Map<String, String>>(
    context: context,
    builder: (dialogContext) {
      String? error;
      return StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Connect $name'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final field in fields)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextField(
                    controller: controllers[field.key],
                    autofocus: field == fields.first,
                    obscureText: field.secret,
                    enableSuggestions: !field.secret,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText:
                          field.label + (field.required ? '' : ' (optional)'),
                      hintText: field.hint,
                    ),
                  ),
                ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(
                    color: Theme.of(dialogContext).colorScheme.error,
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                final values = <String, String>{};
                for (final field in fields) {
                  final value = controllers[field.key]!.text.trim();
                  if (field.required && value.isEmpty) {
                    setDialogState(() => error = '${field.label} is required.');
                    return;
                  }
                  if (value.isNotEmpty) values[field.key] = value;
                }
                Navigator.pop(dialogContext, values);
              },
              child: const Text('Connect'),
            ),
          ],
        ),
      );
    },
  ).whenComplete(() {
    for (final c in controllers.values) {
      c.dispose();
    }
  });
}

/// A connector logo. The bundled brand logo first (shipped in the binary for
/// catalogue servers), then the server's own icon when it publishes one, then
/// the brand's favicon, then a second favicon service, and finally the initial
/// on a tinted tile — so a row is never a blank square, and the offered
/// connectors show a real logo with no network round-trip.
class McpConnectorIcon extends StatefulWidget {
  const McpConnectorIcon({
    super.key,
    this.url,
    this.assetPath,
    this.serverUrl,
    this.name,
    this.size = 32,
    this.fallback,
  });

  /// A logo bundled in the binary (`assets/mcp_icons/<id>.png`), if this
  /// connector has one. Preferred over every network source; a decode failure
  /// falls through to them.
  final String? assetPath;

  /// An icon the server published, if any.
  final String? url;

  /// The server address, which the favicon services are asked about.
  final String? serverUrl;

  /// Used for the initial when no logo loads.
  final String? name;

  final double size;
  final IconData? fallback;

  @override
  State<McpConnectorIcon> createState() => _McpConnectorIconState();
}

class _McpConnectorIconState extends State<McpConnectorIcon> {
  Future<Uint8List?>? _bytes;

  List<String> get _candidates => <String>[
    if (widget.url?.isNotEmpty ?? false) widget.url!,
    if (widget.serverUrl?.isNotEmpty ?? false)
      ...McpCatalogueEntry.faviconCandidates(widget.serverUrl!),
  ];

  @override
  void initState() {
    super.initState();
    _bytes = _loadFirstThatWorks();
  }

  @override
  void didUpdateWidget(McpConnectorIcon old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url || old.serverUrl != widget.serverUrl) {
      _bytes = _loadFirstThatWorks();
    }
  }

  /// Walks the sources in order until one answers. Each answer is cached,
  /// so this costs the network only once per logo, ever.
  Future<Uint8List?> _loadFirstThatWorks() async {
    for (final candidate in _candidates) {
      final bytes = await McpIconCache.load(candidate);
      if (bytes != null) return bytes;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // Bundled logo first: no network, and a real brand mark for every
    // catalogue server. A decode failure (asset somehow missing) falls
    // through to the network sources rather than showing a broken image.
    final asset = widget.assetPath;
    if (asset != null && asset.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(widget.size * 0.3),
        child: Image.asset(
          asset,
          width: widget.size,
          height: widget.size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (context, _, _) => _networkIcon(theme),
        ),
      );
    }
    return _networkIcon(theme);
  }

  /// The favicon-cache path: walk the network sources, then the placeholder.
  Widget _networkIcon(ThemeData theme) {
    return FutureBuilder<Uint8List?>(
      future: _bytes,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) return _placeholder(theme);
        return ClipRRect(
          borderRadius: BorderRadius.circular(widget.size * 0.3),
          child: Image.memory(
            bytes,
            width: widget.size,
            height: widget.size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (context, _, _) => _placeholder(theme),
          ),
        );
      },
    );
  }

  Widget _placeholder(ThemeData theme) {
    final String initial = (widget.name?.trim().isNotEmpty ?? false)
        ? widget.name!.trim().characters.first.toUpperCase()
        : '';
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(widget.size * 0.3),
      ),
      alignment: Alignment.center,
      child: widget.fallback != null || initial.isEmpty
          ? AppIcon(
              widget.fallback ?? Icons.extension_outlined,
              size: widget.size * 0.5,
              color: theme.colorScheme.onPrimaryContainer,
            )
          : Text(
              initial,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
    );
  }
}

Future<T> _withProgress<T>(
  BuildContext context,
  Future<T> Function() work, {
  McpConnectCanceler? canceler,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  AppNotifications.showOn(
    messenger,
    'Opening the browser to sign in…',
    // Stay up for the whole sign-in so its Cancel stays reachable.
    duration: const Duration(minutes: 5),
    actionLabel: canceler == null ? null : 'Cancel',
    onAction: canceler?.cancel,
  );
  try {
    return await work();
  } finally {
    messenger.hideCurrentSnackBar();
  }
}

/// The "Add a connector" dialog. It owns its text controller, so the
/// controller lives as long as the dialog route and is freed only in
/// [dispose], after the route is gone. Pops the entered URL, or null on
/// cancel.
class _AddByUrlDialog extends StatefulWidget {
  const _AddByUrlDialog();

  @override
  State<_AddByUrlDialog> createState() => _AddByUrlDialogState();
}

class _AddByUrlDialogState extends State<_AddByUrlDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add a connector'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.url,
        decoration: const InputDecoration(
          labelText: 'Server URL',
          hintText: 'https://mcp.example.com/mcp',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Connect'),
        ),
      ],
    );
  }
}

/// The strings of [context], or English where no delegate is installed (a
/// bare test harness).
AppLocalizations _stringsOf(BuildContext context) =>
    AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));

/// One connected row's state in the Agents build: a badge on the right (with
/// an optional icon), or the one action that helps, and a status line under
/// the name. Null fields are not shown.
@immutable
class _RowStatus {
  const _RowStatus({this.badge, this.badgeIcon, this.line, this.action});

  final String? badge;
  final IconData? badgeIcon;
  final String? line;
  final String? action;
}
