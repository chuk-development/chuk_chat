// lib/features/home/models/home_document.dart
//
// The Home document (docs/HOME_HTML.md §1): one HTML page per user, made of
// widgets with their own HTML, CSS, JS and a small JSON state. Pure Dart, no
// Flutter, so the store, the tools and the tests share it.
//
// Every write goes through [applyHomeOps], which checks the limits and says
// in plain words why it refuses a change. The model reads these messages.

import 'dart:convert';

/// The format number of the document JSON.
const int kHomeFormat = 1;

const int kHomeMaxWidgets = 40;
const int kHomeMaxWidgetHtml = 32 * 1024;
const int kHomeMaxWidgetCss = 16 * 1024;
const int kHomeMaxWidgetJs = 32 * 1024;
const int kHomeMaxWidgetState = 32 * 1024;
const int kHomeMaxPageCss = 32 * 1024;
const int kHomeMaxHeader = 16 * 1024;
const int kHomeMaxDocument = 256 * 1024;
const int kHomeMaxTitle = 60;

/// How many versions the server keeps (§2).
const int kHomeKeptVersions = 20;

final RegExp kHomeWidgetId = RegExp(r'^[a-z0-9_-]{1,40}$');

/// Control characters other than tab, line feed and carriage return.
final RegExp _controls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');

/// Network APIs the page cannot use (the CSP blocks them). A widget that
/// calls one is refused, so the model learns it at once.
final RegExp _network = RegExp(
  r'\b(fetch\s*\(|XMLHttpRequest|WebSocket|EventSource|sendBeacon|importScripts)',
);

/// The [HomeWidget.source] of the weather widget the app draws itself (§9).
const String kHomeWeatherSource = 'builtin:weather';

enum HomeSize { half, full }

/// A refused write: [message] says why, for the model.
class HomeValidationError implements Exception {
  const HomeValidationError(this.message);
  final String message;
  @override
  String toString() => message;
}

class HomeWidget {
  const HomeWidget({
    required this.id,
    required this.title,
    this.size = HomeSize.half,
    this.html = '',
    this.css = '',
    this.js = '',
    this.state = const <String, dynamic>{},
    this.source,
  });

  final String id;
  final String title;
  final HomeSize size;
  final String html;
  final String css;
  final String js;
  final Map<String, dynamic> state;

  /// `host:<id>` for a widget that came from the host dashboard (§7),
  /// [kHomeWeatherSource] for the built-in weather (§9).
  final String? source;

  /// The app draws it; its html, css and js here are empty.
  bool get isWeather => source == kHomeWeatherSource;

  HomeWidget copyWith({
    String? title,
    HomeSize? size,
    String? html,
    String? css,
    String? js,
    Map<String, dynamic>? state,
    String? source,
  }) => HomeWidget(
    id: id,
    title: title ?? this.title,
    size: size ?? this.size,
    html: html ?? this.html,
    css: css ?? this.css,
    js: js ?? this.js,
    state: state ?? this.state,
    source: source ?? this.source,
  );

  /// Same design: everything but [state].
  bool sameDesign(HomeWidget other) =>
      id == other.id &&
      title == other.title &&
      size == other.size &&
      isWeather == other.isWeather &&
      html == other.html &&
      css == other.css &&
      js == other.js;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'size': size.name,
    'html': html,
    'css': css,
    'js': js,
    'state': state,
    'source': source,
  };

  /// Lenient: a damaged widget from the cache or the server is dropped by
  /// the caller when this returns null.
  static HomeWidget? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? id = raw['id'];
    if (id is! String || !kHomeWidgetId.hasMatch(id)) return null;
    final Object? title = raw['title'];
    final Object? state = raw['state'];
    final Object? source = raw['source'];
    return HomeWidget(
      id: id,
      title: title is String && title.trim().isNotEmpty ? title : id,
      size: raw['size'] == 'full' ? HomeSize.full : HomeSize.half,
      html: _str(raw['html']),
      css: _str(raw['css']),
      js: _str(raw['js']),
      state: state is Map
          ? Map<String, dynamic>.from(state)
          : const <String, dynamic>{},
      source: source is String && source.isNotEmpty ? source : null,
    );
  }
}

String _str(Object? v) => v is String ? v : '';

class HomeDocument {
  const HomeDocument({
    this.css = '',
    this.header,
    this.widgets = const <HomeWidget>[],
    this.hostVersion = 0,
    this.hostSyncedAt,
  });

  static const HomeDocument empty = HomeDocument();

  final String css;

  /// Null: the default header. Empty: no header.
  final String? header;
  final List<HomeWidget> widgets;

  /// The last host dashboard version the app imported (§7).
  final int hostVersion;
  final DateTime? hostSyncedAt;

  bool get isEmpty => widgets.isEmpty && css.isEmpty && header == null;

  HomeWidget? widget(String id) {
    for (final HomeWidget w in widgets) {
      if (w.id == id) return w;
    }
    return null;
  }

  HomeDocument copyWith({
    String? css,
    String? header,
    bool resetHeader = false,
    List<HomeWidget>? widgets,
    int? hostVersion,
    DateTime? hostSyncedAt,
  }) => HomeDocument(
    css: css ?? this.css,
    header: resetHeader ? null : (header ?? this.header),
    widgets: widgets ?? this.widgets,
    hostVersion: hostVersion ?? this.hostVersion,
    hostSyncedAt: hostSyncedAt ?? this.hostSyncedAt,
  );

  /// True when [other] draws the same page apart from widget states: the
  /// app then only sends the states to the page, without a reload.
  bool sameDesign(HomeDocument other) {
    if (css != other.css ||
        header != other.header ||
        widgets.length != other.widgets.length) {
      return false;
    }
    for (int i = 0; i < widgets.length; i++) {
      if (!widgets[i].sameDesign(other.widgets[i])) return false;
    }
    return true;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'format': kHomeFormat,
    'css': css,
    'header': header,
    'widgets': <Map<String, dynamic>>[
      for (final HomeWidget w in widgets) w.toJson(),
    ],
    'host_sync': <String, dynamic>{
      'version': hostVersion,
      'at': hostSyncedAt?.toUtc().toIso8601String(),
    },
  };

  String encode() => jsonEncode(toJson());

  static HomeDocument fromJson(Object? raw) {
    if (raw is! Map) return empty;
    final List<HomeWidget> widgets = <HomeWidget>[];
    final Set<String> seen = <String>{};
    final Object? list = raw['widgets'];
    if (list is List) {
      for (final Object? item in list) {
        final HomeWidget? w = HomeWidget.fromJson(item);
        if (w != null && seen.add(w.id)) widgets.add(w);
      }
    }
    final Object? header = raw['header'];
    final Object? sync = raw['host_sync'];
    int hostVersion = 0;
    DateTime? hostAt;
    if (sync is Map) {
      final Object? v = sync['version'];
      if (v is num) hostVersion = v.toInt();
      final Object? at = sync['at'];
      if (at is String) hostAt = DateTime.tryParse(at);
    }
    return HomeDocument(
      css: _str(raw['css']),
      header: header is String ? header : null,
      widgets: widgets,
      hostVersion: hostVersion,
      hostSyncedAt: hostAt,
    );
  }

  static HomeDocument decode(String json) {
    try {
      return fromJson(jsonDecode(json));
    } catch (_) {
      return empty;
    }
  }
}

// ── validation ────────────────────────────────────────────────────────────

int _bytes(String s) => utf8.encode(s).length;

void _checkText(String what, String value, int limit) {
  if (_bytes(value) > limit) {
    throw HomeValidationError(
      '$what is ${_bytes(value)} bytes; the limit is $limit bytes. '
      'Make it shorter.',
    );
  }
  if (_controls.hasMatch(value)) {
    throw HomeValidationError('$what contains control characters.');
  }
}

void _checkJs(String what, String js) {
  _checkText(what, js, kHomeMaxWidgetJs);
  final Match? hit = _network.firstMatch(js);
  if (hit != null) {
    throw HomeValidationError(
      '$what uses "${(hit.group(0) ?? '').replaceAll(RegExp(r'\s*\($'), '')}". The '
      'Home page has no network. Keep data in the widget state, and change '
      'it with home_update when the user asks.',
    );
  }
}

/// Checks a widget state and returns it as a plain JSON map.
Map<String, dynamic> validateHomeState(String id, Object? state) {
  if (state is! Map) {
    throw HomeValidationError('The state of "$id" must be a JSON object.');
  }
  final String json;
  try {
    json = jsonEncode(state);
  } catch (_) {
    throw HomeValidationError('The state of "$id" is not plain JSON.');
  }
  if (_bytes(json) > kHomeMaxWidgetState) {
    throw HomeValidationError(
      'The state of "$id" is ${_bytes(json)} bytes; the limit is '
      '$kHomeMaxWidgetState bytes. Keep only recent entries.',
    );
  }
  return Map<String, dynamic>.from(jsonDecode(json) as Map);
}

/// Checks a whole document. Throws [HomeValidationError].
void validateHomeDocument(HomeDocument doc) {
  if (doc.widgets.length > kHomeMaxWidgets) {
    throw const HomeValidationError(
      'Home has more than $kHomeMaxWidgets widgets. Remove some first.',
    );
  }
  _checkText('The page css', doc.css, kHomeMaxPageCss);
  final String? header = doc.header;
  if (header != null) _checkText('The header', header, kHomeMaxHeader);
  final Set<String> ids = <String>{};
  for (final HomeWidget w in doc.widgets) {
    if (!kHomeWidgetId.hasMatch(w.id)) {
      throw HomeValidationError(
        'Widget id "${w.id}" is not allowed. Use 1 to 40 of a-z, 0-9, _ and -.',
      );
    }
    if (!ids.add(w.id)) {
      throw HomeValidationError('Two widgets have the id "${w.id}".');
    }
    if (w.title.trim().isEmpty || w.title.length > kHomeMaxTitle) {
      throw HomeValidationError(
        'The title of "${w.id}" must be 1 to $kHomeMaxTitle characters.',
      );
    }
    _checkText('The html of "${w.id}"', w.html, kHomeMaxWidgetHtml);
    _checkText('The css of "${w.id}"', w.css, kHomeMaxWidgetCss);
    _checkJs('The js of "${w.id}"', w.js);
    validateHomeState(w.id, w.state);
  }
  final int size = _bytes(doc.encode());
  if (size > kHomeMaxDocument) {
    throw HomeValidationError(
      'Home would be $size bytes; the limit is $kHomeMaxDocument bytes.',
    );
  }
}

// ── ops ───────────────────────────────────────────────────────────────────

/// The ops `home_update` accepts (§8). `restore` is handled by the
/// controller, because it needs an old version.
const Set<String> kHomeOps = <String>{
  'set_widget',
  'remove_widget',
  'move_widget',
  'set_state',
  'set_page',
};

String _requireId(Map<String, dynamic> op) {
  final Object? id = op['id'];
  if (id is! String || id.isEmpty) {
    throw HomeValidationError('${op['op']} needs "id".');
  }
  return id;
}

HomeSize? _size(Object? v) => switch (v) {
  'half' => HomeSize.half,
  'full' => HomeSize.full,
  null => null,
  _ => throw HomeValidationError('size must be "half" or "full", not "$v".'),
};

String? _optString(Map<String, dynamic> op, String key) {
  if (!op.containsKey(key) || op[key] == null) return null;
  final Object? v = op[key];
  if (v is! String) throw HomeValidationError('"$key" must be a string.');
  return v;
}

/// `set_widget` with `builtin: "weather"`, or on a widget that already is
/// one: the app draws it, so the op gives only a place, a size and a title.
HomeWidget _setWeather(String id, HomeWidget? old, Map<String, dynamic> op) {
  if (op['builtin'] != null && op['builtin'] != 'weather') {
    throw HomeValidationError(
      'There is no built-in "${op['builtin']}". The only one is "weather".',
    );
  }
  for (final String key in const <String>['html', 'css', 'js', 'state']) {
    if (op[key] == null) continue;
    throw HomeValidationError(
      'The built-in weather widget takes no "$key": the app draws it and '
      'loads the data. Give location, size and title. For your own design '
      'use another widget id; set_page css can style this one.',
    );
  }
  final String place = (_optString(op, 'location') ?? '').trim();
  final HomeWidget? was = old != null && old.isWeather ? old : null;
  if (place.isEmpty && was == null) {
    throw const HomeValidationError(
      'The weather widget needs "location", for example "Kiel, Germany".',
    );
  }
  if (place.length > 120) {
    throw const HomeValidationError('"location" is too long.');
  }
  final String? title = _optString(op, 'title');
  final HomeSize? size = _size(op['size']);
  final Map<String, dynamic> state = <String, dynamic>{
    ...?was?.state,
    if (place.isNotEmpty) 'location': place,
  };
  if (was != null) return was.copyWith(title: title, size: size, state: state);
  return HomeWidget(
    id: id,
    title: title == null || title.trim().isEmpty
        ? (place.length > kHomeMaxTitle
              ? place.substring(0, kHomeMaxTitle)
              : place)
        : title,
    size: size ?? old?.size ?? HomeSize.half,
    state: state,
    source: kHomeWeatherSource,
  );
}

/// Applies one op. Throws [HomeValidationError] with a reason for the model.
HomeDocument applyHomeOp(HomeDocument doc, Map<String, dynamic> op) {
  final Object? kind = op['op'];
  switch (kind) {
    case 'set_widget':
      final String id = _requireId(op);
      if (!kHomeWidgetId.hasMatch(id)) {
        throw HomeValidationError(
          'Widget id "$id" is not allowed. Use 1 to 40 of a-z, 0-9, _ and -.',
        );
      }
      final HomeWidget? old = doc.widget(id);
      final bool weather =
          op['builtin'] != null || (old != null && old.isWeather);
      final String? title = _optString(op, 'title');
      final HomeSize? size = _size(op['size']);
      final Map<String, dynamic>? state = op.containsKey('state')
          ? validateHomeState(id, op['state'])
          : null;
      final HomeWidget next = weather
          ? _setWeather(id, old, op)
          : old == null
          ? HomeWidget(
              id: id,
              title: (title == null || title.trim().isEmpty) ? id : title,
              size: size ?? HomeSize.half,
              html: _optString(op, 'html') ?? '',
              css: _optString(op, 'css') ?? '',
              js: _optString(op, 'js') ?? '',
              state: state ?? const <String, dynamic>{},
            )
          : old.copyWith(
              title: title,
              size: size,
              html: _optString(op, 'html'),
              css: _optString(op, 'css'),
              js: _optString(op, 'js'),
              state: state,
            );
      final List<HomeWidget> widgets = List<HomeWidget>.of(doc.widgets);
      if (old == null) {
        final Object? index = op['index'];
        final int at = index is num
            ? index.toInt().clamp(0, widgets.length)
            : widgets.length;
        widgets.insert(at, next);
      } else {
        widgets[widgets.indexOf(old)] = next;
      }
      return doc.copyWith(widgets: widgets);
    case 'remove_widget':
      final String id = _requireId(op);
      if (doc.widget(id) == null) {
        throw HomeValidationError('There is no widget "$id".');
      }
      return doc.copyWith(
        widgets: doc.widgets.where((HomeWidget w) => w.id != id).toList(),
      );
    case 'move_widget':
      final String id = _requireId(op);
      final HomeWidget? w = doc.widget(id);
      if (w == null) throw HomeValidationError('There is no widget "$id".');
      final Object? index = op['index'];
      if (index is! num) throw const HomeValidationError('move needs "index".');
      final List<HomeWidget> widgets = List<HomeWidget>.of(doc.widgets)
        ..remove(w);
      widgets.insert(index.toInt().clamp(0, widgets.length), w);
      return doc.copyWith(widgets: widgets);
    case 'set_state':
      final String id = _requireId(op);
      final HomeWidget? w = doc.widget(id);
      if (w == null) throw HomeValidationError('There is no widget "$id".');
      final Map<String, dynamic> patch = validateHomeState(id, op['state']);
      final Map<String, dynamic> state = op['merge'] == true
          ? <String, dynamic>{...w.state, ...patch}
          : patch;
      return doc.copyWith(
        widgets: <HomeWidget>[
          for (final HomeWidget x in doc.widgets)
            x.id == id ? x.copyWith(state: validateHomeState(id, state)) : x,
        ],
      );
    case 'set_page':
      final bool resetHeader =
          op['reset_header'] == true ||
          (op.containsKey('header') && op['header'] == null);
      return doc.copyWith(
        css: _optString(op, 'css'),
        header: resetHeader ? null : _optString(op, 'header'),
        resetHeader: resetHeader,
      );
  }
  throw HomeValidationError(
    'Unknown op "$kind". Use one of: ${kHomeOps.join(', ')}, restore.',
  );
}

/// Applies [ops] in order and checks the result. Throws
/// [HomeValidationError]; then nothing is stored.
HomeDocument applyHomeOps(HomeDocument doc, List<Map<String, dynamic>> ops) {
  HomeDocument next = doc;
  for (final Map<String, dynamic> op in ops) {
    next = applyHomeOp(next, op);
  }
  validateHomeDocument(next);
  return next;
}

/// The design of [old] with the states of [current] (§2: an undo never
/// loses tracker data).
HomeDocument restoreHomeDesign(HomeDocument current, HomeDocument old) {
  return HomeDocument(
    css: old.css,
    header: old.header,
    widgets: <HomeWidget>[
      for (final HomeWidget w in old.widgets)
        switch (current.widget(w.id)) {
          final HomeWidget now => w.copyWith(state: now.state),
          null => w,
        },
    ],
    hostVersion: current.hostVersion,
    hostSyncedAt: current.hostSyncedAt,
  );
}
