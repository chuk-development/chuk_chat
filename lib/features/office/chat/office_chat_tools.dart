// lib/features/office/chat/office_chat_tools.dart
//
// The chat's Office tools (docs/OFFICE.md, "Office in the chat"; skill
// assets/skills/office/SKILL.md). They run in the user's own Office page
// next to the chat ([OfficeChatSession]): the page creates, reads and edits
// the real document with the editor's AI toolset (office/ARCHITECTURE.md,
// "AI toolset"), so the user sees each change live and can type in the
// same document.
//
//   office_create  new document (docs, sheets, slides) with first content
//   office_open    an existing document of the user's Office list
//   office_read    the read view with stable ids, plus the edit tools
//   office_edit    one call of the editor's toolset (name + args)
//   office_render  a PNG of a page, a range or a slide, for the model
//   office_export  docx, xlsx, pptx, pdf ... as a file card in the chat
//
// Every successful result ends with `office_doc_id: <id>`; the chat's tool
// block reads it for its "In Office öffnen" button. Results hold document
// content: never logged.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/media/services/image_storage_service.dart';
import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/chat/office_chat_session.dart';
import 'package:chuk_chat/features/office/services/office_host_controller.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';
import 'package:chuk_chat/features/tools/models/client_tool.dart';

/// Names of the chat's Office tools.
const Set<String> kOfficeChatToolNames = <String>{
  'office_create',
  'office_open',
  'office_read',
  'office_edit',
  'office_render',
  'office_export',
};

const String _noDoc =
    'Error: there is no Office document in this chat yet. Use office_create '
    'or office_open first.';

/// The line every successful result ends with.
const String kOfficeDocIdMarker = 'office_doc_id:';

/// The document id in a tool result, or null.
String? officeDocIdOf(String? result) {
  if (result == null) return null;
  final RegExpMatch? m = RegExp(r'office_doc_id:\s*([A-Za-z0-9_-]{1,128})')
      .firstMatch(result);
  return m?.group(1);
}

/// Export formats per editor (office/app adapters' `exportFormats`).
const Map<OfficeApp, Set<String>> kOfficeExportFormats =
    <OfficeApp, Set<String>>{
      OfficeApp.docs: <String>{'docx', 'pdf', 'odt', 'md', 'html'},
      OfficeApp.sheets: <String>{'xlsx', 'csv', 'ods', 'pdf'},
      OfficeApp.slides: <String>{'pptx', 'pdf'},
    };

/// What a tool call gave: text for the model, blocks for the reader, and
/// PNGs for the model's next request.
class OfficeToolOutcome {
  const OfficeToolOutcome(
    this.output, {
    this.isError = false,
    this.blocks = const <ContentBlock>[],
    this.images = const <String>[],
  });

  const OfficeToolOutcome.error(String message) : this(message, isError: true);

  final String output;
  final bool isError;
  final List<ContentBlock> blocks;

  /// PNG data URLs.
  final List<String> images;

  @override
  String toString() => 'OfficeToolOutcome(error: $isError)';
}

/// Stores an exported file for the chat (encrypted). Tests and the debug
/// entry replace it.
typedef OfficeFileUpload = Future<String> Function(Uint8List bytes);

Future<String> _uploadEncrypted(Uint8List bytes) =>
    ImageStorageService.uploadEncryptedBytes(bytes, requireEncryption: true);

/// The [SandboxArtifactPayload.origin] of a file Office exported.
const String kOfficeFileOrigin = 'office';

Map<String, Object?> _obj(
  Map<String, Object?> properties, [
  List<String> required = const <String>[],
]) => <String, Object?>{
  'type': 'object',
  'properties': properties,
  if (required.isNotEmpty) 'required': required,
  'additionalProperties': false,
};

const Map<String, Object?> _docIdProp = <String, Object?>{
  'type': 'string',
  'description':
      'string (optional: document id; default the document of this chat)',
};

/// The tool definitions (registered in tool_registry.dart when
/// FEATURE_OFFICE is on).
final List<ClientTool> officeChatToolDefs = <ClientTool>[
  ClientTool(
    name: 'office_create',
    description:
        'Create a new Chuk Office document (the user\'s own Docs, Sheets or '
        'Slides) and open it next to the chat, where the user sees it and '
        'can edit it too. type docs: content is Markdown. type sheets: rows '
        'is a 2D array of cell values (strings starting with "=" are '
        'formulas) or content is CSV. type slides: slides is an outline '
        '(each {title, subtitle?, bullets?, notes?, table?, chart?}). Load '
        'the office skill first.',
    parameters: _obj(
      <String, Object?>{
        'type': <String, Object?>{
          'type': 'string',
          'enum': <String>['docs', 'sheets', 'slides'],
          'description': 'string (docs = text, sheets = table, slides = deck)',
        },
        'title': <String, Object?>{
          'type': 'string',
          'description': 'string (document title)',
        },
        'content': <String, Object?>{
          'type': 'string',
          'description': 'string (docs: Markdown; sheets: CSV)',
        },
        'rows': <String, Object?>{
          'type': 'array',
          'items': <String, Object?>{
            'type': 'array',
            'items': <String, Object?>{},
          },
          'description': 'sheets: rows of cell values, from A1',
        },
        'slides': <String, Object?>{
          'type': 'array',
          'items': <String, Object?>{'type': 'object'},
          'description': 'slides: the outline, one object per slide',
        },
      },
      <String>['type', 'title'],
    ),
    tags: <String>[
      'office',
      'document',
      'docx',
      'spreadsheet',
      'xlsx',
      'presentation',
      'pptx',
      'dokument',
      'tabelle',
      'präsentation',
    ],
  ),
  ClientTool(
    name: 'office_open',
    description:
        'Open one of the user\'s existing Chuk Office documents next to the '
        'chat, by title words or id. Without query: list the recent ones.',
    parameters: _obj(<String, Object?>{
      'query': <String, Object?>{
        'type': 'string',
        'description': 'string (title words or document id)',
      },
    }),
    tags: <String>['office', 'document', 'open', 'öffnen'],
  ),
  ClientTool(
    name: 'office_read',
    description:
        'Read the open Office document: a compact view with stable block, '
        'cell or slide ids, and the edit tools of its editor (names and '
        'parameters) for office_edit. Read before you edit.',
    parameters: _obj(<String, Object?>{
      'doc_id': _docIdProp,
      'range': <String, Object?>{
        'type': 'string',
        'description': 'string (sheets: A1 range to read)',
      },
      'slide': <String, Object?>{
        'type': 'integer',
        'description': 'integer (slides: one slide)',
      },
      'tools': <String, Object?>{
        'type': 'boolean',
        'description': 'boolean (list the edit tools; default true)',
      },
    }),
    tags: <String>['office', 'document', 'read'],
  ),
  ClientTool(
    name: 'office_edit',
    description:
        'Change the open Office document with one tool of its editor (from '
        'office_read), e.g. doc_replace_block, doc_insert_after, '
        'sheet_set_cells, sheet_format, slide_add, slide_set_element. The '
        'user sees the change live; undo removes it as one AI step.',
    parameters: _obj(
      <String, Object?>{
        'doc_id': _docIdProp,
        'tool': <String, Object?>{
          'type': 'string',
          'description': 'string (editor tool name from office_read)',
        },
        'args': <String, Object?>{
          'type': 'object',
          'description': 'object (that tool\'s arguments)',
        },
      },
      <String>['tool'],
    ),
    tags: <String>['office', 'document', 'edit', 'bearbeiten'],
  ),
  ClientTool(
    name: 'office_render',
    description:
        'Render the open Office document as a PNG to check its layout: page '
        '(docs, default 1), range (sheets, e.g. A1:H20) or slide (slides, '
        'default 1). The image comes with the next message.',
    parameters: _obj(<String, Object?>{
      'doc_id': _docIdProp,
      'page': <String, Object?>{'type': 'integer', 'description': 'integer'},
      'range': <String, Object?>{'type': 'string', 'description': 'string'},
      'slide': <String, Object?>{'type': 'integer', 'description': 'integer'},
    }),
    tags: <String>['office', 'render', 'preview'],
  ),
  ClientTool(
    name: 'office_export',
    description:
        'Export the open Office document as a file into the chat (a file '
        'card the user can open or save). Formats: docs docx|pdf|odt|md, '
        'sheets xlsx|csv|ods|pdf, slides pptx|pdf.',
    parameters: _obj(
      <String, Object?>{
        'doc_id': _docIdProp,
        'format': <String, Object?>{
          'type': 'string',
          'description': 'string (docx, xlsx, pptx, pdf, odt, ods, md, csv)',
        },
      },
      <String>['format'],
    ),
    tags: <String>['office', 'export', 'download', 'docx', 'pdf'],
  ),
];

/// Runs the chat's Office tools.
class OfficeChatTools {
  /// [hub] and [upload] are for tests and the debug entry.
  OfficeChatTools({this._hub, this._upload});

  /// The app's runner.
  static OfficeChatTools instance = OfficeChatTools();

  final OfficeChatHub? _hub;
  final OfficeFileUpload? _upload;

  OfficeChatHub get hub => _hub ?? OfficeChatHub.instance;

  Future<OfficeToolOutcome> execute(
    String name,
    Map<String, dynamic> args, {
    required String? chatId,
  }) async {
    final String? chat = chatId == null || chatId.isEmpty ? null : chatId;
    if (chat == null) {
      return const OfficeToolOutcome.error(
        'Error: Office works only in a saved chat. Answer in text, or ask '
        'the user to send a message first.',
      );
    }
    if (!hub.hasHost(chat)) {
      return const OfficeToolOutcome.error(
        'Error: this chat is not on screen, so its Office panel cannot '
        'open. Ask the user to open the chat and try again.',
      );
    }
    try {
      return switch (name) {
        'office_create' => await _create(chat, args),
        'office_open' => await _open(chat, args),
        'office_read' => await _read(chat, args),
        'office_edit' => await _edit(chat, args),
        'office_render' => await _render(chat, args),
        'office_export' => await _export(chat, args),
        _ => OfficeToolOutcome.error('Error: unknown Office tool "$name".'),
      };
    } on TimeoutException {
      return const OfficeToolOutcome.error('Error: Office did not answer.');
    }
  }

  static String? _str(Object? v) =>
      v is String && v.trim().isNotEmpty ? v.trim() : null;

  String _done(String text, String docId) =>
      '$text\n$kOfficeDocIdMarker $docId';

  /// Shows the panel (with [docId] open) and waits for the page.
  Future<(OfficeChatSession?, String?)> _session(
    String chat, {
    String? docId,
    bool needDoc = true,
  }) async {
    final OfficeChatSession session = hub.sessionFor(chat);
    final String? target = docId ?? session.documentId;
    if (needDoc && target == null) {
      return (
        null,
        'Error: there is no Office document in this chat yet. Use '
            'office_create or office_open first.',
      );
    }
    OfficeDocumentRef? ref;
    if (target != null && target != session.controller.openDocumentId) {
      final OfficeDocumentIndex index = hub.index;
      await index.load();
      ref = index.lookup(target);
      if (ref == null) {
        return (
          null,
          'Error: no Office document with id "$target" in the user\'s list. '
              'Use office_open to find it.',
        );
      }
    }
    final bool shown = await hub.show(chat, document: ref);
    if (!shown) {
      return (null, 'Error: the Office panel could not open here.');
    }
    if (!await session.waitReady()) {
      return (
        null,
        'Error: the Office page did not start. Ask the user to check the '
            'Office panel.',
      );
    }
    return (session, null);
  }

  Future<OfficeToolOutcome> _create(String chat, Map<String, dynamic> a) async {
    final OfficeApp? app = OfficeApp.tryParse(_str(a['type']));
    if (app == null) {
      return const OfficeToolOutcome.error(
        'Error: type must be docs, sheets or slides.',
      );
    }
    final String title = (_str(a['title']) ?? 'Unbenannt');
    final String safeTitle = title.length > 120
        ? title.substring(0, 120)
        : title;
    final Map<String, Object?>? initial = officeInitialContent(app, a);
    final (OfficeChatSession? session, String? error) = await _session(
      chat,
      needDoc: false,
    );
    if (session == null)
      return OfficeToolOutcome.error(
        error ?? 'Error: Office is not available.',
      );
    final OfficeAiReply reply = await session.run(
      'create',
      args: <String, Object?>{
        'app': app.name,
        'title': safeTitle,
        'initial': ?initial,
      },
    );
    final String? id = reply.docId;
    if (!reply.ok || id == null) {
      return OfficeToolOutcome.error(_errorText(reply));
    }
    return OfficeToolOutcome(
      _done(
        'Created the ${app.name} document "${reply.title ?? safeTitle}" and '
                'opened it next to the chat; it is in the user\'s Office list. '
                '${reply.result}'
            .trim(),
        id,
      ),
    );
  }

  Future<OfficeToolOutcome> _open(String chat, Map<String, dynamic> a) async {
    final OfficeDocumentIndex index = hub.index;
    await index.load();
    final List<OfficeDocumentRef> docs = index.documents;
    final String? query = _str(a['query']);
    if (query == null) {
      if (docs.isEmpty) {
        return const OfficeToolOutcome(
          'The user has no Office documents yet. Use office_create.',
        );
      }
      return OfficeToolOutcome(_list(docs.take(15)));
    }
    final List<OfficeDocumentRef> hits = officeFindDocuments(docs, query);
    if (hits.isEmpty) {
      return OfficeToolOutcome(
        'No Office document matches "$query".\n${_list(docs.take(10))}',
      );
    }
    if (hits.length > 1 && hits.first.docId != query) {
      final String q = query.toLowerCase();
      final List<OfficeDocumentRef> exact = hits
          .where((OfficeDocumentRef d) => (d.title ?? '').toLowerCase() == q)
          .toList();
      if (exact.length != 1) {
        return OfficeToolOutcome(
          'Several documents match. Call office_open again with the id.\n'
          '${_list(hits.take(10))}',
        );
      }
      hits
        ..clear()
        ..add(exact.single);
    }
    final OfficeDocumentRef ref = hits.first;
    final (OfficeChatSession? session, String? error) = await _session(
      chat,
      docId: ref.docId,
    );
    if (session == null)
      return OfficeToolOutcome.error(
        error ?? 'Error: Office is not available.',
      );
    final OfficeAiReply reply = await session.run('status', docId: ref.docId);
    if (!reply.ok) return OfficeToolOutcome.error(_errorText(reply));
    return OfficeToolOutcome(
      _done(
        'Opened the ${ref.app.name} document "${reply.title ?? ref.title ?? ''}" '
        'next to the chat. Use office_read before you change it.',
        ref.docId,
      ),
    );
  }

  String _list(Iterable<OfficeDocumentRef> docs) {
    final StringBuffer b = StringBuffer('Documents (newest first):');
    for (final OfficeDocumentRef d in docs) {
      b.write(
        '\n- ${d.title ?? '(ohne Titel)'} [${d.app.name}] id: ${d.docId}',
      );
    }
    return b.toString();
  }

  Future<OfficeToolOutcome> _read(String chat, Map<String, dynamic> a) async {
    final (OfficeChatSession? session, String? error) = await _session(
      chat,
      docId: _str(a['doc_id']),
    );
    if (session == null)
      return OfficeToolOutcome.error(
        error ?? 'Error: Office is not available.',
      );
    final String? docId = session.documentId;
    if (docId == null) return const OfficeToolOutcome.error(_noDoc);
    final Object? slide = a['slide'];
    final OfficeAiReply reply = await session.run(
      'read',
      docId: docId,
      args: <String, Object?>{
        'range': ?_str(a['range']),
        if (slide is num) 'slide': slide.toInt(),
        'tools': a['tools'] != false,
      },
    );
    if (!reply.ok) return OfficeToolOutcome.error(_errorText(reply));
    return OfficeToolOutcome(_done(reply.result, docId));
  }

  Future<OfficeToolOutcome> _edit(String chat, Map<String, dynamic> a) async {
    final String? tool = _str(a['tool']);
    if (tool == null || !RegExp(r'^[a-z][a-z0-9_]{1,63}$').hasMatch(tool)) {
      return const OfficeToolOutcome.error(
        'Error: tool must be an editor tool name from office_read.',
      );
    }
    final Object? raw = a['args'];
    final Map<String, Object?> toolArgs = raw is Map
        ? Map<String, Object?>.from(raw)
        : raw is String && raw.trim().startsWith('{')
        ? _decodeMap(raw)
        : <String, Object?>{};
    return _runTool(chat, _str(a['doc_id']), tool, toolArgs);
  }

  static Map<String, Object?> _decodeMap(String raw) {
    try {
      final Object? v = jsonDecode(raw);
      return v is Map ? Map<String, Object?>.from(v) : <String, Object?>{};
    } on FormatException {
      return <String, Object?>{};
    }
  }

  Future<OfficeToolOutcome> _runTool(
    String chat,
    String? docId,
    String tool,
    Map<String, Object?> toolArgs,
  ) async {
    final (OfficeChatSession? session, String? error) = await _session(
      chat,
      docId: docId,
    );
    if (session == null)
      return OfficeToolOutcome.error(
        error ?? 'Error: Office is not available.',
      );
    final String? id = session.documentId;
    if (id == null) return const OfficeToolOutcome.error(_noDoc);
    final OfficeAiReply reply = await session.run(
      'edit',
      docId: id,
      args: <String, Object?>{'name': tool, 'args': toolArgs},
    );
    final String? image = reply.image;
    final String text = image == null
        ? reply.result
        : '${reply.result}\nThe rendered image follows as the next message.'
              .trim();
    return OfficeToolOutcome(
      reply.ok ? _done(text, id) : _errorText(reply),
      isError: !reply.ok,
      images: image == null ? const <String>[] : <String>[image],
    );
  }

  Future<OfficeToolOutcome> _render(String chat, Map<String, dynamic> a) async {
    final String? docId = _str(a['doc_id']);
    final OfficeChatSession session = hub.sessionFor(chat);
    OfficeApp? app = session.documentApp;
    final String? target = docId ?? session.documentId;
    if (target != null && (docId != null || app == null)) {
      final OfficeDocumentIndex index = hub.index;
      await index.load();
      app = index.lookup(target)?.app ?? app;
    }
    if (target == null || app == null) {
      return const OfficeToolOutcome.error(
        'Error: there is no Office document in this chat yet.',
      );
    }
    final Object? page = a['page'];
    final Object? slide = a['slide'];
    final (String tool, Map<String, Object?> toolArgs) = switch (app) {
      OfficeApp.docs => (
        'doc_render',
        <String, Object?>{'page': page is num ? page.toInt() : 1},
      ),
      OfficeApp.sheets => (
        'sheet_render',
        <String, Object?>{'range': _str(a['range']) ?? 'A1:J30'},
      ),
      OfficeApp.slides => (
        'slide_render',
        <String, Object?>{'slide': slide is num ? slide.toInt() : 1},
      ),
    };
    return _runTool(chat, target, tool, toolArgs);
  }

  Future<OfficeToolOutcome> _export(String chat, Map<String, dynamic> a) async {
    final String format = (_str(a['format']) ?? '').toLowerCase();
    final (OfficeChatSession? session, String? error) = await _session(
      chat,
      docId: _str(a['doc_id']),
    );
    if (session == null)
      return OfficeToolOutcome.error(
        error ?? 'Error: Office is not available.',
      );
    final String? id = session.documentId;
    if (id == null) return const OfficeToolOutcome.error(_noDoc);
    final OfficeApp? app = session.documentApp;
    final Set<String>? formats = app == null ? null : kOfficeExportFormats[app];
    if (app != null && formats != null && !formats.contains(format)) {
      return OfficeToolOutcome.error(
        'Error: a ${app.name} document exports as ${formats.join(', ')}.',
      );
    }
    final OfficeAiReply reply = await session.run(
      'export',
      docId: id,
      args: <String, Object?>{'format': format},
      // A first PDF or odt export loads a WASM module once.
      timeout: const Duration(seconds: 150),
    );
    final OfficeSavedFile? file = reply.file;
    if (!reply.ok || file == null) {
      return OfficeToolOutcome.error(_errorText(reply));
    }
    final String storagePath;
    try {
      storagePath = await (_upload ?? _uploadEncrypted)(file.bytes);
    } catch (e) {
      return const OfficeToolOutcome.error(
        'Error: the file could not be stored (sign in first; files are '
        'stored only encrypted).',
      );
    }
    return OfficeToolOutcome(
      _done(
        'Delivered to the user as a file card: ${file.name} '
        '(${file.bytes.length} bytes). The card is shown under your answer; '
        'do not paste a link for it.',
        id,
      ),
      blocks: <ContentBlock>[
        ContentBlock.sandboxArtifact(
          SandboxArtifactPayload(
            storagePath: storagePath,
            filename: file.name,
            mime: file.mime,
            sizeBytes: file.bytes.length,
            origin: kOfficeFileOrigin,
          ),
        ),
      ],
    );
  }

  static String _errorText(OfficeAiReply reply) {
    final String r = reply.result.trim();
    if (r.isEmpty) return 'Error: Office could not do that.';
    return r.startsWith('Error') ? r : 'Error: $r';
  }
}

/// The first content of a new document as one editor tool call, or null.
/// docs: Markdown -> doc_insert_after; sheets: rows or CSV ->
/// sheet_set_cells; slides: the outline -> slide_generate_from_outline.
Map<String, Object?>? officeInitialContent(
  OfficeApp app,
  Map<String, dynamic> args,
) {
  switch (app) {
    case OfficeApp.docs:
      final Object? md = args['content'];
      if (md is! String || md.trim().isEmpty) return null;
      return <String, Object?>{
        'name': 'doc_insert_after',
        'args': <String, Object?>{'id': 'end', 'markdown': md},
      };
    case OfficeApp.sheets:
      List<Object?>? rows;
      final Object? given = args['rows'];
      if (given is List && given.isNotEmpty) {
        rows = <Object?>[
          for (final Object? r in given) r is List ? r : <Object?>[r],
        ];
      } else if (args['content'] case final String csv
          when csv.trim().isNotEmpty) {
        rows = parseOfficeCsv(csv);
      }
      if (rows == null || rows.isEmpty) return null;
      return <String, Object?>{
        'name': 'sheet_set_cells',
        'args': <String, Object?>{'range': 'A1', 'values': rows},
      };
    case OfficeApp.slides:
      final Object? slides = args['slides'];
      if (slides is! List || slides.isEmpty) return null;
      return <String, Object?>{
        'name': 'slide_generate_from_outline',
        'args': <String, Object?>{'slides': slides},
      };
  }
}

/// CSV (comma or semicolon) to rows; numbers become numbers.
List<List<Object?>> parseOfficeCsv(String csv) {
  final String text = csv.replaceAll('\r\n', '\n').trim();
  final String firstLine = text.split('\n').first;
  final String sep =
      ';'.allMatches(firstLine).length > ','.allMatches(firstLine).length
      ? ';'
      : ',';
  final List<List<Object?>> rows = <List<Object?>>[];
  List<Object?> row = <Object?>[];
  final StringBuffer cell = StringBuffer();
  bool quoted = false;
  Object? value(String s) {
    final String t = s.trim();
    if (t.isEmpty) return null;
    return num.tryParse(t) ?? s;
  }

  for (int i = 0; i < text.length; i++) {
    final String c = text[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(c);
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == sep) {
      row.add(value(cell.toString()));
      cell.clear();
    } else if (c == '\n') {
      row.add(value(cell.toString()));
      cell.clear();
      rows.add(row);
      row = <Object?>[];
    } else {
      cell.write(c);
    }
  }
  row.add(value(cell.toString()));
  rows.add(row);
  return rows;
}

/// Documents whose id is [query] or whose title has every word of it.
List<OfficeDocumentRef> officeFindDocuments(
  List<OfficeDocumentRef> docs,
  String query,
) {
  final String q = query.trim().toLowerCase();
  final List<OfficeDocumentRef> byId = docs
      .where((OfficeDocumentRef d) => d.docId == query.trim())
      .toList();
  if (byId.isNotEmpty) return byId;
  final List<String> words = q
      .split(RegExp(r'\s+'))
      .where((String w) => w.isNotEmpty)
      .toList();
  return docs.where((OfficeDocumentRef d) {
    final String t = (d.title ?? '').toLowerCase();
    return words.every(t.contains);
  }).toList();
}
