// lib/widgets/agents_save_login_offer.dart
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
import 'package:chuk_chat/services/agents/agents_login_vault.dart';
import 'package:chuk_chat/services/agents/agents_relay_client.dart';
import 'package:chuk_chat/ui/expressive/huge_icon.dart';
import 'package:chuk_chat/ui/expressive/motion.dart';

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
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final AppLocalizations? l = AppLocalizations.of(context);
    final String site = Uri.tryParse(origin)?.host ?? origin;
    return Semantics(
      container: true,
      child: Container(
        key: const ValueKey<String>('agents-save-login-offer'),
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
                    HugeIcons.key01,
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
                        l?.takeoverSaveLogin(site) ?? 'Save login for $site',
                        key: const ValueKey<String>('agents-save-login-title'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l?.takeoverSaveLoginHelp ??
                            'Next time the agent signs in by itself. You '
                                'type the password; the agent never sees it.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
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
            ),
          ],
        ),
      ),
    );
  }
}
