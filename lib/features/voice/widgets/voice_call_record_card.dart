// A finished call: a compact voice message with a scrollable transcript.
// The header remains reachable even at the end of a long call.
import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/features/agents/thread/agent_thread_accent.dart';
import 'package:chuk_chat/features/voice/voice_call_models.dart';
import 'package:chuk_chat/features/voice/widgets/voice_agent_card.dart';
import 'package:chuk_chat/features/voice/widgets/voice_call_panel.dart';

class VoiceCallRecordCard extends StatefulWidget {
  const VoiceCallRecordCard(
    this.record, {
    super.key,
    this.assistantLabel,
    this.agents,
    this.initiallyExpanded = false,
    this.onTakeOver,
  });

  final VoiceCallRecord record;

  /// The name on the agent's lines. Null: "Agent" in an Agents thread,
  /// "Assistant" in a chat.
  final String? assistantLabel;
  final bool? agents;
  final bool initiallyExpanded;

  /// Hands the open requests to the chat model ("Hand to chat"). Shown
  /// while they were not sent; null hides the button.
  final VoidCallback? onTakeOver;

  @override
  State<VoiceCallRecordCard> createState() => _VoiceCallRecordCardState();
}

class _VoiceCallRecordCardState extends State<VoiceCallRecordCard> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final l10n =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final ColorScheme scheme = theme.colorScheme;
    final VoiceCallRecord record = widget.record;
    final String assistant =
        widget.assistantLabel ??
        (record.mode == VoiceCallMode.agents ? 'Agent' : 'Assistant');
    final colors = userMessageColors(
      context,
      agents: widget.agents ?? (record.mode == VoiceCallMode.agents),
    );
    final ink = colors.ink;
    final hasContent =
        record.turns.isNotEmpty ||
        record.cards.isNotEmpty ||
        record.summaryState != VoiceSummaryState.none ||
        record.summary != null ||
        record.openTasks.isNotEmpty;
    final expanded = _expanded && hasContent;
    final timeline = expanded ? voiceCallTimeline(record) : const <Object>[];
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: expanded ? 620 : 260),
        child: Material(
          color: colors.fill,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: switch (colors.border) {
              final color? => BorderSide(color: color),
              null => BorderSide.none,
            },
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                button: hasContent,
                expanded: hasContent ? expanded : null,
                child: InkWell(
                  onTap: hasContent
                      ? () => setState(() => _expanded = !expanded)
                      : null,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
                    child: Row(
                      mainAxisSize: expanded
                          ? MainAxisSize.max
                          : MainAxisSize.min,
                      children: [
                        CircleAvatar(
                          radius: 17,
                          backgroundColor: ink.withValues(alpha: 0.12),
                          child: HugeIcon(
                            HugeIcons.call02,
                            size: 17,
                            color: ink,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          fit: expanded ? FlexFit.tight : FlexFit.loose,
                          child: Text(
                            describeVoiceCall(record),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (hasContent) ...[
                          const SizedBox(width: 10),
                          RotatedBox(
                            quarterTurns: expanded ? 2 : 0,
                            child: HugeIcon(
                              HugeIcons.arrowDown01,
                              size: 16,
                              color: ink,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              if (expanded)
                Material(
                  color: scheme.surfaceContainerHigh,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.48,
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final item in timeline)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: switch (item) {
                                final VoiceTurn turn => Align(
                                  alignment: turn.isUser
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                                  child: VoiceTurnLine(
                                    turn: turn,
                                    userLabel: l10n.voiceCallYou,
                                    assistantLabel: assistant,
                                    textAlign: turn.isUser
                                        ? TextAlign.right
                                        : TextAlign.left,
                                  ),
                                ),
                                final VoiceCard card => VoiceAgentCard(
                                  card: card,
                                ),
                                _ => const SizedBox.shrink(),
                              },
                            ),
                          ..._summary(theme, record, l10n),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _summary(
    ThemeData theme,
    VoiceCallRecord record,
    AppLocalizations l10n,
  ) {
    final ColorScheme scheme = theme.colorScheme;
    final TextStyle? quiet = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final String? summary = record.summary?.trim();
    final String? note = switch (record.summaryState) {
      VoiceSummaryState.pending => l10n.voiceCallSummarizing,
      VoiceSummaryState.failed => l10n.voiceCallSummaryFailed,
      _ => null,
    };
    final bool canHandOver =
        record.takeover == VoiceTakeoverState.pending &&
        record.openTasks.isNotEmpty &&
        widget.onTakeOver != null;
    return <Widget>[
      if (record.openTasks.isNotEmpty) ...<Widget>[
        const SizedBox(height: 8),
        Text(
          record.takeover == VoiceTakeoverState.sent
              ? l10n.voiceCallSent
              : l10n.voiceCallPending,
          style: theme.textTheme.labelMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        for (final String task in record.openTasks)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('• $task', style: theme.textTheme.bodySmall),
          ),
      ],
      if (canHandOver) ...<Widget>[
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonal(
            onPressed: widget.onTakeOver,
            child: Text(l10n.voiceCallHandOver),
          ),
        ),
      ],
      if (summary != null && summary.isNotEmpty) ...<Widget>[
        const Divider(height: 24),
        Text(l10n.voiceCallSummary, style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        Text(
          summary,
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurface),
        ),
      ] else if (note != null) ...<Widget>[
        const SizedBox(height: 6),
        Text(note, style: quiet),
      ],
    ];
  }
}

/// The record's turns and cards in one list, by time. A card sorts after a
/// turn that started at the same moment (the words came first).
List<Object> voiceCallTimeline(VoiceCallRecord record) {
  final List<(DateTime, int, Object)> items = <(DateTime, int, Object)>[
    for (final VoiceTurn t in record.turns) (t.at, 0, t),
    for (final VoiceCard c in record.cards) (c.at, 1, c),
  ];
  // Stable: equal keys keep the order they were written in.
  final List<(DateTime, int, Object)> sorted = <(DateTime, int, Object)>[];
  for (final (DateTime, int, Object) item in items) {
    int at = sorted.length;
    while (at > 0) {
      final (DateTime, int, Object) prev = sorted[at - 1];
      final int byTime = prev.$1.compareTo(item.$1);
      if (byTime < 0 || (byTime == 0 && prev.$2 <= item.$2)) break;
      at--;
    }
    sorted.insert(at, item);
  }
  return <Object>[for (final (DateTime, int, Object) i in sorted) i.$3];
}

/// Keep seconds visible even on longer calls.
String describeVoiceCall(VoiceCallRecord record) =>
    'Voice Call · ${formatVoiceCallClock(record.duration)}';
