// lib/features/artifacts/html/artifact_local_server.dart
//
// Loopback server that serves HTML artifacts to the native WebViews and, as
// the fallback, to the system browser. It also serves the shipped JavaScript
// libraries (three.js, Chart.js, D3), so artifact pages work offline and
// make no third-party request.
//
// Built like lib/features/agents/browser/vnc_local_server.dart:
//
//  * Binds 127.0.0.1 on a random port.
//  * Every path starts with a token of 256 random bits (Random.secure),
//    compared in constant time. A wrong token, a wrong path or a wrong
//    method all get the same 404.
//  * The Host header must be `127.0.0.1:<port>`. This stops DNS rebinding:
//    a web page that points its own host name at 127.0.0.1 still sends its
//    own name in Host.
//  * Only the files in kArtifactLibraries can be read, by exact name.
//  * Each artifact page has its own random id. A view removes its page
//    when it closes; a page opened in the browser expires after a time limit.
//  * The server stops itself when no page is left for a short while.
//
// Why not a `file://` temp file: a file page cannot get a CSP header, its
// rules change per browser, and the file stays on the disk.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import 'package:chuk_chat/features/artifacts/preview/artifact_libs.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_wrapper.dart';
import 'package:chuk_chat/features/home/render/home_channel.dart';
import 'package:chuk_chat/features/home/render/home_page_html.dart';

/// Reads one app asset. Injected so tests can run without a bundle.
typedef ArtifactAssetReader = Future<Uint8List> Function(String assetKey);

Future<Uint8List> _bundleAsset(String assetKey) async {
  final ByteData data = await rootBundle.load(assetKey);
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

class _Page {
  _Page(this.body, this.expiry);
  final Uint8List body;
  final Timer? expiry;
}

class ArtifactLocalServer {
  ArtifactLocalServer._(this._server, this._token, this._readAsset, this._idle)
    : _random = Random.secure() {
    _server.listen(_handle, onError: (Object _) {}, cancelOnError: false);
  }

  /// How long a page opened in the system browser stays reachable.
  static const Duration browserPageLifetime = Duration(minutes: 30);

  static ArtifactLocalServer? _shared;
  static Future<ArtifactLocalServer>? _starting;

  /// The one server of this app process. Started on first use.
  static Future<ArtifactLocalServer> shared() {
    final ArtifactLocalServer? running = _shared;
    if (running != null && !running._closed) return Future.value(running);
    return _starting ??= start().then(
      (ArtifactLocalServer s) {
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

  /// Starts a server. [idleShutdown] is the wait before the server stops
  /// once its last page is gone.
  static Future<ArtifactLocalServer> start({
    ArtifactAssetReader? readAsset,
    Random? random,
    Duration idleShutdown = const Duration(minutes: 2),
  }) async {
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
      shared: false,
    );
    server.idleTimeout = const Duration(seconds: 30);
    // No `Server: Dart/x.y (dart:io)` banner.
    server.serverHeader = null;
    return ArtifactLocalServer._(
      server,
      _mintToken(random ?? Random.secure(), 32),
      readAsset ?? _bundleAsset,
      idleShutdown,
    );
  }

  static String _mintToken(Random random, int bytes) {
    final Uint8List data = Uint8List(bytes);
    for (int i = 0; i < data.length; i++) {
      data[i] = random.nextInt(256);
    }
    return base64Url.encode(data).replaceAll('=', '');
  }

  final HttpServer _server;
  final String _token;
  final ArtifactAssetReader _readAsset;
  final Duration _idle;
  final Random _random;
  final Map<String, _Page> _pages = <String, _Page>{};
  final Map<String, Uint8List> _libCache = <String, Uint8List>{};

  /// Home pages (docs/HOME_HTML.md §4): each has its own channel.
  final Map<String, HomeChannel> _homes = <String, HomeChannel>{};
  Timer? _idleTimer;
  bool _closed = false;

  int get port => _server.port;

  /// The token, for tests. Never logged and never shown.
  String get token => _token;

  bool get isClosed => _closed;

  /// Number of pages that are reachable now (for tests).
  int get pageCount => _pages.length;

  String get _origin => 'http://127.0.0.1:$port';

  /// URL prefix of the shipped libraries. Ends with a slash.
  String get libBase => '$_origin/$_token/lib/';

  /// Puts [artifactHtml] on the server inside the secure wrapper and returns
  /// the page URL. A [lifetime] makes the page expire by itself (for the
  /// browser fallback); without it the page stays until [unregister].
  Uri register(
    String artifactHtml, {
    Duration? lifetime,
    bool interactive = false,
  }) {
    if (_closed) throw StateError('The artifact server is closed.');
    _idleTimer?.cancel();
    _idleTimer = null;
    final String id = _mintToken(_random, 16);
    final String wrapper = buildArtifactWrapper(
      artifactHtml: artifactHtml,
      libBase: libBase,
      interactive: interactive,
    );
    final Timer? expiry = lifetime == null
        ? null
        : Timer(lifetime, () => unregister(id));
    _pages[id] = _Page(Uint8List.fromList(utf8.encode(wrapper)), expiry);
    return Uri.parse('$_origin/$_token/doc/$id');
  }

  /// Puts a Home page on the server (docs/HOME_HTML.md §4). The wrapper
  /// talks to [channel] only, under `/<token>/home/<id>/`. [background] is
  /// the CSS colour the wrapper shows before the page paints.
  Uri registerHome(HomeChannel channel, {required String background}) {
    if (_closed) throw StateError('The artifact server is closed.');
    _idleTimer?.cancel();
    _idleTimer = null;
    final String id = _mintToken(_random, 16);
    _homes[id] = channel;
    _homeBackgrounds[id] = background;
    return Uri.parse('$_origin/$_token/home/$id/doc');
  }

  final Map<String, String> _homeBackgrounds = <String, String>{};

  String _homeBase(String id) => '$_origin/$_token/home/$id/';

  /// Removes a page. Accepts the id or the page URL.
  void unregister(Object idOrUrl) {
    String id = idOrUrl is Uri
        ? (idOrUrl.pathSegments.isEmpty ? '' : idOrUrl.pathSegments.last)
        : '$idOrUrl';
    if (idOrUrl is Uri &&
        idOrUrl.pathSegments.length == 4 &&
        idOrUrl.pathSegments[1] == 'home') {
      id = idOrUrl.pathSegments[2];
    }
    _homes.remove(id)?.close();
    _homeBackgrounds.remove(id);
    final _Page? page = _pages.remove(id);
    page?.expiry?.cancel();
    if (_pages.isEmpty && _homes.isEmpty && !_closed) {
      _idleTimer?.cancel();
      _idleTimer = Timer(_idle, () => unawaited(close()));
    }
  }

  /// True when [url] is a page or library of this server (same origin and
  /// token). Used by the WebView navigation guards.
  bool ownsUrl(Uri? url) {
    if (url == null) return false;
    if (!url.isScheme('http') || url.host != '127.0.0.1' || url.port != port) {
      return false;
    }
    final List<String> segments = url.pathSegments;
    return segments.isNotEmpty && _tokensMatch(segments.first, _token);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _idleTimer?.cancel();
    for (final _Page page in _pages.values) {
      page.expiry?.cancel();
    }
    _pages.clear();
    for (final HomeChannel channel in _homes.values) {
      channel.close();
    }
    _homes.clear();
    if (identical(_shared, this)) _shared = null;
    await _server.close(force: true);
  }

  // Equal-length, constant-time comparison.
  static bool _tokensMatch(String a, String b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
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
    final List<String> home = request.uri.pathSegments;
    if (home.length == 4 &&
        home[1] == 'home' &&
        _tokensMatch(home.first, _token)) {
      return _routeHome(request, home[2], home[3]);
    }
    if (request.method != 'GET' && request.method != 'HEAD') {
      return _notFound(request);
    }
    final List<String> segments = request.uri.pathSegments;
    if (segments.length != 3 || !_tokensMatch(segments.first, _token)) {
      return _notFound(request);
    }
    switch (segments[1]) {
      case 'doc':
        return _serveDoc(request, segments[2]);
      case 'lib':
        return _serveLib(request, segments[2]);
    }
    return _notFound(request);
  }

  void _commonHeaders(HttpResponse response) {
    response.headers.set('Cache-Control', 'no-store');
    response.headers.set('X-Content-Type-Options', 'nosniff');
    // The token is in every URL; it must not leave with a navigation.
    response.headers.set('Referrer-Policy', 'no-referrer');
  }

  Future<void> _serveDoc(HttpRequest request, String id) async {
    final _Page? page = _pages[id];
    if (page == null) return _notFound(request);
    final HttpResponse response = request.response;
    response.statusCode = HttpStatus.ok;
    response.headers.contentType = ContentType.html;
    _commonHeaders(response);
    response.headers.set(
      'Content-Security-Policy',
      artifactCsp(libSource: libBase, forHeader: true),
    );
    response.headers.set('X-Frame-Options', 'DENY');
    response.headers.set('Cross-Origin-Opener-Policy', 'same-origin');
    response.headers.set(
      'Permissions-Policy',
      'camera=(), microphone=(), geolocation=(), usb=(), serial=(), '
          'hid=(), bluetooth=(), payment=()',
    );
    if (request.method == 'GET') response.add(page.body);
    await response.close();
  }

  Future<void> _serveLib(HttpRequest request, String file) async {
    ArtifactLibrary? lib;
    for (final ArtifactLibrary candidate in kArtifactLibraries) {
      if (candidate.file == file) lib = candidate;
    }
    if (lib == null) return _notFound(request);
    Uint8List? body = _libCache[lib.file];
    if (body == null) {
      try {
        body = await _readAsset(lib.assetKey);
      } catch (_) {
        return _notFound(request);
      }
      _libCache[lib.file] = body;
    }
    final HttpResponse response = request.response;
    response.statusCode = HttpStatus.ok;
    response.headers.contentType = ContentType(
      'text',
      'javascript',
      charset: 'utf-8',
    );
    _commonHeaders(response);
    // The sandboxed artifact frame has an opaque origin ("null"). A page
    // that keeps `crossorigin` on a dynamic loader needs this to run the
    // script. The libraries are public files, so this exposes nothing.
    response.headers.set('Access-Control-Allow-Origin', '*');
    response.headers.set('Cross-Origin-Resource-Policy', 'cross-origin');
    if (request.method == 'GET') response.add(body);
    await response.close();
  }

  Future<void> _routeHome(HttpRequest request, String id, String verb) async {
    final HomeChannel? channel = _homes[id];
    if (channel == null || channel.isClosed) return _notFound(request);
    final HttpResponse response = request.response;
    _commonHeaders(response);
    switch ((request.method, verb)) {
      case ('GET', 'doc'):
        response.statusCode = HttpStatus.ok;
        response.headers.contentType = ContentType.html;
        final String base = _homeBase(id);
        response.headers.set(
          'Content-Security-Policy',
          homeWrapperCsp(
            libSource: libBase,
            channelBase: base,
            forHeader: true,
          ),
        );
        response.headers.set('X-Frame-Options', 'DENY');
        response.headers.set('Cross-Origin-Opener-Policy', 'same-origin');
        response.headers.set(
          'Permissions-Policy',
          'camera=(), microphone=(), geolocation=(), usb=(), serial=(), '
              'hid=(), bluetooth=(), payment=()',
        );
        response.add(
          utf8.encode(
            buildHomeWrapper(
              framePage: homeFramePage(channel.page(), libBase: libBase),
              libBase: libBase,
              channelBase: base,
              background: _homeBackgrounds[id] ?? '#ffffff',
            ),
          ),
        );
        return response.close();
      case ('GET', 'page'):
        response.statusCode = HttpStatus.ok;
        // Text, not HTML: the wrapper puts it into a sandboxed srcdoc frame.
        response.headers.contentType = ContentType.text;
        response.add(
          utf8.encode(homeFramePage(channel.page(), libBase: libBase)),
        );
        return response.close();
      case ('GET', 'events'):
        final int since =
            int.tryParse(request.uri.queryParameters['since'] ?? '') ?? 0;
        final List<Map<String, dynamic>> events = await channel.events(since);
        response.statusCode = HttpStatus.ok;
        response.headers.contentType = ContentType.json;
        response.add(utf8.encode(jsonEncode(events)));
        return response.close();
      case ('POST', 'msg'):
        // Only the wrapper page, which has this server's origin.
        if (request.headers.value('origin') != _origin) {
          return _notFound(request);
        }
        final BytesBuilder body = BytesBuilder(copy: false);
        await for (final List<int> chunk in request) {
          body.add(chunk);
          if (body.length > kHomeMessageLimit) return _notFound(request);
        }
        final bool ok = channel.receive(
          utf8.decode(body.takeBytes(), allowMalformed: true),
        );
        response.statusCode = ok ? HttpStatus.noContent : HttpStatus.badRequest;
        return response.close();
    }
    return _notFound(request);
  }

  Future<void> _notFound(HttpRequest request) async {
    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  }
}
