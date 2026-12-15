// Section-based system updates, MCP tools on demand, the <system-reminder>
// frame and the system rebuild after a compaction (ideas #93-#98 of
// docs/research/DEEPSEEK_HARNESS_DIFF_2026-12.md). Each test checks the
// cache rule too: a request must be a byte extension of the one before.

import 'dart:convert';

import 'package:chuk_chat/features/chat/models/chat_message.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/tools/models/client_tool.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/services/chat_compaction.dart';
import 'package:chuk_chat/features/chat/services/chat_history_builder.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_on_demand.dart';
import 'package:chuk_chat/features/chat/prompt_cache/prompt_context.dart';
import 'package:chuk_chat/features/tools/services/tool_call_handler.dart';
import 'package:chuk_chat/features/tools/services/tool_prompt_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Request {
  _Request(this.system, this.tools, this.history, this.message);

  final String system;
  final List<Map<String, dynamic>> tools;
  final List<Map<String, dynamic>> history;
  final String message;

  List<Map<String, dynamic>> get messages => [
    ...history,
    if (message.isNotEmpty) {'role': 'user', 'content': message},
  ];
}

void _expectPrefixStable(_Request previous, _Request next) {
  expect(next.system, previous.system, reason: 'system prompt changed');
  expect(
    jsonEncode(next.tools),
    jsonEncode(previous.tools),
    reason: 'tools[] changed',
  );
  final prev = previous.messages;
  final now = next.messages;
  expect(now.length, greaterThanOrEqualTo(prev.length));
  for (var i = 0; i < prev.length; i++) {
    expect(jsonEncode(now[i]), jsonEncode(prev[i]), reason: 'entry $i');
  }
}

const String _t1 = '2026-11-04T14:32:05.123456';
const String _t2 = '2026-11-04T14:40:00.000001';
const String _t3 = '2026-11-04T15:00:00.000002';

Map<String, String> _user(String text, String sentAt) => {
  'sender': 'user',
  'text': text,
  'sentAt': sentAt,
};

Map<String, String> _ai(String text) => {'sender': 'ai', 'text': text};

Map<String, String> _persistAndReload(Map<String, String> map) {
  final isUser = map['sender'] == 'user';
  final message = ChatMessage(
    role: isUser ? 'user' : 'assistant',
    text: map['text'] ?? '',
    sentAt: map['sentAt'],
    modelContext: isUser ? PromptContextLedger.storedContextOf(map) : null,
    compactSummary: isUser ? map['compactSummary'] : null,
  );
  return ChatUiHelpers.messageToRawMap(
    ChatMessage.fromJson(jsonDecode(jsonEncode(message.toJson()))),
  );
}

Future<void> _setIdentity({String memory = '', String soul = ''}) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('identity_memory', memory);
  await prefs.setString('identity_soul', soul);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ToolCallHandler handler;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PromptContextLedger.clearForTesting();
    handler = ToolCallHandler();
    await _setIdentity();
  });

  Future<(ToolLoopSession, _Request)> startTurn(
    List<Map<String, String>> messages,
    String text,
    String sentAt,
  ) async {
    final history = await ChatHistoryBuilder.build(
      messages: messages,
      pendingUserText: text,
    );
    final session = handler.createSession(
      initialUserMessage: text,
      userSentAt: sentAt,
      history: history,
      accessToken: 'test-token',
      discoveryContextKey: 'chat-1',
      toolCallingEnabled: true,
      discoveryMode: false,
      nativeToolCalling: true,
    );
    final system = await handler.buildInitialSystemPrompt(session);
    return (
      session,
      _Request(
        system,
        handler.nativeToolDefinitions(session),
        history,
        session.firstPassMessage,
      ),
    );
  }

  _Request nextRequest(ToolLoopSession session, ToolLoopResult result) {
    final step = result.nextStep!;
    return _Request(
      step.systemPrompt ?? '',
      handler.nativeToolDefinitions(session),
      step.history,
      step.message,
    );
  }

  /// A big server: [count] tools, registered as syncMcpTools does it.
  List<String> registerBigServer({int count = 40, String id = 'big'}) {
    final executor = handler.toolExecutor;
    final names = <String>[];
    final tools = <ClientTool>[
      for (var i = 0; i < count; i++)
        ClientTool(
          name: '${id}_tool_${i.toString().padLeft(2, '0')}',
          description: 'Big: does thing $i.\nMore detail.',
          parameters: const {'type': 'object', 'properties': {}},
          type: ToolType.mcp,
          config: {kMcpCatalogLineConfigKey: 'does thing $i.'},
        ),
    ];
    expect(mcpServerIsOnDemand(tools), isTrue);
    final loader = '${id}_$kMcpLoaderToolSuffix';
    for (final t in tools) {
      executor.registerTool(mcpDeferredTool(t, loader: loader));
      names.add(t.name);
    }
    executor.registerTool(
      mcpLoaderTool(name: loader, server: 'Big', toolCount: count),
    );
    return [loader, ...names];
  }

  void unregisterAll(List<String> names) {
    for (final n in names) {
      handler.toolExecutor.unregisterTool(n);
    }
  }

  group('a stored chat from before these changes', () {
    test('keeps every byte: no frame, no loader, all MCP tools', () async {
      final names = registerBigServer();
      addTearDown(() => unregisterAll(names));
      // The snapshot an older app stored: no reminders, no catalog.
      final user1 = _user('hello', _t1);
      await startTurn([user1], 'hello', _t1);
      final taken = TurnPromptContext.decode(
        PromptContextLedger.contextOf(user1),
      )!.snapshot!;
      final legacy = PromptState.fromJson(
        taken.toJson()
          ..remove('reminders')
          ..remove('mcpTools'),
      );
      PromptContextLedger.clearForTesting();
      final first = _user('hello', _t1)
        ..['modelContext'] = TurnPromptContext(snapshot: legacy).encode();
      final stored = [_persistAndReload(first), _ai('Hi!')];

      final (_, a) = await startTurn(
        [...stored, _user('more', _t2)],
        'more',
        _t2,
      );
      expect(a.message, '[Sent: Wed 2026-11-04 14:40]\nmore');
      expect(a.system, contains(kSentStampSystemLine));
      expect(a.system, isNot(contains('MCP TOOL CATALOG')));
      final toolNames = [for (final t in a.tools) t['function']['name']];
      expect(toolNames, containsAll(names.skip(1)));
      expect(toolNames, isNot(contains(names.first)));

      // A no-op turn: the same request, byte for byte.
      PromptContextLedger.clearForTesting();
      final (_, b) = await startTurn(
        [...stored, _user('more', _t2)],
        'more',
        _t2,
      );
      _expectPrefixStable(a, b);
      expect(jsonEncode(b.messages), jsonEncode(a.messages));
    });
  });

  group('<system-reminder> frame (new chats)', () {
    test('notes and the [Sent] line are framed; next turn extends', () async {
      final user1 = _user('hello', _t1);
      final (_, first) = await startTurn([user1], 'hello', _t1);
      expect(
        first.message,
        '<system-reminder>\n[Sent: Wed 2026-11-04 14:32]\n'
        '</system-reminder>\n\nhello',
      );
      expect(first.system, contains(kSentStampSystemLineFramed));
      expect(first.system, isNot(contains(kSentStampSystemLine)));

      final stored = [_persistAndReload(user1), _ai('Hi!')];
      PromptContextLedger.clearForTesting();
      await _setIdentity(memory: 'Lives in Kiel.');
      final (_, second) = await startTurn(
        [...stored, _user('weather?', _t2)],
        'weather?',
        _t2,
      );
      _expectPrefixStable(first, second);
      expect(second.message, startsWith('<system-reminder>\n[memory updated]'));
      expect(second.message, endsWith('</system-reminder>\n\nweather?'));
    });

    test('renderUserTurnForModel without a frame is unchanged', () {
      expect(
        renderUserTurnForModel(text: 'hi', sentAt: _t1, notes: ['[x] y']),
        '[x] y\n\n[Sent: Wed 2026-11-04 14:32]\nhi',
      );
      expect(renderUserTurnForModel(text: 'hi', framed: true), 'hi');
    });
  });

  group('section notes (#93)', () {
    test('a memory change sends only the MEMORY section', () async {
      await _setIdentity(memory: 'old', soul: 'Be brief.');
      final user1 = _user('hello', _t1);
      final (_, first) = await startTurn([user1], 'hello', _t1);
      final stored = [_persistAndReload(user1), _ai('Hi!')];
      PromptContextLedger.clearForTesting();

      await _setIdentity(memory: 'new', soul: 'Be brief.');
      final (session, second) = await startTurn(
        [...stored, _user('q', _t2)],
        'q',
        _t2,
      );
      _expectPrefixStable(first, second);
      final note = session.turnContext.notes.single;
      expect(note, contains('## MEMORY'));
      expect(note, contains('new'));
      expect(note, isNot(contains('## SOUL')));
      expect(note, isNot(contains('## USER')));
    });

    test('a cleared memory sends its empty marker (retirement)', () {
      final note = ToolCallHandler.memoryUpdatedNote(
        const PromptState(identity: true, memory: ''),
        before: const PromptState(identity: true, memory: 'x'),
      );
      expect(note, contains('_(No memories saved yet.)_'));
      expect(note, isNot(contains('## SOUL')));
    });

    test('identityDataSection is the three sections joined', () {
      final s = ToolPromptBuilder.identityDataSections('a', '', 'c');
      expect(
        ToolPromptBuilder.identityDataSection('a', '', 'c'),
        '${s['SOUL']}${s['USER']}${s['MEMORY']}',
      );
      expect(s['SOUL'], '\n## SOUL\n\na\n');
    });
  });

  group('MCP tools on demand (#95)', () {
    test('loader + catalog; a load appends to tools[] and stays', () async {
      final names = registerBigServer();
      addTearDown(() => unregisterAll(names));
      final loader = names.first;

      final user1 = _user('use big', _t1);
      final (session, first) = await startTurn([user1], 'use big', _t1);
      final firstNames = [for (final t in first.tools) t['function']['name']];
      expect(firstNames, contains(loader));
      expect(firstNames, isNot(contains(names[1])));
      expect(first.system, contains('## MCP TOOL CATALOG'));
      expect(first.system, contains('- big_tool_03: does thing 3.'));
      expect(first.system, contains('(loader: $loader)'));

      final result = await handler.processAssistantResponse(
        session: session,
        content: '',
        reasoning: '',
        nativeToolCalls: [
          NativeToolCall(
            id: 'c-1',
            name: loader,
            arguments: jsonEncode({
              'tools': ['big_tool_07', 'tool_02', 'nope'],
            }),
          ),
        ],
      );
      final second = nextRequest(session, result);
      // The system prompt and the history prefix stay; tools[] only grows
      // at its end, in load order.
      expect(second.system, first.system);
      expect(
        jsonEncode(second.tools.take(first.tools.length).toList()),
        jsonEncode(first.tools),
      );
      expect(
        [
          for (final t in second.tools.skip(first.tools.length))
            t['function']['name'],
        ],
        ['big_tool_07', 'big_tool_02'],
      );
      final toolResult = second.history.lastWhere((e) => e['role'] == 'tool');
      expect(toolResult['content'], contains('Loaded: big_tool_07'));
      expect(toolResult['content'], contains('Not found: nope'));

      // Next turn after save + reload: the loaded tools are still there,
      // in the same place.
      final stored = [_persistAndReload(user1), _ai('done')];
      PromptContextLedger.clearForTesting();
      final (_, third) = await startTurn(
        [...stored, _user('again', _t2)],
        'again',
        _t2,
      );
      expect(jsonEncode(third.tools), jsonEncode(second.tools));
      expect(third.system, first.system);
    });

    test('a catalog change mid-chat is a note, not a new prompt', () async {
      final user1 = _user('hi', _t1);
      final (_, first) = await startTurn([user1], 'hi', _t1);
      expect(first.system, isNot(contains('MCP TOOL CATALOG')));
      final stored = [_persistAndReload(user1), _ai('Hi!')];
      PromptContextLedger.clearForTesting();

      final names = registerBigServer(count: 35);
      addTearDown(() => unregisterAll(names));
      final (session, second) = await startTurn(
        [...stored, _user('use big', _t2)],
        'use big',
        _t2,
      );
      expect(second.system, first.system);
      expect(
        session.turnContext.notes.any(
          (n) => n.startsWith('[mcp tools updated]'),
        ),
        isTrue,
      );
      expect(second.message, contains('## MCP TOOL CATALOG'));

      // The server goes away: a short retirement note.
      final stored2 = [
        ...stored,
        _persistAndReload(_user('use big', _t2)),
        _ai('ok'),
      ];
      unregisterAll(names);
      PromptContextLedger.clearForTesting();
      final (session3, _) = await startTurn(
        [...stored2, _user('bye', _t3)],
        'bye',
        _t3,
      );
      expect(
        session3.turnContext.notes,
        contains(mcpToolsUpdatedNote(const [])),
      );
    });

    test('small servers stay eager', () {
      final tools = [
        ClientTool(name: 's_a', description: 'a', type: ToolType.mcp),
      ];
      expect(mcpServerIsOnDemand(tools), isFalse);
      final big = [
        ClientTool(
          name: 's_b',
          description: 'x' * (kMcpOnDemandSchemaChars + 1),
          type: ToolType.mcp,
        ),
      ];
      expect(mcpServerIsOnDemand(big), isTrue);
    });

    test('catalog order does not depend on registration order', () {
      ClientTool t(String n) => mcpDeferredTool(
        ClientTool(
          name: n,
          description: '',
          type: ToolType.mcp,
          config: {kMcpCatalogLineConfigKey: 'line $n'},
        ),
        loader: 'x__load_tools',
      );
      final loader = mcpLoaderTool(
        name: 'x__load_tools',
        server: 'X',
        toolCount: 2,
      );
      final a = mcpCatalogsOf([t('x_b'), loader, t('x_a')]);
      final b = mcpCatalogsOf([t('x_a'), t('x_b'), loader]);
      expect(a, b);
      expect(a.single.lines, ['- x_a: line x_a', '- x_b: line x_b']);
      expect(mcpCatalogDescription('first\nsecond'), 'first');
      expect(mcpLoaderRequestedNames({'tools': 'a, b,a'}), ['a', 'b']);
    });

    test('the catalog round-trips the snapshot and the diff', () {
      const catalog = McpToolCatalog(
        server: 'X',
        loader: 'x__load_tools',
        lines: ['- x_a'],
      );
      const state = PromptState(identity: true, mcpTools: [catalog]);
      final back = PromptState.fromJson(state.toJson())!;
      expect(back.mcpTools, [catalog]);
      const base = PromptState(identity: true, mcpTools: []);
      final diff = state.diffFrom(base)!;
      expect(base.applyDiff(diff).mcpTools, [catalog]);
      expect(const PromptState().toJson().containsKey('mcpTools'), isFalse);
    });
  });

  group('system rebuild after compaction (#94)', () {
    Future<List<Map<String, String>>> chatWithMemoryNote() async {
      final user1 = _user('first ${'a' * 300}', _t1);
      await startTurn([user1], user1['text']!, _t1);
      final stored = [_persistAndReload(user1), _ai('answer one')];
      PromptContextLedger.clearForTesting();
      await _setIdentity(memory: 'Lives in Kiel.');
      final user2 = _user('second', _t2);
      await startTurn([...stored, user2], 'second', _t2);
      final out = [...stored, _persistAndReload(user2), _ai('answer two')];
      PromptContextLedger.clearForTesting();
      return out;
    }

    test('a new summary rebuilds the prompt from the reached state', () async {
      final chat = await chatWithMemoryNote();
      final (_, before) = await startTurn(
        [...chat, _user('third', _t3)],
        'third',
        _t3,
      );
      expect(before.system, isNot(contains('Lives in Kiel.')));

      // A summary over the first turn and the note's turn.
      final record = const CompactionRecord(
        summary: '## Primary Request and Intent\n- q',
        madeAt: 4,
        rebuildSystem: true,
      ).encode();
      final compacted = [...chat]
        ..[2] = (Map<String, String>.from(chat[2])
          ..[ChatCompaction.fieldKey] = record);
      // The tail starts at the note's message, so its note stays; a
      // summary that also covers it puts the memory into the prompt.
      final covering = [
        ...chat,
        _persistAndReload(_user('third', _t3)),
        _ai('answer three'),
      ];
      covering[4] = Map<String, String>.from(covering[4])
        ..[ChatCompaction.fieldKey] = record;

      final (_, keptNote) = await startTurn(
        [...compacted, _user('third', _t3)],
        'third',
        _t3,
      );
      expect(keptNote.system, isNot(contains('Lives in Kiel.')));

      const t4 = '2026-11-04T15:10:00.000003';
      final (_, rebuilt) = await startTurn(
        [...covering, _user('fourth', t4)],
        'fourth',
        t4,
      );
      expect(rebuilt.system, contains('Lives in Kiel.'));
      // And a no-op turn after it keeps the rebuilt prefix.
      PromptContextLedger.clearForTesting();
      final (_, again) = await startTurn(
        [...covering, _user('fourth', t4)],
        'fourth',
        t4,
      );
      _expectPrefixStable(rebuilt, again);
    });

    test('an old summary (no flag) keeps the first snapshot', () async {
      final chat = await chatWithMemoryNote();
      final covering = [
        ...chat,
        _persistAndReload(_user('third', _t3)),
        _ai('answer three'),
      ];
      covering[4] = Map<String, String>.from(covering[4])
        ..[ChatCompaction.fieldKey] = const CompactionRecord(
          summary: 'S',
          madeAt: 4,
        ).encode();
      const t4 = '2026-11-04T15:10:00.000003';
      final (_, a) = await startTurn(
        [...covering, _user('fourth', t4)],
        'fourth',
        t4,
      );
      expect(a.system, isNot(contains('Lives in Kiel.')));
      expect(
        CompactionRecord.decode(covering[4][ChatCompaction.fieldKey])!
            .rebuildSystem,
        isFalse,
      );
    });

    test('the record flag round-trips', () {
      const r = CompactionRecord(summary: 'S', madeAt: 1, rebuildSystem: true);
      expect(CompactionRecord.decode(r.encode())!.rebuildSystem, isTrue);
      expect(
        jsonDecode(const CompactionRecord(summary: 'S', madeAt: 1).encode()),
        isNot(contains('sys')),
      );
    });
  });

  group('summarize on the model that answered last (#97)', () {
    test('rules', () {
      bool use({int? cur, int? prev, int? est}) =>
          ChatCompaction.summarizeWithPrevious(
            currentModelId: 'new',
            previousModelId: 'old',
            currentWindow: cur,
            previousWindow: prev,
            estimate: est,
          );
      expect(use(cur: 100, prev: 200), isTrue);
      expect(use(cur: 100, prev: 100), isTrue);
      expect(use(cur: 200, prev: 100, est: 50), isTrue);
      expect(use(cur: 200, prev: 100, est: 150), isFalse);
      expect(use(cur: 100, prev: null), isFalse);
      expect(use(cur: null, prev: 100), isTrue);
      expect(
        ChatCompaction.summarizeWithPrevious(
          currentModelId: 'same',
          previousModelId: 'same',
          currentWindow: 1,
          previousWindow: 2,
        ),
        isFalse,
      );
    });
  });

  test('x_chuk carries the time zone, not in the prompt', () {
    final meta = xChukMetadata(
      purpose: 'chat',
      timeZone: 'Europe/Berlin',
      utcOffsetMinutes: 60,
    );
    expect(meta['tz'], 'Europe/Berlin');
    expect(meta['tz_offset_min'], 60);
    expect(xChukMetadata(purpose: 'chat').containsKey('tz'), isFalse);
  });
}
