// lib/features/agents/approvals/agents_save_login_offer.dart
//
// "Save login for <site>": the offer a thread shows after the user signed
// in for the agent in its browser (a `browser_takeover` of kind `login`
// that ended "done"; docs/WIRE_CONTRACT.md, "Login vault for the browser",
// app work 8; CHAT-197). Saved, the agent signs in on that site by itself
// next time through the login vault, and never sees the password.
//
// The app knows only the site. The user types the username and the
// password in the vault sheet; nothing secret is filled in for them.

import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/agents/services/agents_login_vault.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/features/agents/thread/agents_notice_card.dart';

/// The origin a "Save this login?" offer names for [request], or null when
/// it offers nothing: not a login takeover, or no https origin to be had.
/// The page URL wins over the host name the model gave.
String? saveLoginOriginFor(AgentsRelayApprovalRequest request) {
  if (!request.isTakeover || request.takeoverKind != 'login') return null;
  final String? url = request.url;
  final String? site = request.site;
  return (url == null ? null : loginOriginOf(url)) ??
      (site == null ? null : loginOriginOf(site));
}

class AgentsSaveLoginOffer extends StatelessWidget {
  const AgentsSaveLoginOffer({
    super.key,
    required this.origin,
    required this.onSave,
    required this.onDismiss,
    this.dense = false,
  });

  /// `scheme://host[:port]`, as the vault keeps it.
  final String origin;
  final VoidCallback onSave;
  final VoidCallback onDismiss;

  /// Desktop size (docs/DESIGN.md §14.8): the dense buttons.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations? l = AppLocalizations.of(context);
    final String site = Uri.tryParse(origin)?.host ?? origin;
    return AgentsNoticeCard(
      cardKey: const ValueKey<String>('agents-save-login-offer'),
      icon: HugeIcons.key01,
      title: l?.takeoverSaveLogin(site) ?? 'Save login for $site',
      titleKey: const ValueKey<String>('agents-save-login-title'),
      detail:
          l?.takeoverSaveLoginHelp ??
          'Next time the agent signs in by itself. You '
              'type the password; the agent never sees it.',
      actions: <Widget>[
        for (final Widget button in <Widget>[
          ExpressiveButton(
            key: const ValueKey<String>('agents-save-login-save'),
            label: l?.loginVaultSave ?? 'Save',
            icon: Icons.check,
            dense: dense,
            onTap: onSave,
          ),
          ExpressiveButton(
            key: const ValueKey<String>('agents-save-login-dismiss'),
            label: l?.takeoverSaveLoginNotNow ?? 'Not now',
            icon: Icons.close,
            tonal: true,
            dense: dense,
            onTap: onDismiss,
          ),
        ])
          FittedBox(fit: BoxFit.scaleDown, child: button),
      ],
    );
  }
}
