import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chuk_chat/features/artifacts/preview/preview_media_download.dart';
import 'package:chuk_chat/core/files/public_download.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final source = Uri.parse('https://files.test/photo.png');
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
    '60e6kgAAAABJRU5ErkJggg==',
  );
  PreviewMediaDownload download(http.Client client) {
    final service = PreviewMediaDownload(
      client: client,
      lookup: (host) async => [
        host == 'lan.test' ? '10.0.0.1' : '93.184.215.14',
      ],
    );
    addTearDown(service.close);
    return service;
  }

  test('follows checked redirects and verifies actual image bytes', () async {
    final calls = <String>[];
    final service = download(
      MockClient((request) async {
        expect(request.followRedirects, isFalse);
        expect(request.headers['Accept'], 'image/*');
        calls.add(request.url.path);
        if (request.url == source) {
          return http.Response('', 302, headers: {'location': '/media/42'});
        }
        return http.Response.bytes(png, 200);
      }),
    );
    expect(await service.fetch(source, pdf: false), png);
    expect(calls, ['/photo.png', '/media/42']);
  });

  test(
    'rejects private addresses, credentials and insecure redirects',
    () async {
      for (final location in [
        'https://127.0.0.1/report.pdf',
        'https://lan.test/report.pdf',
        'http://files.test/report.pdf',
        'https://user@files.test/report.pdf',
        'file:///report.pdf',
      ]) {
        var visits = 0;
        final service = download(
          MockClient((_) async {
            visits++;
            return http.Response('', 302, headers: {'location': location});
          }),
        );
        await expectLater(
          service.fetch(source, pdf: true),
          throwsA(isA<DownloadFailure>()),
        );
        expect(visits, 1, reason: location);
      }
    },
  );

  test('does not trust an HTML login page claiming to be a PDF', () async {
    final service = download(
      MockClient(
        (_) async => http.Response(
          '<html>Sign in</html>',
          200,
          headers: {'content-type': 'application/pdf'},
        ),
      ),
    );
    await expectLater(
      service.fetch(source, pdf: true),
      throwsA(isA<DownloadFailure>()),
    );
  });

  test('accepts a direct PDF download without a file extension', () async {
    final service = download(
      MockClient((request) async {
        expect(request.headers['Accept'], 'application/pdf');
        return http.Response('%PDF-1.7\n%%EOF', 200);
      }),
    );
    final bytes = await service.fetch(source.resolve('/doc/4'), pdf: true);
    expect(utf8.decode(bytes), startsWith('%PDF-'));
  });

  test('stops an unbounded stream even without content-length', () async {
    var sent = 0;
    final service = download(
      MockClient.streaming((_, _) async {
        Stream<List<int>> data() async* {
          final chunk = List<int>.filled(1024 * 1024, 0);
          while (true) {
            sent++;
            yield chunk;
          }
        }

        return http.StreamedResponse(data(), 200);
      }),
    );
    await expectLater(
      service.fetch(source, pdf: false),
      throwsA(isA<DownloadFailure>()),
    );
    expect(sent, 16);
  });
}
