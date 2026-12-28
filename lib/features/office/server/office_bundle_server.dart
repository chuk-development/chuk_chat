// lib/features/office/server/office_bundle_server.dart
//
// Loopback HTTP server that serves the Chuk Office web bundle
// (assets/office/, built by scripts/build_office_bundle.sh) to the WebView,
// on every native platform. Offline: the files come from the app bundle.
//
// Why a server and not file:// or a custom scheme:
//  * The web app uses a browser router (share links carry the key in the
//    `#k=` fragment), so every path must give index.html (SPA fallback).
//  * WASM needs `application/wasm` for compileStreaming; ES modules need a
//    JavaScript type. We set both ourselves on every platform.
//  * IndexedDB and module workers need a real origin.
//
// Rules, like lib/features/artifacts/html/artifact_local_server.dart:
//  * Binds 127.0.0.1 only. Tries kOfficePreferredPort first, so the origin
//    and the page's IndexedDB stay the same between starts; a random port
//    when it is taken.
//  * The Host header must be `127.0.0.1:<port>` (stops DNS rebinding).
//  * GET and HEAD only. Only files of the bundle, by exact path. No `..`.
//  * The server holds no secret: it serves public static files. Keys go
//    to the page only through the bridge (office_host_controller.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:chuk_chat/features/office/office_config.dart';

/// Where the bundle files come from. Injected so tests run without assets.
abstract interface class OfficeAssetSource {
  /// Paths relative to the bundle root, e.g. `index.html`,
  /// `assets/index-abc.js`.
  Future<Set<String>> list();

  Future<Uint8List> read(String path);
}

/// The bundle inside the Flutter assets, under [kOfficeAssetRoot].
class OfficeFlutterAssets implements OfficeAssetSource {
  OfficeFlutterAssets([AssetBundle? bundle]) : _bundle = bundle ?? rootBundle;

  final AssetBundle _bundle;

  /// The placeholder files that keep the asset folders in git.
  static const Set<String> _placeholders = <String>{
    'README.md',
    'assets/README.md',
  };

  @override
  Future<Set<String>> list() async {
    final AssetManifest manifest = await AssetManifest.loadFromAssetBundle(
      _bundle,
    );
    return <String>{
      for (final String key in manifest.listAssets())
        if (key.startsWith(kOfficeAssetRoot))
          key.substring(kOfficeAssetRoot.length),
    }..removeAll(_placeholders);
  }

  @override
  Future<Uint8List> read(String path) async {
    final ByteData data = await _bundle.load('$kOfficeAssetRoot$path');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }
}

/// Content types by file extension. Unknown types are not served.
const Map<String, String> kOfficeMimeTypes = <String, String>{
  'html': 'text/html; charset=utf-8',
  'js': 'text/javascript; charset=utf-8',
  'mjs': 'text/javascript; charset=utf-8',
  'css': 'text/css; charset=utf-8',
  'json': 'application/json; charset=utf-8',
  'map': 'application/json; charset=utf-8',
  'webmanifest': 'application/manifest+json; charset=utf-8',
  'wasm': 'application/wasm',
  'svg': 'image/svg+xml',
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'avif': 'image/avif',
  'ico': 'image/x-icon',
  'woff2': 'font/woff2',
  'woff': 'font/woff',
  'ttf': 'font/ttf',
  'otf': 'font/otf',
  'txt': 'text/plain; charset=utf-8',
  'xml': 'application/xml; charset=utf-8',
  'pdf': 'application/pdf',
  'bin': 'application/octet-stream',
  'data': 'application/octet-stream',
  'typ': 'text/plain; charset=utf-8',
};

/// The content type for [path], or null when the kind is not served.
String? officeMimeType(String path) {
  final int slash = path.lastIndexOf('/');
  final String name = slash < 0 ? path : path.substring(slash + 1);
  final int dot = name.lastIndexOf('.');
  if (dot <= 0) return null;
  return kOfficeMimeTypes[name.substring(dot + 1).toLowerCase()];
}

/// The Content-Security-Policy of the pages. Scripts only from the bundle
/// (WASM allowed), no plugins, no remote frames. Connections: the bundle,
/// the sync server, and HTTPS/WSS (the AI pane talks to a model URL that
/// the user picks).
String officeCsp({
  String syncUrl = kOfficeSyncUrl,
  String assetBaseUrl = kOfficeAssetBaseUrl,
}) {
  // blob:/data: let the page read back its own exports (fetch of an object
  // URL); they reach nothing outside the page.
  final List<String> connect = <String>[
    "'self'",
    'blob:',
    'data:',
    'https:',
    'wss:',
  ];
  // A plain-HTTP module server (local tests of the on-demand WASM).
  final Uri? assets = Uri.tryParse(assetBaseUrl);
  if (assets != null && assets.isScheme('http') && assets.host.isNotEmpty) {
    connect.add(
      'http://${assets.host}${assets.hasPort ? ':${assets.port}' : ''}',
    );
  }
  // A plain-text sync server (local work): its WebSocket and its HTTP API
  // (`/v1/...`) on the same host. wss/https are covered above.
  final Uri? sync = Uri.tryParse(syncUrl);
  if (sync != null &&
      (sync.isScheme('ws') || sync.isScheme('http')) &&
      sync.host.isNotEmpty) {
    final String hostPort =
        '${sync.host}${sync.hasPort ? ':${sync.port}' : ''}';
    connect
      ..add('ws://$hostPort')
      ..add('http://$hostPort');
  }
  return <String>[
    "default-src 'self'",
    // 'unsafe-eval' (SEC-20, checked 2026-12-23): the Typst compiler (PDF
    // export) has wasm-bindgen imports `new_no_args` / `new_with_args` that
    // call `new Function(...)`. The strings come from the WASM itself (its
    // default access-model and package-registry callbacks such as
    // `return true` and `throw new Error('Dummy AccessModel ...')`), not
    // from documents; without it every PDF export fails. CSP cannot scope
    // eval to one script, so it stays until the docs package passes its own
    // callbacks or runs Typst in a worker (office/INTEGRATION_REQUESTS.md).
    // Scripts still come only from the bundle; no inline script.
    "script-src 'self' 'wasm-unsafe-eval' 'unsafe-eval'",
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data: blob:",
    "font-src 'self' data:",
    "media-src 'self' data: blob:",
    'connect-src ${connect.join(' ')}',
    "worker-src 'self' blob:",
    // blob: only for the print frame (office/app integration/print.ts
    // prints a blob URL); no data: frames (SEC-20).
    "frame-src 'self' blob:",
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'none'",
    "frame-ancestors 'self'",
  ].join('; ');
}

/// Maps a request URL to a bundle file. Returns null for a 404.
/// [files] holds the bundle paths (see [OfficeAssetSource.list]).
@visibleForTesting
String? resolveOfficePath(Uri uri, Set<String> files) {
  final List<String> segments;
  try {
    segments = uri.pathSegments;
  } on FormatException {
    return null;
  }
  for (final String s in segments) {
    if (s == '..' ||
        s == '.' ||
        s.contains('/') ||
        s.contains('\\') ||
        s.contains('\u0000')) {
      return null;
    }
  }
  final List<String> clean = segments
      .where((String s) => s.isNotEmpty)
      .toList();
  final String path = clean.join('/');
  if (path.isEmpty) return files.contains('index.html') ? 'index.html' : null;
  if (files.contains(path)) return officeMimeType(path) == null ? null : path;
  // A route of the browser router ("/d/<id>", "/settings"): the app shell.
  // A missing file with an extension stays a 404, so a broken asset link
  // shows as an error and not as HTML.
  final String last = clean.last;
  final bool looksLikeFile = last.contains('.');
  if (!looksLikeFile && files.contains('index.html')) return 'index.html';
  return null;
}

class OfficeBundleServer {
  OfficeBundleServer._(this._server, this._source, this._files, this.syncUrl) {
    _server.listen(_handle, onError: (Object _) {}, cancelOnError: false);
  }

  static OfficeBundleServer? _shared;
  static Future<OfficeBundleServer>? _starting;

  /// The one server of this app process. Started on first use, kept for
  /// the process lifetime (it is small, and the origin must not change
  /// while a page is open).
  static Future<OfficeBundleServer> shared() {
    final OfficeBundleServer? running = _shared;
    if (running != null && !running._closed) return Future.value(running);
    return _starting ??= start().then(
      (OfficeBundleServer s) {
        _shared = s;
        _starting = null;
        return s;
      },
      onError: (Object e) {
        _starting = null;
        throw e;
      },
    );
  }

  static Future<OfficeBundleServer> start({
    OfficeAssetSource? source,
    int preferredPort = kOfficePreferredPort,
    String syncUrl = kOfficeSyncUrl,
  }) async {
    final OfficeAssetSource assets = source ?? OfficeFlutterAssets();
    final Set<String> files = await assets.list();
    HttpServer server;
    try {
      server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        preferredPort,
        shared: false,
      );
    } on SocketException {
      // Taken (a second instance, another program): a random port. The
      // page then has another origin and starts with an empty IndexedDB.
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (kDebugMode) {
        debugPrint('[office] preferred port busy, using a random port');
      }
    }
    server.idleTimeout = const Duration(seconds: 30);
    server.serverHeader = null;
    server.autoCompress = false;
    return OfficeBundleServer._(server, assets, files, syncUrl);
  }

  final HttpServer _server;
  final OfficeAssetSource _source;
  final Set<String> _files;
  final String syncUrl;
  final Map<String, Uint8List> _cache = <String, Uint8List>{};
  bool _closed = false;

  int get port => _server.port;
  bool get isClosed => _closed;

  /// True when the bundle was built into the app (index.html exists).
  bool get hasBundle => _files.contains('index.html');

  /// Number of files in the bundle (for tests and the debug screen).
  int get fileCount => _files.length;

  String get origin => 'http://127.0.0.1:$port';

  /// The start page.
  Uri get homeUrl => Uri.parse('$origin/');

  /// True when [url] is a page of this server. The navigation guard of the
  /// WebView and the bridge use it: commands with keys go only to our page.
  bool ownsUrl(Uri? url) {
    if (url == null) return false;
    return url.isScheme('http') && url.host == '127.0.0.1' && url.port == port;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _cache.clear();
    if (identical(_shared, this)) _shared = null;
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      await _route(request);
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _route(HttpRequest request) async {
    final String? host = request.headers.value(HttpHeaders.hostHeader);
    if (host != '127.0.0.1:$port') return _notFound(request);
    if (request.method != 'GET' && request.method != 'HEAD') {
      return _notFound(request);
    }
    final String? path = resolveOfficePath(request.uri, _files);
    final String? mime = path == null ? null : officeMimeType(path);
    if (path == null || mime == null) return _notFound(request);
    Uint8List? body = _cache[path];
    if (body == null) {
      try {
        body = await _source.read(path);
      } catch (_) {
        return _notFound(request);
      }
      // Hashed build files never change under one name; index.html is
      // small. Keep both in memory.
      _cache[path] = body;
    }
    final HttpResponse response = request.response;
    response.statusCode = HttpStatus.ok;
    response.headers.set(HttpHeaders.contentTypeHeader, mime);
    response.headers.set('X-Content-Type-Options', 'nosniff');
    response.headers.set('Referrer-Policy', 'no-referrer');
    response.headers.set('Cross-Origin-Opener-Policy', 'same-origin');
    response.headers.set(
      'Permissions-Policy',
      'camera=(), microphone=(), geolocation=(), usb=(), serial=(), '
          'hid=(), payment=()',
    );
    if (path == 'index.html') {
      response.headers.set('Cache-Control', 'no-cache');
      response.headers.set(
        'Content-Security-Policy',
        officeCsp(syncUrl: syncUrl),
      );
    } else if (path.startsWith('assets/')) {
      response.headers.set(
        'Cache-Control',
        'public, max-age=31536000, immutable',
      );
    } else {
      response.headers.set('Cache-Control', 'no-cache');
    }
    response.contentLength = body.length;
    if (request.method == 'GET') response.add(body);
    await response.close();
  }

  Future<void> _notFound(HttpRequest request) async {
    request.response.statusCode = HttpStatus.notFound;
    request.response.headers.contentType = ContentType.text;
    request.response.add(utf8.encode('not found'));
    await request.response.close();
  }
}
