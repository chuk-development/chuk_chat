import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/features/home/services/home_controller.dart';
import 'package:chuk_chat/features/home/services/home_store.dart';
import 'package:chuk_chat/features/tools/handlers/home_tools.dart';
import 'package:chuk_chat/features/tools/services/tool_registry.dart';

/// docs/HOME_HTML.md §8: what the model sends and what it reads back.
void main() {
  final List<int> key = List<int>.generate(32, (i) => i);
  late HomeController c;
  late MemoryHomeRemote remote;

  setUp(() {
    remote = MemoryHomeRemote();
    final Map<String, String> kv = {};
    c = HomeController(
      remote: remote,
      cipher: HomeCipher(
        seal: (j) => sealChatPayload(json: j, keyBytes: key, keyVersion: 1),
        open: (s) => openEnvelopeText(s, key),
        ready: () async => true,
      ),
      userId: () => 'u1',
      readKv: (k) async => kv[k],
      writeKv: (k, v) async => kv[k] = v,
    );
  });

  test('one op at the top level, then a list of ops as one version', () async {
    var (String out, bool err) = await executeHomeUpdate({
      'op': 'set_widget',
      'id': 'pushups',
      'title': 'Push-ups',
      'html': '<b></b>',
      'state': {'goal': 100},
    }, controller: c);
    expect(err, isFalse, reason: out);
    expect(out, contains('version 1'));
    (out, err) = await executeHomeUpdate({
      'ops': [
        {'op': 'set_widget', 'id': 'water', 'title': 'Water'},
        {'op': 'move_widget', 'id': 'water', 'index': 0},
      ],
    }, controller: c);
    expect(err, isFalse, reason: out);
    expect(out, contains('version 2'));
    expect(out, contains('water, pushups'));
  });

  test('a refused change says why and saves nothing', () async {
    final (String out, bool err) = await executeHomeUpdate({
      'op': 'set_widget',
      'id': 'x',
      'js': 'new WebSocket("wss://evil")',
    }, controller: c);
    expect(err, isTrue);
    expect(out, contains('nothing was saved'));
    expect(out, contains('WebSocket'));
    expect(remote.rows['u1'] ?? {}, isEmpty);
  });

  test('missing op, restore mixed with others', () async {
    expect((await executeHomeUpdate({}, controller: c)).$2, isTrue);
    expect(
      (await executeHomeUpdate({
        'ops': [
          {'op': 'restore', 'version': 1},
          {'op': 'remove_widget', 'id': 'a'},
        ],
      }, controller: c)).$2,
      isTrue,
    );
  });

  test('home_read: summary, one widget, page, history, restore', () async {
    await executeHomeUpdate({
      'op': 'set_widget',
      'id': 'pushups',
      'title': 'Push-ups',
      'html': '<b>first</b>',
    }, controller: c);
    await executeHomeUpdate({
      'op': 'set_widget',
      'id': 'pushups',
      'html': '<b>second</b>',
    }, controller: c);
    final Map<String, dynamic> summary = jsonDecode(
      (await executeHomeRead({}, controller: c)).$1,
    );
    expect(summary['version'], 2);
    expect(summary['sizes'], isNotNull);
    expect(summary['widgets'][0]['id'], 'pushups');
    expect(summary['widgets'][0].containsKey('html'), isFalse);

    final Map<String, dynamic> one = jsonDecode(
      (await executeHomeRead({'widget_id': 'pushups'}, controller: c)).$1,
    );
    expect(one['html'], '<b>second</b>');
    expect(
      (await executeHomeRead({'widget_id': 'nope'}, controller: c)).$2,
      isTrue,
    );
    final Map<String, dynamic> page = jsonDecode(
      (await executeHomeRead({'widget_id': '_page'}, controller: c)).$1,
    );
    expect(page['header'], isNull);

    final Map<String, dynamic> history = jsonDecode(
      (await executeHomeRead({'history': true}, controller: c)).$1,
    );
    expect((history['versions'] as List).map((v) => v['version']), [2, 1]);

    final (String out, bool err) = await executeHomeUpdate({
      'op': 'restore',
      'version': 1,
    }, controller: c);
    expect(err, isFalse, reason: out);
    expect(c.document.widget('pushups')!.html, '<b>first</b>');
  });

  test('both tools are declared in the registry', () {
    final names = builtinTools.map((t) => t.name).toSet();
    expect(names, containsAll(['home_read', 'home_update']));
    expect(toolCategoryMap.keys, containsAll(['home_read', 'home_update']));
  });
}
