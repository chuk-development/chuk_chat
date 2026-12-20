// lib/features/chat/controllers/chat_model_selection_mixin.dart
//
// Shared chat-mode / model / reasoning-level plumbing for the desktop and
// mobile chat States.
//
// The composer's mode pill, the model menu and every send read the same four
// things: the active [ChatMode], that mode's model id, its provider slug and
// its reasoning level. Both States kept a byte-identical copy of the fields and
// of the eleven methods that project a stored [ModeConfig] into them. This
// mixin owns them once.
//
// The state lives here as public fields rather than in the host State, so the
// two files need no bridge accessors. [ModelProviderResolutionMixin] declares
// [selectedModelId] and [selectedProviderSlug] as abstract; the fields below
// satisfy it, which is why this mixin lists it as a superclass constraint.

import 'dart:async';

import 'package:flutter/foundation.dart'
    show kDebugMode, mapEquals, visibleForTesting;
import 'package:flutter/material.dart';

import 'package:chuk_chat/features/model_selection/model_selection_events.dart';
import 'package:chuk_chat/features/model_selection/screens/model_selector_page.dart';
import 'package:chuk_chat/features/agents/screens/agent_model_page.dart';
import 'package:chuk_chat/features/chat/controllers/model_provider_resolution_mixin.dart';
import 'package:chuk_chat/features/agents/roster/agent_model.dart';
import 'package:chuk_chat/features/chat/services/chat_mode_service.dart';
import 'package:chuk_chat/features/chat/services/chat_profile_service.dart';
import 'package:chuk_chat/features/chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_cache_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_prefetch_service.dart';
import 'package:chuk_chat/features/model_selection/services/retired_model_fallback.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/settings/services/user_preferences_service.dart';
import 'package:chuk_chat/features/chat/widgets/chat_mode_selector.dart';
import 'package:chuk_chat/features/model_selection/widgets/model_selection_dropdown.dart';

mixin ChatModelSelectionMixin<W extends StatefulWidget>
    on State<W>, ModelProviderResolutionMixin<W> {
  /// The model the next send uses. Empty until the mode config is restored.
  @override
  String selectedModelId = '';

  /// The provider pinned for [selectedModelId], or null while unresolved.
  @override
  String? selectedProviderSlug;

  /// The active chat mode. Every mode carries its own model, provider and
  /// reasoning level, so switching modes swaps all four at once.
  @override
  ChatMode chatMode = ChatModeService.fallbackMode;

  /// The active mode's reasoning level (`none` … `xhigh`, `none` = off).
  /// Loaded from the mode's config; each mode remembers its own.
  String reasoningEffort = ChatModeService.defaultConfig(
    ChatModeService.fallbackMode,
  ).reasoningEffort;

  /// Human name of the selected model, for the mode menu. Null until the
  /// model list has been cached — the menu then shows the raw id.
  String? selectedModelName;

  /// Models available from the composer's quick picker.
  List<ChatModelChoice> pickedModels = const <ChatModelChoice>[];

  /// Every other model the catalogue serves, below the picked ones.
  List<ChatModelChoice> otherModels = const <ChatModelChoice>[];

  /// Retired id → successor, from the catalogue the menu was built from.
  Map<String, String> _modelSuccessors = const <String, String>{};

  /// Keep the last custom model at the top when Standard is active.
  String? customModelId;

  /// What Standard runs now, for the short line under Standard in the mode
  /// menu: `DeepSeek V4.1 Flash`, without the release suffix (`1214`) and
  /// without the providers (those are on the model screen). Null until the
  /// server's profile is known.
  String? get standardDetail {
    final ChatProfile? profile = ChatProfileService.standard.value;
    if (profile == null) return null;
    return ChatModeSelector.stripLabPrefix(profile.modelName)
        .replaceFirst(RegExp(r'\s+\d{4}$'), '');
  }

  // --- Hooks the host State may override ---------------------------------

  /// True on the Agents thread screen. It restores its chat mode on every
  /// mount, so a save of the model id this process already wrote is skipped
  /// there (see [UserPreferencesService.saveSelectedModel]). chuk_chat's
  /// screen saves every time, in the Agents build too.
  bool get skipRepeatedModelSave => false;

  /// The chat on screen. Both chat States already provide it.
  String? get activeChatId;

  /// True where the chat on screen is an agent's thread: its model,
  /// provider and reasoning level are the agent's own
  /// ([ChatModelSelectionService]), not the account-wide mode. Those are
  /// exactly the screens that skip repeated model saves (the Agents thread
  /// on phone and desktop).
  bool get perAgentModel => skipRepeatedModelSave;

  /// The agent thread whose own model this composer shows and changes.
  /// The phone State overrides this with its own (equivalent) answer.
  @override
  String? get modelSelectionChatId => perAgentModel ? activeChatId : null;

  @override
  String? get providerAffinityChatId => activeChatId;

  /// Present the full model screen (add models, pin providers).
  ///
  /// The default pushes the standalone page — in an agent's thread, the
  /// agent's own model page, which is the profile's "Model" too. Desktop
  /// overrides this to prefer the redesigned settings modal, so "More models"
  /// and the settings menu land in the same place.
  Future<void> presentModelScreen() {
    final String? chatId = modelSelectionChatId;
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => chatId == null
            ? const ModelSelectorPage()
            : AgentModelPage(chatId: chatId),
      ),
    );
  }

  // --- An agent's own model --------------------------------------------

  /// The chat [syncChatScopedModel] last looked at.
  String? _syncedChatId;

  /// True while the composer shows an agent's own model rather than the
  /// account-wide mode, so dropping that model knows to put the mode back.
  bool _ownModelApplied = false;

  /// Fires when a provider pin changes (model screen, another device).
  StreamSubscription<void>? _modelSettingsSubscription;

  @override
  void initState() {
    super.initState();
    ChatModelSelectionService.instance.addListener(_onAgentModelChanged);
    ChatProfileService.standard.addListener(_onStandardProfileChanged);
    _modelSettingsSubscription = ModelSelectionEventBus().refreshStream.listen(
      (_) => unawaited(onModelSettingsChanged().catchError((Object _) {})),
    );
  }

  /// A provider was pinned, unpinned or set to Auto somewhere. The composer's
  /// model menu and the provider of the model on screen follow at once.
  ///
  /// Before, only the provider was reloaded. The menu list was rebuilt only
  /// when the model screen was opened from the composer, so a model enabled
  /// through the settings was missing from the menu until some unrelated
  /// action rebuilt it.
  @visibleForTesting
  Future<void> onModelSettingsChanged() async {
    if (!mounted) return;
    if (selectedModelId.isNotEmpty) {
      // Skip the dropdown mapping (may be stale); read the prefs directly.
      await loadProviderSlugForModel(selectedModelId, forceFromPrefs: true);
    }
    if (!mounted) return;
    await refreshPickedModels();
  }

  @override
  void didUpdateWidget(covariant W oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!perAgentModel && _syncedChatId == null) return;
    // The host State moves its chat id in its own didUpdateWidget, after this
    // one; look once the frame is done.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && modelSelectionChatId != _syncedChatId) {
        unawaited(syncChatScopedModel());
      }
    });
  }

  @override
  void dispose() {
    _modelSettingsSubscription?.cancel();
    ChatModelSelectionService.instance.removeListener(_onAgentModelChanged);
    ChatProfileService.standard.removeListener(_onStandardProfileChanged);
    super.dispose();
  }

  /// The server changed Standard (new model or providers). In Standard the
  /// composer follows at once; the next send already goes by profile.
  void _onStandardProfileChanged() {
    if (!mounted) return;
    if (chatMode != ChatMode.standard || modelSelectionChatId != null) {
      setState(() {}); // the menu's Standard line
      return;
    }
    unawaited(
      ChatModeService.loadConfig(ChatMode.standard)
          .then((config) => applyModeConfig(ChatMode.standard, config))
          .catchError((Object _) {}),
    );
  }

  void _onAgentModelChanged() {
    if (!mounted || modelSelectionChatId == null) return;
    unawaited(syncChatScopedModel().catchError((Object _) {}));
  }

  @override
  void onChatScopedModelMismatch() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(syncChatScopedModel().catchError((Object _) {}));
    });
  }

  /// Puts the agent's own model, provider and reasoning level into the
  /// composer, so the pill names what the next send runs on. With no own
  /// model the composer keeps — or gets back — the account-wide mode.
  ///
  /// The own model shows as Custom: that is what it is, one specific model,
  /// and the pill then names it. The account-wide mode is not written.
  Future<void> syncChatScopedModel() async {
    final String? chatId = modelSelectionChatId;
    _syncedChatId = chatId;
    if (chatId == null) return;
    final own = await ChatModelSelectionService.instance.load(chatId);
    if (!mounted || modelSelectionChatId != chatId) return;
    if (own == null) {
      if (!_ownModelApplied) return;
      _ownModelApplied = false;
      final mode = await ChatModeService.load();
      final config = await ChatModeService.loadConfig(mode);
      if (!mounted || modelSelectionChatId != chatId) return;
      await applyModeConfig(mode, config);
      return;
    }
    _ownModelApplied = true;
    final String effort = ChatModeService.sanitizeReasoningForModel(
      own.reasoningEffort ?? reasoningEffort,
      modelId: own.modelId,
      providerSlug: own.providerSlug,
    );
    if (chatMode == ChatMode.custom &&
        selectedModelId == own.modelId &&
        selectedProviderSlug == own.providerSlug &&
        reasoningEffort == effort) {
      return;
    }
    setState(() {
      chatMode = ChatMode.custom;
      selectedModelId = own.modelId;
      selectedProviderSlug = own.providerSlug;
      reasoningEffort = effort;
    });
    await refreshSelectedModelName(own.modelId);
  }

  /// A model picked in an agent's composer becomes that agent's own
  /// model, at the level it already runs at.
  ///
  /// The agent default model stays on Auto (no provider) unless the agent
  /// already has a provider of its own for it: a pick in the composer never
  /// pins a provider the user did not choose (CHAT-152).
  Future<void> _pickAgentModel(String chatId, String modelId) async {
    final own = await ChatModelSelectionService.instance.load(chatId);
    String? provider = own?.modelId == modelId
        ? own!.providerSlug
        : modelId == AgentModel.defaultModelId
        ? ''
        : await AgentModel.providerFor(modelId);
    if (provider != null && provider.isEmpty) {
      await AgentModel.setOwn(
        chatId,
        modelId: modelId,
        providerSlug: '',
        reasoningEffort: own?.reasoningEffort ?? reasoningEffort,
      );
      if (!mounted) return;
      await syncChatScopedModel();
      await refreshPickedModels();
      return;
    }
    if (provider == null) {
      // A cold catalogue: fetch it once and ask again.
      await ModelPrefetchService.prefetch();
      provider = await AgentModel.providerFor(modelId);
    }
    if (!mounted || provider == null || provider.isEmpty) return;
    await AgentModel.setOwn(
      chatId,
      modelId: modelId,
      providerSlug: provider,
      reasoningEffort: own?.reasoningEffort ?? reasoningEffort,
    );
    if (!mounted) return;
    await syncChatScopedModel();
    await refreshPickedModels();
  }

  // --- Shared logic -------------------------------------------------------

  /// Resolve the selected model's human name for the mode sheet.
  ///
  /// Pass the id explicitly when reacting to a change, so a slow lookup for
  /// a model the reader has already moved on from cannot overwrite the
  /// name of the current one.
  Future<void> refreshSelectedModelName([String? modelId]) async {
    final target = modelId ?? selectedModelId;
    final name = await ModelCacheService.displayNameFor(target);
    if (!mounted || target != selectedModelId || name == selectedModelName) {
      return;
    }
    setState(() {
      selectedModelName = name;
    });
  }

  /// A fresh install has no recent custom choice.
  Future<void> refreshCustomModelId() async {
    final used = await ChatModeService.hasStoredConfig(ChatMode.custom);
    final id = used
        ? (await ChatModeService.loadConfig(ChatMode.custom)).modelId
        : null;
    if (mounted && id != customModelId) setState(() => customModelId = id);
  }

  /// Models the reader has picked for the composer.
  ///
  /// Source of truth is `user_model_providers` in Supabase: a model lands
  /// there as soon as a provider is pinned for it on the model screen, so
  /// "picked" needs no second table. The mode default and the model in use
  /// are always included — a menu that cannot show what is running would
  /// be worse than useless.
  Future<void> refreshPickedModels() async {
    final user = SupabaseService.auth.currentUser;
    if (user == null) return;

    // Offline first: the device snapshot paints the menu straight away,
    // even with no network and before the first sync of a cold start.
    final local = await ModelCacheService.loadProviderPreferences(user.id);
    await applyPickedModels(local);

    // Then the truth. `loadAllProviderPreferences` writes the snapshot back
    // on success, so a model unpinned on another device disappears here on
    // the next look instead of lingering until something else rewrote the
    // cache — which is how it lingered before.
    try {
      final remote = await UserPreferencesService.loadAllProviderPreferences();
      if (!mapEquals(remote, local)) await applyPickedModels(remote);
    } catch (_) {
      // No network: the snapshot already on screen is the best answer.
    }
  }

  /// Turn provider preferences into the menu's model list.
  ///
  /// Every id is first mapped to the model that serves it today: a pin or a
  /// saved selection of a retired id (`deepseek/deepseek-v4.1-flash`, now
  /// served by `…-1017`) is the same model as its successor and must not
  /// show as a second row under a made-up name. The mapping comes from the
  /// catalog's `replaces` tags (api_server `retired_models.py`), by id only.
  Future<void> applyPickedModels(Map<String, String> prefs) async {
    final rawIds = <String>{
      // Standard's model, so it stays reachable as a Custom pick too.
      ChatModeService.defaultConfig(ChatMode.standard).modelId,
      if (selectedModelId.isNotEmpty) selectedModelId,
      // Only models that still have a provider pinned. An empty slug means
      // the pin was taken away, and the model is no longer picked.
      for (final entry in prefs.entries)
        if (entry.value.trim().isNotEmpty) entry.key,
    };

    var catalogue = await ModelCacheService.loadAvailableModels();
    bool namesMissing(List<Map<String, dynamic>> list) {
      final known = {
        for (final model in list)
          if (model['id'] is String) model['id'] as String,
      };
      final successors = retiredModelSuccessors(list);
      return rawIds.any(
        (id) => !known.contains(currentModelId(id, successors)),
      );
    }

    // A name the catalogue does not carry would be shown as the raw
    // OpenRouter slug. Fetch the list once instead of printing the id.
    if (catalogue.isEmpty || namesMissing(catalogue)) {
      await ModelPrefetchService.prefetch();
      catalogue = await ModelCacheService.loadAvailableModels();
    }

    final successors = retiredModelSuccessors(catalogue);
    final names = <String, String>{
      for (final model in catalogue)
        if (model['id'] is String && model['name'] is String)
          model['id'] as String: model['name'] as String,
    };
    // What has to be on the menu even when the catalogue does not list it:
    // Standard's model and the model in use.
    final keep = <String>{
      currentModelId(
        ChatModeService.defaultConfig(ChatMode.standard).modelId,
        successors,
      ),
      if (selectedModelId.isNotEmpty)
        currentModelId(selectedModelId, successors),
    };
    final ids = <String>{
      for (final id in rawIds)
        if (currentModelId(id, successors) case final current
            when names.isEmpty ||
                names.containsKey(current) ||
                keep.contains(current))
          current,
    };

    int byName(ChatModelChoice a, ChatModelChoice b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase());

    final picked = <ChatModelChoice>[
      for (final id in ids)
        ChatModelChoice(
          id: id,
          name: names[id] ?? prettyModelId(id),
          // The successor's own pin only: a retired id's provider need
          // not serve the successor, so it is not carried over.
          providerSlug: prefs[id]?.trim() ?? '',
        ),
    ]..sort(byName);

    // The rest of the catalogue: every model the server serves, so the
    // menu offers all of them, not only the pinned ones (CHAT-360).
    final everything = <ChatModelChoice>[
      for (final model in catalogue)
        if (model['id'] case final String id
            when id.isNotEmpty && !ids.contains(id))
          ChatModelChoice(id: id, name: names[id] ?? prettyModelId(id)),
    ]..sort(byName);

    if (!mounted) return;
    setState(() {
      pickedModels = picked;
      otherModels = everything;
      _modelSuccessors = successors;
    });
  }

  /// [id] as the menu lists it: its successor when the catalogue retired
  /// it, so the row of the model in use is the one marked current.
  String menuModelId(String id) =>
      id.isEmpty ? id : currentModelId(id, _modelSuccessors);

  /// The full model screen: add models, pin providers.
  Future<void> openModelScreen() async {
    if (modelSelectionChatId != null) {
      // The agent's model page writes the agent's own record; read it
      // back rather than the account-wide model.
      await presentModelScreen();
      if (!mounted) return;
      await syncChatScopedModel();
      await refreshPickedModels();
      return;
    }
    // Only a genuinely new pick should flip the composer into Custom. Merely
    // browsing the screen — pinning a provider, retuning Standard — must
    // leave the active mode untouched, so compare against the model in use.
    final String before = selectedModelId;
    await presentModelScreen();
    if (!mounted) return;
    final selected = await UserPreferencesService.loadSelectedModel();
    if (mounted &&
        selected != null &&
        selected.isNotEmpty &&
        selected != before) {
      await applyModelSelection(selected);
    }
    await refreshPickedModels();
  }

  /// Switch mode, swapping in that mode's own model, provider and reasoning
  /// level. The next send uses them.
  ///
  /// In an agent's thread, Standard is the app default: picking it drops
  /// the agent's own model, so it follows that default.
  Future<void> setChatMode(ChatMode mode) async {
    final String? chatId = modelSelectionChatId;
    if (chatId != null) {
      _ownModelApplied = false;
      await AgentModel.useDefault(chatId);
      if (!mounted) return;
    }
    await ChatModeService.save(mode);
    final config = await ChatModeService.loadConfig(mode);
    await applyModeConfig(mode, config);
  }

  /// Set the reasoning level for the active mode. The store clamps it to what
  /// the mode's stored provider allows and hands back the result, which is
  /// the single source of truth — adopt it rather than a locally clamped copy.
  ///
  /// In an agent's thread the level is the agent's own: it is stored
  /// with the agent's model (which the agent then has, if it followed
  /// the default until now), and the account-wide mode is not touched.
  Future<void> setReasoningEffort(String level) async {
    final String? chatId = modelSelectionChatId;
    if (chatId != null) {
      final own = await ChatModelSelectionService.instance.load(chatId);
      if (own == null) {
        // No own model: the agent runs the agent default on Auto. A new
        // level keeps it there and pins no provider (CHAT-152).
        final saved = await AgentModel.setOwn(
          chatId,
          modelId: AgentModel.defaultModelId,
          providerSlug: '',
          reasoningEffort: level,
        );
        if (!mounted) return;
        setState(() {
          reasoningEffort = saved.reasoningEffort ?? level;
        });
        return;
      }
      final String modelId = own.modelId;
      final String provider = own.providerSlug;
      if (!mounted) return;
      if (modelId.isNotEmpty && provider.isNotEmpty) {
        final saved = await AgentModel.setOwn(
          chatId,
          modelId: modelId,
          providerSlug: provider,
          reasoningEffort: level,
        );
        if (!mounted) return;
        setState(() {
          reasoningEffort = saved.reasoningEffort ?? level;
        });
        await syncChatScopedModel();
        return;
      }
    }
    final config = await ChatModeService.setReasoningForMode(chatMode, level);
    if (!mounted) return;
    setState(() {
      reasoningEffort = config.reasoningEffort;
    });
  }

  /// The reasoning effort to actually send, clamped to what [modelId]'s real
  /// server-provided ladder allows. The stored [reasoningEffort] is already
  /// clamped whenever the model or level changes, but the catalog cache can
  /// hydrate after a send is queued (cold start) or the send may target a
  /// different model than the composer's (resend/continue), so clamp again at
  /// the send site — a level the model does not support must never leave here.
  String clampedReasoningEffort(String modelId, String? providerSlug) =>
      ChatModeService.sanitizeReasoningForModel(
        reasoningEffort,
        modelId: modelId,
        providerSlug: providerSlug ?? '',
      );

  /// Apply a model the reader picked directly. Picking a specific model IS the
  /// Custom mode — an arbitrary model at its own reasoning level. Standard's
  /// model is the server's and is never overwritten from here, so the pick
  /// records against Custom and switches to it. Reload the pinned provider so model and provider cannot drift apart on
  /// the next send.
  ///
  /// In an agent's thread the pick is the agent's own model instead; the
  /// account-wide Custom slot is left alone.
  Future<void> applyModelSelection(String modelId, {String? effort}) async {
    final String? chatId = modelSelectionChatId;
    if (chatId != null) {
      await _pickAgentModel(chatId, modelId);
      return;
    }
    setState(() {
      selectedModelId = modelId;
      chatMode = ChatMode.custom;
    });
    await ChatModeService.save(ChatMode.custom);
    ModelSelectionDropdown.selectedModelNotifier.value = modelId;
    await UserPreferencesService.saveSelectedModel(
      modelId,
      skipIfUnchanged: skipRepeatedModelSave,
    );
    if (!mounted) return;
    await loadProviderSlugForModel(modelId, forceFromPrefs: true);
    final config = await ChatModeService.setModelForMode(
      ChatMode.custom,
      modelId: modelId,
      providerSlug: selectedProviderSlug ?? '',
      reasoningEffort: effort,
    );
    if (mounted && config.reasoningEffort != reasoningEffort) {
      setState(() {
        reasoningEffort = config.reasoningEffort;
      });
    }
    await refreshSelectedModelName(modelId);
    await refreshCustomModelId();
    await refreshPickedModels();
  }

  /// Bring back the mode the reader last used, and with it that mode's own
  /// model, provider and reasoning level. The mode config is the single
  /// source of truth for what a send uses; this projects it into the live
  /// fields and keeps the shared selected-model plumbing in step.
  Future<void> restoreChatMode() async {
    final mode = await ChatModeService.load();
    final config = await ChatModeService.loadConfig(mode);
    await applyModeConfig(mode, config);
    // An agent's own model sits on top of the mode it just restored.
    _ownModelApplied = false;
    if (mounted) await syncChatScopedModel();
  }

  /// Project [config] for [mode] into the live fields and the shared
  /// selected-model plumbing, then refresh the derived UI. Safe to call more
  /// than once — it is idempotent.
  Future<void> applyModeConfig(ChatMode mode, ModeConfig config) async {
    if (!mounted) return;
    setState(() {
      chatMode = mode;
      reasoningEffort = config.reasoningEffort;
      selectedModelId = config.modelId;
      selectedProviderSlug = config.providerSlug;
    });
    ModelSelectionDropdown.selectedModelNotifier.value = config.modelId;
    await UserPreferencesService.saveSelectedModel(
      config.modelId,
      skipIfUnchanged: skipRepeatedModelSave,
    );
    // Standard keeps its profile marker, which the lookup below prefers; the
    // per-model pin applies only in custom mode or when the mode pins nothing. Awaited so it cannot race the unawaited read the
    // model-selection listener starts from the notifier above.
    if (!mounted) return;
    await loadProviderSlugForModel(config.modelId, forceFromPrefs: true);
    if (mounted && (selectedProviderSlug ?? '').isEmpty) {
      setState(() {
        selectedProviderSlug = config.providerSlug;
      });
    }
    if (!mounted) return;
    await refreshSelectedModelName(config.modelId);
    await refreshCustomModelId();
    await refreshPickedModels();
  }

  /// Load the user's saved model preference.
  ///
  /// The active mode's config is the single source of truth for the model,
  /// provider and reasoning level. It always yields a model (baked defaults),
  /// so this simply projects it — no separate saved-vs-default branch to keep
  /// in step.
  Future<void> loadSavedModelPreference() async {
    try {
      await restoreChatMode();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error loading saved model preference: $e');
      }
    }
  }
}
