import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/text/format_bytes.dart';
import 'package:chuk_chat/features/agents/approvals/agents_action_approval_card.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/ask_user_card.dart';

/// A host request which blocks the run until the user answers.
class _ThreadRequest extends StatelessWidget {
  const _ThreadRequest({
    required this.icon,
    required this.title,
    required this.children,
  });
  final IconData icon;
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                AppIcon(icon, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            ...children,
          ],
        ),
      ),
    );
  }
}

class ThreadPublishRequest extends StatelessWidget {
  const ThreadPublishRequest({
    super.key,
    required this.request,
    required this.decision,
    required this.onDecide,
  });
  final AgentsRelayApprovalRequest request;
  final bool? decision;
  final ValueChanged<bool> onDecide;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detailStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final approved = decision;
    final files = request.fileCount == 1
        ? '1 file'
        : '${request.fileCount} files';
    final color = approved == true
        ? theme.colorScheme.primary
        : theme.hintColor;
    return _ThreadRequest(
      icon: Icons.public,
      title: 'Publish to the web?',
      children: [
        const SizedBox(height: 2),
        Text(
          '${request.name.isEmpty ? request.path : request.name} · $files · ${formatBytes(request.totalBytes)}',
          style: detailStyle,
        ),
        if (request.public)
          Text(
            'This site will be PUBLIC — anyone with the link can view it.',
            style: detailStyle,
          ),
        if (approved == null)
          AskUserCard(
            options: const ['Publish', 'Deny'],
            onSelect: (answer) => onDecide(answer == 'Publish'),
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Row(
              children: [
                AppIcon(
                  approved ? Icons.check_circle_outline : Icons.block,
                  size: 16,
                  color: color,
                ),
                const SizedBox(width: 6),
                Text(
                  approved
                      ? 'Published'
                      : (request.isDecided
                            ? AgentsActionApprovalCard.closedLabel(
                                AppLocalizations.of(context),
                                request,
                              )
                            : 'Denied'),
                  style: theme.textTheme.bodySmall?.copyWith(color: color),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The thread keeps the field controllers across a temporary disconnect.
/// Stored values never enter this widget, only their names.
class ThreadSecretRequest extends StatelessWidget {
  const ThreadSecretRequest({
    super.key,
    required this.purpose,
    required this.fields,
    required this.savedNames,
    required this.busy,
    required this.onSave,
    required this.onSkip,
  });
  final String purpose;
  final Map<String, TextEditingController> fields;
  final ValueNotifier<List<String>> savedNames;
  final bool busy;
  final VoidCallback onSave;
  final VoidCallback onSkip;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detailStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return ValueListenableBuilder<List<String>>(
      valueListenable: savedNames,
      builder: (context, setNames, _) => _ThreadRequest(
        icon: Icons.key_outlined,
        title: 'The agent needs API keys',
        children: [
          if (purpose.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(purpose, style: detailStyle),
          ],
          const SizedBox(height: 8),
          for (final name in fields.keys)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                key: ValueKey<String>('secret-field-$name'),
                controller: fields[name],
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                enabled: !busy,
                decoration: InputDecoration(
                  labelText: name,
                  isDense: true,
                  border: const OutlineInputBorder(),
                  helperText: setNames.contains(name)
                      ? 'Already set. Leave blank to keep it.'
                      : null,
                  suffixIcon: setNames.contains(name)
                      ? const AppIcon(Icons.check, size: 18)
                      : null,
                ),
                onSubmitted: (_) => onSave(),
              ),
            ),

          Text(
            'The agent never sees a value; outputs show '
            '[REDACTED:NAME]. Values under 8 characters are not masked.',
            style: detailStyle,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              FilledButton(
                onPressed: busy ? null : onSave,
                child: const Text('Save keys'),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: busy ? null : onSkip,
                child: const Text('Skip'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
