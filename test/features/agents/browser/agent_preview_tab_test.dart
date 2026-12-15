import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/browser/agent_preview_tab.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/browser/browser_presence.dart';

import '../../../support/fake_relay_controller.dart';

void main() {
  const thread = 'local:research:1:abc';
  const link = 'https://example.test/1';
  const image = {'action': 'open', 'tab_id': 'a', 'kind': 'image', 'url': link};
  late FakeRelayController relay;
  late BrowserPresence presence;
  late List<AgentPreviewTab> tabs;
  String? selected;

  void send(
    Map<String, dynamic> args, {
    String? owner = thread,
    Map<String, dynamic> overrides = const {},
  }) {
    final event = AgentsRelayTool.fromPayload({
      'type': 'tool',
      'name': 'preview_tab',
      'status': 'completed',
      'arguments': args,
      'ui': {'preview_tab': true},
      ...overrides,
    });
    relay.emit(debugRouteAgentsRelay(event, sessionKey: owner, runId: 'run'));
  }

  setUp(() {
    tabs = [];
    selected = thread;
    relay = FakeRelayController();
    relay.set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
    presence = BrowserPresence(
      relay,
      currentThread: () => selected,
      onPreviewTab: (owner, tab) {
        expect(owner, thread);
        tabs.add(tab);
      },
    );
  });
  tearDown(() async {
    presence.dispose();
    await relay.dispose();
  });

  test('ordered links, HTML, switch and close need no browser', () {
    send(image);
    send({...image, 'kind': 'pdf', 'tab_id': 'b', 'title': 'Paper'});
    send({...image, 'kind': 'url', 'tab_id': 'c'});
    send({
      'action': 'open',
      'tab_id': 'd',
      'kind': 'html',
      'html': '<p>Hi</p>',
    });
    send({'action': 'switch', 'tab_id': 'b'});
    send({'action': 'close', 'tab_id': 'a'});
    expect(tabs.map((t) => t.tabId), ['a', 'b', 'c', 'd', 'b', 'a']);
    expect(tabs.map((t) => t.kind), [
      'image',
      'pdf',
      'url',
      'html',
      null,
      null,
    ]);
    expect(tabs[0].url, Uri.parse(link));
    expect(tabs[1].title, 'Paper');
    expect(tabs[3].html, '<p>Hi</p>');
    expect(tabs[4].action, 'switch');
    expect(tabs[5].action, 'close');
    expect(presence.value, isFalse);
  });

  test('unpaired, unrouted, replayed and unsuccessful calls are inert', () {
    send(image, owner: 'other');
    send(image, owner: null);
    send(image, overrides: {'replay': true});
    send(image, overrides: {'status': 'error'});
    send(image, overrides: {'timed_out': true});
    send(image, overrides: {'status': 'started'});
    send(image, overrides: {'name': 'mcp__tools__preview_tab'});
    send(image, overrides: {'name': 'tool_call'});
    send(image, overrides: {'ui': null, 'result': '{"preview_tab":true}'});
    send(
      image,
      overrides: {
        'ui': {'preview_tab': 'true'},
      },
    );
    selected = null;
    send(image);
    selected = thread;
    relay.set(const AgentsRelayState(phase: AgentsRelayPhase.idle));
    send(image);
    expect(tabs, isEmpty);
  });

  test('malformed targets and mismatched payloads are refused', () {
    for (final fields in <Map<String, dynamic>>[
      {'action': 'switch'},
      {'action': 'close'},
      {'tab_id': 'other:thread'},
      {'title': 'photo\u202eexe'},
      {'url': 'file:///tmp/test.pdf'},
      {'url': 'http://127.0.0.1:8080'},
      {'url': 'https://user@example.test'},
      {'html': '<p>no</p>'},
      {'kind': 'other'},
    ]) {
      send({...image, ...fields});
    }
    send({'action': 'open', 'tab_id': 'x', 'kind': 'html', 'html': '  '});
    expect(tabs, isEmpty);
  });

  test('only a viewable Sidekick browser can be presented', () {
    const browser = {'action': 'open', 'tab_id': 'live', 'kind': 'browser'};
    send(browser);
    expect(tabs, isEmpty);
    relay.emit(
      const AgentsRelayBrowserView(status: 'opened', vncAvailable: true),
    );
    send(browser);
    expect(tabs.single.kind, 'browser');
    relay.emit(
      const AgentsRelayRunState(
        sessionKey: thread,
        state: 'running',
        browserOpen: true,
        browserTarget: kBrowserTargetUserBrowser,
        vncAvailable: true,
      ),
    );
    send(browser);
    expect(tabs, hasLength(1));
  });
}
