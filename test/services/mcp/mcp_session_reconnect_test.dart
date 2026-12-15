// MCP reconnect when the server forgets the session (idea #109).

import 'dart:convert';

import 'package:chuk_chat/features/connectors/mcp/mcp_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('backoff: 500 ms doubling, capped at 30 s', () {
    const b = McpReconnectBackoff(attempts: 10);
    expect(
      [for (var i = 0; i < 8; i++) b.delayFor(i).inMilliseconds],
      [500, 1000, 2000, 4000, 8000, 16000, 30000, 30000],
    );
  });

  test('which answers mean the session is gone', () {
    expect(isMcpSessionExpiredResponse(404, ''), isTrue);
    expect(
      isMcpSessionExpiredResponse(400, 'Bad Request: No valid session ID'),
      isTrue,
    );
    expect(isMcpSessionExpiredResponse(400, 'bad arguments'), isFalse);
    expect(isMcpSessionExpiredResponse(500, 'session'), isFalse);
  });

  /// A server whose session is `s<n>`; [dropAfterInit] drops it once.
  MockClient server({
    required List<String> log,
    int expireCalls = 1,
    int failInits = 0,
  }) {
    var sessions = 0;
    var inits = 0;
    var expired = 0;
    return MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final method = body['method'] as String;
      log.add('$method ${request.headers['mcp-session-id'] ?? '-'}');
      if (method == 'notifications/initialized') {
        return http.Response('', 202);
      }
      if (method == 'initialize') {
        inits++;
        if (inits > 1 && failInits > 0) {
          failInits--;
          return http.Response('down', 503);
        }
        sessions++;
        return http.Response(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': body['id'],
            'result': {'protocolVersion': kMcpProtocolVersion},
          }),
          200,
          headers: {
            'content-type': 'application/json',
            'mcp-session-id': 's$sessions',
          },
        );
      }
      if (expired < expireCalls) {
        expired++;
        return http.Response('Session not found', 404);
      }
      return http.Response(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': body['id'],
          'result': {
            'content': [
              {
                'type': 'text',
                'text': 'ok on ${request.headers['mcp-session-id']}',
              },
            ],
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
  }

  test('a 404 reconnects and resends the call once', () async {
    final log = <String>[];
    final waits = <Duration>[];
    final client = McpClient(
      endpoint: Uri.parse('https://mcp.example/mcp'),
      httpClient: server(log: log),
      sleep: (d) async => waits.add(d),
    );
    await client.initialize();
    final result = await client.callTool('t', const {});
    expect(result.text, 'ok on s2');
    expect(waits, [const Duration(milliseconds: 500)]);
    expect(client.debugSessionGeneration, 1);
    expect(log.where((l) => l.startsWith('tools/call')).toList(), [
      'tools/call s1',
      'tools/call s2',
    ]);
  });

  test('backoff grows while the server refuses a new session', () async {
    final waits = <Duration>[];
    final client = McpClient(
      endpoint: Uri.parse('https://mcp.example/mcp'),
      httpClient: server(log: <String>[], failInits: 2),
      sleep: (d) async => waits.add(d),
    );
    await client.initialize();
    final result = await client.callTool('t', const {});
    expect(result.text, 'ok on s2');
    expect(waits.map((d) => d.inMilliseconds), [500, 1000, 2000]);
  });

  test('gives up with a clear error after the last attempt', () async {
    final client = McpClient(
      endpoint: Uri.parse('https://mcp.example/mcp'),
      httpClient: server(log: <String>[], failInits: 100),
      backoff: const McpReconnectBackoff(attempts: 2),
      sleep: (_) async {},
    );
    await client.initialize();
    await expectLater(
      client.callTool('t', const {}),
      throwsA(isA<McpServerUnavailable>()),
    );
  });

  test('the resent call that fails again is not sent a third time', () async {
    final log = <String>[];
    final client = McpClient(
      endpoint: Uri.parse('https://mcp.example/mcp'),
      httpClient: server(log: log, expireCalls: 2),
      sleep: (_) async {},
    );
    await client.initialize();
    await expectLater(
      client.callTool('t', const {}),
      throwsA(isA<McpSessionExpired>()),
    );
    expect(log.where((l) => l.startsWith('tools/call')), hasLength(2));
  });

  test('a call waiting on the dropped session fails clearly', () async {
    final client = McpClient(
      endpoint: Uri.parse('https://mcp.example/mcp'),
      httpClient: server(log: <String>[], expireCalls: 2),
      sleep: (_) async {},
    );
    await client.initialize();
    // Both calls go out on s1; the first to fail reconnects, the second
    // was on the dropped session and fails.
    final results = await Future.wait([
      client
          .callTool('a', const {})
          .then((r) => r.text, onError: (Object e) => '$e'),
      client
          .callTool('b', const {})
          .then((r) => r.text, onError: (Object e) => '${e.runtimeType}'),
    ]);
    expect(results.first, 'ok on s2');
    expect(results.last, 'McpServerUnavailable');
  });
}
