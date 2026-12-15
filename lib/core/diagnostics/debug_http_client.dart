// lib/core/diagnostics/debug_http_client.dart
//
// The one HTTP hook of the debug panel (docs/FEATURES.md, "Debug panel").
// The chat stream, the socket and the relay report through their own hooks;
// everything else that speaks HTTP reports here:
//
// - every `http.Client()` and top-level `http.get/post/...` of the app:
//   main() runs inside `http.runWithClient` with [debugHttpClientFactory],
//   so api.chuk.chat (models_info, status, plans, ...) is covered without
//   touching each call site;
// - Supabase: `SupabaseService.initialize` passes a [DebugHttpClient];
// - MCP servers: `McpClient` wraps its client;
// - Dio (file conversion): `CertificatePinning.createSecureDio` adds a
//   [DebugDioInterceptor].
//
// Off (the default): one bool check per request, then the inner client runs
// as if this file did not exist. On: method, URL without its query string,
// status, time and the exception's type go to [DebugTrace.httpCall]. Headers,
// bodies, tokens and query strings never leave the request.
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;

import 'package:chuk_chat/core/diagnostics/debug_trace_service.dart';

/// The `http.Client` factory main() hands to `http.runWithClient`.
///
/// `runWithClient` calls it outside its own zone, so the `http.Client()`
/// in here is the platform's default client, not a loop back into itself.
http.Client debugHttpClientFactory() => DebugHttpClient(http.Client());

/// An `http.Client` that reports each call to the debug panel.
class DebugHttpClient extends http.BaseClient {
  DebugHttpClient(this.inner, {this.source = 'http'});

  /// [client] wrapped once. A client that already reports (the zone default
  /// of main()) is not wrapped twice: it gets [source] instead.
  factory DebugHttpClient.wrap(http.Client client, {required String source}) =>
      client is DebugHttpClient
      ? DebugHttpClient(client.inner, source: source)
      : DebugHttpClient(client, source: source);

  /// The client that does the work.
  final http.Client inner;

  /// The first word of the panel's line: `http`, `supabase`, `mcp`.
  final String source;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!DebugTrace.on) return inner.send(request);
    final Stopwatch watch = Stopwatch()..start();
    try {
      final http.StreamedResponse response = await inner.send(request);
      DebugTrace.httpCall(
        source,
        request.method,
        request.url,
        status: response.statusCode,
        elapsed: watch.elapsed,
      );
      return response;
    } catch (error) {
      DebugTrace.httpCall(
        source,
        request.method,
        request.url,
        elapsed: watch.elapsed,
        errorType: error.runtimeType.toString(),
      );
      rethrow;
    }
  }

  @override
  void close() => inner.close();
}

/// The same report for a Dio client.
class DebugDioInterceptor extends Interceptor {
  DebugDioInterceptor({this.source = 'http'});

  final String source;

  static const String _startKey = 'debug_trace_start';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (DebugTrace.on) options.extra[_startKey] = Stopwatch()..start();
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    _report(response.requestOptions, status: response.statusCode);
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    _report(
      err.requestOptions,
      status: err.response?.statusCode,
      errorType: 'DioException.${err.type.name}',
    );
    handler.next(err);
  }

  void _report(RequestOptions options, {int? status, String? errorType}) {
    final Object? watch = options.extra.remove(_startKey);
    if (watch is! Stopwatch || !DebugTrace.on) return;
    DebugTrace.httpCall(
      source,
      options.method,
      options.uri,
      status: status,
      elapsed: watch.elapsed,
      errorType: errorType,
    );
  }
}
