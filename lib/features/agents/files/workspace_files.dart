/// What a file in an agent's container is, read from its path alone (CHAT-280).
///
/// The host lists the workspace as plain paths (`documents_list`,
/// `chat_documents.workspace_documents`). The Files panel groups them by what
/// they are to the user: the agent's skills, its memory, its session
/// transcripts and everything else. The rules are generic over folders, so a
/// new memory file (Hermes-style `USER.md`, `memories/MEMORY.md`) or a skill
/// in a nested `skills/` folder is placed without a code change.
library;

import 'dart:convert';

/// The group a workspace file belongs to.
enum WorkspaceGroup { skills, memory, transcripts, files }

/// Root files that are memory wherever the runtime puts them.
const Set<String> _memoryNames = <String>{
  'soul.md',
  'agents.md',
  'user.md',
  'memory.md',
  'identity.md',
  'heartbeat.md',
  'tools.md',
};

const Set<String> _memoryFolders = <String>{'memory', 'memories'};
const Set<String> _transcriptFolders = <String>{'transcript', 'transcripts'};

List<String> _segments(String path) => path
    .split('/')
    .where((String part) => part.isNotEmpty && part != '.')
    .toList();

/// The skill folder [path] sits in (`skills/typst`, `a/skills/typst`), or
/// null when the file is not inside one. A file directly in `skills/` is not
/// a skill: a skill is a folder.
String? skillFolderOf(String path) {
  final List<String> parts = _segments(path);
  for (int i = 0; i + 2 < parts.length; i++) {
    if (parts[i].toLowerCase() == 'skills') {
      return parts.sublist(0, i + 2).join('/');
    }
  }
  return null;
}

/// True for the file that defines a skill: `SKILL.md` right in its folder.
bool isSkillMain(String path) {
  final String? folder = skillFolderOf(path);
  if (folder == null) return false;
  final List<String> parts = _segments(path);
  return parts.length == _segments(folder).length + 1 &&
      parts.last.toLowerCase() == 'skill.md';
}

/// The group of the workspace file at [path].
WorkspaceGroup workspaceGroupOf(String path) {
  final List<String> parts = _segments(path);
  if (parts.isEmpty) return WorkspaceGroup.files;
  final String head = parts.first.toLowerCase();
  if (parts.length > 1 && _transcriptFolders.contains(head)) {
    return WorkspaceGroup.transcripts;
  }
  if (skillFolderOf(path) != null) return WorkspaceGroup.skills;
  if (parts.length > 1 && _memoryFolders.contains(head)) {
    return WorkspaceGroup.memory;
  }
  if (parts.length == 1 && _memoryNames.contains(head)) {
    return WorkspaceGroup.memory;
  }
  return WorkspaceGroup.files;
}

/// The `name` and `description` of a skill, from the YAML frontmatter of its
/// `SKILL.md` (agentskills.io). Either is null when the file does not say.
class SkillInfo {
  const SkillInfo({this.name, this.description});

  final String? name;
  final String? description;
}

final RegExp _frontmatter = RegExp(
  r'^﻿?---[ \t]*\r?\n([\s\S]*?)\r?\n---[ \t]*(\r?\n|$)',
);

/// Reads `name:` and `description:` from the frontmatter of [text]. Handles
/// quoted values and folded (`>`) or literal (`|`) blocks; nested keys
/// (`metadata:`) are skipped.
SkillInfo parseSkillFrontmatter(String text) {
  final RegExpMatch? match = _frontmatter.firstMatch(text);
  if (match == null) return const SkillInfo();
  final List<String> lines = (match.group(1) ?? '').split(RegExp(r'\r?\n'));
  final Map<String, String> values = <String, String>{};
  for (int i = 0; i < lines.length; i++) {
    final RegExpMatch? key = RegExp(r'^([A-Za-z_][\w-]*):\s*(.*)$')
        .firstMatch(lines[i]);
    if (key == null) continue;
    String value = (key.group(2) ?? '').trim();
    if (value == '>' ||
        value == '|' ||
        value == '>-' ||
        value == '|-' ||
        value.isEmpty) {
      final List<String> block = <String>[];
      while (i + 1 < lines.length &&
          (lines[i + 1].startsWith(' ') || lines[i + 1].startsWith('\t'))) {
        block.add(lines[++i].trim());
      }
      // A nested map (`metadata:`) is not a value.
      if (block.any((String l) => RegExp(r'^[\w-]+:\s').hasMatch(l)) &&
          value.isEmpty) {
        continue;
      }
      value = block.join(' ');
    }
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")))) {
      value = value.substring(1, value.length - 1);
    }
    values[key.group(1) ?? ''] = value.trim();
  }
  String? clean(String? v) => v == null || v.isEmpty ? null : v;
  return SkillInfo(
    name: clean(values['name']),
    description: clean(values['description']),
  );
}

/// A skill name as a title: `song-identify` reads `Song identify`; a name
/// that already has spaces or capitals stays as written.
String humanizeName(String raw) {
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) return trimmed;
  if (trimmed.contains(' ') || trimmed != trimmed.toLowerCase()) {
    return trimmed;
  }
  final String spaced = trimmed.replaceAll(RegExp(r'[-_]+'), ' ').trim();
  if (spaced.isEmpty) return trimmed;
  return spaced[0].toUpperCase() + spaced.substring(1);
}

/// The transcript file name the runtime writes for [sessionKey]
/// (`transcript_export.thread_filename`, without `.md`).
String transcriptSlug(String sessionKey) {
  final String slug = sessionKey
      .trim()
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-')
      .replaceAll(RegExp(r'^[-.]+|[-.]+$'), '');
  return slug.isEmpty ? 'default' : slug;
}

/// A segment of a session key that is an id, not a word: a uuid part, a hex
/// hash, a long number.
bool _isIdSegment(String part) {
  if (part.length < 6) return false;
  if (RegExp(r'^\d+$').hasMatch(part)) return true;
  return RegExp(r'^[0-9a-fA-F]+$').hasMatch(part) &&
      RegExp(r'\d').hasMatch(part);
}

/// The readable title of the transcript at [path]: the agent's name when
/// [agentNames] (session slug to name) knows the thread, otherwise the words
/// of the session key without its ids (`local-OSS-Models-7-80452…` reads
/// `OSS Models 7`). Falls back to the bare file name.
String transcriptTitle(
  String path, {
  Map<String, String> agentNames = const <String, String>{},
}) {
  final List<String> parts = _segments(path);
  final String file = parts.isEmpty ? path : parts.last;
  final String stem = file.toLowerCase().endsWith('.md')
      ? file.substring(0, file.length - 3)
      : file;
  final String? named = agentNames[stem];
  if (named != null && named.trim().isNotEmpty) return named.trim();
  final List<String> words = stem
      .split(RegExp(r'[-_.]+'))
      .where((String w) => w.isNotEmpty && !_isIdSegment(w))
      .toList();
  while (words.isNotEmpty &&
      const <String>{'local', 'host'}.contains(words.first.toLowerCase())) {
    words.removeAt(0);
  }
  while (words.isNotEmpty &&
      const <String>{'local', 'host'}.contains(words.last.toLowerCase())) {
    words.removeLast();
  }
  if (words.isEmpty) return stem.isEmpty ? file : stem;
  final String title = words.join(' ');
  return title[0].toUpperCase() + title.substring(1);
}

/// True when the file at [path] reads as text in the file viewer (Markdown,
/// plain text, code, config, CSV). HTML, SVG and binary formats are not.
bool isViewerTextFile(String path, {String mime = ''}) {
  final String lower = path.toLowerCase();
  final int dot = lower.lastIndexOf('.');
  final String ext = dot >= 0 ? lower.substring(dot + 1) : '';
  const Set<String> text = <String>{
    'md',
    'markdown',
    'txt',
    'text',
    'log',
    'csv',
    'tsv',
    'json',
    'yaml',
    'yml',
    'toml',
    'ini',
    'py',
    'js',
    'ts',
    'dart',
    'sh',
    'bash',
    'zsh',
    'css',
    'xml',
    'sql',
    'rs',
    'go',
    'c',
    'h',
    'cpp',
    'java',
    'kt',
    'rb',
    'php',
    'swift',
    'rst',
    'env',
    'cfg',
    'conf',
  };
  if (text.contains(ext)) return true;
  if (ext.isNotEmpty) return false;
  final String m = mime.toLowerCase();
  return m.startsWith('text/') && m != 'text/html';
}

/// The text of [base64Data] as UTF-8, or null when it is not base64.
String? decodeFileText(Object? base64Data) {
  if (base64Data is! String) return null;
  try {
    return utf8.decode(base64Decode(base64Data), allowMalformed: true);
  } on FormatException {
    return null;
  }
}

/// The Markdown the file viewer gets for the text file [path] with [text]:
/// a Markdown file as itself, with its frontmatter shown as a YAML block
/// (rendered raw it turns into a rule and a heading); any other text file
/// in the `**File: …**` wrapper the viewer unwraps to plain text or code.
String viewerMarkdownFor(String path, String text) {
  final String lower = path.toLowerCase();
  if (lower.endsWith('.md') || lower.endsWith('.markdown')) {
    final RegExpMatch? match = _frontmatter.firstMatch(text);
    if (match == null) return text;
    final String rest = text.substring(match.end);
    return '```yaml\n${match.group(1)}\n```\n\n$rest';
  }
  final String name = _segments(path).isEmpty ? path : _segments(path).last;
  String fence = '```';
  while (text.contains(fence)) {
    fence += '`';
  }
  // The viewer's unwrap pattern wants exactly three backticks; text that
  // holds a fence of its own is shown as Markdown in a longer fence.
  if (fence != '```') return '$fence\n$text\n$fence';
  return '**File: $name**\n\n```\n$text\n```';
}
