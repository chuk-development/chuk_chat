/// Writes the reviewed import into a Sidekick's memory on the host, and
/// reads a Sidekick's memory back for the export (CHAT-267).
///
/// The host owns memory (docs/agents/PERSONAL_MEMORY.md). Before CHAT-267
/// no frame could write it from the app, so two small frames were added
/// (docs/WIRE_CONTRACT.md, "Sidekick import and export"):
///
///  * `memory_import` — profile and instructions (added to USER.md), notes,
///    and the opt-in archive of old chats as Markdown files;
///  * `memory_export` — persona, USER.md sections and notes.
///
/// Both are answered with one `memory_transfer` that echoes `transfer_id`.
/// They are sealed like every frame of the paired app and go only to a host
/// that names [kMemoryTransferCapability].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/assistant/transfer/sidekick_export_format.dart';
import 'package:chuk_chat/features/assistant/transfer/transfer_models.dart';
import 'package:chuk_chat/core/errors/user_error.dart';

const String kMemoryTransferCapability = 'memory_transfer';

/// One archive frame stays well under the relay's 1 MiB frame limit after
/// sealing.
const int kArchiveFrameChars = 400 * 1024;

typedef MemoryTransferSender = Future<void> Function(
  Map<String, dynamic> payload,
);

Future<void> _sendOverRelay(Map<String, dynamic> payload) async {
  final Object? controller = AgentsRelayLink.instance.controller.value;
  if (controller is! AgentsRelayClient) {
    throw StateError('Not connected to your computer');
  }
  await controller.sendControlFrame(payload);
}

/// What the host saved.
@immutable
class MemoryImportOutcome {
  const MemoryImportOutcome({
    required this.notesAdded,
    required this.notesSkipped,
    required this.archiveFiles,
    required this.sections,
  });

  final int notesAdded;
  final int notesSkipped;
  final int archiveFiles;
  final List<String> sections;
}

/// The host refused or failed. [message] is for the user (it carries no
/// content, only the reason).
/// [message] is one plain sentence for people (CHAT-434).
class MemoryTransferException implements UserFacingException {
  MemoryTransferException(this.message);
  final String message;
  @override
  String get userMessage => message;
  @override
  String toString() => message;
}

/// The batches the archive goes up in: each batch's Markdown stays under
/// [maxChars]. A single chat is never split (it is capped when parsed).
List<List<ArchivedChat>> archiveBatches(
  List<ArchivedChat> archive, {
  int maxChars = kArchiveFrameChars,
}) {
  final List<List<ArchivedChat>> out = <List<ArchivedChat>>[];
  List<ArchivedChat> current = <ArchivedChat>[];
  int size = 0;
  for (final ArchivedChat chat in archive) {
    final int n = chat.markdown.length + chat.title.length + 64;
    if (current.isNotEmpty && size + n > maxChars) {
      out.add(current);
      current = <ArchivedChat>[];
      size = 0;
    }
    current.add(chat);
    size += n;
  }
  if (current.isNotEmpty) out.add(current);
  return out;
}

class SidekickMemoryTransfer {
  SidekickMemoryTransfer({
    MemoryTransferSender? send,
    ValueListenable<Set<String>>? capabilities,
    this.timeout = const Duration(seconds: 45),
  }) : _send = send ?? _sendOverRelay,
       _capabilities = capabilities ?? AgentsRelayClient.hostCapabilities;

  static SidekickMemoryTransfer instance = SidekickMemoryTransfer();

  final MemoryTransferSender _send;
  final ValueListenable<Set<String>> _capabilities;
  final Duration timeout;
  final Map<String, Completer<Map<String, dynamic>>> _pending =
      <String, Completer<Map<String, dynamic>>>{};
  final Random _random = Random.secure();

  /// The connected host takes the two frames.
  bool get supported => _capabilities.value.contains(kMemoryTransferCapability);

  /// Routes the relay's `memory_transfer` answers here. Idempotent.
  void attach() => AgentsRelayClient.memoryTransferSink = handleFrame;

  /// Takes one `memory_transfer` answer.
  void handleFrame(Map<String, dynamic> payload) {
    if (payload['type'] != 'memory_transfer') return;
    final Object? id = payload['transfer_id'];
    if (id is! String) return;
    _pending.remove(id)?.complete(payload);
  }

  String _newId() => List<String>.generate(
    12,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  Future<Map<String, dynamic>> _request(Map<String, dynamic> frame) async {
    if (!supported) {
      throw MemoryTransferException(
        'Your computer runs an older Sidekick host. Update it to import or '
        'export memory.',
      );
    }
    attach();
    final String id = _newId();
    final Completer<Map<String, dynamic>> done =
        Completer<Map<String, dynamic>>();
    _pending[id] = done;
    try {
      await _send(<String, dynamic>{...frame, 'transfer_id': id});
    } catch (_) {
      _pending.remove(id);
      throw MemoryTransferException('Not connected to your computer.');
    }
    final Map<String, dynamic> answer;
    try {
      answer = await done.future.timeout(timeout);
    } on TimeoutException {
      _pending.remove(id);
      throw MemoryTransferException('Your computer did not answer in time.');
    }
    if (answer['ok'] != true) {
      final Object? error = answer['error'];
      throw MemoryTransferException(
        error is String && error.isNotEmpty ? error : 'The host refused it.',
      );
    }
    return answer;
  }

  /// Saves the reviewed import for [agentId]. The memory goes in the first
  /// frame; the archive follows in batches. [onProgress] gets (sent frames,
  /// all frames).
  Future<MemoryImportOutcome> importReviewed({
    required String agentId,
    required AssistantSource source,
    String profile = '',
    String instructions = '',
    List<String> notes = const <String>[],
    List<ArchivedChat> archive = const <ArchivedChat>[],
    void Function(int done, int total)? onProgress,
  }) async {
    final List<List<ArchivedChat>> batches = archiveBatches(archive);
    final int total = max(1, batches.length);
    int added = 0, skipped = 0, files = 0;
    List<String> sections = const <String>[];
    for (int i = 0; i < total; i++) {
      onProgress?.call(i, total);
      final Map<String, dynamic> frame = <String, dynamic>{
        'type': 'memory_import',
        'agent_id': agentId,
        'source': source.wire,
        if (i == 0) ...<String, dynamic>{
          if (profile.trim().isNotEmpty) 'profile': profile.trim(),
          if (instructions.trim().isNotEmpty)
            'instructions': instructions.trim(),
          if (notes.isNotEmpty) 'notes': notes,
        },
        if (batches.isNotEmpty) ...<String, dynamic>{
          'archive': <Map<String, dynamic>>[
            for (final ArchivedChat c in batches[i]) c.toWire(),
          ],
          'archive_part': i + 1,
          'archive_parts': batches.length,
        },
      };
      final Map<String, dynamic> answer = await _request(frame);
      added += _int(answer['notes_added']);
      skipped += _int(answer['notes_skipped']);
      files += _int(answer['archive_files']);
      if (i == 0 && answer['sections'] is List) {
        sections = <String>[
          for (final Object? s in answer['sections'] as List)
            if (s is String) s,
        ];
      }
    }
    onProgress?.call(total, total);
    if (kDebugMode) {
      debugPrint(
        '[sidekick-import] saved notes=$added skipped=$skipped files=$files',
      );
    }
    return MemoryImportOutcome(
      notesAdded: added,
      notesSkipped: skipped,
      archiveFiles: files,
      sections: sections,
    );
  }

  /// Reads [agentId]'s memory for the export.
  Future<SidekickExport> exportMemory({
    required String agentId,
    required String name,
  }) async {
    final Map<String, dynamic> answer = await _request(<String, dynamic>{
      'type': 'memory_export',
      'agent_id': agentId,
    });
    String s(Object? v) => v is String ? v : '';
    return SidekickExport(
      id: agentId,
      name: name,
      persona: s(answer['persona']),
      profile: s(answer['profile']),
      instructions: s(answer['instructions']),
      writingStyle: s(answer['writing_style']),
      memories: <SidekickMemoryNote>[
        if (answer['notes'] is List)
          for (final Object? n in answer['notes'] as List)
            ?SidekickMemoryNote.fromJson(n),
      ],
      exportedAt: DateTime.now(),
    );
  }

  static int _int(Object? v) => v is int ? v : 0;
}

/// For tests: the JSON size of a frame, to prove batches fit.
@visibleForTesting
int frameJsonLength(Map<String, dynamic> frame) => jsonEncode(frame).length;
