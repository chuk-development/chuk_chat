/// Client for the server half of an inbound webhook (docs/WIRE_CONTRACT.md,
/// "Inbound webhooks"; api_server `CLAUDE.md`, "Agents webhooks").
///
/// The server makes the secret URL and pushes each call to the host. The app
/// creates the server row first, then the host's `automation_create` with
/// `kind: "webhook"`. When the host refuses the row, the server row is
/// deleted again, so no URL is left that starts nothing. A delete that fails
/// is queued and tried again ([WebhookRollbackQueue]).
///
/// The URL is the credential. It comes back from `POST` only, once. It is
/// never logged here and never sent anywhere else. This device keeps a
/// sealed copy to show it again ([AgentsWebhookUrlStore], CHAT-199).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/core/errors/user_error.dart';
import 'package:chuk_chat/features/agents/mail/agent_mail_service.dart'
    show AgentMailTokenSource, supabaseAgentMailToken;
import 'package:chuk_chat/features/agents/relay/agents_cloud_relay.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/services/agents_webhook_url_store.dart';
import 'package:chuk_chat/core/network/api_config_service.dart';
import 'package:chuk_chat/features/automations/services/agents_automation.dart';
import 'package:chuk_chat/features/automations/services/automations_source.dart';

/// A failed webhook request. [statusCode] is 0 when the server was not
/// reached; [code] is the server's `detail` (`too_many_webhooks`,
/// `not_found`, `invalid_device_id`, ...) or a local code.
class AgentsWebhookException implements HttpStatusException {
  const AgentsWebhookException(this.statusCode, this.code);

  @override
  final int statusCode;
  final String code;

  static const String notSignedIn = 'not_signed_in';
  static const String network = 'network';
  static const String badResponse = 'bad_response';

  bool get tooMany => statusCode == 429 && code == 'too_many_webhooks';
  bool get notFound => statusCode == 404;

  @override
  String toString() => 'AgentsWebhookException($statusCode): $code';
}

/// One server webhook row (`GET /v1/agents/webhooks`). Never the secret.
@immutable
class AgentsWebhook {
  const AgentsWebhook({
    required this.id,
    this.secretPrefix,
    this.deviceId,
    this.agentId,
    this.enabled = true,
    this.createdAt,
    this.lastHitAt,
  });

  /// The row uuid. The host's automation spec names it as `webhook_id`.
  final String id;

  /// The first characters of the secret, for the user to tell rows apart.
  final String? secretPrefix;
  final String? deviceId;
  final String? agentId;
  final bool enabled;
  final DateTime? createdAt;
  final DateTime? lastHitAt;

  static AgentsWebhook? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    String? text(Object? v) => v is String && v.isNotEmpty ? v : null;
    DateTime? time(Object? v) =>
        v is String ? DateTime.tryParse(v)?.toLocal() : null;
    return AgentsWebhook(
      id: id.toLowerCase(),
      secretPrefix: text(raw['secret_prefix']),
      deviceId: text(raw['device_id']),
      agentId: text(raw['agent_id']),
      enabled: raw['enabled'] != false,
      createdAt: time(raw['created_at']),
      lastHitAt: time(raw['last_hit_at']),
    );
  }

  AgentsWebhook copyWith({bool? enabled}) => AgentsWebhook(
    id: id,
    secretPrefix: secretPrefix,
    deviceId: deviceId,
    agentId: agentId,
    enabled: enabled ?? this.enabled,
    createdAt: createdAt,
    lastHitAt: lastHitAt,
  );
}

/// The answer of `POST /v1/agents/webhooks`: the row and, this one time,
/// the URL.
@immutable
class AgentsWebhookCreated {
  const AgentsWebhookCreated({required this.webhook, required this.url});

  final AgentsWebhook webhook;

  /// The secret URL. Shown to the user once; never logged.
  final String url;
}

/// `GET` / `POST` / `PATCH` / `DELETE` on `/v1/agents/webhooks`.
class AgentsWebhooksService {
  AgentsWebhooksService({
    this.client,
    this.baseUrl,
    AgentMailTokenSource? token,
    this.timeout = const Duration(seconds: 15),
    this.urlCopies,
  }) : _token = token ?? supabaseAgentMailToken;

  static final AgentsWebhooksService instance = AgentsWebhooksService();

  /// Injected by tests; null opens one client per call.
  final http.Client? client;

  /// Null = [ApiConfigService.apiBaseUrl].
  final String? baseUrl;
  final AgentMailTokenSource _token;
  final Duration timeout;

  /// This device's sealed URL copies (CHAT-199). Null = the app's.
  final AgentsWebhookUrlStore? urlCopies;

  /// The store the URL copies of this service live in.
  AgentsWebhookUrlStore get urlStore =>
      urlCopies ?? AgentsWebhookUrlStore.instance;

  static const String _root = '/v1/agents/webhooks';

  Uri _uri([String path = '']) =>
      Uri.parse('${baseUrl ?? ApiConfigService.apiBaseUrl}$_root$path');

  /// Makes a server webhook for [deviceId] (the host's relay executor id)
  /// and [agentId] (the roster agent). Either may be null.
  Future<AgentsWebhookCreated> create({
    String? deviceId,
    String? agentId,
  }) async {
    final Map<String, dynamic> json = _json(
      await _send(
        'POST',
        _uri(),
        body: <String, dynamic>{
          if (deviceId != null && deviceId.isNotEmpty) 'device_id': deviceId,
          if (agentId != null && agentId.isNotEmpty) 'agent_id': agentId,
        },
      ),
    );
    final AgentsWebhook? webhook = AgentsWebhook.fromJson(json);
    final Object? url = json['url'];
    if (webhook == null || url is! String || url.isEmpty) {
      throw const AgentsWebhookException(0, AgentsWebhookException.badResponse);
    }
    return AgentsWebhookCreated(webhook: webhook, url: url);
  }

  /// Every server webhook of the user, oldest first.
  Future<List<AgentsWebhook>> list() async {
    final Object? rows = _json(await _send('GET', _uri()))['webhooks'];
    return <AgentsWebhook>[
      if (rows is List)
        for (final Object? row in rows)
          if (AgentsWebhook.fromJson(row) case final AgentsWebhook hook) hook,
    ];
  }

  /// Turns a server webhook on or off. Off: the server answers the hook URL
  /// with 404 and pushes nothing.
  Future<AgentsWebhook> setEnabled(String id, bool enabled) async {
    final AgentsWebhook? hook = AgentsWebhook.fromJson(
      _json(
        await _send(
          'PATCH',
          _uri('/${Uri.encodeComponent(id)}'),
          body: <String, dynamic>{'enabled': enabled},
        ),
      ),
    );
    if (hook == null) {
      throw const AgentsWebhookException(0, AgentsWebhookException.badResponse);
    }
    return hook;
  }

  /// Deletes a server webhook. A row that is already gone (404) counts as
  /// deleted. Either way this device's copy of its URL goes too (CHAT-199).
  Future<void> delete(String id) async {
    try {
      await _send('DELETE', _uri('/${Uri.encodeComponent(id)}'));
    } on AgentsWebhookException catch (error) {
      if (!error.notFound) rethrow;
    }
    await urlStore.remove(id);
  }

  Future<http.Response> _send(String method, Uri uri, {Object? body}) async {
    final String? token = await _token();
    if (token == null || token.isEmpty) {
      throw const AgentsWebhookException(
        401,
        AgentsWebhookException.notSignedIn,
      );
    }
    final http.Request request = http.Request(method, uri)
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final bool owned = client == null;
    final http.Client transport = client ?? http.Client();
    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await transport.send(request).timeout(timeout),
      ).timeout(timeout);
    } catch (error) {
      if (kDebugMode) {
        debugPrint('agent webhooks: $method failed (${error.runtimeType})');
      }
      throw const AgentsWebhookException(0, AgentsWebhookException.network);
    } finally {
      if (owned) transport.close();
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (kDebugMode) {
        debugPrint('agent webhooks: $method -> ${response.statusCode}');
      }
      throw AgentsWebhookException(response.statusCode, _detail(response));
    }
    return response;
  }

  static String _detail(http.Response response) {
    try {
      final Object? data = jsonDecode(response.body);
      if (data is Map) {
        final Object? detail = data['detail'];
        if (detail is String && detail.isNotEmpty) return detail;
        if (detail is Map && detail['code'] is String) {
          return detail['code'] as String;
        }
      }
    } catch (_) {}
    return 'http_${response.statusCode}';
  }

  static Map<String, dynamic> _json(http.Response response) {
    try {
      final Object? data = jsonDecode(response.body);
      if (data is Map<String, dynamic>) return data;
    } catch (_) {}
    throw AgentsWebhookException(
      response.statusCode,
      AgentsWebhookException.badResponse,
    );
  }
}

/// The host's relay executor id: the `device_id` a server webhook routes to.
/// Null when no cloud pairing is stored. [hostId] picks the computer
/// (CHAT-177); null takes the computer used last.
Future<String?> agentsHostRelayDeviceId([
  AgentsPairingStore? store,
  String? hostId,
]) async {
  try {
    final AgentsStoredPairing? pairing = await (store ?? AgentsPairingStore())
        .loadPairing(hostId: hostId);
    if (pairing == null) return null;
    final String? id = AgentsCloudRelayAddress.tryParse(pairing.hostUrl)
        ?.targetDeviceId;
    if (id == null || id.isEmpty || id == 'cowork-host') return null;
    return id;
  } catch (_) {
    return null;
  }
}

/// The roster agent id a thread belongs to. One permanent session per agent:
/// its key IS the agent id; a forked thread (`<key>:fork:<hex>`) belongs to
/// the agent it was forked from. Null when the key cannot be an agent id
/// (the server's rule: 1-256 characters, no control characters, no `/`).
String? webhookAgentIdFor(String sessionKey) {
  String id = sessionKey.trim();
  final int fork = id.indexOf(':fork:');
  if (fork > 0) id = id.substring(0, fork);
  if (id.isEmpty || id.length > 256) return null;
  if (id.contains('/')) return null;
  if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(id)) return null;
  return id;
}

/// What [createWebhookAutomation] ended with.
@immutable
class WebhookCreateResult {
  const WebhookCreateResult.saved({
    required AgentsAutomation this.automation,
    required String this.url,
    required String this.webhookId,
  }) : error = null,
       serverCode = null,
       rollbackFailed = false;

  const WebhookCreateResult.failed(
    this.error, {
    this.serverCode,
    this.rollbackFailed = false,
  }) : automation = null,
       url = null,
       webhookId = null;

  /// Set when the server webhook could not be made: the server's code
  /// (`too_many_webhooks`, `network`, ...). Null for a host refusal.
  final String? serverCode;

  final AgentsAutomation? automation;

  /// The secret URL, to show ONCE.
  final String? url;
  final String? webhookId;

  /// Why it failed: the host's own words, or a server code.
  final String? error;

  /// The server webhook of a failed create could not be deleted yet. It is
  /// queued and deleted on a later try; the user is told so.
  final bool rollbackFailed;

  bool get ok => automation != null;
}

/// Sends `automation_create`; the default is [AutomationsSource.create].
typedef WebhookAutomationCreator = Future<AutomationSaveResult> Function({
  required String sessionKey,
  required String kind,
  required Object spec,
  required String prompt,
  String? name,
  bool notifyOnChange,
  bool allowChaining,
  Object? catchUp,
});

/// The two-step create of a webhook automation (docs/WIRE_CONTRACT.md,
/// "Inbound webhooks", App work 1 and 2): the server webhook first, then
/// the host's row with `spec.webhook_id` = the server's row id. A host
/// refusal (or no answer) deletes the server webhook again.
///
/// No answer is not a refusal: the host may still save the row, and its
/// `automation_saved` arrive after the wait ran out. The choice made here:
/// the server webhook is deleted all the same (its URL was never shown, so
/// nobody could call it), and [WebhookRollbackQueue] watches for a host row
/// that names its id and cancels it. Keeping the server row instead would
/// need the URL shown later, and the server returns it only once.
Future<WebhookCreateResult> createWebhookAutomation({
  required String sessionKey,
  required String prompt,
  String? name,
  bool notifyOnChange = false,
  bool allowChaining = false,
  Object? catchUp,
  Object? filter,
  int debounceSeconds = kWebhookDefaultDebounce,
  int maxWaitSeconds = kWebhookDefaultMaxWait,
  String? signingSecret,
  AgentsWebhooksService? service,
  Future<String?> Function()? deviceId,
  WebhookAutomationCreator? createAutomation,
  AutomationsSource? source,
  WebhookRollbackQueue? rollback,
  AgentsWebhookUrlStore? urlStore,
}) async {
  final AgentsWebhooksService api = service ?? AgentsWebhooksService.instance;
  final WebhookRollbackQueue queue = rollback ?? WebhookRollbackQueue.instance;
  // Server webhooks an earlier rollback could not delete go first.
  await queue.retryDeletes(api);
  final AgentsWebhookCreated created;
  try {
    created = await api.create(
      // The computer on screen: the automation goes to the same host
      // (AutomationsSource sends over the primary link, CHAT-177).
      deviceId:
          await (deviceId ??
              () => agentsHostRelayDeviceId(
                null,
                AgentsRelayLinks.instance.primaryHostId,
              ))(),
      agentId: webhookAgentIdFor(sessionKey),
    );
  } on AgentsWebhookException catch (error) {
    return WebhookCreateResult.failed(error.code, serverCode: error.code);
  }
  final String id = created.webhook.id.toLowerCase();
  final Object spec = webhookSpecFor(
    webhookId: id,
    filter: filter,
    debounceSeconds: debounceSeconds,
    maxWaitSeconds: maxWaitSeconds,
    signingSecret: signingSecret,
  );
  final WebhookAutomationCreator send =
      createAutomation ?? webhookCreatorFor(AutomationsSource.instance);
  AutomationSaveResult result;
  bool answered = true;
  try {
    result = await send(
      sessionKey: sessionKey,
      kind: kWebhookKind,
      spec: spec,
      prompt: prompt,
      name: name,
      notifyOnChange: notifyOnChange,
      allowChaining: allowChaining,
      catchUp: catchUp,
    );
  } catch (error) {
    // The frame may have left before the send failed.
    answered = false;
    // The socket's own words are for the log, not for the form.
    logUserError(error, null, 'agent webhooks: automation_create');
    result = AutomationSaveResult.failed(
      'Could not reach the host. The automation was not saved.',
    );
  }
  final AgentsAutomation? saved = result.automation;
  if (saved == null) {
    if (!answered || result.noAnswer) {
      // A late `automation_saved` would make a host row for a dead URL:
      // watch for it and cancel it (see the doc comment above).
      await queue.watchLateRow(id);
      queue.attach(source ?? AutomationsSource.instance);
    }
    // The host did not keep the row (or may never): the URL would start
    // nothing.
    bool rolledBack = true;
    try {
      await api.delete(id);
    } catch (error) {
      rolledBack = false;
      if (kDebugMode) {
        debugPrint('agent webhooks: rollback failed (${error.runtimeType})');
      }
      await queue.addDelete(id);
    }
    return WebhookCreateResult.failed(
      result.error,
      rollbackFailed: !rolledBack,
    );
  }
  // CHAT-199: a sealed copy on this device, so the URL can be shown again
  // (docs/WIRE_CONTRACT.md, "Inbound webhooks", App work 1).
  await (urlStore ?? api.urlStore).save(id, created.url);
  return WebhookCreateResult.saved(
    automation: saved,
    url: created.url,
    webhookId: id,
  );
}

/// [AutomationsSource.create] as a [WebhookAutomationCreator].
WebhookAutomationCreator webhookCreatorFor(AutomationsSource source) =>
    ({
      required String sessionKey,
      required String kind,
      required Object spec,
      required String prompt,
      String? name,
      bool notifyOnChange = false,
      bool allowChaining = false,
      Object? catchUp,
    }) => source.create(
      sessionKey: sessionKey,
      kind: kind,
      spec: spec,
      prompt: prompt,
      name: name,
      notifyOnChange: notifyOnChange,
      allowChaining: allowChaining,
      catchUp: catchUp,
    );

/// Server webhooks a failed create left behind, kept until they are gone
/// (review of b8e3343c, findings 2 and 3).
///
/// * [addDelete]: the rollback `DELETE` failed (offline, server error). The
///   id is kept in SharedPreferences and deleted again on the next create
///   ([createWebhookAutomation]) and when the webhook list opens
///   ([WebhooksSection]). A 404 counts as deleted.
/// * [watchLateRow]: the host did not answer the create in time. Its
///   `automation_saved` can still come, with a row whose `webhook_id` is a
///   deleted server webhook. [cancelLateRows] sends `automation_control
///   cancel` for such a row; the watch ends after [watchLifetime].
///
/// Only row ids are kept, never a URL or a secret.
class WebhookRollbackQueue {
  WebhookRollbackQueue({
    this.prefsKey = 'agents_webhook_rollback_v1',
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static final WebhookRollbackQueue instance = WebhookRollbackQueue();

  /// How long a timed-out create is watched for a late host row.
  static const Duration watchLifetime = Duration(days: 7);

  /// At most this many ids of each kind are kept (the oldest go first).
  static const int maxIds = 50;

  final String prefsKey;
  final DateTime Function() _now;

  /// Automation ids whose cancel is on the wire now.
  final Set<String> _cancelling = <String>{};
  AutomationsSource? _attached;

  Future<({List<String> deletes, Map<String, int> watches})> _load() async {
    final List<String> deletes = <String>[];
    final Map<String, int> watches = <String, int>{};
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(prefsKey);
      if (raw != null) {
        final Object? data = jsonDecode(raw);
        if (data is Map) {
          final Object? d = data['delete'];
          if (d is List) {
            for (final Object? id in d) {
              if (id is String && id.isNotEmpty) deletes.add(id);
            }
          }
          final Object? w = data['watch'];
          if (w is Map) {
            for (final MapEntry<Object?, Object?> e in w.entries) {
              if (e.key is String && e.value is int) {
                watches[e.key as String] = e.value as int;
              }
            }
          }
        }
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint('agent webhooks: rollback queue unreadable ($error)');
      }
    }
    final int cutoff = _now().subtract(watchLifetime).millisecondsSinceEpoch;
    watches.removeWhere((_, int at) => at < cutoff);
    return (deletes: deletes, watches: watches);
  }

  Future<void> _store(List<String> deletes, Map<String, int> watches) async {
    while (deletes.length > maxIds) {
      deletes.removeAt(0);
    }
    while (watches.length > maxIds) {
      watches.remove(watches.keys.first);
    }
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      if (deletes.isEmpty && watches.isEmpty) {
        await prefs.remove(prefsKey);
      } else {
        await prefs.setString(
          prefsKey,
          jsonEncode(<String, Object>{'delete': deletes, 'watch': watches}),
        );
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint('agent webhooks: rollback queue not saved ($error)');
      }
    }
  }

  /// Keeps [webhookId] to delete on a later try.
  Future<void> addDelete(String webhookId) async {
    final state = await _load();
    final String id = webhookId.toLowerCase();
    state.deletes
      ..remove(id)
      ..add(id);
    await _store(state.deletes, state.watches);
  }

  /// Server webhooks still waiting for their delete.
  Future<List<String>> pendingDeletes() async => (await _load()).deletes;

  /// Watches for a late host row that names [webhookId].
  Future<void> watchLateRow(String webhookId) async {
    final state = await _load();
    state.watches[webhookId.toLowerCase()] = _now().millisecondsSinceEpoch;
    await _store(state.deletes, state.watches);
  }

  /// The webhook ids a late host row is watched for.
  Future<Set<String>> watchedIds() async =>
      (await _load()).watches.keys.toSet();

  /// Deletes every queued server webhook with [api]. Returns how many are
  /// still queued. Never throws.
  Future<int> retryDeletes(AgentsWebhooksService api) async {
    final state = await _load();
    if (state.deletes.isEmpty) return 0;
    final List<String> left = <String>[];
    for (final String id in state.deletes) {
      try {
        await api.delete(id);
      } catch (error) {
        if (kDebugMode) {
          debugPrint(
            'agent webhooks: queued delete failed (${error.runtimeType})',
          );
        }
        left.add(id);
      }
    }
    // Read again: an id may have been queued while the deletes ran.
    final latest = await _load();
    final List<String> deletes = <String>[
      for (final String id in latest.deletes)
        if (left.contains(id) || !state.deletes.contains(id)) id,
    ];
    await _store(deletes, latest.watches);
    return deletes.length;
  }

  /// Cancels every live webhook row in [rows] whose `webhook_id` is
  /// watched, with [cancel] (`automation_control cancel`). A row that was
  /// cancelled ends its watch. Never throws.
  Future<void> cancelLateRows(
    Iterable<AgentsAutomation> rows,
    Future<bool> Function(String automationId) cancel,
  ) async {
    final List<AgentsAutomation> live = <AgentsAutomation>[
      for (final AgentsAutomation a in rows)
        if (a.isWebhook && !a.isOver && a.webhookId != null) a,
    ];
    if (live.isEmpty) return;
    final state = await _load();
    if (state.watches.isEmpty) return;
    final Set<String> done = <String>{};
    for (final AgentsAutomation a in live) {
      final String hook = (a.webhookId ?? '').toLowerCase();
      if (!state.watches.containsKey(hook)) continue;
      if (!_cancelling.add(a.id)) continue;
      try {
        if (await cancel(a.id)) done.add(hook);
      } catch (_) {
        // Tried again on the next change of the list.
      } finally {
        _cancelling.remove(a.id);
      }
    }
    if (done.isEmpty) return;
    final latest = await _load();
    latest.watches.removeWhere((String id, _) => done.contains(id));
    await _store(latest.deletes, latest.watches);
  }

  /// Watches [source]: every change of its list cancels a late row. Once
  /// per source; the current list is checked at once.
  void attach(AutomationsSource source) {
    if (identical(_attached, source)) return;
    _attached?.removeListener(_onSourceChanged);
    _attached = source;
    source.addListener(_onSourceChanged);
    _onSourceChanged();
  }

  void _onSourceChanged() {
    final AutomationsSource? source = _attached;
    if (source == null) return;
    unawaited(
      cancelLateRows(source.all, (String id) => source.control(id, 'cancel')),
    );
  }

  @visibleForTesting
  void detachForTest() {
    _attached?.removeListener(_onSourceChanged);
    _attached = null;
    _cancelling.clear();
  }
}
