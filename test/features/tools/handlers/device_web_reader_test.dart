import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chuk_chat/features/tools/handlers/device_web_reader.dart';
import 'package:chuk_chat/features/tools/handlers/web_tools.dart';
import 'package:chuk_chat/features/tools/handlers/keyless_web_search.dart';
import 'package:chuk_chat/features/tools/parsing/untrusted_content.dart';

void main() {
  const page = 'https://example.org/article';
  final requests = <http.Request>[];
  Future<DevicePage?> read(
    http.Response reply, {
    String url = page,
    int limit = 8000,
    bool on = true,
  }) => readDevicePage(
    url,
    limit,
    client: MockClient((request) async {
      requests.add(request);
      return reply;
    }),
    lookup: (host) async => [
      host == 'private.test' ? '10.4.0.5' : '93.184.215.14',
    ],
    enabled: () async => on,
  );
  http.Response document(String body) => http.Response.bytes(
    utf8.encode(body),
    200,
    headers: {'content-type': 'text/html; charset=utf-8'},
  );
  setUp(requests.clear);

  test('off by default and does not send anything on this device', () async {
    expect(await read(document('ok'), on: false), isNull);
    expect(await readDevicePage(page, 8000), isNull);
    expect(requests, isEmpty);
  });
  test(
    'search only sends the query and script-only results to the API',
    () async {
      final apiPaths = <String>[];
      final result = await http.runWithClient(
        () => executeWebSearch(
          serverHttpUrl: 'https://api.example',
          serverHeaders: const {'Authorization': 'Bearer unit-test'},
          args: const {'query': 'trees'},
          keylessSearch: noKeylessSearch,
          deviceReader: (url, limit) => read(
            switch (url) {
              page => document('<p>Local trees</p>'),
              '$page/script' => document('<script src="example.js"></script>'),
              _ => http.Response('denied', 429),
            },
            url: url,
            limit: limit,
          ),
        ),
        () => MockClient((req) async {
          apiPaths.add(req.url.path);
          final body = jsonDecode(req.body) as Map;
          if (req.url.path == '/v1/tools/brave/search') {
            expect(body['query'], 'trees');
            return http.Response(
              jsonEncode({
                'results': [
                  for (final suffix in [
                    '',
                    '/script',
                    '/denied',
                    '',
                    '/four',
                    '/five',
                  ])
                    {'title': 'Result', 'url': '$page$suffix'},
                ],
              }),
              200,
            );
          }
          expect(body['url'], '$page/script');
          return http.Response('{"content":"Rendered trees"}', 200);
        }),
      );
      expect(apiPaths, ['/v1/tools/brave/search', '/v1/tools/crawl']);
      expect(requests, hasLength(4));
      expect(
        requests.every((r) => !r.headers.containsKey('Authorization')),
        isTrue,
      );
      expect(result, contains(kUntrustedWebContentNotice));
      expect(result, contains('Local trees'));
      expect(result, contains('Rendered trees'));
      expect(result, contains('HTTP 429'));
    },
  );
  test(
    'local extraction hands off only inert article text and no account headers',
    () async {
      final html =
          '''<html><nav>Menu</nav><main><h1>Schöne Bäume &amp; Pflanzen</h1>
      <style>bad</style><script>window.alert(1)</script><div hidden>private</div>
      <p>${'Lots of words. ' * 20}</p><form>form</form><img src="/image"></main></html>''';
      final result = await executeWebCrawl(
        serverHttpUrl: null,
        serverHeaders: {'Authorization': 'Bearer unit-test'},
        args: {'url': page},
        deviceReader: (url, limit) =>
            read(document(html), url: url, limit: limit),
      );
      expect(
        result,
        startsWith('Content from $page\n$kUntrustedWebContentNotice'),
      );
      expect(result, contains('# Schöne Bäume & Pflanzen\nLots of words.'));
      for (final unwanted in [
        'Menu',
        'bad',
        'alert',
        'private',
        'form',
        'image',
      ]) {
        expect(result, isNot(contains(unwanted)));
      }
      expect(requests.single.url.toString(), page);
      expect(requests.single.headers.containsKey('Authorization'), isFalse);
      expect(requests.single.headers.containsKey('Cookie'), isFalse);
    },
  );
  test('keeps content and download sizes bounded', () async {
    final result = await read(document('<p>abcdefghijk</p>'), limit: 4);
    expect(result?.content, 'abcd');
    expect(result?.truncated, isTrue);
    final tooBig = await read(document('x' * (1024 * 1024 + 1)));
    expect(tooBig?.error, contains('too large'));
  });
  test('script shells and documents can use the server renderer', () async {
    expect(
      await read(
        document('<div id="app"></div><script src="/app.js"></script>'),
      ),
      isNull,
    );
    expect(
      await read(
        http.Response('PDF', 200, headers: {'content-type': 'application/pdf'}),
      ),
      isNull,
    );
    expect(requests.length, 2);
  });
  test(
    'site denials are terminal instead of triggering a paid retry',
    () async {
      for (final code in [401, 403, 429]) {
        final result = await executeWebCrawl(
          serverHttpUrl: null,
          serverHeaders: {},
          args: {'url': page},
          deviceReader: (url, limit) => read(http.Response('denied', code)),
        );
        expect(result, contains('HTTP $code'));
      }
      expect(
        (await read(document('<title>Captcha</title><script></script>')))
            ?.error,
        contains('denied'),
      );
      expect(requests.length, 4);
    },
  );
  test(
    'blocks private DNS, credentials, local ports and every redirect hop',
    () async {
      for (final url in [
        'file:///private',
        'https://foo@example.org/',
        'https://localhost',
        'https://[::1]/',
        'http://192.168.0.1',
        'http://private.test/',
        'http://example.org:8080/',
      ]) {
        expect(
          (await read(document('x'), url: url))?.error,
          isNotNull,
          reason: url,
        );
      }
      expect(requests, isEmpty);
      for (final target in [
        'https://private.test/',
        'http://example.org/',
        'https://127.0.0.1/',
      ]) {
        final reply = await read(
          http.Response('', 302, headers: {'location': target}),
        );
        expect(reply?.error, isNotNull);
      }
      expect(requests.length, 3);
    },
  );
}
