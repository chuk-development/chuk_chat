import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:chuk_chat/app/shell/shortcut_registry.dart';
import 'package:chuk_chat/features/agents/desktop/desktop_controls.dart'
    show deskPrimaryModifierPressed;
import 'package:chuk_chat/features/settings/widgets/shortcuts_dialog.dart';

/// Window commands for Chats. Editors get first refusal, and the commands
/// still work after clicking outside a field has left focus on the route.
class DesktopChatShortcuts extends StatefulWidget {
  const DesktopChatShortcuts({
    super.key,
    required this.onNewChat,
    required this.onSearch,
    required this.onToggleSidebar,
    this.onUndoCompletion,
    required this.child,
  });

  final VoidCallback onNewChat;
  final VoidCallback onSearch;
  final VoidCallback onToggleSidebar;
  final bool Function()? onUndoCompletion;
  final Widget child;

  @override
  State<DesktopChatShortcuts> createState() => _DesktopChatShortcutsState();
}

class _DesktopChatShortcutsState extends State<DesktopChatShortcuts> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addLateKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeLateKeyEventHandler(_onKey);
    super.dispose();
  }

  KeyEventResult _onKey(KeyEvent event) {
    // KeptTabs keeps the chat mounted behind Sidekicks, which uses the same
    // keys. A menu can cover the chat without taking focus from its composer.
    if (event is! KeyDownEvent ||
        !deskPrimaryModifierPressed() ||
        !mounted ||
        !TickerMode.valuesOf(context).enabled ||
        ModalRoute.isCurrentOf(context) == false) {
      return KeyEventResult.ignored;
    }
    if (AppShortcuts.matches(AppShortcuts.newChat, event)) {
      widget.onNewChat();
    } else if (AppShortcuts.matches(AppShortcuts.searchChats, event)) {
      widget.onSearch();
    } else if (AppShortcuts.matches(AppShortcuts.toggleSidebar, event)) {
      widget.onToggleSidebar();
    } else if (AppShortcuts.matches(AppShortcuts.undoCompletion, event)) {
      if (widget.onUndoCompletion?.call() != true) {
        return KeyEventResult.ignored;
      }
    } else if (AppShortcuts.matches(AppShortcuts.showShortcuts, event)) {
      unawaited(showShortcutsDialog(context));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
