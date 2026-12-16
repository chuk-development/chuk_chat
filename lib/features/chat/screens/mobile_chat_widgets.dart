// lib/features/chat/screens/mobile_chat_widgets.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:chuk_chat/core/platform/shift_key_tracker.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

/// Build a tiny icon button widget
Widget buildTinyIconButton({
  required IconData icon,
  required VoidCallback? onTap,
  required bool isActive,
  required Color color,
  double buttonSize = 38,
  double cornerRadius = 12,
  double iconSize = 18,
  String? semanticsId,
}) {
  final Color effectiveColor = isActive ? color : color.withValues(alpha: 0.6);

  final result = Material(
    color: Colors.transparent,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(cornerRadius),
      child: Container(
        width: buttonSize,
        height: buttonSize,
        decoration: BoxDecoration(
          color: isActive ? color.withValues(alpha: 0.15) : Colors.transparent,
          borderRadius: BorderRadius.circular(cornerRadius),
        ),
        child: AppIcon(icon, size: iconSize, color: effectiveColor),
      ),
    ),
  );
  if (semanticsId != null) {
    return Semantics(identifier: semanticsId, child: result);
  }
  return result;
}

/// Build keyboard listener for text field (handles Enter/Shift+Enter)
Widget buildKeyboardListener({
  required FocusNode focusNode,
  required TextEditingController controller,
  required VoidCallback onSend,
  required Widget child,
}) {
  return KeyboardListener(
    focusNode: focusNode,
    onKeyEvent: (event) {
      if (event is! KeyDownEvent) return;
      if (event.logicalKey != LogicalKeyboardKey.enter) return;

      if (isShiftKeyPressed) {
        final value = controller.value;
        final updatedText = value.text.replaceRange(
          value.selection.start,
          value.selection.end,
          '\n',
        );
        controller.value = value.copyWith(
          text: updatedText,
          selection: TextSelection.collapsed(offset: value.selection.start + 1),
        );
        return;
      }

      onSend();
    },
    child: child,
  );
}
