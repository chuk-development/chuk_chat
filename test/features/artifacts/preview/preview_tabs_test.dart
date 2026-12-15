import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_tabs.dart';

ArtifactDocument page(ArtifactType type, {int version = 1}) => ArtifactDocument(
  chatId: 'first',
  userId: 'owner',
  id: type.name,
  title: '${type.name} $version',
  type: type,
  content: 'body',
  version: version,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  test('each kind opens once and an update leaves its neighbours intact', () {
    final tabs = PreviewTabs(() {});
    for (final type in ArtifactType.values) {
      tabs.document(page(type));
    }
    final first = tabs.all.first;
    final site = tabs.site();
    tabs.refresh(page(ArtifactType.code, version: 2));
    expect(tabs.selected, site);
    expect(first.title, 'code 2');
    tabs.document(page(ArtifactType.code, version: 3));
    expect(tabs.all, hasLength(ArtifactType.values.length + 1));
    expect(tabs.selected, same(first));
    expect(first.document?.version, 3);
    expect(first.describe()['artifact_id'], 'code');
    expect(first.describe(), isNot(contains('content')));
    expect(tabs.close(first.id), isTrue);
    expect(tabs.selected, tabs.all.first);
    expect(tabs.close(site.id), isTrue);
    expect(tabs.selected, tabs.all.first);
    expect(tabs.select(site.id), isFalse);
  });

  test('a draft retains its tabs only in its own new chat', () async {
    final sessions = PreviewSessions(() {});
    final draft = sessions.forChat('');
    final request = PreviewOpen(Uri.parse('https://example.org/a.pdf'));
    final doc = draft.media(request.url, pdf: true, request: request);
    sessions.assignFirstChat('first');
    expect(sessions.lookup(''), isNull);
    expect(sessions.forChat('second').select(doc.id), isFalse);
    expect(sessions.forChat('first').selected, doc);
    sessions.forget('first');
    expect((await request.result)['ok'], isFalse);
    expect(sessions.forChat('first').all, isEmpty);
  });

  test(
    'Sidekick handles replace only that view and share one remote screen',
    () async {
      final tabs = PreviewTabs(() {});
      final user = tabs.html('<h1>Page</h1>');
      final link = PreviewOpen(Uri.parse('https://example.org'));
      tabs.site(id: 'agent:first', request: link);
      tabs.html('Revised', id: 'agent:first');
      expect((await link.result)['ok'], isFalse);
      expect(tabs.all.length, 2);
      final remote = tabs.sidekick();
      expect(tabs.sidekick(id: 'agent:screen'), same(remote));
      expect(tabs.select('agent:screen'), isTrue);
      expect(tabs.close('agent:screen'), isTrue);
      expect(tabs.select('agent:screen'), isFalse);
      expect(tabs.byId(user.id), user);
      expect(tabs.all.last.html, 'Revised');
    },
  );

  test('tool commands reach only the requested visible tab, including after switching back', () async {
    final tabs = PreviewTabs(() {});
    final a = tabs.html('Alpha');
    final b = tabs.html('Beta');
    final seen = <String>[];
    for (final tab in tabs.all) {
      addTearDown(
        PreviewActions.bindPane('first', (action, {selector, text}) async {
          seen.add(tab.id);
          return {'ok': true};
        }, visible: () => tabs.selected == tab),
      );
    }
    addTearDown(
      PreviewActions.bindTabs((chat, action, id) {
        if (chat != 'first') return null;
        if (action == 'switch_tab' && id != null) tabs.select(id);
        if (action == 'close_tab' && id != null) tabs.close(id);
        return Future.value(tabs.summary());
      }),
    );
    Future<PreviewResult> send(String action, [String? id]) =>
        PreviewActions.execute('first', {'action': action, 'tab_id': id});
    expect((await send('list_tabs'))['active_tab_id'], b.id);
    expect(
      (await PreviewActions.execute('second', {'action': 'list_tabs'}))['ok'],
      isFalse,
    );
    expect((await send('switch_tab'))['ok'], isFalse);
    await send('snapshot');
    await send('switch_tab', a.id);
    await send('snapshot');
    await send('close_tab', a.id);
    await send('snapshot');
    expect(seen, [b.id, a.id, b.id]);
    tabs.data(Uint8List(0), pdf: false, title: 'Image');
    expect((await send('snapshot'))['ok'], isFalse);
  });

  test(
    'media proposals wait for consent, return handles, and closing cancels',
    () async {
      final tabs = PreviewTabs(() {});
      addTearDown(
        PreviewActions.bindBrowser((chat, request) {
          tabs.media(
            request.url,
            pdf: request.kind == 'pdf',
            request: request,
            title: request.title,
          );
          return true;
        }),
      );
      const args = {
        'action': 'open',
        'kind': 'pdf',
        'title': 'Annual report',
        'url': 'https://example.org/download',
      };
      expect(
        (await PreviewActions.execute('first', {
          ...args,
          'kind': 'file',
        }))['ok'],
        isFalse,
      );
      final response = PreviewActions.execute('first', args);
      final item = tabs.all.single;
      expect(item.kind, PreviewKind.pdf);
      expect(item.title, 'Annual report');
      expect(item.request?.pending, isTrue);
      item.request?.finish({'ok': true});
      expect((await response)['tab_id'], item.id);
      final cancelled = PreviewActions.execute('first', args);
      tabs.close(tabs.all.last.id);
      expect((await cancelled)['ok'], isFalse);
    },
  );
}
