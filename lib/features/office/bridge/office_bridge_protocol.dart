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
import 'dart:typed_data';

const int kOfficeBridgeVersion = 1;

/// Largest file the page takes through `importFile` (office/app
/// `MAX_IMPORT_BYTES`). The chat keeps originals up to the same size.
const int kOfficeMaxImportBytes = 25 * 1024 * 1024;

/// Raw bytes per `importFile` part. Base64 makes about 700 KB of script
/// per call, small enough for every WebView's evaluateJavascript.
const int kOfficeImportPartBytes = 512 * 1024;

/// Largest exported file the host puts together from `saveFile` parts.
const int kOfficeMaxSaveBytes = 200 * 1024 * 1024;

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
      'documentKeys' => OfficeDocumentKeys._parse(data),
      'saveFile' => OfficeSaveFilePart._parse(data),
      'aiResult' => OfficeAiResult._parse(data),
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

/// The key set of a document the page knows (made, imported or opened
/// there). The host keeps it in its sealed index. Never logged.
class OfficeDocumentKeys extends OfficeEvent {
  const OfficeDocumentKeys({
    required this.docId,
    required this.app,
    required this.title,
    required this.keys,
  });

  final String docId;
  final OfficeApp app;
  final String title;
  final OfficeDocKeys keys;

  static OfficeDocumentKeys? _parse(Map<Object?, Object?> d) {
    final Object? docId = d['docId'];
    final OfficeApp? app = OfficeApp.tryParse(d['app']);
    final Object? title = d['title'];
    final OfficeDocKeys? keys = OfficeDocKeys.fromJson(d['keys']);
    if (docId is! String || docId.isEmpty || app == null || keys == null) {
      return null;
    }
    return OfficeDocumentKeys(
      docId: docId,
      app: app,
      title: title is String ? title : '',
      keys: keys,
    );
  }

  @override
  String toString() => 'OfficeDocumentKeys(${app.name}, <redacted>)';
}

/// One part of an exported file the page hands to the host (`saveFile`).
/// [data] is base64. Parts of one file share [transferId].
class OfficeSaveFilePart extends OfficeEvent {
  const OfficeSaveFilePart({
    required this.transferId,
    required this.name,
    required this.mime,
    required this.size,
    required this.index,
    required this.count,
    required this.data,
  });

  final String transferId;
  final String name;
  final String mime;
  final int size;
  final int index;
  final int count;
  final String data;

  static OfficeSaveFilePart? _parse(Map<Object?, Object?> d) {
    final Object? transferId = d['transferId'];
    final Object? name = d['name'];
    final Object? mime = d['mime'];
    final Object? size = d['size'];
    final Object? index = d['index'];
    final Object? count = d['count'];
    final Object? data = d['data'];
    if (transferId is! String || transferId.isEmpty) return null;
    if (name is! String || name.isEmpty || data is! String) return null;
    if (size is! int || index is! int || count is! int) return null;
    if (count < 1 || index < 0 || index >= count || size < 0) return null;
    return OfficeSaveFilePart(
      transferId: transferId,
      name: name,
      mime: mime is String && mime.isNotEmpty
          ? mime
          : 'application/octet-stream',
      size: size,
      index: index,
      count: count,
      data: data,
    );
  }

  @override
  String toString() => 'OfficeSaveFilePart(${index + 1}/$count, $size bytes)';
}

/// The page's answer to an `aiExecute` command (office/app
/// `src/bridge/ai-bridge.ts`). [result] is text for the model; [image] an
/// optional PNG data URL (render tools); [fileTransferId] names the
/// `saveFile` transfer of an export, sent before this event. Never logged:
/// [result] holds document content.
class OfficeAiResult extends OfficeEvent {
  const OfficeAiResult({
    required this.callId,
    required this.ok,
    required this.result,
    this.image,
    this.docId,
    this.app,
    this.title,
    this.fileTransferId,
  });

  final String callId;
  final bool ok;
  final String result;
  final String? image;
  final String? docId;
  final OfficeApp? app;
  final String? title;
  final String? fileTransferId;

  static OfficeAiResult? _parse(Map<Object?, Object?> d) {
    final Object? callId = d['callId'];
    final Object? ok = d['ok'];
    final Object? result = d['result'];
    if (callId is! String || callId.isEmpty || ok is! bool) return null;
    String? text(String key) {
      final Object? v = d[key];
      return v is String && v.isNotEmpty ? v : null;
    }

    final String? image = text('image');
    return OfficeAiResult(
      callId: callId,
      ok: ok,
      result: result is String ? result : '',
      // Only a PNG data URL reaches the model.
      image: image != null && image.startsWith('data:image/png;base64,')
          ? image
          : null,
      docId: text('docId'),
      app: OfficeApp.tryParse(d['app']),
      title: text('title'),
      fileTransferId: text('fileTransferId'),
    );
  }

  @override
  String toString() => 'OfficeAiResult(ok: $ok, ${result.length} chars)';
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

  /// Settings at run time: the sync server, the base URL of the WASM
  /// modules left out of the app bundle, feature switches. The page merges
  /// them into the ones it has.
  ///
  /// [linkBase] is the public origin of share links
  /// (`https://office.chuk.chat`): the page's own origin is the loopback
  /// bundle server, and a link to it would hand the keys to whatever
  /// program holds that port on the recipient's device (SEC-02).
  factory OfficeCommand.setConfig({
    String? syncUrl,
    String? assetBaseUrl,
    String? linkBase,
    Map<String, bool>? features,
    String? id,
  }) => OfficeCommand._('setConfig', <String, Object?>{
    'syncUrl': ?syncUrl,
    'assetBaseUrl': ?assetBaseUrl,
    'linkBase': ?linkBase,
    'features': ?features,
  }, id: id);

  /// One AI step in the open editor (office/app `src/bridge/ai-bridge.ts`).
  /// [op]: `create` (args: app, title, initial? {name, args}), `read`
  /// (args: range?, slide?, tools?), `edit` (args: name, args), `export`
  /// (args: format), `status`. The page answers with an `aiResult` event
  /// carrying [callId]. [args] may hold document content: never logged.
  factory OfficeCommand.aiExecute({
    required String callId,
    required String op,
    String? docId,
    Map<String, Object?> args = const <String, Object?>{},
  }) => OfficeCommand._('aiExecute', <String, Object?>{
    'callId': callId,
    'op': op,
    'docId': ?docId,
    'args': args,
  });

  /// What the host draws around the page: its own title bar and its own
  /// Back. The page may then leave out its duplicates.
  factory OfficeCommand.setChrome({
    required bool hostTitleBar,
    required bool hostBack,
    String? id,
  }) => OfficeCommand._('setChrome', <String, Object?>{
    'hostTitleBar': hostTitleBar,
    'hostBack': hostBack,
  }, id: id);

  /// One part of a file to open as a new document. Build all parts with
  /// [OfficeImportFile.toCommands].
  factory OfficeCommand.importFilePart({
    required String transferId,
    required String name,
    required String mime,
    required int index,
    required int count,
    required String data,
    String? id,
  }) => OfficeCommand._('importFile', <String, Object?>{
    'transferId': transferId,
    'name': name,
    'mime': mime,
    'index': index,
    'count': count,
    'data': data,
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

/// A file the host hands to the page to open as a new document (chat
/// attachment, a file from the system). No toString shows its content.
class OfficeImportFile {
  OfficeImportFile({required this.name, required this.bytes, String? mime})
    : mime = mime ?? officeMimeForName(name) {
    if (name.isEmpty) throw ArgumentError.value(name, 'name', 'is empty');
    if (bytes.length > kOfficeMaxImportBytes) {
      throw ArgumentError.value(bytes.length, 'bytes', 'more than 25 MB');
    }
  }

  final String name;
  final String mime;
  final Uint8List bytes;

  /// The editor that opens the file, or null when Office cannot.
  OfficeApp? get app => OfficeApp.forFileName(name);

  /// The `importFile` parts; the last one carries [resultId] so the page
  /// answers once the document is made.
  List<OfficeCommand> toCommands({
    required String transferId,
    required String resultId,
    int partBytes = kOfficeImportPartBytes,
  }) {
    final int count = bytes.isEmpty
        ? 1
        : (bytes.length + partBytes - 1) ~/ partBytes;
    return <OfficeCommand>[
      for (int i = 0; i < count; i++)
        OfficeCommand.importFilePart(
          transferId: transferId,
          name: name,
          mime: mime,
          index: i,
          count: count,
          data: base64Encode(
            Uint8List.sublistView(
              bytes,
              i * partBytes,
              (i + 1) * partBytes > bytes.length
                  ? bytes.length
                  : (i + 1) * partBytes,
            ),
          ),
          id: i == count - 1 ? resultId : null,
        ),
    ];
  }

  @override
  String toString() => 'OfficeImportFile(${bytes.length} bytes)';
}

/// File kinds the page imports as a new document (office/app
/// `IMPORT_EXTENSIONS`, without txt/html). odp is not there yet.
const Set<String> kOfficeImportExtensions = <String>{
  'docx',
  'odt',
  'md',
  'markdown',
  'xlsx',
  'ods',
  'csv',
  'pptx',
};

/// True when the page can open [fileName] through `importFile`.
bool officeCanImport(String fileName) {
  final int dot = fileName.lastIndexOf('.');
  if (dot <= 0 || dot == fileName.length - 1) return false;
  return kOfficeImportExtensions.contains(
    fileName.substring(dot + 1).toLowerCase(),
  );
}

/// The content type for an Office file name (import and save).
String officeMimeForName(String name) {
  final int dot = name.lastIndexOf('.');
  final String ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xlsx' =>
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'odt' => 'application/vnd.oasis.opendocument.text',
    'ods' => 'application/vnd.oasis.opendocument.spreadsheet',
    'odp' => 'application/vnd.oasis.opendocument.presentation',
    'csv' => 'text/csv',
    'md' => 'text/markdown',
    'pdf' => 'application/pdf',
    _ => 'application/octet-stream',
  };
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
