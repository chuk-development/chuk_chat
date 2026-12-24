// Merge note: upstream's screen is the base — its ApiAvailabilityPolling mixin,
// NiceSnackBar and FloatingAppBar chrome all stay. A `chatId` (messenger_shell
// passes the agent's thread key) turns the page into that agent's own
// model page, `AgentModelPage`; unscoped it is the app default.
// lib/features/model_selection/screens/model_selector_page.dart
import 'dart:async';
import 'dart:math' as math;

import 'package:chuk_chat/core/platform/io_helper.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/features/settings/widgets/settings_search_bar.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/foundation.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/expressive/connected_group.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/features/settings/services/user_preferences_service.dart';
import 'package:chuk_chat/core/network/api_config_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_cache_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_prefetch_service.dart';
import 'package:chuk_chat/core/network/network_status_service.dart';
import 'package:chuk_chat/features/model_selection/services/per_model_system_prompt_service.dart';
import 'package:chuk_chat/features/chat/services/chat_mode_service.dart';
import 'package:chuk_chat/features/chat/services/chat_profile_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/chat/widgets/chat_mode_selector.dart'
    show ChatModeSelector, prettyModelId;
import 'package:chuk_chat/features/model_selection/model_selection_events.dart';
import 'package:chuk_chat/app/bootstrap/tour_key_registry.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/model_selection/widgets/per_model_system_prompt_sheet.dart';
import 'package:chuk_chat/features/chat/prompt_cache/provider_cache_affinity.dart';
import 'package:chuk_chat/features/model_selection/services/provider_resolution_service.dart';
import 'package:chuk_chat/features/model_selection/services/retired_model_fallback.dart';
import 'package:chuk_chat/features/model_selection/widgets/model_selection_dropdown.dart'
    show kAutoCheapestProviderSlug, ModelProviderSummary;
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/shared/feedback/nice_snackbar.dart';
import 'package:chuk_chat/core/network/http_status_error.dart';
import 'package:chuk_chat/app/shell/api_availability_polling.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/features/agents/screens/agent_model_page.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/shared/widgets/searchable_picker.dart';

// ─── Data models (mirroring FastAPI Pydantic models) ─────────────────────

class PricingDetails {
  final double prompt;
  final double completion;
  final double request;
  final double? image;
  final double? webSearch;
  final double? internalReasoning;
  final double? cacheRead;

  PricingDetails({
    required this.prompt,
    required this.completion,
    required this.request,
    this.image,
    this.webSearch,
    this.internalReasoning,
    this.cacheRead,
  });

  factory PricingDetails.fromJson(Map<String, dynamic> json) {
    return PricingDetails(
      prompt: (json['prompt'] as num?)?.toDouble() ?? 0.0,
      completion: (json['completion'] as num?)?.toDouble() ?? 0.0,
      request: (json['request'] as num?)?.toDouble() ?? 0.0,
      image: (json['image'] as num?)?.toDouble(),
      webSearch: (json['web_search'] as num?)?.toDouble(),
      internalReasoning: (json['internal_reasoning'] as num?)?.toDouble(),
      cacheRead: (json['cache_read'] as num?)?.toDouble(),
    );
  }

  String formatTokenPrice(double pricePerToken) {
    if (pricePerToken == 0.0) return 'Free';
    final pricePerMillion = pricePerToken * 1000000;
    String priceStr = pricePerMillion.toStringAsFixed(6);
    priceStr = priceStr.replaceAll(RegExp(r'\.?0+$'), '');
    return '\$$priceStr/M';
  }

  String formatRequestPrice(double price) {
    if (price == 0.0) return 'Free';
    return '\$${price.toStringAsFixed(3)}/req';
  }
}

class ModelProviderInfo {
  final String slug;
  final String name;
  final PricingDetails pricing;
  final int? contextLength;
  final int? maxCompletionTokens;
  final bool? isModerated;
  final String? iconUrl;

  /// Measured output speed (tokens/s) and p95 latency, from `speed`.
  final double? throughput;
  final double? latencyP95Ms;

  ModelProviderInfo({
    required this.slug,
    required this.name,
    required this.pricing,
    this.contextLength,
    this.maxCompletionTokens,
    this.isModerated,
    this.iconUrl,
    this.throughput,
    this.latencyP95Ms,
  });

  factory ModelProviderInfo.fromJson(Map<String, dynamic> json) {
    final Object? speed = json['speed'];
    return ModelProviderInfo(
      slug: json['slug'] as String,
      name: json['name'] as String,
      pricing: PricingDetails.fromJson(json['pricing'] as Map<String, dynamic>),
      contextLength: json['context_length'] as int?,
      maxCompletionTokens: json['max_completion_tokens'] as int?,
      isModerated: json['is_moderated'] as bool?,
      iconUrl: json['icon_url'] as String?,
      throughput: speed is Map
          ? (speed['throughput'] as num?)?.toDouble()
          : null,
      latencyP95Ms: speed is Map
          ? (speed['latency_ms_p95'] as num?)?.toDouble()
          : null,
    );
  }
}

ModelProviderSummary _summaryOf(ModelProviderInfo p) => ModelProviderSummary(
  slug: p.slug,
  name: p.name,
  promptPrice: p.pricing.prompt,
  completionPrice: p.pricing.completion,
  cacheReadPrice: p.pricing.cacheRead,
  throughput: p.throughput,
  latencyP95Ms: p.latencyP95Ms,
);

/// The provider "Auto" uses for a model now: the one the model last ran on
/// while that provider's prompt cache is still warm (set the moment the
/// server names it), otherwise the cheapest for a fresh turn by the send
/// path's own rule ([ProviderResolutionService.cheapestOf]). So the label
/// names the provider that answers.
ModelProviderInfo? autoProviderAmong(
  List<ModelProviderInfo> providers,
  String modelId,
) {
  if (providers.isEmpty) return null;
  final String? serving = ProviderCacheAffinity.instance.currentProviderFor(
    modelId,
  );
  if (serving != null) {
    for (final ModelProviderInfo p in providers) {
      if (p.slug == serving) return p;
    }
  }
  final ModelProviderSummary? best = ProviderResolutionService.cheapestOf(
    <ModelProviderSummary>[for (final p in providers) _summaryOf(p)],
  );
  return providers.firstWhere(
    (p) => p.slug == best?.slug,
    orElse: () => providers.first,
  );
}

/// [providers] ordered by what one typical turn costs on each (prompt and
/// output; see [ProviderResolutionService.estimatedCost]), cheapest first.
/// Chats send far more input than output, so output price alone misleads.
List<ModelProviderInfo> providersByTurnCost(List<ModelProviderInfo> providers) {
  final List<(ModelProviderInfo, double)> priced =
      <(ModelProviderInfo, double)>[
        for (final p in providers)
          (p, ProviderResolutionService.estimatedCost(_summaryOf(p))),
      ];
  priced.sort((a, b) => a.$2.compareTo(b.$2));
  return <ModelProviderInfo>[for (final e in priced) e.$1];
}

class CustomModelInfo {
  final String id;
  final String name;
  final String? description;
  final List<ModelProviderInfo> providers;
  final String? iconUrl;

  CustomModelInfo({
    required this.id,
    required this.name,
    this.description,
    required this.providers,
    this.iconUrl,
  });

  factory CustomModelInfo.fromJson(Map<String, dynamic> json) {
    var providersList = json['providers'] as List;
    List<ModelProviderInfo> providers = providersList
        .map((i) => ModelProviderInfo.fromJson(i))
        .toList();

    return CustomModelInfo(
      id: json['id'] as String,
      name: json['name'] as String,
      description: json['description'] as String?,
      providers: providers,
      iconUrl: json['icon_url'] as String?,
    );
  }
}

// ─── Page widget ────────────────────────────────────────────────────────

/// Which slice of the catalogue the model list shows.
enum _ModelListFilter {
  /// Everything, with the active (provider-pinned) models floated to the top.
  all,

  /// Only the models that have a provider pinned.
  active,

  /// Only the models with no provider pinned yet.
  inactive,
}

class ModelSelectorPage extends StatefulWidget {
  const ModelSelectorPage({super.key, this.chatId});

  /// When set, the page is that agent's own model page
  /// ([AgentModelPage]): one place for an agent's model, provider and
  /// reasoning level, whoever opens it. Unscoped, this is the app default —
  /// the Fast / Thinking modes — plus the account-wide catalogue.
  final String? chatId;

  @override
  State<ModelSelectorPage> createState() => _ModelSelectorPageState();
}

class _ModelSelectorPageState extends State<ModelSelectorPage>
    with ApiAvailabilityPolling<ModelSelectorPage> {
  bool get _chatScoped => widget.chatId?.isNotEmpty == true;

  @override
  String get apiPollBaseUrl => _baseUrl;

  @override
  Future<void> onApiReachable() async {
    // Go through the same error ladder as a cold start: a bare _fetchModels()
    // would leave _isLoading true and the polling stopped if the recovery
    // fetch itself fails.
    await _initializeModelSelections();
  }

  final String _baseUrl = ApiConfigService.apiBaseUrl;
  List<CustomModelInfo> _models = [];
  Map<String, ModelProviderInfo?> _selectedProviders = {};
  // Models for which the user picked "Auto (cheapest)". The map's value is
  // the currently-cheapest provider (for display in the pill).
  final Map<String, ModelProviderInfo> _autoSelected = {};
  Map<String, ModelPromptConfig> _modelPromptConfigs = {};
  bool _isLoading = true;
  String? _error;
  Map<String, String> _lastSavedPreferences = {};
  StreamSubscription<void>? _refreshSubscription;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  // Which slice of the catalogue the list below shows. Layered on top of the
  // search filter, never replacing it.
  _ModelListFilter _listFilter = _ModelListFilter.all;

  // What Standard runs (the server's model) and the reader's reasoning level
  // for it. Only the level is editable here.
  ModeConfig? _standardConfig;

  @override
  void initState() {
    super.initState();
    // "Auto · X" follows the provider the server names, live.
    ProviderCacheAffinity.instance.addListener(_onAutoProviderChanged);
    ChatProfileService.standard.addListener(_onStandardProfileChanged);
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.toLowerCase();
      });
    });
    // An agent's page loads its own data.
    if (_chatScoped) return;
    _refreshSubscription = ModelSelectionEventBus().refreshStream.listen((_) {
      if (!mounted) return;
      // Realtime change from another device — re-fetch silently so the user
      // sees the new active-model list without pulling to refresh.
      unawaited(_fetchModels());
    });
    // The catalogue and the provider picks already in memory: the list is
    // drawn in the first frame, and the fetch below refreshes it behind
    // (CHAT-246). Without them the stored copy is read first, then fetched.
    final List<Map<String, dynamic>>? cached =
        ModelCacheService.peekAvailableModels();
    final Map<String, String>? prefs =
        UserPreferencesService.peekProviderPreferences();
    if (cached != null && prefs != null) _showCatalogue(cached, prefs);
    _initializeModelSelections();
    _loadModeConfigs();
  }

  /// The selection each model starts with: the saved provider, the
  /// cheapest for "Auto (cheapest)", or none. [invalid] lists models whose
  /// saved provider is gone from the catalogue.
  ({
    Map<String, ModelProviderInfo?> selections,
    Map<String, ModelProviderInfo> auto,
    List<String> invalid,
  })
  _selectionsFor(List<CustomModelInfo> models, Map<String, String> prefs) {
    final Map<String, ModelProviderInfo?> selections = {};
    final Map<String, ModelProviderInfo> auto = {};
    final List<String> invalid = <String>[];
    for (final model in models) {
      final String? savedProviderSlug = prefs[model.id];
      ModelProviderInfo? selectedProvider;
      if (savedProviderSlug == kAutoCheapestProviderSlug) {
        final cheapest = _cheapestProvider(model);
        if (cheapest != null) {
          selectedProvider = cheapest;
          auto[model.id] = cheapest;
        }
      } else if (savedProviderSlug != null) {
        for (final provider in model.providers) {
          if (provider.slug == savedProviderSlug) {
            selectedProvider = provider;
            break;
          }
        }
        if (selectedProvider == null) invalid.add(model.id);
      }
      selections[model.id] = selectedProvider;
    }
    return (selections: selections, auto: auto, invalid: invalid);
  }

  /// Shows [catalogue] with [prefs] as the picks, without touching the
  /// server. Call inside `setState` (or from `initState`).
  void _showCatalogue(
    List<Map<String, dynamic>> catalogue,
    Map<String, String> prefs,
  ) {
    if (catalogue.isEmpty) return;
    final List<CustomModelInfo> models = catalogue
        .map(CustomModelInfo.fromJson)
        .toList();
    final picks = _selectionsFor(models, prefs);
    _models = models;
    _selectedProviders = picks.selections;
    _autoSelected
      ..clear()
      ..addAll(picks.auto);
    _lastSavedPreferences = prefs;
    _isLoading = false;
    _error = null;
  }

  /// The stored catalogue and picks from disk, shown before the fetch when
  /// nothing was in memory.
  Future<void> _hydrateFromCache() async {
    if (!SupabaseService.isInitialized) return;
    final String? userId =
        SupabaseService.auth.currentSession?.user.id ??
        SupabaseService.auth.currentUser?.id;
    if (userId == null) return;
    final List<Map<String, dynamic>> cached =
        await ModelCacheService.loadAvailableModels();
    if (cached.isEmpty) return;
    final Map<String, String> prefs =
        UserPreferencesService.peekProviderPreferences() ??
        await ModelCacheService.loadProviderPreferences(userId);
    if (!mounted || _models.isNotEmpty) return;
    setState(() => _showCatalogue(cached, prefs));
  }

  Future<void> _loadModeConfigs() async {
    final standard = await ChatModeService.loadConfig(ChatMode.standard);
    if (!mounted) return;
    setState(() => _standardConfig = standard);
  }

  /// The server changed Standard while the page is open.
  void _onStandardProfileChanged() {
    if (mounted) unawaited(_loadModeConfigs());
  }

  /// Human name for a model id, from the loaded catalogue, falling back to a
  /// prettified slug so the row never shows a raw id.
  String _modelNameFor(String modelId) {
    for (final model in _models) {
      if (model.id == modelId) return model.name;
    }
    return prettyModelId(modelId);
  }

  /// Reasoning levels Standard's model supports — straight from the server's
  /// `supported_efforts` contract (derived list as a cold-start fallback).
  List<String> get _standardReasoningLevels {
    final ModeConfig? config = _standardConfig;
    if (config == null) return const <String>[ChatModeService.reasoningOff];
    return ChatModeService.reasoningLevelsForModel(
      modelId: config.modelId,
      providerSlug: config.providerSlug,
    );
  }

  Future<void> _setStandardReasoning(String level) async {
    if (level == _standardConfig?.reasoningEffort) return;
    final updated = await ChatModeService.setReasoningForMode(
      ChatMode.standard,
      level,
    );
    if (!mounted) return;
    setState(() => _standardConfig = updated);
  }

  List<CustomModelInfo> get _filteredModels {
    if (_searchQuery.isEmpty) {
      return _models;
    }
    return _models.where((model) {
      final nameMatch = model.name.toLowerCase().contains(_searchQuery);
      final descMatch =
          model.description?.toLowerCase().contains(_searchQuery) ?? false;
      return nameMatch || descMatch;
    }).toList();
  }

  /// The list actually rendered: the search-filtered set, then the Active /
  /// Inactive slice, with the base API order preserved. In the "All" slice the
  /// active (provider-pinned) models float to the top via a STABLE partition,
  /// so each group keeps its original relative order — no alphabetical sort.
  List<CustomModelInfo> get _displayModels {
    final searched = _filteredModels;
    final actives = <CustomModelInfo>[];
    final inactives = <CustomModelInfo>[];
    for (final model in searched) {
      if (_selectedProviders[model.id] != null) {
        actives.add(model);
      } else {
        inactives.add(model);
      }
    }
    switch (_listFilter) {
      case _ModelListFilter.all:
        return <CustomModelInfo>[...actives, ...inactives];
      case _ModelListFilter.active:
        return actives;
      case _ModelListFilter.inactive:
        return inactives;
    }
  }

  Future<void> _initializeModelSelections() async {
    // A list already on screen stays there while it refreshes: no spinner.
    setState(() {
      _isLoading = _models.isEmpty;
      _error = null;
      if (_models.isEmpty) _selectedProviders.clear();
    });

    try {
      if (_models.isEmpty) await _hydrateFromCache();
      await _fetchModels();
    } on TimeoutException catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint('Model selector initialization timeout: $error');
      }
      if (kDebugMode) {
        debugPrint('Stack trace: $stackTrace');
      }
      await _handleApiUnavailable('Request timed out: $error', cause: error);
    } on SocketException catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint('Model selector initialization network error: $error');
      }
      if (kDebugMode) {
        debugPrint('Stack trace: $stackTrace');
      }
      await _handleApiUnavailable('Network error: $error', cause: error);
    } on HttpException catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint('Model selector initialization HTTP error: $error');
      }
      if (kDebugMode) {
        debugPrint('Stack trace: $stackTrace');
      }
      await _handleApiUnavailable('HTTP error: $error', cause: error);
    } on FormatException catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint('Model selector initialization format error: $error');
      }
      if (kDebugMode) {
        debugPrint('Stack trace: $stackTrace');
      }
      await _handleApiUnavailable('Data format error: $error', cause: error);
    } catch (error, stackTrace) {
      // Rethrow unknown errors so programming errors are not swallowed.
      if (kDebugMode) {
        debugPrint('Model selector initialization unexpected error: $error');
      }
      if (kDebugMode) {
        debugPrint('Stack trace: $stackTrace');
      }
      rethrow;
    }
  }

  Future<void> _fetchModels() async {
    if (!SupabaseService.isInitialized) {
      // Only before the client exists (a widget test; the app cannot open
      // this page before sign-in). Like an unreachable API: a stored list
      // stays on screen.
      await _handleApiUnavailable('Supabase is not initialised');
      return;
    }
    try {
      final session =
          await SupabaseService.refreshSession() ??
          SupabaseService.auth.currentSession;
      if (session == null || session.accessToken.isEmpty) {
        throw const _AuthRequiredException();
      }
      final String accessToken = session.accessToken;

      _lastSavedPreferences =
          await UserPreferencesService.loadAllProviderPreferences();
      // The shared request (CHAT-246): one in flight for the whole app,
      // conditional, timed out, decoded off the UI isolate. It also stores
      // the catalogue, so the composer's model menu can name a model
      // enabled here and the send can resolve its Auto provider.
      final response = await ModelPrefetchService.fetchCatalogue(
        accessToken: accessToken,
      );

      if (response.models case final List<Map<String, dynamic>> catalogue) {
        stopApiAvailabilityPolling();
        await _repairPins(catalogue);
        final List<CustomModelInfo> fetchedModels = catalogue
            .map(CustomModelInfo.fromJson)
            .toList();

        final picks = _selectionsFor(fetchedModels, _lastSavedPreferences);
        final Map<String, ModelProviderInfo?> initialSelections =
            picks.selections;
        final Map<String, ModelProviderInfo> autoSelected = picks.auto;
        // [_repairPins] already moved gone providers to Auto; anything left
        // (a failed write) goes to Auto too. Never unpin the model.
        final List<Future<void>> cleanupFutures = <Future<void>>[
          for (final String id in picks.invalid)
            UserPreferencesService.saveSelectedProvider(
              id,
              kAutoCheapestProviderSlug,
            ),
        ];

        if (cleanupFutures.isNotEmpty) {
          await Future.wait(cleanupFutures);
          _lastSavedPreferences =
              await UserPreferencesService.loadAllProviderPreferences();
        }

        // Load any saved per-model system prompt configs (decrypted in-memory).
        Map<String, ModelPromptConfig> promptConfigs;
        try {
          promptConfigs = await PerModelSystemPromptService.loadAll();
        } catch (error) {
          if (kDebugMode) {
            debugPrint('Per-model prompt configs load failed: $error');
          }
          promptConfigs = <String, ModelPromptConfig>{};
        }

        if (!mounted) return;
        setState(() {
          _models = fetchedModels;
          _selectedProviders = initialSelections;
          _autoSelected
            ..clear()
            ..addAll(autoSelected);
          _modelPromptConfigs = promptConfigs;
          _isLoading = false;
          _error = null;
        });
        // Models are in now, so a stale non-flash Fast pick can be healed.
        unawaited(_loadModeConfigs());
        return;
      }

      if (response.statusCode == 401) {
        throw const _AuthRequiredException();
      }

      await _handleApiUnavailable(
        'Status ${response.statusCode} - ${response.body}',
        cause: HttpStatusError(response.statusCode, where: 'models'),
      );
    } on TimeoutException catch (error) {
      await _handleApiUnavailable('Request timed out: $error', cause: error);
    } on SocketException catch (error) {
      await _handleApiUnavailable('Network error: $error', cause: error);
    } on HttpException catch (error) {
      await _handleApiUnavailable('HTTP error: $error', cause: error);
    } on FormatException catch (error) {
      await _handleApiUnavailable('Data format error: $error', cause: error);
    } on _AuthRequiredException {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = 'Session expired. Please sign in again.';
        _models = [];
        _selectedProviders.clear();
      });
      _showSnackBar('Session expired. Please sign in again.');
    } catch (error) {
      rethrow;
    }
  }

  /// Brings the saved pins in line with the catalogue (see
  /// [planPinRepairs]): a pin on a retired id moves to its successor, a pin
  /// on a provider that is gone moves to Auto. A model the reader picked is
  /// never unpinned here; only retired ids are cleared, and only after the
  /// successor's pin is written.
  Future<void> _repairPins(List<Map<String, dynamic>> catalogue) async {
    final plan = planPinRepairs(
      catalogue,
      _lastSavedPreferences,
      autoSlug: kAutoCheapestProviderSlug,
    );
    if (plan.save.isEmpty && plan.clear.isEmpty) return;
    for (final MapEntry<String, String> pin in plan.save.entries) {
      await UserPreferencesService.saveSelectedProvider(pin.key, pin.value);
    }
    for (final String id in plan.clear) {
      await UserPreferencesService.clearSelectedProvider(id);
    }
    _lastSavedPreferences =
        await UserPreferencesService.loadAllProviderPreferences();
  }

  Future<void> _handleApiUnavailable(
    String debugDetails, {
    Object? cause,
  }) async {
    if (kDebugMode) {
      debugPrint('Model selector API unavailable: $debugDetails');
    }
    final bool hasConnectivity =
        await NetworkStatusService.hasInternetConnection();
    if (!mounted) return;
    final String message = _buildApiUnavailableMessage(
      hasConnectivity: hasConnectivity,
      cause: cause,
    );
    setState(() {
      // With the stored list on screen it stays usable; the snackbar says
      // the refresh failed and the polling retries (CHAT-246).
      if (_models.isEmpty) _error = message;
      _isLoading = false;
    });
    _showSnackBar(message);
    startApiAvailabilityPolling();
  }

  /// What happened, in plain words: no status code, no server text
  /// (CHAT-434).
  String _buildApiUnavailableMessage({
    required bool hasConnectivity,
    Object? cause,
  }) {
    final AppLocalizations? l = AppLocalizations.of(context);
    if (!hasConnectivity) {
      return describeUserError(l, const UserError(UserErrorKind.offline));
    }

    final Uri? apiUri = Uri.tryParse(_baseUrl);
    final String host = apiUri?.host.toLowerCase() ?? '';
    final bool isLocalHost =
        host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '10.0.2.2' ||
        host == '10.0.3.2';

    if (kDebugMode && isLocalHost) {
      return 'Cannot reach local API server at $_baseUrl.';
    }

    UserError why = cause == null
        ? const UserError(UserErrorKind.serverDown)
        : classifyError(cause);
    // The internet works, but our server does not answer.
    if (why.kind == UserErrorKind.offline ||
        why.kind == UserErrorKind.unknown) {
      why = const UserError(UserErrorKind.serverDown);
    }
    return 'The model list did not load. ${describeUserError(l, why)}';
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    NiceSnackBar.show(context, message);
  }

  Future<void> _onEditModelPrompt(CustomModelInfo model) async {
    final existing = _modelPromptConfigs[model.id];
    final changed = await showPerModelSystemPromptSheet(
      context: context,
      modelId: model.id,
      modelName: model.name,
      initial: existing,
    );
    if (changed != true) return;
    // Refresh configs after edit / delete.
    Map<String, ModelPromptConfig> refreshed;
    try {
      refreshed = await PerModelSystemPromptService.loadAll();
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Per-model prompt configs refresh failed: $error');
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _modelPromptConfigs = refreshed;
    });
  }

  Future<void> _onProviderSelect(
    String modelId,
    ModelProviderInfo? provider,
  ) async {
    setState(() {
      _selectedProviders[modelId] = provider;
      _autoSelected.remove(modelId);
    });

    if (provider != null) {
      _lastSavedPreferences[modelId] = provider.slug;
      await UserPreferencesService.saveSelectedProvider(modelId, provider.slug);
    } else {
      _lastSavedPreferences.remove(modelId);
      await UserPreferencesService.clearSelectedProvider(modelId);
    }

    await UserPreferencesService.refreshModelSelections();
  }

  Future<void> _onAutoSelect(CustomModelInfo model) async {
    final cheapest = _cheapestProvider(model);
    if (cheapest == null) return;
    setState(() {
      _selectedProviders[model.id] = cheapest;
      _autoSelected[model.id] = cheapest;
    });
    _lastSavedPreferences[model.id] = kAutoCheapestProviderSlug;
    await UserPreferencesService.saveSelectedProvider(
      model.id,
      kAutoCheapestProviderSlug,
    );
    await UserPreferencesService.refreshModelSelections();
  }

  /// The provider Auto uses for [model] now ([autoProviderAmong]).
  ModelProviderInfo? _cheapestProvider(CustomModelInfo model) =>
      autoProviderAmong(model.providers, model.id);

  String _formatContextLength(int? tokens) {
    if (tokens == null) return 'N/A';
    if (tokens >= 1000000) {
      return '${(tokens / 1000000).toStringAsFixed(1)}M';
    } else if (tokens >= 1000) {
      return '${(tokens / 1000).toStringAsFixed(1).replaceAll(RegExp(r'\.0+$'), '')}K';
    }
    return tokens.toString();
  }

  Widget _buildIconWidget(
    String? imageUrl,
    IconData fallbackIcon, {
    double size = 24,
  }) {
    final Color tint = Theme.of(context).colorScheme.onSurfaceVariant;
    if (imageUrl != null && imageUrl.isNotEmpty) {
      final isSvg = imageUrl.toLowerCase().endsWith('.svg');
      if (isSvg) {
        return SvgPicture.network(
          imageUrl,
          width: size,
          height: size,
          fit: BoxFit.contain,
          placeholderBuilder: (context) => SizedBox(
            width: size,
            height: size,
            child: Center(
              child: AppIcon(Icons.downloading, color: tint, size: size / 2),
            ),
          ),
        );
      } else {
        return Image.network(
          imageUrl,
          width: size,
          height: size,
          fit: BoxFit.contain,
          cacheWidth: (size * 2).toInt(),
          cacheHeight: (size * 2).toInt(),
          errorBuilder: (context, error, stackTrace) {
            if (kDebugMode) {
              debugPrint('Error loading image from $imageUrl: $error');
            }
            return AppIcon(fallbackIcon, color: tint, size: size);
          },
        );
      }
    } else {
      return AppIcon(fallbackIcon, color: tint, size: size);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_chatScoped) return AgentModelPage(chatId: widget.chatId!);
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final m3 = theme.m3;

    return FloatingPageScaffold(
      appBar: FloatingAppBar(
        title: Text(l.models),
        bottom: PinnedSettingsSearchBar(
          controller: _searchController,
          hintText: l.searchModels,
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AppIcon(
                      Icons.error_outline,
                      color: colorScheme.error,
                      size: 48,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      l.modelError(_error ?? ''),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: m3.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: _initializeModelSelections,
                      icon: const AppIcon(Icons.refresh),
                      label: Text(l.retry),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 14,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : ScrollConfiguration(
              // Hide the desktop scrollbar; it read as noise over the
              // rounded model cards.
              behavior: ScrollConfiguration.of(context)
                  .copyWith(scrollbars: false),
              child: ListView.builder(
                padding: const EdgeInsets.all(16).add(
                  floatingHeaderInset(context, extra: kSettingsSearchBarHeight),
                ),
                // Search stays in the app bar; only the mode picker and
                // model catalogue scroll.
                itemCount: _displayModels.length + 2,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    final ChatProfile? profile =
                        ChatProfileService.standard.value;
                    final Widget panel = _ModePickerPanel(
                      buildIconWidget: _buildIconWidget,
                      standard: _ModeRowData(
                        icon: Icons.bolt,
                        title: 'Standard',
                        modelId: _standardConfig?.modelId ?? '',
                        modelName:
                            profile?.modelName ??
                            switch (_standardConfig) {
                              final ModeConfig config => _modelNameFor(
                                config.modelId,
                              ),
                              null => null,
                            },
                        modelIconUrl: profile?.modelIconUrl,
                        providerLabel: profile?.providerChainLabel,
                        reasoningEffort:
                            _standardConfig?.reasoningEffort ??
                            ChatModeService.reasoningOff,
                        reasoningLevels: _standardReasoningLevels,
                        onPickReasoning: _setStandardReasoning,
                        note:
                            'We pick the model and providers for the best '
                            'value (fast answers, low price) and update them '
                            'when the market moves. Pick "Custom model" in '
                            'the chat to choose your own.',
                      ),
                    );
                    // In the Agents build this mode is also what
                    // every agent without a model of its own runs on.
                    if (!agentsChatCore) return panel;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: ExpressiveInfoCard(
                            text: l.modelDefaultAgentsInfo,
                          ),
                        ),
                        panel,
                      ],
                    );
                  }
                  if (index == 1) {
                    final int count = _displayModels.length;
                    final label = _searchQuery.isEmpty
                        ? l.availableModels(count)
                        : l.modelsFound(count);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ExpressiveSectionHeader(label),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _ListFilterBar(
                            value: _listFilter,
                            onChanged: (f) => setState(() => _listFilter = f),
                          ),
                        ),
                      ],
                    );
                  }
                  final model = _displayModels[index - 2];
                  final ModelProviderInfo? selectedProviderForModel =
                      _selectedProviders[model.id];
                  final ModelPromptConfig? promptConfigForModel =
                      _modelPromptConfigs[model.id];

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: ModelSelectionRow(
                      key: ValueKey(model.id),
                      model: model,
                      selectedProvider: selectedProviderForModel,
                      promptConfig: promptConfigForModel,
                      isAutoSelected: _autoSelected.containsKey(model.id),
                      isFirstRow: index == 2,
                      onProviderChanged: (provider) =>
                          _onProviderSelect(model.id, provider),
                      onAutoSelected: () => _onAutoSelect(model),
                      onEditPrompt: () => _onEditModelPrompt(model),
                      formatContextLength: _formatContextLength,
                      buildIconWidget: _buildIconWidget,
                    ),
                  );
                },
              ),
            ),
    );
  }

  void _onAutoProviderChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ProviderCacheAffinity.instance.removeListener(_onAutoProviderChanged);
    ChatProfileService.standard.removeListener(_onStandardProfileChanged);
    stopApiAvailabilityPolling();
    _refreshSubscription?.cancel();
    _refreshSubscription = null;
    _searchController.dispose();
    super.dispose();
  }
}

// Card owns its own expansion state so it survives list rebuilds without
// bubbling through the parent.

class ModelSelectionRow extends StatefulWidget {
  final CustomModelInfo model;
  final ModelProviderInfo? selectedProvider;
  final ModelPromptConfig? promptConfig;
  final bool isAutoSelected;
  final bool isFirstRow;
  final Function(ModelProviderInfo?) onProviderChanged;
  final VoidCallback? onAutoSelected;
  final VoidCallback? onEditPrompt;
  final String Function(int?) formatContextLength;
  final Widget Function(String?, IconData, {double size}) buildIconWidget;

  const ModelSelectionRow({
    super.key,
    required this.model,
    required this.selectedProvider,
    this.promptConfig,
    this.isAutoSelected = false,
    this.isFirstRow = false,
    required this.onProviderChanged,
    this.onAutoSelected,
    this.onEditPrompt,
    required this.formatContextLength,
    required this.buildIconWidget,
  });

  @override
  State<ModelSelectionRow> createState() => _ModelSelectionRowState();
}

class _ModelSelectionRowState extends State<ModelSelectionRow> {
  /// Lines shown while the description is collapsed.
  static const int _collapsedMaxLines = 1;
  bool _descriptionExpanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final m3 = theme.m3;
    final l = AppLocalizations.of(context)!;
    final bool isActive = widget.selectedProvider != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        // Base the layout on the row's OWN width, not the window's. Inside the
        // narrow settings pane the window is wide while this pane is not, which
        // is what pushed the provider pill toward the middle.
        final double availableWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.of(context).size.width;
        final bool isWide = availableWidth >= kTabletBreakpoint;

        // Give the model name its own row. The provider control sits below it
        // and can use the card's full width, including in narrow panes.
        final Widget pill = _ProviderPill(
          maxWidth: availableWidth - (isWide ? 40 : 32),
          model: widget.model,
          selectedProvider: widget.selectedProvider,
          isAutoSelected: widget.isAutoSelected,
          onProviderChanged: widget.onProviderChanged,
          onAutoSelected: widget.onAutoSelected,
          buildIconWidget: widget.buildIconWidget,
        );
        final Widget keyedPill = widget.isFirstRow
            ? KeyedSubtree(
                key: TourKeyRegistry.instance.anchorFor(
                  TourSlots.modelProviderPill,
                ),
                child: pill,
              )
            : pill;

        // No tick: the card's own accent border already says it is active,
        // and the two together read as two different states.
        final Widget nameRow = _NameRow(
          model: widget.model,
          buildIconWidget: widget.buildIconWidget,
          trailing: const SizedBox.shrink(),
        );

        final Widget? descriptionBlock = _buildDescriptionBlock(theme, m3);
        final Widget? statsBlock = _buildStatsBlock();

        return Container(
          decoration: BoxDecoration(
            color: m3.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            border: isActive
                ? Border.all(color: colorScheme.primary, width: 2)
                : Border.all(color: Colors.transparent, width: 2),
          ),
          padding: EdgeInsets.all(isWide ? 20 : 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              nameRow,
              if (descriptionBlock != null) ...[
                const SizedBox(height: 10),
                descriptionBlock,
              ],
              const SizedBox(height: 12),
              Divider(
                height: 1,
                color: colorScheme.outlineVariant.withValues(alpha: 0.45),
              ),
              keyedPill,
              if (widget.onEditPrompt != null) ...[
                Divider(
                  height: 1,
                  color: colorScheme.outlineVariant.withValues(alpha: 0.45),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: widget.onEditPrompt,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Row(
                      children: [
                        AppIcon(
                          Icons.notes_rounded,
                          size: 21,
                          color: m3.onSurfaceVariant,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            l.systemPrompt,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        if (widget.promptConfig?.isActive == true)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Text(
                              l.modelPromptCustom,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: m3.onSurfaceVariant,
                              ),
                            ),
                          ),
                        // Down, like the provider row above it: both open
                        // something belonging to this card, and two different
                        // arrows on two neighbouring rows read as two
                        // different kinds of control.
                        AppIcon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: m3.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (statsBlock != null) ...[
                const SizedBox(height: 14),
                statsBlock,
              ],
            ],
          ),
        );
      },
    );
  }

  Widget? _buildDescriptionBlock(ThemeData theme, dynamic m3) {
    final description = widget.model.description;
    if (description == null || description.isEmpty) return null;
    final Color descColor = m3.onSurfaceVariant as Color;
    final Color primary = theme.colorScheme.primary;
    final TextStyle? descStyle = theme.textTheme.bodySmall?.copyWith(
      color: descColor,
      height: 1.4,
    );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // Measure at the width the text actually gets. The old rule was
        // "longer than 100 characters", which offers a Show more on a wide
        // desktop window where the whole description already fits on one
        // line — a toggle that toggles nothing.
        final TextPainter painter = TextPainter(
          text: TextSpan(text: description, style: descStyle),
          maxLines: _collapsedMaxLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final bool needsToggle = painter.didExceedMaxLines;
        painter.dispose();

        if (!needsToggle) {
          return Text(description, style: descStyle);
        }

        return SizedBox(
          width: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(
                  () => _descriptionExpanded = !_descriptionExpanded,
                ),
                child: Text(
                  description,
                  style: descStyle,
                  maxLines: _descriptionExpanded ? null : _collapsedMaxLines,
                  overflow: _descriptionExpanded
                      ? TextOverflow.visible
                      : TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 2),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(
                  () => _descriptionExpanded = !_descriptionExpanded,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppIcon(
                        _descriptionExpanded
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        size: 16,
                        color: primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _descriptionExpanded ? 'Show less' : 'Show more',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget? _buildStatsBlock() {
    final provider = widget.selectedProvider;
    if (provider == null) return null;
    final List<_StatChip> chips = [
      _StatChip(
        label: 'Ctx',
        value: widget.formatContextLength(provider.contextLength),
      ),
      // Many providers do not report this — show it only when known, rather
      // than a bare "N/A" chip that says nothing.
      if (provider.maxCompletionTokens != null)
        _StatChip(
          label: 'Max output',
          value: widget.formatContextLength(provider.maxCompletionTokens),
        ),
      _StatChip(
        label: 'In',
        value: provider.pricing.formatTokenPrice(provider.pricing.prompt),
      ),
      _StatChip(
        label: 'Out',
        value: provider.pricing.formatTokenPrice(provider.pricing.completion),
      ),
      if (provider.pricing.request > 0)
        _StatChip(
          label: 'Req',
          value: provider.pricing.formatRequestPrice(provider.pricing.request),
        ),
      if (provider.isModerated != null)
        _StatChip(
          label: 'Moderated',
          value: provider.isModerated! ? 'Yes' : 'No',
        ),
    ];
    return Wrap(spacing: 8, runSpacing: 8, children: chips);
  }
}

class _NameRow extends StatelessWidget {
  final CustomModelInfo model;
  final Widget Function(String?, IconData, {double size}) buildIconWidget;
  final Widget trailing;

  const _NameRow({
    required this.model,
    required this.buildIconWidget,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        buildIconWidget(model.iconUrl, Icons.psychology_alt, size: 28),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            model.name,
            style: theme.textTheme.titleMedium?.copyWith(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: colorScheme.onSurface,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 12),
        trailing,
      ],
    );
  }
}

class _ProviderPill extends StatelessWidget {
  final CustomModelInfo model;
  final ModelProviderInfo? selectedProvider;
  final bool isAutoSelected;
  final Function(ModelProviderInfo?) onProviderChanged;
  final VoidCallback? onAutoSelected;
  final Widget Function(String?, IconData, {double size}) buildIconWidget;

  /// Overrides the derived cap on the closed face's width.
  final double? maxWidth;

  static const String _kDisabledValue = '__disabled__';

  const _ProviderPill({
    this.maxWidth,
    required this.model,
    required this.selectedProvider,
    this.isAutoSelected = false,
    required this.onProviderChanged,
    this.onAutoSelected,
    required this.buildIconWidget,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m3 = theme.m3;
    final l = AppLocalizations.of(context)!;
    final bool hasMultipleProviders = model.providers.length > 1;

    // The closed provider row uses the card width; the open menu is capped
    // separately so long provider names remain readable on small screens.
    final double screenWidth = MediaQuery.of(context).size.width;
    final double pillMaxWidth =
        maxWidth ??
        (screenWidth < 400 ? math.max(140.0, screenWidth - 200.0) : 280.0);
    return Builder(
      builder: (anchorContext) => InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _openPicker(anchorContext, hasMultipleProviders),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: pillMaxWidth),
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                AppIcon(
                  Icons.dns_outlined,
                  size: 21,
                  color: m3.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Text(l.modelProvider, style: theme.textTheme.bodyMedium),
                const SizedBox(width: 8),
                // The selection sits at the right end of the row, against the
                // chevron — the same column every other value of the card
                // stands in, instead of floating in the middle.
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [_buildCollapsedFace(context)],
                  ),
                ),
                const SizedBox(width: 8),
                // A dropdown, not a way into another page: the arrow points
                // down, at the menu it opens.
                AppIcon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 20,
                  color: m3.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The provider list, anchored to the row and searchable.
  ///
  /// A model can offer thirty providers; a plain popup menu put that list at
  /// the top of the window with no way to look a name up.
  Future<void> _openPicker(
    BuildContext anchorContext,
    bool hasMultipleProviders,
  ) async {
    final AppLocalizations l = AppLocalizations.of(anchorContext)!;
    final ModelProviderInfo? cheapest = _cheapestProvider();
    final String? picked = await showSearchablePicker<String>(
      anchorContext,
      hintText: 'Search providers',
      title: 'Provider · ${ChatModeSelector.stripLabPrefix(model.name)}',
      width: 320,
      options: <PickerOption<String>>[
        PickerOption<String>(
          value: _kDisabledValue,
          label: 'Disabled',
          leading: AppIcon(
            Icons.block,
            size: 16,
            color: Theme.of(anchorContext).m3.onSurfaceVariant,
          ),
          selected: selectedProvider == null && !isAutoSelected,
        ),
        if (hasMultipleProviders)
          PickerOption<String>(
            value: kAutoCheapestProviderSlug,
            label: cheapest == null
                ? l.autoCheapest
                : l.autoCheapestCurrently(
                    cheapest.name,
                    '${cheapest.pricing.formatTokenPrice(cheapest.pricing.prompt)} in',
                  ),
            subtitle: cheapest == null ? null : _formatInOutPrice(cheapest),
            leading: AppIcon(
              Icons.bolt,
              size: 16,
              color: Theme.of(anchorContext).m3.onSurfaceVariant,
            ),
            selected: isAutoSelected,
          ),
        for (final provider in providersByTurnCost(model.providers))
          PickerOption<String>(
            value: provider.slug,
            label: provider.name,
            subtitle: _formatInOutPrice(provider),
            leading: buildIconWidget(
              provider.iconUrl,
              Icons.business,
              size: 16,
            ),
            selected:
                !isAutoSelected && selectedProvider?.slug == provider.slug,
          ),
      ],
    );
    if (picked == null) return;
    if (picked == _kDisabledValue) {
      onProviderChanged(null);
      return;
    }
    if (picked == kAutoCheapestProviderSlug) {
      onAutoSelected?.call();
      return;
    }
    for (final provider in model.providers) {
      if (provider.slug == picked) {
        onProviderChanged(provider);
        return;
      }
    }
  }

  /// Compact face shown when the pill is closed — only the current selection
  /// (icon + label), label ellipsized. Width follows content, unlike the
  /// wider open menu.
  Widget _buildCollapsedFace(BuildContext context) {
    final theme = Theme.of(context);
    final m3 = theme.m3;
    final l = AppLocalizations.of(context)!;
    final style = theme.textTheme.bodyMedium?.copyWith(
      color: m3.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    );

    final Widget iconWidget;
    final String label;
    if (isAutoSelected) {
      iconWidget = AppIcon(Icons.bolt, color: m3.onSurfaceVariant, size: 16);
      // Auto names the provider it uses right now, not just "Auto".
      final ModelProviderInfo? now = _cheapestProvider();
      label = now == null ? 'Auto' : 'Auto · ${now.name}';
    } else if (selectedProvider != null) {
      iconWidget = buildIconWidget(
        selectedProvider!.iconUrl,
        Icons.business,
        size: 16,
      );
      label = selectedProvider!.name;
    } else {
      iconWidget = const SizedBox.shrink();
      label = l.chooseProvider;
    }

    return Flexible(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (selectedProvider != null || isAutoSelected) ...[
            iconWidget,
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ),
    );
  }

  ModelProviderInfo? _cheapestProvider() =>
      autoProviderAmong(model.providers, model.id);

  /// "$0.04/M in · $0.5/M out · 137 tok/s": price both ways, and the
  /// measured speed when the catalogue has it.
  String _formatInOutPrice(ModelProviderInfo provider) {
    final inPrice = provider.pricing.formatTokenPrice(provider.pricing.prompt);
    final outPrice = provider.pricing.formatTokenPrice(
      provider.pricing.completion,
    );
    final double? tps = provider.throughput;
    final String speed = tps == null || tps <= 0
        ? ''
        : ' · ${tps.round()} tok/s';
    return '$inPrice in · $outPrice out$speed';
  }
}

class _AuthRequiredException implements Exception {
  const _AuthRequiredException();
}

// ─── Reusable private pieces ─────────────────────────────────────────────

/// One mode's data for the picker panel.
class _ModeRowData {
  final IconData icon;
  final String title;
  final String modelId;
  final String? modelName;
  final String? modelIconUrl;

  /// The provider chain, read-only (`Wafer → inference.net`).
  final String? providerLabel;
  final String reasoningEffort;
  final List<String> reasoningLevels;
  final ValueChanged<String> onPickReasoning;

  /// One line under the rows that says who picks what.
  final String? note;

  const _ModeRowData({
    required this.icon,
    required this.title,
    required this.modelId,
    required this.modelName,
    required this.reasoningEffort,
    required this.reasoningLevels,
    required this.onPickReasoning,
    this.modelIconUrl,
    this.providerLabel,
    this.note,
  });
}

/// The card at the top of the model screen: what Standard runs. Model and
/// providers are the server's choice and only shown; the reasoning level is
/// the reader's.
class _ModePickerPanel extends StatelessWidget {
  final _ModeRowData standard;
  final Widget Function(String?, IconData, {double size}) buildIconWidget;

  const _ModePickerPanel({
    required this.standard,
    required this.buildIconWidget,
  });

  @override
  Widget build(BuildContext context) => _modeCard(context, standard);

  Widget _modeCard(BuildContext context, _ModeRowData data) {
    final theme = Theme.of(context);
    final m3 = theme.m3;
    final bool canReason = data.reasoningLevels.length > 1;

    final Widget divider = Divider(
      height: 1,
      color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
    );

    final List<Widget> rows = <Widget>[
      _settingRow(
        context,
        icon: Icons.psychology_alt_outlined,
        label: 'Model',
        value: switch (data.modelName) {
          final String name => ChatModeSelector.stripLabPrefix(name),
          null => 'Loading…',
        },
        valueLeading: data.modelIconUrl == null
            ? null
            : buildIconWidget(
                data.modelIconUrl,
                Icons.psychology_alt,
                size: 16,
              ),
        // The server's choice: shown, not a control.
        onTap: null,
      ),
      if (data.providerLabel case final String providers
          when providers.isNotEmpty)
        _settingRow(
          context,
          icon: Icons.dns_outlined,
          label: 'Providers',
          value: providers,
          onTap: null,
        ),
      if (canReason)
        _settingRow(
          context,
          icon: Icons.tune_rounded,
          label: 'Reasoning',
          value: ChatModeService.reasoningLabel(data.reasoningEffort),
          onTap: (anchor) => _pick<String>(
            anchor,
            title: '${data.title} · Reasoning',
            onSelected: data.onPickReasoning,
            options: [
              for (final level in data.reasoningLevels)
                PickerOption<String>(
                  value: level,
                  label: ChatModeService.reasoningLabel(level),
                  selected: level == data.reasoningEffort,
                ),
            ],
          ),
        ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: m3.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AppIcon(data.icon, size: 20, color: m3.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  data.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (int i = 0; i < rows.length; i++) ...[divider, rows[i]],
          if (data.note case final String note) ...[
            divider,
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                note,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: m3.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// One full-width row of a mode card, built like the Provider row of the
  /// model cards below: icon, label, the value at the right end, a down
  /// arrow. The whole row is the tap target. The value gets all the width
  /// the label leaves, so a long model name is not squeezed into a pill.
  Widget _settingRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
    Widget? valueLeading,
    void Function(BuildContext anchor)? onTap,
  }) {
    final theme = Theme.of(context);
    final m3 = theme.m3;
    return Builder(
      builder: (anchorContext) => InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap == null ? null : () => onTap(anchorContext),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                AppIcon(icon, size: 21, color: m3.onSurfaceVariant),
                const SizedBox(width: 12),
                Text(label, style: theme.textTheme.bodyMedium),
                const SizedBox(width: 12),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (valueLeading != null) ...[
                        valueLeading,
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.right,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: m3.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // No arrow on a row that opens nothing.
                if (onTap != null)
                  AppIcon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: m3.onSurfaceVariant,
                  )
                else
                  const SizedBox(width: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Opens the shared searchable picker, anchored to the row.
  Future<void> _pick<T>(
    BuildContext anchor, {
    required List<PickerOption<T>> options,
    required ValueChanged<T> onSelected,
    String? hintText,
    String? title,
  }) async {
    final T? picked = await showSearchablePicker<T>(
      anchor,
      options: options,
      hintText: hintText,
      title: title,
    );
    if (picked != null) onSelected(picked);
  }
}

/// The three-way switch above the model list: All / Active / Inactive.
/// The app's one segmented switch, [ConnectedGroup].
class _ListFilterBar extends StatelessWidget {
  final _ModelListFilter value;
  final ValueChanged<_ModelListFilter> onChanged;

  const _ListFilterBar({required this.value, required this.onChanged});

  static String _labelFor(_ModelListFilter f) {
    switch (f) {
      case _ModelListFilter.all:
        return 'All';
      case _ModelListFilter.active:
        return 'Active';
      case _ModelListFilter.inactive:
        return 'Inactive';
    }
  }

  @override
  Widget build(BuildContext context) {
    return ConnectedGroup(
      labels: <String>[
        for (final _ModelListFilter f in _ModelListFilter.values) _labelFor(f),
      ],
      selected: value.index,
      onSelected: (int i) => onChanged(_ModelListFilter.values[i]),
      margin: EdgeInsets.zero,
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  const _StatChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m3 = theme.m3;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: m3.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(999),
      ),
      child: RichText(
        text: TextSpan(
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 11.5,
            color: m3.onSurfaceVariant,
            letterSpacing: 0.1,
          ),
          children: [
            TextSpan(text: label),
            const TextSpan(text: '  '),
            TextSpan(
              text: value,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11.5,
                color: theme.colorScheme.onSurface,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
