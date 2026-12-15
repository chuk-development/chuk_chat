import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/html/artifact_local_server.dart';

/// The loopback server behind the artifact WebViews and the browser
/// fallback. The tests that matter are about who can read what.
void main() {
  late ArtifactLocalServer server;
  late List<String> asked;

  Future<Uint8List> fakeAsset(String key) async {
    asked.add(key);
    if (key == 'assets/artifact_libs/three.min.js') {
      return Uint8List.fromList(utf8.encode('var THREE={};'));
    }
    throw Exception('no such asset: $key');
  }

  setUp(() async {
    asked = <String>[];
    server = await ArtifactLocalServer.start(readAsset: fakeAsset);
  });

  tearDown(() async {
    await server.close();
  });

  Future<HttpClientResponse> fetch(
    String path, {
    String method = 'GET',
    String? host,
  }) async {
    final HttpClient client = HttpClient();
    try {
      final HttpClientRequest request = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:${server.port}$path'),
      );
      if (host != null) request.headers.host = host;
      return await request.close();
    } finally {
      client.close(force: true);
    }
  }

  Future<String> body(HttpClientResponse response) =>
      response.transform(utf8.decoder).join();

  test('the token is 256 bits and not reused', () async {
    final ArtifactLocalServer other = await ArtifactLocalServer.start(
      readAsset: fakeAsset,
    );
    addTearDown(other.close);
    expect(server.token.length, 43);
    expect(server.token, isNot(other.token));
  });

  test('serves a page in the wrapper with a strict CSP header', () async {
    final Uri url = server.register('<h1>Hello</h1>');
    final HttpClientResponse response = await fetch(url.path);
    expect(response.statusCode, HttpStatus.ok);
    final String csp = response.headers.value('content-security-policy')!;
    expect(csp, contains("connect-src 'none'"));
    expect(csp, contains("frame-ancestors 'none'"));
    expect(csp, contains(server.libBase));
    expect(response.headers.value('referrer-policy'), 'no-referrer');
    expect(response.headers.value('cache-control'), 'no-store');
    final String html = await body(response);
    expect(html, contains('sandbox="allow-scripts"'));
    expect(html, contains('<h1>Hello</h1>'));
  });

  test('a wrong token, path or method is a 404', () async {
    final Uri url = server.register('<p>x</p>');
    final String id = url.pathSegments.last;
    for (final String path in <String>[
      '/',
      '/nope/doc/$id',
      '/${server.token}',
      '/${server.token}/doc',
      '/${server.token}/doc/unknown',
      '/${server.token}/other/$id',
      '/${server.token}/doc/$id/extra',
      '/${server.token}/lib/..%2F..%2Fpubspec.yaml',
    ]) {
      final HttpClientResponse response = await fetch(path);
      await response.drain<void>();
      expect(response.statusCode, HttpStatus.notFound, reason: path);
    }
    final HttpClientResponse post = await fetch(url.path, method: 'POST');
    await post.drain<void>();
    expect(post.statusCode, HttpStatus.notFound);
  });

  test('a foreign Host header is refused (DNS rebinding)', () async {
    final Uri url = server.register('<p>x</p>');
    final HttpClientResponse response = await fetch(
      url.path,
      host: 'evil.example',
    );
    await response.drain<void>();
    expect(response.statusCode, HttpStatus.notFound);
  });

  test('serves only the shipped libraries, by exact name', () async {
    final HttpClientResponse ok = await fetch(
      '/${server.token}/lib/three.min.js',
    );
    expect(ok.statusCode, HttpStatus.ok);
    expect(ok.headers.contentType?.mimeType, 'text/javascript');
    expect(ok.headers.value('access-control-allow-origin'), '*');
    expect(await body(ok), 'var THREE={};');

    final HttpClientResponse unknown = await fetch(
      '/${server.token}/lib/evil.js',
    );
    await unknown.drain<void>();
    expect(unknown.statusCode, HttpStatus.notFound);
    expect(asked, <String>['assets/artifact_libs/three.min.js']);
  });

  test('an unregistered page is gone', () async {
    final Uri url = server.register('<p>x</p>');
    server.unregister(url);
    final HttpClientResponse response = await fetch(url.path);
    await response.drain<void>();
    expect(response.statusCode, HttpStatus.notFound);
  });

  test('a page with a lifetime expires by itself', () async {
    server.register('<p>x</p>', lifetime: const Duration(milliseconds: 50));
    expect(server.pageCount, 1);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(server.pageCount, 0);
  });

  test('stops itself when the last page is gone', () async {
    final ArtifactLocalServer idle = await ArtifactLocalServer.start(
      readAsset: fakeAsset,
      idleShutdown: const Duration(milliseconds: 50),
    );
    addTearDown(idle.close);
    final Uri url = idle.register('<p>x</p>');
    idle.unregister(url);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(idle.isClosed, isTrue);
    expect(() => idle.register('<p>y</p>'), throwsStateError);
  });

  test('ownsUrl accepts only this origin and token', () {
    final Uri url = server.register('<p>x</p>');
    expect(server.ownsUrl(url), isTrue);
    expect(server.ownsUrl(Uri.parse(server.libBase)), isTrue);
    expect(
      server.ownsUrl(url.replace(pathSegments: <String>['x', 'doc', 'y'])),
      isFalse,
    );
    expect(server.ownsUrl(url.replace(port: server.port + 1)), isFalse);
    expect(server.ownsUrl(url.replace(host: 'localhost')), isFalse);
    expect(server.ownsUrl(url.replace(scheme: 'https')), isFalse);
    expect(server.ownsUrl(null), isFalse);
  });
}
