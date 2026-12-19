// lib/features/payments/widgets/cancel_contract_link.dart
//
// "Cancel contract here" (§ 312k BGB) and "Withdraw from contract" (withdrawal
// function, Art. 11a Directive 2011/83/EU). German law requires clearly
// visible buttons that work without a sign-in. The forms live on the website
// and post to `POST /v1/contract/cancel` on the API server, so the app only
// opens them. Shown as a small footer line on the sign-in page, at the end of
// the settings list and on the pricing page.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';

/// The cancellation form for [languageCode]. German gets the German page,
/// every other language the English one (the website has only these two).
String cancelContractUrl(String languageCode) => languageCode == 'de'
    ? 'https://chuk.chat/de/kuendigen/'
    : 'https://chuk.chat/en/cancel-contract/';

/// The withdrawal part of the same page.
String withdrawContractUrl(String languageCode) => languageCode == 'de'
    ? 'https://chuk.chat/de/kuendigen/#widerruf'
    : 'https://chuk.chat/en/cancel-contract/#withdraw';

String _languageCode(BuildContext context) =>
    AppLocalizations.of(context)?.locale.languageCode ??
    Localizations.localeOf(context).languageCode;

/// The consent links on the order page: German pages for German, else
/// English ([page] is `cancellation` or `terms`).
String legalPageUrl(String languageCode, String page) =>
    'https://chuk.chat/${languageCode == 'de' ? 'de' : 'en'}/$page/';

/// Opens [url]. When the browser does not open, the user gets the address
/// in a notice, so the legally required form stays reachable.
void _open(BuildContext context, String url) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final message = AppLocalizations.of(context)?.linkOpenFailed(url) ?? url;
  unawaited(() async {
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      opened = false;
    }
    if (!opened && messenger != null && messenger.mounted) {
      AppNotifications.showOn(
        messenger,
        message,
        duration: const Duration(seconds: 8),
        kind: AppNotificationKind.error,
      );
    }
  }());
}

/// "Cancel contract here" (§ 312k BGB) and "Withdraw from contract here"
/// (Art. 11a) as one quiet line of small text links. It sits at the foot of
/// the sign-in page, the settings list and the pricing page: always there,
/// never in the way.
class ContractFooterLinks extends StatelessWidget {
  const ContractFooterLinks({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    if (l == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7);
    final style = theme.textTheme.bodySmall?.copyWith(
      fontSize: 11,
      color: color,
    );
    Widget link(String label, String url) => InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => _open(context, url),
      // Small text, full 48 dp tap target.
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Align(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(label, style: style),
          ),
        ),
      ),
    );
    final code = _languageCode(context);
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        link(l.cancelContractHere, cancelContractUrl(code)),
        Text('·', style: style),
        link(l.withdrawContract, withdrawContractUrl(code)),
      ],
    );
  }
}
