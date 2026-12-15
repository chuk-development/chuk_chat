import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_reply_frames.dart';
import 'package:chuk_chat/features/agents/browser/browser_inspection.dart';
import 'package:chuk_chat/features/agents/browser/browser_presence.dart';

import '../../../support/fake_relay_controller.dart';

void main() {
  test(
    'a pick waits for its own reply and returns only structural selectors',
    () async {
      Future<String?> pick(String value) => inspectBrowserElement(
        sessionKey: 'thread',
        stream: 'view',
        x: .2,
        y: .9,
        send: (frame) async {
          expect(frame['type'], 'browser_inspect');
          expect(frame['session_key'], 'thread');
          expect(frame['inspection_stream'], 'view');
          expect(frame['x'], .2);
          expect(frame['y'], .9);
          AgentsReplyFrames.instance.add({
            'type': 'browser_inspected',
            'selection_id': 'old',
            'selector': 'html > input:nth-child(3)',
          });
          AgentsReplyFrames.instance.add({
            'type': 'browser_inspected',
            'selection_id': frame['selection_id'],
            'selector': value,
          });
        },
      );
      const css = 'html > :nth-child(2) > button:nth-child(1)';
      expect(await pick(css), css);
      expect(await pick('html > :nth-child(1)\nspoofed text'), isNull);
      expect(await pick('input[value=secret]'), isNull);
    },
  );

  test(
    'automatic preview requires the live host and a routed local navigation',
    () async {
      final sessions = <String>[];
      final relay = FakeRelayController()
        ..set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
      final presence = BrowserPresence(
        relay,
        onLocalPreview: sessions.add,
        currentThread: () => 'thread',
      );
      addTearDown(relay.dispose);
      addTearDown(presence.dispose);
      void visit(
        String url, {
        bool replay = false,
        bool failed = false,
        String? key = 'thread',
      }) {
        relay.emit(
          debugRouteAgentsRelay(
            AgentsRelayTool(
              'tool_call',
              status: 'completed',
              replay: replay,
              failed: failed,
              argumentMap: {
                'name': 'mcp__playwright__browser_navigate',
                'arguments': {'url': url},
              },
            ),
            sessionKey: key,
          ),
        );
      }

      const local = 'http://localhost:3000/index.html';
      visit(local);
      relay.emit(
        debugRouteAgentsRelay(
          AgentsRelayBrowserView(status: 'opened', vncAvailable: true),
          sessionKey: 'peer',
        ),
      );
      expect(presence.value, isFalse);
      relay.emit(
        const AgentsRelayBrowserView(status: 'opened', vncAvailable: true),
      );
      visit('https://localhost.example.com');
      visit(local, replay: true);
      visit(local, failed: true);
      visit(local, key: null);
      expect(sessions, isEmpty);
      visit(local);
      expect(sessions, ['thread']);
      relay.emit(
        const AgentsRelayRunState(
          sessionKey: 'thread',
          state: 'idle',
          browserTarget: kBrowserTargetUserBrowser,
        ),
      );
      relay.emit(
        const AgentsRelayBrowserView(status: 'opened', vncAvailable: true),
      );
      visit(local);
      expect(sessions, ['thread']);
    },
  );
}
