import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/chat/office_chat_session.dart';
import 'package:chuk_chat/features/office/chat/office_chat_tools.dart';
import 'package:chuk_chat/features/office/services/office_host_controller.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';

String _event(String name, Map<String, Object?> data) => jsonEncode(
  <String, Object?>{'v': 1, 'type': 'event', 'name': name, 'data': data},
);

/// A fake Office page: answers `aiExecute` like office/app's ai-bridge.ts.
class FakeAiPage implements OfficeWebTransport {
  FakeAiPage(this.controller);

  final OfficeHostController controller;
  final List<Map<String, Object?>> ai = <Map<String, Object?>>[];
  int _docs = 0;
  bool answer = true;

  void ready() => controller.handleMessage(
    _event('ready', <String, Object?>{
      'version': 1,
      'app': 'chuk-office',
      'route': '/',
    }),
  );

  void _send(String name, Map<String, Object?> data) => Future<void>.microtask(
    () => controller.handleMessage(_event(name, data)),
  );

  @override
  Future<Object?> evaluate(String script) async {
    final RegExpMatch? m = RegExp(r'b\.receive\((".*")\);').firstMatch(script);
    if (m == null) return null;
    final Map<String, Object?> cmd = (jsonDecode(
      jsonDecode(m.group(1)!) as String,
    ) as Map).cast<String, Object?>();
    if (cmd['name'] != 'aiExecute') return true;
    final Map<String, Object?> d = (cmd['data'] as Map).cast<String, Object?>();
    ai.add(d);
    if (!answer) return true;
    final String callId = d['callId'] as String;
    final Map<String, Object?> args = (d['args'] as Map)
        .cast<String, Object?>();
    switch (d['op']) {
      case 'create':
        final String id = 'doc${++_docs}';
        // The page reports the keys of every new document.
        _send('documentKeys', <String, Object?>{
          'docId': id,
          'app': args['app'],
          'title': args['title'],
          'keys': <String, Object?>{
            'docKey': 'dk$id',
            'signKey': 'sk$id',
            'verifyKey': 'vk$id',
          },
        });
        _send('route', <String, Object?>{'path': '/d/$id', 'docId': id});
        _send('aiResult', <String, Object?>{
          'callId': callId,
          'ok': true,
          'result': 'First content written.',
          'docId': id,
          'app': args['app'],
          'title': args['title'],
        });
      case 'edit':
        final bool render = (args['name'] as String).endsWith('_render');
        _send('aiResult', <String, Object?>{
          'callId': callId,
          'ok': true,
          'result': render ? 'Seite 1' : 'ok ${args['name']}',
          if (render) 'image': 'data:image/png;base64,iVBORw0KGgo=',
          'docId': d['docId'],
        });
      case 'export':
        final String transfer = '$callId-file';
        final List<int> bytes = utf8.encode('PK-file');
        _send('saveFile', <String, Object?>{
          'transferId': transfer,
          'name': '../Angebot.${args['format']}',
          'mime': 'application/octet-stream',
          'size': bytes.length,
          'index': 0,
          'count': 1,
          'data': base64Encode(bytes),
        });
        _send('aiResult', <String, Object?>{
          'callId': callId,
          'ok': true,
          'result': 'Exported.',
          'docId': d['docId'],
          'fileTransferId': transfer,
        });
      default:
        _send('aiResult', <String, Object?>{
          'callId': callId,
          'ok': true,
          'result': 'view of ${d['docId']}',
          'docId': d['docId'],
        });
    }
    return true;
  }
}

void main() {
  late OfficeDocumentIndex index;
  late OfficeChatHub hub;
  late List<Uint8List> uploads;
  late OfficeChatTools tools;
  FakeAiPage? page;
  int opened = 0;

  setUp(() {
    index = OfficeDocumentIndex(userId: null);
    hub = OfficeChatHub(index: () => index);
    uploads = <Uint8List>[];
    tools = OfficeChatTools(
      hub: hub,
      upload: (Uint8List bytes) async {
        uploads.add(bytes);
        return 'u/${uploads.length}.enc';
      },
    );
    opened = 0;
    page = null;
    // The chat screen's opener: the panel shows, its page comes up.
    hub.bindHost('chat1', (OfficeChatSession s) async {
      opened++;
      if (page == null || !s.controller.isAttached) {
        final FakeAiPage p = FakeAiPage(s.controller);
        page = p;
        s.controller.attach(p);
        Future<void>.microtask(p.ready);
      }
      return true;
    });
  });

  tearDown(() => hub.reset());

  test(
    'office_create makes the document in the page and opens the panel',
    () async {
      final OfficeToolOutcome out = await tools.execute(
        'office_create',
        <String, dynamic>{
          'type': 'docs',
          'title': 'Angebot',
          'content': '# Angebot\n\nText',
        },
        chatId: 'chat1',
      );
      expect(out.isError, isFalse, reason: out.output);
      expect(out.output, contains('office_doc_id: doc1'));
      expect(officeDocIdOf(out.output), 'doc1');
      expect(opened, 1);
      final Map<String, Object?> create = page!.ai.single;
      expect(create['op'], 'create');
      expect(create['args'], <String, Object?>{
        'app': 'docs',
        'title': 'Angebot',
        'initial': <String, Object?>{
          'name': 'doc_insert_after',
          'args': <String, Object?>{
            'id': 'end',
            'markdown': '# Angebot\n\nText',
          },
        },
      });
      // The page's documentKeys put it into the user's index.
      await Future<void>.delayed(Duration.zero);
      expect(index.lookup('doc1')?.keys.canWrite, isTrue);
      expect(hub.lookup('chat1')!.documentId, 'doc1');
    },
  );

  test(
    'office_edit forwards one toolset call to the current document',
    () async {
      await tools.execute('office_create', <String, dynamic>{
        'type': 'sheets',
        'title': 'Budget',
        'rows': <Object?>[
          <Object?>['Monat', 'Betrag'],
          <Object?>['Jan', 10],
        ],
      }, chatId: 'chat1');
      final OfficeToolOutcome out = await tools.execute(
        'office_edit',
        <String, dynamic>{
          'tool': 'sheet_set_cells',
          'args': <String, dynamic>{
            'range': 'C1',
            'values': <Object?>[
              <Object?>['=SUM(B2:B2)'],
            ],
          },
        },
        chatId: 'chat1',
      );
      expect(out.isError, isFalse, reason: out.output);
      final Map<String, Object?> edit = page!.ai.last;
      expect(edit['op'], 'edit');
      expect(edit['docId'], 'doc1');
      expect((edit['args'] as Map)['name'], 'sheet_set_cells');
      expect(out.output, contains('ok sheet_set_cells'));
    },
  );

  test('office_render gives the PNG to the model', () async {
    await tools.execute('office_create', <String, dynamic>{
      'type': 'slides',
      'title': 'Deck',
      'slides': <Object?>[
        <String, Object?>{'title': 'Hallo'},
      ],
    }, chatId: 'chat1');
    final OfficeToolOutcome out = await tools.execute(
      'office_render',
      <String, dynamic>{'slide': 1},
      chatId: 'chat1',
    );
    expect(out.isError, isFalse, reason: out.output);
    expect((page!.ai.last['args'] as Map)['name'], 'slide_render');
    expect(out.images, <String>['data:image/png;base64,iVBORw0KGgo=']);
  });

  test('office_export puts the file into the chat with a safe name', () async {
    await tools.execute('office_create', <String, dynamic>{
      'type': 'docs',
      'title': 'Angebot',
    }, chatId: 'chat1');
    final OfficeToolOutcome out = await tools.execute(
      'office_export',
      <String, dynamic>{'format': 'docx'},
      chatId: 'chat1',
    );
    expect(out.isError, isFalse, reason: out.output);
    expect(uploads.single, utf8.encode('PK-file'));
    final SandboxArtifactPayload file = out.blocks.single.sandboxArtifact!;
    expect(file.filename, 'Angebot.docx');
    expect(file.storagePath, 'u/1.enc');
    expect(file.origin, kOfficeFileOrigin);
  });

  test('office_export refuses a format the editor does not have', () async {
    await tools.execute('office_create', <String, dynamic>{
      'type': 'docs',
      'title': 'A',
    }, chatId: 'chat1');
    final OfficeToolOutcome out = await tools.execute(
      'office_export',
      <String, dynamic>{'format': 'xlsx'},
      chatId: 'chat1',
    );
    expect(out.isError, isTrue);
  });

  test('office_open finds a document of the index by title', () async {
    await index.remember(
      const OfficeDocumentRef(
        docId: 'old1',
        app: OfficeApp.docs,
        keys: OfficeDocKeys(docKey: 'a', verifyKey: 'b', signKey: 'c'),
        title: 'Mietvertrag 2026',
      ),
    );
    final OfficeToolOutcome out = await tools.execute(
      'office_open',
      <String, dynamic>{'query': 'mietvertrag'},
      chatId: 'chat1',
    );
    expect(out.isError, isFalse, reason: out.output);
    expect(officeDocIdOf(out.output), 'old1');
    expect(page!.ai.last['op'], 'status');
    expect(hub.lookup('chat1')!.documentId, 'old1');
  });

  test('a chat that is not on screen cannot drive Office', () async {
    final OfficeToolOutcome out = await tools.execute(
      'office_create',
      <String, dynamic>{'type': 'docs', 'title': 'x'},
      chatId: 'other-chat',
    );
    expect(out.isError, isTrue);
    expect(page, isNull);
  });

  test('edits need a document first', () async {
    final OfficeToolOutcome out = await tools.execute(
      'office_read',
      <String, dynamic>{},
      chatId: 'chat1',
    );
    expect(out.isError, isTrue);
    expect(out.output, contains('office_create'));
  });

  test('an unknown doc_id is refused', () async {
    final OfficeToolOutcome out = await tools.execute(
      'office_edit',
      <String, dynamic>{'doc_id': 'nope', 'tool': 'doc_read'},
      chatId: 'chat1',
    );
    expect(out.isError, isTrue);
  });

  group('first content', () {
    test('maps each editor to its toolset call', () {
      expect(officeInitialContent(OfficeApp.docs, <String, dynamic>{}), isNull);
      expect(
        officeInitialContent(OfficeApp.sheets, <String, dynamic>{
          'content': 'a;b\n1;"x;y"',
        }),
        <String, Object?>{
          'name': 'sheet_set_cells',
          'args': <String, Object?>{
            'range': 'A1',
            'values': <Object?>[
              <Object?>['a', 'b'],
              <Object?>[1, 'x;y'],
            ],
          },
        },
      );
      expect(
        officeInitialContent(OfficeApp.slides, <String, dynamic>{
          'slides': <Object?>[
            <String, Object?>{'title': 'T'},
          ],
        })?['name'],
        'slide_generate_from_outline',
      );
    });
  });

  test('officeFindDocuments matches every word of the title', () {
    const OfficeDocKeys k = OfficeDocKeys(docKey: 'a', verifyKey: 'b');
    final List<OfficeDocumentRef> docs = <OfficeDocumentRef>[
      const OfficeDocumentRef(
        docId: '1',
        app: OfficeApp.docs,
        keys: k,
        title: 'Angebot Müller',
      ),
      const OfficeDocumentRef(
        docId: '2',
        app: OfficeApp.sheets,
        keys: k,
        title: 'Budget',
      ),
    ];
    expect(officeFindDocuments(docs, 'müller angebot').single.docId, '1');
    expect(officeFindDocuments(docs, '2').single.docId, '2');
    expect(officeFindDocuments(docs, 'xyz'), isEmpty);
  });
}
