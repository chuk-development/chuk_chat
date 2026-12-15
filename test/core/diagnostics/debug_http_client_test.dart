// The debug panel's HTTP hook: non-stream HTTP calls reach DebugTrace.
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chuk_chat/core/diagnostics/debug_http_client.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_models.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_service.dart';

void main() {
  late DebugTrace saved;

  setUp(() {
    saved = DebugTrace.instance;
    DebugTrace.instance = DebugTrace.forTest();
  });

  tearDown(() {
    DebugTrace.instance.debugSetEnabled(false);
    DebugTrace.instance = saved;
  });

  final Uri modelsInfo = Uri.parse(
    'https://api.chuk.chat/v1/models_info?access_token=SECRET123&x=1#frag',
  );

  http.Client failing(int status) => DebugHttpClient(
    MockClient((http.Request r) async => http.Response('nope', status)),
  );

  group('on', () {
    setUp(() => DebugTrace.instance.debugSetEnabled(true));

    test('a failing call shows with status and path, no query', () async {
      final http.Response res = await failing(503).get(
        modelsInfo,
        headers: <String, String>{'Authorization': 'Bearer abc.def.ghi'},
      );
      expect(res.statusCode, 503);

      final List<DebugEntry> errors = DebugTrace.instance.errors();
      expect(errors, hasLength(1));
      final DebugEntry e = errors.single;
      expect(e.level, DebugLevel.error);
      expect(e.label, 'http GET 503');
      expect(e.detail, startsWith('api.chuk.chat/v1/models_info - '));
      final String line = e.toLine();
      expect(line, isNot(contains('SECRET123')));
      expect(line, isNot(contains('access_token')));
      expect(line, isNot(contains('?')));
      expect(line, isNot(contains('frag')));
      expect(line, isNot(contains('Bearer')));
      expect(line, isNot(contains('nope')));
    });

    test('an exception shows with its type and is rethrown', () async {
      final http.Client c = DebugHttpClient.wrap(
        MockClient((_) async => throw const SocketException('down')),
        source: 'mcp',
      );
      await expectLater(
        c.post(Uri.parse('https://mcp.example.com/mcp?k=v'), body: '{}'),
        throwsA(isA<SocketException>()),
      );
      final DebugEntry e = DebugTrace.instance.errors().single;
      expect(e.label, 'mcp POST SocketException');
      expect(e.detail, startsWith('mcp.example.com/mcp - '));
    });

    test('a success is a timing line, not an error', () async {
      final http.Client c = DebugHttpClient(
        MockClient((_) async => http.Response('{}', 200)),
        source: 'supabase',
      );
      await c.get(Uri.parse('https://x.supabase.co/rest/v1/chats?select=*'));
      expect(DebugTrace.instance.errors(), isEmpty);
      final DebugEntry e = DebugTrace.instance.entries().single;
      expect(e.kind, DebugKind.http);
      expect(e.label, 'supabase GET 200');
      expect(e.detail, startsWith('x.supabase.co/rest/v1/chats - '));
    });

    test('a key in the path is masked, a UUID stays', () {
      expect(
        httpTarget(
          Uri.parse(
            'https://mcp.zapier.com/api/mcp/s/aB3dE6fG9hJ2kL5mN8pQ1rS4tU7v/mcp',
          ),
        ),
        'mcp.zapier.com/api/mcp/s/***/mcp',
      );
      expect(
        httpTarget(
          Uri.parse(
            'https://x.co/o/0f8fad5b-d9cb-469f-a165-70867728950e/a.png?t=1',
          ),
        ),
        'x.co/o/0f8fad5b-d9cb-469f-a165-70867728950e/a.png',
      );
    });

    test('wrap does not report twice', () async {
      final http.Client c = DebugHttpClient.wrap(failing(500), source: 'mcp');
      await c.get(modelsInfo);
      expect(DebugTrace.instance.errors(), hasLength(1));
      expect(DebugTrace.instance.errors().single.label, 'mcp GET 500');
    });

    test('the zone factory covers top-level http.get', () async {
      await http.runWithClient(
        () => http.get(modelsInfo),
        () => DebugHttpClient(MockClient((_) async => http.Response('', 401))),
      );
      expect(DebugTrace.instance.errors().single.label, 'http GET 401');
    });

    test('Dio errors show through the interceptor', () async {
      final Dio dio = Dio()
        ..httpClientAdapter = _StatusAdapter(404)
        ..interceptors.add(DebugDioInterceptor());
      await expectLater(
        dio.get<dynamic>('https://api.chuk.chat/v1/convert?file=a.pdf'),
        throwsA(isA<DioException>()),
      );
      final DebugEntry e = DebugTrace.instance.errors().single;
      expect(e.label, 'http GET 404');
      expect(e.detail, startsWith('api.chuk.chat/v1/convert - '));
      expect(e.detail, contains('DioException.badResponse'));
      expect(e.detail, isNot(contains('a.pdf')));
    });
  });

  group('off', () {
    test('records nothing', () async {
      expect(DebugTrace.on, isFalse);
      final http.Response res = await failing(500).get(modelsInfo);
      expect(res.statusCode, 500);
      final http.Client throwing = DebugHttpClient(
        MockClient((_) async => throw const SocketException('down')),
      );
      await expectLater(throwing.get(modelsInfo), throwsA(isA<Exception>()));
      final Dio dio = Dio()
        ..httpClientAdapter = _StatusAdapter(500)
        ..interceptors.add(DebugDioInterceptor());
      await expectLater(
        dio.get<dynamic>('https://api.chuk.chat/x'),
        throwsA(isA<DioException>()),
      );
      expect(DebugTrace.instance.entries(), isEmpty);
      expect(DebugTrace.instance.errors(), isEmpty);
    });
  });
}

class _StatusAdapter implements HttpClientAdapter {
  _StatusAdapter(this.status);

  final int status;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString('', status);

  @override
  void close({bool force = false}) {}
}
