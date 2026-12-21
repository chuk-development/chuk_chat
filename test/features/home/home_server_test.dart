import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/html/artifact_local_server.dart';
import 'package:chuk_chat/features/home/render/home_channel.dart';

/// docs/HOME_HTML.md §4: the Home routes of the loopback server. Only the
/// wrapper (same origin, knows the token) reaches the channel.
void main() {
  late ArtifactLocalServer server;
  late HomeChannel channel;
  late List<Map<String, dynamic>> got;
  late Uri doc;

  setUp(() async {
    server = await ArtifactLocalServer.start(
      readAsset: (_) async => Uint8List(0),
    );
    got = [];
    channel = HomeChannel(
      page: () => '<p id="mark">page</p>',
      onMessage: got.add,
      pollWait: const Duration(milliseconds: 100),
    );
    doc = server.registerHome(channel, background: '#101010');
  });

  tearDown(() => server.close());

  Future<(int, String, HttpHeaders)> call(
    Uri url, {
    String method = 'GET',
    String? body,
    String? origin,
  }) async {
    final HttpClient client = HttpClient();
    try {
      final HttpClientRequest req = await client.openUrl(method, url);
      if (origin != null) req.headers.set('Origin', origin);
      if (body != null) req.write(body);
      final HttpClientResponse res = await req.close();
      return (res.statusCode, await utf8.decodeStream(res), res.headers);
    } finally {
      client.close(force: true);
    }
  }

  Uri verb(String v) =>
      doc.replace(pathSegments: [...doc.pathSegments.take(3), v]);

  test(
    'the wrapper: theme background, channel-only CSP, page in srcdoc',
    () async {
      final (int code, String body, HttpHeaders headers) = await call(doc);
      expect(code, 200);
      expect(body, contains('background:#101010'));
      expect(body, contains('mark'));
      final String csp = headers.value('content-security-policy')!;
      expect(csp, contains('connect-src ${verb('').toString()}'));
      expect(csp, contains("frame-ancestors 'none'"));
    },
  );

  test('page and events', () async {
    final (int code, String body, _) = await call(verb('page'));
    expect(code, 200);
    expect(body, contains("connect-src 'none'"));
    channel.pushStates({
      'a': {'n': 1},
    });
    final (int c2, String events, _) = await call(
      verb('events').replace(queryParameters: {'since': '0'}),
    );
    expect(c2, 200);
    expect(jsonDecode(events), [
      {
        't': 'state',
        'states': {
          'a': {'n': 1},
        },
        'seq': 1,
      },
    ]);
  });

  test('a message needs the server origin', () async {
    final String origin = 'http://127.0.0.1:${server.port}';
    final String msg = jsonEncode({'t': 'ask', 'prompt': 'hello'});
    expect((await call(verb('msg'), method: 'POST', body: msg)).$1, 404);
    expect(
      (await call(verb('msg'), method: 'POST', body: msg, origin: 'null')).$1,
      404,
    );
    expect(got, isEmpty);
    expect(
      (await call(verb('msg'), method: 'POST', body: msg, origin: origin)).$1,
      204,
    );
    expect(got.single['prompt'], 'hello');
  });

  test('a wrong token or an unregistered page is 404', () async {
    final Uri wrong = doc.replace(
      pathSegments: ['x' * 43, ...doc.pathSegments.skip(1)],
    );
    expect((await call(wrong)).$1, 404);
    server.unregister(doc);
    expect((await call(doc)).$1, 404);
    expect(channel.isClosed, isTrue);
  });
}
