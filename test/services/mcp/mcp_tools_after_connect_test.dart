// CHAT-272: a connector signed in a moment ago has its tools in the next
// turn, in the chat that was already open, in an old chat and in a new one,
// and after a restart. A disconnect takes them away at once.
//
// Before the fix the device never listed a connector's tools: discovery was
// left to the paired Agents host, so a plain chat on a phone showed the
// connector as connected and the model had none of its tools.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart'
    show AgentsSecureKeyValueStore;
import 'package:chuk_chat/features/chat/services/chat_history_builder.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_connection.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_service.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_store.dart';
import 'package:chuk_chat/features/chat/prompt_cache/prompt_context.dart';
import 'package:chuk_chat/features/tools/services/tool_call_handler.dart';

import '../../support/mcp_memory_list.dart';

class _MemorySecrets implements AgentsSecureKeyValueStore {
  final Map<String, String> map = <String, String>{};

  @override
  Future<String?> read(String key) async => map[key];

  @override
  Future<void> write(String key, String value) async => map[key] = value;

  @override
  Future<void> delete(String key) async => map.remove(key);
}

const String _url = 'https://ai.todoist.example/mcp';

/// A small streamable-HTTP MCP server: initialize, the initialized
/// notification and tools/list. [down] makes every request fail.
class _FakeMcpServer {
  bool down = false;
  int listCalls = 0;

  http.Client client() => MockClient((request) async {
    if (down) throw http.ClientException('connection refused');
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final method = body['method'];
    final id = body['id'];
    if (id == null) return http.Response('', 202);
    Map<String, dynamic> result;
    switch (method) {
      case 'initialize':
        result = <String, dynamic>{
          'protocolVersion': '2025-06-18',
          'serverInfo': <String, dynamic>{'name': 'Todoist'},
          'capabilities': <String, dynamic>{'tools': <String, dynamic>{}},
        };
      case 'tools/list':
        listCalls++;
        result = <String, dynamic>{
          'tools': <Map<String, dynamic>>[
            {
              'name': 'add_tasks',
              'description': 'Add tasks',
              'inputSchema': {'type': 'object'},
            },
            {
              'name': 'find_tasks',
              'description': 'Find tasks',
              'inputSchema': {'type': 'object'},
            },
          ],
        };
      default:
        return http.Response(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': id,
            'error': {'code': -32601, 'message': 'unknown'},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
    }
    return http.Response(
      jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}),
      200,
      headers: {'content-type': 'application/json', 'mcp-session-id': 's1'},
    );
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeMcpServer server;
  late Map<String, String> listBacking;
  late _MemorySecrets secrets;
  late ToolCallHandler handler;

  const connection = McpConnection(id: 'todoist', name: 'Todoist', url: _url);
  final addTasks = connection.toolNameFor('add_tasks');
  final findTasks = connection.toolNameFor('find_tasks');

  void resetService() {
    McpService.resetForTest(
      store: McpStore(secrets: secrets, list: memoryMcpList(listBacking)),
    );
    McpService.hostRenewsOverride = () async => false;
    McpService.toolsHttpClientFactory = server.client;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    PromptContextLedger.clearForTesting();
    server = _FakeMcpServer();
    listBacking = <String, String>{};
    secrets = _MemorySecrets();
    resetService();
    handler = ToolCallHandler();
    // Let the handler's first start (McpService.load) settle.
    await Future<void>.delayed(Duration.zero);
  });

  tearDown(() async {
    if (McpService.connectionFor('todoist') != null) {
      await McpService.disconnect('todoist');
    }
    McpService.resetForTest();
  });

  Future<ToolLoopSession> startTurn(
    String chatId,
    List<Map<String, String>> messages,
    String text,
  ) async {
    final history = await ChatHistoryBuilder.build(
      messages: messages,
      pendingUserText: text,
    );
    final session = handler.createSession(
      initialUserMessage: text,
      userSentAt: DateTime.now().toIso8601String(),
      history: history,
      accessToken: 'test-token',
      discoveryContextKey: chatId,
      toolCallingEnabled: true,
      discoveryMode: false,
      nativeToolCalling: true,
    );
    await handler.buildInitialSystemPrompt(session);
    return session;
  }

  Set<String> toolNames(ToolLoopSession session) => {
    for (final def in handler.nativeToolDefinitions(session))
      (def['function'] as Map)['name'] as String,
  };

  Future<void> connectTodoist() async {
    final result = await McpService.connectWithCredentials(
      id: 'todoist',
      name: 'Todoist',
      url: _url,
      credentials: const <String, String>{'token': 'abc'},
    );
    expect(result.status, McpConnectStatus.connected);
  }

  test(
    'connect while a chat is open: its next turn carries the tools',
    () async {
      final first = await startTurn('chat-open', const [], 'ist todoist da');
      expect(toolNames(first), isNot(contains(addTasks)));

      await connectTodoist();
      // No wait for the listing: the turn itself waits for it.
      final next = await startTurn('chat-open', [
        {'sender': 'user', 'text': 'ist todoist da'},
        {'sender': 'ai', 'text': 'nein'},
      ], 'und jetzt?');
      expect(toolNames(next), containsAll(<String>[addTasks, findTasks]));
      expect(server.listCalls, 1);
    },
  );

  test('a new chat after the connect has the tools', () async {
    await connectTodoist();
    final session = await startTurn('chat-new', const [], 'meine Aufgaben');
    expect(toolNames(session), containsAll(<String>[addTasks, findTasks]));
  });

  test(
    'an old connector stored without tools gets them in its next turn',
    () async {
      // As a build that left discovery to the host, or a mirror, stored it.
      await McpService.store.upsert(connection);
      await McpService.store.setApiCredentials('todoist', const {'token': 'a'});
      McpService.connections.value = await McpService.store.load();

      final session = await startTurn('chat-old', [
        {'sender': 'user', 'text': 'hallo'},
        {'sender': 'ai', 'text': 'hi'},
      ], 'todoist?');
      expect(toolNames(session), containsAll(<String>[addTasks, findTasks]));
      expect(McpService.connectionFor('todoist')!.tools, hasLength(2));
    },
  );

  test('after a restart the tools are there from the store', () async {
    await connectTodoist();
    await McpService.ensureTools();
    expect(McpService.connectionFor('todoist')!.tools, hasLength(2));

    // A new process: same storage, nothing in memory.
    resetService();
    server.down = true;
    await McpService.load();
    final session = await startTurn('chat-restart', const [], 'todoist?');
    expect(toolNames(session), containsAll(<String>[addTasks, findTasks]));
  });

  test('disconnect removes the tools at once', () async {
    await connectTodoist();
    final session = await startTurn('chat-dis', const [], 'todoist?');
    expect(toolNames(session), contains(addTasks));

    await McpService.disconnect('todoist');
    expect(toolNames(session), isNot(contains(addTasks)));
    expect(toolNames(session), isNot(contains(findTasks)));
  });

  test(
    'a server that does not answer is not asked again on every turn',
    () async {
      server.down = true;
      await connectTodoist();
      await McpService.ensureTools();
      final failedCalls = server.listCalls;

      await startTurn('chat-down', const [], 'todoist?');
      expect(server.listCalls, failedCalls);
      expect(McpService.connectionFor('todoist')!.tools, isEmpty);

      // Back up, and the retry interval over: the next turn lists it.
      server.down = false;
      McpService.toolsRetryInterval = Duration.zero;
      final session = await startTurn('chat-down', const [], 'jetzt?');
      expect(toolNames(session), contains(addTasks));
    },
  );
}
