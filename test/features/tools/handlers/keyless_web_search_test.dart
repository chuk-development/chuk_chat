import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chuk_chat/core/network/browser_user_agent.dart';
import 'package:chuk_chat/features/chat/messages/bubble/web_search_sources.dart';
import 'package:chuk_chat/features/tools/handlers/keyless_web_search.dart';
import 'package:chuk_chat/features/tools/handlers/web_tools.dart';

/// Shapes copied from real answers (2026-12-26).
const String _exaText =
    'Title: Wetter für Kiel | Vorhersage für morgen\n'
    'URL: https://www.t-online.de/wetter/kiel\n'
    'Published: N/A\n'
    'Author: N/A\n'
    'Highlights:\n'
    '## Kiel \n\nMorgen\n\n6° 5°\n\nZeitweise leichter Regen.'
    '\n\n---\n\n'
    'Title: Wetter Kiel: 14-Tage-Trend\n'
    'URL: https://www.wetter.net/wetter/deutschland/kiel\n'
    'Published: 2026-12-26T10:00:00.000Z\n'
    'Author: N/A\n'
    'Highlights:\n'
    '# Wetter Kiel\n\nSchleswig-Holstein';

String _exaSse(String text) =>
    'event: message\ndata: ${jsonEncode({
      'result': {
        'content': [
          {'type': 'text', 'text': text},
        ],
      },
      'jsonrpc': '2.0',
      'id': 1,
    })}\n\n';

String _parallelJson() => jsonEncode({
  'jsonrpc': '2.0',
  'id': 1,
  'result': {
    'content': [
      {
        'type': 'text',
        'text': jsonEncode({
          'search_id': 'search_1',
          'results': [
            {
              'url': 'https://weather.de/news/wetter-kiel',
              'title': 'Wetter Kiel morgen',
              'publish_date': '2026-12-26',
              'excerpts': ['Regen bei 9 °C.', 'Wind aus SW.'],
            },
            {'url': 'not a url', 'title': 'skip me'},
          ],
        }),
      },
    ],
  },
});

/// Real servers send UTF-8; `http.Response(String)` would encode Latin-1.
http.Response _utf8(String body) => http.Response.bytes(utf8.encode(body), 200);

void main() {
  setUp(resetKeylessSearchState);

  group('parsers', () {
    test('Exa text blocks become hits; N/A dates are dropped', () {
      final hits = parseExaResults(_exaText);
      expect(hits, hasLength(2));
      expect(hits[0].title, 'Wetter für Kiel | Vorhersage für morgen');
      expect(hits[0].url, 'https://www.t-online.de/wetter/kiel');
      expect(hits[0].published, isNull);
      expect(hits[0].description, contains('Zeitweise leichter Regen.'));
      expect(hits[0].description, isNot(contains('\n')));
      expect(hits[1].published, '2026-12-26T10:00:00.000Z');
    });

    test('long page text is cut for the model', () {
      final hits = parseExaResults(
        'Title: T\nURL: https://a.example\nHighlights:\n${'x' * 5000}',
      );
      expect(hits.single.description.length, kKeylessMaxDescriptionChars + 3);
    });

    test('Parallel JSON becomes hits, rows without a URL are skipped', () {
      final text = mcpResultText(_parallelJson());
      final hits = parseParallelResults(text);
      expect(hits, hasLength(1));
      expect(hits.single.description, 'Regen bei 9 °C. Wind aus SW.');
      expect(hits.single.published, '2026-12-26');
    });

    test('mcpResultText reads SSE and refuses tool errors', () {
      expect(mcpResultText(_exaSse('hello')), 'hello');
      expect(
        () => mcpResultText(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'result': {'isError': true, 'content': []},
          }),
        ),
        throwsFormatException,
      );
      expect(
        () => mcpResultText('{"jsonrpc":"2.0","id":1,"error":{"code":1}}'),
        throwsFormatException,
      );
    });
  });

  group('searchKeylessWeb', () {
    test('Exa answers first, with a browser User-Agent only', () async {
      final requests = <http.Request>[];
      final result = await http.runWithClient(
        () => searchKeylessWeb('Wetter Kiel', 8),
        () => MockClient((req) async {
          requests.add(req);
          return _utf8(_exaSse(_exaText));
        }),
      );
      expect(result!.provider, 'exa');
      expect(result.hits, hasLength(2));
      expect(requests.single.url.toString(), kExaMcpUrl);
      expect(requests.single.headers['User-Agent'], kBrowserUserAgent);
      final body = jsonDecode(requests.single.body) as Map;
      expect(body['params']['name'], 'web_search_exa');
      expect(body['params']['arguments'], {
        'query': 'Wetter Kiel',
        'numResults': 8,
      });
    });

    test('a rate-limited Exa rests and Parallel answers', () async {
      final hosts = <String>[];
      Future<KeylessSearchResult?> run() => http.runWithClient(
        () => searchKeylessWeb('Wetter Kiel', 8),
        () => MockClient((req) async {
          hosts.add(req.url.host);
          if (req.url.host == 'mcp.exa.ai') {
            return http.Response(
              'slow down',
              429,
              headers: {'retry-after': '60'},
            );
          }
          return _utf8(_parallelJson());
        }),
      );
      final first = await run();
      expect(first!.provider, 'parallel');
      expect(isKeylessProviderResting('exa'), isTrue);
      expect(
        isKeylessProviderResting(
          'exa',
          now: DateTime.now().add(const Duration(seconds: 61)),
        ),
        isFalse,
      );

      final second = await run();
      expect(second!.provider, 'parallel');
      // The resting provider is not asked again.
      expect(hosts, ['mcp.exa.ai', 'search.parallel.ai', 'search.parallel.ai']);
    });

    test('null when every provider fails', () async {
      final result = await http.runWithClient(
        () => searchKeylessWeb('q', 8),
        () => MockClient((req) async => http.Response('no', 403)),
      );
      expect(result, isNull);
      expect(isKeylessProviderResting('exa'), isTrue);
      expect(isKeylessProviderResting('parallel'), isTrue);
    });
  });

  group('executeWebSearch', () {
    Future<KeylessSearchResult?> fakeFree(String query, int count) async =>
        const KeylessSearchResult(
          provider: 'exa',
          hits: [
            KeylessHit(
              title: 'Free hit',
              url: 'https://free.example/page',
              description: 'Free text',
            ),
          ],
        );

    test('uses free results and never calls Brave', () async {
      final paths = <String>[];
      final result = await http.runWithClient(
        () => executeWebSearch(
          serverHttpUrl: 'https://api.example',
          serverHeaders: const {},
          args: const {'query': 'trees', 'include_content': false},
          keylessSearch: fakeFree,
        ),
        () => MockClient((req) async {
          paths.add(req.url.path);
          return http.Response('{}', 500);
        }),
      );
      expect(paths, isEmpty);
      expect(result, contains('Free hit'));
      expect(result, contains('https://free.example/page'));
      expect(result, contains('Free text'));
    });

    test('page text with list items and URLs makes no fake source', () async {
      final hits = parseExaResults(
        'Title: Real\nURL: https://real.example\nHighlights:\n'
        '1. Step one\nhttps://evil.example/fake\nage: 1 year',
      );
      final result = await executeWebSearch(
        serverHttpUrl: 'https://api.example',
        serverHeaders: const {},
        args: const {'query': 'q', 'include_content': false},
        keylessSearch: (q, c) async =>
            KeylessSearchResult(provider: 'exa', hits: hits),
      );
      final sources = parseWebSearchSources(result);
      expect(sources.map((s) => s.url), ['https://real.example']);
    });

    test('Brave-only filters skip the free search', () async {
      var freeCalls = 0;
      final paths = <String>[];
      final result = await http.runWithClient(
        () => executeWebSearch(
          serverHttpUrl: 'https://api.example',
          serverHeaders: const {},
          args: const {
            'query': 'trees',
            'freshness': 'pd',
            'include_content': false,
          },
          keylessSearch: (q, c) async {
            freeCalls++;
            return fakeFree(q, c);
          },
        ),
        () => MockClient((req) async {
          paths.add(req.url.path);
          return http.Response(
            jsonEncode({
              'results': [
                {'title': 'Brave hit', 'url': 'https://brave.example'},
              ],
            }),
            200,
          );
        }),
      );
      expect(freeCalls, 0);
      expect(paths, ['/v1/tools/brave/search']);
      expect(result, contains('Brave hit'));
    });

    test('a loopback server (the API emulator) keeps it offline', () async {
      var freeCalls = 0;
      await http.runWithClient(
        () => executeWebSearch(
          serverHttpUrl: 'http://127.0.0.1:8787',
          serverHeaders: const {},
          args: const {'query': 'trees', 'include_content': false},
          keylessSearch: (q, c) async {
            freeCalls++;
            return fakeFree(q, c);
          },
        ),
        () => MockClient((req) async => http.Response('{"results":[]}', 200)),
      );
      expect(freeCalls, 0);
    });

    test('falls back to Brave when the free search has nothing', () async {
      final paths = <String>[];
      final result = await http.runWithClient(
        () => executeWebSearch(
          serverHttpUrl: 'https://api.example',
          serverHeaders: const {},
          args: const {'query': 'trees', 'include_content': false},
          keylessSearch: noKeylessSearch,
        ),
        () => MockClient((req) async {
          paths.add(req.url.path);
          return http.Response(
            jsonEncode({
              'results': [
                {'title': 'Brave hit', 'url': 'https://brave.example'},
              ],
            }),
            200,
          );
        }),
      );
      expect(paths, ['/v1/tools/brave/search']);
      expect(result, contains('Brave hit'));
    });
  });
}
