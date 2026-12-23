/// The history of the memory in plain words: who, what, when, from where.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/assistant/memory/memory_history_models.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';

AppLocalizations memoryStrings(BuildContext context) =>
    AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));

String memoryAuthorName(AppLocalizations l, MemoryAuthor who) => switch (who) {
  MemoryAuthor.user || MemoryAuthor.restore => l.memHistWhoUser,
  MemoryAuthor.agent => l.memHistWhoAgent,
  MemoryAuthor.import => l.memHistWhoImport,
  MemoryAuthor.upkeep || MemoryAuthor.review => l.memHistWhoUpkeep,
  MemoryAuthor.takeover => l.memHistWhoTakeover,
};

HugeIconData memoryAuthorIcon(MemoryVersion v) => switch (v.who) {
  _ when v.isStart => HugeIcons.flag01,
  MemoryAuthor.user => HugeIcons.user,
  MemoryAuthor.agent => HugeIcons.robot01,
  MemoryAuthor.import => HugeIcons.fileText,
  MemoryAuthor.upkeep || MemoryAuthor.review => HugeIcons.layers01,
  MemoryAuthor.takeover => HugeIcons.archive02,
  MemoryAuthor.restore => HugeIcons.undo02,
};

/// "3 facts added, 1 changed".
String memoryWhat(AppLocalizations l, MemoryVersion v) {
  if (v.isStart) return l.memHistStart;
  if (v.who == MemoryAuthor.restore) return l.memHistWentBack;
  final List<String> parts = <String>[];
  void add(
    int n,
    String one,
    String Function(int) many,
    String Function(int) also,
  ) {
    if (n <= 0) return;
    parts.add(parts.isNotEmpty ? also(n) : (n == 1 ? one : many(n)));
  }

  add(v.added, l.memHistAddedOne, l.memHistAddedMany, l.memHistAlsoAdded);
  add(
    v.changed,
    l.memHistChangedOne,
    l.memHistChangedMany,
    l.memHistAlsoChanged,
  );
  add(v.ended, l.memHistEndedOne, l.memHistEndedMany, l.memHistAlsoEnded);
  add(
    v.removed,
    l.memHistRemovedOne,
    l.memHistRemovedMany,
    l.memHistAlsoRemoved,
  );
  return parts.isEmpty ? l.memHistNotesEdited : parts.join(', ');
}

/// Where a statement comes from, in plain words.
String memoryFactSource(AppLocalizations l, MemoryFact f) {
  final String kind = switch (f.sourceKind) {
    'voice' => l.memHistSourceVoice,
    'turn' => l.memHistSourceChat,
    'note' => l.memHistSourceNote,
    'import' => l.memSourceImport,
    'user' => l.memSourceUser,
    _ => '',
  };
  if (f.sourceTitle.isEmpty) return kind;
  return kind.isEmpty || f.sourceKind == 'user'
      ? f.sourceTitle
      : '$kind: ${f.sourceTitle}';
}

/// Where an entry comes from: the title of the source, else its kind.
String memorySource(AppLocalizations l, MemoryVersion v) {
  final String title = v.sourceTitle;
  // The host has English names for the kinds of source.
  return switch (title.isEmpty ? v.reason : title) {
    'voice' || 'Voice note' => l.memHistSourceVoice,
    'turn' || 'Chat' => l.memHistSourceChat,
    'note' || 'Note' => l.memHistSourceNote,
    _ => title,
  };
}

/// "Today", "Yesterday", "Tue, Dec 22", with the year when it is another one.
String memoryDay(BuildContext context, DateTime? day) {
  final AppLocalizations l = memoryStrings(context);
  if (day == null) return l.memHistDayUnknown;
  final DateTime d = day.toLocal();
  final DateTime n = DateTime.now();
  final int ago = DateTime.utc(
    n.year,
    n.month,
    n.day,
  ).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  final MaterialLocalizations m = MaterialLocalizations.of(context);
  return switch (ago) {
    0 => l.memHistToday,
    1 => l.memHistYesterday,
    _ => d.year == n.year ? m.formatMediumDate(d) : m.formatShortDate(d),
  };
}

/// [memoryDay] inside of a sentence: "Go back to yesterday?".
String memoryDayInText(BuildContext context, DateTime? day) {
  final AppLocalizations l = memoryStrings(context);
  final String name = memoryDay(context, day);
  return name == l.memHistToday || name == l.memHistYesterday
      ? name.toLowerCase()
      : name;
}

String memoryTime(BuildContext context, DateTime? at) =>
    at == null ? '' : TimeOfDay.fromDateTime(at.toLocal()).format(context);

/// The files outside of the topics have names that only a program needs.
String memoryPlaceTitle(AppLocalizations l, String path, String title) =>
    switch (path.toLowerCase()) {
      'user.md' => l.memHistFileUser,
      'memory.md' => l.memHistFileMemory,
      'soul.md' => l.memHistFileSoul,
      'agents.md' => l.memHistFileAgents,
      'names.md' => l.memHistFileNames,
      // A file that is no topic comes with its path as the title.
      _ when title.endsWith('.md') || title.isEmpty => titleFromPath(path),
      _ => title,
    };

/// "Moved from Flat in Kiel".
String memoryMoved(AppLocalizations l, MemoryDiff c) {
  final String from = c.movedFrom ?? '';
  return l.memHistMoved(memoryPlaceTitle(l, from, titleFromPath(from)));
}

/// "Car, Anna and 3 more".
String memoryPlaces(AppLocalizations l, Iterable<String> titles) {
  final List<String> all = titles.toSet().toList();
  return all.length <= 3
      ? all.join(', ')
      : l.memHistMore(all.take(2).join(', '), all.length - 2);
}

/// What went wrong, in the language of the app. Only a refusal of the host
/// carries its own words.
String memoryProblem(AppLocalizations l, TopicMemoryException e) =>
    switch (e.problem) {
      MemoryProblem.offline => '${l.memHistOfflineTitle}.',
      MemoryProblem.unsupported => l.memHistOldHostText,
      MemoryProblem.timeout => l.memHistTimeout,
      MemoryProblem.refused =>
        e.message.isEmpty ? l.memErrorUnknown : e.message,
    };
