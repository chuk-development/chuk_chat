import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/icons/icon_map.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/features/automations/services/agents_automation.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';

/// One automation as a settings row: what it is, when it runs, what state it
/// is in, and the actions that state allows.
///
/// The row is built like every other row in this app (see
/// `features/settings/widgets/expressive_settings.dart`): a tonal icon tile, a title, one line
/// of facts under it, and the trailing controls on one baseline. Every row is
/// the same height, so a list of them reads as a column and not as a pile.
///
/// The kind is said out loud on the row — `Schedule` or `Watcher` — because
/// the two behave differently and a reader must not have to guess from an
/// icon. A long task text is one line here; a tap opens the whole of it.
///
/// Used by the thread view's strip ([compact]) and by the Automations page.
/// The actions call back; the caller sends the control frame and the row
/// updates when the host's event lands — nothing changes optimistically.
class AutomationCard extends StatefulWidget {
  const AutomationCard({
    super.key,
    required this.automation,
    this.onPause,
    this.onResume,
    this.onCancel,
    this.onEdit,
    this.compact = false,
  });

  final AgentsAutomation automation;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onCancel;

  /// Opens the edit sheet. Null hides the action (a watcher's script is the
  /// model's to change, and a finished row cannot change).
  final VoidCallback? onEdit;

  /// A tighter layout for the strip above a chat: no task text, no expanding.
  final bool compact;

  @override
  State<AutomationCard> createState() => _AutomationCardState();
}

class _AutomationCardState extends State<AutomationCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final m3 = theme.m3;
    final a = widget.automation;

    final Color tone = switch (a.state) {
      'active' => scheme.primaryContainer,
      'paused' => scheme.tertiaryContainer,
      'failed' => scheme.errorContainer,
      _ => m3.surfaceContainerHighest,
    };
    final l10n = AppLocalizations.of(context);
    final IconData icon = switch (a.trigger) {
      'script' => Icons.visibility_outlined,
      'page' => Icons.public,
      'mail' => Icons.mail_outline,
      'webhook' => Icons.link,
      _ => Icons.schedule,
    };
    final String kindLabel = switch (a.trigger) {
      'script' => 'Watcher',
      'page' => l10n?.automationTriggerPage ?? 'Page',
      'mail' => l10n?.automationTriggerMail ?? 'Mail',
      'webhook' => l10n?.automationKindWebhook ?? 'Webhook',
      _ => l10n?.automationTriggerClock ?? 'Schedule',
    };

    // The kind first, then the schedule or the script, then the clock facts.
    // One term per thing: a schedule has a next time, a watcher has reports,
    // a page watch has a next check (a check fires only when the page
    // changed, so it is not a "next run").
    final facts = <String>[
      kindLabel,
      a.specLabel,
      if (a.isActive && a.nextFireAt != null)
        a.isWatchUrl
            ? (l10n?.automationNextCheck(_relative(a.nextFireAt!)) ??
                  'next check ${_relative(a.nextFireAt!)}')
            : 'next ${_relative(a.nextFireAt!)}',
      if (a.lastFiredAt != null) 'last ${_relative(a.lastFiredAt!)}',
      if (a.fireCount > 0)
        a.fireCount == 1 ? 'fired once' : 'fired ${a.fireCount}×',
      if (a.suppressedCount > 0) '${a.suppressedCount} folded',
      // Late fires past the catch-up window, and a pending retry after a
      // network failure (docs/WIRE_CONTRACT.md, "Automation guards").
      if (a.skippedCount > 0)
        l10n?.automationSkipped('${a.skippedCount}') ??
            'skipped ${a.skippedCount}',
      if (a.retryAt case final DateTime retryAt
          when retryAt.isAfter(DateTime.now()))
        l10n?.automationRetryAt(_relative(retryAt)) ??
            'retry ${_relative(retryAt)}',
      if (a.notifiesOnChange)
        l10n?.automationNotifyChangeShort ?? 'notifies when relevant',
      if (a.unchangedCount == 1) l10n?.automationQuietOne ?? 'quiet 1 run',
      if (a.unchangedCount > 1)
        l10n?.automationQuietMany('${a.unchangedCount}') ??
            'quiet ${a.unchangedCount} runs',
    ];
    final String? lastSummary = widget.compact ? null : a.lastSummary;

    // The task text is a full-page detail; the last error belongs everywhere,
    // including the strip above a chat — it is the reason a watcher stopped.
    final bool hasPrompt = !widget.compact && a.prompt.isNotEmpty;
    final bool hasError = a.lastError != null;
    final bool hasDetail =
        hasPrompt || hasError || (!widget.compact && a.lastSummary != null);

    final Widget row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The icon tile is the same box on every row, so the text column
        // starts at the same x down the whole list.
        ExpressiveIconTile(
          icon: icon,
          tone: tone,
          size: widget.compact ? 34 : 40,
        ),
        SizedBox(width: widget.compact ? 10 : 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // The name has its own line (two lines at most): sharing one
              // line with the state badge and the controls cut it to a few
              // letters on a 360 px phone. The state and the controls follow
              // on the line below, then the facts.
              Text(
                a.name,
                maxLines: widget.compact ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ExpressiveBadge(a.state, tone: tone),
                  const Spacer(),
                  if (!a.isOver) _actions(),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                facts.join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: m3.onSurfaceVariant,
                ),
              ),
              if (hasDetail) ...[
                const SizedBox(height: 6),
                if (hasPrompt)
                  Text(
                    a.prompt,
                    maxLines: _open ? 40 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: m3.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                if (lastSummary != null) ...[
                  if (hasPrompt) const SizedBox(height: 4),
                  Text(
                    '${l10n?.automationLastResult ?? 'Last result'}: '
                    '$lastSummary',
                    key: ValueKey<String>('automation-summary-${a.id}'),
                    maxLines: _open ? 20 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface,
                      height: 1.35,
                    ),
                  ),
                ],
                if (hasError) ...[
                  if (hasPrompt || lastSummary != null)
                    const SizedBox(height: 4),
                  Text(
                    a.lastError!,
                    maxLines: _open ? 20 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ],
    );

    if (widget.compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: ExpressiveTile(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: row,
        ),
      );
    }
    return ExpressiveTile(
      onTap: hasDetail ? () => setState(() => _open = !_open) : null,
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: row,
    );
  }

  /// Pause / Resume and Cancel, on the same line as the state badge. Every
  /// button is the same box, so the right edge of every row lines up.
  Widget _actions() {
    final a = widget.automation;
    final l10n = AppLocalizations.of(context);
    final buttons = <Widget>[
      if (widget.onEdit != null && !a.isWatcher)
        _action(
          Icons.edit_outlined,
          l10n?.automationEditTooltip ?? 'Edit',
          widget.onEdit!,
        ),
      if (a.isActive && widget.onPause != null)
        _action(Icons.pause_circle_outline, 'Pause', widget.onPause!),
      if (a.isPaused && widget.onResume != null)
        _action(Icons.play_circle_outline, 'Resume', widget.onResume!),
      if (widget.onCancel != null)
        _action(Icons.cancel_outlined, 'Cancel', widget.onCancel!),
    ];
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, children: buttons);
  }

  Widget _action(IconData icon, String tooltip, VoidCallback onPressed) =>
      IconButton(
        tooltip: tooltip,
        icon: AppIcon(icon, size: 20),
        onPressed: onPressed,
        padding: EdgeInsets.zero,
        // Material's minimum: the row is dense, the target is not.
        constraints: const BoxConstraints.tightFor(
          width: MobileLayout.minTouchTarget,
          height: MobileLayout.minTouchTarget,
        ),
      );

  static String _relative(DateTime when) {
    final now = DateTime.now();
    final delta = when.difference(now);
    final abs = delta.abs();
    String unit;
    if (abs.inSeconds < 60) {
      unit = '${abs.inSeconds}s';
    } else if (abs.inMinutes < 60) {
      unit = '${abs.inMinutes}m';
    } else if (abs.inHours < 48) {
      unit = '${abs.inHours}h';
    } else {
      unit = '${abs.inDays}d';
    }
    return delta.isNegative ? '$unit ago' : 'in $unit';
  }
}
