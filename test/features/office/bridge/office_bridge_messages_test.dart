// Round 2 bridge messages: documentKeys, saveFile, setConfig, setChrome,
// importFile (office/app/src/bridge/protocol.ts is the other side).

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';

Map<String, Object?> _event(String name, Map<String, Object?> data) =>
    <String, Object?>{'v': 1, 'type': 'event', 'name': name, 'data': data};

Map<String, Object?> _decodeReceive(String script) {
  final RegExpMatch m = RegExp(r'b\.receive\((".*")\);').firstMatch(script)!;
  return (jsonDecode(jsonDecode(m.group(1)!) as String) as Map)
      .cast<String, Object?>();
}

void main() {
  group('documentKeys', () {
    test('parses and never prints the keys or the title', () {
      final OfficeEvent? e = OfficeEvent.parse(
        jsonEncode(
          _event('documentKeys', <String, Object?>{
            'docId': 'd9',
            'app': 'sheets',
            'title': 'Gehälter 2027',
            'keys': <String, Object?>{
              'docKey': 'SECRET-DK',
              'signKey': 'SECRET-SK',
              'verifyKey': 'VK',
            },
          }),
        ),
      );
      expect(e, isA<OfficeDocumentKeys>());
      final OfficeDocumentKeys k = e! as OfficeDocumentKeys;
      expect(k.docId, 'd9');
      expect(k.app, OfficeApp.sheets);
      expect(k.title, 'Gehälter 2027');
      expect(k.keys.docKey, 'SECRET-DK');
      expect(k.keys.canWrite, isTrue);
      expect('$k', isNot(contains('SECRET')));
      expect('$k', isNot(contains('Gehälter')));
    });

    test('refuses missing keys or an unknown editor', () {
      expect(
        OfficeEvent.parse(
          _event('documentKeys', <String, Object?>{
            'docId': 'd9',
            'app': 'mail',
            'title': 't',
            'keys': <String, Object?>{'docKey': 'a', 'verifyKey': 'b'},
          }),
        ),
        isNull,
      );
      expect(
        OfficeEvent.parse(
          _event('documentKeys', <String, Object?>{
            'docId': 'd9',
            'app': 'docs',
            'keys': <String, Object?>{'docKey': 'a'},
          }),
        ),
        isNull,
      );
    });
  });

  group('saveFile', () {
    test('parses a part', () {
      final OfficeEvent? e = OfficeEvent.parse(
        _event('saveFile', <String, Object?>{
          'transferId': 't1',
          'name': 'Angebot.pdf',
          'mime': 'application/pdf',
          'size': 3,
          'index': 0,
          'count': 1,
          'data': base64Encode(<int>[1, 2, 3]),
        }),
      );
      expect(e, isA<OfficeSaveFilePart>());
      final OfficeSaveFilePart p = e! as OfficeSaveFilePart;
      expect(p.name, 'Angebot.pdf');
      expect(p.count, 1);
      expect('$p', isNot(contains('Angebot')));
    });

    test('refuses a bad index', () {
      expect(
        OfficeEvent.parse(
          _event('saveFile', <String, Object?>{
            'transferId': 't1',
            'name': 'a.pdf',
            'mime': 'application/pdf',
            'size': 3,
            'index': 1,
            'count': 1,
            'data': '',
          }),
        ),
        isNull,
      );
    });
  });

  test('setConfig and setChrome', () {
    expect(
      OfficeCommand.setConfig(
        syncUrl: 'wss://office.chuk.chat',
        assetBaseUrl: 'https://office.chuk.chat/assets/',
        features: <String, bool>{'ai': true},
      ).toJson(),
      <String, Object?>{
        'v': 1,
        'type': 'command',
        'name': 'setConfig',
        'data': <String, Object?>{
          'syncUrl': 'wss://office.chuk.chat',
          'assetBaseUrl': 'https://office.chuk.chat/assets/',
          'features': <String, bool>{'ai': true},
        },
      },
    );
    expect(OfficeCommand.setConfig().data, isEmpty);
    expect(
      OfficeCommand.setChrome(hostTitleBar: false, hostBack: true).data,
      <String, Object?>{'hostTitleBar': false, 'hostBack': true},
    );
  });

  group('importFile', () {
    test('splits into parts that put together give the file', () {
      final Uint8List bytes = Uint8List.fromList(
        List<int>.generate(2500, (int i) => i % 256),
      );
      final OfficeImportFile file = OfficeImportFile(
        name: 'Bericht.docx',
        bytes: bytes,
      );
      expect(file.app, OfficeApp.docs);
      expect(file.mime, contains('wordprocessingml'));
      final List<OfficeCommand> parts = file.toCommands(
        transferId: 'tx',
        resultId: 'r1',
        partBytes: 1000,
      );
      expect(parts, hasLength(3));
      expect(parts.map((OfficeCommand c) => c.id), <String?>[null, null, 'r1']);
      final List<int> joined = <int>[];
      for (final OfficeCommand c in parts) {
        final Map<String, Object?> msg = _decodeReceive(c.toReceiveScript());
        final Map<Object?, Object?> d = msg['data']! as Map<Object?, Object?>;
        expect(msg['name'], 'importFile');
        expect(d['transferId'], 'tx');
        expect(d['count'], 3);
        joined.addAll(base64Decode(d['data']! as String));
      }
      expect(joined, bytes);
      expect('$file', isNot(contains('Bericht')));
      expect('${parts.first}', 'OfficeCommand(importFile)');
    });

    test('an empty file is one part; over 25 MB is refused', () {
      expect(
        OfficeImportFile(
          name: 'a.md',
          bytes: Uint8List(0),
        ).toCommands(transferId: 't', resultId: 'r'),
        hasLength(1),
      );
      expect(
        () => OfficeImportFile(
          name: 'a.docx',
          bytes: Uint8List(kOfficeMaxImportBytes + 1),
        ),
        throwsArgumentError,
      );
    });

    test('kinds the page imports', () {
      for (final String n in <String>[
        'a.docx',
        'a.XLSX',
        'a.pptx',
        'a.odt',
        'a.ods',
        'a.csv',
        'a.md',
      ]) {
        expect(officeCanImport(n), isTrue, reason: n);
      }
      for (final String n in <String>[
        'a.odp',
        'a.pdf',
        'a.doc',
        'docx',
        'a.',
      ]) {
        expect(officeCanImport(n), isFalse, reason: n);
      }
    });
  });
}
