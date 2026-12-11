// lib/widgets/agents_host_update_banner.dart
//
// "Update for your computer available" (CHAT-263, docs/agents/HOST_UPDATES.md).
//
// A calm line, not an alarm: the host updates itself when it is idle, and
// this only says that a newer signed release exists (or that the app needs
// a newer host) and offers "Update now". The button sends the one action
// word `install`; the host picks, verifies and installs the release. No
// glow, the app's own button (docs/DESIGN.md §8).

import 'package:flutter/material.dart';

import 'package:chuk_chat/services/agents/agents_host_update.dart';
import 'package:chuk_chat/ui/expressive/huge_icon.dart';
import 'package:chuk_chat/ui/expressive/motion.dart';

class AgentsHostUpdateBanner extends StatelessWidget {
  const AgentsHostUpdateBanner({super.key, this.updates, this.dense = false});

  /// Null reads [AgentsHostUpdates.instance].
  final AgentsHostUpdates? updates;

  /// Desktop size (docs/DESIGN.md §14.8): the dense button.
  final bool dense;

  static const ValueKey<String> bannerKey = ValueKey<String>(
    'agents-host-update-banner',
  );
  static const ValueKey<String> buttonKey = ValueKey<String>(
    'agents-host-update-install',
  );

  /// The line under the title, from what the host said last.
  static String detail(AgentsHostRelease r, {required bool requested}) {
    switch (r.state) {
      case 'waiting_idle':
        return 'Installs as soon as no task is running.';
      case 'downloading':
      case 'installing':
        return 'Installing the update…';
      case 'restarting':
      case 'checking_health':
        return 'Restarting your computer\'s agents…';
      case 'rolled_back':
        return 'The last update did not work, so your computer went back '
            'to ${r.version}. It tries again with the next release.';
      case 'no_keys':
        return 'Updates are not set up on this computer yet.';
    }
    if (requested) return 'Asking your computer…';
    final String latest = r.latest ?? '';
    final String target = latest.isNotEmpty ? ' $latest' : '';
    if (r.managed) {
      return 'Version$target installs by itself in a quiet moment.';
    }
    return r.policy == 'ask'
        ? 'Version$target is ready. Your computer waits for your OK.'
        : 'Version$target installs by itself when your agents are idle.';
  }

  @override
  Widget build(BuildContext context) {
    final AgentsHostUpdates store = updates ?? AgentsHostUpdates.instance;
    return ListenableBuilder(
      listenable: store,
      builder: (BuildContext context, Widget? _) {
        final AgentsHostRelease? release = store.release;
        if (!store.capable || release == null) {
          return const SizedBox.shrink();
        }
        final bool show =
            release.needsUpdate || release.inProgress || release.lastFailed;
        if (!show) return const SizedBox.shrink();
        return _card(context, store, release);
      },
    );
  }

  Widget _card(
    BuildContext context,
    AgentsHostUpdates store,
    AgentsHostRelease release,
  ) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool canAsk =
        release.needsUpdate &&
        !release.inProgress &&
        !store.requested &&
        release.state != 'no_keys';
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: bannerKey,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: HugeIcon(
                    HugeIcons.download01,
                    size: 20,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        'Update for your computer available',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail(release, requested: store.requested),
                        key: const ValueKey<String>(
                          'agents-host-update-detail',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (canAsk) ...<Widget>[
              const SizedBox(height: 12),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: ExpressiveButton(
                  key: buttonKey,
                  label: 'Update now',
                  tonal: true,
                  dense: dense,
                  onTap: () => _install(context, store),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _install(BuildContext context, AgentsHostUpdates store) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    try {
      await store.requestInstall();
    } catch (_) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Your computer is not connected.')),
      );
    }
  }
}
