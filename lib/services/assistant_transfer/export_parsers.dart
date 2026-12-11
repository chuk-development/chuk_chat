/// Parsers for the official exports of other assistants (CHAT-267).
///
/// Every parser takes ONE decoded element of the export's big array (see
/// `json_array_stream.dart`) and returns the visible chat, or null. They
/// never throw on an unknown key, a missing key or a new content type: the
/// vendors publish no schema and change their exports. Shapes and sources:
/// docs/agents/IMPORT_FROM_OTHER_ASSISTANTS.md.
///
/// [ExportAccumulator] collects what the import needs from the chats: the
/// user's own messages (capped, newest first), the custom instructions, and,
/// only when asked, the chats as Markdown for the archive.
library;

import 'package:chuk_chat/services/assistant_transfer/transfer_models.dart';

// ---------------------------------------------------------------- helpers --

String? _str(Object? v) => v is String ? v : null;

Map<String, dynamic>? _map(Object? v) =>
    v is Map ? v.map((Object? k, Object? v) => MapEntry('$k', v)) : null;

List<Object?> _list(Object? v) => v is List ? v : const <Object?>[];

/// Reads a time in any of the export shapes: epoch seconds (ChatGPT, float),
/// an ISO string (Claude, Gemini, DeepSeek), or MongoDB extended JSON
/// (`{"$date": {"$numberLong": "<ms>"}}` or `{"$date": "<iso>"}`, Grok).
DateTime? parseExportTime(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    if (!raw.isFinite || raw <= 0) return null;
    // Over 1e12 it is milliseconds, else seconds.
    final double ms = raw > 1e12 ? raw.toDouble() : raw * 1000.0;
    return DateTime.fromMillisecondsSinceEpoch(ms.round(), isUtc: true);
  }
  if (raw is String) {
    final DateTime? parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed.toUtc();
    final num? n = num.tryParse(raw);
    return n == null ? null : parseExportTime(n);
  }
  final Map<String, dynamic>? m = _map(raw);
  if (m == null) return null;
  if (m.containsKey(r'$date')) return parseExportTime(m[r'$date']);
  if (m.containsKey(r'$numberLong')) return parseExportTime(m[r'$numberLong']);
  return null;
}

String _clean(String text) => text.replaceAll('\r\n', '\n').trim();

// ---------------------------------------------------------------- ChatGPT --

/// Custom instructions found in a ChatGPT chat (`user_editable_context`).
class ChatGptContext {
  ChatGptContext(this.profile, this.instructions, this.at);
  final String? profile;
  final String? instructions;
  final DateTime? at;
}

/// ChatGPT puts a fixed sentence in front of each custom-instructions field.
/// It is not the user's text, so it goes.
String? _stripCiPreamble(String? raw) {
  if (raw == null) return null;
  String t = raw.trim();
  final RegExp preamble = RegExp(
    r'^(The user provided the following information about themselves|'
    r'The user provided the additional info about how they would like you to respond)'
    r'[^\n]*\n',
    caseSensitive: false,
  );
  t = t.replaceFirst(preamble, '').trim();
  // The newer form ends with "User profile:\n```...```" / fenced text.
  t = t.replaceAll(RegExp(r'^```[a-z]*\n?|\n?```$', multiLine: true), '');
  t = t.trim();
  return t.isEmpty ? null : t;
}

/// A ChatGPT conversation: walk from `current_node` up the `parent` links,
/// so only the branch the user saw last is kept (edited and regenerated
/// turns are other branches). [onContext] receives custom instructions.
ImportedConversation? parseChatGptConversation(
  Map<String, dynamic> conv, {
  void Function(ChatGptContext context)? onContext,
}) {
  final Map<String, dynamic>? mapping = _map(conv['mapping']);
  if (mapping == null || mapping.isEmpty) return null;
  String? node = _str(conv['current_node']);
  if (node == null || !mapping.containsKey(node)) {
    // No current node: take the newest leaf.
    double best = -1;
    for (final MapEntry<String, dynamic> e in mapping.entries) {
      final Map<String, dynamic>? n = _map(e.value);
      if (n == null || _list(n['children']).isNotEmpty) continue;
      final num t = (_map(n['message'])?['create_time'] as num?) ?? 0;
      if (t >= best) {
        best = t.toDouble();
        node = e.key;
      }
    }
  }
  final List<ImportedMessage> reversed = <ImportedMessage>[];
  final Set<String> seen = <String>{};
  while (node != null && seen.add(node)) {
    final Map<String, dynamic>? n = _map(mapping[node]);
    if (n == null) break;
    final Map<String, dynamic>? msg = _map(n['message']);
    if (msg != null) {
      final ImportedMessage? m = _chatGptMessage(msg, onContext);
      if (m != null) reversed.add(m);
    }
    node = _str(n['parent']);
  }
  final List<ImportedMessage> messages = reversed.reversed.toList();
  return ImportedConversation(
    id: _str(conv['conversation_id']) ?? _str(conv['id']) ?? '',
    title: (_str(conv['title']) ?? '').trim(),
    created: parseExportTime(conv['create_time']),
    messages: messages,
  );
}

ImportedMessage? _chatGptMessage(
  Map<String, dynamic> msg,
  void Function(ChatGptContext context)? onContext,
) {
  final Map<String, dynamic> content =
      _map(msg['content']) ?? const <String, dynamic>{};
  final String type = _str(content['content_type']) ?? 'text';
  final DateTime? at = parseExportTime(msg['create_time']);
  if (type == 'user_editable_context') {
    onContext?.call(
      ChatGptContext(
        _stripCiPreamble(_str(content['user_profile'])),
        _stripCiPreamble(_str(content['user_instructions'])),
        at,
      ),
    );
    return null;
  }
  final String role = _str(_map(msg['author'])?['role']) ?? '';
  if (role != 'user' && role != 'assistant') return null;
  final Object? weight = msg['weight'];
  if (weight is num && weight == 0) return null;
  final Map<String, dynamic> meta =
      _map(msg['metadata']) ?? const <String, dynamic>{};
  if (meta['is_visually_hidden_from_conversation'] == true) return null;
  if (type != 'text' && type != 'multimodal_text') return null;
  // Tool traffic of the assistant (a call to a tool) is not a visible turn.
  final String? recipient = _str(msg['recipient']);
  if (recipient != null && recipient != 'all') return null;
  final StringBuffer text = StringBuffer();
  for (final Object? part in _list(content['parts'])) {
    final String? s = part is String ? part : _str(_map(part)?['text']);
    if (s == null || s.trim().isEmpty) continue;
    if (text.isNotEmpty) text.write('\n');
    text.write(s);
  }
  final String t = _clean(text.toString());
  if (t.isEmpty) return null;
  return ImportedMessage(fromUser: role == 'user', text: t, at: at);
}

// ----------------------------------------------------------------- Claude --

/// A Claude conversation. A `human` message that holds only `tool_result`
/// blocks is tool output, not the user's words, and is dropped.
ImportedConversation? parseClaudeConversation(Map<String, dynamic> conv) {
  final List<Object?> raw = _list(conv['chat_messages']);
  final List<ImportedMessage> messages = <ImportedMessage>[];
  for (final Object? item in raw) {
    final Map<String, dynamic>? m = _map(item);
    if (m == null) continue;
    final String sender = (_str(m['sender']) ?? '').toLowerCase();
    if (sender != 'human' && sender != 'assistant') continue;
    final List<Object?> blocks = _list(m['content']);
    String text = '';
    if (blocks.isNotEmpty) {
      final List<String> parts = <String>[];
      bool onlyTools = true;
      for (final Object? b in blocks) {
        final Map<String, dynamic>? block = _map(b);
        final String type = _str(block?['type']) ?? '';
        if (type == 'tool_result' || type == 'tool_use') continue;
        onlyTools = false;
        if (type == 'text') {
          final String? s = _str(block?['text']);
          if (s != null && s.trim().isNotEmpty) parts.add(s);
        }
      }
      if (onlyTools) continue;
      text = parts.join('\n');
    }
    if (text.trim().isEmpty) text = _str(m['text']) ?? '';
    text = _clean(text);
    if (text.isEmpty) continue;
    messages.add(
      ImportedMessage(
        fromUser: sender == 'human',
        text: text,
        at: parseExportTime(m['created_at']),
      ),
    );
  }
  return ImportedConversation(
    id: _str(conv['uuid']) ?? '',
    title: (_str(conv['name']) ?? '').trim(),
    created: parseExportTime(conv['created_at']),
    messages: messages,
  );
}

/// Claude `memories.json`. Its keys are not confirmed (new accounts keep
/// Markdown files such as `/profile.md`; older ones a `conversations_memory`
/// text and `project_memories`). So every text value is read and split into
/// lines; ids, dates and paths are skipped.
List<ImportItem> parseClaudeMemories(Object? decoded) {
  final List<ImportItem> out = <ImportItem>[];
  void walk(Object? node, String key) {
    if (node is String) {
      if (_skipMemoryKey(key) || node.trim().length < 3) return;
      final ImportItemKind kind = key.contains('profile')
          ? ImportItemKind.profile
          : key.contains('instruction') || key.contains('preference')
          ? ImportItemKind.preference
          : ImportItemKind.fact;
      for (final String line in splitMemoryText(node)) {
        out.add(
          ImportItem(kind: kind, text: line, origin: ImportOrigin.exportMemory),
        );
      }
      return;
    }
    if (node is List) {
      for (final Object? item in node) {
        walk(item, key);
      }
      return;
    }
    final Map<String, dynamic>? m = _map(node);
    if (m == null) return;
    // A {path, content} file record: the path names the kind.
    final String? path = _str(m['path']) ?? _str(m['name']);
    for (final MapEntry<String, dynamic> e in m.entries) {
      final String k = e.key.toLowerCase();
      walk(
        e.value,
        k == 'content' || k == 'text' ? '${path ?? ''} $key'.toLowerCase() : k,
      );
    }
  }

  walk(decoded, '');
  return out;
}

bool _skipMemoryKey(String key) {
  final String k = key.trim();
  return k.endsWith('uuid') ||
      k.endsWith('_id') ||
      k == 'id' ||
      k.endsWith('_at') ||
      k == 'path' ||
      k == 'name' ||
      k == 'type' ||
      k.contains('date');
}

/// Claude `projects.json`: each project's instructions (`prompt_template`)
/// becomes one project item. The project documents are not imported.
List<ImportItem> parseClaudeProjects(Object? decoded) {
  final List<ImportItem> out = <ImportItem>[];
  for (final Object? p in _list(decoded)) {
    final Map<String, dynamic>? project = _map(p);
    final String name = (_str(project?['name']) ?? '').trim();
    final String prompt = (_str(project?['prompt_template']) ?? '').trim();
    if (prompt.isEmpty) continue;
    final String flat = prompt.replaceAll(RegExp(r'\s+'), ' ');
    final String text = name.isEmpty
        ? 'Project instructions: $flat'
        : 'Project "$name": $flat';
    out.add(
      ImportItem(
        kind: ImportItemKind.project,
        text: text.length > SidekickMemoryLimits.noteChars
            ? '${text.substring(0, SidekickMemoryLimits.noteChars - 1)}…'
            : text,
        origin: ImportOrigin.exportMemory,
      ),
    );
  }
  return out;
}

/// Splits a memory text (Markdown, bullets, numbered lines) into entries.
List<String> splitMemoryText(String text) {
  final List<String> out = <String>[];
  for (final String raw in text.split('\n')) {
    String line = raw.trim();
    if (line.isEmpty || line.startsWith('```')) continue;
    if (RegExp(r'^#{1,6}\s').hasMatch(line)) continue; // a heading
    line = line.replaceFirst(RegExp(r'^([-*•]|\d+[.)])\s+'), '').trim();
    if (line.length < 3) continue;
    out.add(line);
  }
  return out;
}

// ------------------------------------------------------------------- Grok --

/// A Grok conversation (`prod-grok-backend.json`):
/// `{conversation: {id, title, create_time}, responses: [{response: {...}}]}`.
/// `sender` is `human`/`user` or `assistant`/`grok`, in any case.
ImportedConversation? parseGrokConversation(Map<String, dynamic> item) {
  final Map<String, dynamic> conv =
      _map(item['conversation']) ?? const <String, dynamic>{};
  final List<ImportedMessage> messages = <ImportedMessage>[];
  for (final Object? r in _list(item['responses'])) {
    final Map<String, dynamic>? wrap = _map(r);
    final Map<String, dynamic>? resp = _map(wrap?['response']) ?? wrap;
    if (resp == null) continue;
    final String sender = (_str(resp['sender']) ?? '').toLowerCase();
    final bool user = sender == 'human' || sender == 'user';
    final bool bot = sender == 'assistant' || sender == 'grok';
    if (!user && !bot) continue;
    final String text = _clean(_str(resp['message']) ?? '');
    if (text.isEmpty) continue;
    messages.add(
      ImportedMessage(
        fromUser: user,
        text: text,
        at: parseExportTime(resp['create_time']),
      ),
    );
  }
  messages.sort((ImportedMessage a, ImportedMessage b) {
    final DateTime? x = a.at, y = b.at;
    if (x == null || y == null) return 0;
    return x.compareTo(y);
  });
  return ImportedConversation(
    id: _str(conv['id']) ?? _str(conv['_id']) ?? '',
    title: (_str(conv['title']) ?? '').trim(),
    created: parseExportTime(conv['create_time']),
    messages: messages,
  );
}

// ----------------------------------------------------------------- Gemini --

/// The "Prompted" word in front of a Gemini activity title, per language.
const List<String> _geminiPrefixes = <String>[
  'Prompted ',
  'Eingegebener Prompt: ',
  'Prompt saisi : ',
  'Prompt saisi: ',
  'Petición: ',
  'Prompt inserito: ',
  'Prompt: ',
];

/// One Gemini activity entry (`MyActivity.json`): one prompt and its answer.
/// Takeout has no chat id, so the accumulator groups turns by time gaps.
/// Null when the entry is not a prompt (e.g. a "Used Gemini" line).
({ImportedMessage prompt, ImportedMessage? answer})? parseGeminiActivity(
  Map<String, dynamic> entry,
) {
  final String title = (_str(entry['title']) ?? '').trim();
  String? prompt;
  for (final String prefix in _geminiPrefixes) {
    if (title.startsWith(prefix)) {
      prompt = title.substring(prefix.length).trim();
      break;
    }
  }
  if (prompt == null || prompt.isEmpty) return null;
  final DateTime? at = parseExportTime(entry['time']);
  final StringBuffer answer = StringBuffer();
  for (final Object? item in _list(entry['safeHtmlItem'])) {
    final String? html = _str(_map(item)?['html']);
    if (html != null) answer.write(htmlToText(html));
  }
  final String a = answer.toString().trim();
  return (
    prompt: ImportedMessage(fromUser: true, text: prompt, at: at),
    answer: a.isEmpty
        ? null
        : ImportedMessage(fromUser: false, text: a, at: at),
  );
}

/// Gemini answers are HTML. A small, safe reduction to text: block tags
/// become line breaks, other tags go, the common entities are decoded.
String htmlToText(String html) {
  String t = html
      .replaceAll(
        RegExp(r'<(br|/p|/div|/li|/h[1-6]|/tr)\s*/?>', caseSensitive: false),
        '\n',
      )
      .replaceAll(RegExp(r'<li[^>]*>', caseSensitive: false), '- ')
      .replaceAll(RegExp(r'<[^>]+>'), '');
  t = t
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');
  return t.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

// --------------------------------------------------------------- DeepSeek --

/// A DeepSeek conversation (not confirmed by a vendor page): a `mapping`
/// tree like ChatGPT, but each message holds `fragments` of type REQUEST,
/// RESPONSE, THINK or SEARCH. Only REQUEST and RESPONSE are kept.
ImportedConversation? parseDeepSeekConversation(Map<String, dynamic> conv) {
  final Map<String, dynamic>? mapping = _map(conv['mapping']);
  if (mapping == null) return null;
  final List<ImportedMessage> messages = <ImportedMessage>[];
  // Follow the first child from the root: DeepSeek keeps a linear chain.
  String? node = mapping.containsKey('root') ? 'root' : null;
  node ??= mapping.entries
      .where((MapEntry<String, dynamic> e) => _map(e.value)?['parent'] == null)
      .map((MapEntry<String, dynamic> e) => e.key)
      .firstOrNull;
  final Set<String> seen = <String>{};
  while (node != null && seen.add(node)) {
    final Map<String, dynamic>? n = _map(mapping[node]);
    if (n == null) break;
    final Map<String, dynamic>? msg = _map(n['message']);
    if (msg != null) {
      final DateTime? at = parseExportTime(msg['inserted_at']);
      for (final Object? f in _list(msg['fragments'])) {
        final Map<String, dynamic>? frag = _map(f);
        final String type = (_str(frag?['type']) ?? '').toUpperCase();
        final String text = _clean(_str(frag?['content']) ?? '');
        if (text.isEmpty) continue;
        if (type == 'REQUEST') {
          messages.add(ImportedMessage(fromUser: true, text: text, at: at));
        } else if (type == 'RESPONSE') {
          messages.add(ImportedMessage(fromUser: false, text: text, at: at));
        }
      }
    }
    final List<Object?> children = _list(n['children']);
    node = children.isEmpty ? null : _str(children.last);
  }
  return ImportedConversation(
    id: _str(conv['id']) ?? '',
    title: (_str(conv['title']) ?? '').trim(),
    created: parseExportTime(conv['inserted_at']),
    messages: messages,
  );
}

// ------------------------------------------------------------ detection --

/// Which parser fits one element of a conversations array.
AssistantSource? detectElementSource(Object? element) {
  final Map<String, dynamic>? m = _map(element);
  if (m == null) return null;
  if (m.containsKey('chat_messages')) return AssistantSource.claude;
  if (m.containsKey('responses') && m.containsKey('conversation')) {
    return AssistantSource.grok;
  }
  if (m.containsKey('mapping')) {
    final Map<String, dynamic>? mapping = _map(m['mapping']);
    for (final Object? n in mapping?.values ?? const <Object?>[]) {
      final Map<String, dynamic>? msg = _map(_map(n)?['message']);
      if (msg == null) continue;
      if (msg.containsKey('fragments')) return AssistantSource.deepseek;
      if (msg.containsKey('author')) return AssistantSource.chatgpt;
    }
    return m.containsKey('current_node')
        ? AssistantSource.chatgpt
        : AssistantSource.deepseek;
  }
  if (m.containsKey('title') &&
      m.containsKey('time') &&
      m.containsKey('header')) {
    return AssistantSource.gemini;
  }
  return null;
}

// ----------------------------------------------------------- accumulator --

/// Limits of one import. The defaults keep memory and the upload bounded.
class ImportCaps {
  const ImportCaps({
    this.maxUserChars = 400000,
    this.maxUserLineChars = 2000,
    this.maxArchiveChars = 50 * 1024 * 1024,
    this.maxChatChars = 300 * 1024,
  });

  /// The user's own messages kept for the distil step (newest first).
  final int maxUserChars;

  /// One message longer than this is cut (pasted documents are not facts).
  final int maxUserLineChars;

  /// The whole archive, in Markdown characters.
  final int maxArchiveChars;

  /// One archived chat.
  final int maxChatChars;
}

/// Collects one export, conversation by conversation.
class ExportAccumulator {
  ExportAccumulator({
    required AssistantSource source,
    this.includeArchive = false,
    this.caps = const ImportCaps(),
    DateTime? now,
  }) : result = ParsedExport(source: source),
       _now = now ?? DateTime.now();

  final bool includeArchive;
  final ImportCaps caps;
  final ParsedExport result;
  final DateTime _now;

  final List<UserLine> _lines = <UserLine>[];
  int _lineChars = 0;
  int _archiveChars = 0;
  DateTime? _contextAt;

  // Gemini: turns grouped into chats by time gaps.
  final List<({ImportedMessage prompt, ImportedMessage? answer})> _gemini =
      <({ImportedMessage prompt, ImportedMessage? answer})>[];

  /// The ChatGPT custom instructions. The newest one wins.
  void addContext(ChatGptContext c) {
    final DateTime at = c.at ?? DateTime.fromMillisecondsSinceEpoch(0);
    final DateTime? last = _contextAt;
    if (last != null && at.isBefore(last)) return;
    _contextAt = at;
    if (c.profile != null) result.profile = c.profile;
    if (c.instructions != null) result.instructions = c.instructions;
  }

  void addConversation(ImportedConversation conv) {
    result.conversationCount++;
    result.messageCount += conv.messages.length;
    for (final ImportedMessage m in conv.messages) {
      if (m.fromUser) _addUserLine(m.text, m.at ?? conv.created);
    }
    if (includeArchive && conv.messages.isNotEmpty) _archive(conv);
  }

  void addGeminiTurn(({ImportedMessage prompt, ImportedMessage? answer}) t) {
    result.messageCount += t.answer == null ? 1 : 2;
    _addUserLine(t.prompt.text, t.prompt.at);
    if (includeArchive) {
      _gemini.add(t);
    } else {
      final DateTime? at = t.prompt.at;
      if (at != null) _geminiTimes.add(at);
    }
  }

  /// Gemini prompt times when no archive is built: only to count the chats.
  final List<DateTime> _geminiTimes = <DateTime>[];

  void _addUserLine(String text, DateTime? at) {
    String t = text.trim();
    if (t.length < 4) return;
    if (t.length > caps.maxUserLineChars) {
      t = '${t.substring(0, caps.maxUserLineChars)}…';
    }
    _lines.add(UserLine(t, at));
    _lineChars += t.length;
    if (_lineChars > caps.maxUserChars * 2) _trimLines();
  }

  void _trimLines() {
    _lines.sort(_newestFirst);
    int total = 0;
    int keep = 0;
    for (final UserLine l in _lines) {
      if (total + l.text.length > caps.maxUserChars) break;
      total += l.text.length;
      keep++;
    }
    _lines.removeRange(keep, _lines.length);
    _lineChars = total;
  }

  static int _newestFirst(UserLine a, UserLine b) {
    final DateTime? x = a.at, y = b.at;
    if (x == null && y == null) return 0;
    if (x == null) return 1;
    if (y == null) return -1;
    return y.compareTo(x);
  }

  void _archive(ImportedConversation conv) {
    if (result.archiveTruncated) return;
    final String md = renderArchiveMarkdown(
      conv,
      result.source,
      _now,
      caps.maxChatChars,
    );
    if (_archiveChars + md.length > caps.maxArchiveChars) {
      result.archiveTruncated = true;
      return;
    }
    _archiveChars += md.length;
    result.archive.add(
      ArchivedChat(
        id: conv.id.isEmpty ? 'chat-${result.archive.length + 1}' : conv.id,
        title: conv.title.isEmpty ? 'Untitled chat' : conv.title,
        created: conv.created ?? conv.newest,
        markdown: md,
      ),
    );
  }

  /// Ends the import: Gemini turns become chats, the user lines are trimmed
  /// and sorted, duplicates go.
  ParsedExport finish() {
    if (_gemini.isNotEmpty) _flushGemini();
    if (_geminiTimes.isNotEmpty) {
      _geminiTimes.sort();
      result.conversationCount++;
      for (int i = 1; i < _geminiTimes.length; i++) {
        if (_geminiTimes[i].difference(_geminiTimes[i - 1]).inMinutes > 30) {
          result.conversationCount++;
        }
      }
      _geminiTimes.clear();
    }
    _trimLines();
    final Set<String> keys = <String>{};
    result.userLines
      ..clear()
      ..addAll(
        _lines.where((UserLine l) => keys.add(normalizeForDedupe(l.text))),
      );
    final Set<String> itemKeys = <String>{};
    result.memoryItems.retainWhere(
      (ImportItem i) => i.text.trim().isNotEmpty && itemKeys.add(i.dedupeKey),
    );
    return result;
  }

  /// Gemini Takeout has no chat id. Turns less than 30 minutes apart are
  /// taken as one chat; the first prompt is its title.
  void _flushGemini() {
    _gemini.sort((a, b) {
      final DateTime? x = a.prompt.at, y = b.prompt.at;
      if (x == null || y == null) return 0;
      return x.compareTo(y);
    });
    List<ImportedMessage> current = <ImportedMessage>[];
    DateTime? last;
    int n = 0;
    void close() {
      if (current.isEmpty) return;
      n++;
      final String first = current.first.text.split('\n').first;
      final ImportedConversation conv = ImportedConversation(
        id: 'gemini-$n',
        title: first.length > 60 ? '${first.substring(0, 60)}…' : first,
        created: current.first.at,
        messages: current,
      );
      result.conversationCount++;
      _archive(conv);
      current = <ImportedMessage>[];
    }

    for (final t in _gemini) {
      final DateTime? at = t.prompt.at;
      if (last != null &&
          at != null &&
          at.difference(last).inMinutes.abs() > 30) {
        close();
      }
      current.add(t.prompt);
      if (t.answer case final ImportedMessage a) current.add(a);
      last = at ?? last;
    }
    close();
    _gemini.clear();
  }
}

/// One chat as Markdown, clearly marked as imported. The archive is read by
/// the Sidekick's file tools, so the header says where it came from.
String renderArchiveMarkdown(
  ImportedConversation conv,
  AssistantSource source,
  DateTime importedAt,
  int maxChars,
) {
  String day(DateTime? d) =>
      d == null ? 'unknown date' : d.toUtc().toIso8601String().substring(0, 10);
  final StringBuffer b = StringBuffer()
    ..writeln('# ${conv.title.isEmpty ? 'Untitled chat' : conv.title}')
    ..writeln()
    ..writeln(
      '> Imported from ${source.label} on ${day(importedAt)}. '
      'Chat from ${day(conv.created ?? conv.newest)}. '
      'This is an archive copy, not a chat with this Sidekick.',
    )
    ..writeln();
  for (final ImportedMessage m in conv.messages) {
    if (b.length > maxChars) {
      b.writeln('*(The rest of this chat was cut: it was too long.)*');
      break;
    }
    b
      ..writeln('**${m.fromUser ? 'You' : source.speaker}:**')
      ..writeln(m.text)
      ..writeln();
  }
  return b.toString();
}
