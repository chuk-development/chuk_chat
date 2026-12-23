// lib/features/office/bridge/office_bridge_protocol.dart
//
// The Dart side of the Chuk Office bridge, version 1. The web side is
// office/app/src/bridge/protocol.ts; the table is in office/app/README.md
// ("Bridge protocol"). Keep the two in step.
//
// Web -> host (events):   { v: 1, type: 'event', name, data }
// Host -> web (commands): { v: 1, type: 'command', id?, name, data }
// Web -> host (replies):  { v: 1, type: 'result', id, ok, error? }
//
// Document keys travel only inside an `openDocument` command. No toString in
// this file prints a key or a share link: a stray debugPrint must not leak
// them.

import 'dart:convert';

const int kOfficeBridgeVersion = 1;

/// The three editors of Chuk Office.
enum OfficeApp {
  docs,
  sheets,
  slides;

  static OfficeApp? tryParse(Object? value) {
    for (final OfficeApp app in OfficeApp.values) {
      if (app.name == value) return app;
    }
    return null;
  }

  /// The editor for a file name, or null when Office cannot open the kind.
  static OfficeApp? forFileName(String name) {
    final String lower = name.toLowerCase();
    final int dot = lower.lastIndexOf('.');
    if (dot < 0) return null;
    return switch (lower.substring(dot + 1)) {
      'docx' || 'odt' || 'doc' || 'rtf' || 'md' => OfficeApp.docs,
      'xlsx' || 'ods' || 'xls' || 'csv' => OfficeApp.sheets,
      'pptx' || 'odp' || 'ppt' => OfficeApp.slides,
      _ => null,
    };
  }
}

/// The key set of one document (office/ARCHITECTURE.md, "Sync").
/// Strings as the web side expects them.
class OfficeDocKeys {
  const OfficeDocKeys({
    required this.docKey,
    required this.verifyKey,
    this.signKey,
  });

  final String docKey;
  final String verifyKey;

  /// Missing for view-only documents.
  final String? signKey;

  bool get canWrite => signKey != null;

  Map<String, Object?> toJson() => <String, Object?>{
    'docKey': docKey,
    if (signKey != null) 'signKey': signKey,
    'verifyKey': verifyKey,
  };

  static OfficeDocKeys? fromJson(Object? json) {
    if (json is! Map) return null;
    final Object? docKey = json['docKey'];
    final Object? verifyKey = json['verifyKey'];
    final Object? signKey = json['signKey'];
    if (docKey is! String || docKey.isEmpty) return null;
    if (verifyKey is! String || verifyKey.isEmpty) return null;
    if (signKey != null && signKey is! String) return null;
    return OfficeDocKeys(
      docKey: docKey,
      verifyKey: verifyKey,
      signKey: signKey as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is OfficeDocKeys &&
      other.docKey == docKey &&
      other.verifyKey == verifyKey &&
      other.signKey == signKey;

  @override
  int get hashCode => Object.hash(docKey, verifyKey, signKey);

  @override
  String toString() => 'OfficeDocKeys(<redacted>, canWrite: $canWrite)';
}

// ─── Events (web -> host) ────────────────────────────────────────────────

/// Something the web app reports. [parse] turns a raw message into one.
sealed class OfficeEvent {
  const OfficeEvent();

  /// Parses a message from the page: a JSON string (JavaScript channel) or
  /// a decoded map (flutter_inappwebview handler). Anything that is not a
  /// valid version-1 event or result gives null.
  static OfficeEvent? parse(Object? raw) {
    Object? message = raw;
    if (message is String) {
      try {
        message = jsonDecode(message);
      } on FormatException {
        return null;
      }
    }
    if (message is! Map) return null;
    if (message['v'] != kOfficeBridgeVersion) return null;
    final Object? type = message['type'];
    if (type == 'result') return OfficeResult._parse(message);
    if (type != 'event') return null;
    final Object? data = message['data'];
    if (data is! Map) return null;
    return switch (message['name']) {
      'ready' => OfficeReady._parse(data),
      'title' => OfficeTitleChanged._parse(data),
      'dirty' => OfficeDirtyChanged._parse(data),
      'shareRequested' => OfficeShareRequested._parse(data),
      'route' => OfficeRouteChanged._parse(data),
      'theme' => OfficeThemeChanged._parse(data),
      _ => null,
    };
  }
}

/// The app is loaded and accepts commands.
class OfficeReady extends OfficeEvent {
  const OfficeReady({required this.version, required this.route});

  final int version;
  final String route;

  static OfficeReady? _parse(Map<Object?, Object?> d) {
    final Object? version = d['version'];
    final Object? route = d['route'];
    if (version is! int || d['app'] != 'chuk-office') return null;
    return OfficeReady(version: version, route: route is String ? route : '/');
  }
}

/// A document was opened or renamed.
class OfficeTitleChanged extends OfficeEvent {
  const OfficeTitleChanged({
    required this.docId,
    required this.title,
    required this.app,
  });

  final String docId;
  final String title;
  final OfficeApp? app;

  static OfficeTitleChanged? _parse(Map<Object?, Object?> d) {
    final Object? docId = d['docId'];
    final Object? title = d['title'];
    if (docId is! String || title is! String) return null;
    return OfficeTitleChanged(
      docId: docId,
      title: title,
      app: OfficeApp.tryParse(d['app']),
    );
  }

  @override
  String toString() => 'OfficeTitleChanged(${title.length} chars)';
}

/// Unsynced local changes exist (true) or all is saved (false).
class OfficeDirtyChanged extends OfficeEvent {
  const OfficeDirtyChanged({required this.docId, required this.dirty});

  final String docId;
  final bool dirty;

  static OfficeDirtyChanged? _parse(Map<Object?, Object?> d) {
    final Object? docId = d['docId'];
    final Object? dirty = d['dirty'];
    if (docId is! String || dirty is! bool) return null;
    return OfficeDirtyChanged(docId: docId, dirty: dirty);
  }
}

/// The user pressed "Teilen". [url] may hold a share link with its key in
/// the fragment: never log it, never store it.
class OfficeShareRequested extends OfficeEvent {
  const OfficeShareRequested({
    required this.docId,
    required this.title,
    this.url,
  });

  final String docId;
  final String title;
  final String? url;

  static OfficeShareRequested? _parse(Map<Object?, Object?> d) {
    final Object? docId = d['docId'];
    final Object? title = d['title'];
    final Object? url = d['url'];
    if (docId is! String || title is! String) return null;
    return OfficeShareRequested(
      docId: docId,
      title: title,
      url: url is String && url.isNotEmpty ? url : null,
    );
  }

  @override
  String toString() =>
      'OfficeShareRequested(hasUrl: ${url != null}, <redacted>)';
}

/// The page changed its route. [docId] is null on every non-editor page.
class OfficeRouteChanged extends OfficeEvent {
  const OfficeRouteChanged({required this.path, this.docId});

  final String path;
  final String? docId;

  /// True on the start page: Back closes the screen from here.
  bool get isHome => path == '/' || path.isEmpty;

  static OfficeRouteChanged? _parse(Map<Object?, Object?> d) {
    final Object? path = d['path'];
    final Object? docId = d['docId'];
    if (path is! String) return null;
    return OfficeRouteChanged(
      path: path,
      docId: docId is String ? docId : null,
    );
  }
}

/// The theme in effect after a change.
class OfficeThemeChanged extends OfficeEvent {
  const OfficeThemeChanged({required this.theme, required this.dark});

  final String theme;
  final bool dark;

  static OfficeThemeChanged? _parse(Map<Object?, Object?> d) {
    final Object? theme = d['theme'];
    final Object? dark = d['dark'];
    if (theme is! String || dark is! bool) return null;
    return OfficeThemeChanged(theme: theme, dark: dark);
  }
}

/// The answer to a command that carried an id.
class OfficeResult extends OfficeEvent {
  const OfficeResult({required this.id, required this.ok, this.error});

  final String id;
  final bool ok;
  final String? error;

  static OfficeResult? _parse(Map<Object?, Object?> m) {
    final Object? id = m['id'];
    final Object? ok = m['ok'];
    final Object? error = m['error'];
    if (id is! String || ok is! bool) return null;
    return OfficeResult(id: id, ok: ok, error: error is String ? error : null);
  }
}

// ─── Commands (host -> web) ──────────────────────────────────────────────

/// A command for the page. Build one with the named constructors.
class OfficeCommand {
  const OfficeCommand._(this.name, this.data, {this.id});

  /// Opens a document with its keys. The keys never go into a URL.
  factory OfficeCommand.openDocument({
    required String docId,
    required OfficeApp app,
    required OfficeDocKeys keys,
    String? title,
    String? id,
  }) => OfficeCommand._('openDocument', <String, Object?>{
    'docId': docId,
    'app': app.name,
    'title': ?title,
    'keys': keys.toJson(),
  }, id: id);

  /// [theme] is a web theme id ('light', 'dark', 'kontrast', ...) or
  /// 'system'.
  factory OfficeCommand.setTheme({
    required String theme,
    bool? darkPaper,
    String? id,
  }) => OfficeCommand._('setTheme', <String, Object?>{
    'theme': theme,
    'darkPaper': ?darkPaper,
  }, id: id);

  factory OfficeCommand.setUser({
    required String userId,
    required String name,
    String? color,
    String? id,
  }) => OfficeCommand._('setUser', <String, Object?>{
    'id': userId,
    'name': name,
    'color': ?color,
  }, id: id);

  /// The access token of the signed-in Chuk account, for the AI provider
  /// "chuk" in the page (kept in memory there). Null = signed out. Never log
  /// it.
  factory OfficeCommand.setAccessToken(String? token, {String? id}) =>
      OfficeCommand._('setAccessToken', <String, Object?>{
        'token': token,
      }, id: id);

  /// [path] must start with '/'.
  factory OfficeCommand.navigate(String path, {String? id}) {
    if (!path.startsWith('/')) {
      throw ArgumentError.value(path, 'path', 'must start with /');
    }
    return OfficeCommand._('navigate', <String, Object?>{'path': path}, id: id);
  }

  final String name;
  final Map<String, Object?> data;
  final String? id;

  Map<String, Object?> toJson() => <String, Object?>{
    'v': kOfficeBridgeVersion,
    'type': 'command',
    if (id != null) 'id': id,
    'name': name,
    'data': data,
  };

  String toJsonString() => jsonEncode(toJson());

  /// JavaScript that hands this command to the page bridge
  /// (`window.chukOffice.receive`). The JSON goes in as one string literal,
  /// so no part of it is ever read as code. Without a bridge it is a no-op.
  String toReceiveScript() {
    final String literal = jsonEncode(toJsonString());
    return '(function(){var b=window.chukOffice;'
        'if(b&&typeof b.receive==="function"){b.receive($literal);'
        'return true;}return false;})()';
  }

  @override
  String toString() => 'OfficeCommand($name)';
}

/// JavaScript that reports whether the page bridge is up, as a JSON string:
/// `{"version":1,"route":"/"}` or `null`. Used when the `ready` event was
/// sent before the host listened.
const String kOfficeProbeScript =
    '(function(){var b=window.chukOffice;'
    'return JSON.stringify(b?{version:b.version,route:location.pathname}:null);'
    '})()';

/// Reads the answer of [kOfficeProbeScript]. The WebViews hand it back as a
/// string, sometimes JSON-quoted once more.
OfficeReady? parseOfficeProbe(Object? result) {
  Object? value = result;
  for (int i = 0; i < 2 && value is String; i++) {
    try {
      value = jsonDecode(value);
    } on FormatException {
      return null;
    }
  }
  if (value is! Map) return null;
  final Object? version = value['version'];
  final Object? route = value['route'];
  if (version is! int) return null;
  return OfficeReady(version: version, route: route is String ? route : '/');
}
