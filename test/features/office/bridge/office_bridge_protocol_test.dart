import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';

Map<String, Object?> _event(String name, Map<String, Object?> data) =>
    <String, Object?>{'v': 1, 'type': 'event', 'name': name, 'data': data};

const OfficeDocKeys _keys = OfficeDocKeys(
  docKey: 'dk-secret',
  verifyKey: 'vk-public',
  signKey: 'sk-secret',
);

void main() {
  group('OfficeEvent.parse', () {
    test('reads every event from a map and from a JSON string', () {
      final List<Object?> raws = <Object?>[
        _event('ready', <String, Object?>{
          'version': 1,
          'app': 'chuk-office',
          'route': '/',
        }),
        jsonEncode(
          _event('title', <String, Object?>{
            'docId': 'd1',
            'title': 'Brief',
            'app': 'docs',
          }),
        ),
        _event('dirty', <String, Object?>{'docId': 'd1', 'dirty': true}),
        _event('shareRequested', <String, Object?>{
          'docId': 'd1',
          'title': 'Brief',
          'url': 'https://office.chuk.chat/d/d1#k=abc',
        }),
        _event('route', <String, Object?>{'path': '/d/d1', 'docId': 'd1'}),
        _event('theme', <String, Object?>{'theme': 'dark', 'dark': true}),
        <String, Object?>{'v': 1, 'type': 'result', 'id': 'c1', 'ok': true},
      ];
      final List<OfficeEvent?> events = raws.map(OfficeEvent.parse).toList();
      expect(events[0], isA<OfficeReady>());
      expect((events[0] as OfficeReady).route, '/');
      final OfficeTitleChanged title = events[1] as OfficeTitleChanged;
      expect(title.title, 'Brief');
      expect(title.app, OfficeApp.docs);
      expect((events[2] as OfficeDirtyChanged).dirty, isTrue);
      final OfficeShareRequested share = events[3] as OfficeShareRequested;
      expect(share.url, contains('#k='));
      final OfficeRouteChanged route = events[4] as OfficeRouteChanged;
      expect(route.docId, 'd1');
      expect(route.isHome, isFalse);
      expect((events[5] as OfficeThemeChanged).dark, isTrue);
      expect((events[6] as OfficeResult).ok, isTrue);
    });

    test('route without a document is the home page', () {
      final OfficeRouteChanged route = OfficeEvent.parse(
        _event('route', <String, Object?>{'path': '/', 'docId': null}),
      ) as OfficeRouteChanged;
      expect(route.docId, isNull);
      expect(route.isHome, isTrue);
    });

    test('drops anything that is not a valid version-1 event', () {
      expect(OfficeEvent.parse(null), isNull);
      expect(OfficeEvent.parse('not json'), isNull);
      expect(OfficeEvent.parse(<String, Object?>{}), isNull);
      expect(
        OfficeEvent.parse(<String, Object?>{
          'v': 2,
          'type': 'event',
          'name': 'ready',
          'data': <String, Object?>{'version': 2, 'app': 'chuk-office'},
        }),
        isNull,
      );
      expect(OfficeEvent.parse(_event('unknown', <String, Object?>{})), isNull);
      expect(
        OfficeEvent.parse(_event('ready', <String, Object?>{'version': 1})),
        isNull,
        reason: 'ready must name the app',
      );
      expect(
        OfficeEvent.parse(_event('dirty', <String, Object?>{'docId': 'd1'})),
        isNull,
      );
      expect(
        OfficeEvent.parse(
          _event('title', <String, Object?>{'docId': 1, 'title': 'x'}),
        ),
        isNull,
      );
    });
  });

  group('OfficeCommand', () {
    test('openDocument carries the keys in the protocol shape', () {
      final OfficeCommand cmd = OfficeCommand.openDocument(
        docId: 'd1',
        app: OfficeApp.sheets,
        keys: _keys,
        title: 'Budget',
        id: 'c7',
      );
      expect(cmd.toJson(), <String, Object?>{
        'v': 1,
        'type': 'command',
        'id': 'c7',
        'name': 'openDocument',
        'data': <String, Object?>{
          'docId': 'd1',
          'app': 'sheets',
          'title': 'Budget',
          'keys': <String, Object?>{
            'docKey': 'dk-secret',
            'signKey': 'sk-secret',
            'verifyKey': 'vk-public',
          },
        },
      });
    });

    test('view-only keys have no signKey', () {
      const OfficeDocKeys view = OfficeDocKeys(docKey: 'a', verifyKey: 'b');
      expect(view.canWrite, isFalse);
      expect(view.toJson().containsKey('signKey'), isFalse);
      expect(OfficeDocKeys.fromJson(view.toJson()), view);
      expect(OfficeDocKeys.fromJson(<String, Object?>{'docKey': 'a'}), isNull);
    });

    test('setTheme, setUser and navigate', () {
      expect(OfficeCommand.setTheme(theme: 'dark').toJson()['data'], {
        'theme': 'dark',
      });
      expect(
        OfficeCommand.setUser(
          userId: 'u1',
          name: 'Ana',
          color: '#2563eb',
        ).toJson()['data'],
        {'id': 'u1', 'name': 'Ana', 'color': '#2563eb'},
      );
      expect(OfficeCommand.navigate('/settings').toJson()['data'], {
        'path': '/settings',
      });
      expect(() => OfficeCommand.navigate('settings'), throwsArgumentError);
    });

    test('the receive script embeds the JSON as one string literal', () {
      final OfficeCommand cmd = OfficeCommand.setUser(
        userId: 'u1',
        name: '"); alert(1); ("',
      );
      final String script = cmd.toReceiveScript();
      expect(script, contains('window.chukOffice'));
      final RegExpMatch? m = RegExp(r'b\.receive\((".*")\);return true')
          .firstMatch(script);
      expect(m, isNotNull);
      final String literal = m?.group(1) ?? '';
      // The literal is a JSON string whose content is the command JSON.
      final Object? decoded = jsonDecode(jsonDecode(literal) as String);
      expect((decoded as Map)['data'], {
        'id': 'u1',
        'name': '"); alert(1); ("',
      });
    });

    test('toString never prints keys or links', () {
      final OfficeCommand cmd = OfficeCommand.openDocument(
        docId: 'd1',
        app: OfficeApp.docs,
        keys: _keys,
      );
      expect('$cmd', isNot(contains('secret')));
      expect('$_keys', isNot(contains('secret')));
      const OfficeShareRequested share = OfficeShareRequested(
        docId: 'd1',
        title: 't',
        url: 'https://x/d/d1#k=secret',
      );
      expect('$share', isNot(contains('secret')));
    });
  });

  test('probe answer, also double-encoded', () {
    const String inner = '{"version":1,"route":"/d/x"}';
    expect(parseOfficeProbe(inner)?.route, '/d/x');
    expect(parseOfficeProbe(jsonEncode(inner))?.version, 1);
    expect(parseOfficeProbe('null'), isNull);
    expect(parseOfficeProbe(null), isNull);
  });

  test('editor for a file name', () {
    expect(OfficeApp.forFileName('Brief.DOCX'), OfficeApp.docs);
    expect(OfficeApp.forFileName('a.xlsx'), OfficeApp.sheets);
    expect(OfficeApp.forFileName('talk.pptx'), OfficeApp.slides);
    expect(OfficeApp.forFileName('photo.png'), isNull);
    expect(OfficeApp.forFileName('README'), isNull);
  });
}
