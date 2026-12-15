// lib/features/tools/computer/computer_tools.dart
//
// The `computer_*` tools of a normal chat (docs/agents/BOX_FOR_CHATS.md
// §1.3): the model call stays on the hosted API, and these tools run on the
// user's cloud computer (or an opted-in PC) through the relay.
//
//  * Registered as [ToolType.computer] while [ComputerAvailability] has a
//    target, removed when it has none. Offline does not remove them: the
//    tool list stays stable for the prompt cache, and a call returns a
//    clear error (`isError`), so the model goes on without the computer.
//  * Files come back as a file card (`ContentBlock.sandboxArtifact`, origin
//    `computer`), stored end-to-end encrypted like `fetch_files`. The model
//    never gets the bytes.
//  * Before a call, the user's attachments of the chat go to `in/` (item 7).
//  * `typst_compile` uses the computer when the source needs chat files or
//    packages (§3.4); see [compileTypstOnComputer].

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/tools/models/client_tool.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/tools/computer/computer_availability.dart';
import 'package:chuk_chat/features/tools/computer/computer_tool_client.dart';
import 'package:chuk_chat/features/media/services/image_storage_service.dart';
import 'package:chuk_chat/features/tools/services/tool_executor.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/shared/text/format_bytes.dart';

/// The names, in prompt order.
const List<String> kComputerToolNames = <String>[
  'computer_run',
  'computer_write_file',
  'computer_read_file',
  'computer_send_files',
];

bool isComputerTool(String name) => kComputerToolNames.contains(name);

const List<String> _tags = <String>[
  'computer',
  'cloud',
  'box',
  'server',
  'shell',
  'terminal',
  'command',
  'run',
  'python',
  'script',
  'code',
  'execute',
  'zip',
  'file',
  'files',
  'render',
  'plot',
  'chart',
  'image',
  'convert',
  'compile',
  'typst',
  'pandoc',
  'ffmpeg',
  'rechner',
  'befehl',
  'datei',
  'dateien',
];

/// The tool definitions. [kind] changes only the wording.
List<ClientTool> computerToolDefinitions(AgentsHostKind kind) {
  final String where = kind == AgentsHostKind.cloud
      ? "the user's cloud computer (Linux, Ubuntu 24.04)"
      : "the user's own computer (Linux)";
  const String folder =
      'Each chat has its own folder there. It is the working directory. '
      'The files the user attached to this chat are in in/. Put files for '
      'the user in out/, then send them with computer_send_files. Files stay '
      'between calls of this chat.';
  return <ClientTool>[
    ClientTool(
      name: 'computer_run',
      description:
          'Run a shell command (bash) on $where. $folder Python 3, '
          'common CLI tools, typst and pandoc are installed. Install extra '
          'Python packages with "pip install --target .pkgs <name>". '
          'Network access is on (HTTP/HTTPS only). The result has stdout, '
          'stderr, the exit code and the new files in out/.',
      parameters: <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'command': <String, dynamic>{
            'type': 'string',
            'description': 'The bash command or script to run.',
          },
          'timeout_s': <String, dynamic>{
            'type': 'integer',
            'description': 'Time limit in seconds (default 120, max 600).',
          },
        },
        'required': <String>['command'],
      },
      type: ToolType.computer,
      tags: _tags,
    ),
    ClientTool(
      name: 'computer_write_file',
      description:
          'Write or edit a UTF-8 text file in the chat folder on $where. '
          'Use a relative path such as "src/app.tsx" or "out/report.md". '
          'For changes, read the file first, then pass old_str and new_str '
          'without content. The exact text must occur once (8 MiB file limit). '
          'For a new file or a complete rewrite, pass only content and path. '
          'Missing folders are created for writes.',
      parameters: <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'path': <String, dynamic>{'type': 'string'},
          'content': <String, dynamic>{
            'type': 'string',
            'description': 'Full file contents. Omit for targeted edits.',
          },
          'old_str': <String, dynamic>{
            'type': 'string',
            'description': 'Non-empty literal text including whitespace.',
          },
          'new_str': <String, dynamic>{
            'type': 'string',
            'description': 'Replacement text. Use "" to delete the match.',
          },
        },
        'required': <String>['path'],
      },
      type: ToolType.computer,
      tags: _tags,
    ),
    ClientTool(
      name: 'computer_read_file',
      description:
          'Read a text file (up to 64 KB) from the chat folder on $where. A '
          'folder path lists its files.',
      parameters: <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'path': <String, dynamic>{'type': 'string'},
        },
        'required': <String>['path'],
      },
      type: ToolType.computer,
      tags: _tags,
    ),
    ClientTool(
      name: 'computer_send_files',
      description:
          'Send files from the chat folder on $where into the chat as a file '
          'card with a download button. One file is sent as it is; several '
          'files (or a folder) become one ZIP. Images also show in the chat. '
          'Limit 8 MB. Use this to give the user a result file.',
      parameters: <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'paths': <String, dynamic>{
            'type': 'array',
            'items': <String, dynamic>{'type': 'string'},
            'description': 'Paths relative to the chat folder.',
          },
          'zip_name': <String, dynamic>{
            'type': 'string',
            'description': 'Name of the ZIP when several files are sent.',
          },
        },
        'required': <String>['paths'],
      },
      type: ToolType.computer,
      tags: _tags,
    ),
  ];
}

/// Register the tools while a computer is set up, remove them when not.
void syncComputerTools(
  ToolExecutor executor, {
  ComputerTarget? target,
  bool useCurrent = true,
}) {
  final ComputerTarget? t = useCurrent
      ? ComputerAvailability.instance.target
      : target;
  final bool registered = executor.allRegisteredTools.any(
    (ClientTool tool) => tool.type == ToolType.computer,
  );
  final AgentsHostKind? kind = t?.kind;
  if (registered) {
    // Same kind: keep the same objects, so nothing in the prompt moves.
    final ClientTool? run = executor.allRegisteredTools
        .where((ClientTool x) => x.name == 'computer_run')
        .firstOrNull;
    final bool sameKind =
        run != null &&
        kind != null &&
        run.description.contains(
          kind == AgentsHostKind.cloud ? 'cloud computer' : 'own computer',
        );
    if (sameKind) return;
    for (final ClientTool tool in executor.allRegisteredTools.toList()) {
      if (tool.type == ToolType.computer) executor.unregisterTool(tool.name);
    }
  }
  if (kind == null) return;
  for (final ClientTool tool in computerToolDefinitions(kind)) {
    executor.registerTool(tool);
  }
}

/// Keep [executor] in step with [ComputerAvailability] for as long as it
/// lives. Starts the availability watch.
void watchComputerTools(ToolExecutor executor) {
  final ComputerAvailability availability = ComputerAvailability.instance;
  availability.start();
  availability.addListener(() => syncComputerTools(executor));
  syncComputerTools(executor);
}

/// The outcome of one `computer_*` call for the tool loop.
@immutable
class ComputerToolOutcome {
  const ComputerToolOutcome({
    required this.text,
    required this.isError,
    this.file,
  });

  final String text;
  final bool isError;

  /// The file card of `computer_send_files`.
  final SandboxArtifactPayload? file;
}

/// Stores bytes end-to-end encrypted; returns the storage path.
typedef ComputerUpload = Future<String> Function(Uint8List bytes);

/// One attachment to copy into `in/`.
@immutable
class ComputerAttachment {
  const ComputerAttachment({
    required this.key,
    required this.name,
    required this.load,
  });

  /// Stable id (storage path or file id): copied once per chat folder.
  final String key;
  final String name;
  final Future<Uint8List?> Function() load;
}

/// Runs `computer_*` calls. One shared instance; tests make their own.
class ComputerToolRunner {
  ComputerToolRunner({
    this._client,
    ComputerUpload? upload,
    Future<List<ComputerAttachment>> Function(String chatId)? attachments,
  }) : _upload = upload ?? _uploadEncryptedOnly,
       _attachments = attachments ?? chatAttachments;

  static ComputerToolRunner instance = ComputerToolRunner();

  final ComputerToolClient? _client;
  final ComputerUpload _upload;
  final Future<List<ComputerAttachment>> Function(String chatId) _attachments;

  ComputerToolClient get client => _client ?? ComputerToolClient.instance;

  /// Per chat: the attachments already in `in/`.
  final Map<String, Set<String>> _copied = <String, Set<String>>{};

  /// Chats that used a `computer_*` tool in this app session. Their Typst
  /// documents compile on the computer (§3.4).
  final Set<String> _usedChats = <String>{};

  bool chatUsedComputer(String? chatId) =>
      chatId != null && _usedChats.contains(chatId);

  static const int _chunk = 256 * 1024;
  static const int _maxAttachmentBytes = 50 * 1024 * 1024;

  Future<ComputerToolOutcome> execute(
    String name,
    Map<String, dynamic> args, {
    required String? chatId,
  }) async {
    if (chatId == null || chatId.isEmpty) {
      return const ComputerToolOutcome(
        text: 'Error: no active chat. The computer tools need a chat.',
        isError: true,
      );
    }
    final write = name == 'computer_write_file' ? _fileWrite(args) : null;
    if (name == 'computer_write_file' && write == null) {
      return const ComputerToolOutcome(
        text:
            'Error: provide a path and either "content" or both a non-empty '
            '"old_str" and a string "new_str".',
        isError: true,
      );
    }
    _usedChats.add(chatId);
    final String? copyNote = await _copyAttachments(chatId);
    if (copyNote == ComputerToolClient.offlineMessage) {
      return const ComputerToolOutcome(
        text: ComputerToolClient.offlineMessage,
        isError: true,
      );
    }
    final ComputerToolOutcome outcome = switch (name) {
      'computer_run' => await _run(chatId, args),
      'computer_write_file' when write != null => await _simple(
        chatId,
        write.tool,
        write.args,
      ),
      'computer_read_file' => await _simple(chatId, 'read_file', args),
      'computer_send_files' => await _sendFiles(chatId, args),
      _ => ComputerToolOutcome(
        text: 'Error: unknown computer tool "$name".',
        isError: true,
      ),
    };
    if (copyNote == null || copyNote.isEmpty) return outcome;
    return ComputerToolOutcome(
      text: '${outcome.text}\n$copyNote',
      isError: outcome.isError,
      file: outcome.file,
    );
  }

  String _errorText(ComputerCallResult r) {
    final String e = r.error ?? 'failed';
    return e.startsWith('Error:') ? e : 'Error: $e';
  }

  /// Notes on a result: the folder was empty, or over the quota.
  String _notes(ComputerCallResult r, String chatId) {
    final StringBuffer b = StringBuffer();
    if (r.data['folder_was_new'] == true) {
      // A folder made now (first use, or after cleanup): copy again.
      _copied.remove(chatId);
      b.write(
        '\nNote: the chat folder on the computer was new or empty. Files of '
        'earlier turns are only in the chat.',
      );
    }
    return b.toString();
  }

  Future<ComputerToolOutcome> _run(
    String chatId,
    Map<String, dynamic> args,
  ) async {
    final Object? command = args['command'];
    if (command is! String || command.trim().isEmpty) {
      return const ComputerToolOutcome(
        text: 'Error: "command" is required.',
        isError: true,
      );
    }
    final int timeout = _clampTimeout(args['timeout_s']);
    final ComputerCallResult r = await client.call(
      tool: 'run',
      chatId: chatId,
      args: <String, dynamic>{'command': command, 'timeout_s': timeout},
      timeout: Duration(seconds: timeout + 30),
    );
    if (!r.ok) return ComputerToolOutcome(text: _errorText(r), isError: true);
    final Object? code = r.data['exit_code'];
    final StringBuffer b = StringBuffer('exit code: $code');
    if (r.data['timed_out'] == true) b.write(' (timed out)');
    final Object? stdout = r.data['stdout'];
    final Object? stderr = r.data['stderr'];
    if (stdout is String && stdout.isNotEmpty) b.write('\nstdout:\n$stdout');
    if (stderr is String && stderr.isNotEmpty) b.write('\nstderr:\n$stderr');
    final Object? files = r.data['out_files'];
    if (files is List && files.isNotEmpty) {
      b.write('\nNew or changed files in out/: ');
      b.write(
        files
            .whereType<Map>()
            .map(
              (Map f) =>
                  '${f['path']} (${formatBytes((f['size'] as num?)?.toInt() ?? 0)})',
            )
            .join(', '),
      );
      b.write('. Send them with computer_send_files when the user needs them.');
    }
    if (r.data['quota_exceeded'] == true) {
      b.write('\nThe chat folder is over its 2 GB limit. Delete files.');
    }
    b.write(_notes(r, chatId));
    return ComputerToolOutcome(
      text: b.toString(),
      isError: r.data['timed_out'] == true,
    );
  }

  static int _clampTimeout(Object? raw) {
    final int v = raw is num ? raw.toInt() : int.tryParse('$raw') ?? 120;
    return math.max(1, math.min(v, 600));
  }

  /// Validate before copying attachments. A distinct edit frame lets older
  /// hosts refuse the request without ever attempting a full overwrite.
  static ({String tool, Map<String, dynamic> args})? _fileWrite(
    Map<String, dynamic> args,
  ) {
    final Object? path = args['path'];
    if (path is! String || path.trim().isEmpty || args.containsKey('data')) {
      return null;
    }
    if (args.containsKey('content')) {
      final Object? content = args['content'];
      if (content is! String ||
          args.containsKey('old_str') ||
          args.containsKey('new_str')) {
        return null;
      }
      return (tool: 'write_file', args: {'path': path, 'content': content});
    }
    final Object? old = args['old_str'];
    final Object? replacement = args['new_str'];
    if (old is! String || old.isEmpty || replacement is! String) {
      return null;
    }
    return (
      tool: 'edit_file',
      args: {'path': path, 'old_str': old, 'new_str': replacement},
    );
  }

  Future<ComputerToolOutcome> _simple(
    String chatId,
    String tool,
    Map<String, dynamic> args,
  ) async {
    final ComputerCallResult r = await client.call(
      tool: tool,
      chatId: chatId,
      args: args,
    );
    if (!r.ok) return ComputerToolOutcome(text: _errorText(r), isError: true);
    final String notes = _notes(r, chatId);
    if (tool == 'write_file' || tool == 'edit_file') {
      final verb = tool == 'edit_file' ? 'Edited' : 'Wrote';
      return ComputerToolOutcome(
        text:
            '$verb ${r.data['path']} (${formatBytes((r.data['size'] as num?)?.toInt() ?? 0)}).$notes',
        isError: false,
      );
    }
    final Object? listing = r.data['listing'];
    if (listing is List) {
      return ComputerToolOutcome(
        text: listing.isEmpty
            ? '${r.data['path']} is empty.$notes'
            : '${r.data['path']}:\n${listing.join('\n')}$notes',
        isError: false,
      );
    }
    final String truncated = r.data['truncated'] == true
        ? '\n[only the first 64 KB]'
        : '';
    return ComputerToolOutcome(
      text: '${r.data['content'] ?? ''}$truncated$notes',
      isError: false,
    );
  }

  Future<ComputerToolOutcome> _sendFiles(
    String chatId,
    Map<String, dynamic> args,
  ) async {
    final Object? paths = args['paths'];
    final List<String> list = paths is List
        ? paths.whereType<String>().toList()
        : (paths is String ? <String>[paths] : const <String>[]);
    if (list.isEmpty) {
      return const ComputerToolOutcome(
        text: 'Error: "paths" is required.',
        isError: true,
      );
    }
    final ComputerCallResult r = await client.call(
      tool: 'get_files',
      chatId: chatId,
      args: <String, dynamic>{
        'paths': list,
        if (args['zip_name'] is String) 'zip_name': args['zip_name'],
      },
      timeout: const Duration(seconds: 120),
    );
    if (!r.ok) return ComputerToolOutcome(text: _errorText(r), isError: true);
    final List<ComputerFile> files = ComputerFile.fromResult(r);
    if (files.isEmpty) {
      return const ComputerToolOutcome(
        text: 'Error: the computer sent no file.',
        isError: true,
      );
    }
    final ComputerFile file = files.first;
    final String storagePath;
    try {
      storagePath = await _upload(file.bytes);
    } catch (e) {
      return ComputerToolOutcome(
        text: 'Error: the file could not be stored (${e.runtimeType}).',
        isError: true,
      );
    }
    return ComputerToolOutcome(
      text:
          'Delivered to the user as a file card: ${file.name} '
          '(${formatBytes(file.bytes.length)}). The card with a download '
          'button is shown under your answer. Do not paste a link for it.',
      isError: false,
      file: SandboxArtifactPayload(
        storagePath: storagePath,
        filename: file.name,
        mime: file.mime,
        sizeBytes: file.bytes.length,
        origin: SandboxArtifactPayload.originComputer,
      ),
    );
  }

  /// Copies the chat's attachments that are not in `in/` yet. Returns a
  /// note for the model, [ComputerToolClient.offlineMessage] when the
  /// computer is not reachable, or null.
  Future<String?> _copyAttachments(String chatId) async {
    List<ComputerAttachment> all;
    try {
      all = await _attachments(chatId);
    } catch (_) {
      return null;
    }
    final Set<String> done = _copied.putIfAbsent(chatId, () => <String>{});
    final List<ComputerAttachment> todo = all
        .where((ComputerAttachment a) => !done.contains(a.key))
        .toList();
    if (todo.isEmpty) return null;
    final List<String> copied = <String>[];
    final List<String> failed = <String>[];
    for (final ComputerAttachment a in todo) {
      Uint8List? bytes;
      try {
        bytes = await a.load();
      } catch (_) {
        bytes = null;
      }
      if (bytes == null || bytes.length > _maxAttachmentBytes) {
        failed.add(a.name);
        done.add(a.key);
        continue;
      }
      String? where;
      for (
        int offset = 0;
        offset == 0 || offset < bytes.length;
        offset += _chunk
      ) {
        final int end = math.min(offset + _chunk, bytes.length);
        final ComputerCallResult r = await client.call(
          tool: 'put_file',
          chatId: chatId,
          args: <String, dynamic>{
            'name': a.name,
            'offset': offset,
            'data': base64Encode(bytes.sublist(offset, end)),
          },
          timeout: const Duration(seconds: 60),
        );
        if (r.offline) return ComputerToolClient.offlineMessage;
        if (!r.ok) {
          where = null;
          break;
        }
        where = r.data['path'] as String?;
        if (bytes.isEmpty) break;
      }
      done.add(a.key);
      if (where != null) {
        copied.add(where);
      } else {
        failed.add(a.name);
      }
    }
    final StringBuffer b = StringBuffer();
    if (copied.isNotEmpty) {
      b.write(
        'Attachments of this chat copied to the computer: ${copied.join(', ')}.',
      );
    }
    if (failed.isNotEmpty) {
      if (b.isNotEmpty) b.write(' ');
      b.write('Not copied: ${failed.join(', ')}.');
    }
    return b.isEmpty ? null : b.toString();
  }

  @visibleForTesting
  void resetForTest() {
    _copied.clear();
    _usedChats.clear();
  }
}

Future<String> _uploadEncryptedOnly(Uint8List bytes) =>
    ImageStorageService.uploadEncryptedBytes(bytes, requireEncryption: true);

/// [name], or `stem-2.ext`, `stem-3.ext`, ... when [used] already holds it
/// (case-insensitive). Adds the result to [used]. Two pasted screenshots
/// are both `clipboard_image.png`; under one name the second overwrote the
/// first in `in/` and the model read the same picture twice.
@visibleForTesting
String uniqueAttachmentName(String name, Set<String> used) {
  String candidate = name;
  if (used.add(candidate.toLowerCase())) return candidate;
  final int dot = name.lastIndexOf('.');
  final bool hasExt = dot > 0;
  final String stem = hasExt ? name.substring(0, dot) : name;
  final String ext = hasExt ? name.substring(dot) : '';
  for (int n = 2; ; n++) {
    candidate = '$stem-$n$ext';
    if (used.add(candidate.toLowerCase())) return candidate;
  }
}

/// The user's attachments of [chatId]: pictures (decrypted from storage)
/// and documents (their extracted text as `.md`; the original bytes are
/// not kept by the app). Every attachment gets its own file name.
Future<List<ComputerAttachment>> chatAttachments(String chatId) async {
  final StoredChat? chat = await ChatStorageService.loadFullChat(chatId);
  if (chat == null) return const <ComputerAttachment>[];
  final List<ComputerAttachment> out = <ComputerAttachment>[];
  final Set<String> usedNames = <String>{};
  final Set<String> seenImages = <String>{};
  int imageIndex = 0;
  for (final ChatMessage m in chat.messages) {
    if (m.role != 'user') continue;
    final String? files = m.attachedFilesJson;
    if (files != null && files.isNotEmpty) {
      try {
        final Object? decoded = jsonDecode(files);
        if (decoded is List) {
          for (final Object? row in decoded) {
            if (row is! Map) continue;
            final String name = '${row['fileName'] ?? 'file'}';
            final Object? image = row['encryptedImagePath'];
            if (row['isImage'] == true && image is String && image.isNotEmpty) {
              seenImages.add(image);
              out.add(
                ComputerAttachment(
                  key: image,
                  name: uniqueAttachmentName(name, usedNames),
                  load: () =>
                      ImageStorageService.downloadAndDecryptImage(image),
                ),
              );
              continue;
            }
            final Object? text = row['markdownContent'];
            if (text is String && text.isNotEmpty) {
              final String lower = name.toLowerCase();
              final bool keep =
                  lower.endsWith('.md') ||
                  lower.endsWith('.txt') ||
                  lower.endsWith('.csv') ||
                  lower.endsWith('.json');
              out.add(
                ComputerAttachment(
                  key: 'text:${row['id'] ?? name}',
                  name: uniqueAttachmentName(
                    keep ? name : '$name.md',
                    usedNames,
                  ),
                  load: () async => Uint8List.fromList(utf8.encode(text)),
                ),
              );
            }
          }
        }
      } catch (_) {}
    }
    final String? images = m.images;
    if (images != null && images.isNotEmpty) {
      try {
        final Object? decoded = jsonDecode(images);
        if (decoded is List) {
          for (final Object? raw in decoded) {
            final String path = '$raw';
            if (!path.endsWith('.enc') || !seenImages.add(path)) continue;
            imageIndex++;
            out.add(
              ComputerAttachment(
                key: path,
                name: uniqueAttachmentName('image-$imageIndex.png', usedNames),
                load: () => ImageStorageService.downloadAndDecryptImage(path),
              ),
            );
          }
        }
      } catch (_) {}
    }
  }
  return out;
}

/// The answer of [compileTypstOnComputer]: bytes, or a real compile error
/// from the computer. Null from the function means "use the server".
@immutable
class ComputerTypstOutcome {
  const ComputerTypstOutcome({
    this.bytes,
    this.error,
    this.pages,
    this.lastPageFillPct,
  });

  final Uint8List? bytes;
  final String? error;
  final int? pages;
  final double? lastPageFillPct;
}

final RegExp _needsChatFiles = RegExp(
  r'#(image|read|csv|json|yaml|toml|xml|include|bibliography|cbor)\s*\(|'
  r'#include\s+"|#import\s+"(?!@)|#import\s+"@preview/',
);

/// Whether a Typst document should compile on the computer (§3.4): it
/// names a file or a package, or the chat already used the computer.
bool typstWantsComputer(String source, {required bool chatUsedComputer}) =>
    chatUsedComputer || _needsChatFiles.hasMatch(source);

/// Compiles [source] on the computer when the rules say so. Returns null
/// when the server should compile it (no computer, no typst there, a plain
/// document, the computer offline or failed to answer).
Future<ComputerTypstOutcome?> compileTypstOnComputer({
  required String source,
  required String chatId,
  ComputerToolRunner? runner,
  ComputerAvailability? availability,
}) async {
  final ComputerAvailability a = availability ?? ComputerAvailability.instance;
  final ComputerToolRunner r = runner ?? ComputerToolRunner.instance;
  if (a.target == null || !a.targetHasTypst()) return null;
  if (!typstWantsComputer(
    source,
    chatUsedComputer: r.chatUsedComputer(chatId),
  )) {
    return null;
  }
  final String? copyNote = await r._copyAttachments(chatId);
  if (copyNote == ComputerToolClient.offlineMessage) return null;
  final ComputerCallResult result = await r.client.call(
    tool: 'typst',
    chatId: chatId,
    args: <String, dynamic>{'source': source, 'format': 'pdf'},
    timeout: const Duration(seconds: 90),
  );
  if (result.offline) return null;
  if (!result.ok) {
    final String e = result.error ?? '';
    // Not a compile problem (no typst there, a timeout): the server tries.
    if (e.contains('not installed') ||
        e.startsWith('Error: the computer did not answer')) {
      return null;
    }
    return ComputerTypstOutcome(error: e);
  }
  final List<ComputerFile> files = ComputerFile.fromResult(result);
  if (files.isEmpty) return null;
  final Object? layout = result.data['layout'];
  int? pages;
  double? fill;
  if (layout is Map) {
    pages = (layout['pages'] as num?)?.toInt();
    final num? f = layout['last_page_fill'] as num?;
    fill = f == null ? null : f.toDouble() * 100;
  }
  r._usedChats.add(chatId);
  return ComputerTypstOutcome(
    bytes: files.first.bytes,
    pages: pages,
    lastPageFillPct: fill,
  );
}
