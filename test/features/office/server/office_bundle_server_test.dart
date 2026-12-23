import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/office/server/office_bundle_server.dart';

class _FakeBundle implements OfficeAssetSource {
  _FakeBundle(this.files);

  final Map<String, String> files;
  final List<String> reads = <String>[];

  @override
  Future<Set<String>> list() async => files.keys.toSet();

  @override
  Future<Uint8List> read(String path) async {
    reads.add(path);
    final String? body = files[path];
    if (body == null) throw StateError('no $path');
    return Uint8List.fromList(utf8.encode(body));
  }
}

void main() {
  late OfficeBundleServer server;
  late _FakeBundle bundle;

  setUp(() async {
    bundle = _FakeBundle(<String, String>{
      'index.html': '<!doctype html><div id="root"></div>',
      'favicon.svg': '<svg/>',
      'assets/index-abc.js': 'console.log(1)',
      'assets/index-abc.css': 'body{}',
      'assets/wasm_bg-x.wasm': '\u0000asm',
      'assets/geist.woff2': 'font',
      'assets/notes.exe': 'MZ',
    });
    server = await OfficeBundleServer.start(source: bundle, preferredPort: 0);
  });

  tearDown(() => server.close());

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

  Future<String> body(HttpClientResponse r) => r.transform(utf8.decoder).join();

  test('serves the bundle with the right content types', () async {
    final Map<String, String> want = <String, String>{
      '/': 'text/html; charset=utf-8',
      '/favicon.svg': 'image/svg+xml',
      '/assets/index-abc.js': 'text/javascript; charset=utf-8',
      '/assets/index-abc.css': 'text/css; charset=utf-8',
      '/assets/wasm_bg-x.wasm': 'application/wasm',
      '/assets/geist.woff2': 'font/woff2',
    };
    for (final MapEntry<String, String> e in want.entries) {
      final HttpClientResponse r = await fetch(e.key);
      expect(r.statusCode, HttpStatus.ok, reason: e.key);
      expect(r.headers.value('content-type'), e.value, reason: e.key);
      expect(r.headers.value('x-content-type-options'), 'nosniff');
      await r.drain<void>();
    }
    expect(server.hasBundle, isTrue);
  });

  test('routes of the browser router get index.html with a CSP', () async {
    for (final String path in <String>['/d/abc123', '/settings', '/new/docs']) {
      final HttpClientResponse r = await fetch(path);
      expect(r.statusCode, HttpStatus.ok, reason: path);
      expect(await body(r), contains('id="root"'));
      final String csp = r.headers.value('content-security-policy') ?? '';
      expect(
        csp,
        contains("script-src 'self' 'wasm-unsafe-eval' 'unsafe-eval'"),
      );
      expect(csp, contains("object-src 'none'"));
      expect(r.headers.value('cache-control'), 'no-cache');
    }
  });

  test('hashed assets are cached for good', () async {
    final HttpClientResponse r = await fetch('/assets/index-abc.js');
    expect(r.headers.value('cache-control'), contains('immutable'));
    await r.drain<void>();
  });

  test('a missing file with an extension is a 404, not the shell', () async {
    final HttpClientResponse r = await fetch('/assets/missing.js');
    expect(r.statusCode, HttpStatus.notFound);
    await r.drain<void>();
  });

  // Dot segments are removed when the URL is parsed, so "/a/%2E%2E/x" is
  // "/x". Only names in the bundle list can be read in any case.
  test('unknown file kinds, traversal, other hosts and methods: 404', () async {
    for (final String path in <String>[
      '/assets/notes.exe',
      '/../pubspec.yaml',
      '/assets%2Findex-abc.js',
    ]) {
      final HttpClientResponse r = await fetch(path);
      expect(r.statusCode, HttpStatus.notFound, reason: path);
      await r.drain<void>();
    }
    final HttpClientResponse rebinding = await fetch(
      '/',
      host: 'evil.example:${server.port}',
    );
    expect(rebinding.statusCode, HttpStatus.notFound);
    await rebinding.drain<void>();
    final HttpClientResponse post = await fetch('/', method: 'POST');
    expect(post.statusCode, HttpStatus.notFound);
    await post.drain<void>();
  });

  test('HEAD sends headers only; files are read once', () async {
    final HttpClientResponse head = await fetch('/favicon.svg', method: 'HEAD');
    expect(head.statusCode, HttpStatus.ok);
    expect(await body(head), isEmpty);
    await (await fetch('/favicon.svg')).drain<void>();
    await (await fetch('/favicon.svg')).drain<void>();
    expect(bundle.reads.where((String p) => p == 'favicon.svg').length, 1);
  });

  test('ownsUrl accepts only this origin', () {
    expect(server.ownsUrl(server.homeUrl), isTrue);
    expect(server.ownsUrl(Uri.parse('${server.origin}/d/x#k=1')), isTrue);
    expect(
      server.ownsUrl(Uri.parse('http://localhost:${server.port}/')),
      isFalse,
    );
    expect(
      server.ownsUrl(Uri.parse('https://127.0.0.1:${server.port}/')),
      isFalse,
    );
    expect(server.ownsUrl(Uri.parse('http://127.0.0.1:1/')), isFalse);
    expect(server.ownsUrl(null), isFalse);
  });

  test('without a built bundle there is no index page', () async {
    final OfficeBundleServer empty = await OfficeBundleServer.start(
      source: _FakeBundle(<String, String>{}),
      preferredPort: 0,
    );
    addTearDown(empty.close);
    expect(empty.hasBundle, isFalse);
    expect(resolveOfficePath(Uri.parse('/'), <String>{}), isNull);
    expect(resolveOfficePath(Uri.parse('/d/x'), <String>{}), isNull);
  });

  test('a busy preferred port falls back to a random one', () async {
    final ServerSocket busy = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(busy.close);
    final OfficeBundleServer other = await OfficeBundleServer.start(
      source: bundle,
      preferredPort: busy.port,
    );
    addTearDown(other.close);
    expect(other.port, isNot(busy.port));
  });

  test('the CSP names a plain-text sync server for local work', () {
    expect(
      officeCsp(syncUrl: 'ws://localhost:8787'),
      allOf(contains('ws://localhost:8787'), contains('http://localhost:8787')),
    );
    expect(officeCsp(syncUrl: 'wss://office.chuk.chat'), contains('wss:'));
    expect(officeMimeType('a/b.WASM'), 'application/wasm');
    expect(officeMimeType('noext'), isNull);
  });

  test('the CSP names a plain-HTTP module server (local tests only)', () {
    expect(
      officeCsp(assetBaseUrl: 'http://127.0.0.1:47190/assets/'),
      contains('http://127.0.0.1:47190'),
    );
    final String csp = officeCsp(
      assetBaseUrl: 'https://office.chuk.chat/assets/',
    );
    expect(csp, isNot(contains('http://office')));
    expect(csp, contains('https:'));
  });
}
