/// What an agent runs on, in one answer: its own model when it has one, the
/// agent default (DeepSeek V4 Flash) when it has not.
///
/// ## The one model of "model, provider, reasoning"
///
/// * **An agent's own model** — model, provider and reasoning level — is
///   stored per agent thread in [ChatModelSelectionService]. The agent
///   profile (the model page, [AgentModelState]) reads and writes this one
///   record; an Agents thread's composer has no model picker. The relay send
///   resolves it again at send time, so what the profile shows is what runs.
/// * **The agent default** ([AgentModel.defaultConfig], DeepSeek V4 Flash)
///   is what an agent with no model of its own runs on. A plain chat keeps
///   the composer's mode — Standard or Custom ([ChatModeService]).
///
/// Nothing else picks an agent's model. Every change is also sent to the
/// host (`agent_model_set`, docs/agents/AGENT_MODEL.md), which stores it per
/// thread in its state database. The host's copy is the one that lasts: it
/// runs the agent's scheduled jobs on it, it wins over the model a task
/// names, and its status frame reports it (`source: agent`). A reinstalled
/// app has no local record and takes the host's ([adoptFromHost]).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/chat/services/chat_mode_service.dart';
import 'package:chuk_chat/features/chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_cache_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/chat/widgets/chat_mode_selector.dart'
    show ChatModeSelector, prettyModelId;
import 'package:chuk_chat/features/model_selection/widgets/model_selection_dropdown.dart'
    show kAutoCheapestProviderSlug;

/// One provider of a model, as the account's catalogue lists it.
@immutable
class AgentProvider {
  const AgentProvider({
    required this.slug,
    required this.name,
    this.promptPrice,
    this.completionPrice,
    this.contextLength,
    this.iconUrl,
  });

  final String slug;
  final String name;

  /// The provider's logo, as the catalogue names it.
  final String? iconUrl;

  /// USD per token, as the catalogue ships it. Null when it is not listed.
  final double? promptPrice;
  final double? completionPrice;
  final int? contextLength;

  static AgentProvider? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final slug = raw['slug'];
    if (slug is! String || slug.isEmpty) return null;
    final name = raw['name'];
    final pricing = raw['pricing'];
    double? price(String key) {
      if (pricing is! Map) return null;
      final value = pricing[key];
      return value is num ? value.toDouble() : null;
    }

    final context = raw['context_length'];
    final icon = raw['icon_url'];
    return AgentProvider(
      slug: slug,
      name: name is String && name.trim().isNotEmpty
          ? name.trim()
          : providerLabelFromSlug(slug),
      promptPrice: price('prompt'),
      completionPrice: price('completion'),
      contextLength: context is num ? context.toInt() : null,
      iconUrl: icon is String && icon.isNotEmpty ? icon : null,
    );
  }

  /// `$0.14 in · $0.42 out per 1M`, or null when the catalogue has no price.
  String? get priceLine {
    final input = promptPrice;
    final output = completionPrice;
    if (input == null && output == null) return null;
    if ((input ?? 0) == 0 && (output ?? 0) == 0) return 'Free';
    return '${formatPerMillion(input ?? 0)} in · '
        '${formatPerMillion(output ?? 0)} out per 1M';
  }
}

/// One model of the catalogue, with the providers that serve it.
@immutable
class AgentCatalogueModel {
  const AgentCatalogueModel({
    required this.id,
    required this.name,
    required this.providers,
  });

  final String id;
  final String name;
  final List<AgentProvider> providers;

  /// The name without the lab prefix (`DeepSeek: V4 Flash` → `V4 Flash`).
  String get shortName => ChatModeSelector.stripLabPrefix(name);

  AgentProvider? provider(String slug) {
    for (final candidate in providers) {
      if (candidate.slug == slug) return candidate;
    }
    return null;
  }

  /// The provider with the lowest output price, or null with none listed.
  AgentProvider? get cheapest {
    AgentProvider? best;
    for (final candidate in providers) {
      final price = candidate.completionPrice;
      if (price == null) continue;
      if (best == null || price < best.completionPrice!) best = candidate;
    }
    return best ?? (providers.isEmpty ? null : providers.first);
  }

  static AgentCatalogueModel? fromJson(Map<String, dynamic> raw) {
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    final name = raw['name'];
    final providers = <AgentProvider>[
      if (raw['providers'] is List)
        for (final entry in raw['providers'] as List)
          ?AgentProvider.fromJson(entry),
    ];
    return AgentCatalogueModel(
      id: id,
      name: name is String && name.trim().isNotEmpty
          ? name.trim()
          : prettyModelId(id),
      providers: providers,
    );
  }
}

/// What an agent runs on right now.
@immutable
class AgentModelState {
  const AgentModelState({
    required this.own,
    required this.defaultMode,
    required this.defaultConfig,
    this.defaultEffort,
  });

  /// The reasoning level the agent runs the default model at, when it was
  /// changed from the default's own level. The default has no provider
  /// (Auto), so it has no [own] record to carry it.
  final String? defaultEffort;

  /// The agent's own model, or null when it follows the app default.
  final ChatModelSelection? own;

  /// The composer mode the app default comes from.
  final ChatMode defaultMode;

  /// That mode's model, provider and reasoning level.
  final ModeConfig defaultConfig;

  bool get followsDefault => own == null;

  String get modelId => own?.modelId ?? defaultConfig.modelId;
  String get providerSlug => own?.providerSlug ?? defaultConfig.providerSlug;

  /// The level the next run asks for, clamped to what the model allows.
  String get reasoningEffort => ChatModeService.sanitizeReasoningForModel(
    own?.reasoningEffort ?? defaultEffort ?? defaultConfig.reasoningEffort,
    modelId: modelId,
    providerSlug: providerSlug,
  );

  /// `Standard` or `Custom`: the name of the default it follows.
  String get defaultLabel => switch (defaultMode) {
    ChatMode.standard => 'Standard',
    ChatMode.custom => 'Custom',
  };
}

/// Reads and writes an agent's model. Static, like the services it sits on.
class AgentModel {
  AgentModel._();

  /// The agent behind [chatId] (its thread key): own model or default.
  static Future<AgentModelState> resolve(String chatId) async {
    final own = chatId.isEmpty
        ? null
        : await ChatModelSelectionService.instance.load(chatId);
    return AgentModelState(
      own: own,
      defaultMode: defaultMode,
      defaultConfig: defaultConfig,
      defaultEffort: own == null ? await _loadDefaultEffort(chatId) : null,
    );
  }

  static String _defaultEffortKey(String chatId) =>
      'agent_default_effort_$chatId';

  static Future<String?> _loadDefaultEffort(String chatId) async {
    if (chatId.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final String? effort = prefs.getString(_defaultEffortKey(chatId));
    return effort == null || effort.isEmpty ? null : effort;
  }

  static Future<void> _saveDefaultEffort(String chatId, String? effort) async {
    if (chatId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    if (effort == null || effort.isEmpty) {
      await prefs.remove(_defaultEffortKey(chatId));
    } else {
      await prefs.setString(_defaultEffortKey(chatId), effort);
    }
  }

  /// What an agent with no model of its own runs on: DeepSeek V4.1 Flash
  /// (owner, 2026-11-12). Fixed for agents, not the composer's account-wide
  /// mode: an Agents thread has no model picker, so the model is only ever
  /// chosen in the agent's settings. The relay send falls back to it too
  /// ([defaultSelection], `AgentsChatTransport`).
  static const String defaultModelId = 'deepseek/deepseek-v4.1-flash-1017';

  /// The default's provider, reasoning level and the mode it is labelled as.
  /// No provider: the API picks one per run (Auto, owner 2026-11-19).
  static const ModeConfig defaultConfig = ModeConfig(
    modelId: defaultModelId,
    providerSlug: '',
    reasoningEffort: 'low',
  );
  static const ChatMode defaultMode = ChatMode.standard;

  /// [defaultConfig] as the record the relay send resolves to.
  static ChatModelSelection get defaultSelection => ChatModelSelection(
    modelId: defaultConfig.modelId,
    providerSlug: defaultConfig.providerSlug,
    reasoningEffort: ChatModeService.sanitizeReasoningForModel(
      defaultConfig.reasoningEffort,
      modelId: defaultConfig.modelId,
      providerSlug: defaultConfig.providerSlug,
    ),
  );

  /// How long a page or a row waits for the model data before it shows what
  /// it has ([fallbackState], a Retry row). The waiting widget owns the
  /// timer, so it goes with the widget.
  static const Duration loadTimeout = Duration(seconds: 8);

  /// [resolve] that does not throw: a read that fails falls back on its own
  /// (no own model when the stored choice cannot be read). A read that hangs is the
  /// caller's watchdog's job ([loadTimeout]).
  static Future<AgentModelState> resolveOrFallback(String chatId) async {
    Future<T> safely<T>(Future<T> Function() read, T fallback) async {
      try {
        return await read();
      } catch (e) {
        if (kDebugMode) debugPrint('AgentModel: read failed: $e');
        return fallback;
      }
    }

    final ChatModelSelection? own = chatId.isEmpty
        ? null
        : await safely<ChatModelSelection?>(
            () => ChatModelSelectionService.instance.load(chatId),
            null,
          );
    return AgentModelState(
      own: own,
      defaultMode: defaultMode,
      defaultConfig: defaultConfig,
      defaultEffort: own == null
          ? await safely<String?>(() => _loadDefaultEffort(chatId), null)
          : null,
    );
  }

  /// What to show when the agent's model could not be read in time: the
  /// agent default.
  static AgentModelState fallbackState() => const AgentModelState(
    own: null,
    defaultMode: defaultMode,
    defaultConfig: defaultConfig,
  );

  /// The catalogue as this device last cached it. Empty before the first
  /// model fetch of the install.
  static Future<List<AgentCatalogueModel>> catalogue() async {
    final override = debugCatalogue;
    if (override != null) return override();
    try {
      final raw = await ModelCacheService.loadAvailableModels();
      return <AgentCatalogueModel>[
        for (final entry in raw) ?AgentCatalogueModel.fromJson(entry),
      ];
    } catch (_) {
      // An unreadable cache is an empty one: the caller fetches or says so.
      return const <AgentCatalogueModel>[];
    }
  }

  /// Test seam: replaces the device cache as the catalogue.
  @visibleForTesting
  static Future<List<AgentCatalogueModel>> Function()? debugCatalogue;

  /// The provider a newly picked model starts on: the one pinned for it on
  /// the model screen, else the cheapest the catalogue lists. Null when the
  /// catalogue does not know the model.
  static Future<String?> providerFor(
    String modelId, {
    List<AgentCatalogueModel>? models,
  }) async {
    final list = models ?? await catalogue();
    AgentCatalogueModel? model;
    for (final candidate in list) {
      if (candidate.id == modelId) {
        model = candidate;
        break;
      }
    }
    final pinned = await _pinnedProvider(modelId);
    if (pinned != null &&
        (model == null ||
            model.providers.isEmpty ||
            model.provider(pinned) != null)) {
      return pinned;
    }
    return model?.cheapest?.slug;
  }

  static Future<String?> _pinnedProvider(String modelId) async {
    String? userId;
    try {
      userId = SupabaseService.auth.currentUser?.id;
    } catch (_) {
      userId = null;
    }
    if (userId == null) return null;
    try {
      final prefs = await ModelCacheService.loadProviderPreferences(userId);
      final slug = prefs[modelId]?.trim();
      if (slug == null || slug.isEmpty || slug == kAutoCheapestProviderSlug) {
        return null;
      }
      return slug;
    } catch (_) {
      return null;
    }
  }

  /// Gives the agent its own model. [reasoningEffort] is clamped to what
  /// the model allows before it is stored.
  static Future<ChatModelSelection> setOwn(
    String chatId, {
    required String modelId,
    required String providerSlug,
    required String reasoningEffort,
  }) async {
    if (providerSlug.isEmpty && modelId != defaultModelId) {
      // Auto is only the default model's: another model gets its cheapest
      // provider, as a model picked on the page does.
      providerSlug = await providerFor(modelId) ?? '';
      if (providerSlug.isEmpty) {
        throw ArgumentError('No provider is known for $modelId');
      }
    }
    if (providerSlug.isEmpty) {
      // Auto has no local record (a record needs a provider). The default
      // model on Auto is the agent default; its level is kept apart.
      final String effort = ChatModeService.sanitizeReasoningForModel(
        reasoningEffort,
        modelId: modelId,
        providerSlug: providerSlug,
      );
      final auto = ChatModelSelection(
        modelId: modelId,
        providerSlug: '',
        reasoningEffort: effort,
      );
      await ChatModelSelectionService.instance.clear(chatId);
      await _saveDefaultEffort(
        chatId,
        effort == defaultConfig.reasoningEffort ? null : effort,
      );
      unawaited(_pushToHost(chatId, auto));
      return auto;
    }
    final selection = ChatModelSelection(
      modelId: modelId,
      providerSlug: providerSlug,
      reasoningEffort: ChatModeService.sanitizeReasoningForModel(
        reasoningEffort,
        modelId: modelId,
        providerSlug: providerSlug,
      ),
    );
    await ChatModelSelectionService.instance.save(chatId, selection);
    unawaited(_pushToHost(chatId, selection));
    return selection;
  }

  /// Drops the agent's own model: it follows the app default again.
  static Future<void> useDefault(String chatId) async {
    await ChatModelSelectionService.instance.clear(chatId);
    await _saveDefaultEffort(chatId, null);
    unawaited(_pushToHost(chatId, null));
  }

  /// The host's stored model for [chatId] (`source: agent` in its status
  /// frame). The host row is what runs, so the local record follows it:
  /// after a reinstall, and when the row was changed elsewhere (another
  /// device, the host itself). Otherwise the settings showed one model while
  /// another one ran (CHAT-146).
  static Future<void> adoptFromHost(
    String chatId, {
    required String modelId,
    String? providerSlug,
    String? reasoningEffort,
  }) async {
    if (chatId.isEmpty || modelId.isEmpty) return;
    final own = await ChatModelSelectionService.instance.load(chatId);
    if (providerSlug == null || providerSlug.isEmpty) {
      // A host row with no provider is Auto. The local record cannot hold
      // that; the agent default can (DeepSeek V4.1 Flash on Auto). So the
      // default model on Auto is "no own record here". Another model on
      // Auto has no local form and keeps the record as it is.
      if (modelId == defaultModelId) {
        if (own != null) await ChatModelSelectionService.instance.clear(chatId);
        await _saveDefaultEffort(
          chatId,
          reasoningEffort == defaultConfig.reasoningEffort
              ? null
              : reasoningEffort,
        );
      }
      return;
    }
    if (own != null &&
        own.modelId == modelId &&
        own.providerSlug == providerSlug &&
        (reasoningEffort == null || own.reasoningEffort == reasoningEffort)) {
      return;
    }
    await ChatModelSelectionService.instance.save(
      chatId,
      ChatModelSelection(
        modelId: modelId,
        providerSlug: providerSlug,
        reasoningEffort: reasoningEffort,
      ),
    );
  }

  /// Test seam: replaces the relay send of `agent_model_set`.
  @visibleForTesting
  static Future<void> Function(Map<String, dynamic> payload)? debugSendFrame;

  /// Sends the agent's model to the host. Never throws: with no host
  /// connected the local record still holds, and the next change sends again.
  static Future<void> _pushToHost(
    String chatId,
    ChatModelSelection? selection,
  ) async {
    if (chatId.isEmpty) return;
    final payload = <String, dynamic>{
      'type': 'agent_model_set',
      'session_key': chatId,
      'model': selection?.modelId,
      if (selection != null && selection.providerSlug.isNotEmpty)
        'provider': selection.providerSlug,
      if (selection?.reasoningEffort case final String effort)
        'reasoning_effort': effort,
    };
    try {
      final send = debugSendFrame;
      if (send != null) {
        await send(payload);
        return;
      }
      final Object? controller = AgentsRelayLink.instance.controller.value;
      if (controller is! AgentsRelayClient) return;
      await controller.sendControlFrame(payload);
    } catch (e) {
      if (kDebugMode) debugPrint('AgentModel: host push failed: $e');
    }
  }
}

/// `fireworks/serverless` → `Fireworks`; `deepinfra` → `Deepinfra`. Only for a
/// slug the catalogue does not name; the catalogue's own name always wins.
String providerLabelFromSlug(String slug) {
  final head = slug.split('/').first.trim();
  if (head.isEmpty) return slug;
  return head
      .split(RegExp(r'[-_]'))
      .where((part) => part.isNotEmpty)
      .map((part) => part[0].toUpperCase() + part.substring(1))
      .join(' ');
}

/// The provider's name for [slug] from [models], else from the slug itself.
String providerLabel(
  String slug, {
  String? modelId,
  List<AgentCatalogueModel> models = const <AgentCatalogueModel>[],
}) {
  if (slug.isEmpty) return 'Automatic';
  for (final model in models) {
    if (modelId != null && model.id != modelId) continue;
    final provider = model.provider(slug);
    if (provider != null) return provider.name;
  }
  return providerLabelFromSlug(slug);
}

/// The model's short name from [models], else a prettified id.
String modelLabel(
  String modelId, {
  List<AgentCatalogueModel> models = const <AgentCatalogueModel>[],
}) {
  for (final model in models) {
    if (model.id == modelId) return model.shortName;
  }
  return ChatModeSelector.stripLabPrefix(prettyModelId(modelId));
}

/// `$0.42` per million tokens from a per-token price.
String formatPerMillion(double perToken) {
  final perMillion = perToken * 1000000;
  if (perMillion == 0) return r'$0';
  if (perMillion >= 10) return '\$${perMillion.toStringAsFixed(1)}';
  if (perMillion >= 1) return '\$${perMillion.toStringAsFixed(2)}';
  final text = perMillion
      .toStringAsFixed(3)
      .replaceAll(RegExp(r'0+$'), '')
      .replaceAll(RegExp(r'\.$'), '');
  return '\$$text';
}
