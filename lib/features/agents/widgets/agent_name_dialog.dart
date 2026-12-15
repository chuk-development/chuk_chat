/// Naming an agent: the one surface the app uses to create one and to rename
/// one.
///
/// Behaviour is unchanged: Enter or the submit button returns the trimmed text,
/// Cancel returns null, and the caller decides what an empty or unchanged name
/// means.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/agents/desktop/desktop_dialog.dart';
import 'package:chuk_chat/features/agents/widgets/agent_setup_dialog.dart';

/// Asks for an agent's name. Returns the trimmed text, or null on Cancel.
///
/// The controller belongs to the dialog widget, not to the caller: disposing it
/// right after `showDialog` returns trips "used after dispose" while the route
/// is still animating out under a widget test.
Future<String?> showAgentNameDialog(
  BuildContext context, {
  required String title,
  required String submitLabel,
  String initialName = '',
  String hintText = 'Agent name',
}) => showDialog<String>(
  context: context,
  builder: (_) => AgentNameDialog(
    title: title,
    submitLabel: submitLabel,
    initialName: initialName,
    hintText: hintText,
  ),
);

class AgentNameDialog extends StatefulWidget {
  const AgentNameDialog({
    super.key,
    required this.title,
    required this.submitLabel,
    this.initialName = '',
    this.hintText = 'Agent name',
  });

  final String title;
  final String submitLabel;
  final String initialName;

  /// The field's hint. A computer's name uses the same dialog.
  final String hintText;

  @override
  State<AgentNameDialog> createState() => _AgentNameDialogState();
}

class _AgentNameDialogState extends State<AgentNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text.trim());

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextTheme text = theme.textTheme;
    final bool desk = isAgentsDesktop(context);

    return AgentSetupDialog(
      title: widget.title,
      subtitle: 'You can change it later.',
      submitLabel: widget.submitLabel,
      onSubmit: _submit,
      // Filled, no resting outline and no focus ring: the accent green
      // box around an autofocused field was the loudest thing in the
      // dialog, and it said nothing the caret does not.
      child: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.done,
        cursorColor: scheme.primary,
        style: (desk ? text.bodyLarge : text.titleMedium)?.copyWith(
          fontWeight: FontWeight.w600,
        ),
        decoration: InputDecoration(
          filled: true,
          fillColor: scheme.surfaceContainerHighest,
          hintText: widget.hintText,
          hintStyle: text.titleMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w500,
          ),
          contentPadding: desk
              ? const EdgeInsets.symmetric(horizontal: 14, vertical: 12)
              : const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          border: _fieldBorder,
          enabledBorder: _fieldBorder,
          focusedBorder: _fieldBorder,
        ),
        onSubmitted: (_) => _submit(),
      ),
    );
  }
}

final OutlineInputBorder _fieldBorder = OutlineInputBorder(
  borderRadius: BorderRadius.circular(kRadiusField),
  borderSide: BorderSide.none,
);
