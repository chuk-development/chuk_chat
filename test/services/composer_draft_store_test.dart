import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/composer/composer_draft_store.dart';
import 'package:chuk_chat/features/chat/composer/composer_recall.dart';

void main() {
  final Map<String, String> kv = <String, String>{};

  setUp(() {
    kv.clear();
    ComposerDraftStore.debugCache.read = (String k) async => kv[k];
    ComposerDraftStore.debugCache.write = (String k, String v) async =>
        kv[k] = v;
    ComposerDraftStore.debugCache.delete = (String k) async => kv.remove(k);
    ComposerDraftStore.debugCache.keys = (String p) async =>
        kv.keys.where((String k) => k.startsWith(p)).toList();
  });

  tearDown(ComposerDraftStore.resetSeams);

  group('ComposerDraftStore', () {
    test('keeps a draft per chat and gives it back', () async {
      await ComposerDraftStore.save('a', 'hello a');
      await ComposerDraftStore.save('b', 'hello b');
      expect(await ComposerDraftStore.load('a'), 'hello a');
      expect(await ComposerDraftStore.load('b'), 'hello b');
      expect(await ComposerDraftStore.load('c'), isNull);
    });

    test('a new chat has its own key', () async {
      await ComposerDraftStore.save(null, 'first words');
      expect(await ComposerDraftStore.load(null), 'first words');
      expect(await ComposerDraftStore.load(''), 'first words');
      expect(await ComposerDraftStore.load('a'), isNull);
    });

    test('blank text deletes the draft', () async {
      await ComposerDraftStore.save('a', 'x');
      await ComposerDraftStore.save('a', '   ');
      expect(await ComposerDraftStore.load('a'), isNull);
      expect(kv, isEmpty);
    });

    test('a long draft is cut', () async {
      await ComposerDraftStore.save(
        'a',
        'x' * (ComposerDraftStore.maxChars + 5),
      );
      expect(
        (await ComposerDraftStore.load('a'))?.length,
        ComposerDraftStore.maxChars,
      );
    });

    test('a value that cannot be read gives null', () async {
      kv['${ComposerDraftStore.prefix}anon.a'] = 'not json';
      expect(await ComposerDraftStore.load('a'), isNull);
    });

    test('sign-out wipes the drafts of the user', () async {
      await ComposerDraftStore.save('a', 'x');
      await ComposerDraftStore.save('b', 'y');
      kv['${ComposerDraftStore.prefix}other.a'] = 'keep';
      await ComposerDraftStore.wipeUser('anon');
      expect(kv.keys, <String>['${ComposerDraftStore.prefix}other.a']);
    });
  });

  group('ComposerDraftAutosave', () {
    late List<String> log;
    ComposerDraftAutosave make() => ComposerDraftAutosave(
      delay: const Duration(milliseconds: 20),
      save: (String? c, String t) async => log.add('save $c "$t"'),
      clear: (String? c) async => log.add('clear $c'),
    );
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 80));

    setUp(() => log = <String>[]);

    test('typing is written once after a pause', () async {
      final ComposerDraftAutosave a = make()..enter('a');
      a.typed('a', 'h');
      a.typed('a', 'he');
      a.typed('a', 'hey');
      expect(log, isEmpty);
      await settle();
      expect(log, <String>['save a "hey"']);
    });

    test('nothing is written before a chat is entered', () async {
      final ComposerDraftAutosave a = make();
      a.typed('a', 'x');
      await settle();
      expect(log, isEmpty);
    });

    test('a chat switch keeps the draft of the chat left', () async {
      final ComposerDraftAutosave a = make()..enter('a');
      a.typed('a', 'half a thought');
      await a.leave('a', 'half a thought');
      // The screen clears the composer while the old chat is still set.
      a.typed('a', '');
      await settle();
      expect(log, <String>['save a "half a thought"']);
      a.enter('b');
      a.typed('b', 'other');
      await settle();
      expect(log.last, 'save b "other"');
    });

    test('text of another chat is ignored', () async {
      final ComposerDraftAutosave a = make()..enter('a');
      a.typed('b', 'not mine');
      await settle();
      expect(log, isEmpty);
    });

    test('a new chat that gets its id keeps writing', () async {
      final ComposerDraftAutosave a = make()..enter(null);
      a.typed('fresh-id', 'second message');
      await settle();
      expect(log, <String>['save fresh-id "second message"']);
    });

    test('a send clears the draft and the new-chat key', () async {
      final ComposerDraftAutosave a = make()..enter('a');
      a.typed('a', 'sending this');
      await a.sent('a');
      await settle();
      expect(log, <String>['clear a', 'clear null']);
    });

    test('flush writes a pending change at once', () async {
      final ComposerDraftAutosave a = make()..enter('a');
      a.typed('a', 'kill now');
      await a.flush();
      expect(log, <String>['save a "kill now"']);
      expect(a.hasPending, isFalse);
      await settle();
      expect(log, hasLength(1));
    });
  });

  group('ComposerRecall', () {
    test('merge keeps the draft first', () {
      expect(ComposerRecall.merge(null, 'sent'), 'sent');
      expect(ComposerRecall.merge('  ', 'sent'), 'sent');
      expect(ComposerRecall.merge('draft', 'sent'), 'draft\n\nsent');
      expect(ComposerRecall.merge('draft\n\nsent', 'sent'), 'draft\n\nsent');
    });

    test('a recalled text becomes the draft and reaches the screens', () async {
      await ComposerDraftStore.save('a', 'half');
      final Future<ComposerRecallEvent> event = ComposerRecall.events.first;
      await ComposerRecall.recall('a', ' failed text ');
      expect((await event).text, 'failed text');
      expect((await event).chatId, 'a');
      expect(await ComposerDraftStore.load('a'), 'half\n\nfailed text');
    });

    test('blank text recalls nothing', () async {
      await ComposerRecall.recall('a', '   ');
      expect(await ComposerDraftStore.load('a'), isNull);
    });
  });
}
