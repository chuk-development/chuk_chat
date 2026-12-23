// lib/features/office/services/office_host_controller.dart
//
// The host half of the Office bridge: what the screen knows about the page
// (ready, title, dirty, route) and the commands it sends (setUser,
// setTheme, openDocument). The WebView is behind [OfficeWebTransport], so
// tests drive this class with a fake page.
//
// Order on start: the page sends `ready`; the controller answers with
// setUser, setTheme, then openDocument when a document waits. Commands
// asked for before `ready` wait and go out in that order.

import 'dart:async';

import 'package:flutter/foundation.dart';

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

class OfficeHostController extends ChangeNotifier {
  OfficeHostController({
    this.index,
    this.onShareRequested,
    OfficeDocumentRef? initialDocument,
  }) : _pendingOpen = initialDocument;

  /// Where opened documents and their keys are kept (sealed).
  final OfficeDocumentIndex? index;

  /// The user pressed "Teilen" in the page.
  final void Function(OfficeShareRequested request)? onShareRequested;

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
  OfficeDocumentRef? _pendingOpen;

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

  /// Connects the page. A new page (reload) starts again from `ready`.
  void attach(OfficeWebTransport transport) {
    _transport = transport;
    _ready = false;
  }

  void detach() {
    _transport = null;
    _ready = false;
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
        onShareRequested?.call(event);
      case OfficeRouteChanged(:final String path, :final String? docId):
        _route = path;
        if (docId != _docId) {
          _docId = docId;
          _title = null;
          _dirty = false;
        }
        notifyListeners();
      case OfficeThemeChanged(:final String theme):
        _pageTheme = theme;
      case OfficeResult(:final bool ok):
        if (!ok && kDebugMode) debugPrint('[office] command refused');
    }
  }

  void _onReady(OfficeReady ready) {
    if (_disposed) return;
    _ready = true;
    _route = ready.route;
    final OfficeUser? user = _user;
    if (user != null) _send(_userCommand(user));
    final String? theme = _theme;
    if (theme != null) _send(OfficeCommand.setTheme(theme: theme));
    if (_tokenKnown) _send(OfficeCommand.setAccessToken(_token));
    final OfficeDocumentRef? doc = _pendingOpen;
    _pendingOpen = null;
    if (doc != null) _send(doc.toOpenCommand());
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

  /// Opens [doc] in the page (now, or once the page is ready) and keeps
  /// it in the index.
  Future<void> openDocument(OfficeDocumentRef doc) async {
    if (_ready) {
      _send(doc.toOpenCommand());
    } else {
      _pendingOpen = doc;
    }
    await index?.remember(doc);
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
    super.dispose();
  }
}
