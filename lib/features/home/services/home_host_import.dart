// lib/features/home/services/home_host_import.dart
//
// The bridge from the old host dashboard to the HTML Home
// (docs/HOME_HTML.md §7). Agents threads run their tools on the host, and
// the host has no chat key, so it keeps writing its own native dashboard.
// The app folds each host document into the Home document:
//
//  * a host widget Home does not have yet is added from a template, with
//    all its data in `state` and `source: "host:<id>"`;
//  * a linked widget that the host changed after the last import: a tracker
//    gets the newer entries, other types get the host data as new state.
//    Its HTML stays, the user may have restyled it;
//  * a widget the host removed stays on Home.
//
// Pure: the same input gives the same output, and a second run changes
// nothing (the caller then skips the write).

import 'dart:convert';

import 'package:chuk_chat/features/dashboard/services/dashboard_model.dart';
import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/render/home_templates.dart';

const Set<String> _meta = <String>{
  'id',
  'type',
  'title',
  'size',
  'by',
  'updated_at',
};

Map<String, dynamic> _stateOf(DashboardWidget w) => <String, dynamic>{
  for (final MapEntry<String, dynamic> e in w.toJson().entries)
    if (!_meta.contains(e.key)) e.key: e.value,
};

/// Folds tracker entries older than 14 days into one per day, then keeps
/// the newest [kHomeTrackerEntries]. Sorted oldest first.
List<Map<String, dynamic>> foldTrackerEntries(List<Object?> raw, DateTime now) {
  final List<(DateTime, double)> entries = <(DateTime, double)>[];
  for (final Object? e in raw) {
    if (e is! Map) continue;
    final Object? at = e['at'];
    final Object? value = e['value'];
    final DateTime? t = at is String ? DateTime.tryParse(at) : null;
    if (t == null || value is! num) continue;
    entries.add((t, value.toDouble()));
  }
  entries.sort((a, b) => a.$1.compareTo(b.$1));
  final DateTime cut = DateTime(
    now.year,
    now.month,
    now.day,
  ).subtract(const Duration(days: 14));
  final Map<DateTime, double> perDay = <DateTime, double>{};
  final List<Map<String, dynamic>> recent = <Map<String, dynamic>>[];
  for (final (DateTime at, double value) in entries) {
    final DateTime local = at.toLocal();
    if (!local.isBefore(cut) || entries.length <= kHomeTrackerEntries) {
      recent.add(<String, dynamic>{'at': isoWithOffset(at), 'value': value});
      continue;
    }
    final DateTime day = DateTime(local.year, local.month, local.day, 12);
    perDay[day] = (perDay[day] ?? 0) + value;
  }
  final List<Map<String, dynamic>> out = <Map<String, dynamic>>[
    for (final MapEntry<DateTime, double> e in perDay.entries)
      <String, dynamic>{'at': isoWithOffset(e.key), 'value': e.value},
    ...recent,
  ];
  return out.length <= kHomeTrackerEntries
      ? out
      : out.sublist(out.length - kHomeTrackerEntries);
}

Map<String, dynamic> _fitState(Map<String, dynamic> state, DateTime now) {
  final Object? entries = state['entries'];
  if (entries is List) {
    state = <String, dynamic>{
      ...state,
      'entries': foldTrackerEntries(entries, now),
    };
  }
  // A state that is still too large keeps only its newest list items.
  while (utf8.encode(jsonEncode(state)).length > kHomeMaxWidgetState) {
    bool cut = false;
    for (final String key in <String>['entries', 'items', 'trend', 'daily']) {
      final Object? list = state[key];
      if (list is List && list.length > 1) {
        state = <String, dynamic>{
          ...state,
          key: list.sublist(list.length ~/ 2),
        };
        cut = true;
        break;
      }
    }
    if (!cut) return <String, dynamic>{};
  }
  return state;
}

String _freeId(HomeDocument doc, String wanted, Set<String> taken) {
  String id = wanted;
  int n = 2;
  while (doc.widget(id) != null || taken.contains(id)) {
    final String suffix = '-${n++}';
    final String base = wanted.length + suffix.length > 40
        ? wanted.substring(0, 40 - suffix.length)
        : wanted;
    id = '$base$suffix';
  }
  return id;
}

/// The Home document with [host] folded in, or null when nothing changes.
HomeDocument? mergeHostDashboard(
  HomeDocument home,
  DashboardDocument host,
  DateTime now,
) {
  if (host.widgets.isEmpty) return null;
  final DateTime? since = home.hostSyncedAt;
  final Map<String, HomeWidget> linked = <String, HomeWidget>{
    for (final HomeWidget w in home.widgets)
      if (w.source case final String s when s.startsWith('host:'))
        s.substring(5): w,
  };
  final List<HomeWidget> widgets = List<HomeWidget>.of(home.widgets);
  final Set<String> taken = <String>{};
  bool changed = false;
  DateTime? newest = since;
  for (final DashboardWidget hw in host.widgets) {
    final DateTime? updated = hw.updatedAt;
    if (updated != null && (newest == null || updated.isAfter(newest))) {
      newest = updated;
    }
    final HomeWidget? mine = linked[hw.id];
    final Map<String, dynamic> hostState = _stateOf(hw);
    if (mine == null) {
      if (widgets.length >= kHomeMaxWidgets) continue;
      final String id = _freeId(home, hw.id, taken);
      taken.add(id);
      widgets.add(
        homeTemplate(
          kind: hw.type.name,
          id: id,
          title: hw.title,
          size: hw.size == DashboardSize.full ? HomeSize.full : HomeSize.half,
          state: _fitState(hostState, now),
          source: 'host:${hw.id}',
        ),
      );
      changed = true;
      continue;
    }
    // Changed on the host after the last import, not by a tap in the old app.
    final bool newer =
        updated != null && (since == null || updated.isAfter(since));
    if (!newer || hw.by == 'You') continue;
    Map<String, dynamic> next;
    if (hw.type == DashboardWidgetType.tracker) {
      final List<Object?> have = mine.state['entries'] is List
          ? List<Object?>.of(mine.state['entries'] as List)
          : <Object?>[];
      final List<Object?> theirs = hostState['entries'] is List
          ? hostState['entries'] as List
          : const <Object?>[];
      for (final Object? e in theirs) {
        if (e is! Map || e['at'] is! String) continue;
        final DateTime? at = DateTime.tryParse(e['at'] as String);
        if (at != null && (since == null || at.isAfter(since))) have.add(e);
      }
      next = <String, dynamic>{...hostState, 'entries': have};
    } else {
      next = hostState;
    }
    next = _fitState(next, now);
    if (jsonEncode(next) == jsonEncode(mine.state)) continue;
    widgets[widgets.indexOf(mine)] = mine.copyWith(state: next);
    changed = true;
  }
  if (!changed) return null;
  return home.copyWith(
    widgets: widgets,
    hostVersion: host.version,
    hostSyncedAt: newest,
  );
}
