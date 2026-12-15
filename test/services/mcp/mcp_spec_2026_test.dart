// CHAT-273: the MCP client against the 2026-07-28 revision of the spec.
// Client metadata (logo on consent screens), Client ID Metadata Documents,
// discovery order and issuer checks, `iss`, step-up scopes, refresh, and the
// dual-era transport (legacy handshake and stateless modern requests).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chuk_chat/features/connectors/mcp/mcp_client.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_oauth.dart';

http.Response _json(Object body, {int status = 200}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

const _issuer = 'https://auth.example.com';
final _mcp = Uri.parse('https://mcp.example.com/mcp');
final _loopback = Uri.parse('http://localhost:49152/mcp/callback');

Map<String, dynamic> _asMetadata({
  String issuer = _issuer,
  bool cimd = false,
  bool iss = false,
  bool dcr = true,
}) => <String, dynamic>{
  'issuer': issuer,
  'authorization_endpoint': '$issuer/authorize',
  'token_endpoint': '$issuer/token',
  if (dcr) 'registration_endpoint': '$issuer/register',
  if (cimd) 'client_id_metadata_document_supported': true,
  if (iss) 'authorization_response_iss_parameter_supported': true,
};

/// An MCP server whose resource metadata names [_issuer], plus that issuer.
/// [document] answers the client metadata document GET (null = 404).
MockClient _oauthServer({
  bool cimd = false,
  bool iss = false,
  Map<String, dynamic> Function(Uri url)? document,
  List<http.Request>? seen,
  http.Response Function(http.Request request)? register,
}) => MockClient((request) async {
  seen?.add(request);
  final url = request.url;
  if (url.path == '/.well-known/oauth-protected-resource/mcp') {
    return _json({
      'resource': 'https://mcp.example.com/mcp',
      'authorization_servers': [_issuer],
    });
  }
  if (url.toString() == '$_issuer/.well-known/oauth-authorization-server') {
    return _json(_asMetadata(cimd: cimd, iss: iss));
  }
  if (url.host == 'api.chuk.chat' && url.path.startsWith('/oauth/client/')) {
    final doc = document?.call(url);
    return doc == null ? http.Response('not found', 404) : _json(doc);
  }
  if (url.toString() == '$_issuer/register') {
    if (register != null) return register(request);
    return _json({
      'client_id': 'dcr-1',
      'redirect_uris': [_loopback.toString()],
    }, status: 201);
  }
  return http.Response('not found', 404);
});

Map<String, dynamic> _liveDocument(Uri url) => <String, dynamic>{
  'client_id': url.toString(),
  'client_name': 'Chuk Chat',
  'redirect_uris': ['http://localhost/mcp/callback'],
};

void main() {
  tearDown(() => McpOAuth.preferClientIdMetadataDocument = true);

  group('client metadata (the logo on consent screens)', () {
    test(
      'a DCR request carries name, logo, links and application_type',
      () async {
        final seen = <http.Request>[];
        final oauth = McpOAuth(httpClient: _oauthServer(seen: seen));
        final server = await oauth.discover(_mcp);
        await oauth.register(server, _loopback, scope: 'read');

        final post = seen.singleWhere((r) => r.url.path == '/register');
        final body = jsonDecode(post.body) as Map<String, dynamic>;
        expect(body['client_name'], 'Chuk Chat');
        expect(body['logo_uri'], 'https://api.chuk.chat/oauth/logo.png');
        expect(body['client_uri'], 'https://chuk.chat');
        expect(body['policy_uri'], isNotEmpty);
        expect(body['tos_uri'], isNotEmpty);
        expect(body['software_id'], 'chat.chuk.app');
        expect(body['application_type'], 'native');
        expect(body['token_endpoint_auth_method'], 'none');
        expect(body['grant_types'], contains('refresh_token'));
        expect(body['redirect_uris'], [_loopback.toString()]);
        expect(body['scope'], 'read');
      },
    );

    test(
      'a refused registration is tried once more with the old body',
      () async {
        final bodies = <Map<String, dynamic>>[];
        final oauth = McpOAuth(
          httpClient: _oauthServer(
            register: (request) {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              bodies.add(body);
              if (body.containsKey('application_type')) {
                return _json({'error': 'invalid_client_metadata'}, status: 400);
              }
              return _json({'client_id': 'dcr-2'}, status: 201);
            },
          ),
        );
        final server = await oauth.discover(_mcp);
        final credentials = await oauth.register(server, _loopback);

        expect(credentials.clientId, 'dcr-2');
        expect(bodies, hasLength(2));
        expect(bodies.last.containsKey('logo_uri'), isFalse);
        expect(bodies.last['client_name'], 'Chuk Chat');
      },
    );
  });

  group('Client ID Metadata Documents', () {
    test(
      'a server that supports them gets our URL as client_id, no POST',
      () async {
        final seen = <http.Request>[];
        final oauth = McpOAuth(
          httpClient: _oauthServer(
            cimd: true,
            document: _liveDocument,
            seen: seen,
          ),
        );
        final server = await oauth.discover(_mcp);
        expect(server.clientIdMetadataDocumentSupported, isTrue);

        final credentials = await oauth.register(server, _loopback);

        expect(
          credentials.clientId,
          startsWith('https://api.chuk.chat/oauth/client/'),
        );
        expect(credentials.clientSecret, isNull);
        expect(credentials.isCurrentRegistration, isTrue);
        expect(seen.where((r) => r.url.path == '/register'), isEmpty);
      },
    );

    test('each sign-in gets its own client id URL', () async {
      final oauth = McpOAuth(
        httpClient: _oauthServer(cimd: true, document: _liveDocument),
      );
      final server = await oauth.discover(_mcp);
      final a = await oauth.register(server, _loopback);
      final b = await oauth.register(server, _loopback);
      expect(a.clientId, isNot(b.clientId));
    });

    test('the URL of a new document fits the api_server route', () {
      final url = McpOAuth.newClientIdMetadataDocumentUrl();
      expect(url.scheme, 'https');
      expect(url.host, 'api.chuk.chat');
      expect(url.pathSegments.last, matches(RegExp(r'^[A-Za-z0-9_-]{16,64}$')));
      expect(url.hasQuery, isFalse);
    });

    test('a document that is not served falls back to DCR', () async {
      final oauth = McpOAuth(httpClient: _oauthServer(cimd: true));
      final server = await oauth.discover(_mcp);
      final credentials = await oauth.register(server, _loopback);
      expect(credentials.clientId, 'dcr-1');
    });

    test('a document under the wrong client_id falls back to DCR', () async {
      final oauth = McpOAuth(
        httpClient: _oauthServer(
          cimd: true,
          document: (url) => {
            ..._liveDocument(url),
            'client_id': 'https://api.chuk.chat/oauth/client-metadata.json',
          },
        ),
      );
      final server = await oauth.discover(_mcp);
      expect((await oauth.register(server, _loopback)).clientId, 'dcr-1');
    });

    test('a redirect URI the document does not list uses DCR', () async {
      final oauth = McpOAuth(
        httpClient: _oauthServer(
          cimd: true,
          document: _liveDocument,
          register: (request) => _json({'client_id': 'dcr-1'}, status: 201),
        ),
      );
      final server = await oauth.discover(_mcp);
      final other = await oauth.register(
        server,
        Uri.parse('http://127.0.0.1:5000/other/callback'),
      );
      expect(other.clientId, 'dcr-1');
    });

    test('the switch turns it off', () async {
      McpOAuth.preferClientIdMetadataDocument = false;
      final oauth = McpOAuth(
        httpClient: _oauthServer(cimd: true, document: _liveDocument),
      );
      final server = await oauth.discover(_mcp);
      expect((await oauth.register(server, _loopback)).clientId, 'dcr-1');
    });
  });

  group('authorization server discovery', () {
    test('issuer with a path: OAuth insert, OpenID insert, OpenID append', () {
      final urls = McpOAuth.authServerMetadataCandidates(
        Uri.parse('https://auth.example.com/tenant1'),
      ).map((u) => u.toString()).toList();
      expect(urls.take(3), [
        'https://auth.example.com/.well-known/oauth-authorization-server/tenant1',
        'https://auth.example.com/.well-known/openid-configuration/tenant1',
        'https://auth.example.com/tenant1/.well-known/openid-configuration',
      ]);
    });

    test('issuer without a path: OAuth, then OpenID', () {
      final urls = McpOAuth.authServerMetadataCandidates(
        Uri.parse('https://auth.example.com'),
      ).map((u) => u.toString()).toList();
      expect(urls, [
        'https://auth.example.com/.well-known/oauth-authorization-server',
        'https://auth.example.com/.well-known/openid-configuration',
      ]);
    });

    test('metadata that names another issuer is not used', () async {
      final oauth = McpOAuth(
        httpClient: MockClient((request) async {
          final url = request.url.toString();
          if (url.endsWith('/oauth-protected-resource/mcp')) {
            return _json({
              'authorization_servers': ['https://attacker.example'],
            });
          }
          if (url.startsWith('https://attacker.example/.well-known/')) {
            return _json(_asMetadata(issuer: 'https://honest.example'));
          }
          return http.Response('', 404);
        }),
      );
      await expectLater(oauth.discover(_mcp), throwsA(isA<McpAuthException>()));
    });

    test('an issuer of the same site is followed and checked again', () async {
      final oauth = McpOAuth(
        httpClient: MockClient((request) async {
          final url = request.url.toString();
          if (url.endsWith('/oauth-protected-resource/mcp')) {
            return _json({
              'authorization_servers': ['https://api.example.com'],
            });
          }
          if (url ==
                  'https://api.example.com/.well-known/oauth-authorization-server' ||
              url ==
                  'https://oauth.api.example.com/.well-known/oauth-authorization-server') {
            return _json(_asMetadata(issuer: 'https://oauth.api.example.com'));
          }
          return http.Response('', 404);
        }),
      );
      final server = await oauth.discover(_mcp);
      expect(server.issuer, 'https://oauth.api.example.com');
    });

    test('one trailing slash of difference is accepted', () {
      expect(
        McpOAuth.sameIssuer('https://a.example/', 'https://a.example'),
        isTrue,
      );
      expect(
        McpOAuth.sameIssuer('https://a.example/x', 'https://a.example'),
        isFalse,
      );
    });
  });

  group('authorization response (RFC 9207)', () {
    McpAuthorizationRequest requestFor(McpAuthServer server) =>
        McpOAuth().buildAuthorizationRequest(
          server: server,
          credentials: const McpClientCredentials(clientId: 'c'),
          redirectUri: _loopback,
          resource: 'https://mcp.example.com/mcp',
        );

    McpAuthServer server({required bool iss}) => McpAuthServer(
      issuer: _issuer,
      authorizationEndpoint: Uri.parse('$_issuer/authorize'),
      tokenEndpoint: Uri.parse('$_issuer/token'),
      issParameterSupported: iss,
    );

    test('a server that promised iss and sent none is refused', () async {
      final request = requestFor(server(iss: true));
      await expectLater(
        McpOAuth().exchange(
          request,
          Uri.parse('$_loopback?code=x&state=${request.state}'),
        ),
        throwsA(isA<McpAuthException>()),
      );
    });

    test('iss is compared without normalisation', () async {
      final request = requestFor(server(iss: false));
      await expectLater(
        McpOAuth().exchange(
          request,
          Uri.parse(
            '$_loopback?code=x&state=${request.state}&iss=${Uri.encodeQueryComponent('$_issuer/')}',
          ),
        ),
        throwsA(isA<McpAuthException>()),
      );
    });

    test('the authorization URL carries PKCE S256 and the resource', () {
      final request = requestFor(server(iss: false));
      final q = request.url.queryParameters;
      expect(q['code_challenge_method'], 'S256');
      expect(q['code_challenge'], isNotEmpty);
      expect(q['resource'], 'https://mcp.example.com/mcp');
    });
  });

  group('scopes', () {
    test('step-up asks for the earlier scopes plus the challenged ones', () {
      const challenge =
          'Bearer error="insufficient_scope", scope="files:write", '
          'resource_metadata="https://mcp.example.com/.well-known/oauth-protected-resource"';
      expect(McpOAuth.challengeError(challenge), 'insufficient_scope');
      expect(McpOAuth.stepUpScopes('files:read offline_access', challenge), [
        'files:read',
        'offline_access',
        'files:write',
      ]);
    });
  });

  group('refresh', () {
    test(
      'a refresh sends the resource and keeps an unrotated refresh token',
      () async {
        final bodies = <Map<String, String>>[];
        final oauth = McpOAuth(
          httpClient: MockClient((request) async {
            bodies.add(Uri.splitQueryString(request.body));
            return _json({'access_token': 'new', 'expires_in': 3600});
          }),
        );
        final tokens = await oauth.refresh(
          server: McpAuthServer(
            issuer: _issuer,
            authorizationEndpoint: Uri.parse('$_issuer/authorize'),
            tokenEndpoint: Uri.parse('$_issuer/token'),
          ),
          credentials: const McpClientCredentials(
            clientId:
                'https://api.chuk.chat/oauth/client/abcdefghijklmnopqrstuv',
          ),
          refreshToken: 'rt-1',
          resource: 'https://mcp.example.com/mcp',
        );
        expect(tokens!.accessToken, 'new');
        expect(tokens.refreshToken, 'rt-1');
        expect(bodies.single['resource'], 'https://mcp.example.com/mcp');
        expect(
          bodies.single['client_id'],
          startsWith('https://api.chuk.chat/'),
        );
      },
    );
  });

  group('protocol version (legacy handshake)', () {
    test('initialize offers 2025-11-25 and takes an older answer', () async {
      String? offered;
      final client = McpClient(
        endpoint: _mcp,
        httpClient: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['method'] == 'initialize') {
            offered = (body['params'] as Map)['protocolVersion'] as String;
            return _json({
              'jsonrpc': '2.0',
              'id': body['id'],
              'result': {
                'protocolVersion': '2025-06-18',
                'serverInfo': {'name': 'old'},
              },
            });
          }
          return http.Response('', 202);
        }),
      );
      await client.initialize();
      expect(offered, '2025-11-25');
      expect(client.protocolVersion, '2025-06-18');
      expect(client.isModern, isFalse);
    });

    test('an answer with an unknown revision ends the connect', () async {
      final client = McpClient(
        endpoint: _mcp,
        httpClient: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return _json({
            'jsonrpc': '2.0',
            'id': body['id'],
            'result': {'protocolVersion': '1999-01-01', 'serverInfo': {}},
          });
        }),
      );
      await expectLater(client.initialize(), throwsA(isA<McpException>()));
    });
  });

  group('modern servers (2026-07-28)', () {
    /// A modern-only server: refuses `initialize` with HeaderMismatch, and
    /// checks `_meta` and the `Mcp-*` headers on everything else.
    MockClient modernServer(
      List<http.Request> seen, {
      Object? toolsResult,
    }) => MockClient((request) async {
      seen.add(request);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final method = body['method'] as String;
      final params = (body['params'] as Map?) ?? const {};
      if (method == 'initialize') {
        return _json({
          'jsonrpc': '2.0',
          'id': body['id'],
          'error': {
            'code': -32020,
            'message': 'Missing Mcp-Method header',
            'data': {
              'supported': ['2026-07-28'],
            },
          },
        }, status: 400);
      }
      final meta = params['_meta'] as Map;
      expect(meta['io.modelcontextprotocol/protocolVersion'], '2026-07-28');
      expect(meta['io.modelcontextprotocol/clientInfo'], isA<Map>());
      expect(request.headers['mcp-method'], method);
      expect(request.headers['mcp-protocol-version'], '2026-07-28');
      expect(request.headers.containsKey('mcp-session-id'), isFalse);
      final Object result = switch (method) {
        'server/discover' => {
          'resultType': 'complete',
          'supportedVersions': ['2026-07-28'],
          'capabilities': {'tools': {}},
          '_meta': {
            'io.modelcontextprotocol/serverInfo': {
              'name': 'modern',
              'title': 'Modern Server',
            },
          },
          'instructions': 'Use the tools.',
          'ttlMs': 1000,
          'cacheScope': 'public',
        },
        'tools/list' =>
          toolsResult ??
              {
                'resultType': 'complete',
                'tools': [
                  {
                    'name': 'execute_sql',
                    'description': 'Run SQL',
                    'inputSchema': {
                      'type': 'object',
                      'properties': {
                        'region': {'type': 'string', 'x-mcp-header': 'Region'},
                        'query': {'type': 'string'},
                      },
                    },
                  },
                  {
                    'name': 'broken',
                    'inputSchema': {
                      'type': 'object',
                      'properties': {
                        'rows': {
                          'type': 'array',
                          'items': {'type': 'string', 'x-mcp-header': 'Row'},
                        },
                      },
                    },
                  },
                ],
                'ttlMs': 1000,
                'cacheScope': 'private',
              },
        'tools/call' => {
          'resultType': 'complete',
          'content': [
            {'type': 'text', 'text': 'ok'},
          ],
        },
        _ => {'resultType': 'complete'},
      };
      return _json({'jsonrpc': '2.0', 'id': body['id'], 'result': result});
    });

    test('a refused initialize switches to server/discover', () async {
      final seen = <http.Request>[];
      final client = McpClient(endpoint: _mcp, httpClient: modernServer(seen));
      final info = await client.initialize();
      expect(client.isModern, isTrue);
      expect(client.protocolVersion, '2026-07-28');
      expect(info.displayName, 'Modern Server');
      expect(info.instructions, 'Use the tools.');
      // No `notifications/initialized` on a modern server.
      expect(seen.map((r) => (jsonDecode(r.body) as Map)['method']), [
        'initialize',
        'server/discover',
      ]);
    });

    test('tools/list leaves out a tool with a broken x-mcp-header', () async {
      final seen = <http.Request>[];
      final client = McpClient(endpoint: _mcp, httpClient: modernServer(seen));
      await client.initialize();
      final tools = await client.listTools();
      expect(tools.map((t) => t.name), ['execute_sql']);
    });

    test(
      'tools/call mirrors Mcp-Name and the x-mcp-header parameters',
      () async {
        final seen = <http.Request>[];
        final client = McpClient(
          endpoint: _mcp,
          httpClient: modernServer(seen),
        );
        await client.initialize();
        final result = await client.callTool('execute_sql', {
          'region': 'us-west1',
          'query': 'SELECT 1',
        });
        expect(result.text, 'ok');
        final call = seen.lastWhere(
          (r) => (jsonDecode(r.body) as Map)['method'] == 'tools/call',
        );
        expect(call.headers['mcp-name'], 'execute_sql');
        expect(call.headers['mcp-param-region'], 'us-west1');
      },
    );

    test('an input_required result fails the call with a clear text', () async {
      final client = McpClient(
        endpoint: _mcp,
        httpClient: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return _json({
            'jsonrpc': '2.0',
            'id': body['id'],
            'result': {'resultType': 'input_required', 'inputRequests': {}},
          });
        }),
      );
      await expectLater(
        client.callTool('x', const {}),
        throwsA(isA<McpException>()),
      );
    });

    test('a legacy 400 without a modern error is not taken for modern', () {
      expect(McpClient.modernErrorIn(400, 'Bad Request: No session'), isNull);
      expect(
        McpClient.modernErrorIn(
          400,
          jsonEncode({
            'error': {'code': -32600, 'message': 'Invalid request'},
          }),
        ),
        isNull,
      );
      expect(
        McpClient.modernErrorIn(
          400,
          jsonEncode({
            'error': {
              'code': -32022,
              'message': 'Unsupported protocol version',
              'data': {
                'supported': ['2026-07-28'],
              },
            },
          }),
        )?.supported,
        ['2026-07-28'],
      );
    });
  });

  group('header values', () {
    test('the encoding table of the spec', () {
      expect(encodeMcpHeaderValue('us-west1'), 'us-west1');
      expect(
        encodeMcpHeaderValue('Hello, 世界'),
        '=?base64?SGVsbG8sIOS4lueVjA==?=',
      );
      expect(encodeMcpHeaderValue(' padded '), '=?base64?IHBhZGRlZCA=?=');
      expect(
        encodeMcpHeaderValue('line1\nline2'),
        '=?base64?bGluZTEKbGluZTI=?=',
      );
      expect(
        encodeMcpHeaderValue('=?base64?literal?='),
        '=?base64?PT9iYXNlNjQ/bGl0ZXJhbD89?=',
      );
    });

    test('Mcp-Name is set for the methods that name something', () {
      expect(
        McpClient.modernRequestHeaders('resources/read', {'uri': 'file:///a'}),
        {'mcp-method': 'resources/read', 'mcp-name': 'file:///a'},
      );
      expect(McpClient.modernRequestHeaders('tools/list', const {}), {
        'mcp-method': 'tools/list',
      });
    });

    test('booleans and integers become plain text, null sends nothing', () {
      final schema = <String, dynamic>{
        'type': 'object',
        'properties': {
          'dry': {'type': 'boolean', 'x-mcp-header': 'Dry'},
          'n': {'type': 'integer', 'x-mcp-header': 'N'},
          'skip': {'type': 'string', 'x-mcp-header': 'Skip'},
        },
      };
      expect(mcpParamHeaders(schema, {'dry': false, 'n': -7, 'skip': null}), {
        'mcp-param-dry': 'false',
        'mcp-param-n': '-7',
      });
    });
  });
}
