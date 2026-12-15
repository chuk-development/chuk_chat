import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/theme/color_extensions.dart';

/// The shared sign-in and recovery card. Only the sign-in page scrolls.
class AuthFormPage extends StatelessWidget {
  const AuthFormPage({
    super.key,
    required this.formKey,
    required this.children,
    this.scrollable = false,
  });

  final GlobalKey<FormState> formKey;
  final List<Widget> children;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final background = theme.scaffoldBackgroundColor;
    final foreground = theme.iconTheme.color ?? Colors.white;
    final card = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: Card(
        color: background.lighten(0.05),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: foreground.withValues(alpha: 0.2)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ),
    );
    return Scaffold(
      backgroundColor: background,
      body: Center(
        child: scrollable ? SingleChildScrollView(child: card) : card,
      ),
    );
  }
}

class AuthSubmitButton extends StatelessWidget {
  const AuthSubmitButton({
    super.key,
    required this.busy,
    required this.onPressed,
    required this.label,
  });

  final bool busy;
  final VoidCallback? onPressed;
  final String label;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: ElevatedButton(
        onPressed: busy ? null : onPressed,
        child: busy
            ? const SizedBox(
                height: 20,
                width: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(label),
      ),
    );
  }
}
