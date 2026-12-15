// web_crawl reads a long page in parts (CHAT-298): one call returns one part
// and tells the model the offset of the next one.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chuk_chat/features/chat/prompt_cache/prompt_context.dart';
import 'package:chuk_chat/features/tools/handlers/device_web_reader.dart';
import 'package:chuk_chat/features/tools/handlers/web_tools.dart';

void main() {
  const page = 'https://example.org/docs/page';

  test('a part that is not the last names the next offset', () {
    final out = formatWebCrawlResult(
      url: page,
      content: 'x' * 10,
      truncated: true,
      offset: 0,
      totalChars: 25,
      nextOffset: 10,
    );
    expect(
      out,
      endsWith(
        '[Part: characters 0-10 of 25. More text follows. To read it, call '
        'web_crawl again with the same url and offset: 10.]',
      ),
    );
  });

  test('the last part says the page ends', () {
    final out = formatWebCrawlResult(
      url: page,
      content: 'x' * 5,
      truncated: false,
      offset: 20,
      totalChars: 25,
    );
    expect(out, endsWith('[Part: characters 20-25 of 25. End of page.]'));
  });

  test('the server gets the offset and its paging reaches the model', () async {
    final bodies = <Map>[];
    final out = await http.runWithClient(
      () => executeWebCrawl(
        serverHttpUrl: 'https://api.example',
        serverHeaders: const {},
        args: const {'url': page, 'offset': 8000},
        deviceReader: (url, limit) async => null,
      ),
      () => MockClient((req) async {
        bodies.add(jsonDecode(req.body) as Map);
        return http.Response(
          jsonEncode({
            'content': 'second part',
            'truncated': true,
            'offset': 8000,
            'total_chars': 20000,
            'next_offset': 16000,
          }),
          200,
        );
      }),
    );
    expect(bodies.single['offset'], 8000);
    expect(bodies.single['max_chars'], webCrawlPartChars(page));
    expect(out, contains('second part'));
    expect(out, contains('offset: 16000.]'));
  });

  test('an old server without paging keeps the plain note', () async {
    final out = await http.runWithClient(
      () => executeWebCrawl(
        serverHttpUrl: 'https://api.example',
        serverHeaders: const {},
        args: const {'url': page},
        deviceReader: (url, limit) async => null,
      ),
      () => MockClient(
        (req) async =>
            http.Response('{"content":"first","truncated":true}', 200),
      ),
    );
    expect(out, endsWith('[Content truncated]'));
  });

  test('the device reader is cut to the asked part', () async {
    final text = List.generate(30, (i) => 'line $i').join('\n');
    final asked = <int>[];
    Future<DevicePage?> reader(String url, int limit) async {
      asked.add(limit);
      final cut = text.length > limit ? limit : text.length;
      return (
        content: text.substring(0, cut),
        truncated: text.length > limit,
        error: null,
      );
    }

    final out = await executeWebCrawl(
      serverHttpUrl: null,
      serverHeaders: const {},
      args: const {'url': page, 'offset': 10},
      deviceReader: reader,
    );
    expect(asked.single, 10 + webCrawlPartChars(page));
    expect(out, contains(text.substring(10)));
    expect(out, endsWith('End of page.]'));
  });

  test('device extraction keeps headings, list items and links', () async {
    const html =
        '<main><h2>Downloads</h2><ul><li><a href="/dl/app.deb">Linux deb</a>'
        '</li><li><a href="javascript:x()">Run</a></li></ul>'
        '<p>${'Enough words here. '}</p></main>';
    final result = await readDevicePage(
      page,
      8000,
      client: MockClient(
        (req) async => http.Response.bytes(
          utf8.encode(html),
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        ),
      ),
      lookup: (host) async => ['93.184.215.14'],
      enabled: () async => true,
    );
    final content = result!.content;
    expect(content, contains('## Downloads'));
    expect(content, contains('- [Linux deb](https://example.org/dl/app.deb)'));
    expect(content, contains('- Run'));
    expect(content, isNot(contains('javascript')));
  });

  test("a full part fits the model's tool result cap uncut", () {
    const url = 'https://example.org/a/very/long/path?with=query&and=more';
    final size = webCrawlPartChars(url);
    final out = formatWebCrawlResult(
      url: url,
      content: 'x' * size,
      truncated: true,
      offset: 120000,
      totalChars: 480000,
      nextOffset: 120000 + size,
    );
    expect(capToolResultForModel(out), same(out));
    expect(size, greaterThan(4500));
  });
}
