import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/connectors/mcp/mcp_client.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_tool_bridge.dart';
import 'package:chuk_chat/features/tools/models/client_tool.dart';
import 'package:chuk_chat/features/tools/services/tool_concurrency.dart';

void main() {
  group('parallelRunFrom', () {
    List<int> run(
      List<bool> safe, {
      int start = 0,
      Set<int> skip = const <int>{},
      int max = kMaxParallelToolCalls,
    }) => parallelRunFrom(
      start: start,
      length: safe.length,
      isSafe: (i) => safe[i],
      isStartable: (i) => !skip.contains(i),
      max: max,
    );

    test('starts every read-only call of a read-only round', () {
      expect(run([true, true, true, true, true]), [0, 1, 2, 3, 4]);
    });

    test('a write is a barrier: the run stops in front of it', () {
      expect(run([true, true, false, true]), [0, 1]);
      // After the write, the loop reaches call 3 and starts a new run.
      expect(run([true, true, false, true], start: 3), [3]);
    });

    test('a write runs alone', () {
      expect(run([false, true, true]), isEmpty);
    });

    test('calls that do not run are skipped, not a barrier', () {
      expect(run([true, true, true], skip: {1}), [0, 2]);
      expect(run([true, true], skip: {0}), isEmpty);
    });

    test('at most max calls at once', () {
      final safe = List<bool>.filled(14, true);
      expect(run(safe), List<int>.generate(10, (i) => i));
      expect(run(safe, start: 10), [10, 11, 12, 13]);
      expect(run(safe, max: 3), [0, 1, 2]);
    });

    test('out of range start', () {
      expect(run([true], start: 1), isEmpty);
      expect(run([true], start: -1), isEmpty);
    });
  });

  group('MCP readOnlyHint', () {
    test('readOnlyHint true and no destructiveHint is read-only', () {
      expect(
        mcpToolIsReadOnly({
          'name': 'search',
          'annotations': {'readOnlyHint': true},
        }),
        isTrue,
      );
    });

    test('destructiveHint wins, and no annotation means it writes', () {
      expect(
        mcpToolIsReadOnly({
          'annotations': {'readOnlyHint': true, 'destructiveHint': true},
        }),
        isFalse,
      );
      expect(mcpToolIsReadOnly({'name': 'x'}), isFalse);
      expect(
        mcpToolIsReadOnly({
          'annotations': {'readOnlyHint': 'true'},
        }),
        isFalse,
      );
    });

    test('the flag survives a stored mirror row', () {
      final tool = McpTool.fromJson({
        'name': 'list_items',
        'description': 'd',
        'inputSchema': <String, dynamic>{},
        'annotations': {'readOnlyHint': true},
      });
      expect(tool.readOnly, isTrue);
      expect(McpTool.fromJson(tool.toJson()).readOnly, isTrue);
    });

    test('isMcpReadOnlyTool reads the bridge config, never browser tools', () {
      ClientTool tool(String name, {bool readOnly = true}) => ClientTool(
        name: name,
        description: '',
        type: ToolType.mcp,
        config: {if (readOnly) kMcpReadOnlyConfigKey: 'true'},
      );
      expect(isMcpReadOnlyTool(tool('srv__search')), isTrue);
      expect(isMcpReadOnlyTool(tool('srv__save', readOnly: false)), isFalse);
      expect(isMcpReadOnlyTool(tool('browser_snapshot')), isFalse);
      expect(isMcpReadOnlyTool(tool('pw__browser_snapshot')), isFalse);
      expect(
        isMcpReadOnlyTool(
          ClientTool(
            name: 'web_search',
            description: '',
            config: {kMcpReadOnlyConfigKey: 'true'},
          ),
        ),
        isFalse,
      );
    });
  });
}
