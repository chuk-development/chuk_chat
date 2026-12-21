import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/home/render/home_channel.dart';

/// docs/HOME_HTML.md §4: the one narrow line between the page and the app.
void main() {
  late List<Map<String, dynamic>> got;
  late HomeChannel channel;

  setUp(() {
    got = [];
    channel = HomeChannel(
      page: () => '<p>page</p>',
      onMessage: got.add,
      pollWait: const Duration(milliseconds: 50),
      keep: 4,
    );
  });

  test('state and ask messages pass, everything else is dropped', () {
    expect(
      channel.receive(
        jsonEncode({
          't': 'state',
          'id': 'pushups',
          'state': {'n': 1},
        }),
      ),
      isTrue,
    );
    expect(channel.receive(jsonEncode({'t': 'ask', 'prompt': 'hi'})), isTrue);
    expect(channel.receive('not json'), isFalse);
    expect(channel.receive(jsonEncode({'t': 'navigate', 'url': 'x'})), isFalse);
    expect(channel.receive(jsonEncode({'t': 'state', 'id': 'a'})), isFalse);
    expect(channel.receive(jsonEncode({'t': 'ask', 'prompt': '  '})), isFalse);
    expect(channel.receive('x' * (kHomeMessageLimit + 1)), isFalse);
    expect(got, [
      {
        't': 'state',
        'id': 'pushups',
        'state': {'n': 1},
      },
      {'t': 'ask', 'prompt': 'hi'},
    ]);
  });

  test('events: long poll wakes on a push', () async {
    final Future<List<Map<String, dynamic>>> waiting = channel.events(0);
    channel.pushStates({
      'a': {'n': 2},
    });
    final List<Map<String, dynamic>> events = await waiting;
    expect(events.single['t'], 'state');
    expect(events.single['seq'], 1);
    expect(await channel.events(1), isEmpty, reason: 'times out empty');
  });

  test('a wrapper that fell behind gets one swap', () async {
    for (int i = 0; i < 10; i++) {
      channel.pushStates({
        'a': {'n': i},
      });
    }
    final List<Map<String, dynamic>> events = await channel.events(0);
    expect(events.single['t'], 'swap');
  });

  test('swap drops older events', () async {
    channel.pushStates({
      'a': {'n': 1},
    });
    channel.swap();
    final List<Map<String, dynamic>> events = await channel.events(1);
    expect(events.map((e) => e['t']), ['swap']);
  });

  test('closed channel answers nothing', () async {
    channel.close();
    expect(await channel.events(0), isEmpty);
    expect(channel.receive(jsonEncode({'t': 'ask', 'prompt': 'x'})), isFalse);
  });
}
