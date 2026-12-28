import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_service.dart';
import 'package:chuk_chat/features/agents/thread/agents_tool_call_handler.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_tag_parser.dart';
import 'package:chuk_chat/features/chat/composer/follow_up_queue.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart'
    show NativeToolCall;
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/chat/prompt_cache/prompt_context.dart';
import 'package:chuk_chat/features/chat/prompt_cache/reasoning_replay.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/connectors/chukdoo/chukdoo_connector.dart';
import 'package:chuk_chat/features/connectors/chukdoo/chukdoo_tool_bridge.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_availability.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_catalogue.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_on_demand.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_service.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_sync_service.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_tool_bridge.dart';
import 'package:chuk_chat/features/model_selection/services/per_model_system_prompt_service.dart';
import 'package:chuk_chat/features/tools/computer/computer_tools.dart';
import 'package:chuk_chat/features/tools/handlers/notes_tools.dart';
import 'package:chuk_chat/features/tools/handlers/platform_tools.dart'
    as platform_tools;
import 'package:chuk_chat/features/tools/models/client_tool.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/tools/parsing/tool_parser.dart';
import 'package:chuk_chat/features/tools/parsing/tool_sanitizer.dart';
import 'package:chuk_chat/features/tools/services/tool_concurrency.dart';
import 'package:chuk_chat/features/tools/services/tool_enforcer.dart';
import 'package:chuk_chat/features/tools/services/tool_executor.dart';
import 'package:chuk_chat/features/tools/services/tool_loop.dart';
import 'package:chuk_chat/features/tools/services/tool_pairing_validator.dart';
import 'package:chuk_chat/features/tools/services/tool_prompt_builder.dart';
import 'package:chuk_chat/features/tools/services/tool_registry.dart';
import 'package:chuk_chat/features/tools/services/tool_repeat_policy.dart';
import 'package:chuk_chat/features/tools/services/tool_response_parsing.dart';
import 'package:chuk_chat/features/tools/services/tool_turn_signals.dart';
import 'package:chuk_chat/features/tools/skills/skill.dart';
import 'package:chuk_chat/features/tools/skills/skill_registry.dart';
import 'package:chuk_chat/features/tools/skills/skills_catalog_service.dart';
import 'package:chuk_chat/features/workspaces/services/workspace_storage_service.dart';

export 'package:chuk_chat/features/tools/services/tool_loop.dart';
export 'package:chuk_chat/features/tools/services/tool_turn_signals.dart';
export 'package:chuk_chat/features/tools/services/tool_repeat_policy.dart';

/// Built-in tools that only read. Their calls may run beside each other
/// (tool_concurrency.dart): none of them changes state, so the order they
/// finish in does not matter. Every other tool is a barrier.
const Set<String> _readOnlyToolNames = <String>{
  ...repeatableLookupToolNames,
  'get_time',
  'find_tools',
  'artifact_schema',
  'flip_coin',
  'roll_dice',
  'random_number',
  'uuid_generator',
  'password_generator',
};

/// Forced final passes one turn may send before it ends with what it has.
/// The second one only runs when the model ignored the first and asked for
/// tools again.
const int _maxForcedFinalPasses = 2;

class ToolCallHandler {
  ToolCallHandler._internal() {
    registerBuiltinTools(_toolExecutor);
    // Connected MCP servers add their tools to the same executor, and keep
    // adding and removing them as the reader connects and disconnects.
    watchMcpConnections(_toolExecutor);
    unawaited(
      McpService.load().then((_) {
        syncMcpTools(_toolExecutor);
        // Pull connectors synced from other devices. A no-op until the reader
        // is signed in with an encryption key; the chat-sync tick retries.
        return McpSyncService.pullAndReconcile();
      }),
    );
    // The built-in Chukdoo connector works the same way: its tools follow
    // the connector state, and a connector paired on another install of the
    // account is pulled in from the encrypted cloud copy.
    watchChukdooConnector(_toolExecutor);
    syncChukdooTools(_toolExecutor);
    unawaited(ChukdooConnector.instance.pull(force: true));
    // The user's cloud computer (or opted-in PC): the `computer_*` tools
    // follow ComputerAvailability (docs/agents/BOX_FOR_CHATS.md).
    watchComputerTools(_toolExecutor);
    unawaited(_toolExecutor.loadPreferences());
    unawaited(platform_tools.initPlatformServices());
    // Fire-and-forget: until it lands only built-ins are in the catalog,
    // which costs a capability, never correctness. Signed-out or key-less
    // starts resolve to an empty list rather than throwing. After the local
    // skills load, reconcile against the remote catalog (adds new skills,
    // silently updates pristine ones, queues suggestions for edited ones).
    unawaited(
      SkillRegistry.refreshUserSkills().then(
        (_) => SkillsCatalogService.reconcile(),
      ),
    );
  }

  static final ToolCallHandler _instance = ToolCallHandler._internal();

  /// Upstream's client-side tool loop below. The first call builds it, which
  /// starts the tool registry, the MCP watchers and the skill catalog.
  ///
  /// A turn does not take its loop from here: it asks [forChat], because in
  /// the Agents build the chat decides which loop runs.
  factory ToolCallHandler() => _instance;

  /// The loop for [chatId]'s turn. An Agents thread
  /// ([ChatOrigin.isAgentsThread]) gets [AgentsToolCallHandler]: the host runs
  /// every tool and the fold only puts the host's run into the reply. Every
  /// other chat gets upstream's loop, a chuk_chat chat in the Agents build
  /// included. Resolve it when the turn starts, not once per screen.
  static ToolCallHandler forChat(String? chatId) =>
      ChatOrigin.isAgentsThread(chatId)
      ? AgentsToolCallHandler.instance
      : _instance;

  /// Builds upstream's loop now instead of at the first send, so the tool
  /// catalog, the MCP connectors and the skills are in place by then.
  /// chuk_chat's chat screen calls this when it mounts; the Agents thread
  /// does not, because the host runs every tool there.
  static void warmUp() => ToolCallHandler();

  final ToolExecutor _toolExecutor = ToolExecutor();
  static const int _maxEmptyFinalRecoveryAttempts = 3;
  static const int _maxMalformedToolProtocolRecoveryAttempts = 2;
  static const int _maxTruncatedCompletionRecoveryAttempts = 2;
  static const int _maxDeferredActionRecoveryAttempts = 2;
  static const int _maxNonFinalTurnRecoveryAttempts = 1;

  /// One-shot self-verification pass before a tool-grounded answer is shown.
  static const int _maxFactCheckRecoveryAttempts = 1;

  /// Tools whose results carry no verifiable real-world facts. When EVERY
  /// tool call in a turn falls in this set, the fact-check pass is skipped —
  /// there is nothing to verify against sources (a coin flip, a generated
  /// image, a UUID). Information-retrieval tools (web_search, web_crawl,
  /// data lookups, …) are intentionally absent so they trigger the pass.
  static const Set<String> _nonFactualToolNames = {
    'find_tools',
    'notes',
    // Home (docs/HOME_HTML.md): the user's own page, not world facts.
    'home_read',
    'home_update',
    'ask_user',
    // Returns a Connect-button marker, not a real-world fact. Without this a
    // turn whose only tool call was request_mcp_server would fire a spurious
    // [VERIFY] round against nothing.
    'request_mcp_server',
    'flip_coin',
    'roll_dice',
    'random_number',
    'countdown',
    'password_generator',
    'uuid_generator',
    'generate_qr',
    'calculate',
    'generate_image',
    'fetch_image',
    // Hands files over; the result is a delivery receipt, not facts.
    'fetch_files',
    // `skill` returns an acknowledgement, not facts. Without this entry a
    // turn whose only tool call was `skill()` would trigger a full [VERIFY]
    // round-trip that fact-checks an ack against nothing.
    'skill',
    // Artifact hosting returns a published URL, not verifiable facts. Without
    // these entries a turn whose only tool call was create/update_artifact
    // would fire a spurious [VERIFY] fact-check round against nothing.
    'create_artifact',
    'update_artifact',
    // The user's own computer: command output and file receipts, not facts
    // from sources (docs/agents/BOX_FOR_CHATS.md).
    'computer_run',
    'web_preview',
    'computer_write_file',
    'computer_read_file',
    'computer_send_files',
    // Chuk Office (docs/OFFICE.md): the user's own document, not facts
    // from sources.
    'office_create',
    'office_open',
    'office_read',
    'office_edit',
    'office_render',
    'office_export',
  };

  static const int _maxDiscoveryContexts = 200;

  /// Ceiling on skills tracked as active in one chat (their `allowed-tools`
  /// stay discovered). A body is sent once, as a `<skill_content>` message,
  /// so this no longer bounds prompt size. Activating a fourth skill evicts
  /// the least-recently activated one.
  static const int _maxActiveSkillsPerChat = 3;
  final Map<String, _DiscoveryContextState> _discoveryContextStates =
      <String, _DiscoveryContextState>{};

  ToolExecutor get toolExecutor => _toolExecutor;

  ToolLoopSession createSession({
    required String initialUserMessage,
    required List<Map<String, dynamic>> history,
    required String accessToken,
    String? discoveryContextKey,
    String? baseSystemPrompt,
    String? modelId,
    bool toolCallingEnabled = true,
    bool discoveryMode = true,
    bool skipIdentity = false,
    bool nativeToolCalling = false,
    String? userSentAt,
  }) {
    final enforcer = ToolEnforcer(maxIterations: kMaxToolRoundsPerTurn)
      ..resetIteration();

    // Tell the enforcer which tools bypass discovery.
    final bypass = <String>{};
    if (WorkspaceStorageService.selectedWorkspaceId != null) {
      bypass.add('update_project');
    }
    if (kFeatureArtifacts) {
      bypass.add('artifact_manager');
    }
    if (bypass.isNotEmpty) {
      enforcer.alwaysAllowedTools = bypass;
    }

    // The chat's frozen prompt inputs travel with the built history
    // (ChatHistoryBuilder attaches them); read them before the clone.
    final historyContext = HistoryPromptContext.of(history);
    final session = ToolLoopSession(
      latestUserMessage: initialUserMessage,
      userSentAt: userSentAt,
      promptSnapshot: historyContext?.snapshot,
      promptEffective: historyContext?.effective,
      toolHistory: historyContext?.toolHistory ?? true,
      loadedMcpTools: historyContext?.loadedMcpTools ?? const <String>[],
      history: _cloneHistory(history),
      accessToken: accessToken,
      enforcer: enforcer,
      toolCallingEnabled: toolCallingEnabled,
      discoveryMode: discoveryMode,
      baseSystemPrompt: baseSystemPrompt,
      discoveryContextKey: discoveryContextKey,
      modelId: modelId,
      skipIdentity: skipIdentity,
      nativeToolCalling: nativeToolCalling,
    );

    // Not gated on discoveryMode: skills must survive across user turns even
    // when tool discovery is switched off, and the restore is a no-op when
    // there is nothing stored.
    if (toolCallingEnabled) {
      _restoreDiscoveryContext(session);
    }

    return session;
  }

  /// The system prompt of the turn. Also prepares the turn's user message
  /// ([ToolLoopSession.firstPassMessage]): its `[Sent: …]` line and, when
  /// soul / user info / memory or the MCP servers changed since the chat's
  /// snapshot, a tagged note. Call it before the first pass.
  Future<String> buildInitialSystemPrompt(ToolLoopSession session) async {
    await _prepareTurnContext(session);
    if (!session.toolCallingEnabled) {
      final base = session.baseSystemPrompt?.trim() ?? '';
      // A complete persona is the whole system prompt, as written.
      if (session.personaComplete && base.isNotEmpty) return base;
      // Even when tools are disabled the per-model prompt should still apply,
      // so route through the merge helper rather than returning the raw base.
      final merged = await _applyPerModelPrompt(
        base: base,
        modelId: session.modelId,
      );
      return merged ?? base;
    }

    return _systemPromptFor(session);
  }

  /// The prompt inputs as they are now.
  Future<PromptState> _currentPromptState(ToolLoopSession session) async {
    final identityOn = !session.skipIdentity && await isIdentityEnabled();
    var soul = '';
    var user = '';
    var memory = '';
    if (identityOn) {
      final results = await Future.wait([
        loadSoulText(),
        loadUserInfoText(),
        loadMemoryText(),
      ]);
      soul = results[0].trim();
      user = results[1].trim();
      memory = results[2].trim();
    }
    return PromptState(
      identity: identityOn,
      soul: soul,
      user: user,
      memory: memory,
      mcpConnected: [
        ...McpService.connections.value.map((c) => c.name),
        if (ChukdooConnector.instance.state.value.connected)
          ChukdooConnector.displayName,
      ],
      mcpUnconnected: unconnectedCatalogueEntries().map((e) => e.id).toList(),
      skills: _liveSkillCatalog()
          .map((s) => SkillCatalogEntry(s.name, s.description))
          .toList(),
      mcpTools: mcpCatalogsOf(_toolExecutor.allTools),
    );
  }

  /// The skills catalog as it is now: empty when the `skill` tool is not
  /// registered (that build emits no catalog).
  List<Skill> _liveSkillCatalog() =>
      _toolExecutor.allTools.any((t) => t.name == 'skill')
      ? SkillRegistry.all
      : const <Skill>[];

  /// Takes the chat's snapshot (first request) or compares the inputs with
  /// it and writes a tagged note for each change, then renders the turn's
  /// user message. Runs once per session.
  Future<void> _prepareTurnContext(ToolLoopSession session) async {
    if (!session.beginContextPreparation()) return;
    final notes = <String>[];
    // The user text as this turn sends it (with document bodies, before the
    // notes and the `[Sent: …]` line). Stored, so the next turn replays
    // exactly this, not the display text (dropped in storage when equal).
    final sentText = session.latestUserMessage.trim();
    if (sentText.isNotEmpty) session.turnContext.sent = sentText;
    if (session.toolCallingEnabled) {
      // A connector signed in a moment ago may still be listing its tools:
      // wait briefly, so this turn has them in an old chat and a new one
      // (CHAT-272). The connections listener re-registers them on arrival.
      await McpService.ensureTools();
      var current = await _currentPromptState(session);
      final snapshot = session.promptSnapshot;
      if (snapshot == null) {
        final taken = current.withExtras(
          toolHistory: session.toolHistory,
          complete: session.personaComplete ? true : null,
          runtimeContext: session.includeRuntimeContext ? null : false,
          // New chats frame injected context (idea #98).
          reminders: true,
        );
        session.promptSnapshot = taken;
        session.turnContext.snapshot = taken;
      } else {
        final before = session.promptEffective ?? snapshot;
        // A chat from before on-demand loading records no catalog: leave it
        // out of the comparison and of the stored state.
        if (snapshot.mcpTools == null) current = current.withoutMcpTools();
        if (!before.sameIdentityAs(current)) {
          notes.add(memoryUpdatedNote(current, before: before));
        }
        if (!before.sameMcpAs(current)) {
          notes.add(
            connectorsUpdatedNote(current, native: session.nativeToolCalling),
          );
        }
        if (!_effectiveSkills(before).sameSkillsAs(current)) {
          notes.add(skillsUpdatedNote(current));
        }
        // A chat without a recorded catalog keeps its tools eager and gets
        // no catalog note ([PromptState.sameMcpToolsAs]).
        if (session.mcpOnDemand && !before.sameMcpToolsAs(current)) {
          notes.add(mcpToolsUpdatedNote(current.mcpTools ?? const []));
        }
        if (notes.isNotEmpty) {
          session.turnContext.notes.addAll(notes);
          // Only what changed against the state the history builder has
          // reached here (`before`): soul, user info and memory are not
          // stored again with every change.
          final diff = current.diffFrom(before);
          if (diff != null) {
            session.turnContext.stateDiff = diff;
          } else {
            session.turnContext.state = current;
          }
        }
      }
      final tabs = browserTabsNote(session);
      if (tabs != null) {
        notes.add(tabs);
        session.turnContext.notes.add(tabs);
      }
    }
    final rendered = renderUserTurnForModel(
      text: session.latestUserMessage,
      sentAt: session.runtimeContextOn ? session.userSentAt : null,
      notes: notes,
      framed: session.remindersOn,
    );
    session.latestUserMessage = rendered;
    session.firstPassMessage = rendered;
    PromptContextLedger.put(session.userSentAt, session.turnContext);
  }

  /// The open browser tabs of the session's chat as a turn note, so a
  /// request like "search hello in Google" drives the open tab instead of
  /// a web search (CHAT-297). Null when no tab is open or the chat has no
  /// `web_preview` tool.
  @visibleForTesting
  String? browserTabsNote(ToolLoopSession session) {
    if (!_toolExecutor.allTools.any((t) => t.name == 'web_preview')) {
      return null;
    }
    return PreviewActions.openTabsNote(session.discoveryContextKey);
  }

  /// The note that replaces the identity copy of the system prompt. With
  /// [before] (the state the model has now), only the sections that changed
  /// are sent (idea #93): a changed memory does not send soul and user info
  /// again. A section that became empty is sent with its empty marker, which
  /// retires the old text.
  @visibleForTesting
  static String memoryUpdatedNote(PromptState state, {PromptState? before}) {
    if (!state.identity) {
      return '[memory updated] Memory is now off for this chat. Do not use '
          'the soul, user info and memory of the system prompt any more.';
    }
    final all = ToolPromptBuilder.identityDataSection(
      state.soul,
      state.user,
      state.memory,
    );
    if (before == null || !before.identity) {
      return '[memory updated] The soul, user info and memory below replace '
              'the copies in the system prompt.\n$all'
          .trimRight();
    }
    final changed = <String>[
      if (state.soul != before.soul) 'SOUL',
      if (state.user != before.user) 'USER',
      if (state.memory != before.memory) 'MEMORY',
    ];
    if (changed.isEmpty || changed.length == 3) {
      return '[memory updated] The soul, user info and memory below replace '
              'the copies in the system prompt.\n$all'
          .trimRight();
    }
    final sections = ToolPromptBuilder.identityDataSections(
      state.soul,
      state.user,
      state.memory,
    );
    final body = StringBuffer();
    for (final heading in changed) {
      body.write(sections[heading]);
    }
    return '[memory updated] The sections below replace the same sections '
            'in the system prompt. The other sections did not change.\n'
            '$body'
        .trimRight();
  }

  /// [state] with its skills catalog; an unrecorded one (an older snapshot)
  /// counts as the live catalog, so it gives no note.
  PromptState _effectiveSkills(PromptState state) => state.skills != null
      ? state
      : state.withExtras(
          skills: _liveSkillCatalog()
              .map((s) => SkillCatalogEntry(s.name, s.description))
              .toList(),
        );

  /// The note that replaces the skills list of the system prompt.
  @visibleForTesting
  static String skillsUpdatedNote(PromptState state) {
    final skills = state.skills ?? const <SkillCatalogEntry>[];
    if (skills.isEmpty) {
      return '[skills updated] No skills are available any more. Do not '
          'load the skills listed in the system prompt.';
    }
    return [
      '[skills updated] This list replaces the skills list of the system '
          'prompt. Load a skill with the `skill` tool as described there.',
      for (final skill in skills) '- ${skill.name}: ${skill.description}',
    ].join('\n');
  }

  /// The note that replaces the MCP SERVERS block of the system prompt.
  @visibleForTesting
  static String connectorsUpdatedNote(PromptState state, {bool native = true}) {
    return '[connectors updated] This list replaces the MCP SERVERS block of '
            'the system prompt.\n'
            '${ToolPromptBuilder.mcpServersSection(state.mcpUnconnected, state.mcpConnected, native: native)}'
        .trimRight();
  }

  /// The chat's system prompt, built once per session and then re-sent as
  /// it is, so every pass of the turn starts with the same bytes.
  Future<String> _systemPromptFor(ToolLoopSession session) async {
    final frozen = session.frozenSystemPrompt;
    if (frozen != null) return frozen;
    if (!session.contextPrepared) await _prepareTurnContext(session);
    final prompt = await _buildSystemPrompt(session);
    session.frozenSystemPrompt = prompt;
    return prompt;
  }

  /// The enabled tools as native OpenAI function definitions, for the request's
  /// `tools[]` array. Built-in tools carry synthesized JSON Schema; MCP tools
  /// carry their native `inputSchema`. Sent on every pass of the loop (the
  /// router re-validates the schema each call). Returns empty when tool calling
  /// is off or the session is not in native mode — the prompt-based path then
  /// applies. Mirrors the prompt build: `notes` is withheld when memory is
  /// disabled so it can never be invoked to overwrite/delete memory.
  ///
  /// Once the tools are shut ([ToolLoopSession.toolsShut]) the list stays the
  /// same and [nativeToolChoice] says `none` instead. Dropping `tools[]` for
  /// the forced final pass changed the request prefix, so the provider's
  /// prompt cache missed on the whole history.
  List<Map<String, dynamic>> nativeToolDefinitions(ToolLoopSession session) {
    if (!session.toolCallingEnabled || !session.nativeToolCalling) {
      return const <Map<String, dynamic>>[];
    }
    final onDemand = session.mcpOnDemand;
    final registered = _toolExecutor.allTools;
    final defs = registered
        // find_tools is a discovery meta-tool: pointless in native mode, where
        // every tool is already declared in tools[]. notes is withheld when
        // memory is disabled so it can't overwrite/delete memory.
        .where((t) => t.name != 'find_tools')
        .where((t) => !session.skipIdentity || t.name != 'notes')
        // On demand (mcp_on_demand.dart): the loader in its sorted place,
        // the server's tools only once loaded. A chat without a recorded
        // catalog keeps every MCP tool, as before, and no loader.
        .where((t) => onDemand ? mcpDeferredLoaderOf(t) == null : true)
        .where((t) => onDemand || !isMcpLoaderTool(t))
        .map((t) => t.toOpenAiFunction())
        .toList();
    if (!onDemand || session.loadedMcpTools.isEmpty) return defs;
    // Loaded tools go last, in load order: a load only appends to tools[].
    final byName = <String, ClientTool>{for (final t in registered) t.name: t};
    for (final name in session.loadedMcpTools) {
      final tool = byName[name];
      if (tool != null && mcpDeferredLoaderOf(tool) != null) {
        defs.add(tool.toOpenAiFunction());
      }
    }
    return defs;
  }

  /// Runs a loader call of an on-demand MCP server: marks the requested
  /// tools as loaded for the chat (they join `tools[]` from the next pass,
  /// [nativeToolDefinitions]) and records them on the turn, so later turns
  /// keep them. Returns the tool result and whether it is an error.
  (String, bool) _runMcpLoader(
    ToolLoopSession session,
    ClientTool loader,
    Map<String, dynamic> arguments,
  ) {
    final requested = mcpLoaderRequestedNames(arguments);
    final offered = <String, ClientTool>{
      for (final t in _toolExecutor.allRegisteredTools)
        if (mcpDeferredLoaderOf(t) == loader.name) t.name: t,
    };
    final loaded = <String>[];
    final unknown = <String>[];
    for (final name in requested) {
      // The catalog names the registered tool; accept the server's own
      // name too (the part after the connection prefix).
      final match =
          offered[name] ??
          offered.values.where((t) => t.name.endsWith('_$name')).firstOrNull;
      if (match == null) {
        unknown.add(name);
        continue;
      }
      _markMcpToolLoaded(session, match.name);
      loaded.add(match.name);
    }
    if (loaded.isEmpty) {
      return (
        'No tool was loaded. Use names from the MCP TOOL CATALOG under '
            '"${loader.config[kMcpLoaderConfigKey] ?? loader.name}"'
            '${unknown.isEmpty ? '' : ' (not found: ${unknown.join(', ')})'}.',
        true,
      );
    }
    return (
      'Loaded: ${loaded.join(', ')}. You can call them now.'
          '${unknown.isEmpty ? '' : ' Not found: ${unknown.join(', ')}.'}',
      false,
    );
  }

  /// The loader tool registered as [name], or null.
  ClientTool? _mcpLoaderNamed(String name) {
    final tool = _toolExecutor.tools[name];
    return tool != null && isMcpLoaderTool(tool) ? tool : null;
  }

  /// Whether calls of [name] may run beside other read-only calls of the
  /// same round: a built-in lookup, a read-only Chukdoo tool, or an MCP
  /// tool its server marks `readOnlyHint` (and not `destructiveHint`).
  bool _isConcurrencySafeTool(String name) {
    if (_readOnlyToolNames.contains(name)) return true;
    if (ChukdooConnector.instance.isReadOnlyTool(name)) return true;
    final tool = _toolExecutor.tools[name];
    return tool != null && isMcpReadOnlyTool(tool);
  }

  /// Adds [name] to the chat's loaded on-demand tools once.
  void _markMcpToolLoaded(ToolLoopSession session, String name) {
    if (session.loadedMcpTools.contains(name)) return;
    session.loadedMcpTools.add(name);
    session.turnContext.mcpLoaded.add(name);
    PromptContextLedger.put(session.userSentAt, session.turnContext);
  }

  /// The `tool_choice` for the next request: `none` once the tools are shut in
  /// a native session (the model may only answer), else null (the server's
  /// default, `auto`).
  ///
  /// Static on purpose: `AgentsToolCallHandler` implements this class as an
  /// interface, and a new instance member would break it.
  static String? nativeToolChoice(ToolLoopSession session) {
    if (!session.toolCallingEnabled || !session.nativeToolCalling) return null;
    return session.toolsShut ? 'none' : null;
  }

  /// The forced final pass. Sets [ToolLoopSession.toolsClosed] (the next
  /// request keeps its tool definitions with `tool_choice: none`) and continues with
  /// [kForcedFinalAnswerNote] as the user turn. This round's calls are not
  /// run and, for a native round, not recorded: the history then ends with
  /// the previous round's complete tool results, which keeps every
  /// `tool_call_id` paired. After [_maxForcedFinalPasses] the turn ends with
  /// the text the model wrote (tool-call blocks removed) or, when there is
  /// none, [_toolLimitFallbackMessage].
  Future<ToolLoopResult> _forceFinalAnswer(
    ToolLoopSession session, {
    required String content,
    required String reasoning,
  }) async {
    session.toolsClosed = true;
    if (session.forcedFinalPasses >= _maxForcedFinalPasses) {
      final written = stripToolCallBlocksForDisplay(content).trim();
      return ToolLoopResult.finalAnswer(
        content: written.isNotEmpty
            ? written
            : _toolLimitFallbackMessage(session),
        reasoning: reasoning,
        toolCalls: _cloneToolCalls(session.toolCalls),
      );
    }
    session.forcedFinalPasses++;

    return _continueTurn(session, kForcedFinalAnswerNote);
  }

  /// Every continuation stores the same message that the next request sends.
  /// Set it before constructing the history, which also records the transcript.
  Future<ToolLoopResult> _continueTurn(
    ToolLoopSession session,
    String message, {
    String interimContent = '',
    bool interimBeforeToolCalls = false,
    List<RoundSegment> interleavedSegments = const [],
    List<ContentBlock> producedBlocks = const [],
  }) async {
    session.latestUserMessage = message;
    return ToolLoopResult.continueWith(
      nextStep: ToolLoopStep(
        message: message,
        history: _stepHistory(session),
        turnUserIndex: session.turnUserIndex,
        systemPrompt: await _systemPromptFor(session),
      ),
      interimContent: interimContent,
      interimBeforeToolCalls: interimBeforeToolCalls,
      toolCalls: _cloneToolCalls(session.toolCalls),
      interleavedSegments: interleavedSegments,
      producedBlocks: producedBlocks,
    );
  }

  /// Last resort when even the forced final passes produced no text. If the
  /// turn already produced deliverables (a compiled PDF, an artifact, a
  /// generated image), say the work is done and name what was delivered.
  /// Otherwise point at the collected results and offer the summary. Never
  /// the old "tool-call safety limit, try a simpler prompt" apology. Decides
  /// structurally from completed, non-error tool calls, never from text.
  String _toolLimitFallbackMessage(ToolLoopSession session) {
    bool completed(bool Function(ToolCall) test) => session.toolCalls.any(
      (tc) => tc.status == ToolCallStatus.completed && test(tc),
    );

    // Deduped, order-preserving list of what this turn delivered.
    final delivered = <String>{};
    // A typst_compile is "completed" even when the source failed to compile —
    // its result then carries the compiler error and no "version:", and no
    // artifact card is shown (see message_bubble/tools.dart). Only count it as
    // a delivered PDF when a version was actually persisted, or we would tell
    // the user a PDF is ready when none exists.
    if (completed(
      (tc) =>
          tc.name == 'typst_compile' &&
          tc.result != null &&
          RegExp(r'version:\s*\d+').hasMatch(tc.result!),
    )) {
      delivered.add('the PDF');
    }
    if (completed(
      (tc) =>
          tc.name == 'artifact_manager' &&
          const {
            'create',
            'rewrite',
            'update',
          }.contains((tc.arguments['action'] ?? '').toString()),
    )) {
      delivered.add('the artifact');
    }
    if (completed(
      (tc) => tc.name == 'create_artifact' || tc.name == 'update_artifact',
    )) {
      delivered.add('the artifact');
    }
    if (completed((tc) => tc.name == 'generate_image')) {
      delivered.add('the image');
    }

    if (delivered.isEmpty) {
      return 'I collected the results shown above but could not write the '
          'answer from them. Ask me to sum them up and I will answer without '
          'new searches.';
    }

    final list = delivered.toList();
    final String what;
    if (list.length == 1) {
      what = list.first;
    } else if (list.length == 2) {
      what = '${list[0]} and ${list[1]}';
    } else {
      what =
          '${list.sublist(0, list.length - 1).join(', ')}, '
          'and ${list.last}';
    }
    return 'Your work is ready above — $what is done. I reached the '
        'tool-call limit for this turn while trying to do more, but the '
        'result is already complete.';
  }

  Future<ToolLoopResult> processAssistantResponse({
    required ToolLoopSession session,
    required String content,
    required String reasoning,
    ToolTurnSignals? turnSignals,
    void Function(List<ToolCall>)? onToolCallsUpdated,
    List<NativeToolCall> nativeToolCalls = const <NativeToolCall>[],
  }) async {
    final enforcer = session.enforcer;

    final recovered = recoverToolCalls(content, reasoning);
    final effectiveContent = recovered.content;
    final effectiveReasoning = recovered.reasoning;
    final hallucinationCheck = enforcer.checkForHallucination(effectiveContent);
    // Strip literal `<thinking>` / `<think>` wrapper tags — some providers
    // emit them inline in the content stream, which then renders as visible
    // gibberish in the chat UI.
    final cleanedContent = stripThinkingTags(hallucinationCheck.cleanedContent)
        .trim();

    if (!session.toolCallingEnabled) {
      return ToolLoopResult.finalAnswer(
        content: replyWithoutArtifactWrites(cleanedContent),
        reasoning: effectiveReasoning,
        toolCalls: _cloneToolCalls(session.toolCalls),
      );
    }

    final roundThinking = extractRoundThinking(
      content: cleanedContent,
      reasoning: effectiveReasoning,
    );

    // Native tool calling: when the provider streamed structured tool_calls
    // (assembled server-side), use them directly and drive a native
    // assistant(tool_calls) + tool round-trip below. The plain history append
    // is skipped for such a turn — the native round-trip records the assistant
    // message WITH its tool_calls so the upstream sees a valid function-calling
    // history. A turn with no native calls (a final text answer, or a
    // prompt-based model) falls through to the existing text path unchanged.
    //
    // A reply cut off at the token limit (`finish_reason` `length`) may end in
    // the middle of a tool call's arguments. Running such calls would act on
    // half a JSON object, so none of them run: the round is kept as plain
    // text and the "continue" pass below asks the model to finish.
    final bool truncatedNativeRound =
        nativeToolCalls.isNotEmpty &&
        (turnSignals?.indicatesTruncated ?? false) &&
        session.truncatedCompletionRecoveryAttempts <
            _maxTruncatedCompletionRecoveryAttempts;
    final isNativeToolTurn =
        nativeToolCalls.isNotEmpty && !truncatedNativeRound;

    // Both protocols record the user message before any early rejection.
    // Native assistant messages are appended with their paired results later.
    final userText = session.latestUserMessage.trim();
    if (userText.isNotEmpty) {
      _noteTurnUserEntry(session, userText);
      session.history.add({'role': 'user', 'content': userText});
    }

    if (!isNativeToolTurn) {
      _appendAssistantToHistory(
        session,
        assistantContent: cleanedContent,
        assistantReasoning: roundThinking,
      );
    }

    final List<Map<String, dynamic>> parsedCalls;
    if (isNativeToolTurn) {
      parsedCalls = nativeCallsToParsed(session, nativeToolCalls);
    } else if (truncatedNativeRound) {
      parsedCalls = const <Map<String, dynamic>>[];
    } else {
      parsedCalls = parseToolCalls(cleanedContent);
    }
    if (parsedCalls.isEmpty) {
      return _finishOrRetry(
        session,
        cleanedContent: cleanedContent,
        effectiveReasoning: effectiveReasoning,
        turnSignals: turnSignals,
        truncatedNativeRound: truncatedNativeRound,
      );
    }

    // When memory is disabled (skipIdentity), suppress the notes tool from
    // both the enforcer's declared list and the prompt's tools section so
    // the assistant cannot call it (no overwrite/delete of memory).
    final declaredTools = _toolExecutor.allTools
        .where((t) => !session.skipIdentity || t.name != 'notes')
        .map((t) => t.toJson())
        .toList();
    enforcer.setDeclaredTools(declaredTools);
    enforcer.discoveryMode = session.discoveryMode;
    enforcer.discoveredToolNames = session.discoveredToolNames;

    // Tools are shut (repeated lookups, or the driver's pass budget is nearly
    // spent) and the model asks for more anyway: run nothing, force the
    // answer. Checked before the enforcer so this round is not counted.
    if (session.toolsShut) {
      return _forceFinalAnswer(
        session,
        content: cleanedContent,
        reasoning: effectiveReasoning,
      );
    }

    final enforceResult = enforcer.enforce(parsedCalls);

    // Round limit: the calls of this round are not run. Instead of the old
    // "safety limit" apology, one more pass goes out with no tools, so the
    // user gets an answer from the results already collected.
    if (enforceResult.iterationLimitReached) {
      return _forceFinalAnswer(
        session,
        content: cleanedContent,
        reasoning: effectiveReasoning,
      );
    }

    for (final rejected in enforceResult.rejectedCalls) {
      session.toolCalls.add(
        ToolCall(
          id: rejected.callId,
          name: rejected.name,
          arguments: rejected.arguments,
          result: 'Rejected: ${rejected.reason}',
          status: ToolCallStatus.error,
        ),
      );
    }

    if (enforceResult.rejectedCalls.isNotEmpty) {
      onToolCallsUpdated?.call(_cloneToolCalls(session.toolCalls));
    }

    if (!enforceResult.hasValidCalls) {
      final rejectionLines = enforceResult.rejectedCalls
          .map((r) => '[REJECTED] ${r.name}: ${r.reason}')
          .join('\n');

      final nextMessage =
          'Tool Results:\n'
          '$rejectionLines\n\n'
          'Please use only available tools and try again.';

      return _continueTurn(
        session,
        nextMessage,
        interimContent: stripToolCallBlocksForDisplay(cleanedContent),
        interimBeforeToolCalls: hasInterimTextBeforeToolCalls(cleanedContent),
      );
    }

    // Results this turn already holds, keyed by call identity. A read-only
    // lookup repeated with the same arguments is answered from here instead
    // of being run again (see [repeatableLookupToolNames]).
    final priorResults = <String, String>{};
    for (final prior in session.toolCalls) {
      if (prior.status != ToolCallStatus.completed) continue;
      if (!repeatableLookupToolNames.contains(prior.name)) continue;
      final result = prior.result;
      if (result == null) continue;
      // The first real result stands; a repeat answered from here must not
      // replace it with its own "[REPEATED CALL]" copy.
      priorResults.putIfAbsent(
        toolCallIdentityKey(prior.name, prior.arguments),
        () => result,
      );
    }
    bool isRepeat(EnforcedToolCall call) =>
        !call.arguments.containsKey(kMalformedArgumentsKey) &&
        priorResults.containsKey(
          toolCallIdentityKey(call.name, call.arguments),
        );

    // A fact-check pass that asks only for data the turn already holds has
    // nothing new to check against. Keep the grounded candidate, exactly as
    // an [OK] would. Without this a model can re-run the same lookup until
    // the safety limit: "what is the weather in Kiel" ran `weather` twenty
    // times and ended in the safety-limit apology instead of the answer it
    // had already written.
    final bool onlyRepeats =
        enforceResult.validCalls.isNotEmpty &&
        enforceResult.validCalls.every(isRepeat);
    final bool anyRepeat = enforceResult.validCalls.any(isRepeat);

    if (onlyRepeats) {
      final candidate = session.takeFactCheckCandidate();
      if (candidate != null) {
        return ToolLoopResult.finalAnswer(
          content: candidate.content,
          inlineArtifacts: candidate.artifacts,
          reasoning: candidate.reasoning,
          toolCalls: _cloneToolCalls(session.toolCalls),
        );
      }
    }

    // Outside a fact-check the same model can do it before it ever answers:
    // one `weather` call, then the same call again on every pass. The first
    // such round is answered from the held results with a note. If the model
    // asks yet again, the tools close: the results still go back (a native
    // tool call needs its tool message), but the next pass carries no tool
    // definitions, so the model can only answer. Should it still ask after
    // that, the forced final pass runs (see [_forceFinalAnswer]).
    bool closingTools = false;
    if (anyRepeat) {
      session.repeatedLookupRounds++;
      if (session.repeatedLookupRounds >= 2) {
        session.toolsClosed = true;
        closingTools = true;
      }
    }

    final uiCallsById = <String, ToolCall>{};
    for (int i = 0; i < enforceResult.validCalls.length; i++) {
      final call = enforceResult.validCalls[i];
      final uiCall = ToolCall(
        id: call.callId,
        name: call.name,
        arguments: call.arguments,
        status: ToolCallStatus.running,
        roundThinking: i == 0 ? roundThinking : null,
      );
      session.toolCalls.add(uiCall);
      uiCallsById[call.callId] = uiCall;
      DebugTrace.toolStarted(call.callId, call.name, call.arguments);
    }
    onToolCallsUpdated?.call(_cloneToolCalls(session.toolCalls));

    // How many identical calls (this one included) the turn has made, per
    // call of this round. The counter lives in the session, so it starts
    // over with every user turn.
    final identicalCount = <String, int>{};
    {
      final running = <String, int>{};
      for (final prior in session.toolCalls) {
        if (prior.arguments.containsKey(kMalformedArgumentsKey)) continue;
        final key = toolCallIdentityKey(prior.name, prior.arguments);
        final n = (running[key] ?? 0) + 1;
        running[key] = n;
        if (identical(uiCallsById[prior.id], prior)) {
          identicalCount[prior.id] = n;
        }
      }
    }

    final modelResults = <ToolCallResult>[];
    // Snapshot the session.producedBlocks length BEFORE this round's tool
    // calls so we can slice off only the blocks added in this round and
    // return them via ToolLoopResult.producedBlocks.
    final producedBlocksBefore = session.producedBlocks.length;
    // PNGs a tool rendered for the model (office_render), sent after the
    // round's tool results.
    final roundImages = <String>[];

    // Calls that only read run at the same time; any other call is a
    // barrier (tool_concurrency.dart, the rule Claude Code and Codex use).
    // "When is it open" wants a web search and a places lookup, and running
    // those back to back doubles the wait for nothing. Results are still
    // collected in order below, so the model sees them exactly as before.
    // Anything that writes — notes, artifacts, the device — runs alone,
    // because with those the order is part of the meaning: a lookup after a
    // write starts only once the write is done.
    // A started call that fails becomes its error result on the future
    // itself: a run's later calls are awaited only when the loop reaches
    // them, and an error with no listener yet would surface as an uncaught
    // async error.
    Future<ToolExecutionResult> execute(EnforcedToolCall call) => _toolExecutor
        .execute(
          call.name,
          call.arguments,
          accessToken: session.accessToken,
          chatId: session.discoveryContextKey,
        )
        .catchError(
          (Object error) => ToolExecutionResult(
            output: 'Error executing ${call.name}: $error',
            isError: true,
          ),
        );
    final calls = enforceResult.validCalls;
    final inFlight = <String, Future<ToolExecutionResult>>{};
    final startedThisRound = <String>{};
    bool startable(int i) {
      final call = calls[i];
      if (inFlight.containsKey(call.callId)) return false;
      // A call whose arguments did not parse is reported below instead of
      // being run, so starting it here would execute it anyway and leave an
      // unawaited future behind.
      if (call.arguments.containsKey(kMalformedArgumentsKey)) return false;
      if (isRepeat(call)) return false;
      // The same lookup twice in one round runs once; the second copy is
      // answered from the first result in the loop below.
      if (repeatableLookupToolNames.contains(call.name) &&
          startedThisRound.contains(
            toolCallIdentityKey(call.name, call.arguments),
          )) {
        return false;
      }
      return true;
    }

    // Starts call [index] and the read-only calls right after it, up to the
    // next barrier. Called when the loop below reaches a read-only call that
    // is not running yet, so everything before it has finished.
    void startParallelRun(int index) {
      for (final i in parallelRunFrom(
        start: index,
        length: calls.length,
        isSafe: (i) => _isConcurrencySafeTool(calls[i].name),
        isStartable: startable,
      )) {
        final call = calls[i];
        if (repeatableLookupToolNames.contains(call.name)) {
          startedThisRound.add(toolCallIdentityKey(call.name, call.arguments));
        }
        inFlight[call.callId] = execute(call);
      }
    }

    for (int index = 0; index < calls.length; index++) {
      final call = calls[index];
      final uiCall = uiCallsById[call.callId]!;

      String rawResult;
      bool isError;
      if (call.arguments.containsKey(kMalformedArgumentsKey)) {
        // The provider's argument stream did not arrive as valid JSON. Saying
        // so beats running the tool with nothing, which answers "No URL
        // provided" and reads to the model like a correct call.
        rawResult =
            'Error: the arguments of this call were not valid JSON, so it '
            'was not run. Send the call again with complete arguments. '
            'Received: ${call.arguments[kMalformedArgumentsKey]}';
        isError = true;
      } else if (isRepeat(call)) {
        rawResult =
            '$kRepeatedToolCallNote'
            '${closingTools ? ' $kToolsClosedNote' : ''}\n\n'
            '${priorResults[toolCallIdentityKey(call.name, call.arguments)]}';
        isError = false;
      } else if (_mcpLoaderNamed(call.name) case final loader?) {
        // An on-demand server's loader runs here: it changes the session's
        // tools[], which the executor cannot see.
        (rawResult, isError) = _runMcpLoader(session, loader, call.arguments);
      } else {
        // A call of an on-demand tool the model has not loaded (it knows the
        // name from the catalog) loads it: the history now holds a call of
        // it, so later requests must declare it.
        if (session.mcpOnDemand) {
          final tool = _toolExecutor.tools[call.name];
          if (tool != null && mcpDeferredLoaderOf(tool) != null) {
            _markMcpToolLoaded(session, call.name);
          }
        }
        if (!inFlight.containsKey(call.callId)) startParallelRun(index);
        try {
          final executionResult =
              await (inFlight[call.callId] ?? execute(call));
          rawResult = executionResult.output;
          isError = executionResult.isError;
          if (executionResult.producedBlocks.isNotEmpty) {
            session.producedBlocks.addAll(executionResult.producedBlocks);
          }
          roundImages.addAll(executionResult.modelImages.take(4));
          // Later copies of this lookup in the same round reuse the result.
          if (!isError && repeatableLookupToolNames.contains(call.name)) {
            priorResults.putIfAbsent(
              toolCallIdentityKey(call.name, call.arguments),
              () => rawResult,
            );
          }
        } catch (error) {
          rawResult = 'Error executing ${call.name}: $error';
          isError = true;
        }
      }

      if (call.name == 'find_tools' && !isError) {
        _updateDiscoveredTools(session, rawResult);
      }
      if (call.name == 'skill' && !isError) {
        _updateActiveSkills(session, rawResult);
      }

      uiCall.result = rawResult;
      uiCall.completedAt = DateTime.now();
      uiCall.status = isError ? ToolCallStatus.error : ToolCallStatus.completed;
      DebugTrace.toolFinished(call.callId, isError: isError, result: rawResult);
      onToolCallsUpdated?.call(_cloneToolCalls(session.toolCalls));

      // The repeat note goes after the cap, so it is never pruned away,
      // and only here, so the history keeps it byte for byte.
      final int? repeats = identicalCount[call.callId];
      final String? advisory = repeats == null
          ? null
          : repeatCallAdvisory(call.name, call.arguments, repeats);
      final String capped = capToolResultForModel(
        sanitizeResultForModel(rawResult),
      );
      modelResults.add(
        ToolCallResult(
          callId: call.callId,
          name: call.name,
          // Capped once, here: this text is what the history keeps and
          // every later pass re-sends.
          result: advisory == null ? capped : '$capped\n\n$advisory',
          isError: isError,
        ),
      );
    }

    final String nextMessage;
    if (isNativeToolTurn) {
      // Native round-trip. The user turn was already recorded at the top of
      // this method. Record the assistant turn WITH its tool_calls and one tool
      // message per result, then continue with an empty user message — the tool
      // results ARE the model's next input, not a synthetic user turn.
      // tool_call_id matches the assistant tool_calls id (the enforcer keeps
      // the provider's native id), which is what the stateless upstream needs.
      //
      // Calls the enforcer rejected (unknown tool, bad find_tools query) are
      // part of the round too, each with a `Rejected: <reason>` result.
      // Leaving them out meant the model never heard that they failed and
      // waited for, or repeated, a call that would never run. All calls keep
      // the order the model wrote them in.
      final validById = <String, EnforcedToolCall>{
        for (final call in enforceResult.validCalls) call.callId: call,
      };
      final rejectedById = <String, RejectedToolCall>{
        for (final rejected in enforceResult.rejectedCalls)
          if (rejected.callId != null) rejected.callId!: rejected,
      };
      final resultById = <String, String>{
        for (final result in modelResults) result.callId: result.result,
        for (final rejected in rejectedById.values)
          rejected.callId!: 'Rejected: ${rejected.reason}',
      };
      final orderedIds = <String>[
        for (final parsed in parsedCalls)
          if (validById.containsKey(parsed['id']) ||
              rejectedById.containsKey(parsed['id']))
            parsed['id'] as String,
      ];
      final assistantToolCalls = <Map<String, dynamic>>[
        for (final id in orderedIds)
          {
            'id': id,
            'type': 'function',
            'function': {
              'name': validById[id]?.name ?? rejectedById[id]!.name,
              'arguments': jsonEncode(
                validById[id]?.arguments ?? rejectedById[id]!.arguments,
              ),
            },
          },
      ];
      final interim = stripToolCallBlocksForDisplay(cleanedContent).trim();
      // Signed reasoning blocks of this pass (CHAT-207), stored on the
      // round's assistant entry. The send layer replays them only to the
      // same model after the same prefix (reasoning_replay.dart); the
      // transcript keeps them for later turns.
      final Object? signedReasoning =
          turnSignals?.rawMeta?[kReasoningDetailsField];
      session.history.add({
        'role': 'assistant',
        'content': interim.isEmpty ? null : interim,
        'tool_calls': assistantToolCalls,
        if (signedReasoning is Map<String, dynamic> &&
            decodeSignedReasoning(signedReasoning) != null)
          kSignedReasoningField: signedReasoning,
      });
      for (final id in orderedIds) {
        session.history.add({
          'role': 'tool',
          'tool_call_id': id,
          'content': resultById[id] ?? kUnansweredToolCallResult,
        });
      }
    }
    // A skill body precedes any user steers. Native requests send each as
    // a separate user entry. Text requests append them to the tool results.
    final followUps = [
      for (final skill in _takePendingSkillContents(session))
        skillContentMessage(skill.name, skill.body),
    ];
    for (final steer in SteerInbox.take(session.discoveryContextKey)) {
      followUps.add(SteerInbox.messageFor(steer.text));
      session.producedBlocks.add(ContentBlock.steer(steer.text));
    }
    if (isNativeToolTurn) {
      if (roundImages.isNotEmpty) {
        // A tool message carries text only; the picture goes as a user
        // message right after the results, the way an attached image does.
        session.history.add({
          'role': 'user',
          'content': [
            {
              'type': 'text',
              'text': 'The rendered image from the tool call above.',
            },
            for (final url in roundImages.take(4))
              {
                'type': 'image_url',
                'image_url': {'url': url},
              },
          ],
        });
      }
      for (final message in followUps) {
        session.history.add({'role': 'user', 'content': message});
      }
      nextMessage = '';
    } else {
      nextMessage = [
        enforcer.buildResultMessage(modelResults),
        ...followUps,
      ].join('\n\n');
    }

    final orderedUiCalls = enforceResult.validCalls
        .map((c) => uiCallsById[c.callId])
        .whereType<ToolCall>()
        .toList();
    final interleaved = splitInterleavedSegments(
      cleanedContent,
      orderedUiCalls,
    );

    return _continueTurn(
      session,
      nextMessage,
      // Preserve all non-tool text from this pass (before/after tool blocks)
      // so assistant text is never lost across multi-pass tool loops.
      interimContent: stripToolCallBlocksForDisplay(cleanedContent),
      interimBeforeToolCalls: hasInterimTextBeforeToolCalls(cleanedContent),
      interleavedSegments: interleaved,
      // Forward any side-effect blocks emitted by tools this round
      // (e.g. a places lookup -> `<map>` block).
      producedBlocks: session.producedBlocks.length > producedBlocksBefore
          ? List<ContentBlock>.unmodifiable(
              session.producedBlocks.sublist(producedBlocksBefore),
            )
          : const <ContentBlock>[],
    );
  }

  /// A pass with no parseable calls may require recovery before we can
  /// accept its answer. The order of these checks determines the next pass.
  Future<ToolLoopResult> _finishOrRetry(
    ToolLoopSession session, {
    required String cleanedContent,
    required String effectiveReasoning,
    required ToolTurnSignals? turnSignals,
    required bool truncatedNativeRound,
  }) async {
    final inlineArtifacts = <ParsedArtifactTag>[];
    final displayContent = stripToolCallBlocksForDisplay(
      cleanedContent,
      collectArtifacts: kFeatureArtifacts ? inlineArtifacts : null,
    );
    final markerInContent = hasToolCallStartMarker(cleanedContent);
    final markerInReasoning = hasToolCallStartMarker(effectiveReasoning);
    final hasToolProtocolMarker = markerInContent || markerInReasoning;
    final signaledToolUse = turnSignals?.indicatesToolUse ?? false;
    final signaledTruncated = turnSignals?.indicatesTruncated ?? false;

    final shouldRetryAfterMalformedToolProtocol =
        !session.toolsShut &&
        (signaledToolUse || hasToolProtocolMarker) &&
        session.malformedToolProtocolRecoveryAttempts <
            _maxMalformedToolProtocolRecoveryAttempts;

    if (shouldRetryAfterMalformedToolProtocol) {
      session.malformedToolProtocolRecoveryAttempts++;

      const retryMessage =
          'Tool Results:\n'
          '[INFO] The previous response indicated tool usage, but no valid '
          'tool call could be parsed.\n\n'
          'If tools are needed, emit a valid <tool_call> now. '
          'Otherwise, provide the final user-facing answer directly now.';

      return _continueTurn(session, retryMessage);
    }

    final shouldRetryAfterTruncatedCompletion =
        signaledTruncated &&
        session.truncatedCompletionRecoveryAttempts <
            _maxTruncatedCompletionRecoveryAttempts;

    if (shouldRetryAfterTruncatedCompletion) {
      session.truncatedCompletionRecoveryAttempts++;
      final retryMessage = truncatedNativeRound
          ? 'Tool Results:\n'
                '[INFO] The previous response was cut off by the token '
                'limit while it was writing tool calls. None of those '
                'calls were run.\n\n'
                'If tools are still needed, call them again with complete '
                'arguments. Otherwise continue and complete the response '
                'for the user. Do not restart from the beginning.'
          : 'Tool Results:\n'
                '[INFO] The previous response was cut off by the token '
                'limit.\n\n'
                'Continue from where you stopped and complete the response '
                'for the user. Do not restart from the beginning.';

      return _continueTurn(
        session,
        retryMessage,
        interimContent: displayContent,
      );
    }

    final shouldRetryAfterDeferredAction =
        !session.toolsShut &&
        inlineArtifacts.isEmpty &&
        isDeferredAction(displayContent) &&
        session.deferredActionRecoveryAttempts <
            _maxDeferredActionRecoveryAttempts;

    if (shouldRetryAfterDeferredAction) {
      session.deferredActionRecoveryAttempts++;
      const retryMessage =
          'Tool Results:\n'
          '[INFO] Your previous response said you would perform an action '
          '(search/check/lookup), but no tool call was emitted.\n\n'
          'If external information is required, call the appropriate '
          'tool(s) now. Otherwise, provide the final answer directly now '
          'without saying you will do it later.';

      return _continueTurn(
        session,
        retryMessage,
        interimContent: displayContent,
      );
    }

    // Only treat the turn as "non-final" when the provider actually emitted
    // a stop/finish reason that we recognize as non-final. Absent/unknown
    // signals (Fireworks + Kimi often omit a finish_reason entirely) must
    // NOT trigger a retry — otherwise the model gets asked to "continue"
    // after a complete answer and re-emits the same response, surfacing as
    // a duplicated/reformulated answer below the first one.
    final hasExplicitTurnSignal =
        (turnSignals?.stopReason?.isNotEmpty ?? false) ||
        (turnSignals?.finishReason?.isNotEmpty ?? false);
    final isNonFinalSignaledTurn =
        (turnSignals != null) &&
        hasExplicitTurnSignal &&
        !signaledToolUse &&
        !signaledTruncated &&
        !(turnSignals.indicatesFinalStop);
    final shouldRetryAfterNonFinalTurn =
        !session.toolsShut &&
        session.toolCalls.isNotEmpty &&
        displayContent.trim().isNotEmpty &&
        isNonFinalSignaledTurn &&
        session.nonFinalTurnRecoveryAttempts < _maxNonFinalTurnRecoveryAttempts;

    if (shouldRetryAfterNonFinalTurn) {
      session.nonFinalTurnRecoveryAttempts++;
      const retryMessage =
          'Tool Results:\n'
          '[INFO] The previous assistant turn appears non-final while the '
          'tool loop is active.\n\n'
          'Continue this response now. If additional tools are required, '
          'emit valid <tool_call> blocks. If no more tools are needed, '
          'provide the final user-facing answer now.';

      return _continueTurn(
        session,
        retryMessage,
        interimContent: displayContent,
      );
    }

    final shouldRetryAfterEmptyResponse =
        displayContent.trim().isEmpty &&
        inlineArtifacts.isEmpty &&
        session.toolCalls.isNotEmpty &&
        // A pending fact-check candidate is a valid grounded answer — commit
        // it (resolution below) instead of re-prompting for an empty reply.
        session.factCheckCandidate == null &&
        session.emptyFinalRecoveryAttempts < _maxEmptyFinalRecoveryAttempts;

    if (shouldRetryAfterEmptyResponse) {
      session.emptyFinalRecoveryAttempts++;

      const retryMessage =
          'Tool Results:\n'
          '[INFO] The previous assistant response was empty.\n\n'
          'Continue from the latest tool results and provide the final '
          'answer to the user now. Do not repeat tool calls unless they '
          'are absolutely required.';

      return _continueTurn(session, retryMessage);
    }

    // FACT-CHECK PASS — universal self-verification before a tool-grounded
    // answer is committed. The model produced a candidate answer with no
    // further tool calls. Force ONE verification round: re-check every
    // factual claim against the tool results gathered this turn (entity
    // identity, date/number plausibility, source support, contradictions).
    // The model may correct the answer OR call a tool to resolve a gap —
    // so this re-enters the tool loop rather than only re-prompting text.
    //
    // Gated on a fact-bearing tool having run (web_search, web_crawl, data
    // lookups, …). Pure utility/action tools (dice, image gen, …) have
    // nothing to verify, so the pass is skipped to avoid a needless round.
    final usedFactBearingTool = session.toolCalls.any(
      (tc) =>
          tc.status != ToolCallStatus.error &&
          !_nonFactualToolNames.contains(tc.name) &&
          // The user's own Chukdoo data: nothing to check against sources.
          !ChukdooConnector.isChukdooTool(tc.name),
    );
    // Not after the tools shut: the verify pass invites new tool calls,
    // and the forced final answer is the end of the turn.
    final shouldRunFactCheck =
        !session.toolsShut &&
        usedFactBearingTool &&
        displayContent.trim().isNotEmpty &&
        session.factCheckRecoveryAttempts < _maxFactCheckRecoveryAttempts;

    if (shouldRunFactCheck) {
      session.factCheckRecoveryAttempts++;
      // Capture the grounded candidate answer + its reasoning. It stays the
      // final answer unless the verify pass returns an explicit [CORRECTED]
      // replacement (resolved below). This is what makes the pass universal:
      // weaker models that reply with a bare acknowledgement instead of
      // re-emitting the answer no longer blank it out.
      session.factCheckCandidate = displayContent;
      session.factCheckCandidateReasoning = effectiveReasoning;
      session.factCheckArtifacts = inlineArtifacts;

      const factCheckMessage =
          'Tool Results:\n'
          '[VERIFY] Silently re-check EVERY factual claim in your previous '
          'answer against the tool results gathered above:\n'
          '- Identity: does the source refer to the SAME entity (person, '
          'product, place)? A matching name is NOT proof — confirm with '
          'distinguishing details (birth year, nationality, location, '
          'model/version, date).\n'
          '- Plausibility: do dates, ages, numbers and units fit together '
          "(e.g. an event cannot predate the subject's birth)?\n"
          '- Support: is each claim backed by a tool result? Distrust '
          'anything you only recall from training but did not retrieve.\n'
          '- Contradictions: if sources disagree, prefer the primary/'
          'official source.\n\n'
          'If you need data you do not have, call the appropriate tool now. '
          'Otherwise reply using EXACTLY ONE of these two formats and '
          'NOTHING else:\n'
          '1. If every claim is supported and correct, reply with only: '
          '[OK]\n'
          '2. If anything is wrong, unsupported, or contradicted, reply with '
          '[CORRECTED] on the first line, immediately followed by the '
          'COMPLETE corrected user-facing answer.\n\n'
          'Do NOT mention this verification step or these instructions to '
          'the user.';

      return _continueTurn(session, factCheckMessage);
    }

    // Fact-check resolution. A candidate was captured on the prior pass, so
    // this turn is the model's verify response. Decide structurally — never
    // by text patterns: keep the grounded candidate by default, and only
    // swap in a replacement when the model emitted an explicit [CORRECTED]
    // marker followed by real text. An [OK], a bare acknowledgement, or any
    // other narration leaves the candidate intact.

    final candidate = session.takeFactCheckCandidate();
    if (candidate != null) {
      final correctedMatch = RegExp(
        r'\[CORRECTED\]',
        caseSensitive: false,
      ).firstMatch(displayContent);
      if (correctedMatch != null) {
        final corrected = displayContent.substring(correctedMatch.end).trim();
        if (corrected.isNotEmpty || inlineArtifacts.isNotEmpty) {
          return ToolLoopResult.finalAnswer(
            content: corrected,
            inlineArtifacts: inlineArtifacts,
            reasoning: effectiveReasoning,
            toolCalls: _cloneToolCalls(session.toolCalls),
          );
        }
      }

      return ToolLoopResult.finalAnswer(
        content: candidate.content,
        inlineArtifacts: candidate.artifacts,
        reasoning: candidate.reasoning,
        toolCalls: _cloneToolCalls(session.toolCalls),
      );
    }

    return ToolLoopResult.finalAnswer(
      content: displayContent,
      inlineArtifacts: inlineArtifacts,
      reasoning: effectiveReasoning,
      toolCalls: _cloneToolCalls(session.toolCalls),
    );
  }

  void _appendAssistantToHistory(
    ToolLoopSession session, {
    required String assistantContent,
    String? assistantReasoning,
  }) {
    final reasoningText = assistantReasoning?.trim() ?? '';
    var assistantText = assistantContent.trim();
    if (reasoningText.isNotEmpty && assistantText.startsWith(reasoningText)) {
      assistantText = assistantText.substring(reasoningText.length).trim();
    }

    if (reasoningText.isEmpty && assistantText.isNotEmpty) {
      session.history.add({'role': 'assistant', 'content': assistantText});
      return;
    }

    if (reasoningText.isNotEmpty) {
      final withThinking = assistantText.isEmpty
          ? '<thinking>\n$reasoningText\n</thinking>'
          : '<thinking>\n$reasoningText\n</thinking>\n\n$assistantText';
      session.history.add({'role': 'assistant', 'content': withThinking});
    }
  }

  void _updateDiscoveredTools(ToolLoopSession session, String findToolsResult) {
    final matches = RegExp(
      r'^TOOL:\s*(\S+)',
      multiLine: true,
    ).allMatches(findToolsResult);
    final discoveredNames = matches
        .map((match) => match.group(1))
        .whereType<String>()
        .toSet();

    if (discoveredNames.isEmpty) return;

    var hasNewTool = false;
    for (final tool in _toolExecutor.allTools) {
      if (tool.name == 'find_tools') continue;
      if (!discoveredNames.contains(tool.name)) continue;
      if (session.discoveredToolNames.contains(tool.name)) continue;

      session.discoveredToolNames.add(tool.name);
      hasNewTool = true;
    }

    if (!hasNewTool) {
      return;
    }

    _refreshDiscoveredToolDefinitions(session);
    _storeDiscoveryContext(session);

    if (kDebugMode) {
      debugPrint(
        '[ToolDiscovery] Discovered: '
        '${session.discoveredToolNames.join(', ')}',
      );
    }
  }

  /// Records a skill activation from the `skill` tool's acknowledgement.
  ///
  /// Scrapes the `SKILL: <name>` first line, mirroring how
  /// [_updateDiscoveredTools] scrapes `TOOL: <name>` out of find_tools. The
  /// marker only appears on success, so an error acknowledgement is ignored
  /// without needing the executor to flag it.
  void _updateActiveSkills(ToolLoopSession session, String skillResult) {
    final match = RegExp(
      r'^SKILL:\s*(\S+)',
      multiLine: true,
    ).firstMatch(skillResult);
    final name = match?.group(1);
    if (name == null) return;

    final skill = SkillRegistry.byName(name);
    if (skill == null) return;

    // The body goes to the model once per chat, as a `<skill_content>` user
    // message after this round's tool results (see processAssistantResponse).
    // A skill the history already carries is not sent again.
    if (!historyHasSkillContent(session.history, skill.name) &&
        !session.pendingSkillContents.any((s) => s.name == skill.name)) {
      session.pendingSkillContents.add(SkillContent(skill.name, skill.body));
    }

    // Re-activating an already-active skill moves it to most-recent rather
    // than duplicating it.
    session.activeSkillNames
      ..remove(skill.name)
      ..add(skill.name);
    while (session.activeSkillNames.length > _maxActiveSkillsPerChat) {
      session.activeSkillNames.removeAt(0);
    }

    // `allowed-tools` pre-approves tools: mark them discovered so their full
    // definitions land in the same prompt rebuild that carries the body.
    // Filtered against the enabled set — a skill must never resurrect a tool
    // the user switched off.
    final enabledToolNames = _toolExecutor.allTools
        .map((tool) => tool.name)
        .toSet();
    var hasNewTool = false;
    for (final toolName in skill.allowedTools) {
      if (toolName == 'find_tools') continue;
      if (!enabledToolNames.contains(toolName)) continue;
      if (session.discoveredToolNames.add(toolName)) {
        hasNewTool = true;
      }
    }
    if (hasNewTool) {
      _refreshDiscoveredToolDefinitions(session);
    }

    _storeDiscoveryContext(session);

    if (kDebugMode) {
      debugPrint('[Skills] Active: ${session.activeSkillNames.join(', ')}');
    }
  }

  /// Builds the system prompt from the chat's snapshot
  /// ([ToolLoopSession.promptSnapshot]), not from the live soul / memory /
  /// MCP state: those change during a chat, and a changed system prompt
  /// misses the prompt cache on the whole history. Use [_systemPromptFor].
  Future<String> _buildSystemPrompt(ToolLoopSession session) async {
    final baseSystemPrompt = session.baseSystemPrompt;
    final discoveryMode = session.discoveryMode;
    final skipIdentity = session.skipIdentity;
    final nativeToolCalling = session.nativeToolCalling;
    final modelId = session.modelId;
    final snapshot = session.promptSnapshot ?? const PromptState();
    final identityOn = snapshot.identity;

    // A complete persona (frozen in the snapshot) is the whole system
    // prompt: no tool protocol, identity or per-model blocks. Native tools
    // still go in `tools[]`.
    final rawBase = baseSystemPrompt?.trim() ?? '';
    if (snapshot.complete == true && rawBase.isNotEmpty) return rawBase;

    // allTools filters and sorts the entire registry. Use one snapshot for
    // the declarations and for all the individually advertised definitions.
    final enabled = _toolExecutor.allTools;
    final byName = {for (final tool in enabled) tool.name: tool};
    Map<String, dynamic>? definition(String name) => byName[name]?.toJson();

    final unconnectedMcpServers = snapshot.mcpUnconnected
        .map(catalogueEntryById)
        .whereType<McpCatalogueEntry>()
        .toList();
    final connectedMcpServerNames = snapshot.mcpConnected;
    // Skills. The `skill` tool's presence in the executor is the single
    // source of truth for the catalog: a build that removed it (or a platform
    // that never registered it) emits no tool, no catalog and no gating.
    final skillToolDef = definition('skill');
    List<Skill> skillCatalog = const [];
    if (skillToolDef != null) {
      // From the chat's snapshot: a catalog change reaches the model as a
      // `[skills updated]` note on the next user message.
      final frozen = snapshot.skills;
      skillCatalog = frozen == null
          ? SkillRegistry.all
          : [
              for (final entry in frozen)
                Skill(
                  name: entry.name,
                  description: entry.description,
                  body: '',
                ),
            ];
    }

    // When memory is disabled (skipIdentity), exclude the `notes` tool from
    // the prompt's tool list so the assistant can't invoke it to
    // overwrite/delete memory. Identity text injection is already gated above.
    // Loader tools of on-demand MCP servers are only for the native path,
    // where `tools[]` carries them; the prompt never names them.
    final tools = enabled
        .where((t) => !skipIdentity || t.name != 'notes')
        .where((t) => !isMcpLoaderTool(t))
        .map((t) => t.toJson())
        .toList();
    final promptBuilder = ToolPromptBuilder(discoveryMode: discoveryMode);
    final toolProtocol = promptBuilder
        .buildToolProtocolSection(
          tools: tools,
          nativeToolCalling: nativeToolCalling,
          soulText: identityOn ? snapshot.soul : null,
          userInfoText: identityOn ? snapshot.user : null,
          memoryText: identityOn ? snapshot.memory : null,
          notesToolDef: identityOn ? definition('notes') : null,
          askUserToolDef: definition('ask_user'),
          requestMcpServerToolDef: definition('request_mcp_server'),
          unconnectedMcpServers: unconnectedMcpServers,
          connectedMcpServerNames: connectedMcpServerNames,
          webSearchToolDef: definition('web_search'),
          searchPlacesToolDef: definition('search_places'),
          webCrawlToolDef: definition('web_crawl'),
          searchChatsToolDef: definition('search_chats'),
          projectToolDef: WorkspaceStorageService.selectedWorkspaceId != null
              ? definition('update_project')
              : null,
          artifactToolDef: kFeatureArtifacts
              ? definition('artifact_manager')
              : null,
          artifactSchemaToolDef: kFeatureArtifacts
              ? definition('artifact_schema')
              : null,
          skillToolDef: skillToolDef,
          // The office skill only where its tools are registered
          // (FEATURE_OFFICE): elsewhere it would only cost prompt tokens.
          skillCatalog: byName.containsKey('office_create')
              ? skillCatalog
              : skillCatalog.where((s) => s.name != 'office').toList(),
          framedContext: snapshot.remindersOn,
          mcpToolCatalog: session.mcpOnDemand
              ? snapshot.mcpTools ?? const <McpToolCatalog>[]
              : const <McpToolCatalog>[],
        )
        .trim();

    final mergedBase = await _applyPerModelPrompt(
      base: baseSystemPrompt,
      modelId: modelId,
    );
    final base = mergedBase?.trim();
    if (base == null || base.isEmpty) return toolProtocol;

    return '$base\n\n$toolProtocol';
  }

  /// Merge the per-model prompt for [modelId] into [base] using the saved
  /// [ModelPromptMode]. Returns [base] unchanged when no per-model config
  /// exists or the model id is empty.
  Future<String?> _applyPerModelPrompt({
    required String? base,
    required String? modelId,
  }) async {
    final id = modelId?.trim();
    if (id == null || id.isEmpty) return base;
    try {
      final cfg = await PerModelSystemPromptService.get(id);
      if (cfg == null || !cfg.isActive) return base;
      final merged = mergeModelPrompt(
        base: base,
        modelPrompt: cfg.prompt,
        mode: cfg.mode,
      );
      if (kDebugMode) {
        debugPrint(
          '[PerModelPrompt] applied modelId=$id mode=${cfg.mode.name} '
          'baseLen=${base?.length ?? 0} mergedLen=${merged?.length ?? 0}',
        );
      }
      return merged;
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[PerModelPrompt] apply failed for $id: $error');
      }
      return base;
    }
  }

  /// Returns the start index of the contiguous run of tool-call blocks
  /// (`<tool_call>…</tool_call>`) that terminate `text` (separated only by
  /// whitespace), or null if `text` does not end in a tool-call block.
  /// Used to lift accidental tool calls out of the reasoning channel.
  @visibleForTesting
  static int? trailingToolCallBlockStart(String text) =>
      trailingBlockStart(text);

  /// Detects "I'll search/check/lookup..." style deferred-action text that
  /// often appears when a model intends to call tools but emits no call.
  @visibleForTesting
  static bool looksLikeDeferredActionWithoutToolCall(String content) =>
      isDeferredAction(content);

  /// The history for the next pass: the session history as it is (nothing
  /// that was sent before is rewritten), cloned and pairing-checked.
  List<Map<String, dynamic>> _stepHistory(ToolLoopSession session) {
    // Repair the tool pairing before every request: one orphan or unanswered
    // tool call and the upstream answers 400 for the whole turn.
    final step = validateToolPairing(_cloneHistory(session.history));
    _recordTranscript(session, step);
    return step;
  }

  /// Marks the entry about to be appended at the end of the history as the
  /// turn's own user message, when it is the first pass's message.
  void _noteTurnUserEntry(ToolLoopSession session, String content) {
    if (session.turnUserIndex != null) return;
    if (content != session.firstPassMessage.trim()) return;
    session.turnUserIndex = session.history.length;
  }

  /// Stores, with the turn's user message, what the next pass sends after
  /// that message: the [step] history from the turn's user entry on, then
  /// the pass's own user message ([ToolLoopSession.latestUserMessage],
  /// which the server appends). The last one recorded is the turn's last
  /// request, so the next turn's history replays it byte for byte
  /// (`TurnPromptContext.transcript`).
  void _recordTranscript(
    ToolLoopSession session,
    List<Map<String, dynamic>> step,
  ) {
    final userIndex = session.turnUserIndex;
    if (userIndex == null || userIndex >= step.length) return;
    final transcript = <Map<String, dynamic>>[
      for (final entry in step.sublist(userIndex + 1))
        Map<String, dynamic>.from(entry),
    ];
    final message = session.latestUserMessage.trim();
    if (message.isNotEmpty) {
      transcript.add({'role': 'user', 'content': message});
    }
    session.turnContext.transcript = transcript;
    PromptContextLedger.put(session.userSentAt, session.turnContext);
  }

  /// The skill bodies queued in this round, in load order, and clears them.
  /// Records each in the turn's stored context, so the history of every
  /// later turn sends the same message at the same place.
  List<SkillContent> _takePendingSkillContents(ToolLoopSession session) {
    if (session.pendingSkillContents.isEmpty) return const <SkillContent>[];
    final taken = List<SkillContent>.of(session.pendingSkillContents);
    session.pendingSkillContents.clear();
    session.turnContext.skills.addAll(taken);
    PromptContextLedger.put(session.userSentAt, session.turnContext);
    return taken;
  }

  List<Map<String, dynamic>> _cloneHistory(List<Map<String, dynamic>> history) {
    return history.map((m) => Map<String, dynamic>.from(m)).toList();
  }

  List<ToolCall> _cloneToolCalls(List<ToolCall> calls) {
    return calls.map((c) => ToolCall.fromJson(c.toJson())).toList();
  }

  void _restoreDiscoveryContext(ToolLoopSession session) {
    final contextKey = session.discoveryContextKey?.trim();
    if (contextKey == null || contextKey.isEmpty) {
      return;
    }

    final stored = _discoveryContextStates[contextKey];
    // Check both collections: a skill with no `allowed-tools` — the common
    // case — leaves discoveredToolNames empty, and an early return on that
    // alone would silently drop the activation.
    if (stored == null ||
        (stored.discoveredToolNames.isEmpty &&
            stored.activeSkillNames.isEmpty)) {
      return;
    }

    stored.lastUsedAt = DateTime.now();
    session.discoveredToolNames.addAll(stored.discoveredToolNames);
    session.activeSkillNames
      ..clear()
      ..addAll(stored.activeSkillNames);
    _refreshDiscoveredToolDefinitions(session);
  }

  void _storeDiscoveryContext(ToolLoopSession session) {
    final contextKey = session.discoveryContextKey?.trim();
    if (contextKey == null || contextKey.isEmpty) {
      return;
    }
    if (session.discoveredToolNames.isEmpty &&
        session.activeSkillNames.isEmpty) {
      return;
    }

    final state = _discoveryContextStates.putIfAbsent(
      contextKey,
      _DiscoveryContextState.new,
    );
    state.lastUsedAt = DateTime.now();
    state.discoveredToolNames
      ..clear()
      ..addAll(session.discoveredToolNames);
    state.activeSkillNames
      ..clear()
      ..addAll(session.activeSkillNames);

    _pruneDiscoveryContextsIfNeeded();
  }

  void _refreshDiscoveredToolDefinitions(ToolLoopSession session) {
    final discoveredDefs = _toolExecutor.allTools
        .where(
          (tool) =>
              tool.name != 'find_tools' &&
              session.discoveredToolNames.contains(tool.name),
        )
        .map((tool) => tool.toJson())
        .toList();

    session.discoveredTools
      ..clear()
      ..addAll(discoveredDefs);
  }

  void _pruneDiscoveryContextsIfNeeded() {
    if (_discoveryContextStates.length <= _maxDiscoveryContexts) {
      return;
    }

    final ordered = _discoveryContextStates.entries.toList()
      ..sort((a, b) => a.value.lastUsedAt.compareTo(b.value.lastUsedAt));

    final removeCount = _discoveryContextStates.length - _maxDiscoveryContexts;
    for (int i = 0; i < removeCount; i++) {
      _discoveryContextStates.remove(ordered[i].key);
    }
  }
}

/// Per-chat context that survives across user turns (in memory only — it does
/// not survive an app restart, and neither does tool discovery).
///
/// Skills live here rather than in a parallel map on purpose: a skill's
/// `allowed-tools` marks tools as discovered, so the two are coupled. Two LRU
/// maps would evict independently and leave a skill active whose tools had
/// been forgotten.
class _DiscoveryContextState {
  _DiscoveryContextState();

  DateTime lastUsedAt = DateTime.now();
  final Set<String> discoveredToolNames = <String>{};
  final List<String> activeSkillNames = <String>[];
}
