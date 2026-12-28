// lib/features/model_selection/widgets/per_model_system_prompt_sheet.dart
import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/feedback/app_notification.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/model_selection/services/per_model_system_prompt_service.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/components/app_sheet.dart';

/// Bottom sheet for editing a per-model system prompt and merge mode.
///
/// Returns `true` when the user saved or deleted the config so the caller can
/// refresh its state, `false`/`null` on cancel.
Future<bool?> showPerModelSystemPromptSheet({
  required BuildContext context,
  required String modelId,
  required String modelName,
  ModelPromptConfig? initial,
}) {
  return showAppSheet<bool>(
    context,
    builder: (_) => _PerModelSystemPromptEditor(
      modelId: modelId,
      modelName: modelName,
      initial: initial,
    ),
  );
}

class _PerModelSystemPromptEditor extends StatefulWidget {
  const _PerModelSystemPromptEditor({
    required this.modelId,
    required this.modelName,
    required this.initial,
  });

  final String modelId;
  final String modelName;
  final ModelPromptConfig? initial;

  @override
  State<_PerModelSystemPromptEditor> createState() =>
      _PerModelSystemPromptEditorState();
}

class _PerModelSystemPromptEditorState
    extends State<_PerModelSystemPromptEditor> {
  late final TextEditingController _ctrl;
  late ModelPromptMode _mode;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial?.prompt ?? '');
    _mode = widget.initial?.mode ?? ModelPromptMode.append;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    // Capture localized failure message and the messenger BEFORE the await
    // so we don't reach for `context` after an async gap.
    final AppLocalizations l = AppLocalizations.of(context)!;
    final failureMessage = l.perModelPromptSaveFailed;
    final String tryAgain = l.errActionTryAgain;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final text = _ctrl.text;
    final config = ModelPromptConfig(prompt: text, mode: _mode);
    final ok = await PerModelSystemPromptService.save(widget.modelId, config);
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      navigator.pop(true);
    } else {
      // The sheet stays open with the typed prompt (CHAT-434).
      AppNotifications.showOn(
        messenger,
        failureMessage,
        kind: AppNotificationKind.error,
        duration: const Duration(seconds: 7),
        actionLabel: tryAgain,
        onAction: _save,
      );
    }
  }

  Future<void> _delete() async {
    if (_saving) return;
    setState(() => _saving = true);
    final l = AppLocalizations.of(context)!;
    final failureMessage = l.perModelPromptDeleteFailed;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final ok = await PerModelSystemPromptService.delete(widget.modelId);
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      navigator.pop(true);
    } else {
      AppNotifications.showOn(
        messenger,
        failureMessage,
        kind: AppNotificationKind.error,
        duration: const Duration(seconds: 7),
        actionLabel: l.errActionTryAgain,
        onAction: _delete,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final m3 = theme.m3;
    final hasInitial = widget.initial != null;

    return AppSheetFrame(
      title: l.perModelPromptTitle,
      subtitle: widget.modelName,
      footer: Row(
        children: [
          if (hasInitial) ...[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _saving ? null : _delete,
                icon: const AppIcon(Icons.delete_outline, size: 18),
                label: Text(
                  l.perModelPromptRemove,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? l.saving : l.save),
            ),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.perModelPromptHint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: m3.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.4,
            ),
            child: TextField(
              controller: _ctrl,
              maxLines: null,
              minLines: 5,
              expands: false,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              decoration: InputDecoration(
                hintText: l.perModelPromptPlaceholder,
                filled: true,
                fillColor: m3.surfaceContainerHigh,
                contentPadding: const EdgeInsets.all(14),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(l.perModelPromptModeLabel, style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          _ModeChips(mode: _mode, onChanged: (m) => setState(() => _mode = m)),
          const SizedBox(height: 8),
          Text(
            _modeDescription(l, _mode),
            style: theme.textTheme.bodySmall?.copyWith(
              color: m3.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  String _modeDescription(AppLocalizations l, ModelPromptMode mode) {
    switch (mode) {
      case ModelPromptMode.off:
        return l.perModelPromptModeOffHint;
      case ModelPromptMode.replace:
        return l.perModelPromptModeReplaceHint;
      case ModelPromptMode.append:
        return l.perModelPromptModeAppendHint;
      case ModelPromptMode.prepend:
        return l.perModelPromptModePrependHint;
    }
  }
}

class _ModeChips extends StatelessWidget {
  const _ModeChips({required this.mode, required this.onChanged});

  final ModelPromptMode mode;
  final ValueChanged<ModelPromptMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final entries = <(ModelPromptMode, String)>[
      (ModelPromptMode.off, l.perModelPromptModeOff),
      (ModelPromptMode.append, l.perModelPromptModeAppend),
      (ModelPromptMode.prepend, l.perModelPromptModePrepend),
      (ModelPromptMode.replace, l.perModelPromptModeReplace),
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: entries.map((e) {
        final selected = mode == e.$1;
        return ChoiceChip(
          label: Text(e.$2),
          selected: selected,
          onSelected: (_) => onChanged(e.$1),
        );
      }).toList(),
    );
  }
}
