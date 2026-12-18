// lib/features/connectors/mcp/mcp_connection.dart
//
// One MCP server the user has configured, as it is stored and shown.
//
// Only what is not secret lives here. The bearer token stays in secure
// storage, keyed by the same id — see [McpStore]. Ported in shape from
// chuk_chat's McpConnection so the connectors UI is identical, but trimmed to
// what Agents forwards to the Python agent: the live client, the OAuth sign-in
// and tool discovery all run host-side, not on the device.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:chuk_chat/features/connectors/mcp/mcp_catalogue.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_client.dart'
    show mcpToolIsReadOnly;

/// The longest tool name providers accept (`^[a-zA-Z0-9_-]{1,64}$`).
const int kMcpMaxToolName = 64;

/// How a connection proves who it is.
enum McpAuth {
  /// The server signs the user in through the browser and hands back a token
  /// of its own. Every third-party connector works this way. On Agents the
  /// host runs that sign-in; the device only records that the server is
  /// wanted. When a token is present it is forwarded to the host.
  oauth,

  /// The server is fronted by our own API, so the account is already signed
  /// in: the app session is the credential, resolved host-side. No
  /// per-connection token is stored on the device.
  appSession,

  /// The user supplies their own credentials — an API key, a project id — and
  /// the server takes them as query parameters on the endpoint URL, not
  /// through a browser sign-in. The values are secret, so they live in secure
  /// storage keyed by the connection id; the stored [McpConnection.url] stays
  /// the plain base URL. [McpStore.forwardPayloads] adds them to the URL only
  /// in the frame it forwards to the host.
  apiKey;

  static McpAuth parse(String? raw) {
    for (final value in McpAuth.values) {
      if (value.name == raw) return value;
    }
    return McpAuth.oauth;
  }
}

/// What kind of failure the host reported for a connector (`error_kind` in
/// the `mcp_tools` frame, docs/WIRE_CONTRACT.md). The host sets it from the
/// structure of the failure, so the app never reads the error text to decide.
enum McpErrorKind {
  /// The server refused the sign-in and the host could not renew it. Only a
  /// new sign-in on this device helps.
  auth,

  /// The server did not answer (connect error, timeout).
  network,

  /// Anything else, and every report of an older host that does not say.
  other;

  static McpErrorKind parse(String? raw) {
    for (final value in McpErrorKind.values) {
      if (value.name == raw) return value;
    }
    return McpErrorKind.other;
  }
}

/// One tool a server offers. Kept minimal because Agents discovers the live
/// tool list host-side; this only carries what the connectors UI shows.
class McpTool {
  const McpTool({
    required this.name,
    this.description = '',
    this.inputSchema = const <String, dynamic>{},
    this.readOnly = false,
  });

  final String name;
  final String description;

  /// The server marks the tool read-only (`mcpToolIsReadOnly`): its calls may
  /// run beside other read-only calls of the same round.
  final bool readOnly;

  /// The tool's JSON-Schema parameters, exactly as the server published them.
  ///
  /// RESTORED from upstream (`features/connectors/mcp/mcp_client.dart`, same class name and
  /// same `'inputSchema'` wire key). `features/connectors/mcp/mcp_tool_bridge.dart` hands
  /// it to `ClientTool.parameters`; without it every MCP tool reaches the model
  /// with no arguments at all. Defaulted so the Agents call sites that build a
  /// tool from name + description keep compiling, and `fromJson` tolerates a
  /// stored mirror row written before the field existed.
  final Map<String, dynamic> inputSchema;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'description': description,
    'inputSchema': inputSchema,
    if (readOnly) 'readOnly': true,
  };

  static McpTool fromJson(Map<String, dynamic> json) => McpTool(
    name: (json['name'] ?? '').toString(),
    description: (json['description'] ?? '').toString(),
    inputSchema: json['inputSchema'] is Map
        ? Map<String, dynamic>.from(json['inputSchema'] as Map)
        : const <String, dynamic>{},
    readOnly: mcpToolIsReadOnly(json),
  );
}

/// A configured MCP server. The non-secret config; the token or the API
/// credentials live in secure storage under `mcp_secrets_<id>`.
class McpConnection {
  const McpConnection({
    required this.id,
    required this.name,
    required this.url,
    this.description = '',
    this.iconUrl,
    this.tools = const <McpTool>[],
    this.addedByHand = false,
    this.auth = McpAuth.oauth,
    this.checkedAt,
    this.lastError,
    this.lastErrorKind,
  });

  final String id;
  final String name;
  final String url;
  final String description;

  /// An icon the catalogue entry named, if any. Falls back to a favicon.
  final String? iconUrl;

  /// The tools the server offered, as the host reported them (`mcp_tools`).
  /// This device never dials the server itself.
  final List<McpTool> tools;

  /// When the host last answered about this connector. Null means nobody has
  /// asked yet — which is NOT the same as a server with no tools, and the list
  /// must not show those two the same way.
  final DateTime? checkedAt;

  /// Why the host could not use this connector, as it reported it. Null when
  /// the last check succeeded.
  final String? lastError;

  /// What kind of failure [lastError] is. Null when there is no error; read
  /// it through [errorKind], which falls back to [McpErrorKind.other].
  final McpErrorKind? lastErrorKind;

  /// The kind of the last error, or null when the last check succeeded.
  McpErrorKind? get errorKind =>
      lastError == null ? null : (lastErrorKind ?? McpErrorKind.other);

  /// True when the user typed the URL instead of picking a connector.
  final bool addedByHand;

  /// Where the token for this server comes from.
  final McpAuth auth;

  /// The icon to show: the named icon, else the site favicon.
  String get icon => iconUrl ?? McpCatalogueEntry.faviconFor(url);

  McpConnection copyWith({
    String? name,
    String? url,
    String? description,
    String? iconUrl,
    List<McpTool>? tools,
    McpAuth? auth,
    DateTime? checkedAt,
    // Explicit, because "no error any more" is a value and `null` cannot say
    // it through the usual `?? this.lastError`.
    bool clearError = false,
    String? lastError,
    McpErrorKind? lastErrorKind,
  }) => McpConnection(
    id: id,
    name: name ?? this.name,
    url: url ?? this.url,
    description: description ?? this.description,
    iconUrl: iconUrl ?? this.iconUrl,
    tools: tools ?? this.tools,
    addedByHand: addedByHand,
    auth: auth ?? this.auth,
    checkedAt: checkedAt ?? this.checkedAt,
    lastError: clearError ? null : (lastError ?? this.lastError),
    lastErrorKind: clearError ? null : (lastErrorKind ?? this.lastErrorKind),
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'url': url,
    'description': description,
    'icon_url': iconUrl,
    'added_by_hand': addedByHand,
    'auth': auth.name,
    'tools': <Map<String, dynamic>>[for (final t in tools) t.toJson()],
    if (checkedAt != null) 'checked_at': checkedAt!.toIso8601String(),
    if (lastError != null) 'last_error': lastError,
    if (lastError != null && lastErrorKind != null)
      'last_error_kind': lastErrorKind!.name,
  };

  static McpConnection fromJson(Map<String, dynamic> json) => McpConnection(
    id: (json['id'] ?? '').toString(),
    name: (json['name'] ?? '').toString(),
    url: (json['url'] ?? '').toString(),
    description: (json['description'] ?? '').toString(),
    iconUrl: json['icon_url']?.toString(),
    addedByHand: json['added_by_hand'] == true,
    auth: McpAuth.parse(json['auth']?.toString()),
    tools: <McpTool>[
      for (final tool in (json['tools'] as List? ?? const []))
        if (tool is Map) McpTool.fromJson(Map<String, dynamic>.from(tool)),
    ],
    checkedAt: DateTime.tryParse('${json['checked_at'] ?? ''}'),
    lastError: (json['last_error'] as String?)?.trim().isEmpty ?? true
        ? null
        : json['last_error'] as String,
    lastErrorKind: json['last_error_kind'] == null
        ? null
        : McpErrorKind.parse(json['last_error_kind']?.toString()),
  );

  /// The name a model sees for [tool] on this server. Prefixed, because two
  /// servers may both offer `search`, and capped at 64 characters.
  ///
  /// A name that is already clean and fits is returned as is, so saved
  /// names do not change. When sanitising or the 64-character cap loses
  /// information, `_` + 8 hex characters of sha256(`id/tool`) are appended,
  /// so `get design/context` and `get_design_context` (or two long names
  /// with the same first 64 characters) cannot collide. Same idea as
  /// `tool_name` in `agents/runtime/.../mcp_client.py`.
  String toolNameFor(String tool) {
    final raw = '${id}_$tool';
    final sanitized = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    if (sanitized == raw && raw.length <= kMcpMaxToolName) return raw;
    final digest = sha256
        .convert(utf8.encode('$id/$tool'))
        .toString()
        .substring(0, 8);
    final keep = kMcpMaxToolName - digest.length - 1;
    final stem = sanitized.length <= keep
        ? sanitized
        : sanitized.substring(0, keep);
    return '${stem}_$digest';
  }

  /// The shape the Python agent needs to reach this server (WS-D forwards it
  /// inside the sealed task frame): `{id, name, url, auth, access_token?}`.
  ///
  /// [id] is carried so the host can name this exact connector when it sends
  /// credentials back (`mcp_credentials`, docs/WIRE_CONTRACT.md). [name] is a
  /// display name and two connectors may share one; the id cannot collide.
  ///
  /// [accessToken] is the resolved bearer for an [McpAuth.oauth] connection,
  /// read from secure storage by [McpStore]. An [McpAuth.appSession]
  /// connection carries no token — the host resolves the account credential.
  ///
  /// An [McpAuth.apiKey] connection is not forwarded through this method; the
  /// store builds its frame from the credentialed URL instead — see
  /// [McpStore.forwardPayloads].
  Map<String, dynamic> toForwardJson({String? accessToken}) {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'url': url,
      'auth': auth.name,
      if (auth == McpAuth.oauth &&
          accessToken != null &&
          accessToken.isNotEmpty)
        'access_token': accessToken,
    };
  }
}
