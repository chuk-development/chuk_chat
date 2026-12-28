import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'package:chuk_chat/features/tools/models/client_tool.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/core/network/api_config_service.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/services/headless_turn_scope.dart';
import 'package:chuk_chat/features/tools/skills/skill_registry.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_availability.dart';
import 'package:chuk_chat/features/connectors/chukdoo/chukdoo_connector.dart';
import 'package:chuk_chat/features/tools/computer/computer_tools.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_service.dart';
import 'package:chuk_chat/features/tools/services/tool_registry.dart'
    as registry;
import 'package:chuk_chat/features/tools/handlers/calculate_handler.dart'
    as calculate;
import 'package:chuk_chat/features/tools/handlers/find_tools_handler.dart'
    as find_tools;
import 'package:chuk_chat/features/tools/handlers/file_fetch_tools.dart'
    as file_tools;
import 'package:chuk_chat/features/image_generation/image_generation.dart';
import 'package:chuk_chat/features/tools/handlers/image_tools.dart'
    as image_tools;
import 'package:chuk_chat/features/tools/handlers/map_tools.dart' as map_tools;
import 'package:chuk_chat/features/tools/handlers/notes_tools.dart'
    as notes_tools;
import 'package:chuk_chat/features/tools/handlers/home_tools.dart'
    as home_tools;
import 'package:chuk_chat/features/tools/handlers/qr_tools.dart' as qr_tools;
import 'package:chuk_chat/features/tools/handlers/weather_tools.dart'
    as weather_tools;
import 'package:chuk_chat/features/tools/handlers/web_tools.dart' as web_tools;
import 'package:chuk_chat/features/tools/handlers/platform_tools.dart'
    as platform_tools;
import 'package:chuk_chat/features/tools/handlers/chat_search_tools.dart'
    as chat_search_tools;
import 'package:chuk_chat/features/tools/handlers/typst_tools.dart'
    as typst_tools;
import 'package:chuk_chat/features/tools/handlers/road_closures_tools.dart'
    as road_closures_tools;
import 'package:chuk_chat/features/tools/handlers/artifact_tools.dart'
    as artifact_tools;
import 'package:chuk_chat/features/workspaces/services/workspace_storage_service.dart';
import 'package:chuk_chat/features/office/chat/office_chat_tools.dart';
import 'package:chuk_chat/features/tools/parsing/ask_user_args.dart';

class ToolExecutionResult {
  const ToolExecutionResult({
    required this.output,
    required this.isError,
    this.producedBlocks = const [],
    this.modelImages = const [],
  });

  final String output;
  final bool isError;

  /// PNG data URLs for the model's next request (office_render). The tool
  /// loop sends them as one user message after the tool results, on the
  /// native tool path only.
  final List<String> modelImages;

  /// Optional content blocks produced as a side-effect of this tool call.
  /// They are appended to the streaming assistant message after the tool
  /// round (for example the `<map>` block a map tool emits).
  final List<ContentBlock> producedBlocks;
}

/// Service to execute tools client-side.
///
/// This is the central coordinator that dispatches to individual tool
/// handlers. Adapted from the function_calling repo for chuk_chat.
class ToolExecutor {
  final Map<String, ClientTool> _tools = {};
  final Map<String, bool> _enabledTools = {};
  final Map<String, String> _customToolDescriptions = {};
  Future<void>? _loadPrefsFuture;

  static const String _kToolPrefsTable = 'user_tool_preferences';

  static const Set<String> _builtinExecutableToolNames = {
    'find_tools',
    'calculate',
    'get_time',
    'random_number',
    'flip_coin',
    'roll_dice',
    'countdown',
    'password_generator',
    'uuid_generator',
    'notes',
    'generate_qr',
    'ask_user',
    'request_mcp_server',
    // This set asserts "an executor exists for this name", it is not a
    // feature gate. registerTool() throws if a registered tool is missing
    // here.
    'skill',
    'web_search',
    'web_crawl',
    'generate_image',
    'fetch_image',
    'fetch_files',
    'weather',
    'search_places',
    'search_restaurants',
    'geocode',
    'get_route',
    'road_closures',
    'bash',
    'github',
    'slack',
    'google_calendar',
    'gmail',
    'device',
    'calendar',
    'reminder',
    'search_chats',
    'artifact_manager',
    'web_preview',
    'artifact_schema',
    // Artifact hosting (gated in tool_registry by kFeatureArtifactHosting).
    // Listed here unconditionally: this set asserts an executor exists for the
    // name, it is not the feature gate.
    'create_artifact',
    'update_artifact',
    'update_project',
    'typst_compile',
    'home_read',
    'home_update',
    // Chuk Office in the chat (gated in tool_registry by kFeatureOffice).
    'office_create',
    'office_open',
    'office_read',
    'office_edit',
    'office_render',
    'office_export',
  };

  /// Tools that stay off until the user turns them on. Empty today.
  static const Set<String> _defaultDisabledTools = <String>{};

  /// Server HTTP base URL for server-proxied tools (Brave search, crawl).
  String? get serverHttpUrl => ApiConfigService.apiBaseUrl;

  /// HTTP headers for server requests.
  Map<String, String> _serverHeaders({String? accessToken}) {
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (accessToken != null && accessToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $accessToken';
    }
    return headers;
  }

  /// Map tool names to their categories (from tool_registry.dart).
  static const Map<String, ToolCategory> toolCategories =
      registry.toolCategoryMap;

  /// Read-only view of the internal tools map.
  Map<String, ClientTool> get tools =>
      Map<String, ClientTool>.unmodifiable(_tools);

  // ─── Tool registration ──────────────────────────────────────────────────

  void registerTool(ClientTool tool) {
    if (tool.type == ToolType.builtin &&
        !_builtinExecutableToolNames.contains(tool.name)) {
      throw StateError(
        'Tool "${tool.name}" is registered but has no executor implementation.',
      );
    }
    _tools[tool.name] = tool;
    _enabledTools.putIfAbsent(
      tool.name,
      () => !_defaultDisabledTools.contains(tool.name),
    );
  }

  void unregisterTool(String name) {
    _tools.remove(name);
  }

  /// Get all registered tools.
  List<ClientTool> get allRegisteredTools => _tools.values.toList();

  Future<void> loadPreferences() {
    _loadPrefsFuture ??= _loadPreferencesInternal();
    return _loadPrefsFuture!;
  }

  Future<void> _loadPreferencesInternal() async {
    final prefs = await SharedPreferences.getInstance();

    for (final name in _tools.keys) {
      final enabledKey = 'tool_enabled_$name';
      final defaultEnabled = !_defaultDisabledTools.contains(name);
      _enabledTools[name] = prefs.getBool(enabledKey) ?? defaultEnabled;

      final descKey = 'tool_desc_$name';
      final customDesc = prefs.getString(descKey);
      if (customDesc != null && customDesc.trim().isNotEmpty) {
        _customToolDescriptions[name] = customDesc;
      } else {
        _customToolDescriptions.remove(name);
      }
    }

    // Defer Supabase sync to avoid blocking UI at startup.
    // Local prefs are already loaded above — tools work immediately.
    // Without a Supabase client there is no user to sync for, so no 5 s timer
    // is armed at all (it outlived a widget test's tree and failed it).
    if (SupabaseService.isInitialized) {
      unawaited(_deferredSupabaseSync(prefs));
    }
  }

  Future<void> _deferredSupabaseSync(SharedPreferences prefs) async {
    // Wait for the UI to settle before hitting the network.
    await Future<void>.delayed(const Duration(seconds: 5));
    try {
      await _syncToolEnabledPreferencesFromSupabase(prefs)
          .timeout(const Duration(seconds: 10));
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Tool preferences Supabase sync skipped: $error');
      }
    }
  }

  String? _safeCurrentUserId() {
    try {
      return SupabaseService.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  Future<void> _syncToolEnabledPreferencesFromSupabase(
    SharedPreferences prefs,
  ) async {
    final userId = _safeCurrentUserId();
    if (userId == null) {
      return;
    }

    try {
      final List<dynamic> remoteRows = await SupabaseService.client
          .from(_kToolPrefsTable)
          .select('tool_name, enabled')
          .eq('user_id', userId);

      final remoteByTool = <String, bool>{};
      for (final row in remoteRows) {
        if (row is! Map<String, dynamic>) {
          continue;
        }

        final name = row['tool_name'] as String?;
        if (name == null || name.isEmpty || name == 'find_tools') {
          continue;
        }
        if (!_tools.containsKey(name)) {
          continue;
        }

        final enabled = row['enabled'] == true;
        remoteByTool[name] = enabled;
        _enabledTools[name] = enabled;
        await prefs.setBool('tool_enabled_$name', enabled);
      }

      final missingRows = <Map<String, dynamic>>[];
      for (final name in _tools.keys) {
        if (name == 'find_tools') {
          continue;
        }
        if (remoteByTool.containsKey(name)) {
          continue;
        }

        final enabled =
            _enabledTools[name] ?? !_defaultDisabledTools.contains(name);
        missingRows.add({
          'user_id': userId,
          'tool_name': name,
          'enabled': enabled,
        });
      }

      if (missingRows.isNotEmpty) {
        await SupabaseService.client
            .from(_kToolPrefsTable)
            .upsert(missingRows, onConflict: 'user_id,tool_name');
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Failed to sync tool preferences from Supabase: $error');
      }
    }
  }

  Future<void> _syncSingleToolEnabledToSupabase(
    String name,
    bool enabled,
  ) async {
    final userId = _safeCurrentUserId();
    if (userId == null) {
      return;
    }

    try {
      await SupabaseService.client.from(_kToolPrefsTable).upsert({
        'user_id': userId,
        'tool_name': name,
        'enabled': enabled,
      }, onConflict: 'user_id,tool_name');
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Failed to sync tool "$name" preference: $error');
      }
    }
  }

  Future<void> _syncAllToolEnabledToSupabase() async {
    final userId = _safeCurrentUserId();
    if (userId == null) {
      return;
    }

    final payload = <Map<String, dynamic>>[];
    for (final name in _tools.keys) {
      if (name == 'find_tools') {
        continue;
      }

      payload.add({
        'user_id': userId,
        'tool_name': name,
        'enabled': _enabledTools[name] ?? !_defaultDisabledTools.contains(name),
      });
    }

    if (payload.isEmpty) {
      return;
    }

    try {
      await SupabaseService.client
          .from(_kToolPrefsTable)
          .upsert(payload, onConflict: 'user_id,tool_name');
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Failed to sync all tool preferences: $error');
      }
    }
  }

  /// Tools the user cannot turn off — they are always sent to the model. Web
  /// search and crawl stay on so the assistant can always reach current
  /// information; there is no useful reason to disable them.
  ///
  /// Named explicitly, NOT keyed off [ToolCategory.search] — that category also
  /// holds optional and paid tools (generate_image, fetch_image, weather)
  /// which the user must stay free to disable.
  static const Set<String> _alwaysOnTools = {'web_search', 'web_crawl'};

  static bool isAlwaysOnTool(String name) => _alwaysOnTools.contains(name);

  Future<void> setToolEnabled(String name, bool enabled) async {
    if (!_tools.containsKey(name) ||
        name == 'find_tools' ||
        isAlwaysOnTool(name)) {
      return;
    }

    _enabledTools[name] = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('tool_enabled_$name', enabled);
    await _syncSingleToolEnabledToSupabase(name, enabled);
  }

  bool isToolEnabled(String name) {
    if (name == 'find_tools' || isAlwaysOnTool(name)) {
      return true;
    }

    return _enabledTools[name] ?? !_defaultDisabledTools.contains(name);
  }

  String getDefaultToolDescription(String name) {
    return _tools[name]?.description ?? '';
  }

  String getToolDescription(String name) {
    return _customToolDescriptions[name] ?? getDefaultToolDescription(name);
  }

  bool hasCustomDescription(String name) {
    return _customToolDescriptions.containsKey(name);
  }

  Future<void> setToolDescription(String name, String description) async {
    if (!_tools.containsKey(name) || name == 'find_tools') {
      return;
    }

    final trimmedDescription = description.trim();
    final defaultDescription = getDefaultToolDescription(name).trim();
    final prefs = await SharedPreferences.getInstance();

    if (trimmedDescription.isEmpty ||
        trimmedDescription == defaultDescription) {
      _customToolDescriptions.remove(name);
      await prefs.remove('tool_desc_$name');
      return;
    }

    _customToolDescriptions[name] = trimmedDescription;
    await prefs.setString('tool_desc_$name', trimmedDescription);
  }

  Future<void> resetToolDescription(String name) async {
    _customToolDescriptions.remove(name);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('tool_desc_$name');
  }

  Future<void> resetAllToolPreferences() async {
    final prefs = await SharedPreferences.getInstance();

    for (final name in _tools.keys) {
      if (name == 'find_tools') {
        continue;
      }

      final defaultEnabled = !_defaultDisabledTools.contains(name);
      _enabledTools[name] = defaultEnabled;
      _customToolDescriptions.remove(name);

      await prefs.setBool('tool_enabled_$name', defaultEnabled);
      await prefs.remove('tool_desc_$name');
    }

    await _syncAllToolEnabledToSupabase();
  }

  /// Get all enabled tools -- this is what gets sent to the LLM.
  ///
  /// Tools are included regardless of service connection status so the model
  /// always knows they exist and can instruct the user to connect.  The tool
  /// executor returns a helpful "please connect" message when an unconnected
  /// tool is called.
  /// The enabled tools in a fixed order: built-ins in the order of
  /// `builtinTools` (tool_registry.dart), then every other tool (MCP,
  /// Chukdoo) by name. The order is part of the request prefix (`tools[]`):
  /// map insertion order changed when an MCP server reconnected and
  /// re-registered its tools, and the provider's prompt cache then missed on
  /// the whole history.
  List<ClientTool> get allTools {
    final enabled = _tools.values.where((tool) {
      if (tool.name == 'find_tools') return true; // Always available
      return isToolEnabled(tool.name);
    }).toList();
    enabled.sort(compareToolsForPrompt);
    return enabled;
  }

  static Map<String, int>? _builtinOrder;

  /// The fixed tool order of [allTools].
  @visibleForTesting
  static int compareToolsForPrompt(ClientTool a, ClientTool b) {
    final order = _builtinOrder ??= <String, int>{
      for (var i = 0; i < registry.builtinTools.length; i++)
        registry.builtinTools[i].name: i,
    };
    final ai = a.type == ToolType.builtin ? order[a.name] : null;
    final bi = b.type == ToolType.builtin ? order[b.name] : null;
    if (ai != null && bi != null) return ai.compareTo(bi);
    if (ai != null) return -1;
    if (bi != null) return 1;
    final byType = a.type.index.compareTo(b.type.index);
    if (byType != 0) return byType;
    return a.name.compareTo(b.name);
  }

  /// Check if a specific tool is available (enabled + connected).
  ///
  /// Used by the settings UI to show connection badges.  NOT used for
  /// filtering the LLM tool list (see [allTools]).
  bool isToolAvailable(String name) {
    if (!isToolEnabled(name)) {
      return false;
    }

    final category = toolCategories[name];
    if (category == null) return true;
    return isServiceConnected(category);
  }

  /// Check if a service category is connected.
  bool isServiceConnected(ToolCategory category) {
    switch (category) {
      case ToolCategory.basic:
        return true;
      case ToolCategory.search:
        return true; // Server-proxied APIs, always available
      case ToolCategory.map:
        return true; // Free APIs
      case ToolCategory.device:
        return true;
      case ToolCategory.bash:
        return platform_tools.isPlatformServiceConnected('bash');
      case ToolCategory.github:
        return platform_tools.isPlatformServiceConnected('github');
      case ToolCategory.slack:
        return platform_tools.isPlatformServiceConnected('slack');
      case ToolCategory.google:
        return platform_tools.isPlatformServiceConnected('google');
      case ToolCategory.mcp:
        // A connected server is a connected service: the connection is what
        // put its tools in the registry in the first place.
        return true;
    }
  }

  // ─── Tool execution (dispatch to handlers) ──────────────────────────────

  /// How long one tool call may run before the turn moves on without it.
  static const Duration defaultToolTimeout = Duration(seconds: 120);

  /// Tools whose own deadlines are longer than [defaultToolTimeout]. The
  /// outer limit sits above the inner one, so the tool's own, clearer error
  /// wins when it fires.
  static const Map<String, Duration> _toolTimeouts = <String, Duration>{
    // Three-minute call deadline in file_fetch_tools.dart.
    'fetch_files': Duration(seconds: 200),
    // A command may run 600 s on the computer (computer_tools.dart adds 30 s
    // for the relay); the outer limit sits above both.
    'computer_run': Duration(seconds: 660),
    'computer_send_files': Duration(seconds: 150),
    // 120 s request timeout in image_generation.dart, plus the download.
    'generate_image': Duration(seconds: 180),
    // Office waits for its page (30 s) and the editor; an export may load
    // a WASM module once (150 s in office_chat_tools.dart).
    'office_create': Duration(seconds: 180),
    'office_open': Duration(seconds: 180),
    'office_read': Duration(seconds: 180),
    'office_edit': Duration(seconds: 180),
    'office_render': Duration(seconds: 180),
    'office_export': Duration(seconds: 200),
  };

  /// Outer limit for MCP tools. The MCP client's own 60-second timeout
  /// covers only sending the request, not reading the reply (a plain body or
  /// an SSE stream that never sends the matching event). This limit sits a
  /// little above it, so the client's clearer error still wins when it fires.
  static const Duration mcpToolTimeout = Duration(seconds: 75);

  /// The limit for [toolName].
  Duration timeoutFor(String toolName) {
    if (_tools[toolName]?.type == ToolType.mcp) return mcpToolTimeout;
    return _toolTimeouts[toolName] ?? defaultToolTimeout;
  }

  /// Runs [run] and, when it has not finished after [timeout], returns an
  /// error result instead: `Error: tool call timed out after <n>ms`. A hung
  /// network call or a lost reply then costs one failed tool result, not the
  /// whole turn. [onTimeout] runs when the limit fires, so a tool that can
  /// be cancelled (MCP) stops its in-flight request; any other abandoned
  /// future keeps running and its result is dropped.
  @visibleForTesting
  static Future<ToolExecutionResult> runWithTimeout(
    Future<ToolExecutionResult> Function() run,
    Duration? timeout, {
    void Function()? onTimeout,
  }) {
    final future = run();
    if (timeout == null) return future;
    return future.timeout(
      timeout,
      onTimeout: () {
        onTimeout?.call();
        return ToolExecutionResult(
          output:
              'Error: tool call timed out after ${timeout.inMilliseconds}ms',
          isError: true,
        );
      },
    );
  }

  /// The executor is shared. Each invocation carries the originating
  /// session's chat, even if a different chat started streaming meanwhile.
  Future<ToolExecutionResult> execute(
    String toolName,
    Map<String, dynamic> args, {
    String? accessToken,
    String? chatId,
  }) {
    final Completer<void> deadline = Completer<void>();
    return runWithTimeout(
      () => _executeUntimed(
        toolName,
        args,
        accessToken: accessToken,
        chatId: HeadlessTurnScope.chatId ?? chatId,
        abortTrigger: deadline.future,
      ),
      timeoutFor(toolName),
      onTimeout: () {
        if (!deadline.isCompleted) deadline.complete();
      },
    );
  }

  /// Test hook: when set, every call of a registered tool runs here instead
  /// of the real tool, so a test can see when each call starts and ends.
  @visibleForTesting
  Future<ToolExecutionResult> Function(
    String toolName,
    Map<String, dynamic> args,
  )?
  debugRunOverride;

  Future<ToolExecutionResult> _executeUntimed(
    String toolName,
    Map<String, dynamic> args, {
    String? accessToken,
    required String? chatId,
    Future<void>? abortTrigger,
  }) async {
    final tool = _tools[toolName];
    if (tool == null) {
      return ToolExecutionResult(
        output: 'Error: Unknown tool "$toolName"',
        isError: true,
      );
    }
    final override = debugRunOverride;
    if (override != null) return override(toolName, args);

    if (tool.type == ToolType.builtin &&
        !_builtinExecutableToolNames.contains(toolName)) {
      return ToolExecutionResult(
        output:
            'Error: Tool "$toolName" is registered but not executable. '
            'Missing executor implementation.',
        isError: true,
      );
    }

    if (tool.type == ToolType.mcp) {
      final result = await McpService.call(
        toolName,
        args,
        abortTrigger: abortTrigger,
      );
      return ToolExecutionResult(output: result.text, isError: result.isError);
    }

    if (tool.type == ToolType.chukdoo) {
      final result = await ChukdooConnector.instance.callTool(toolName, args);
      return ToolExecutionResult(output: result.text, isError: result.isError);
    }

    if (tool.type == ToolType.computer) {
      // The user's cloud computer (or opted-in PC), through the relay
      // (docs/agents/BOX_FOR_CHATS.md). Offline is an error result, never a
      // throw, so the model goes on without it.
      final outcome = await ComputerToolRunner.instance.execute(
        toolName,
        args,
        chatId:
            chatId ??
            ChatStorageService.selectedChatId ??
            ChatStorageService.activeMessageChatId,
      );
      final file = outcome.file;
      return ToolExecutionResult(
        output: outcome.text,
        isError: outcome.isError,
        producedBlocks: file == null
            ? const []
            : <ContentBlock>[ContentBlock.sandboxArtifact(file)],
      );
    }

    if (tool.type != ToolType.builtin) {
      return ToolExecutionResult(
        output:
            'Error: Tool "$toolName" is not a builtin tool and cannot be '
            'executed client-side.',
        isError: true,
      );
    }

    try {
      return await _executeBuiltin(
        toolName,
        args,
        accessToken: accessToken,
        chatId: chatId,
      );
    } catch (e) {
      return ToolExecutionResult(
        output: 'Error: Failed to execute "$toolName": $e',
        isError: true,
      );
    }
  }

  Future<ToolExecutionResult> _executeBuiltin(
    String name,
    Map<String, dynamic> args, {
    String? accessToken,
    required String? chatId,
  }) async {
    switch (name) {
      // -- Basic tools (inline, too small for own file) --
      case 'calculate':
        return _wrapOutput(calculate.executeCalculate(args));
      case 'get_time':
        final now = DateTime.now();
        return ToolExecutionResult(
          output:
              'Current time: '
              '${now.hour.toString().padLeft(2, '0')}:'
              '${now.minute.toString().padLeft(2, '0')} on '
              '${now.year}-'
              '${now.month.toString().padLeft(2, '0')}-'
              '${now.day.toString().padLeft(2, '0')}',
          isError: false,
        );
      case 'random_number':
        final min = _coerceInt(args['min'], fallback: 1);
        final max = _coerceInt(args['max'], fallback: 100);
        if (max < min) {
          return ToolExecutionResult(
            output:
                'Error: random_number requires max >= min (min=$min, max=$max)',
            isError: true,
          );
        }
        final rng = Random.secure();
        final random = min + rng.nextInt(max - min + 1);
        return ToolExecutionResult(
          output: 'Random number: $random (range: $min-$max)',
          isError: false,
        );
      case 'flip_coin':
        final result = Random.secure().nextBool() ? 'Heads' : 'Tails';
        return ToolExecutionResult(
          output: 'Coin flip: $result',
          isError: false,
        );
      case 'roll_dice':
        final sides = _coerceInt(args['sides'], fallback: 6);
        final count = _coerceInt(args['count'], fallback: 1);
        if (sides <= 0) {
          return const ToolExecutionResult(
            output: 'Error: roll_dice requires sides > 0',
            isError: true,
          );
        }
        if (count <= 0) {
          return const ToolExecutionResult(
            output: 'Error: roll_dice requires count > 0',
            isError: true,
          );
        }
        if (count > 100) {
          return const ToolExecutionResult(
            output: 'Error: roll_dice count must be <= 100',
            isError: true,
          );
        }
        final rng = Random.secure();
        final rolls = List.generate(count, (_) => rng.nextInt(sides) + 1);
        final total = rolls.reduce((a, b) => a + b);
        return ToolExecutionResult(
          output: 'Dice roll (${count}d$sides): ${rolls.join(", ")} = $total',
          isError: false,
        );
      case 'countdown':
        try {
          final dateStr = args['date'] as String? ?? '';
          final target = DateTime.parse(dateStr);
          final now = DateTime.now();
          final diff = target.difference(now);
          if (diff.isNegative) {
            return ToolExecutionResult(
              output: 'That date was ${-diff.inDays} days ago',
              isError: false,
            );
          }
          return ToolExecutionResult(
            output: '${diff.inDays} days until $dateStr',
            isError: false,
          );
        } catch (e) {
          return const ToolExecutionResult(
            output:
                'Error: Invalid date format. Use ISO 8601, e.g. '
                '2024-12-25 or 2024-12-25T10:30:00Z',
            isError: true,
          );
        }
      case 'password_generator':
        final length = _coerceInt(args['length'], fallback: 16).clamp(4, 128);
        const chars =
            'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ'
            r'0123456789!@#$%^&*';
        final rng = Random.secure();
        final password = StringBuffer();
        for (int i = 0; i < length; i++) {
          password.write(chars[rng.nextInt(chars.length)]);
        }
        return ToolExecutionResult(
          output: 'Generated password: ${password.toString()}',
          isError: false,
        );
      case 'uuid_generator':
        return ToolExecutionResult(
          output: 'UUID: ${const Uuid().v4()}',
          isError: false,
        );
      case 'notes':
        return _wrapOutput(await notes_tools.executeNotes(args));
      case 'home_read':
        final (String out, bool err) = await home_tools.executeHomeRead(args);
        return ToolExecutionResult(output: out, isError: err);
      case 'home_update':
        final (String out, bool err) = await home_tools.executeHomeUpdate(args);
        return ToolExecutionResult(output: out, isError: err);
      case 'office_create':
      case 'office_open':
      case 'office_read':
      case 'office_edit':
      case 'office_render':
      case 'office_export':
        final OfficeToolOutcome office = await OfficeChatTools.instance.execute(
          name,
          args,
          chatId: chatId,
        );
        return ToolExecutionResult(
          output: office.output,
          isError: office.isError,
          producedBlocks: office.blocks,
          modelImages: office.images,
        );
      case 'search_chats':
        return _wrapOutput(await chat_search_tools.executeSearchChats(args));
      case 'generate_qr':
        return _wrapOutput(await qr_tools.executeGenerateQr(args));
      case 'ask_user':
        return _wrapOutput(_executeAskUser(args));
      case 'request_mcp_server':
        return _wrapOutput(_executeRequestMcpServer(args));

      // -- Tool discovery --
      case 'find_tools':
        return _wrapOutput(
          find_tools.executeFindTools(
            args: args,
            tools: _tools,
            getDescription: getToolDescription,
            isAvailable: isToolAvailable,
            unconnectedMcpServers: unconnectedCatalogueEntries(),
          ),
        );

      // -- Web tools --
      case 'web_search':
        return _wrapOutput(
          await web_tools.executeWebSearch(
            serverHttpUrl: serverHttpUrl,
            serverHeaders: _serverHeaders(accessToken: accessToken),
            args: args,
          ),
        );
      case 'web_crawl':
        return _wrapOutput(
          await web_tools.executeWebCrawl(
            serverHttpUrl: serverHttpUrl,
            serverHeaders: _serverHeaders(accessToken: accessToken),
            args: args,
          ),
        );

      // -- Artifact hosting --
      case 'create_artifact':
        return _wrapOutput(
          await artifact_tools.executeCreateArtifact(
            serverHeaders: _serverHeaders(accessToken: accessToken),
            args: args,
          ),
        );
      case 'update_artifact':
        return _wrapOutput(
          await artifact_tools.executeUpdateArtifact(
            serverHeaders: _serverHeaders(accessToken: accessToken),
            args: args,
          ),
        );
      case 'generate_image':
        return _wrapOutput(
          await executeGenerateImage(
            serverHttpUrl: serverHttpUrl,
            accessToken: accessToken,
            args: args,
          ),
        );
      case 'fetch_image':
        return _wrapOutput(await image_tools.executeFetchImage(args));
      case 'fetch_files':
        return _fetchFilesResult(await file_tools.executeFetchFiles(args));

      // -- Maps --
      case 'search_places':
        return _wrapOutput(
          await map_tools.executeSearchPlaces(
            serverHttpUrl: serverHttpUrl,
            serverHeaders: _serverHeaders(accessToken: accessToken),
            args: args,
          ),
        );
      case 'search_restaurants':
        return _wrapOutput(
          await map_tools.executeSearchRestaurants(
            serverHttpUrl: serverHttpUrl,
            serverHeaders: _serverHeaders(accessToken: accessToken),
            args: args,
          ),
        );
      case 'geocode':
        return _wrapOutput(await map_tools.executeGeocode(args));
      case 'get_route':
        return _wrapOutput(await map_tools.executeGetRoute(args));
      case 'road_closures':
        return _wrapOutput(await road_closures_tools.executeRoadClosures(args));

      // -- Weather --
      case 'weather':
        return _wrapOutput(
          await weather_tools.executeWeather(
            serverHttpUrl: serverHttpUrl,
            serverHeaders: _serverHeaders(accessToken: accessToken),
            args: args,
          ),
        );

      // -- Platform-specific tools (stub on web) --
      case 'bash':
        return _wrapOutput(await platform_tools.executeBash(args));
      case 'github':
        return _wrapOutput(await platform_tools.executeGitHub(args));
      case 'slack':
        return _wrapOutput(await platform_tools.executeSlack(args));
      case 'google_calendar':
        return _wrapOutput(await platform_tools.executeGoogleCalendar(args));
      case 'gmail':
        return _wrapOutput(await platform_tools.executeGmail(args));
      case 'device':
        return _wrapOutput(await platform_tools.executeDevice(args));
      case 'calendar':
        return _wrapOutput(await platform_tools.executeCalendar(args));
      case 'reminder':
        return _wrapOutput(await platform_tools.executeReminder(args));

      // -- Workspace management --
      case 'web_preview':
        if (!isToolEnabled(name)) {
          return const ToolExecutionResult(
            output: 'Web preview disabled.',
            isError: true,
          );
        }
        final result = await PreviewActions.execute(chatId, args);
        return ToolExecutionResult(
          output: jsonEncode(result),
          isError: result['ok'] != true,
        );
      case 'artifact_manager':
        return _wrapOutput(await _executeArtifactManager(args, chatId));
      case 'artifact_schema':
        return _wrapOutput(_executeArtifactSchema(args));
      case 'skill':
        return _wrapOutput(_executeSkill(args));
      case 'update_project':
        return _wrapOutput(await _executeUpdateProject(args));

      // -- Typst compile (server-sandboxed) --
      case 'typst_compile':
        return _wrapOutput(
          await typst_tools.executeTypstCompile(
            serverHttpUrl: serverHttpUrl,
            accessToken: accessToken,
            chatId:
                chatId ??
                ChatStorageService.selectedChatId ??
                ChatStorageService.activeMessageChatId,
            args: args,
          ),
        );

      default:
        return ToolExecutionResult(
          output: 'Error: Unknown builtin tool: $name',
          isError: true,
        );
    }
  }

  Future<String> _executeArtifactManager(
    Map<String, dynamic> args,
    String? turnChatId,
  ) async {
    final action = (args['action'] as String? ?? '').trim().toLowerCase();
    final chatId =
        turnChatId ??
        ChatStorageService.selectedChatId ??
        ChatStorageService.activeMessageChatId;

    if (chatId == null || chatId.isEmpty) {
      return 'Error: No active chat. Start or select a chat first.';
    }

    if (action.isEmpty) {
      return 'Error: "action" is required (create | update | rewrite).';
    }

    try {
      switch (action) {
        case 'create':
          final artifactId = (args['artifact_id'] as String? ?? '').trim();
          final title = (args['title'] as String? ?? '').trim();
          final typeRaw = (args['type'] as String? ?? '').trim();
          final content = args['content'] as String? ?? '';
          final language = (args['language'] as String?)?.trim();
          final messageId = (args['message_id'] as String?)?.trim();

          if (artifactId.isEmpty || title.isEmpty || typeRaw.isEmpty) {
            return 'Error: create requires artifact_id, title, and type.';
          }
          if (content.trim().isEmpty) {
            return 'Error: create requires non-empty content.';
          }

          final type = ArtifactTypeX.fromValue(typeRaw);
          if (type == ArtifactType.typst) {
            return 'Error: typst artifacts must be created via the '
                '`typst_compile` tool so the source is compiled and the '
                'rendered PDF is persisted. Call typst_compile with the '
                '`source` argument instead of artifact_manager.';
          }
          Future<String> rewriteExisting({
            required ArtifactDocument existing,
          }) async {
            if (existing.type == ArtifactType.typst) {
              return 'Error: artifact "$artifactId" is a typst artifact. '
                  'Rewrite it via `typst_compile` with the new `source` so '
                  'the compiler validates the changes before the PDF is '
                  'replaced.';
            }
            if (existing.chatId != chatId) {
              return 'Error: Artifact "$artifactId" already exists in a '
                  'different chat. Use a unique artifact_id for create, or '
                  'use rewrite in the original chat.';
            }
            final rewritten = await ArtifactStorageService.rewriteArtifact(
              artifactId: artifactId,
              content: content,
              title: title,
              type: type,
              language: language,
            );
            return 'Artifact "${rewritten.id}" rewritten to '
                'version ${rewritten.version} (create fallback).';
          }

          final existing = await ArtifactStorageService.loadArtifactById(
            artifactId,
          );
          if (existing != null) {
            return await rewriteExisting(existing: existing);
          }

          try {
            final created = await ArtifactStorageService.createArtifact(
              chatId: chatId,
              artifactId: artifactId,
              title: title,
              type: type,
              content: content,
              language: language,
              messageId: messageId,
            );
            return 'Artifact "${created.id}" created '
                '(type: ${created.type.value}, version: ${created.version}).';
          } on StateError catch (error) {
            final message = error.message.toString();
            if (!message.contains('already exists')) {
              rethrow;
            }
            final raceExisting = await ArtifactStorageService.loadArtifactById(
              artifactId,
            );
            if (raceExisting != null) {
              return await rewriteExisting(existing: raceExisting);
            }
            rethrow;
          }

        case 'update':
          final artifactId = (args['artifact_id'] as String? ?? '').trim();
          if (artifactId.isEmpty) {
            return 'Error: update requires artifact_id.';
          }

          final rawEdits = args['edits'];
          if (rawEdits is! List || rawEdits.isEmpty) {
            return 'Error: update requires non-empty edits list.';
          }

          final edits = <ArtifactEdit>[];
          for (final item in rawEdits) {
            if (item is! Map) {
              return 'Error: each edit must be an object with '
                  'old_str/new_str.';
            }

            final mapped = <String, dynamic>{};
            for (final entry in item.entries) {
              final key = entry.key;
              if (key is! String) {
                return 'Error: edit object keys must be strings.';
              }
              mapped[key] = entry.value;
            }

            edits.add(ArtifactEdit.fromMap(mapped));
          }

          final existingForUpdate =
              await ArtifactStorageService.loadArtifactById(artifactId);
          if (existingForUpdate != null && existingForUpdate.chatId != chatId) {
            return 'Error: This page belongs to a different chat.';
          }
          if (existingForUpdate != null &&
              existingForUpdate.type == ArtifactType.typst) {
            return 'Error: artifact "$artifactId" is a typst artifact. '
                'Small edits still need to go through `typst_compile` so '
                'the source is recompiled and the stored PDF stays in '
                'sync. Call typst_compile with the full corrected '
                '`source`.';
          }

          final updated = await ArtifactStorageService.updateArtifactWithEdits(
            artifactId: artifactId,
            edits: edits,
          );
          return 'Artifact "${updated.id}" updated to '
              'version ${updated.version} (${edits.length} edit(s)).';

        case 'rewrite':
          final artifactId = (args['artifact_id'] as String? ?? '').trim();
          final content = args['content'] as String? ?? '';
          if (artifactId.isEmpty) {
            return 'Error: rewrite requires artifact_id.';
          }
          if (content.trim().isEmpty) {
            return 'Error: rewrite requires non-empty content.';
          }

          final title = (args['title'] as String?)?.trim();
          final typeRaw = (args['type'] as String?)?.trim();
          final language = (args['language'] as String?)?.trim();
          final type = (typeRaw == null || typeRaw.isEmpty)
              ? null
              : ArtifactTypeX.fromValue(typeRaw);

          // Block rewriting typst artifacts through artifact_manager —
          // it would skip compile-time validation and leave the stored
          // attachment pointing at the OLD PDF. typst_compile must be
          // used so the new source is validated and the new PDF is
          // persisted.
          if (type == ArtifactType.typst) {
            return 'Error: typst artifacts must be rewritten via '
                '`typst_compile`, not artifact_manager. Call typst_compile '
                'with the same artifact_id and the new `source` — it will '
                'validate the compile and replace the saved PDF.';
          }
          final existing = await ArtifactStorageService.loadArtifactById(
            artifactId,
          );
          if (existing != null && existing.chatId != chatId) {
            return 'Error: This page belongs to a different chat.';
          }
          if (existing != null &&
              existing.type == ArtifactType.typst &&
              (type == null || type == ArtifactType.typst)) {
            return 'Error: artifact "$artifactId" is a typst artifact. '
                'Rewrite it via `typst_compile` with the new `source` so '
                'the compiler validates the changes before the PDF is '
                'replaced.';
          }

          final updated = await ArtifactStorageService.rewriteArtifact(
            artifactId: artifactId,
            content: content,
            title: title,
            type: type,
            language: language,
          );
          return 'Artifact "${updated.id}" rewritten to '
              'version ${updated.version}.';

        default:
          return 'Error: Unknown action "$action". '
              'Use create, update, or rewrite.';
      }
    } catch (e) {
      return 'Error: Artifact operation failed: $e';
    }
  }

  /// Returns the full content schema for a complex artifact type, so the
  /// AI can build a correct `content` field before calling
  /// `artifact_manager`. Moving these schemas out of the system prompt
  /// into an on-demand tool keeps the prompt small and forces the AI to
  /// have the current schema in context right when it generates the
  /// artifact content — which empirically yields fewer malformed
  /// payloads.
  String _executeArtifactSchema(Map<String, dynamic> args) {
    final type = (args['type'] as String? ?? '').trim().toLowerCase();
    if (type.isEmpty) {
      return 'Error: "type" is required (excalidraw | technical_drawing | '
          'typst | mermaid | svg).';
    }
    switch (type) {
      case 'excalidraw':
        return _excalidrawSchemaText;
      case 'technical_drawing':
        return _technicalDrawingSchemaText;
      case 'typst':
        return _typstSchemaText;
      case 'mermaid':
        return _mermaidSchemaText;
      case 'svg':
        return _svgSchemaText;
      default:
        return 'Error: Unknown artifact type "$type". Supported: '
            'excalidraw, technical_drawing, typst, mermaid, svg.';
    }
  }

  /// Activates a skill.
  ///
  /// Deliberately returns a short acknowledgement rather than the skill body.
  /// The tool loop sends the body once, as a `<skill_content>` user message
  /// right after this round's tool results, and stores it with the turn
  /// (prompt_context.dart). Returning it here instead would look simpler but
  /// is broken: tool results are capped to a head and a tail when they go
  /// into the history, so a skill would lose most of itself. It never goes
  /// into the system prompt either: a system prompt that changes mid-chat
  /// misses the prompt cache on the whole history.
  String _executeSkill(Map<String, dynamic> args) {
    final requested = (args['name'] as String? ?? '').trim();
    if (requested.isEmpty) {
      return 'Error: "name" is required. Available skills: '
          '${SkillRegistry.names.join(', ')}.';
    }

    final skill = SkillRegistry.byName(requested);
    if (skill == null) {
      return 'Error: Unknown skill "$requested". Available skills: '
          '${SkillRegistry.names.join(', ')}. Use the exact name from the '
          'SKILLS catalog.';
    }

    // A skill pre-approves tools; it must never resurrect one the user turned
    // off. Filtering here keeps disabled tools out of the activation state.
    final enabled = allTools.map((t) => t.name).toSet();
    final preApproved = skill.allowedTools
        .where(enabled.contains)
        .toList(growable: false);

    final buffer = StringBuffer()
      // First line is the scrape target, mirroring find_tools' `TOOL: <name>`.
      ..writeln('SKILL: ${skill.name}')
      ..writeln(
        'Loaded. Its full instructions are in the '
        '<skill_content name="${skill.name}"> message of this conversation '
        '(it follows these tool results the first time).',
      )
      // The CONTINUATION block tells the model to give a final answer once
      // tool results satisfy the request. After a bare ack a model can read
      // that as "done" and skip the work the skill describes, so break that
      // reading explicitly.
      ..writeln(
        'This was a SETUP step, not the answer — follow those instructions '
        'now to complete the user\'s request.',
      );
    if (preApproved.isNotEmpty) {
      buffer.writeln(
        'Pre-approved tools (call directly, no find_tools): '
        '${preApproved.join(', ')}',
      );
    }
    return buffer.toString().trimRight();
  }

  /// Update the active workspace's instructions, name, or description.
  Future<String> _executeUpdateProject(Map<String, dynamic> args) async {
    final workspaceId = WorkspaceStorageService.selectedWorkspaceId;
    if (workspaceId == null) {
      return 'Error: No workspace is currently active. '
          'The user must select a workspace first.';
    }

    final instructions = (args['instructions'] as String?)?.trim();
    final name = (args['name'] as String?)?.trim();
    final description = (args['description'] as String?)?.trim();

    if ((instructions == null || instructions.isEmpty) &&
        (name == null || name.isEmpty) &&
        (description == null || description.isEmpty)) {
      return 'Error: At least one of "instructions", "name", or '
          '"description" must be provided.';
    }

    try {
      await WorkspaceStorageService.updateProject(
        workspaceId,
        name: (name != null && name.isNotEmpty) ? name : null,
        description: (description != null && description.isNotEmpty)
            ? description
            : null,
        customSystemPrompt: (instructions != null && instructions.isNotEmpty)
            ? instructions
            : null,
      );

      final parts = <String>[];
      if (instructions != null && instructions.isNotEmpty) {
        parts.add('instructions updated');
      }
      if (name != null && name.isNotEmpty) {
        parts.add('name changed to "$name"');
      }
      if (description != null && description.isNotEmpty) {
        parts.add('description updated');
      }
      return 'Workspace updated successfully: ${parts.join(', ')}. '
          'Changes take effect in the next message.';
    } catch (e) {
      return 'Error: Failed to update workspace: $e';
    }
  }

  /// Format a numbered list of options for the user to choose from.
  /// Returns the formatted question so the model can present it.
  String _executeAskUser(Map<String, dynamic> args) {
    final question = (args['question'] as String? ?? '').trim();
    if (question.isEmpty) {
      return 'Error: "question" parameter required';
    }

    final rawOptions = args['options'];
    List<String> options;
    if (rawOptions is List) {
      options = rawOptions.map((o) => o.toString().trim()).toList();
    } else if (rawOptions is String) {
      // Try JSON-decode in case model sends stringified list
      try {
        final decoded = jsonDecode(rawOptions);
        if (decoded is List) {
          options = decoded.map((o) => o.toString().trim()).toList();
        } else {
          return 'Error: "options" must be a list of strings';
        }
      } catch (_) {
        return 'Error: "options" must be a list of strings';
      }
    } else {
      return 'Error: "options" parameter required (list of 2-6 choices)';
    }

    if (options.length < 2 || options.length > 6) {
      return 'Error: provide 2-6 options, got ${options.length}';
    }

    final bool multiple = askUserIsMultiple(args['multiple']);
    final buf = StringBuffer();
    buf.writeln('QUESTION_FOR_USER: $question');
    if (multiple) buf.writeln('(The user may pick several options.)');
    buf.writeln();
    for (var i = 0; i < options.length; i++) {
      buf.writeln('${i + 1}) ${options[i]}');
    }
    buf.writeln();
    buf.writeln(
      'Present this question and these numbered options to the user. '
      'Wait for their reply before proceeding.',
    );
    return buf.toString().trimRight();
  }

  /// Validate a `request_mcp_server` call and return a marker the UI keys on.
  ///
  /// This does NOT connect anything: connecting needs the browser and the
  /// user's tap. It only checks the id names a real, not-yet-connected
  /// catalogue server and hands back `MCP_CONNECT_REQUEST: <id>` so the
  /// message bubble can render a Connect button. An unknown or already
  /// connected id returns a short error so the model self-corrects.
  String _executeRequestMcpServer(Map<String, dynamic> args) {
    final id = (args['id'] as String? ?? '').trim();
    if (id.isEmpty) {
      return 'Error: "id" parameter required — the catalogue id of the MCP '
          'server, e.g. "notion".';
    }

    if (McpService.connectionFor(id) != null) {
      return 'Error: "$id" is already connected — its tools are available '
          'via find_tools. No Connect button is needed.';
    }

    final entry = catalogueEntryById(id);
    if (entry == null) {
      return 'Error: no catalogue MCP server has id "$id". Use an id exactly '
          'as shown in the "## MCP SERVERS" list.';
    }

    return 'MCP_CONNECT_REQUEST: $id\n'
        '${entry.name} is available but not connected. The app is showing a '
        'Connect button.';
  }

  /// Wraps a handler's string output, inferring whether it reports a failure.
  ///
  /// The old rule was `output.startsWith('Error:')` — exact prefix, colon
  /// required. Around a hundred handler failure paths do not match it
  /// (`'Error getting route: …'`, `'Slack error: …'`, `'Weather error: …'`,
  /// `'Failed to get Slack access token.'`, …), so every one of them was
  /// reported to the user with a green success check AND handed to the model
  /// as a successful tool result — the model then answered from an error
  /// string as if it were data.
  ///
  /// This is still inference over prose and it is a stopgap. The real fix is
  /// for handlers to return `({String output, bool isError})` so the failure
  /// is stated rather than guessed; see [toolFailureSniffPattern] for what the
  /// stopgap actually matches. Handlers that return arbitrary upstream content
  /// (a file body, a raw API response) must pass `sniff: false`, otherwise a
  /// file that merely begins with the word "Error" is reported as a failure.

  /// The downloaded files answer twice as well: a summary for the model and
  /// a file card for the reader, attached as a produced block.
  ToolExecutionResult _fetchFilesResult(file_tools.FetchFilesResult result) {
    final file = result.file;
    return ToolExecutionResult(
      output: result.text,
      isError: result.isError,
      producedBlocks: file == null
          ? const []
          : <ContentBlock>[ContentBlock.sandboxArtifact(file)],
    );
  }

  ToolExecutionResult _wrapOutput(String output, {bool sniff = true}) {
    return ToolExecutionResult(
      output: output,
      isError: sniff && looksLikeToolFailure(output),
    );
  }

  /// Leading phrases the handlers actually use to report failure.
  ///
  /// Anchored at the start and deliberately narrow: `<Thing> error:` matches
  /// `Slack error:` / `Weather error:` / `Web search error:` but not a
  /// sentence that merely mentions an error later on.
  static final RegExp toolFailureSniffPattern = RegExp(
    r'^\s*('
    r'Error\b'
    r'|Failed\b'
    r'|Unable to\b'
    r'|Unknown [A-Za-z_]+ (?:action|operation)\b'
    r'|Unknown operation\b'
    r'|Unsupported [A-Za-z]+ (?:method|action)\b'
    // "<Thing> error:" with at most three words before it, so a prose
    // sentence that merely reaches an "error:" later does not match.
    r'|[A-Z][A-Za-z0-9]*(?: [A-Za-z0-9]+){0,2} error(?: \(\d+\))?:'
    r'|[A-Za-z ]{0,20}not authenticated\b'
    r'|[A-Za-z ]{0,20}(?:token )?expired\b'
    r')',
  );

  @visibleForTesting
  static bool looksLikeToolFailure(String output) =>
      toolFailureSniffPattern.hasMatch(output);

  int _coerceInt(dynamic value, {required int fallback}) {
    if (value == null) return fallback;
    if (value is int) return value;
    if (value is num) return value.toInt();
    final parsed = int.tryParse(value.toString().trim());
    return parsed ?? fallback;
  }
}

// ---------------------------------------------------------------------------
// Artifact schema texts
// ---------------------------------------------------------------------------
//
// These strings are returned by the `artifact_schema` tool. They live here
// rather than in `tool_prompt_builder.dart` so the AI only sees the schema
// for the type it is actively producing — the system prompt stays small.

const String _excalidrawSchemaText = '''
# Excalidraw scene schema (content field for artifact_manager)

The `content` string MUST be valid JSON in the standard `.excalidraw`
file format (same shape as excalidraw.com export):

```json
{
  "type": "excalidraw",
  "version": 2,
  "source": "https://excalidraw.com",
  "elements": [
    {"type":"rectangle","id":"r1","x":100,"y":100,"width":200,"height":100,
     "strokeColor":"#1e1e1e","backgroundColor":"#a5d8ff","fillStyle":"solid",
     "strokeWidth":2,"roundness":{"type":3}},
    {"type":"text","id":"t1","x":150,"y":138,"width":100,"height":24,
     "text":"Client","fontSize":20,"fontFamily":1,"textAlign":"center",
     "strokeColor":"#1e1e1e"},
    {"type":"arrow","id":"a1","x":300,"y":150,"width":200,"height":0,
     "points":[[0,0],[200,0]],"endArrowhead":"arrow",
     "strokeColor":"#1e1e1e","strokeWidth":2}
  ],
  "appState":{"viewBackgroundColor":"#ffffff","gridSize":null},
  "files":{}
}
```

Rules:
- Top-level keys: type ("excalidraw"), version (2), source, elements (array, required), appState (object), files (object, usually {}).
- Coordinates: pixels, origin top-left, Y axis down.
- Required per element: type, id (unique string), x, y, width, height.
- Element types: rectangle, ellipse, diamond, line, arrow, text, freedraw, frame.
- Colours: hex ("#1e1e1e", "#a5d8ff") or "transparent".
  Stroke palette: #1e1e1e, #e03131, #2f9e44, #1971c2, #f08c00.
  Fill palette: #ffc9c9, #b2f2bb, #a5d8ff, #ffec99, #e9ecef.
- strokeWidth: 1 (thin), 2 (bold), 4 (extra bold).
- strokeStyle: "solid" | "dashed" | "dotted".
- fillStyle: "solid" | "hachure" (default) | "cross-hatch".
- roundness: {"type":3} for rounded corners, omit for sharp.
- angle: rotation in radians around element center (default 0).
- arrow points: array of [dx,dy] offsets relative to element x,y; start with [0,0]. endArrowhead: "arrow" (default) | "triangle" | "dot" | "bar" | null.
- text: text, fontSize (16/20/28/36), fontFamily (1=hand-drawn, 2=normal, 3=monospace), textAlign ("left"/"center"/"right"), verticalAlign ("top"/"middle").
- Do NOT include: seed, versionNonce, updated, groupIds (renderer ignores them).
- Target 5-30 elements per scene. >100 elements slow the renderer.

CRITICAL:
- Content must be VALID JSON — no trailing commas, no comments, no single quotes, no ```json fences around the JSON.
- Wrap the full JSON in the artifact_manager tool call as the `content` string argument. Do NOT wrap it in a code fence inside the content.
- PREFER `action: "rewrite"` over `action: "update"` for excalidraw artifacts. Excalidraw scenes have many repeated substrings (color hex codes, fontSize values, group IDs, identical "type": "rectangle" entries), so old_str matching almost always fails with "matches N places". Send the whole new scene JSON via rewrite — it is faster and more reliable than diffing.
''';

const String _technicalDrawingSchemaText = '''
# Technical drawing schema (content field for artifact_manager, type="technical_drawing")

DIN ISO 128-style engineering drawing. Content is JSON:

```json
{
  "type": "technical_drawing",
  "meta": {
    "title": "Flachplatte",
    "partNo": "FP-001",
    "material": "S235JR",
    "scale": "1:1",
    "unit": "mm",
    "tolerance": "ISO 2768-m",
    "author": "Claude",
    "date": "12.04.2026",
    "sheet": "1/1"
  },
  "elements": [
    {"type":"rect","lineStyle":"solid","weight":"thick","x":50,"y":30,"w":120,"h":80,"color":"#1e1e1e","fill":"#a5d8ff"},
    {"type":"circle","lineStyle":"solid","weight":"thick","cx":110,"cy":70,"r":15,"color":"#c92a2a"},
    {"type":"line","lineStyle":"centerline","weight":"thin","x1":85,"y1":70,"x2":135,"y2":70},
    {"type":"dimension","subtype":"linear_h","x1":50,"x2":170,"y":110,"offset":14,"value":"120"},
    {"type":"dimension","subtype":"linear_v","y1":30,"y2":110,"x":50,"offset":-14,"value":"80"},
    {"type":"dimension","subtype":"diameter","cx":110,"cy":70,"r":15,"angle":45,"value":"\\u00d8 30"},
    {"type":"note","x":50,"y":22,"text":"t = 10","color":"#2b8a3e"}
  ]
}
```

Rules:
- Coordinates in mm, origin top-left, Y-axis down.
- lineStyle: "solid" (visible edges), "dashed" (hidden edges), "centerline" (axes).
- weight: "thick" (body ~0.7mm) vs "thin" (dimensions/helpers ~0.25mm).
- Element types: rect (x,y,w,h), circle (cx,cy,r), line (x1,y1,x2,y2).
- Dimension subtypes: linear_h (x1,x2,y,offset,value), linear_v (y1,y2,x,offset,value), diameter (cx,cy,r,angle,value with \\u00d8 prefix).
- note: freeform text at (x,y).
- meta fields populate the DIN title block.
- Dimension all significant features, centerlines through circles and symmetry axes.
- Colors (optional): "color" sets stroke / text color on rect, circle, line, note. "fill" sets fill color on rect and circle (default: no fill). Both accept hex strings — "#RRGGBB", "#RGB", or "none". Default stroke/text color is black ("#000000"). Keep DIN drawings monochrome by default; only use color when the user asks for it (highlight features, layer-coded layouts, presentation drawings, schematics). Dimensions stay black per DIN convention.
''';

const String _typstSchemaText = '''
# Typst schema (source is the content for typst_compile, NOT artifact_manager)

Use the dedicated `typst_compile` tool for Typst — never `artifact_manager`. Source is plain Typst markup:

```typst
#set page(paper: "a4", margin: 2cm)
#set text(font: "Linux Libertine", size: 11pt)

= Titel
== Abschnitt

Fließtext mit Mathe: \$ a^2 + b^2 = c^2 \$

#table(
  columns: 2,
  [Name], [Wert],
  [Alpha], [1],
  [Beta], [2],
)
```

Rules:
- Start with #set page(paper: "a4") for A4 output.
- Math: \$ ... \$ inline, \$ ... \$ block.
- Headings: = Level 1, == Level 2.
- Use #set and #show for styling, never raw LaTeX.
- The server compiles the source and returns either the rendered PDF (stored encrypted) or the full compiler error — fix errors in-turn.
- artifact_id / title must describe CONTENT, not "pdf" / "document".
''';

const String _mermaidSchemaText = '''
# Mermaid schema (content for artifact_manager, type="mermaid")

Standard Mermaid diagram source. Example:

```
flowchart LR
    A[Client] -->|HTTP GET| B(Router)
    B --> C{DNS?}
    C -->|yes| D[DNS Server]
    C -->|no| E[Origin Server]
    D --> B
    E --> B
    B --> A
```

Supported graph types: flowchart, sequenceDiagram, classDiagram, stateDiagram-v2, erDiagram, journey, gantt, pie, mindmap, timeline.

Rules:
- Content is the Mermaid source ONLY (no code fence, no extra markdown).
- Keep diagrams under 40 nodes — anything bigger is hard to read.
- Use quoted node labels when the label contains spaces or punctuation: A["User Device"].
''';

const String _svgSchemaText = '''
# SVG schema (content for artifact_manager, type="svg")

Full SVG document as a string. Example:

```xml
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300">
  <rect x="10" y="10" width="120" height="80" fill="#a5d8ff" stroke="#1e1e1e" stroke-width="2"/>
  <text x="70" y="55" font-family="sans-serif" font-size="16" text-anchor="middle">Client</text>
</svg>
```

Rules:
- Root <svg> MUST include xmlns="http://www.w3.org/2000/svg" and a viewBox.
- Avoid <script>, <foreignObject>, external <image href="https://...">, or remote fonts — the renderer is offline-only.
- Use viewBox (not width/height attrs) so the SVG scales in the artifact panel.
- For hand-drawn-style diagrams, use the excalidraw type instead.
''';
