// lib/features/settings/services/computer_in_chats_setting.dart
//
// "Use my cloud computer in chats" (docs/agents/BOX_FOR_CHATS.md, item 8).
//
// Two choices, both stored per device:
//
//  * the cloud computer: ON by default. A booked box is there to work, and
//    its commands run fenced in a folder of the chat (no secrets in reach);
//  * the user's own PC: OFF by default. A PC is the user's real account, so
//    it is used only after an explicit "yes", and only when the host reports
//    that bubblewrap fences the commands (`chat_tools_sandboxed`).

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The two stored choices.
@immutable
class ComputerInChatsChoice {
  const ComputerInChatsChoice({required this.cloud, required this.pc});

  /// Use the cloud computer in normal chats. Default on.
  final bool cloud;

  /// Use the user's own PC in normal chats. Default off.
  final bool pc;

  static const ComputerInChatsChoice defaults = ComputerInChatsChoice(
    cloud: true,
    pc: false,
  );

  @override
  bool operator ==(Object other) =>
      other is ComputerInChatsChoice && other.cloud == cloud && other.pc == pc;

  @override
  int get hashCode => Object.hash(cloud, pc);
}

/// One shared instance.
class ComputerInChatsSetting extends ValueNotifier<ComputerInChatsChoice> {
  ComputerInChatsSetting._() : super(ComputerInChatsChoice.defaults);

  static final ComputerInChatsSetting instance = ComputerInChatsSetting._();

  /// Stable storage keys. Do not change them: a change drops the choice.
  static const String cloudKey = 'computer_in_chats_cloud';
  static const String pcKey = 'computer_in_chats_pc';

  bool _loaded = false;

  /// Read the stored choice. Runs once; never throws.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      value = ComputerInChatsChoice(
        cloud: prefs.getBool(cloudKey) ?? true,
        pc: prefs.getBool(pcKey) ?? false,
      );
    } catch (_) {
      // No stored value is a valid state: keep the defaults.
    }
  }

  Future<void> setCloud(bool enabled) =>
      _store(cloudKey, ComputerInChatsChoice(cloud: enabled, pc: value.pc));

  Future<void> setPc(bool enabled) =>
      _store(pcKey, ComputerInChatsChoice(cloud: value.cloud, pc: enabled));

  Future<void> _store(String key, ComputerInChatsChoice next) async {
    _loaded = true;
    value = next;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, key == cloudKey ? next.cloud : next.pc);
    } catch (_) {
      // The choice still holds for this run.
    }
  }

  @visibleForTesting
  void resetForTest() {
    _loaded = false;
    value = ComputerInChatsChoice.defaults;
  }
}
