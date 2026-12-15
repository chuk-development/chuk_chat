import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:chuk_chat/core/network/api_config_service.dart';
import 'package:chuk_chat/features/chat/services/chat_profile_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_cache_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_capabilities_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/settings/services/user_preferences_service.dart';

/// What one `/v1/models_info` request gave.
class CatalogueFetchResult {
  const CatalogueFetchResult({
    required this.statusCode,
    this.models,
    this.body = '',
  });

  /// The HTTP status. 304 (unchanged) is answered from the cache and
  /// reported here as 304 with [models] set.
  final int statusCode;

  /// The catalogue on 200 and 304; null otherwise. Every caller gets its
  /// own list of its own maps.
  final List<Map<String, dynamic>>? models;

  /// The response body on an error status, for the caller's diagnostics.
  final String body;

  bool get ok => models != null;
}

class ModelPrefetchService {
  const ModelPrefetchService._();

  /// The one `/v1/models_info` request in flight, keyed by the access token
  /// it carries. The prefetch, the composer's model menu and the model page
  /// all fetch through [fetchCatalogue], so a cold start sends one request,
  /// not one per caller (CHAT-246).
  static Future<CatalogueFetchResult>? _catalogueInFlight;
  static String? _catalogueInFlightToken;

  /// Requests sent by [fetchCatalogue] since start; for the benchmark.
  @visibleForTesting
  static int debugCatalogueRequests = 0;

  /// The HTTP client [fetchCatalogue] uses. Tests swap in a mock.
  @visibleForTesting
  static http.Client Function() debugClientFactory = http.Client.new;

  /// The longest a catalogue request may take. The callers already show the
  /// cached catalogue, so this only bounds how long a dead network keeps
  /// the request (and the "unavailable" message) pending.
  static const Duration catalogueTimeout = Duration(seconds: 10);

  /// Fetches `/v1/models_info` once for all callers.
  ///
  /// Sends the stored `ETag` / `Last-Modified` back; a 304 serves the cached
  /// catalogue and marks it fresh. A 200 is decoded off the UI isolate
  /// ([ModelCacheService.decodeCatalogue]), stored as received (no
  /// re-encode) with its validators, and the capability cache is refreshed.
  /// Throws on network errors, the timeout and bad JSON, like `http.get`.
  static Future<CatalogueFetchResult> fetchCatalogue({
    required String accessToken,
  }) {
    final Future<CatalogueFetchResult>? running = _catalogueInFlight;
    if (running != null && _catalogueInFlightToken == accessToken) {
      return running.then(_copyResult);
    }
    final Future<CatalogueFetchResult> next = _fetchCatalogue(accessToken);
    _catalogueInFlight = next;
    _catalogueInFlightToken = accessToken;
    return next
        .whenComplete(() {
          if (identical(_catalogueInFlight, next)) {
            _catalogueInFlight = null;
            _catalogueInFlightToken = null;
          }
        })
        .then(_copyResult);
  }

  static CatalogueFetchResult _copyResult(CatalogueFetchResult r) {
    final List<Map<String, dynamic>>? models = r.models;
    if (models == null) return r;
    return CatalogueFetchResult(
      statusCode: r.statusCode,
      body: r.body,
      models: models
          .map((Map<String, dynamic> e) => Map<String, dynamic>.from(e))
          .toList(growable: false),
    );
  }

  static Future<CatalogueFetchResult> _fetchCatalogue(String token) async {
    final validators = await ModelCacheService.loadValidators();
    final Map<String, String> headers = <String, String>{
      'Authorization': 'Bearer $token',
      if (validators.etag case final String etag) 'If-None-Match': etag,
      if (validators.lastModified case final String since)
        'If-Modified-Since': since,
    };
    final http.Client client = debugClientFactory();
    final http.Response response;
    try {
      debugCatalogueRequests++;
      response = await client
          .get(
            Uri.parse('${ApiConfigService.apiBaseUrl}/v1/models_info'),
            headers: headers,
          )
          .timeout(catalogueTimeout);
    } finally {
      client.close();
    }

    if (response.statusCode == 304) {
      final List<Map<String, dynamic>> cached =
          await ModelCacheService.loadAvailableModels();
      if (cached.isNotEmpty) {
        await ModelCacheService.markFresh();
        return CatalogueFetchResult(statusCode: 304, models: cached);
      }
      // A 304 with nothing stored cannot be served: ask again in full.
      return _fetchCatalogueUnconditional(token);
    }
    return _readCatalogue(response);
  }

  static Future<CatalogueFetchResult> _fetchCatalogueUnconditional(
    String token,
  ) async {
    final http.Client client = debugClientFactory();
    try {
      debugCatalogueRequests++;
      final http.Response response = await client
          .get(
            Uri.parse('${ApiConfigService.apiBaseUrl}/v1/models_info'),
            headers: <String, String>{'Authorization': 'Bearer $token'},
          )
          .timeout(catalogueTimeout);
      return await _readCatalogue(response);
    } finally {
      client.close();
    }
  }

  static Future<CatalogueFetchResult> _readCatalogue(
    http.Response response,
  ) async {
    if (response.statusCode != 200) {
      return CatalogueFetchResult(
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    // JSON is UTF-8 unless the server names another charset; then the
    // text decode and the parse both run off the UI isolate.
    final String charset = (response.headers['content-type'] ?? '')
        .toLowerCase();
    final bool utf8Body =
        !charset.contains('charset=') || charset.contains('charset=utf-8');
    final String body;
    final List<Map<String, dynamic>> models;
    if (response.bodyBytes.isEmpty) {
      body = '';
      models = const <Map<String, dynamic>>[];
    } else if (utf8Body) {
      final decoded = await ModelCacheService.decodeCatalogueBytes(
        response.bodyBytes,
      );
      body = decoded.raw;
      models = decoded.models;
    } else {
      body = response.body;
      models = await ModelCacheService.decodeCatalogue(body);
    }
    if (models.isNotEmpty) {
      try {
        await ModelCacheService.saveAvailableModels(
          models,
          raw: body,
          etag: response.headers['etag'],
          lastModified: response.headers['last-modified'],
        );
        // Vision / reasoning switches follow the fresh catalogue at once.
        await ModelCapabilitiesService.refresh();
      } catch (error) {
        if (kDebugMode) {
          debugPrint('⚠️ [ModelPrefetch] Catalogue cache write failed: $error');
        }
      }
    }
    return CatalogueFetchResult(statusCode: 200, models: models);
  }

  /// The fetch in flight. A second caller waits for it instead of returning
  /// at once with nothing fetched (the old `_isPrefetching` flag did that,
  /// so a send that needed the catalogue got an empty answer).
  static Future<void>? _inFlight;

  /// Timeout duration for HTTP requests in the prefetch service.
  /// Short timeout (3s) - we prefer using cached data over waiting for slow network.
  /// If fetch fails, cached models will still work.
  static const Duration _httpTimeout = Duration(seconds: 3);

  /// Prefetch the user's model/provider preferences and cache the available
  /// models early in the app lifecycle so dropdowns can render instantly.
  ///
  /// This is optimized for fast startup:
  /// - Uses short timeout (3s) to avoid blocking
  /// - Skips network fetch if cache is fresh (< 10 min old)
  /// - Fails silently - cached data will be used as fallback
  ///
  /// [force] fetches even when the cache is still valid: a model added on the
  /// server after the last fetch is otherwise missing until the cache turns stale.
  static Future<void> prefetch({bool force = false}) {
    // A stale catalogue read (older than 10 min) refreshes through here, in
    // the background; the in-flight future below dedupes it.
    ModelCacheService.registerRevalidator(prefetch);
    final Future<void>? running = _inFlight;
    if (running != null && !force) return running;
    final Future<void> next = (running ?? Future<void>.value())
        .catchError((Object _) {})
        .then((_) => _prefetch(force: force));
    _inFlight = next;
    return next.whenComplete(() {
      if (identical(_inFlight, next)) _inFlight = null;
    });
  }

  static Future<void> _prefetch({required bool force}) async {
    // Standard's model and providers come from the server; small and public,
    // so it runs beside the catalogue check, never blocking it.
    unawaited(ChatProfileService.refresh());
    try {
      // Check if we have valid cached models - skip fetch if so
      final cacheValid = !force && await ModelCacheService.isCacheValid();
      if (cacheValid) {
        if (kDebugMode) {
          debugPrint('📦 [ModelPrefetch] Cache valid, skipping network fetch');
        }
        // Initialize capabilities service with cached data
        await ModelCapabilitiesService.initialize();
        return;
      }

      final session =
          await SupabaseService.refreshSession() ??
          SupabaseService.auth.currentSession;
      if (session == null) {
        return;
      }

      final String accessToken = session.accessToken;
      if (accessToken.isEmpty) {
        return;
      }

      final String userId = session.user.id;

      // Load and cache provider preferences.
      final Map<String, String> providerPrefs =
          await UserPreferencesService.loadAllProviderPreferences();
      if (providerPrefs.isNotEmpty) {
        await ModelCacheService.saveProviderPreferences(userId, providerPrefs);
      }

      // Fetch models list and cache for quick reuse.
      if (kDebugMode) {
        debugPrint('🌐 [ModelPrefetch] Fetching models from network...');
      }
      // The shared request (stored, capabilities refreshed inside). The
      // short wait is this caller's only: the request itself runs on and
      // still fills the cache for the next read.
      final CatalogueFetchResult result = await fetchCatalogue(
        accessToken: accessToken,
      ).timeout(_httpTimeout);
      if (kDebugMode) {
        debugPrint(
          '✅ [ModelPrefetch] Catalogue ${result.statusCode}: '
          '${result.models?.length ?? 0} models',
        );
      }
    } on TimeoutException {
      // Short timeout is expected on slow networks - use cached data
      if (kDebugMode) {
        debugPrint('⏱️ [ModelPrefetch] Timeout - using cached models');
      }
      // Hydrate capabilities from any existing disk cache so vision/reasoning
      // controls still work offline.
      await ModelCapabilitiesService.initialize();
    } catch (error) {
      // Fail silently - cached models will be used
      if (kDebugMode) {
        debugPrint('⚠️ [ModelPrefetch] Failed, using cache: $error');
      }
      // Hydrate capabilities from any existing disk cache on failure too.
      await ModelCapabilitiesService.initialize();
    }
  }
}
