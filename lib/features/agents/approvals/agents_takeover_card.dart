// lib/features/agents/approvals/agents_takeover_card.dart
//
// "<Agent> needs you in the browser": the one card a thread shows when the
// agent's browser reached a step only the user can do — a login, a 2FA code,
// a CAPTCHA (research item 6, docs/research/AGENT_COMPETITORS_2026-10.md).
//
// The request is an `approval_request` with action `browser_takeover`
// (docs/WIRE_CONTRACT.md, "Browser takeover"); the run waits on the host
// until the user answers. The card has one job: get the user into the live
// browser view, where they act themselves, and let them say "done". Once the
// agent picks up again the card says so and goes away.

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/agents/thread/agents_notice_card.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';

/// Where a takeover stands, as the card draws it.
enum AgentsTakeoverStage {
  /// The run waits on the user.
  waiting,

  /// The user said done (or the host saw it); the agent is picking up.
  continuing,
}

class AgentsTakeoverCard extends StatelessWidget {
  const AgentsTakeoverCard({
    super.key,
    required this.request,
    required this.agentName,
    required this.stage,
    required this.visited,
    required this.onOpenBrowser,
    required this.onDone,
    required this.onSkip,
    this.dense = false,
  });

  /// The host's request: what the agent hit, on which site, and why.
  final AgentsRelayApprovalRequest request;

  /// The agent's name for the title. Empty falls back to "Your agent".
  final String agentName;

  final AgentsTakeoverStage stage;

  /// The user has opened the browser view at least once for this request.
  /// Until then the card offers only the way in; after it, "Done" as well.
  final bool visited;

  /// Opens the live browser view. Null while no paired transport exists.
  final VoidCallback? onOpenBrowser;

  /// Tells the host the step is done, so the run continues.
  final VoidCallback onDone;

  /// Tells the host the user will not do the step. Always offered, also
  /// before the view was opened and while no transport exists, so the
  /// user can always end the wait.
  final VoidCallback onSkip;

  /// Desktop size (docs/DESIGN.md §14.8): the dense buttons.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppLocalizations? l = AppLocalizations.of(context);
    final String name = agentName.trim().isEmpty
        ? (l?.takeoverSomeone ?? 'Your agent')
        : agentName.trim();

    final Widget body = stage == AgentsTakeoverStage.continuing
        ? _continuing(theme, l, name)
        : _waiting(theme, l, name);

    return AgentsNoticeSurface(
      liveRegion: true,
      cardKey: const ValueKey<String>('agents-takeover-card'),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topLeft,
        child: body,
      ),
    );
  }

  Widget _waiting(ThemeData theme, AppLocalizations? l, String name) {
    final ColorScheme scheme = theme.colorScheme;
    final String site = request.site ?? (l?.takeoverThisSite ?? 'this site');
    final String instruction = switch (request.takeoverKind) {
      'login' => l?.takeoverLogin(site) ?? 'Sign in to $site, then tap Done.',
      'two_factor' =>
        l?.takeoverTwoFactor(site) ??
            'Enter the security code for $site, then tap Done.',
      'captcha' =>
        l?.takeoverCaptcha(site) ?? 'Solve the check on $site, then tap Done.',
      _ => l?.takeoverOther(site) ?? 'Finish the step on $site, then tap Done.',
    };

    return AgentsNoticeBody(
      icon: _iconFor(request.takeoverKind),
      title: l?.takeoverTitle(name) ?? '$name needs you in the browser',
      titleKey: const ValueKey<String>('agents-takeover-title'),
      detail: instruction,
      reason: request.reason,
      // A button never grows wider than the card: on a narrow phone at a
      // large text size it scales down instead of overflowing.
      actions: <Widget>[
        for (final Widget button in <Widget>[
          ExpressiveButton(
            key: const ValueKey<String>('agents-takeover-open'),
            label: l?.takeoverOpen ?? 'Open browser',
            icon: Icons.desktop_windows_rounded,
            dense: dense,
            // Never a dead tap: with no transport the view cannot open,
            // and the press simply does nothing until the link is back.
            onTap: onOpenBrowser ?? () {},
            color: onOpenBrowser == null
                ? scheme.primary.withValues(alpha: 0.38)
                : null,
          ),
          if (visited)
            ExpressiveButton(
              key: const ValueKey<String>('agents-takeover-done'),
              label: l?.takeoverDone ?? 'Done',
              icon: Icons.check_circle_outline,
              tonal: true,
              dense: dense,
              onTap: onDone,
            ),
          ExpressiveButton(
            key: const ValueKey<String>('agents-takeover-skip'),
            label: l?.takeoverSkip ?? 'Skip',
            icon: Icons.skip_next_rounded,
            tonal: true,
            dense: dense,
            onTap: onSkip,
          ),
        ])
          FittedBox(fit: BoxFit.scaleDown, child: button),
      ],
    );
  }

  Widget _continuing(ThemeData theme, AppLocalizations? l, String name) {
    final ColorScheme scheme = theme.colorScheme;
    return Row(
      children: <Widget>[
        HugeIcon(HugeIcons.checkmarkCircle02, size: 18, color: scheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            l?.takeoverContinues(name) ?? '$name continues',
            key: const ValueKey<String>('agents-takeover-continues'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  /// One glyph per kind, from the app's own set (docs/DESIGN.md §5).
  static HugeIconData _iconFor(String? kind) => switch (kind) {
    'login' || 'two_factor' => HugeIcons.key01,
    'captcha' => HugeIcons.robot01,
    _ => HugeIcons.globe02,
  };
}
