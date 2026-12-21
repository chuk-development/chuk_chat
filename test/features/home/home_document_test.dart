import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/home/models/home_document.dart';

/// docs/HOME_HTML.md §1, §2, §8: the ops the model sends and the limits.
void main() {
  HomeDocument withTracker() => applyHomeOps(HomeDocument.empty, [
    {
      'op': 'set_widget',
      'id': 'pushups',
      'title': 'Push-ups',
      'html': '<b></b>',
      'state': {'goal': 100, 'entries': []},
    },
  ]);

  group('ops', () {
    test('set_widget adds, then changes only the given fields', () {
      HomeDocument doc = withTracker();
      expect(doc.widgets.single.size, HomeSize.half);
      doc = applyHomeOps(doc, [
        {'op': 'set_widget', 'id': 'pushups', 'css': 'b{color:red}'},
      ]);
      final HomeWidget w = doc.widget('pushups')!;
      expect(w.css, 'b{color:red}');
      expect(w.html, '<b></b>', reason: 'html was not given, so it stays');
      expect(w.state['goal'], 100);
    });

    test('set_widget with index inserts at that place', () {
      HomeDocument doc = withTracker();
      doc = applyHomeOps(doc, [
        {'op': 'set_widget', 'id': 'water', 'title': 'Water', 'index': 0},
      ]);
      expect(doc.widgets.map((w) => w.id), ['water', 'pushups']);
    });

    test('move, remove and set_state with merge', () {
      HomeDocument doc = applyHomeOps(withTracker(), [
        {'op': 'set_widget', 'id': 'a', 'title': 'A'},
        {'op': 'move_widget', 'id': 'a', 'index': 0},
        {
          'op': 'set_state',
          'id': 'pushups',
          'state': {'goal': 50},
          'merge': true,
        },
      ]);
      expect(doc.widgets.map((w) => w.id), ['a', 'pushups']);
      expect(doc.widget('pushups')!.state, {'goal': 50, 'entries': []});
      doc = applyHomeOps(doc, [
        {'op': 'remove_widget', 'id': 'a'},
      ]);
      expect(doc.widgets.map((w) => w.id), ['pushups']);
    });

    test('set_page sets css and header; reset_header brings the default', () {
      HomeDocument doc = applyHomeOps(HomeDocument.empty, [
        {'op': 'set_page', 'css': 'body{}', 'header': '<h1>Hi</h1>'},
      ]);
      expect(doc.header, '<h1>Hi</h1>');
      doc = applyHomeOps(doc, [
        {'op': 'set_page', 'header': ''},
      ]);
      expect(doc.header, '');
      doc = applyHomeOps(doc, [
        {'op': 'set_page', 'reset_header': true},
      ]);
      expect(doc.header, isNull);
      expect(doc.css, 'body{}');
    });

    test('a refused op stores nothing and says why', () {
      final HomeDocument doc = withTracker();
      expect(
        () => applyHomeOps(doc, [
          {'op': 'set_widget', 'id': 'x', 'title': 'X'},
          {'op': 'remove_widget', 'id': 'nope'},
        ]),
        throwsA(
          isA<HomeValidationError>().having(
            (e) => e.message,
            'message',
            contains('nope'),
          ),
        ),
      );
      expect(doc.widgets, hasLength(1));
    });

    test('unknown op lists the allowed ones', () {
      expect(
        () => applyHomeOps(HomeDocument.empty, [
          {'op': 'explode'},
        ]),
        throwsA(
          isA<HomeValidationError>().having(
            (e) => e.message,
            'message',
            contains('set_widget'),
          ),
        ),
      );
    });
  });

  group('limits', () {
    test('bad id, network JS, control characters, big state', () {
      expect(
        () => applyHomeOps(HomeDocument.empty, [
          {'op': 'set_widget', 'id': 'Bad Id', 'title': 'x'},
        ]),
        throwsA(isA<HomeValidationError>()),
      );
      expect(
        () => applyHomeOps(HomeDocument.empty, [
          {'op': 'set_widget', 'id': 'a', 'js': 'fetch("https://x")'},
        ]),
        throwsA(
          isA<HomeValidationError>().having(
            (e) => e.message,
            'message',
            contains('no network'),
          ),
        ),
      );
      expect(
        () => applyHomeOps(HomeDocument.empty, [
          {'op': 'set_widget', 'id': 'a', 'html': 'a\u0000b'},
        ]),
        throwsA(isA<HomeValidationError>()),
      );
      expect(
        () => applyHomeOps(HomeDocument.empty, [
          {
            'op': 'set_widget',
            'id': 'a',
            'state': {'x': 'y' * (kHomeMaxWidgetState + 1)},
          },
        ]),
        throwsA(isA<HomeValidationError>()),
      );
    });

    test('at most 40 widgets', () {
      final List<Map<String, dynamic>> ops = [
        for (int i = 0; i <= kHomeMaxWidgets; i++)
          {'op': 'set_widget', 'id': 'w$i', 'title': 'W'},
      ];
      expect(
        () => applyHomeOps(HomeDocument.empty, ops),
        throwsA(isA<HomeValidationError>()),
      );
    });
  });

  test('restore takes the old design and keeps the current states', () {
    final HomeDocument old = withTracker();
    final HomeDocument current = applyHomeOps(old, [
      {'op': 'set_widget', 'id': 'pushups', 'html': '<i>new</i>'},
      {
        'op': 'set_state',
        'id': 'pushups',
        'state': {
          'goal': 100,
          'entries': [
            {'at': '2026-12-21T08:00:00Z', 'value': 10},
          ],
        },
      },
    ]);
    final HomeDocument back = restoreHomeDesign(current, old);
    expect(back.widget('pushups')!.html, '<b></b>');
    expect(back.widget('pushups')!.state['entries'], hasLength(1));
  });

  test('json round trip and sameDesign', () {
    final HomeDocument doc = withTracker();
    final HomeDocument again = HomeDocument.decode(doc.encode());
    expect(jsonEncode(again.toJson()), jsonEncode(doc.toJson()));
    expect(doc.sameDesign(again), isTrue);
    final HomeDocument tapped = applyHomeOps(doc, [
      {
        'op': 'set_state',
        'id': 'pushups',
        'state': {'goal': 1},
      },
    ]);
    expect(doc.sameDesign(tapped), isTrue, reason: 'state is not design');
    expect(HomeDocument.decode('not json').isEmpty, isTrue);
  });
}
