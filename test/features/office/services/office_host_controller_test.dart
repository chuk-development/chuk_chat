import 'dart:convert';
import 'dart:ui' show Brightness;

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/services/office_host_controller.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';

/// Records what the host sends; answers the readiness probe.
class FakeOfficePage implements OfficeWebTransport {
  final List<String> scripts = <String>[];
  Object? probeAnswer;

  /// The commands the page received, decoded.
  List<Map<String, Object?>> get commands => <Map<String, Object?>>[
    for (final String s in scripts)
      if (RegExp(r'b\.receive\((".*")\);').firstMatch(s) case final m?)
        (jsonDecode(jsonDecode(m.group(1) ?? '""') as String) as Map)
            .cast<String, Object?>(),
  ];

  List<String> get names => <String>[
    for (final Map<String, Object?> c in commands) c['name'] as String,
  ];

  @override
  Future<Object?> evaluate(String script) async {
    scripts.add(script);
    if (script == kOfficeProbeScript) return probeAnswer;
    return null;
  }
}

String event(String name, Map<String, Object?> data) => jsonEncode(
  <String, Object?>{'v': 1, 'type': 'event', 'name': name, 'data': data},
);

String readyEvent([String route = '/']) => event('ready', <String, Object?>{
  'version': 1,
  'app': 'chuk-office',
  'route': route,
});

const OfficeDocumentRef doc = OfficeDocumentRef(
  docId: 'd1',
  app: OfficeApp.docs,
  keys: OfficeDocKeys(docKey: 'dk', verifyKey: 'vk', signKey: 'sk'),
  title: 'Brief',
);

void main() {
  test('commands wait for ready, then go out in order', () async {
    final FakeOfficePage page = FakeOfficePage();
    final OfficeHostController c = OfficeHostController(
      index: OfficeDocumentIndex(userId: null),
    );
    c.attach(page);
    c.setUser(OfficeUser.forId('u1', name: 'Ana'));
    c.setTheme('dark');
    await c.openDocument(doc);
    expect(page.scripts, isEmpty);

    c.handleMessage(readyEvent());
    await Future<void>.delayed(Duration.zero);
    expect(page.names, <String>[
      'setUser',
      'setTheme',
      'setChrome',
      'openDocument',
    ]);
    final Map<String, Object?> open = page.commands.last;
    expect((open['data'] as Map)['keys'], <String, Object?>{
      'docKey': 'dk',
      'signKey': 'sk',
      'verifyKey': 'vk',
    });
    expect(c.isReady, isTrue);

    // After ready a change goes out at once; the same value does not.
    c.setTheme('dark');
    c.setTheme('light');
    await Future<void>.delayed(Duration.zero);
    expect(page.names.last, 'setTheme');
    expect(page.names.where((String n) => n == 'setTheme').length, 2);
  });

  test('title, dirty and route follow the page', () {
    final OfficeHostController c = OfficeHostController();
    int changes = 0;
    c.addListener(() => changes++);
    c.attach(FakeOfficePage());
    c.handleMessage(readyEvent());
    c.handleMessage(
      event('route', <String, Object?>{'path': '/d/d1', 'docId': 'd1'}),
    );
    c.handleMessage(
      event('title', <String, Object?>{
        'docId': 'd1',
        'title': 'Brief an Anna',
        'app': 'docs',
      }),
    );
    c.handleMessage(
      event('dirty', <String, Object?>{'docId': 'd1', 'dirty': true}),
    );
    expect(c.title, 'Brief an Anna');
    expect(c.isDirty, isTrue);
    expect(c.canGoBackInPage, isTrue);
    // A dirty flag for another document does not count.
    c.handleMessage(
      event('dirty', <String, Object?>{'docId': 'x', 'dirty': false}),
    );
    expect(c.isDirty, isTrue);

    c.handleMessage(
      event('route', <String, Object?>{'path': '/', 'docId': null}),
    );
    expect(c.title, isNull);
    expect(c.isDirty, isFalse);
    expect(c.canGoBackInPage, isFalse);
    expect(changes, greaterThan(3));
  });

  test('share requests reach the callback; garbage is ignored', () {
    final List<OfficeShareRequested> shares = <OfficeShareRequested>[];
    final OfficeHostController c = OfficeHostController(
      onShareRequested: shares.add,
    );
    c.handleMessage('{"broken');
    c.handleMessage(<String, Object?>{'v': 1, 'type': 'event'});
    c.handleMessage(
      event('shareRequested', <String, Object?>{
        'docId': 'd1',
        'title': 'Brief',
        'url': 'https://office.chuk.chat/d/d1#k=x',
      }),
    );
    expect(shares, hasLength(1));
    expect(shares.single.url, endsWith('#k=x'));
  });

  test('a ready sent before the host listened is found by the probe', () async {
    final FakeOfficePage page = FakeOfficePage()
      ..probeAnswer = '{"version":1,"route":"/"}';
    final OfficeHostController c = OfficeHostController();
    c.attach(page);
    c.setUser(OfficeUser.forId('u1'));
    await c.pageLoaded();
    expect(c.isReady, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(page.names, <String>['setUser', 'setChrome']);
  });

  test('access token goes out on ready and on each change', () async {
    final FakeOfficePage page = FakeOfficePage();
    final OfficeHostController c = OfficeHostController()..attach(page);
    c.setAccessToken('tok-1');
    expect(page.scripts, isEmpty);
    c.handleMessage(readyEvent());
    c.setAccessToken('tok-1');
    c.setAccessToken(null);
    await Future<void>.delayed(Duration.zero);
    final List<Object?> tokens = <Object?>[
      for (final Map<String, Object?> cmd in page.commands)
        if (cmd['name'] == 'setAccessToken') (cmd['data'] as Map)['token'],
    ];
    expect(tokens, <Object?>['tok-1', null]);
    expect('${OfficeCommand.setAccessToken('tok-1')}', isNot(contains('tok')));
  });

  test('back inside the page runs history.back', () async {
    final FakeOfficePage page = FakeOfficePage();
    final OfficeHostController c = OfficeHostController()..attach(page);
    await c.goBackInPage();
    expect(page.scripts.single, 'history.back()');
  });

  test('a reload (attach) waits for a new ready', () async {
    final FakeOfficePage first = FakeOfficePage();
    final OfficeHostController c = OfficeHostController()..attach(first);
    c.handleMessage(readyEvent());
    final FakeOfficePage second = FakeOfficePage();
    c.attach(second);
    expect(c.isReady, isFalse);
    c.setTheme('dark');
    expect(second.scripts, isEmpty);
    c.handleMessage(readyEvent());
    await Future<void>.delayed(Duration.zero);
    expect(second.names, <String>['setTheme', 'setChrome']);
  });

  test('user colour and theme mapping', () {
    expect(officeColorForId('u1'), officeColorForId('u1'));
    expect(kOfficeUserColors, contains(officeColorForId('another')));
    expect(OfficeUser.forId('u1', name: '  ').name, 'Ich');
    expect(officeThemeFor(Brightness.dark), 'dark');
    expect(officeThemeFor(Brightness.light), 'light');
    expect(officeThemeFor(Brightness.light, highContrast: true), 'kontrast');
  });
}
