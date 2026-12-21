// lib/features/tools/handlers/home_tools.dart
//
// The model tools for Home (docs/HOME_HTML.md §8): `home_read` and
// `home_update`. They work from any plain chat. The controller does the
// checks and the storage; this file turns the arguments into ops and the
// result into short text for the model. A tool result reaches the model
// only up to about 5000 characters, so `home_read` without `widget_id`
// gives a summary, and one widget in full on request.

import 'dart:convert';

import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/services/home_controller.dart';
import 'package:chuk_chat/features/home/services/home_store.dart';

/// The sizes the model designs for (§5).
const Map<String, dynamic> kHomeSizes = <String, dynamic>{
  'phone':
      'page 360-430 px wide; grid 2 columns, gap 12, side margin 16; '
      'a half widget is about 160-190 px wide',
  'desktop':
      'page 600-1100 px wide (content max 1120); from 720 px on the '
      'grid has 4 columns and a full widget spans 2',
  'scroll': 'the page scrolls; it starts under the app top bar',
};

String _clip(String s, int max) =>
    s.length <= max ? s : '${s.substring(0, max)}… (${s.length} chars)';

HomeController _defaultController() => HomeController.instance;

/// `home_read`. Returns (text for the model, is error).
Future<(String, bool)> executeHomeRead(
  Map<String, dynamic> args, {
  HomeController? controller,
}) async {
  final HomeController c = controller ?? _defaultController();
  try {
    if (args['history'] == true) {
      final List<HomeVersionInfo> list = await c.history();
      return (
        jsonEncode(<String, dynamic>{
          'versions': <Map<String, dynamic>>[
            for (final HomeVersionInfo v in list) v.toJson(),
          ],
          'hint':
              'home_update with {"op":"restore","version":N} brings back '
              'the design of version N; widget states stay.',
        }),
        false,
      );
    }
    await c.refresh();
    final HomeDocument doc = c.document;
    final Object? id = args['widget_id'];
    if (id is String && id.isNotEmpty) {
      if (id == '_page') {
        return (
          jsonEncode(<String, dynamic>{
            'version': c.version,
            'css': doc.css,
            'header': doc.header,
          }),
          false,
        );
      }
      final HomeWidget? w = doc.widget(id);
      if (w == null) {
        return (
          'Home has no widget "$id". Widgets: '
              '${doc.widgets.map((HomeWidget x) => x.id).join(', ')}',
          true,
        );
      }
      return (
        jsonEncode(<String, dynamic>{'version': c.version, ...w.toJson()}),
        false,
      );
    }
    return (
      jsonEncode(<String, dynamic>{
        'version': c.version,
        'sizes': kHomeSizes,
        'page': <String, dynamic>{
          'css_chars': doc.css.length,
          'header': switch (doc.header) {
            null => 'default (greeting and date)',
            '' => 'hidden',
            final String h => _clip(h, 300),
          },
        },
        'widgets': <Map<String, dynamic>>[
          for (final HomeWidget w in doc.widgets)
            <String, dynamic>{
              'id': w.id,
              'title': w.title,
              'size': w.size.name,
              'chars': <String, int>{
                'html': w.html.length,
                'css': w.css.length,
                'js': w.js.length,
              },
              'state': _clip(jsonEncode(w.state), 300),
              if (w.source != null) 'source': w.source,
            },
        ],
        'hint':
            'home_read with widget_id gives one widget in full '
            '(widget_id "_page" gives the page css and header).',
      }),
      false,
    );
  } on HomeRemoteError catch (e) {
    return ('Home error: ${e.message}', true);
  }
}

/// `home_update`. Returns (text for the model, is error).
Future<(String, bool)> executeHomeUpdate(
  Map<String, dynamic> args, {
  HomeController? controller,
}) async {
  final HomeController c = controller ?? _defaultController();
  final List<Map<String, dynamic>> ops = <Map<String, dynamic>>[];
  final Object? list = args['ops'];
  if (list is List) {
    for (final Object? op in list) {
      if (op is! Map) {
        return ('Home error: every item of "ops" must be an object.', true);
      }
      ops.add(Map<String, dynamic>.from(op));
    }
  } else if (args['op'] is String) {
    ops.add(<String, dynamic>{
      for (final MapEntry<String, dynamic> e in args.entries)
        if (e.key != 'expected_version') e.key: e.value,
    });
  }
  if (ops.isEmpty) {
    return (
      'Home error: give "op" (one change) or "ops" (a list). Ops: '
          '${kHomeOps.join(', ')}, restore.',
      true,
    );
  }
  final Object? expected = args['expected_version'];
  try {
    final HomeWriteResult result;
    final Map<String, dynamic>? restore =
        ops.length == 1 && ops.first['op'] == 'restore' ? ops.first : null;
    if (restore != null) {
      final Object? v = restore['version'];
      if (v is! num) return ('Home error: restore needs "version".', true);
      result = await c.restore(v.toInt());
    } else {
      if (ops.any((Map<String, dynamic> o) => o['op'] == 'restore')) {
        return ('Home error: send restore alone, not with other ops.', true);
      }
      result = await c.applyOps(
        ops,
        expectedVersion: expected is num ? expected.toInt() : null,
      );
    }
    final List<String> done = <String>[
      for (final Map<String, dynamic> o in ops)
        '${o['op']}${o['id'] is String ? ' ${o['id']}' : ''}'
            '${o['version'] is num ? ' ${o['version']}' : ''}',
    ];
    return (
      'Home saved as version ${result.version} (${done.join(', ')}). '
          'Widgets now: ${result.document.widgets.map((HomeWidget w) => w.id).join(', ')}. '
          'The page updates on every device of the user.',
      false,
    );
  } on HomeValidationError catch (e) {
    return ('Home refused the change, nothing was saved: ${e.message}', true);
  } on HomeRemoteError catch (e) {
    return ('Home error: ${e.message}', true);
  }
}
