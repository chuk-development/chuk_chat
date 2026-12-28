// lib/features/office/services/office_host_controller.dart
//
// The host half of the Office bridge: what the screen knows about the page
// (ready, title, dirty, route) and the commands it sends (setConfig,
// setUser, setTheme, setChrome, openDocument, importFile). The WebView is
// behind [OfficeWebTransport], so tests drive this class with a fake page.
//
// Order on start: the page sends `ready`; the controller answers with
// setConfig, setUser, setTheme, setAccessToken, setChrome, then
// openDocument when a document waits, then waiting imports. Commands asked
// for before `ready` wait and go out in that order.
//
// From the page: `documentKeys` goes into the sealed index, `saveFile`
// parts are put together and handed to [OfficeHostController.onSaveFile].
// Nothing here logs a key, a title or file content.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/core/files/file_save_service.dart' show safeFileName;
import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';

/// Runs JavaScript in the page and returns its result (or null).
abstract interface class OfficeWebTransport {
  Future<Object?> evaluate(String script);
}

/// The signed-in user as the page shows it to collaborators.
@immutable
class OfficeUser {
  const OfficeUser({required this.id, required this.name, required this.color});

  /// A user for a user id: [name] falls back to a neutral word; the colour
  /// comes from the id, so it is the same on every device.
  factory OfficeUser.forId(String id, {String? name}) => OfficeUser(
    id: id,
    name: (name == null || name.trim().isEmpty) ? 'Ich' : name.trim(),
    color: officeColorForId(id),
  );

  final String id;
  final String name;
  final String color;

  @override
  bool operator ==(Object other) =>
      other is OfficeUser &&
      other.id == id &&
      other.name == name &&
      other.color == color;

  @override
  int get hashCode => Object.hash(id, name, color);
}

/// Presence colours: readable on white and on the dark themes.
const List<String> kOfficeUserColors = <String>[
  '#2563eb',
  '#16a34a',
  '#ea580c',
  '#9333ea',
  '#db2777',
  '#0891b2',
  '#ca8a04',
  '#dc2626',
];

/// A stable colour for [id] (FNV-1a over the code units).
String officeColorForId(String id) {
  int hash = 0x811c9dc5;
  for (final int unit in id.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return kOfficeUserColors[hash % kOfficeUserColors.length];
}

/// The web theme for the app's look: 'light', 'dark' or 'kontrast'
/// (office/app/src/themes/themes.ts).
String officeThemeFor(Brightness brightness, {bool highContrast = false}) {
  if (highContrast && brightness == Brightness.light) return 'kontrast';
  return brightness == Brightness.dark ? 'dark' : 'light';
}

/// Settings the page gets at run time (`setConfig`).
@immutable
class OfficeHostConfig {
  const OfficeHostConfig({
    this.syncUrl,
    this.assetBaseUrl,
    this.linkBase,
    this.features,
  });

  final String? syncUrl;

  /// Where the page loads the WASM modules left out of the app bundle.
  final String? assetBaseUrl;

  /// The public origin of share links (SEC-02), e.g.
  /// `https://office.chuk.chat`.
  final String? linkBase;
  final Map<String, bool>? features;

  OfficeCommand toCommand() => OfficeCommand.setConfig(
    syncUrl: syncUrl,
    assetBaseUrl: assetBaseUrl,
    linkBase: linkBase,
    features: features,
  );
}

/// An exported file the page handed over (`saveFile`).
class OfficeSavedFile {
  const OfficeSavedFile({
    required this.name,
    required this.mime,
    required this.bytes,
    this.transferId,
  });

  /// A plain file name ([safeFileName]): the page's name comes from a
  /// document title that any editor can set (SEC-10).
  final String name;

  /// The page's transfer id; an AI export (`office_export`) names it in
  /// its `aiResult`.
  final String? transferId;
  final String mime;
  final Uint8List bytes;

  @override
  String toString() => 'OfficeSavedFile(${bytes.length} bytes)';
}

/// The screen or panel that shows a page whose controller it does not own
/// (the chat's Office panel): the user's own share and export actions go
/// there when the controller has no callback of its own.
class OfficeHostView {
  const OfficeHostView({
    this.onShareRequested,
    this.onSaveFile,
    this.onImportResult,
  });

  final void Function(OfficeShareRequested request)? onShareRequested;
  final void Function(OfficeSavedFile file)? onSaveFile;
  final void Function(bool ok, String? error)? onImportResult;
}

class _SaveTransfer {
  _SaveTransfer(this.name, this.mime, this.size, this.count)
    : parts = List<Uint8List?>.filled(count, null);

  final String name;
  final String mime;
  final int size;
  final int count;
  final List<Uint8List?> parts;
  int received = 0;
  int bytes = 0;
}

class OfficeHostController extends ChangeNotifier {
  OfficeHostController({
    this.index,
    this.onShareRequested,
    this.onSaveFile,
    this.onImportResult,
    this.onAiResult,
    this._config,
    OfficeDocumentRef? initialDocument,
  }) : _pendingOpen = initialDocument;

  /// Where opened documents and their keys are kept (sealed).
  final OfficeDocumentIndex? index;

  /// The user pressed "Teilen" in the page.
  final void Function(OfficeShareRequested request)? onShareRequested;

  /// The page exported a file for the host to save or share.
  final void Function(OfficeSavedFile file)? onSaveFile;

  /// The page answered an import: the document is open ([ok]) or not.
  final void Function(bool ok, String? error)? onImportResult;

  /// The page answered an `aiExecute` command (the chat's Office tools).
  final void Function(OfficeAiResult result)? onAiResult;

  /// The view in front now (see [OfficeHostView]).
  OfficeHostView? view;

  OfficeWebTransport? _transport;
  bool _ready = false;
  bool _disposed = false;
  String? _title;
  bool _dirty = false;
  String _route = '/';
  String? _docId;
  String? _pageTheme;

  OfficeUser? _user;
  String? _theme;
  String? _token;
  bool _tokenKnown = false;
  OfficeHostConfig? _config;
  OfficeDocumentRef? _pendingOpen;
  final List<OfficeImportFile> _pendingImports = <OfficeImportFile>[];
  final Set<String> _importIds = <String>{};
  int _importSeq = 0;
  bool? _chromeSent;
  final Map<String, _SaveTransfer> _saves = <String, _SaveTransfer>{};

  bool get isReady => _ready;

  /// Title of the open document, null on the start page.
  String? get title => _title;

  /// Unsynced local changes in the open document.
  bool get isDirty => _dirty;
  String get route => _route;
  String? get openDocumentId => _docId;

  /// The theme the page reported last.
  String? get pageTheme => _pageTheme;

  /// True while Back should move inside the page and not close the screen.
  bool get canGoBackInPage => _ready && _route != '/' && _route.isNotEmpty;

  /// True while the page shows an editor. The page's own title bar then
  /// carries title, rename, save state and Teilen, so the host hides its
  /// header (no second title).
  bool get inEditor => _ready && (_docId != null || _route.startsWith('/d/'));

  /// The host draws its header (title and Back) on every page but an
  /// editor.
  bool get showHostHeader => !inEditor;

  /// Connects the page. A new page (reload) starts again from `ready`.
  void attach(OfficeWebTransport transport) {
    _transport = transport;
    _ready = false;
    // A new page starts on its start page.
    _docId = null;
    _title = null;
    _dirty = false;
    _route = '/';
    _requestedDocId = null;
  }

  /// True while an [openDocument] waits for the page's `ready`.
  bool get hasPendingOpen => _pendingOpen != null;

  /// The document last asked for with [openDocument] in this page (sent or
  /// waiting for `ready`).
  String? get requestedDocumentId => _pendingOpen?.docId ?? _requestedDocId;
  String? _requestedDocId;

  /// Disconnects the page. With [only], only when that transport is still
  /// the connected one (a new view may have attached already).
  void detach([OfficeWebTransport? only]) {
    if (only != null && !identical(only, _transport)) return;
    _transport = null;
    _ready = false;
  }

  /// True while a WebView is connected.
  bool get isAttached => _transport != null;

  /// False while the view draws no host header at all (the chat's side
  /// panel): the page then always keeps its own title bar and Back.
  bool get hostHeaderAvailable => _hostHeaderAvailable;
  bool _hostHeaderAvailable = true;
  set hostHeaderAvailable(bool value) {
    if (value == _hostHeaderAvailable) return;
    _hostHeaderAvailable = value;
    _sendChrome();
  }

  /// The page finished a load: if its `ready` went out before the host
  /// listened, ask the page directly.
  Future<void> pageLoaded() async {
    final OfficeWebTransport? transport = _transport;
    if (transport == null || _ready) return;
    try {
      final OfficeReady? ready = parseOfficeProbe(
        await transport.evaluate(kOfficeProbeScript),
      );
      if (ready != null && !_ready && identical(transport, _transport)) {
        _onReady(ready);
      }
    } catch (_) {
      // The page is gone or navigating; the next load asks again.
    }
  }

  /// A raw message from the page (JSON string or decoded map).
  void handleMessage(Object? raw) {
    if (_disposed) return;
    final OfficeEvent? event = OfficeEvent.parse(raw);
    if (event == null) return;
    switch (event) {
      case OfficeReady():
        _onReady(event);
      case OfficeDocumentKeys():
        _onDocumentKeys(event);
      case OfficeSaveFilePart():
        _onSavePart(event);
      case OfficeAiResult():
        onAiResult?.call(event);
      case OfficeTitleChanged(:final String docId, :final String title):
        if (_docId == null || _docId == docId) {
          _docId = docId;
          _title = title;
          notifyListeners();
        }
        unawaited(index?.rename(docId, title));
      case OfficeDirtyChanged(:final String docId, :final bool dirty):
        if (_docId == docId && _dirty != dirty) {
          _dirty = dirty;
          notifyListeners();
        }
      case OfficeShareRequested():
        (onShareRequested ?? view?.onShareRequested)?.call(event);
      case OfficeRouteChanged(:final String path, :final String? docId):
        _route = path;
        if (docId != _docId) {
          _docId = docId;
          _title = null;
          _dirty = false;
        }
        _sendChrome();
        notifyListeners();
      case OfficeThemeChanged(:final String theme):
        _pageTheme = theme;
      case OfficeResult(:final String id, :final bool ok, :final String? error):
        if (_importIds.remove(id)) {
          (onImportResult ?? view?.onImportResult)?.call(ok, error);
        } else if (!ok && kDebugMode) {
          debugPrint('[office] command refused');
        }
    }
  }

  void _onDocumentKeys(OfficeDocumentKeys event) {
    unawaited(
      index?.rememberKeys(
        OfficeDocumentRef(
          docId: event.docId,
          app: event.app,
          keys: event.keys,
          title: event.title.isEmpty ? null : event.title,
        ),
      ),
    );
  }

  void _onSavePart(OfficeSaveFilePart part) {
    if (part.size > kOfficeMaxSaveBytes) return;
    _SaveTransfer? t = _saves[part.transferId];
    if (t == null) {
      // A new file: older unfinished ones stay at most a few.
      if (_saves.length >= 4) _saves.remove(_saves.keys.first);
      t = _SaveTransfer(part.name, part.mime, part.size, part.count);
      _saves[part.transferId] = t;
    }
    if (t.name != part.name || t.count != part.count || t.size != part.size) {
      _saves.remove(part.transferId);
      return;
    }
    if (t.parts[part.index] != null) return;
    final Uint8List bytes;
    try {
      bytes = base64Decode(part.data);
    } on FormatException {
      _saves.remove(part.transferId);
      return;
    }
    t.parts[part.index] = bytes;
    t.received++;
    t.bytes += bytes.length;
    if (t.bytes > t.size) {
      _saves.remove(part.transferId);
      return;
    }
    if (t.received < t.count) return;
    _saves.remove(part.transferId);
    if (t.bytes != t.size) return;
    final BytesBuilder all = BytesBuilder(copy: false);
    for (final Uint8List? p in t.parts) {
      if (p != null) all.add(p);
    }
    (onSaveFile ?? view?.onSaveFile)?.call(
      OfficeSavedFile(
        name: safeFileName(t.name),
        mime: t.mime,
        bytes: all.takeBytes(),
        transferId: part.transferId,
      ),
    );
  }

  void _sendChrome() {
    if (!_ready) return;
    final bool host = showHostHeader && _hostHeaderAvailable;
    if (_chromeSent == host) return;
    _chromeSent = host;
    _send(OfficeCommand.setChrome(hostTitleBar: host, hostBack: host));
  }

  void _onReady(OfficeReady ready) {
    if (_disposed) return;
    _ready = true;
    _route = ready.route;
    _chromeSent = null;
    final OfficeHostConfig? config = _config;
    if (config != null) _send(config.toCommand());
    final OfficeUser? user = _user;
    if (user != null) _send(_userCommand(user));
    final String? theme = _theme;
    if (theme != null) _send(OfficeCommand.setTheme(theme: theme));
    if (_tokenKnown) _send(OfficeCommand.setAccessToken(_token));
    _sendChrome();
    final OfficeDocumentRef? doc = _pendingOpen;
    _pendingOpen = null;
    if (doc != null) {
      _requestedDocId = doc.docId;
      _send(doc.toOpenCommand());
    }
    final List<OfficeImportFile> imports = List<OfficeImportFile>.of(
      _pendingImports,
    );
    _pendingImports.clear();
    for (final OfficeImportFile file in imports) {
      unawaited(_sendImport(file));
    }
    notifyListeners();
  }

  OfficeCommand _userCommand(OfficeUser user) => OfficeCommand.setUser(
    userId: user.id,
    name: user.name,
    color: user.color,
  );

  void setUser(OfficeUser user) {
    if (user == _user) return;
    _user = user;
    if (_ready) _send(_userCommand(user));
  }

  /// [theme] is a web theme id, see [officeThemeFor].
  void setTheme(String theme) {
    if (theme == _theme) return;
    _theme = theme;
    if (_ready) _send(OfficeCommand.setTheme(theme: theme));
  }

  /// The account's access token for the page's AI provider "chuk"; null
  /// when signed out. Sent on every change (token refresh).
  void setAccessToken(String? token) {
    if (_tokenKnown && token == _token) return;
    _token = token;
    _tokenKnown = true;
    if (_ready) _send(OfficeCommand.setAccessToken(token));
  }

  /// Settings for the page (sync URL, module URL, switches). Sent on ready
  /// and at once when the page is up.
  void setConfig(OfficeHostConfig config) {
    _config = config;
    if (_ready) _send(config.toCommand());
  }

  /// Opens [file] in the page as a new document (now, or once the page is
  /// ready). The answer comes to [onImportResult].
  Future<void> importFile(OfficeImportFile file) async {
    if (_ready && _transport != null) {
      await _sendImport(file);
    } else {
      _pendingImports.add(file);
    }
  }

  // The parts go out one after the other: each evaluate waits for the
  // last, so the page sees them in order and the WebView is not flooded.
  // An import is sent in full or not at all: a part that does not arrive
  // makes the whole import fail.
  Future<void> _sendImport(OfficeImportFile file) async {
    final OfficeWebTransport? transport = _transport;
    if (transport == null) {
      _pendingImports.add(file);
      return;
    }
    final int seq = ++_importSeq;
    final String resultId = 'import-$seq';
    final List<OfficeCommand> parts = file.toCommands(
      transferId: 'host-${DateTime.now().microsecondsSinceEpoch}-$seq',
      resultId: resultId,
    );
    _importIds.add(resultId);
    try {
      for (final OfficeCommand part in parts) {
        if (_disposed || !identical(transport, _transport)) {
          throw StateError('page gone');
        }
        await transport.evaluate(part.toReceiveScript());
      }
    } catch (e) {
      _importIds.remove(resultId);
      if (kDebugMode) {
        debugPrint('[office] import not delivered: ${e.runtimeType}');
      }
      if (!_disposed) {
        (onImportResult ?? view?.onImportResult)?.call(false, null);
      }
    }
  }

  /// Opens [doc] in the page (now, or once the page is ready) and keeps
  /// it in the index.
  /// The keys sent are the strongest set the index knows for the id
  /// ([OfficeDocumentIndex.remember], SEC-03): a weaker link never
  /// replaces the owner's keys.
  Future<void> openDocument(OfficeDocumentRef doc) async {
    final OfficeDocumentIndex? index = this.index;
    final OfficeDocumentRef ref = index == null
        ? doc
        : await index.remember(doc);
    if (_disposed) return;
    if (_ready) {
      _requestedDocId = ref.docId;
      _send(ref.toOpenCommand());
    } else {
      _pendingOpen = ref;
    }
  }

  /// Sends [command] now. False when the page is not ready or the command
  /// did not reach the bridge.
  Future<bool> sendNow(OfficeCommand command) async {
    final OfficeWebTransport? transport = _transport;
    if (transport == null || !_ready || _disposed) return false;
    try {
      final Object? delivered = await transport.evaluate(
        command.toReceiveScript(),
      );
      return delivered == true || delivered == 'true' || delivered == 1;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[office] ${command.name} not delivered: ${e.runtimeType}');
      }
      return false;
    }
  }

  /// One step back inside the page (browser history).
  Future<void> goBackInPage() async {
    await _transport?.evaluate('history.back()');
  }

  void _send(OfficeCommand command) {
    final OfficeWebTransport? transport = _transport;
    if (transport == null) return;
    unawaited(
      transport
          .evaluate(command.toReceiveScript())
          .then<void>(
            (_) {},
            onError: (Object e) {
              if (kDebugMode) {
                debugPrint(
                  '[office] ${command.name} not delivered: ${e.runtimeType}',
                );
              }
            },
          ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _transport = null;
    _saves.clear();
    _pendingImports.clear();
    super.dispose();
  }
}
