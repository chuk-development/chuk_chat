// The controller with the round 2 messages: setConfig and setChrome on
// ready, importFile with a fake page, documentKeys into the index, saveFile
// parts put together.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/services/office_host_controller.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';

class _Page implements OfficeWebTransport {
  final List<Map<String, Object?>> commands = <Map<String, Object?>>[];
  bool fail = false;

  List<String> get names => <String>[
    for (final Map<String, Object?> c in commands) c['name']! as String,
  ];

  @override
  Future<Object?> evaluate(String script) async {
    if (fail) throw StateError('gone');
    final RegExpMatch? m = RegExp(r'b\.receive\((".*")\);').firstMatch(script);
    if (m != null) {
      commands.add(
        (jsonDecode(jsonDecode(m.group(1)!) as String) as Map)
            .cast<String, Object?>(),
      );
    }
    return null;
  }
}

String _msg(String name, Map<String, Object?> data) => jsonEncode(
  <String, Object?>{'v': 1, 'type': 'event', 'name': name, 'data': data},
);

String _ready() => _msg('ready', <String, Object?>{
  'version': 1,
  'app': 'chuk-office',
  'route': '/',
});

Future<void> _settle() async {
  for (int i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('setConfig first, setChrome follows the route', () async {
    final _Page page = _Page();
    final OfficeHostController c = OfficeHostController(
      config: const OfficeHostConfig(
        syncUrl: 'ws://127.0.0.1:8787',
        assetBaseUrl: 'https://office.chuk.chat/assets/',
      ),
    )..attach(page);
    c.setTheme('light');
    c.handleMessage(_ready());
    await _settle();
    expect(page.names, <String>['setConfig', 'setTheme', 'setChrome']);
    expect(page.commands.first['data'], <String, Object?>{
      'syncUrl': 'ws://127.0.0.1:8787',
      'assetBaseUrl': 'https://office.chuk.chat/assets/',
    });
    expect(c.showHostHeader, isTrue);

    c.handleMessage(
      _msg('route', <String, Object?>{'path': '/d/x', 'docId': 'x'}),
    );
    await _settle();
    expect(c.inEditor, isTrue);
    expect(c.showHostHeader, isFalse);
    expect(page.commands.last, <String, Object?>{
      'v': 1,
      'type': 'command',
      'name': 'setChrome',
      'data': <String, Object?>{'hostTitleBar': false, 'hostBack': false},
    });
    // Same state again: no second command.
    c.handleMessage(
      _msg('route', <String, Object?>{'path': '/d/x/', 'docId': 'x'}),
    );
    await _settle();
    expect(page.names.where((String n) => n == 'setChrome'), hasLength(2));

    c.setConfig(const OfficeHostConfig(syncUrl: 'wss://other.example'));
    await _settle();
    expect(page.names.last, 'setConfig');
  });

  test(
    'an import waits for ready, goes out in parts, the answer counts',
    () async {
      final _Page page = _Page();
      final List<(bool, String?)> results = <(bool, String?)>[];
      final OfficeHostController c = OfficeHostController(
        onImportResult: (bool ok, String? e) => results.add((ok, e)),
      )..attach(page);
      final Uint8List bytes = Uint8List.fromList(
        List<int>.generate(kOfficeImportPartBytes + 10, (int i) => i % 7),
      );
      await c.importFile(OfficeImportFile(name: 'Plan.xlsx', bytes: bytes));
      expect(page.commands, isEmpty);

      c.handleMessage(_ready());
      await _settle();
      final List<Map<String, Object?>> parts = <Map<String, Object?>>[
        for (final Map<String, Object?> m in page.commands)
          if (m['name'] == 'importFile') m,
      ];
      expect(parts, hasLength(2));
      expect(parts.first.containsKey('id'), isFalse);
      final String id = parts.last['id']! as String;
      final List<int> joined = <int>[
        for (final Map<String, Object?> p in parts)
          ...base64Decode((p['data']! as Map)['data']! as String),
      ];
      expect(joined, bytes);
      expect((parts.first['data']! as Map)['name'], 'Plan.xlsx');

      c.handleMessage(
        jsonEncode(<String, Object?>{
          'v': 1,
          'type': 'result',
          'id': id,
          'ok': false,
          'error': 'Format nicht unterstützt',
        }),
      );
      expect(results, <(bool, String?)>[(false, 'Format nicht unterstützt')]);
      // A second answer with the same id is not an import answer any more.
      c.handleMessage(
        jsonEncode(<String, Object?>{
          'v': 1,
          'type': 'result',
          'id': id,
          'ok': true,
        }),
      );
      expect(results, hasLength(1));
    },
  );

  test('an import that cannot be delivered fails', () async {
    final _Page page = _Page();
    final List<bool> results = <bool>[];
    final OfficeHostController c = OfficeHostController(
      onImportResult: (bool ok, String? _) => results.add(ok),
    )..attach(page);
    c.handleMessage(_ready());
    await _settle();
    page.fail = true;
    await c.importFile(OfficeImportFile(name: 'a.md', bytes: Uint8List(3)));
    expect(results, <bool>[false]);
  });

  test('documentKeys go into the index, opened time stays', () async {
    final OfficeDocumentIndex index = OfficeDocumentIndex(userId: null);
    final DateTime opened = DateTime.utc(2026, 12, 1);
    await index.remember(
      OfficeDocumentRef(
        docId: 'd1',
        app: OfficeApp.docs,
        keys: const OfficeDocKeys(docKey: 'a', verifyKey: 'b'),
        title: 'Alt',
        openedAt: opened,
      ),
    );
    final OfficeHostController c = OfficeHostController(index: index);
    c.handleMessage(
      _msg('documentKeys', <String, Object?>{
        'docId': 'd1',
        'app': 'docs',
        'title': 'Neu',
        'keys': <String, Object?>{
          'docKey': 'a',
          'signKey': 's',
          'verifyKey': 'b',
        },
      }),
    );
    c.handleMessage(
      _msg('documentKeys', <String, Object?>{
        'docId': 'd2',
        'app': 'slides',
        'title': 'Folien',
        'keys': <String, Object?>{'docKey': 'x', 'verifyKey': 'y'},
      }),
    );
    await _settle();
    final OfficeDocumentRef d1 = index.lookup('d1')!;
    expect(d1.title, 'Neu');
    expect(d1.keys.canWrite, isTrue);
    expect(d1.openedAt, opened);
    expect(index.lookup('d2')!.app, OfficeApp.slides);
  });

  group('saveFile', () {
    Map<String, Object?> part(
      String id,
      int index,
      int count,
      List<int> bytes, {
      int size = 6,
      String name = 'Angebot.pdf',
    }) => <String, Object?>{
      'transferId': id,
      'name': name,
      'mime': 'application/pdf',
      'size': size,
      'index': index,
      'count': count,
      'data': base64Encode(bytes),
    };

    test('parts in any order give the file once', () {
      final List<OfficeSavedFile> saved = <OfficeSavedFile>[];
      final OfficeHostController c = OfficeHostController(
        onSaveFile: saved.add,
      );
      c.handleMessage(_msg('saveFile', part('t', 1, 2, <int>[4, 5, 6])));
      expect(saved, isEmpty);
      c.handleMessage(_msg('saveFile', part('t', 1, 2, <int>[4, 5, 6])));
      c.handleMessage(_msg('saveFile', part('t', 0, 2, <int>[1, 2, 3])));
      expect(saved, hasLength(1));
      expect(saved.single.name, 'Angebot.pdf');
      expect(saved.single.mime, 'application/pdf');
      expect(saved.single.bytes, <int>[1, 2, 3, 4, 5, 6]);
      expect('${saved.single}', isNot(contains('Angebot')));
    });

    test('a wrong size or a changed name drops the file', () {
      final List<OfficeSavedFile> saved = <OfficeSavedFile>[];
      final OfficeHostController c = OfficeHostController(
        onSaveFile: saved.add,
      );
      c.handleMessage(_msg('saveFile', part('a', 0, 1, <int>[1, 2], size: 6)));
      c.handleMessage(_msg('saveFile', part('b', 0, 2, <int>[1, 2, 3])));
      c.handleMessage(
        _msg('saveFile', part('b', 1, 2, <int>[4, 5, 6], name: 'x.pdf')),
      );
      c.handleMessage(
        _msg(
          'saveFile',
          part('c', 0, 1, <int>[1], size: kOfficeMaxSaveBytes + 1),
        ),
      );
      expect(saved, isEmpty);
    });
  });
}
