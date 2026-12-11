/// The Sidekick export (CHAT-267): one ZIP that holds what a Sidekick knows
/// about the user, in a simple documented JSON format, plus a prompt text
/// the user can paste into any other assistant to load it.
///
/// ZIP layout:
///  * `sidekick.json`  — the data, format below.
///  * `load_prompt.txt` — paste this into another assistant.
///  * `README.txt`     — what the files are.
///  * `chats/NNN-<title>.md` — only when the user asked for the chats.
///
/// `sidekick.json` (format `chuk-sidekick-export`, version 1):
///
/// ```json
/// {"format": "chuk-sidekick-export", "version": 1,
///  "exported_at": "2026-12-11T10:00:00Z",
///  "sidekick": {"id": "local:Mila:1:2", "name": "Mila"},
///  "persona": "<the Sidekick's soul.md>",
///  "profile": "<USER.md profile>",
///  "instructions": "<USER.md standing orders>",
///  "writing_style": "<USER.md writing style>",
///  "memories": [{"text": "...", "date": "2026-11-02", "source": "user"}],
///  "chats": [{"id": "...", "title": "...", "created_at": "...",
///             "messages": [{"role": "user|assistant", "text": "...", "at": "..."}]}]}
/// ```
///
/// Every key but `format` and `version` may be missing. The import of this
/// app reads the file back, so a Sidekick can move to another Sidekick.
/// Reference: docs/agents/IMPORT_FROM_OTHER_ASSISTANTS.md, "Our own export".
library;

import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

import 'package:chuk_chat/services/assistant_transfer/export_parsers.dart';
import 'package:chuk_chat/services/assistant_transfer/transfer_models.dart';

const String kSidekickExportFormat = 'chuk-sidekick-export';
const int kSidekickExportVersion = 1;
const String kSidekickJsonName = 'sidekick.json';

/// One remembered fact, as the host keeps it.
@immutable
class SidekickMemoryNote {
  const SidekickMemoryNote({required this.text, this.date, this.source});
  final String text;
  final String? date;
  final String? source;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'text': text,
    if (date != null) 'date': date,
    if (source != null) 'source': source,
  };

  static SidekickMemoryNote? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? text = raw['text'];
    if (text is! String || text.trim().isEmpty) return null;
    return SidekickMemoryNote(
      text: text.trim(),
      date: raw['date'] is String ? raw['date'] as String : null,
      source: raw['source'] is String ? raw['source'] as String : null,
    );
  }
}

/// One chat in the export.
@immutable
class SidekickExportChat {
  const SidekickExportChat({
    required this.id,
    required this.title,
    required this.messages,
    this.createdAt,
  });

  final String id;
  final String title;
  final String? createdAt;

  /// `{role, text, at?}` each.
  final List<Map<String, String>> messages;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    if (createdAt != null) 'created_at': createdAt,
    'messages': messages,
  };
}

/// Everything one Sidekick export holds.
@immutable
class SidekickExport {
  const SidekickExport({
    required this.name,
    this.id,
    this.persona = '',
    this.profile = '',
    this.instructions = '',
    this.writingStyle = '',
    this.memories = const <SidekickMemoryNote>[],
    this.chats = const <SidekickExportChat>[],
    this.exportedAt,
  });

  final String? id;
  final String name;
  final String persona;
  final String profile;
  final String instructions;
  final String writingStyle;
  final List<SidekickMemoryNote> memories;
  final List<SidekickExportChat> chats;
  final DateTime? exportedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'format': kSidekickExportFormat,
    'version': kSidekickExportVersion,
    'exported_at': (exportedAt ?? DateTime.now()).toUtc().toIso8601String(),
    'sidekick': <String, dynamic>{if (id != null) 'id': id, 'name': name},
    if (persona.isNotEmpty) 'persona': persona,
    if (profile.isNotEmpty) 'profile': profile,
    if (instructions.isNotEmpty) 'instructions': instructions,
    if (writingStyle.isNotEmpty) 'writing_style': writingStyle,
    'memories': <Map<String, dynamic>>[
      for (final SidekickMemoryNote n in memories) n.toJson(),
    ],
    if (chats.isNotEmpty)
      'chats': <Map<String, dynamic>>[
        for (final SidekickExportChat c in chats) c.toJson(),
      ],
  };

  /// Reads `sidekick.json`. Null when it is not our format or a newer major
  /// version.
  static SidekickExport? fromJson(Object? raw) {
    if (raw is! Map) return null;
    if (raw['format'] != kSidekickExportFormat) return null;
    final Object? version = raw['version'];
    if (version is! int || version > kSidekickExportVersion) return null;
    String s(Object? v) => v is String ? v : '';
    final Object? sidekick = raw['sidekick'];
    final List<SidekickExportChat> chats = <SidekickExportChat>[];
    final Object? rawChats = raw['chats'];
    if (rawChats is List) {
      for (final Object? c in rawChats) {
        if (c is! Map) continue;
        final List<Map<String, String>> messages = <Map<String, String>>[];
        final Object? rawMessages = c['messages'];
        if (rawMessages is List) {
          for (final Object? m in rawMessages) {
            if (m is! Map) continue;
            final String role = s(m['role']);
            final String text = s(m['text']);
            if (text.isEmpty || (role != 'user' && role != 'assistant')) {
              continue;
            }
            messages.add(<String, String>{
              'role': role,
              'text': text,
              if (m['at'] is String) 'at': m['at'] as String,
            });
          }
        }
        chats.add(
          SidekickExportChat(
            id: s(c['id']),
            title: s(c['title']),
            createdAt: c['created_at'] is String
                ? c['created_at'] as String
                : null,
            messages: messages,
          ),
        );
      }
    }
    return SidekickExport(
      id: sidekick is Map && sidekick['id'] is String
          ? sidekick['id'] as String
          : null,
      name: sidekick is Map ? s(sidekick['name']) : '',
      persona: s(raw['persona']),
      profile: s(raw['profile']),
      instructions: s(raw['instructions']),
      writingStyle: s(raw['writing_style']),
      memories: <SidekickMemoryNote>[
        if (raw['memories'] is List)
          for (final Object? n in raw['memories'] as List)
            ?SidekickMemoryNote.fromJson(n),
      ],
      chats: chats,
      exportedAt: raw['exported_at'] is String
          ? DateTime.tryParse(raw['exported_at'] as String)
          : null,
    );
  }

  /// The export as import data: memory items, profile and instructions, and
  /// the chats as conversations (for the opt-in archive).
  ParsedExport toParsed({bool includeArchive = false, DateTime? now}) {
    final ExportAccumulator acc = ExportAccumulator(
      source: AssistantSource.sidekick,
      includeArchive: includeArchive,
      now: now,
    );
    for (final SidekickExportChat c in chats) {
      acc.addConversation(
        ImportedConversation(
          id: c.id,
          title: c.title,
          created: DateTime.tryParse(c.createdAt ?? ''),
          messages: <ImportedMessage>[
            for (final Map<String, String> m in c.messages)
              ImportedMessage(
                fromUser: m['role'] == 'user',
                text: m['text'] ?? '',
                at: DateTime.tryParse(m['at'] ?? ''),
              ),
          ],
        ),
      );
    }
    final ParsedExport out = acc.result
      ..profile = profile.trim().isEmpty ? null : profile.trim()
      ..instructions = instructions.trim().isEmpty ? null : instructions.trim();
    for (final SidekickMemoryNote n in memories) {
      out.memoryItems.add(
        ImportItem(
          kind: ImportItemKind.fact,
          text: n.text,
          date: n.date,
          origin: ImportOrigin.exportMemory,
        ),
      );
    }
    return acc.finish();
  }
}

/// The text the user pastes into another assistant to load a Sidekick's
/// memory. Plain text, one entry per line, so any assistant can read it.
String sidekickLoadPrompt(SidekickExport e) {
  final StringBuffer b = StringBuffer()
    ..writeln(
      'I am moving from my assistant "${e.name.isEmpty ? 'Sidekick' : e.name}" '
      'to you. Below is what it knew about me. Please save each entry to your '
      'memory (or keep it in mind for this chat if you have no memory). '
      'Follow the instructions in "How I want answers". Do not answer each '
      'entry; reply with a short confirmation when you are done.',
    )
    ..writeln();
  void section(String title, String body) {
    if (body.trim().isEmpty) return;
    b
      ..writeln('## $title')
      ..writeln(body.trim())
      ..writeln();
  }

  section('About me', e.profile);
  section('How I want answers', e.instructions);
  section('My writing style', e.writingStyle);
  if (e.memories.isNotEmpty) {
    b.writeln('## Things to remember about me');
    for (final SidekickMemoryNote n in e.memories) {
      b.writeln('- ${n.date == null ? '' : '[${n.date}] '}${n.text}');
    }
    b.writeln();
  }
  return b.toString().trimRight();
}

const String _readme = '''Sidekick export (chuk chat)

sidekick.json    The data: profile, instructions, writing style, memories
                 and (if chosen) chats. Format "chuk-sidekick-export",
                 version 1. Every key is plain JSON.
load_prompt.txt  Paste this text into another assistant (ChatGPT, Claude,
                 Gemini, Grok ...) to give it the same memory.
chats/           One Markdown file per chat (only if chosen).

To move the memory to another Sidekick: open that Sidekick's settings >
Import & export > From a file, and pick this ZIP.
''';

/// Builds the export ZIP.
Uint8List buildSidekickExportZip(SidekickExport e) {
  final Archive archive = Archive()
    ..addFile(
      ArchiveFile.string(
        kSidekickJsonName,
        const JsonEncoder.withIndent('  ').convert(e.toJson()),
      ),
    )
    ..addFile(ArchiveFile.string('load_prompt.txt', sidekickLoadPrompt(e)))
    ..addFile(ArchiveFile.string('README.txt', _readme));
  int n = 0;
  for (final SidekickExportChat chat in e.chats) {
    n++;
    final String slug = chat.title
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final String name =
        'chats/${n.toString().padLeft(3, '0')}-${slug.isEmpty ? 'chat' : (slug.length > 40 ? slug.substring(0, 40) : slug)}.md';
    final StringBuffer md = StringBuffer()
      ..writeln('# ${chat.title.isEmpty ? 'Chat' : chat.title}')
      ..writeln();
    for (final Map<String, String> m in chat.messages) {
      md
        ..writeln('**${m['role'] == 'user' ? 'You' : e.name}:**')
        ..writeln(m['text'])
        ..writeln();
    }
    archive.addFile(ArchiveFile.string(name, md.toString()));
  }
  return ZipEncoder().encodeBytes(archive);
}

/// Reads `sidekick.json` from an export ZIP held in memory (a Sidekick
/// export is small: memory text and, at most, its chats).
SidekickExport? readSidekickExportZip(List<int> zipBytes) {
  final Archive archive = ZipDecoder().decodeBytes(zipBytes);
  for (final ArchiveFile f in archive.files) {
    if (f.isFile && f.name.split('/').last == kSidekickJsonName) {
      final Uint8List? bytes = f.readBytes();
      if (bytes == null) return null;
      return SidekickExport.fromJson(jsonDecode(utf8.decode(bytes)));
    }
  }
  return null;
}
