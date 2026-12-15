import 'package:flutter/material.dart';

import 'package:chuk_chat/ui/expressive/icon_map.dart';

/// Only dev builds supply a manual pairing callback.
class ThreadPairingBar extends StatelessWidget {
  const ThreadPairingBar({
    super.key,
    required this.busy,
    required this.error,
    required this.onPair,
    required this.host,
    required this.code,
    this.onConnect,
  });
  final bool busy;
  final String? error;
  final VoidCallback onPair;
  final TextEditingController host;
  final TextEditingController code;
  final VoidCallback? onConnect;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final banner = error;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'Add your computer to start chatting.',
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.hintColor),
              ),
            ),
            // The one path a person takes: scan the code the computer shows.
            // A computer paired before is restored from the account after
            // sign-in and never shows this bar.
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: FilledButton.icon(
                key: const ValueKey<String>('agents-add-computer'),
                onPressed: busy ? null : onPair,
                icon: const AppIcon(Icons.qr_code_scanner),
                label: const Text('Add your computer'),
              ),
            ),
            if (banner != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    AppIcon(
                      Icons.error_outline,
                      size: 16,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        banner,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ],
                ),
              ),
            // The developer's same-machine path, only with AGENTS_DEV_HOST set
            // at build time. No product build shows an address, a port or a
            // code field.
            if (onConnect case final connect?) _buildDevConnectRow(connect),
          ],
        ),
      ),
    );
  }

  Widget _buildDevConnectRow(VoidCallback onConnect) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          flex: 5,
          child: TextField(
            controller: host,
            enabled: !busy,
            decoration: const InputDecoration(
              labelText: 'Host',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 4,
          child: TextField(
            controller: code,
            enabled: !busy,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Pairing code',
              hintText: 'chan1234-428913',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onSubmitted: (_) => onConnect(),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: busy ? null : onConnect,
          child: busy
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Connect'),
        ),
      ],
    );
  }
}

/// A paired computer reconnects automatically. Removal affects every device.
class ThreadReconnectBar extends StatelessWidget {
  const ThreadReconnectBar({
    super.key,
    required this.busy,
    required this.offline,
    required this.onForget,
  });
  final bool busy;
  final bool offline;
  final VoidCallback onForget;

  Future<void> _confirmForget(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this computer?'),
        content: const Text(
          'This unlinks your computer from your account on every device. '
          'To use it again you have to add it once more.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey<String>('agents-remove-computer-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) onForget();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // A paired device never shows why a dial failed (owner, 2026-11-12): the
    // app keeps redialling on its own, so the bar only says that, calmly.
    final String status = offline
        ? 'Your Sidekicks are offline. They connect again when your computer '
              'is on.'
        : 'Connecting…';
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                status,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            // Removing the computer is rare and account-wide, so it is not a
            // button next to Reconnect on an error bar. It sits one step away,
            // behind a menu and a confirmation.
            PopupMenuButton<String>(
              key: const ValueKey<String>('agents-reconnect-more'),
              tooltip: 'More',
              enabled: !busy,
              icon: const Icon(Icons.more_vert),
              onSelected: (_) => _confirmForget(context),
              itemBuilder: (context) => const <PopupMenuEntry<String>>[
                PopupMenuItem<String>(
                  value: 'remove',
                  child: Text('Remove this computer…'),
                ),
              ],
            ),
            const SizedBox(width: 4),
            // No Reconnect button (owner, 2026-11-12): the app redials on its
            // own (_scheduleAutoReconnect), so the bar only shows that it does.
            Icon(
              Icons.sync,
              key: const ValueKey<String>('agents-reconnect-spinner'),
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}
