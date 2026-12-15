/// Data of the Sidekick import and export (CHAT-267).
///
/// An import reads the official export of another assistant (ChatGPT,
/// Claude, Grok, Gemini, DeepSeek, or a Sidekick export of this app) or the
/// answer to the copy-paste prompt. It gives a [ParsedExport]: memory items
/// for the review step, the user's own messages for the optional distil
/// step, and, only when the user asked for it, the old chats as an archive.
///
/// Formats and sources: docs/agents/IMPORT_FROM_OTHER_ASSISTANTS.md.
library;

import 'package:flutter/foundation.dart';

/// Where an import comes from.
enum AssistantSource {
  chatgpt('ChatGPT', 'ChatGPT'),
  claude('Claude', 'Claude'),
  grok('Grok', 'Grok'),
  gemini('Gemini', 'Gemini'),
  deepseek('DeepSeek', 'DeepSeek'),
  sidekick('Sidekick export', 'Sidekick'),
  other('Another assistant', 'Assistant');

  const AssistantSource(this.label, this.speaker);

  /// The name in the UI.
  final String label;

  /// The name over the assistant's turns in an archived chat.
  final String speaker;

  /// The stable id on the wire (`memory_import.source`).
  String get wire => name;

  /// Where the user gets the official export. Null: no file export.
  String? get exportSteps => switch (this) {
    chatgpt =>
      'Settings > Data controls > Export data. The link comes by email '
          '(valid 24 hours). Pick the ZIP here.',
    claude =>
      'Settings > Privacy > Export data (web or desktop). The link comes by '
          'email (valid 24 hours). Pick the ZIP here.',
    grok =>
      'accounts.x.ai > Data > Download account data. Pick the ZIP or '
          'prod-grok-backend.json here.',
    gemini =>
      'takeout.google.com > My Activity > Gemini Apps, format JSON. Pick the '
          'Takeout ZIP or MyActivity.json here.',
    deepseek =>
      'Settings > Data > Export data. Pick the ZIP or conversations.json here.',
    sidekick => 'A ZIP from "Export this Sidekick" in this app.',
    other => null,
  };

  /// What the assistant calls its memory, for the copy-paste prompt.
  String get memoryName => switch (this) {
    chatgpt => 'saved memories and custom instructions',
    claude => 'memory',
    gemini => 'Saved info and past chats',
    grok => 'memory',
    _ => 'memory',
  };

  static AssistantSource? fromWire(Object? raw) {
    for (final AssistantSource s in values) {
      if (s.name == raw) return s;
    }
    return null;
  }
}

/// What one memory item is about. Decides where it is saved on the host.
enum ImportItemKind {
  /// How the assistant should answer ("always reply short"). Goes to the
  /// standing orders of USER.md.
  instruction('INSTRUCTION', 'Instruction'),

  /// Who the user is (name, job, place). Goes to the profile of USER.md.
  profile('PROFILE', 'Profile'),

  /// A liking or a dislike. Goes to the notes.
  preference('PREFERENCE', 'Preference'),

  /// A project, a goal or a plan. Goes to the notes.
  project('PROJECT', 'Project'),

  /// Any other lasting fact. Goes to the notes.
  fact('FACT', 'Fact');

  const ImportItemKind(this.tag, this.label);

  /// The word in the prompt answer format (`KIND | DATE | TEXT`).
  final String tag;
  final String label;

  /// True when the item goes to the notes ledger, not to USER.md.
  bool get isNote => this == preference || this == project || this == fact;

  static ImportItemKind? fromTag(String raw) {
    final String t = raw.trim().toUpperCase();
    for (final ImportItemKind k in values) {
      if (k.tag == t) return k;
    }
    return switch (t) {
      'INSTRUCTIONS' || 'RULE' || 'STYLE' => instruction,
      'PERSONAL' || 'IDENTITY' || 'ABOUT' => profile,
      'PREFERENCES' || 'LIKE' => preference,
      'PROJECTS' || 'GOAL' || 'GOALS' || 'PLAN' => project,
      'FACTS' || 'MEMORY' || 'CONTEXT' || 'TOOL' || 'TOOLS' => fact,
      _ => null,
    };
  }
}

/// One memory item the user reviews before it is saved.
@immutable
class ImportItem {
  const ImportItem({
    required this.kind,
    required this.text,
    this.date,
    this.origin = ImportOrigin.answer,
  });

  final ImportItemKind kind;
  final String text;

  /// `YYYY-MM-DD` when the source knew it.
  final String? date;
  final ImportOrigin origin;

  ImportItem copyWith({ImportItemKind? kind, String? text}) => ImportItem(
    kind: kind ?? this.kind,
    text: text ?? this.text,
    date: date,
    origin: origin,
  );

  /// The key two items are the same under (case and spaces ignored).
  String get dedupeKey => normalizeForDedupe(text);

  @override
  bool operator ==(Object other) =>
      other is ImportItem &&
      other.kind == kind &&
      other.text == text &&
      other.date == date &&
      other.origin == origin;

  @override
  int get hashCode => Object.hash(kind, text, date, origin);
}

/// Where an item was found. Shown in the review as a small label.
enum ImportOrigin {
  /// The memory section of the export file.
  exportMemory('From the export'),

  /// The custom instructions in the export file.
  customInstructions('Custom instructions'),

  /// The answer to the copy-paste prompt.
  answer('From the answer'),

  /// The Sidekick's model read the old chats.
  distilled('Read from chats');

  const ImportOrigin(this.label);
  final String label;
}

String normalizeForDedupe(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9äöüß]+'), ' ').trim();

/// One turn of an imported chat.
@immutable
class ImportedMessage {
  const ImportedMessage({required this.fromUser, required this.text, this.at});

  final bool fromUser;
  final String text;
  final DateTime? at;
}

/// One chat of the export, already reduced to the visible turns.
@immutable
class ImportedConversation {
  const ImportedConversation({
    required this.id,
    required this.title,
    required this.messages,
    this.created,
  });

  final String id;
  final String title;
  final DateTime? created;
  final List<ImportedMessage> messages;

  DateTime? get newest {
    DateTime? best = created;
    for (final ImportedMessage m in messages) {
      final DateTime? at = m.at;
      if (at != null && (best == null || at.isAfter(best))) best = at;
    }
    return best;
  }
}

/// One old chat as a Markdown file for the Sidekick's archive.
@immutable
class ArchivedChat {
  const ArchivedChat({
    required this.id,
    required this.title,
    required this.markdown,
    this.created,
  });

  final String id;
  final String title;
  final DateTime? created;
  final String markdown;

  Map<String, dynamic> toWire() => <String, dynamic>{
    'id': id,
    'title': title,
    if (created case final DateTime c) 'created': c.toUtc().toIso8601String(),
    'markdown': markdown,
  };
}

/// One message the user typed in the old assistant, kept for the distil
/// step. Only the user's own words are kept: the assistant's answers and
/// tool output never go to the model (docs/agents/PERSONAL_MEMORY.md, "only
/// the user's own words").
@immutable
class UserLine {
  const UserLine(this.text, this.at);
  final String text;
  final DateTime? at;
}

/// What the background isolate found in one export file.
class ParsedExport {
  ParsedExport({
    required this.source,
    this.conversationCount = 0,
    this.messageCount = 0,
    List<ImportItem>? memoryItems,
    this.profile,
    this.instructions,
    List<UserLine>? userLines,
    List<ArchivedChat>? archive,
    this.archiveTruncated = false,
    List<String>? warnings,
  }) : memoryItems = memoryItems ?? <ImportItem>[],
       userLines = userLines ?? <UserLine>[],
       archive = archive ?? <ArchivedChat>[],
       warnings = warnings ?? <String>[];

  AssistantSource source;
  int conversationCount;
  int messageCount;

  /// Items from the export's own memory section (Claude `memories.json`, a
  /// Sidekick export), already split into single entries.
  final List<ImportItem> memoryItems;

  /// The "about me" text (ChatGPT custom instructions `user_profile`, a
  /// Sidekick export's profile).
  String? profile;

  /// The "how to answer" text (ChatGPT `user_instructions`).
  String? instructions;

  /// The user's own messages, newest first, capped.
  final List<UserLine> userLines;

  /// The old chats as Markdown. Empty unless the archive was asked for.
  final List<ArchivedChat> archive;
  bool archiveTruncated;

  /// Things the user should know (a file skipped, a cap reached). No content.
  final List<String> warnings;

  int get userChars =>
      userLines.fold(0, (int n, UserLine l) => n + l.text.length);

  /// True when the export holds nothing to import.
  bool get isEmpty =>
      memoryItems.isEmpty &&
      (profile ?? '').trim().isEmpty &&
      (instructions ?? '').trim().isEmpty &&
      userLines.isEmpty &&
      archive.isEmpty;
}

/// The limits of the host's memory (agents/runtime personal_memory.py). The
/// review shows them so a save does not fail on the host.
abstract final class SidekickMemoryLimits {
  static const int profileChars = 1500;
  static const int instructionsChars = 800;
  static const int noteChars = 300;

  /// The host keeps 200 active notes. An import takes at most this many, so
  /// the notes the Sidekick wrote itself are not pushed out at once.
  static const int importNotes = 150;
}
