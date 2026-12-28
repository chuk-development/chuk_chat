import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/preview/preview_tabs.dart';
import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/chat/office_tool_card.dart';
import 'package:chuk_chat/features/office/screens/office_screen.dart';

void main() {
  group('officeToolCards', () {
    test('one card per document, under its last call', () {
      final cards = officeToolCards([
        (
          id: 'c1',
          name: 'office_create',
          args: <String, dynamic>{'type': 'sheets', 'title': 'Budget'},
          result:
              'Created the sheets document "Budget" and opened it.\n'
              'office_doc_id: doc1',
        ),
        (
          id: 'c2',
          name: 'office_edit',
          args: <String, dynamic>{'tool': 'sheet_set_cells'},
          // Content of the document is never read as a title.
          result: 'the docs document "Hacked"\noffice_doc_id: doc1',
        ),
        (
          id: 'c3',
          name: 'web_search',
          args: <String, dynamic>{},
          result: 'office_doc_id: nope',
        ),
      ]);
      expect(cards, hasLength(1));
      expect(cards.single.docId, 'doc1');
      expect(cards.single.callId, 'c2');
      expect(cards.single.title, 'Budget');
      expect(cards.single.app, OfficeApp.sheets);
    });
  });

  testWidgets('the card offers "In Office öffnen"', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('de'),
        supportedLocales: <Locale>[Locale('de')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: OfficeToolCard(
            chatId: 'chat1',
            data: OfficeToolCardData(
              docId: 'doc1',
              callId: 'c1',
              app: OfficeApp.docs,
              title: 'Angebot',
            ),
          ),
        ),
      ),
    );
    expect(find.text('In Office öffnen'), findsOneWidget);
    expect(find.text('Angebot'), findsOneWidget);
    expect(find.text('Chuk Office · Dokument'), findsOneWidget);
  });

  test('the side panel keeps one Office tab per chat', () {
    int changes = 0;
    final PreviewTabs tabs = PreviewTabs(() => changes++);
    final PreviewTab a = tabs.office('chat1', title: 'Office');
    tabs.html('<p>x</p>');
    final PreviewTab again = tabs.office('chat1', title: 'Angebot');
    expect(identical(a, again), isTrue);
    expect(tabs.selected, a);
    expect(a.title, 'Angebot');
    expect(a.kind, PreviewKind.office);
    expect(a.officeChatId, 'chat1');
    expect(tabs.all.where((t) => t.kind == PreviewKind.office), hasLength(1));
    expect(changes, greaterThan(0));
  });

  group('officePublicLink (SEC-02)', () {
    test('a loopback link gets the public origin, fragment kept', () {
      expect(
        officePublicLink('http://127.0.0.1:47180/d/abc#k=1&s=2&a=docs'),
        'https://office.chuk.chat/d/abc#k=1&s=2&a=docs',
      );
      expect(
        officePublicLink('http://localhost:5173/d/x#k=1'),
        'https://office.chuk.chat/d/x#k=1',
      );
    });

    test('a public link stays, other schemes are refused', () {
      expect(
        officePublicLink('https://office.chuk.chat/d/abc#k=1'),
        'https://office.chuk.chat/d/abc#k=1',
      );
      expect(officePublicLink('file:///d/abc#k=1'), isNull);
      expect(officePublicLink('javascript:alert(1)'), isNull);
      expect(
        officePublicLink('http://127.0.0.1/d/a#k=1', linkBase: 'http://x'),
        isNull,
      );
    });
  });

  test('setConfig carries the link base; aiExecute and aiResult', () {
    final OfficeCommand c = OfficeCommand.setConfig(
      linkBase: 'https://office.chuk.chat',
    );
    expect(c.data['linkBase'], 'https://office.chuk.chat');
    final OfficeCommand ai = OfficeCommand.aiExecute(
      callId: 'ai-1',
      op: 'edit',
      docId: 'd1',
      args: <String, Object?>{'name': 'doc_read'},
    );
    expect(ai.toJson()['id'], isNull);
    expect(ai.data, <String, Object?>{
      'callId': 'ai-1',
      'op': 'edit',
      'docId': 'd1',
      'args': <String, Object?>{'name': 'doc_read'},
    });
    final OfficeEvent? r = OfficeEvent.parse(<String, Object?>{
      'v': 1,
      'type': 'event',
      'name': 'aiResult',
      'data': <String, Object?>{
        'callId': 'ai-1',
        'ok': true,
        'result': 'x',
        'image': 'data:text/html,<script>',
        'app': 'docs',
      },
    });
    expect(r, isA<OfficeAiResult>());
    final OfficeAiResult res = r! as OfficeAiResult;
    // Only a PNG data URL may reach the model.
    expect(res.image, isNull);
    expect(res.app, OfficeApp.docs);
    expect(res.toString(), isNot(contains('x')));
  });
}
