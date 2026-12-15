/// The desktop sidebar's one open/closed state in the Agents build.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether the desktop sidebar is open, shared by both halves of the
/// Agents build: chuk's Chats sidebar (`RootWrapperDesktop`) and the
/// Agents roster. Opened in one half, it is open in the other one too;
/// folded in one, folded in both (owner, CHAT-262).
///
/// The value survives a restart ([prefsKey]). Before the first [load]
/// finishes, it is [defaultExpanded]. A change the user makes before the
/// load finishes wins over the stored value.
///
/// The phone has its own shared value (a drawer, never stored): this one
/// is the desktop's only.
class DesktopSidebarState extends ChangeNotifier
    implements ValueListenable<bool> {
  DesktopSidebarState({this.persist = true});

  /// Where the value is stored.
  static const String prefsKey = 'desktop.sidebar.expanded_v1';

  /// The Agents roster's old pane record. Its `collapsed` entry is read
  /// once, when [prefsKey] is not set yet.
  static const String legacyAgentsPanesKey = 'agents.desktop.panes_v1';

  /// Open, as the Agents roster always started.
  static const bool defaultExpanded = true;

  /// Whether the value is read from and written to SharedPreferences.
  final bool persist;

  bool _value = defaultExpanded;
  bool _changedByUser = false;
  bool _disposed = false;

  @override
  bool get value => _value;

  /// Opens or folds the sidebar in both halves and stores the value.
  void setExpanded(bool expanded) {
    _changedByUser = true;
    if (_value == expanded) return;
    _value = expanded;
    notifyListeners();
    if (persist) unawaited(_save());
  }

  void toggle() => setExpanded(!_value);

  /// Reads the stored value. Falls back to the Agents roster's old
  /// `collapsed` entry, then to [defaultExpanded].
  Future<void> load() async {
    if (!persist) return;
    bool? stored;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      stored = prefs.getBool(prefsKey);
      if (stored == null) {
        final String? raw = prefs.getString(legacyAgentsPanesKey);
        if (raw != null) {
          final Object? data = jsonDecode(raw);
          if (data is Map && data['collapsed'] is bool) {
            stored = data['collapsed'] != true;
            // Moved over once: from now on the value lives under [prefsKey].
            await prefs.setBool(prefsKey, stored);
          }
        }
      }
    } catch (_) {
      // A value that cannot be read is the default.
    }
    if (_disposed || _changedByUser || stored == null) return;
    if (stored == _value) return;
    _value = stored;
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefsKey, _value);
    } catch (_) {
      // Losing it costs the next launch its sidebar state, nothing more.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
