import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/connectors/auth/oauth_loopback_server.dart';

const _theme = OAuthResultPageTheme(
  successColor: '#28a745',
  errorColor: '#dc3545',
  background: '#0d1117',
  card: '#161b22',
  border: '#30363d',
  text: '#c9d1d9',
);

/// Ports in the dynamic range, one per test, so a lingering socket from one
/// test cannot make the next one flaky.
OAuthLoopbackServer _server(int port) => OAuthLoopbackServer(
  port: port,
  successTitle: 'Test Connected!',
  theme: _theme,
);

/// A port that is free right now. Fixed ports clash when CI runs test
/// files in parallel on one runner ("Address already in use").
Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// Status code and body of one callback request.
typedef _Response = ({int status, String body});

Future<_Response> _get(Uri uri) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(uri);
    final response = await request.close();
    final body = await response
        .transform(const SystemEncoding().decoder)
        .join();
    return (status: response.statusCode, body: body);
  } finally {
    client.close();
  }
}

void main() {
  test('generateState returns a fresh value each call', () {
    final first = OAuthLoopbackServer.generateState();
    final second = OAuthLoopbackServer.generateState();
    expect(first, isNotEmpty);
    expect(first, isNot(second));
  });

  test('awaiting the code before start is a StateError', () {
    expect(() => _server(45001).code, throwsStateError);
  });

  test('a matching callback completes with the code', () async {
    final server = _server(await _freePort());
    await server.start(expectedState: 'abc');
    addTearDown(server.stop);

    final response = await _get(
      Uri.parse('${server.redirectUri}?code=xyz&state=abc'),
    );

    expect(await server.code, 'xyz');
    expect(response.status, HttpStatus.ok);
    expect(response.body, contains('Test Connected!'));
  });

  test('a mismatched state fails the code future', () async {
    final server = _server(await _freePort());
    await server.start(expectedState: 'abc');
    addTearDown(server.stop);

    final pending = expectLater(server.code, throwsA(isA<Exception>()));
    final response = await _get(
      Uri.parse('${server.redirectUri}?code=xyz&state=wrong'),
    );

    expect(response.body, contains(OAuthLoopbackServer.mismatchTitle));
    await pending;
  });

  test('a provider error fails the code future', () async {
    final server = _server(await _freePort());
    await server.start(expectedState: 'abc');
    addTearDown(server.stop);

    final pending = expectLater(server.code, throwsA(isA<Exception>()));
    final response = await _get(
      Uri.parse('${server.redirectUri}?error=access_denied&state=abc'),
    );

    expect(response.body, contains(OAuthLoopbackServer.accessDeniedTitle));
    expect(response.body, isNot(contains('access_denied')));
    await pending;
  });

  test('a callback without a code answers 400 and keeps waiting', () async {
    final server = _server(await _freePort());
    await server.start(expectedState: 'abc');
    addTearDown(server.stop);

    final response = await _get(Uri.parse('${server.redirectUri}?state=abc'));
    expect(response.status, HttpStatus.badRequest);
    expect(response.body, contains('Missing authorization code'));

    await _get(Uri.parse('${server.redirectUri}?code=late&state=abc'));
    expect(await server.code, 'late');
  });

  test('start twice rebinds the same port', () async {
    final server = _server(await _freePort());
    await server.start(expectedState: 'one');
    await server.start(expectedState: 'two');
    addTearDown(server.stop);

    await _get(Uri.parse('${server.redirectUri}?code=second&state=two'));
    expect(await server.code, 'second');
  });
}
