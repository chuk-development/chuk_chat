/// The login vault of the host (docs/WIRE_CONTRACT.md, "Login vault for the
/// browser").
///
/// The user saves a login for one site; the host keeps it encrypted and the
/// agent's browser fills it in through a placeholder. The model never sees
/// the password, the TOTP key or the code.
///
/// This app never keeps a password or a TOTP key: [AgentsLoginVault.save]
/// puts them straight into the sealed `login_vault_set` frame and holds no
/// copy in a field, a cache, a log or Supabase. What the app keeps is the
/// public list the host sends back ([AgentsLoginEntry]).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/agents/relay/agents_reply_frames.dart';

/// One saved login as the host shows it. Never a password or a TOTP key.
@immutable
class AgentsLoginEntry {
  const AgentsLoginEntry({
    required this.id,
    required this.origin,
    required this.username,
    this.label,
    this.hasTotp = false,
    this.createdAt,
    this.lastUsedAt,
  });

  final String id;
  final String origin;
  final String username;
  final String? label;
  final bool hasTotp;
  final DateTime? createdAt;

  /// Null until the host filled the login the first time.
  final DateTime? lastUsedAt;

  /// Reads one public entry. Null when the id, the origin or the username
  /// is missing: such a row cannot be edited or deleted.
  static AgentsLoginEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? id = raw['id'];
    final Object? origin = raw['origin'];
    final Object? username = raw['username'];
    if (id is! String || id.isEmpty) return null;
    if (origin is! String || origin.isEmpty) return null;
    if (username is! String) return null;
    final Object? label = raw['label'];
    return AgentsLoginEntry(
      id: id,
      origin: origin,
      username: username,
      label: label is String && label.trim().isNotEmpty ? label.trim() : null,
      hasTotp: raw['has_totp'] == true,
      createdAt: _millis(raw['created_at']),
      lastUsedAt: _millis(raw['last_used_at']),
    );
  }

  static DateTime? _millis(Object? value) =>
      value is num ? DateTime.fromMillisecondsSinceEpoch(value.toInt()) : null;
}

/// One `login_vault` reply: the full public list, and what the request did.
@immutable
class AgentsLoginVaultReply {
  const AgentsLoginVaultReply({
    this.entries = const <AgentsLoginEntry>[],
    this.saved,
    this.deleted,
    this.error,
  });

  final List<AgentsLoginEntry> entries;

  /// The public entry, after a `login_vault_set`.
  final AgentsLoginEntry? saved;

  /// The id, after a `login_vault_delete`.
  final String? deleted;

  /// The host's short text when it refused the frame.
  final String? error;

  bool get ok => error == null;

  static AgentsLoginVaultReply fromPayload(Map<String, dynamic> payload) {
    final Object? raw = payload['entries'];
    final Object? deleted = payload['deleted'];
    final Object? error = payload['error'];
    return AgentsLoginVaultReply(
      entries: <AgentsLoginEntry>[
        if (raw is List)
          for (final Object? row in raw)
            if (AgentsLoginEntry.fromJson(row) case final AgentsLoginEntry e) e,
      ],
      saved: AgentsLoginEntry.fromJson(payload['saved']),
      deleted: deleted is String && deleted.isNotEmpty ? deleted : null,
      error: error is String && error.trim().isNotEmpty ? error.trim() : null,
    );
  }
}

/// The origin the host keeps for [input] (`scheme://host[:port]`, lower
/// case, no default port, no path), or null when the host would refuse it:
/// only `https`, and `http` only for `localhost`, `127.0.0.1` and `::1`.
/// A bare host name (`github.com`) is read as `https://github.com`.
String? loginOriginOf(String input) {
  String text = input.trim();
  if (text.isEmpty) return null;
  if (!text.contains('://')) text = 'https://$text';
  final Uri? uri = Uri.tryParse(text);
  if (uri == null) return null;
  final String scheme = uri.scheme.toLowerCase();
  final String host = uri.host.toLowerCase();
  if (host.isEmpty) return null;
  const Set<String> local = <String>{'localhost', '127.0.0.1', '::1'};
  if (scheme != 'https' && !(scheme == 'http' && local.contains(host))) {
    return null;
  }
  final int port = uri.hasPort ? uri.port : 0;
  final bool defaultPort =
      !uri.hasPort ||
      (scheme == 'https' && port == 443) ||
      (scheme == 'http' && port == 80);
  final String shownHost = host.contains(':') ? '[$host]' : host;
  return defaultPort ? '$scheme://$shownHost' : '$scheme://$shownHost:$port';
}

/// The app side of the vault: the list as the host last sent it, and the
/// three requests.
class AgentsLoginVault extends ChangeNotifier {
  AgentsLoginVault({
    AgentsFrameSender? send,
    AgentsReplyFrames? replies,
    this.timeout = const Duration(seconds: 20),
  }) : _sendFrame = send,
       _replies = replies ?? AgentsReplyFrames.instance;

  static final AgentsLoginVault instance = AgentsLoginVault();

  final AgentsFrameSender? _sendFrame;
  final AgentsReplyFrames _replies;
  final Duration timeout;

  List<AgentsLoginEntry> _entries = const <AgentsLoginEntry>[];
  bool _loaded = false;

  /// The public list from the newest reply.
  List<AgentsLoginEntry> get entries => _entries;

  /// True once a reply came in.
  bool get loaded => _loaded;

  /// `login_vault_list`.
  Future<AgentsLoginVaultReply> refresh() => _request(
    <String, dynamic>{'type': 'login_vault_list'},
    // An old host's untagged answer: any `login_vault` frame is a list.
    legacyAccepts: (_) => true,
  );

  /// `login_vault_set`. [password] and [totpSecret] go into the frame and
  /// nowhere else. [totpSecret]: [keepTotp] leaves the key out (the host
  /// keeps the stored key), an empty text or [removeTotp] sends `null`.
  /// [label] null leaves the stored label.
  Future<AgentsLoginVaultReply> save({
    required String origin,
    required String username,
    required String password,
    String? totpSecret,
    bool removeTotp = false,
    String? label,
  }) {
    final String? totp = totpSecret?.trim();
    return _request(
      <String, dynamic>{
        'type': 'login_vault_set',
        'origin': origin.trim(),
        'username': username.trim(),
        'password': password,
        if (removeTotp)
          'totp_secret': null
        else if (totp != null && totp.isNotEmpty)
          'totp_secret': totp,
        if (label != null) 'label': label.trim(),
      },
      // An old host's untagged answer to a set says `saved` or `error`; a
      // bare list is the answer to some other frame.
      legacyAccepts: (Map<String, dynamic> r) =>
          r['saved'] != null || r['error'] != null,
    );
  }

  /// `login_vault_delete`.
  Future<AgentsLoginVaultReply> delete(String id) => _request(
    <String, dynamic>{'type': 'login_vault_delete', 'id': id},
    legacyAccepts: (Map<String, dynamic> r) =>
        r['deleted'] != null || r['error'] != null,
  );

  int _seq = 0;

  /// True once a reply carried a `request_id`: this host echoes it, so
  /// requests may overlap.
  bool _hostEchoes = false;

  /// The tail of the serialised requests (an old host only, see [_request]).
  /// Null when none is in flight. Never a future made ahead of time: one
  /// made in another zone (the constructor's) would run its callbacks there.
  Future<void>? _chain;

  /// Sends [frame] tagged with a fresh `request_id` and waits for the reply
  /// that echoes it. A reply with another id is someone else's answer.
  ///
  /// An old host answers without an id. Then requests go out one at a time
  /// (the only reply in flight is ours), and a reply counts only when
  /// [legacyAccepts] says it has the shape of our answer: a list reply that
  /// lands while a save waits must not read as "saved".
  Future<AgentsLoginVaultReply> _request(
    Map<String, dynamic> frame, {
    required bool Function(Map<String, dynamic> reply) legacyAccepts,
  }) {
    if (_hostEchoes) return _requestNow(frame, legacyAccepts);
    final Future<void>? previous = _chain;
    final Future<AgentsLoginVaultReply> mine = previous == null
        ? _requestNow(frame, legacyAccepts)
        : previous.then((_) => _requestNow(frame, legacyAccepts));
    final Future<void> tail = mine.then<void>((_) {}, onError: (_) {});
    _chain = tail;
    tail.whenComplete(() {
      if (identical(_chain, tail)) _chain = null;
    });
    return mine;
  }

  Future<AgentsLoginVaultReply> _requestNow(
    Map<String, dynamic> frame,
    bool Function(Map<String, dynamic> reply) legacyAccepts,
  ) async {
    final String requestId =
        'lv-${DateTime.now().microsecondsSinceEpoch}-${_seq++}';
    final Map<String, dynamic> payload;
    try {
      payload = await _replies.request(
        <String, dynamic>{...frame, 'request_id': requestId},
        replyType: 'login_vault',
        send: _sendFrame,
        timeout: timeout,
        matches: (Map<String, dynamic> reply) {
          final Object? echoed = reply['request_id'];
          if (echoed is String && echoed.isNotEmpty) {
            _hostEchoes = true;
            return echoed == requestId;
          }
          return legacyAccepts(reply);
        },
      );
    } on AgentsReplyTimeout {
      if (kDebugMode) debugPrint('[login-vault] no reply');
      return const AgentsLoginVaultReply(error: kLoginVaultNoReply);
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[login-vault] send failed (${error.runtimeType})');
      }
      return const AgentsLoginVaultReply(error: kLoginVaultNotConnected);
    }
    final AgentsLoginVaultReply reply = AgentsLoginVaultReply.fromPayload(
      payload,
    );
    // The reply always holds the full public list, also next to an error.
    if (payload['entries'] is List) {
      _entries = List<AgentsLoginEntry>.unmodifiable(reply.entries);
      _loaded = true;
      notifyListeners();
    }
    return reply;
  }

  /// Sign-out or tests: forget the list.
  void clear() {
    _entries = const <AgentsLoginEntry>[];
    _loaded = false;
    // The next host may be an old one again.
    _hostEchoes = false;
    notifyListeners();
  }
}

/// Marker errors the page translates; the host's own texts are shown as
/// they are.
const String kLoginVaultNotConnected = 'login_vault:not_connected';
const String kLoginVaultNoReply = 'login_vault:no_reply';

/// A TOTP key read from an `otpauth://totp/...` URI (the QR code of a
/// site's 2FA setup). The rules follow the host's `parse_totp_secret`
/// (`agents/runtime/src/chuk_agents_runtime/login_vault.py`), so what the app
/// accepts the host accepts too.
@immutable
class OtpauthKey {
  const OtpauthKey({
    required this.secret,
    required this.source,
    this.issuer,
    this.account,
    this.digits = 6,
    this.period = 30,
    this.algorithm = 'sha1',
  });

  /// The base32 key: upper case, no spaces, no padding.
  final String secret;

  /// The URI as the user gave it (trimmed).
  final String source;
  final String? issuer;
  final String? account;
  final int digits;
  final int period;
  final String algorithm;

  /// Six digits, 30 seconds, SHA-1: the bare key says it all.
  bool get isDefault => digits == 6 && period == 30 && algorithm == 'sha1';

  /// What goes into the 2FA field: the bare key, or the whole URI when it
  /// sets other digits, period or algorithm (the host reads those from it).
  String get fieldValue => isDefault ? secret : source;

  /// "GitHub (octo@example.com)", "GitHub", "octo@example.com" or "".
  String get displayName {
    final String? i = issuer;
    final String? a = account;
    if (i != null && a != null) return '$i ($a)';
    return i ?? a ?? '';
  }
}

final RegExp _base32 = RegExp(r'^[A-Z2-7]+=*$');

/// The key in [text] as the host keeps it (upper case, no spaces or dashes,
/// no padding), or null when it is not base32.
String? normalizeTotpKey(String text) {
  final String key = text.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
  if (key.isEmpty || !_base32.hasMatch(key)) return null;
  final String bare = key.replaceAll('=', '');
  return bare.isEmpty ? null : bare;
}

/// Reads an `otpauth://totp/<label>?secret=...&issuer=...` URI. Null for
/// anything else: another scheme, `hotp`, no or a bad secret, digits outside
/// 6..10, a period of 0 or less, or an algorithm other than SHA-1/256/512.
OtpauthKey? parseOtpauthUri(String text) {
  final String source = text.trim();
  if (!source.toLowerCase().startsWith('otpauth://')) return null;
  final Uri? uri = Uri.tryParse(source);
  if (uri == null || uri.host.toLowerCase() != 'totp') return null;
  final Map<String, String> query = <String, String>{
    for (final MapEntry<String, List<String>> e
        in uri.queryParametersAll.entries)
      if (e.value.isNotEmpty) e.key.toLowerCase(): e.value.last,
  };
  final String? secret = normalizeTotpKey(query['secret'] ?? '');
  if (secret == null) return null;
  final int? digits = int.tryParse(query['digits'] ?? '6');
  final int? period = int.tryParse(query['period'] ?? '30');
  final String algorithm = (query['algorithm'] ?? 'sha1').toLowerCase();
  if (digits == null || digits < 6 || digits > 10) return null;
  if (period == null || period <= 0) return null;
  if (!const <String>{'sha1', 'sha256', 'sha512'}.contains(algorithm)) {
    return null;
  }
  // The label: "Issuer:account" or "account", percent-encoded.
  String label = uri.path.startsWith('/') ? uri.path.substring(1) : uri.path;
  try {
    label = Uri.decodeComponent(label);
  } on ArgumentError {
    // Kept as it is.
  }
  String? labelIssuer;
  String account = label.trim();
  final int colon = account.indexOf(':');
  if (colon >= 0) {
    labelIssuer = account.substring(0, colon).trim();
    account = account.substring(colon + 1).trim();
  }
  final String issuer = (query['issuer'] ?? labelIssuer ?? '').trim();
  return OtpauthKey(
    secret: secret,
    source: source,
    issuer: issuer.isEmpty ? null : issuer,
    account: account.isEmpty ? null : account,
    digits: digits,
    period: period,
    algorithm: algorithm,
  );
}
