// lib/features/connectors/mcp/mcp_oauth.dart
//
// The OAuth 2.1 flow MCP servers use, as defined in the MCP authorization
// spec. It is the part that makes "add a server by URL" work without any
// per-service setup on our side:
//
//   401 → protected resource metadata (RFC 9728) → authorization server
//   metadata (RFC 8414 / OpenID discovery) → dynamic client registration
//   (RFC 7591) → authorization code with PKCE and a `resource` parameter
//   (RFC 8707) → access token.
//
// No client id is baked into the app. Every server hands us one when we
// register, so a reader can paste any compliant MCP URL and connect.

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'package:chuk_chat/core/errors/user_error.dart';

/// What a server's authorization looks like once discovered.
class McpAuthServer {
  const McpAuthServer({
    required this.issuer,
    required this.authorizationEndpoint,
    required this.tokenEndpoint,
    this.registrationEndpoint,
    this.scopesSupported = const <String>[],
    this.clientIdMetadataDocumentSupported = false,
    this.issParameterSupported = false,
  });

  final String issuer;
  final Uri authorizationEndpoint;
  final Uri tokenEndpoint;
  final Uri? registrationEndpoint;
  final List<String> scopesSupported;

  /// `client_id_metadata_document_supported` (MCP 2026-07-28, CIMD draft):
  /// the server accepts an https URL as `client_id` and reads the client's
  /// name, logo and redirect URIs from that URL. No registration call.
  final bool clientIdMetadataDocumentSupported;

  /// `authorization_response_iss_parameter_supported` (RFC 9207): the server
  /// puts `iss` into every authorization response. Then a response without
  /// `iss` is refused.
  final bool issParameterSupported;
}

/// The client id (and secret, if the server insists on one) we registered.
class McpClientCredentials {
  const McpClientCredentials({
    required this.clientId,
    this.clientSecret,
    this.clientName,
  });

  final String clientId;
  final String? clientSecret;

  /// The `client_name` this client was registered under: what the provider's
  /// consent screen shows. Null for a record from before it was kept. Every
  /// sign-in registers anew ([McpService.connect]), so a record under an
  /// older name is replaced by the next sign-in; this says which one it is.
  final String? clientName;

  /// Whether this registration was made under the app's current name.
  bool get isCurrentRegistration => clientName == McpOAuth.clientName;

  Map<String, dynamic> toJson() => {
    'client_id': clientId,
    if (clientSecret != null) 'client_secret': clientSecret,
    if (clientName != null) 'client_name': clientName,
  };

  static McpClientCredentials fromJson(Map<String, dynamic> json) =>
      McpClientCredentials(
        clientId: (json['client_id'] ?? '').toString(),
        clientSecret: json['client_secret']?.toString(),
        clientName: json['client_name']?.toString(),
      );
}

/// The tokens a server issued.
class McpTokens {
  const McpTokens({
    required this.accessToken,
    this.refreshToken,
    this.expiresAt,
    this.scope,
  });

  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;
  final String? scope;

  /// True shortly before the real expiry, so a call does not race it.
  bool get isExpired {
    final at = expiresAt;
    if (at == null) return false;
    return DateTime.now().isAfter(at.subtract(const Duration(seconds: 30)));
  }

  Map<String, dynamic> toJson() => {
    'access_token': accessToken,
    if (refreshToken != null) 'refresh_token': refreshToken,
    if (expiresAt != null) 'expires_at': expiresAt!.toIso8601String(),
    if (scope != null) 'scope': scope,
  };

  static McpTokens fromJson(Map<String, dynamic> json) => McpTokens(
    accessToken: (json['access_token'] ?? '').toString(),
    refreshToken: json['refresh_token']?.toString(),
    expiresAt: DateTime.tryParse(json['expires_at']?.toString() ?? ''),
    scope: json['scope']?.toString(),
  );

  static McpTokens fromTokenResponse(Map<String, dynamic> json) {
    final expiresIn = json['expires_in'];
    final seconds = expiresIn is num
        ? expiresIn.toInt()
        : int.tryParse(expiresIn?.toString() ?? '');
    return McpTokens(
      accessToken: (json['access_token'] ?? '').toString(),
      refreshToken: json['refresh_token']?.toString(),
      expiresAt: seconds == null
          ? null
          : DateTime.now().add(Duration(seconds: seconds)),
      scope: json['scope']?.toString(),
    );
  }
}

/// A sign-in failure. [message] is one plain sentence for people: it is
/// shown as it is (CHAT-434), so it never carries a status or a code.
class McpAuthException implements UserFacingException {
  const McpAuthException(this.message);

  final String message;

  @override
  String get userMessage => message;

  @override
  String toString() => message;
}

/// Writes the status of a refused reply to the debug log; the screen only
/// gets the sentence of the [McpAuthException].
void _logStatus(String step, int status) =>
    logUserError(StateError('MCP OAuth $step answered HTTP $status'));

/// One authorization attempt, kept together so the verifier, the state and
/// the expected issuer cannot drift apart.
class McpAuthorizationRequest {
  const McpAuthorizationRequest({
    required this.url,
    required this.state,
    required this.codeVerifier,
    required this.server,
    required this.credentials,
    required this.redirectUri,
    required this.resource,
    required this.scope,
  });

  final Uri url;
  final String state;
  final String codeVerifier;
  final McpAuthServer server;
  final McpClientCredentials credentials;
  final Uri redirectUri;
  final String resource;
  final String? scope;
}

class McpOAuth {
  McpOAuth({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  final http.Client _http;

  /// What a provider's consent screen shows ("Chuk Chat wants to access your
  /// account"). Fixed at registration: an older client keeps its old name
  /// until the next sign-in registers a new one.
  static const String clientName = 'Chuk Chat';

  /// The product site. `agents.chuk.chat` (the old value) does not resolve.
  static const String clientUri = 'https://chuk.chat';

  /// The public origin of the client metadata documents and the logo
  /// (api_server `routers/oauth_client.py`). Fixed for every build: the
  /// authorization server fetches it, not the app.
  static const String clientMetadataBase = 'https://api.chuk.chat';

  /// The square logo (512 px PNG) a consent screen shows next to
  /// [clientName]. Without it, providers draw a placeholder (Todoist: a grey
  /// puzzle piece).
  static const String logoUri = '$clientMetadataBase/oauth/logo.png';
  static const String policyUri = 'https://chuk.chat/en/privacy/';
  static const String tosUri = 'https://chuk.chat/en/terms/';

  /// RFC 7591 `software_id`: the same for every install of the app.
  static const String softwareId = 'chat.chuk.app';

  /// The path of the loopback redirect URI (`mcp_redirect_io.dart`). The
  /// client metadata document lists exactly this path on the loopback hosts.
  static const String redirectPath = '/mcp/callback';

  /// Whether [register] uses a Client ID Metadata Document where the
  /// authorization server supports one. Off in tests that need the old DCR
  /// path against a server that advertises both.
  static bool preferClientIdMetadataDocument = true;

  /// The client metadata (RFC 7591 section 2) of this app. The DCR request
  /// body is this map; the client metadata document the api_server serves
  /// has the same fields plus `client_id`.
  static Map<String, dynamic> clientMetadata({
    required List<String> redirectUris,
    String? scope,
  }) => <String, dynamic>{
    'client_name': clientName,
    'client_uri': clientUri,
    'logo_uri': logoUri,
    'policy_uri': policyUri,
    'tos_uri': tosUri,
    'software_id': softwareId,
    'redirect_uris': redirectUris,
    'grant_types': const <String>['authorization_code', 'refresh_token'],
    'response_types': const <String>['code'],
    'token_endpoint_auth_method': 'none',
    // MCP 2026-07-28 (SEP-837): MUST be sent. An OpenID provider defaults a
    // missing value to "web" and then refuses a loopback redirect URI.
    'application_type': 'native',
    if (scope != null && scope.isNotEmpty) 'scope': scope,
  };

  /// A new client id URL for one sign-in: `<base>/oauth/client/<random>`.
  /// One URL per sign-in keeps "a new sign-in is a new client", which the
  /// Agents host's grant store relies on (it keys a grant by token endpoint
  /// and client id).
  static Uri newClientIdMetadataDocumentUrl() =>
      Uri.parse('$clientMetadataBase/oauth/client/${_randomString(32)}');

  // ─── Discovery ─────────────────────────────────────────────────────────

  /// [scopes] plus `offline_access` when the authorization server lists it
  /// and [scopes] does not ask for it yet. That scope is what makes an OpenID
  /// provider issue a refresh token at all, so without it a connector would
  /// need a new sign-in every time the access token lapses. Left alone when
  /// [scopes] is empty: then the request carries no scope and the server
  /// picks its default.
  static List<String> _withOfflineAccess(
    List<String> scopes,
    Object? serverScopes,
  ) {
    const offline = 'offline_access';
    if (scopes.isEmpty || scopes.contains(offline)) return scopes;
    final bool offered =
        serverScopes is List && serverScopes.map((e) => '$e').contains(offline);
    return offered ? <String>[...scopes, offline] : scopes;
  }

  /// The canonical resource identifier of an MCP server, as RFC 8707 wants
  /// it: no fragment, no trailing slash.
  static String canonicalResource(Uri serverUrl) {
    final path = serverUrl.path.endsWith('/') && serverUrl.path.length > 1
        ? serverUrl.path.substring(0, serverUrl.path.length - 1)
        : serverUrl.path;
    // Built from the origin rather than replaced field by field: replacing
    // a query with an empty string leaves the `?` behind, and a resource
    // identifier with a stray `?#` matches nothing.
    return '${serverUrl.origin}$path';
  }

  /// Pull `resource_metadata="…"` out of a `WWW-Authenticate` challenge.
  static Uri? resourceMetadataUrl(String? wwwAuthenticate) {
    if (wwwAuthenticate == null) return null;
    final match = RegExp(r'resource_metadata="?([^",\s]+)"?')
        .firstMatch(wwwAuthenticate);
    final raw = match?.group(1);
    return raw == null ? null : Uri.tryParse(raw);
  }

  /// The scopes the challenge asks for, if it says.
  static List<String> challengeScopes(String? wwwAuthenticate) {
    if (wwwAuthenticate == null) return const [];
    final match = RegExp(r'scope="([^"]+)"').firstMatch(wwwAuthenticate);
    return match?.group(1)?.split(' ').where((s) => s.isNotEmpty).toList() ??
        const [];
  }

  /// The `error` of a Bearer challenge (`insufficient_scope`,
  /// `invalid_token`), or null.
  static String? challengeError(String? wwwAuthenticate) {
    if (wwwAuthenticate == null) return null;
    return RegExp(r'(?:^|[\s,])error="?([^",\s]+)"?')
        .firstMatch(wwwAuthenticate)
        ?.group(1);
  }

  /// The scopes to ask for in a step-up sign-in (MCP 2026-07-28, "Step-Up
  /// Authorization Flow"): the scopes asked for before plus the scopes the
  /// `insufficient_scope` challenge names, so no earlier permission is lost.
  static List<String> stepUpScopes(String? previousScope, String? challenge) {
    final out = <String>{
      ...?previousScope?.split(' ').where((s) => s.isNotEmpty),
      ...challengeScopes(challenge),
    };
    return out.toList();
  }

  /// Well-known locations for protected resource metadata: the one the
  /// challenge names, then the path-aware and root forms of RFC 9728.
  static List<Uri> resourceMetadataCandidates(
    Uri serverUrl,
    String? wwwAuthenticate,
  ) {
    final fromChallenge = resourceMetadataUrl(wwwAuthenticate);
    final path = serverUrl.path.replaceAll(RegExp(r'/+$'), '');
    return <Uri>[
      ?fromChallenge,
      if (path.isNotEmpty)
        Uri.parse(
          '${serverUrl.origin}/.well-known/oauth-protected-resource$path',
        ),
      Uri.parse('${serverUrl.origin}/.well-known/oauth-protected-resource'),
    ];
  }

  /// Well-known locations for authorization server metadata, in the order
  /// the spec asks clients to try them (MCP 2026-07-28, "Authorization
  /// Server Metadata Discovery"):
  ///
  /// - issuer with a path: OAuth path insertion, OpenID path insertion,
  ///   OpenID path appending;
  /// - issuer without a path: OAuth, then OpenID.
  ///
  /// The OAuth document at the root comes last for an issuer with a path.
  /// The spec does not list it; older servers put it there. Its `issuer`
  /// must still match (see [discover]).
  static List<Uri> authServerMetadataCandidates(Uri issuer) {
    final path = issuer.path.replaceAll(RegExp(r'/+$'), '');
    // Built from the origin: `replace(path:)` keeps a query or fragment of
    // the issuer, and a metadata URL must not carry one.
    final origin = issuer.origin;
    return <Uri>[
      Uri.parse('$origin/.well-known/oauth-authorization-server$path'),
      Uri.parse('$origin/.well-known/openid-configuration$path'),
      if (path.isNotEmpty) ...[
        Uri.parse('$origin$path/.well-known/openid-configuration'),
        Uri.parse('$origin/.well-known/oauth-authorization-server'),
      ],
    ];
  }

  /// Whether the `issuer` a metadata document declares is the issuer whose
  /// well-known URL it was read from. RFC 8414 section 3.3 wants them
  /// identical; one trailing `/` of difference is accepted, because some
  /// protected resource documents list the issuer with it.
  static bool sameIssuer(String declared, String expected) {
    if (declared == expected) return true;
    String strip(String s) =>
        s.endsWith('/') ? s.substring(0, s.length - 1) : s;
    return strip(declared) == strip(expected);
  }

  /// Two hosts of one site (the last two DNS labels agree):
  /// `api.godaddy.com` and `oauth.api.godaddy.com`.
  static bool _sameSite(Uri a, Uri b) {
    List<String> tail(Uri u) {
      final labels = u.host.toLowerCase().split('.');
      return labels.length <= 2 ? labels : labels.sublist(labels.length - 2);
    }

    return a.scheme == b.scheme && tail(a).join('.') == tail(b).join('.');
  }

  /// The metadata of [issuer], validated: the document must declare the
  /// issuer it was looked up for. A document that declares another issuer
  /// is not used. When that other issuer belongs to the same site and
  /// [follow] is set, its own well-known documents are tried once (GoDaddy:
  /// `api.godaddy.com` serves metadata of `oauth.api.godaddy.com`).
  Future<
    ({String issuer, Map<String, dynamic> metadata, Uri authorize, Uri token})?
  >
  _validatedMetadata(
    String issuer, {
    bool follow = true,
    bool strict = true,
  }) async {
    final issuerUri = Uri.tryParse(issuer);
    if (issuerUri == null || !issuerUri.hasScheme || issuerUri.host.isEmpty) {
      return null;
    }
    final other = <String>[];
    for (final url in authServerMetadataCandidates(issuerUri)) {
      final metadata = await _getJson(url);
      if (metadata == null) continue;
      final authorize = _uriOrNull(metadata['authorization_endpoint']);
      final token = _uriOrNull(metadata['token_endpoint']);
      if (authorize == null || token == null) continue;
      final declared = metadata['issuer']?.toString();
      if (declared == null || declared.isEmpty) {
        // RFC 8414 makes `issuer` required. A document without one is
        // taken for the issuer it was looked up for, as before.
        return (
          issuer: issuer,
          metadata: metadata,
          authorize: authorize,
          token: token,
        );
      }
      if (!strict || sameIssuer(declared, issuer)) {
        return (
          issuer: declared,
          metadata: metadata,
          authorize: authorize,
          token: token,
        );
      }
      final declaredUri = Uri.tryParse(declared);
      if (follow &&
          declaredUri != null &&
          declaredUri.host.isNotEmpty &&
          _sameSite(declaredUri, issuerUri) &&
          !other.contains(declared)) {
        other.add(declared);
      }
    }
    for (final next in other) {
      final found = await _validatedMetadata(next, follow: false);
      if (found != null) return found;
    }
    return null;
  }

  /// Find the authorization server behind an MCP endpoint.
  Future<McpAuthServer> discover(
    Uri serverUrl, {
    String? wwwAuthenticate,
  }) async {
    Map<String, dynamic>? resourceMetadata;
    for (final url in resourceMetadataCandidates(serverUrl, wwwAuthenticate)) {
      resourceMetadata = await _getJson(url);
      if (resourceMetadata != null) break;
    }

    final issuers = <String>[
      ...?(resourceMetadata?['authorization_servers'] as List?)?.map(
        (e) => e.toString(),
      ),
      // Servers that skip the metadata document usually are their own
      // authorization server.
      serverUrl.origin,
    ];

    final scopes = <String>[
      ...challengeScopes(wwwAuthenticate),
      ...?(resourceMetadata?['scopes_supported'] as List?)?.map(
        (e) => e.toString(),
      ),
    ];

    final listed = <String>{
      ...?(resourceMetadata?['authorization_servers'] as List?)?.map(
        (e) => e.toString(),
      ),
    };
    for (final issuer in issuers.toSet()) {
      // An issuer the protected resource metadata names is held to its
      // word: the document must declare that issuer. The origin fallback is
      // the 2025-03-26 rule (no metadata, the server is its own
      // authorization server); there the document's own issuer is taken, as
      // before.
      final found = await _validatedMetadata(
        issuer,
        strict: listed.contains(issuer),
      );
      if (found == null) continue;
      final metadata = found.metadata;
      final authorize = found.authorize;
      final token = found.token;
      return McpAuthServer(
        issuer: found.issuer,
        authorizationEndpoint: authorize,
        tokenEndpoint: token,
        clientIdMetadataDocumentSupported:
            metadata['client_id_metadata_document_supported'] == true,
        issParameterSupported:
            metadata['authorization_response_iss_parameter_supported'] == true,
        // Not `Uri.tryParse('')`: that returns an empty URI rather than
        // null, and an empty registration endpoint reads as "this server
        // registers clients" — which is how a server without dynamic
        // registration looked connectable and then failed at the POST.
        registrationEndpoint: _uriOrNull(metadata['registration_endpoint']),
        scopesSupported: _withOfflineAccess(
          scopes.isNotEmpty
              ? scopes.toSet().toList()
              : ((metadata['scopes_supported'] as List?)
                        ?.map((e) => e.toString())
                        .toList() ??
                    const <String>[]),
          metadata['scopes_supported'],
        ),
      );
    }

    throw const McpAuthException(
      'This server did not say where to sign in. It may not support '
      'OAuth, or it may not be an MCP server.',
    );
  }

  // ─── Registration ──────────────────────────────────────────────────────

  /// Get a client id from the authorization server, so no client id has to
  /// be configured per service. In the order MCP 2026-07-28 asks for:
  ///
  /// 1. A Client ID Metadata Document, when the server says it supports one
  ///    and the document is live: the `client_id` is an https URL of ours,
  ///    and the server reads name, logo and redirect URIs from it.
  /// 2. Dynamic client registration (RFC 7591, deprecated in 2026-07-28 but
  ///    what most servers still offer), with the same metadata.
  Future<McpClientCredentials> register(
    McpAuthServer server,
    Uri redirectUri, {
    String? scope,
  }) async {
    if (preferClientIdMetadataDocument &&
        server.clientIdMetadataDocumentSupported &&
        _isLoopbackRedirect(redirectUri) &&
        redirectUri.path == redirectPath) {
      final viaDocument = await clientIdMetadataDocument();
      if (viaDocument != null) return viaDocument;
    }
    return _registerDynamically(server, redirectUri, scope: scope);
  }

  /// A client id that is the URL of a client metadata document, or null when
  /// the document is not served as expected (not deployed yet, switched off
  /// with `OAUTH_CIMD_ENABLED=0` on the api_server, or no network). The
  /// document is read once here: an authorization server that cannot read it
  /// would send the user to an error page, from which the app cannot recover.
  Future<McpClientCredentials?> clientIdMetadataDocument() async {
    final url = newClientIdMetadataDocumentUrl();
    final document = await _getJson(url);
    if (document == null) return null;
    if (document['client_id'] != url.toString()) return null;
    final redirects = document['redirect_uris'];
    if (redirects is! List ||
        !redirects
            .map((e) => '$e')
            .any(
              (r) => _loopbackCompatibleWith(
                Uri.parse('http://localhost$redirectPath'),
              )(r),
            )) {
      return null;
    }
    return McpClientCredentials(
      clientId: url.toString(),
      clientName: clientName,
    );
  }

  Future<McpClientCredentials> _registerDynamically(
    McpAuthServer server,
    Uri redirectUri, {
    String? scope,
  }) async {
    final endpoint = server.registrationEndpoint;
    if (endpoint == null) {
      throw const McpAuthException(
        'This server does not register clients automatically, so it cannot '
        'be added without credentials from its operator.',
      );
    }

    Future<http.Response> post(Map<String, dynamic> body) => _http.post(
      endpoint,
      headers: const {
        'content-type': 'application/json',
        'accept': 'application/json',
      },
      body: jsonEncode(body),
    );

    final metadata = clientMetadata(
      redirectUris: [redirectUri.toString()],
      scope: scope,
    );
    var response = await post(metadata);
    // The spec lets a client retry a refused registration with adjusted
    // metadata. A server that is strict about the fields it knows can refuse
    // the newer ones (`application_type`, the logo and policy links); the
    // body this app sent before CHAT-273 is the safe second try.
    if (response.statusCode == 400) {
      response = await post(<String, dynamic>{
        for (final key in const <String>[
          'client_name',
          'client_uri',
          'redirect_uris',
          'grant_types',
          'response_types',
          'token_endpoint_auth_method',
          'scope',
        ])
          if (metadata.containsKey(key)) key: metadata[key],
      });
    }

    if (response.statusCode >= 400) {
      _logStatus('registration', response.statusCode);
      throw const McpAuthException(
        'The server refused to register this app, so it cannot be connected.',
      );
    }

    final json = jsonDecode(response.body);
    if (json is! Map || json['client_id'] == null) {
      throw const McpAuthException(
        'The server did not finish registering this app. Try again later.',
      );
    }

    // Some servers accept the registration but hand back a fixed set of
    // redirect URIs — an allowlist of a few first-party apps (Namecheap
    // returns Cursor, Claude, VS Code, ChatGPT and the like) — and drop the
    // one we asked for. The loopback address we listen on is never in that
    // list, so the sign-in that follows would redirect to the server's own
    // error page and the app would sit on the callback until it timed out.
    // Catch it here, before any browser opens, and say why.
    //
    // But an exact string match would refuse servers that are fine. A loopback
    // redirect is defined by RFC 8252 §7.3 to carry a VARIABLE port, and the
    // server is allowed to normalise what it registers: Fastmail answers our
    // `http://localhost:49152/mcp/callback` with `http://localhost/mcp/callback`
    // — the port dropped, the host kept. What matters is that the server
    // registered SOME loopback redirect with the same path, because that is
    // the shape of URI it will send the browser back to. A registration whose
    // every entry is a first-party app (a custom scheme, or an https page on
    // the provider's own domain) really cannot send the sign-in to us.
    final registered = (json['redirect_uris'] as List?)
        ?.map((e) => e.toString())
        .toList();
    if (registered != null &&
        registered.isNotEmpty &&
        _isLoopbackRedirect(redirectUri) &&
        !registered.any(_loopbackCompatibleWith(redirectUri))) {
      throw const McpAuthException(
        'This server only signs in a fixed set of apps and will not let this '
        'one receive the sign-in, so it cannot be connected here.',
      );
    }

    final issued = McpClientCredentials.fromJson(
      Map<String, dynamic>.from(json),
    );
    // Recorded as asked: a server that does not echo the name still showed
    // this one on its consent screen.
    return McpClientCredentials(
      clientId: issued.clientId,
      clientSecret: issued.clientSecret,
      clientName: clientName,
    );
  }

  /// True for a redirect URI the app can actually receive a sign-in on: plain
  /// http on a loopback name, any port. That is the whole shape the loopback
  /// listener serves.
  static bool _isLoopbackRedirect(Uri uri) =>
      uri.scheme == 'http' && _isLoopbackHost(uri.host);

  static bool _isLoopbackHost(String host) =>
      host == 'localhost' ||
      host == '127.0.0.1' ||
      host == '[::1]' ||
      host == '::1';

  /// A closure that says whether one registered redirect URI can carry the
  /// sign-in meant for [requested]. Loopback entries match on scheme + host
  /// family + path with the port ignored (RFC 8252 §7.3); anything else must
  /// match exactly, because a non-loopback URI has no variable part.
  static bool Function(String) _loopbackCompatibleWith(Uri requested) {
    final String path = requested.path;
    return (String registeredRaw) {
      final Uri? registered = Uri.tryParse(registeredRaw);
      if (registered == null) return false;
      if (registered.scheme != 'http') return false;
      if (!_isLoopbackHost(registered.host)) return false;
      return registered.path == path;
    };
  }

  // ─── Authorization ─────────────────────────────────────────────────────

  /// Build the URL to open in the browser, with PKCE and the resource the
  /// token is meant for.
  McpAuthorizationRequest buildAuthorizationRequest({
    required McpAuthServer server,
    required McpClientCredentials credentials,
    required Uri redirectUri,
    required String resource,
    List<String> scopes = const [],
  }) {
    final verifier = _randomString(64);
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    final state = _randomString(32);
    final scope = scopes.isEmpty ? null : scopes.toSet().join(' ');

    final url = server.authorizationEndpoint.replace(
      queryParameters: <String, String>{
        ...server.authorizationEndpoint.queryParameters,
        'response_type': 'code',
        'client_id': credentials.clientId,
        'redirect_uri': redirectUri.toString(),
        'state': state,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
        'resource': resource,
        'scope': ?scope,
      },
    );

    return McpAuthorizationRequest(
      url: url,
      state: state,
      codeVerifier: verifier,
      server: server,
      credentials: credentials,
      redirectUri: redirectUri,
      resource: resource,
      scope: scope,
    );
  }

  /// Swap the code from the callback for tokens. Rejects a callback whose
  /// `state` or `iss` does not match what was recorded.
  Future<McpTokens> exchange(
    McpAuthorizationRequest request,
    Uri callback,
  ) async {
    final params = callback.queryParameters;

    // RFC 9207 as MCP 2026-07-28 applies it: a present `iss` must be the
    // recorded issuer (simple string comparison, no normalisation), and a
    // server that promised `iss` must send it. Checked before anything else
    // of the answer is read, errors included.
    final issuer = params['iss'];
    if (issuer != null && issuer != request.server.issuer) {
      throw const McpAuthException(
        'The answer came from a different sign-in server than the one asked.',
      );
    }
    if (issuer == null && request.server.issParameterSupported) {
      throw const McpAuthException(
        'The sign-in answer did not say which server sent it.',
      );
    }
    if (params['state'] != request.state) {
      throw const McpAuthException(
        'The sign-in answer did not match the request.',
      );
    }
    final error = params['error'];
    if (error != null) {
      throw McpAuthException(
        params['error_description'] ?? 'The sign-in was refused.',
      );
    }
    final code = params['code'];
    if (code == null || code.isEmpty) {
      throw const McpAuthException(
        'The server did not finish the sign-in. Sign in again.',
      );
    }

    return _token(request.server, request.credentials, {
      'grant_type': 'authorization_code',
      'code': code,
      'redirect_uri': request.redirectUri.toString(),
      'code_verifier': request.codeVerifier,
      'resource': request.resource,
    });
  }

  /// Trade a refresh token for a fresh access token. Returns null when the
  /// server refuses, which means the reader has to sign in again.
  Future<McpTokens?> refresh({
    required McpAuthServer server,
    required McpClientCredentials credentials,
    required String refreshToken,
    required String resource,
    String? scope,
  }) async {
    try {
      final tokens = await _token(server, credentials, {
        'grant_type': 'refresh_token',
        'refresh_token': refreshToken,
        'resource': resource,
        if (scope != null && scope.isNotEmpty) 'scope': scope,
      });
      // Servers may rotate the refresh token, or keep the old one.
      return tokens.refreshToken == null
          ? McpTokens(
              accessToken: tokens.accessToken,
              refreshToken: refreshToken,
              expiresAt: tokens.expiresAt,
              scope: tokens.scope ?? scope,
            )
          : tokens;
    } on McpAuthException {
      return null;
    }
  }

  Future<McpTokens> _token(
    McpAuthServer server,
    McpClientCredentials credentials,
    Map<String, String> body,
  ) async {
    final response = await _http.post(
      server.tokenEndpoint,
      headers: {
        'content-type': 'application/x-www-form-urlencoded',
        'accept': 'application/json',
        if (credentials.clientSecret case final String secret)
          'authorization':
              'Basic ${base64.encode(utf8.encode('${credentials.clientId}:$secret'))}',
      },
      body: {...body, 'client_id': credentials.clientId},
    );

    if (response.statusCode >= 400) {
      _logStatus('token', response.statusCode);
      throw const McpAuthException(
        'The server did not accept the sign-in. Sign in again.',
      );
    }

    final json = jsonDecode(response.body);
    if (json is! Map || json['access_token'] == null) {
      throw const McpAuthException(
        'The server did not finish the sign-in. Sign in again.',
      );
    }
    return McpTokens.fromTokenResponse(Map<String, dynamic>.from(json));
  }

  Future<Map<String, dynamic>?> _getJson(Uri url) async {
    try {
      final response = await _http
          .get(url, headers: const {'accept': 'application/json'})
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final json = jsonDecode(response.body);
      return json is Map ? Map<String, dynamic>.from(json) : null;
    } catch (_) {
      return null;
    }
  }

  /// An absolute URI, or null for anything that is not one.
  static Uri? _uriOrNull(Object? value) {
    final raw = value?.toString().trim() ?? '';
    if (raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    return (uri != null && uri.hasScheme && uri.host.isNotEmpty) ? uri : null;
  }

  static final Random _random = Random.secure();

  static String _randomString(int length) {
    final bytes = List<int>.generate(length, (_) => _random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '').substring(0, length);
  }
}
