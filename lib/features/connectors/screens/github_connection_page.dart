// lib/features/connectors/screens/github_connection_page.dart
//
// Per-user GitHub OAuth Device Flow — backs the GitHub MCP connector
// under the user's identity. Token never lives on this device;
// api-server stores it encrypted and uses it server-side.

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/layout/floating_app_bar.dart';

import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/settings/widgets/settings_list_view.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/features/connectors/auth/github_connection_service.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

class GitHubConnectionPage extends StatefulWidget {
  const GitHubConnectionPage({super.key});

  @override
  State<GitHubConnectionPage> createState() => _GitHubConnectionPageState();
}

class _GitHubConnectionPageState extends State<GitHubConnectionPage> {
  bool _loading = true;
  String? _error;

  /// The next step for [_error], when trying again can help.
  VoidCallback? _retry;
  GitHubConnectionStatus _status = GitHubConnectionStatus.disconnected;

  // Active device-flow state.
  GitHubConnectInit? _flow;
  GitHubConnectPollState? _pollState;
  Future<void>? _pollFuture;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshStatus());
  }

  @override
  void dispose() {
    // Polling future is fire-and-forget — we don't cancel it; the
    // pollUntilTerminal helper times out on its own.
    super.dispose();
  }

  Future<String?> _accessToken() async {
    final s = SupabaseService.auth.currentSession;
    return s?.accessToken;
  }

  Future<void> _refreshStatus() async {
    setState(() {
      _loading = true;
      _error = null;
      _retry = null;
    });
    try {
      final token = await _accessToken();
      if (token == null || token.isEmpty) {
        throw GitHubConnectionException(401, 'Not signed in.');
      }
      final s = await GitHubConnectionService.status(accessToken: token);
      if (!mounted) return;
      setState(() {
        _status = s;
        _loading = false;
      });
    } catch (e, st) {
      _fail(e, st, 'The GitHub status could not be loaded.', _refreshStatus);
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Shows what failed in plain words, with the next step. The raw error
  /// goes to the debug log only (CHAT-434).
  void _fail(Object e, StackTrace st, String what, VoidCallback retry) {
    logUserError(e, st, 'GitHubConnection');
    if (!mounted) return;
    setState(() {
      _error = errorMessageFor(context, e, what: what);
      _retry = classifyError(e).canRetry ? retry : null;
    });
  }

  Future<void> _startConnect() async {
    setState(() {
      _error = null;
      _retry = null;
      _pollState = null;
      _flow = null;
    });
    try {
      final token = await _accessToken();
      if (token == null) {
        throw GitHubConnectionException(401, 'Not signed in.');
      }
      final init = await GitHubConnectionService.startConnect(
        accessToken: token,
      );
      if (!mounted) return;
      setState(() {
        _flow = init;
        _pollState = GitHubConnectPollState.pending;
      });

      // Open GitHub's device page in the system browser so the user
      // just has to paste the code.
      final uri = Uri.tryParse(init.verificationUri);
      if (uri != null) {
        unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
      }

      // Poll in the background.
      _pollFuture = _runPoll(token, init);
      unawaited(_pollFuture);
    } catch (e, st) {
      _fail(e, st, 'GitHub could not be connected.', _startConnect);
    }
  }

  Future<void> _runPoll(String token, GitHubConnectInit init) async {
    try {
      final result = await GitHubConnectionService.pollUntilTerminal(
        accessToken: token,
        state: init.state,
        intervalSeconds: init.interval,
        expiresIn: init.expiresIn,
        onTick: (s) {
          if (!mounted) return;
          setState(() => _pollState = s);
        },
      );
      if (!mounted) return;
      setState(() => _pollState = result.state);
      if (result.state == GitHubConnectPollState.success) {
        await _refreshStatus();
        if (!mounted) return;
        setState(() => _flow = null);
      }
    } catch (e, st) {
      _fail(e, st, 'The app could not check whether GitHub was connected.', () {
        if (!mounted) return;
        setState(() {
          _error = null;
          _retry = null;
          _pollState = GitHubConnectPollState.pending;
        });
        _pollFuture = _runPoll(token, init);
        unawaited(_pollFuture);
      });
    }
  }

  Future<void> _disconnect() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Disconnect GitHub?'),
        content: const Text(
          'The AI will no longer be able to clone your private repos, push commits, '
          'or open pull requests on your behalf. The token will be revoked on GitHub.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() {
      _loading = true;
      _error = null;
      _retry = null;
    });
    try {
      final token = await _accessToken();
      if (token == null) {
        throw GitHubConnectionException(401, 'Not signed in.');
      }
      await GitHubConnectionService.disconnect(accessToken: token);
      if (!mounted) return;
      setState(() {
        _status = GitHubConnectionStatus.disconnected;
        _flow = null;
        _pollState = null;
      });
    } catch (e, st) {
      _fail(e, st, 'GitHub was not disconnected.', _disconnect);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FloatingPageScaffold(
      appBar: FloatingAppBar(title: const Text('GitHub')),
      body: RefreshIndicator(
        onRefresh: _refreshStatus,
        child: SettingsListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            _intro(scheme),
            const SizedBox(height: 20),
            if (_loading) ...[
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(40),
                  child: CircularProgressIndicator(),
                ),
              ),
            ] else if (_status.connected) ...[
              _connectedCard(scheme),
            ] else if (_flow != null) ...[
              _deviceCodeCard(scheme, _flow!),
            ] else ...[
              _disconnectedCard(scheme),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              _errorBanner(_error!),
              if (_retry != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _retry,
                    child: Text(
                      AppLocalizations.of(context)?.errActionTryAgain ??
                          'Try again',
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _intro(ColorScheme scheme) {
    return ExpressiveCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppIcon(Icons.code, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                'AI can use your GitHub',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Connect your GitHub account so the AI can work with issues, '
            'pull requests and code search on your repositories through the '
            'GitHub connector. Your token is encrypted on our server and only '
            'used when you ask the AI to do something with GitHub.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'Scopes requested: repo, read:user, gist.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _disconnectedCard(ColorScheme scheme) {
    return ExpressiveCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Not connected', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Text(
            'Click below to start. You will receive an 8-character code '
            'to enter on github.com/login/device — your browser opens '
            'there automatically.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            icon: const AppIcon(Icons.link),
            label: const Text('Connect GitHub'),
            onPressed: _startConnect,
          ),
        ],
      ),
    );
  }

  Widget _connectedCard(ColorScheme scheme) {
    return ExpressiveCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppIcon(Icons.check_circle, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Connected as @${_status.githubLogin ?? "unknown"}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
          if ((_status.scopes ?? '').isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Scopes: ${_status.scopes}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if ((_status.connectedAt ?? '').isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Connected: ${_status.connectedAt}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                icon: const AppIcon(Icons.refresh),
                label: const Text('Refresh'),
                onPressed: _refreshStatus,
              ),
              FilledButton.tonalIcon(
                icon: const AppIcon(Icons.link_off),
                label: const Text('Disconnect'),
                onPressed: _disconnect,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _deviceCodeCard(ColorScheme scheme, GitHubConnectInit flow) {
    final state = _pollState ?? GitHubConnectPollState.pending;
    Widget header;
    switch (state) {
      case GitHubConnectPollState.pending:
        header = Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: scheme.primary,
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'Waiting for GitHub …',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ],
        );
        break;
      case GitHubConnectPollState.success:
        header = Row(
          children: [
            AppIcon(Icons.check_circle, color: scheme.primary),
            const SizedBox(width: 8),
            Text('Connected!', style: Theme.of(context).textTheme.titleSmall),
          ],
        );
        break;
      case GitHubConnectPollState.expired:
        header = Text(
          'Code expired — try again',
          style: Theme.of(context).textTheme.titleSmall,
        );
        break;
      case GitHubConnectPollState.denied:
        header = Text(
          'Authorization denied',
          style: Theme.of(context).textTheme.titleSmall,
        );
        break;
    }
    return ExpressiveCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const SizedBox(height: 16),
          Text(
            '1. Open github.com/login/device (already opened in your browser).',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 4),
          Text(
            '2. Enter this code:',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SelectableText(
                  flow.userCode,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontFamily: 'monospace',
                    letterSpacing: 4,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 12),
                IconButton(
                  tooltip: 'Copy',
                  icon: const AppIcon(Icons.copy, size: 20),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: flow.userCode));
                    if (!mounted) return;
                    AppNotifications.show(context, 'Code copied');
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '3. Authorize chuk_chat. This page will refresh automatically.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              TextButton.icon(
                icon: const AppIcon(Icons.open_in_new),
                label: const Text('Open GitHub'),
                onPressed: () {
                  final uri = Uri.tryParse(flow.verificationUri);
                  if (uri != null) {
                    unawaited(
                      launchUrl(uri, mode: LaunchMode.externalApplication),
                    );
                  }
                },
              ),
              const Spacer(),
              if (state == GitHubConnectPollState.expired ||
                  state == GitHubConnectPollState.denied)
                FilledButton(
                  onPressed: _startConnect,
                  child: const Text('Try again'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _errorBanner(String msg) {
    return ExpressiveInfoCard(
      text: msg,
      icon: Icons.error_outline,
      tone: Theme.of(context).colorScheme.errorContainer,
    );
  }
}
