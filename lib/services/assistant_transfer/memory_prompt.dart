/// The copy-paste way (CHAT-267): the user pastes a prompt into the old
/// assistant, and pastes its answer back here. Works for every assistant,
/// also when there is no file export or the user wants it fast.
///
/// The prompt asks for a fixed line format, `KIND | DATE | TEXT`, so the
/// answer can be parsed without a model. The parser is lenient: it also
/// takes Anthropic's `[date] - content` format, `KIND: text`, `[KIND] text`
/// and plain bullets, because assistants do not always follow the format.
library;

import 'package:chuk_chat/services/assistant_transfer/transfer_models.dart';

/// The prompt for [source]. It names that assistant's own memory feature, so
/// the assistant looks in the right place.
String memoryDumpPrompt(AssistantSource source) {
  final String where = switch (source) {
    AssistantSource.chatgpt =>
      'your saved memories (Settings > Personalization > Memory), my custom '
          'instructions, and what you learned about me in our past chats',
    AssistantSource.claude =>
      'your memory of me, my profile preferences and project instructions, '
          'and what you learned about me in our past chats',
    AssistantSource.gemini =>
      'my Saved info, my Gem instructions, and what you learned about me in '
          'our past chats',
    AssistantSource.grok =>
      'your memory of me, my custom instructions, and what you learned about '
          'me in our past chats',
    _ =>
      'your memory of me, my instructions, and what you learned about me in '
          'our past chats',
  };
  return '''I'm moving to another assistant and need to export what you know about me. List everything from $where.

Output everything in ONE code block. Write one entry per line, in exactly this form:
KIND | DATE | TEXT

- KIND is one of: INSTRUCTION, PROFILE, PREFERENCE, PROJECT, FACT.
  INSTRUCTION = how I want you to answer (tone, format, length, language, "always do X", "never do Y").
  PROFILE = who I am (name, location, job, family, languages).
  PREFERENCE = what I like or dislike, tools and services I use.
  PROJECT = my projects, goals and recurring topics.
  FACT = any other lasting fact about me.
- DATE is the day you saved it as YYYY-MM-DD, or empty when you do not know.
- TEXT is one entry in one sentence. Keep my own words for INSTRUCTION. Write the others about "the user".

Do not summarize, merge or leave out entries. Do not add entries you are not sure about. After the code block, say whether that is the complete set.''';
}

/// What one answer gave: the items and how many lines were not understood.
class PromptAnswerParse {
  PromptAnswerParse(this.items, this.ignoredLines);
  final List<ImportItem> items;
  final int ignoredLines;
}

final RegExp _fence = RegExp(r'```[^\n]*\n([\s\S]*?)```');
final RegExp _bullet = RegExp(r'^([-*•]|\d+[.)])\s+');
final RegExp _dateLike = RegExp(
  r'^\[?\s*(\d{4}-\d{2}-\d{2}|\d{4}/\d{2}/\d{2}|\d{1,2}\.\d{1,2}\.\d{4})?\s*\]?$',
);
final RegExp _bracketTag = RegExp(r'^\[([A-Za-z]+)\]\s*(.+)$');
final RegExp _colonTag = RegExp(r'^([A-Za-z]+)\s*:\s*(.+)$');
final RegExp _anthropic = RegExp(r'^\[([^\]]*)\]\s*[-–—:]\s*(.+)$');

/// Parses the answer of the old assistant. [origin] marks where the items
/// came from (the answer, or the distil step, which uses the same format).
PromptAnswerParse parsePromptAnswer(
  String answer, {
  ImportOrigin origin = ImportOrigin.answer,
}) {
  final String text = answer.replaceAll('\r\n', '\n');
  final List<String> blocks = <String>[
    for (final RegExpMatch m in _fence.allMatches(text)) m.group(1) ?? '',
  ];
  final bool fenced = blocks.isNotEmpty;
  final List<String> lines = (fenced ? blocks.join('\n') : text).split('\n');

  final List<ImportItem> items = <ImportItem>[];
  final Set<String> seen = <String>{};
  int ignored = 0;
  final List<String> untagged = <String>[];

  void add(ImportItemKind kind, String body, String? date) {
    String t = body.trim();
    t = t.replaceFirst(RegExp(r'^["“](.*)["”]$'), r'$1').trim();
    if (t.length < 3) return;
    if (seen.add('${kind.name}:${normalizeForDedupe(t)}')) {
      items.add(
        ImportItem(kind: kind, text: t, date: _normDate(date), origin: origin),
      );
    }
  }

  for (final String raw in lines) {
    String line = raw.trim();
    if (line.isEmpty) continue;
    if (RegExp(r'^#{1,6}\s').hasMatch(line)) continue;
    line = line.replaceFirst(_bullet, '').trim();
    // KIND | DATE | TEXT, or KIND | TEXT.
    if (line.contains('|')) {
      final List<String> parts = line
          .split('|')
          .map((String s) => s.trim())
          .toList();
      if (parts.first.isEmpty) parts.removeAt(0);
      if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
      final ImportItemKind? kind = parts.isEmpty
          ? null
          : ImportItemKind.fromTag(parts.first);
      if (kind != null && parts.length >= 2) {
        if (parts.length >= 3 && _dateLike.hasMatch(parts[1])) {
          add(kind, parts.sublist(2).join(' | '), parts[1]);
        } else {
          add(kind, parts.sublist(1).join(' | '), null);
        }
        continue;
      }
      // The header row of a table ("KIND | DATE | TEXT") or a divider.
      if (parts.isNotEmpty &&
          (parts.first.toUpperCase() == 'KIND' ||
              RegExp(r'^[-:\s]+$').hasMatch(parts.first))) {
        continue;
      }
    }
    final RegExpMatch? bracket = _bracketTag.firstMatch(line);
    if (bracket != null) {
      final ImportItemKind? kind = ImportItemKind.fromTag(
        bracket.group(1) ?? '',
      );
      if (kind != null) {
        add(kind, bracket.group(2) ?? '', null);
        continue;
      }
    }
    final RegExpMatch? anthropic = _anthropic.firstMatch(line);
    if (anthropic != null) {
      add(ImportItemKind.fact, anthropic.group(2) ?? '', anthropic.group(1));
      continue;
    }
    final RegExpMatch? colon = _colonTag.firstMatch(line);
    if (colon != null) {
      final ImportItemKind? kind = ImportItemKind.fromTag(colon.group(1) ?? '');
      if (kind != null) {
        add(kind, colon.group(2) ?? '', null);
        continue;
      }
    }
    if (raw.trim().startsWith(_bullet) || fenced) {
      add(ImportItemKind.fact, line, null);
      continue;
    }
    untagged.add(line);
  }
  // No code block, no tags and no bullets: the assistant answered in plain
  // lines. Take them, but not a lead-in sentence that ends in a colon or a
  // closing remark about completeness.
  if (items.isEmpty) {
    for (final String line in untagged) {
      if (line.endsWith(':') || line.length < 8 || _isClosingRemark(line)) {
        ignored++;
        continue;
      }
      add(ImportItemKind.fact, line, null);
    }
  } else {
    ignored += untagged.length;
  }
  return PromptAnswerParse(items, ignored);
}

bool _isClosingRemark(String line) {
  final String l = line.toLowerCase();
  return l.contains('complete set') ||
      l.contains('that is everything') ||
      l.contains("that's everything") ||
      l.contains('this is the complete') ||
      l.startsWith('here is') ||
      l.startsWith("here's");
}

String? _normDate(String? raw) {
  if (raw == null) return null;
  final String t = raw.replaceAll(RegExp(r'[\[\]\s]'), '');
  if (t.isEmpty) return null;
  final RegExpMatch? iso = RegExp(r'^(\d{4})[-/](\d{2})[-/](\d{2})$')
      .firstMatch(t);
  if (iso != null) return '${iso.group(1)}-${iso.group(2)}-${iso.group(3)}';
  final RegExpMatch? de = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{4})$')
      .firstMatch(t);
  if (de != null) {
    return '${de.group(3)}-${(de.group(2) ?? '').padLeft(2, '0')}-${(de.group(1) ?? '').padLeft(2, '0')}';
  }
  return null;
}
