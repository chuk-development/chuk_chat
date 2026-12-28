// lib/features/office/screens/office_screen.dart
//
// Chuk Office inside the app (docs/OFFICE.md): a full-screen WebView with
// the office web bundle under the app's page header.
//
// The header shows the open document's title (from the page's `title`
// event) and a cloud mark while changes are not synced (`dirty`). Back (the
// header chip, Android back, Escape) first goes back inside the page, from
// the editor to the start page; on the start page it closes the screen.
// "Teilen" in the page opens the system share sheet with the link, or
// copies the link on desktops without one. The link carries the document
// key in its fragment: it is never logged and never stored.
//
// In an editor the page's own title bar shows title, save state and
// Teilen, so the host header is hidden there (no second title, `setChrome`
// tells the page). The desktop window title follows the document title.
// An export comes to the host (`saveFile`) and is saved with the system
// save dialog. Notices: on Linux the native view is drawn above Flutter, so
// they show in a bar above the view (the view gets shorter), elsewhere as
// the app's snackbar.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthState;

import 'package:chuk_chat/app/desktop/window_title_service.dart';
import 'package:chuk_chat/app/desktop/window_title_setter.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/core/files/file_save_service.dart';
import 'package:chuk_chat/features/authentication/services/profile_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/office_config.dart';
import 'package:chuk_chat/features/office/services/office_host_controller.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';
import 'package:chuk_chat/features/office/widgets/office_web_view.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';

/// Builds the view that shows the page. Tests pass a fake that drives the
/// controller; the app uses [OfficeWebView].
typedef OfficeViewBuilder = Widget Function(
  BuildContext context,
  OfficeHostController controller,
);

/// Shows a short notice to the user. The screen picks where (see the
/// file comment).
typedef OfficeNotify = void Function(String message);

/// How the screen hands a share link to the system. Injected for tests.
typedef OfficeShareHandler = Future<void> Function(
  BuildContext context,
  OfficeShareRequested request,
);

/// How the screen saves an exported file. Injected for tests.
typedef OfficeSaveHandler = Future<void> Function(
  BuildContext context,
  OfficeSavedFile file,
  OfficeNotify notify,
);

/// Opens Chuk Office full screen, optionally with [document] open or
/// [importFile] opened as a new document.
Future<void> openOfficeScreen(
  BuildContext context, {
  OfficeDocumentRef? document,
  OfficeImportFile? importFile,
}) {
  // The root navigator: Office is full screen, also when the caller sits
  // in a nested navigator (a desktop pane, the phone menu sheet).
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      builder: (BuildContext context) =>
          OfficeScreen(document: document, importFile: importFile),
    ),
  );
}

/// The run-time settings the page gets when nobody passes others.
const OfficeHostConfig defaultOfficeHostConfig = OfficeHostConfig(
  syncUrl: kOfficeSyncUrl,
  assetBaseUrl: kOfficeAssetBaseUrl,
  linkBase: kOfficeLinkBase,
);

/// [url] as a link other people can open (SEC-02). A link on a loopback or
/// `file:` origin (the bundle server) gets [linkBase] as its origin, path
/// and fragment stay. Anything that is not http(s) gives null.
String? officePublicLink(String url, {String linkBase = kOfficeLinkBase}) {
  final Uri? uri = Uri.tryParse(url);
  if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) {
    return null;
  }
  final String host = uri.host.toLowerCase();
  final bool loopback =
      host == 'localhost' ||
      host == '::1' ||
      host == '[::1]' ||
      host.startsWith('127.') ||
      host == '0.0.0.0';
  if (!loopback) return url;
  final Uri? base = Uri.tryParse(linkBase);
  if (base == null || !base.isScheme('https') || base.host.isEmpty) {
    return null;
  }
  return base
      .replace(
        path: uri.path,
        query: uri.hasQuery ? uri.query : null,
        fragment: uri.hasFragment ? uri.fragment : null,
      )
      .toString();
}

/// The desktop window title while Office shows [docTitle].
String officeWindowTitle(String? docTitle) {
  final String t = docTitle?.trim() ?? '';
  return t.isEmpty ? 'Chuk Office' : '$t - Chuk Office';
}

/// The title the app's window had before Office (what WindowTitleService
/// shows for the chat in view).
String _chatWindowTitle() {
  try {
    return WindowTitleService.compose(
      WindowTitleService.chatNameFor(ChatStorageService.selectedChatId),
    );
  } catch (_) {
    return WindowTitleService.appName;
  }
}

class OfficeScreen extends StatefulWidget {
  const OfficeScreen({
    super.key,
    this.controller,
    this.embedded = false,
    this.document,
    this.importFile,
    this.user,
    this.index,
    this.config,
    this.viewBuilder,
    this.onShare,
    this.onSaveFile,
    this.windowTitleSetter,
    this.inlineNotices,
  });

  /// A controller owned by someone else (the chat's Office session, shown
  /// full screen on a phone). Null: the screen makes and owns its own.
  final OfficeHostController? controller;

  /// Only the page, no header, no Back handling and no window title: the
  /// chat's side panel on desktop (its tab bar is the header).
  final bool embedded;

  /// A document to open once the page is ready.
  final OfficeDocumentRef? document;

  /// A file to open as a new document once the page is ready.
  final OfficeImportFile? importFile;

  /// Run-time settings for the page. Null: the build-time values
  /// ([kOfficeSyncUrl], [kOfficeAssetBaseUrl]).
  final OfficeHostConfig? config;

  /// Saves an exported file. Null: [saveOfficeFile].
  final OfficeSaveHandler? onSaveFile;

  /// Sets the desktop window title. Null: the native setter.
  final Future<void> Function(String title)? windowTitleSetter;

  /// Notices in a bar above the view instead of a snackbar. Null: on Linux
  /// (the native view covers snackbars there).
  final bool? inlineNotices;

  /// The user the page shows. Null: the signed-in Supabase user.
  final OfficeUser? user;

  /// Where opened documents and their keys are kept. Null: the sealed
  /// index of the signed-in user.
  final OfficeDocumentIndex? index;

  final OfficeViewBuilder? viewBuilder;
  final OfficeShareHandler? onShare;

  @override
  State<OfficeScreen> createState() => _OfficeScreenState();
}

class _OfficeScreenState extends State<OfficeScreen> {
  late final OfficeHostController _controller;
  OfficeHostView? _view;
  StreamSubscription<AuthState>? _authSub;
  String? _notice;
  Timer? _noticeTimer;
  String? _windowTitle;

  bool get _inline =>
      widget.inlineNotices ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux);

  Future<void> Function(String title) get _setWindowTitle =>
      widget.windowTitleSetter ?? setNativeWindowTitle;

  @override
  void initState() {
    super.initState();
    final OfficeHostController? given = widget.controller;
    if (given != null) {
      _controller = given;
      _view = OfficeHostView(
        onShareRequested: _onShareRequested,
        onSaveFile: _onSaveFile,
        onImportResult: _onImportResult,
      );
      given.view = _view;
      given.hostHeaderAvailable = !widget.embedded;
    } else {
      _controller = OfficeHostController(
        index: widget.index ?? OfficeDocumentIndex.forUser(_signedInUserId()),
        onShareRequested: _onShareRequested,
        onSaveFile: _onSaveFile,
        onImportResult: _onImportResult,
        config: widget.config ?? defaultOfficeHostConfig,
      );
    }
    _controller.addListener(_onChange);
    final OfficeDocumentRef? doc = widget.document;
    if (doc != null) unawaited(_controller.openDocument(doc));
    final OfficeImportFile? file = widget.importFile;
    if (file != null) unawaited(_controller.importFile(file));
    if (!widget.embedded) _updateWindowTitle();
    final OfficeUser? user = widget.user;
    if (user != null) {
      _controller.setUser(user);
    } else {
      unawaited(_loadUser());
      _followAccessToken();
    }
  }

  /// The page's AI provider "chuk" calls the API with the account's access
  /// token. It goes to the page in memory only, again after each refresh.
  void _followAccessToken() {
    if (!SupabaseService.isInitialized) return;
    _controller.setAccessToken(
      SupabaseService.auth.currentSession?.accessToken,
    );
    _authSub = SupabaseService.auth.onAuthStateChange.listen(
      (AuthState state) =>
          _controller.setAccessToken(state.session?.accessToken),
      onError: (Object _) {},
    );
  }

  static String? _signedInUserId() {
    if (!SupabaseService.isInitialized) return null;
    return SupabaseService.auth.currentUser?.id;
  }

  Future<void> _loadUser() async {
    final String? uid = _signedInUserId();
    if (uid == null) return;
    // The id first, so the page has the right colour at once; the name
    // follows when the profile is read.
    _controller.setUser(OfficeUser.forId(uid));
    try {
      final ProfileRecord record = await const ProfileService()
          .loadOrCreateProfile();
      if (!mounted || _signedInUserId() != uid) return;
      _controller.setUser(OfficeUser.forId(uid, name: record.displayName));
    } catch (_) {
      // The page keeps the neutral name.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.setTheme(
      officeThemeFor(
        Theme.of(context).brightness,
        highContrast: MediaQuery.highContrastOf(context),
      ),
    );
  }

  void _onChange() {
    if (!mounted) return;
    if (!widget.embedded) _updateWindowTitle();
    setState(() {});
  }

  void _updateWindowTitle() {
    final String title = officeWindowTitle(_controller.title);
    if (title == _windowTitle) return;
    _windowTitle = title;
    _writeWindowTitle(title);
  }

  void _writeWindowTitle(String title) {
    try {
      unawaited(_setWindowTitle(title).catchError((Object _) {}));
    } catch (_) {
      // No window manager (tests, phones): nothing to set.
    }
  }

  bool get _de => Localizations.maybeLocaleOf(context)?.languageCode == 'de';

  /// A short notice: in the bar above the view on Linux, else a snackbar.
  void _notify(String message) {
    if (!mounted) return;
    if (!_inline) {
      AppNotifications.show(context, message);
      return;
    }
    _noticeTimer?.cancel();
    setState(() => _notice = message);
    _noticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  void _onShareRequested(OfficeShareRequested request) {
    if (!mounted) return;
    final OfficeShareHandler? custom = widget.onShare;
    if (custom != null) {
      unawaited(custom(context, request));
    } else {
      unawaited(shareOfficeLink(context, request, notify: _notify));
    }
  }

  void _onSaveFile(OfficeSavedFile file) {
    if (!mounted) return;
    final OfficeSaveHandler save = widget.onSaveFile ?? saveOfficeFile;
    unawaited(save(context, file, _notify));
  }

  void _onImportResult(bool ok, String? error) {
    if (ok || !mounted) return;
    _notify(
      _de
          ? 'Die Datei konnte nicht in Office geöffnet werden.'
          : 'The file could not be opened in Office.',
    );
  }

  void _onPop(bool didPop, Object? result) {
    if (didPop) return;
    if (_controller.canGoBackInPage) unawaited(_controller.goBackInPage());
  }

  @override
  void dispose() {
    unawaited(_authSub?.cancel());
    _noticeTimer?.cancel();
    _controller.removeListener(_onChange);
    if (widget.controller == null) {
      _controller.dispose();
    } else if (identical(_controller.view, _view)) {
      // The page goes with this view; the session keeps the controller and
      // opens the document again in the next view.
      _controller.view = null;
      _controller.detach();
    }
    // Back to the title of the chat in view.
    if (!widget.embedded) _writeWindowTitle(_chatWindowTitle());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String title = _controller.title ?? officeEntryLabel(context);
    final bool header = _controller.showHostHeader && !widget.embedded;
    final String? notice = _notice;
    if (widget.embedded) {
      return ColoredBox(
        color: theme.scaffoldBackgroundColor,
        child: Column(
          children: <Widget>[
            if (_inline && notice != null)
              OfficeNoticeBar(
                message: notice,
                onClose: () {
                  _noticeTimer?.cancel();
                  setState(() => _notice = null);
                },
              ),
            Expanded(
              key: const ValueKey<String>('office-view'),
              child:
                  widget.viewBuilder?.call(context, _controller) ??
                  OfficeWebView(controller: _controller),
            ),
          ],
        ),
      );
    }
    // One tree for both states: hiding the header must not rebuild the
    // WebView (that would reload the page).
    // Without the header nothing sets the status bar icons: dark icons on a
    // light page, light on a dark one.
    final SystemUiOverlayStyle overlay = theme.brightness == Brightness.dark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay.copyWith(statusBarColor: Colors.transparent),
      child: PopScope<Object?>(
        canPop: !_controller.canGoBackInPage,
        onPopInvokedWithResult: _onPop,
        // The header is the app's one page header (FloatingAppBar), drawn
        // in the body and not as the Scaffold's appBar: it comes and goes
        // with the editor, and the Scaffold must stay the same widget so
        // the WebView is never rebuilt (FloatingPageScaffold always has a
        // header). The native view (Linux) is drawn above Flutter, so the
        // page starts under the header, never behind it.
        child: Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          // Bottom: the page's phone toolbar stays above the gesture bar.
          body: Padding(
            padding: EdgeInsets.only(
              top: header ? 0 : MediaQuery.paddingOf(context).top,
              bottom: MediaQuery.paddingOf(context).bottom,
            ),
            child: ColoredBox(
              color: theme.scaffoldBackgroundColor,
              child: Column(
                children: <Widget>[
                  if (header)
                    SizedBox(
                      height:
                          kFloatingAppBarHeight +
                          MediaQuery.paddingOf(context).top,
                      child: FloatingAppBar(
                        title: Text(
                          title,
                          key: const ValueKey<String>('office-title'),
                        ),
                      ),
                    ),
                  if (_inline && notice != null)
                    OfficeNoticeBar(
                      message: notice,
                      onClose: () {
                        _noticeTimer?.cancel();
                        setState(() => _notice = null);
                      },
                    ),
                  Expanded(
                    key: const ValueKey<String>('office-view'),
                    child:
                        widget.viewBuilder?.call(context, _controller) ??
                        OfficeWebView(controller: _controller),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A notice above the Office view, outside the native WebView (Linux draws
/// the WebView above Flutter, so a snackbar would be hidden under it).
class OfficeNoticeBar extends StatelessWidget {
  const OfficeNoticeBar({super.key, required this.message, this.onClose});

  final String message;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Semantics(
      liveRegion: true,
      child: Material(
        key: const ValueKey<String>('office-notice'),
        color: scheme.inverseSurface,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onInverseSurface,
                  ),
                ),
              ),
              if (onClose != null)
                IconButton(
                  onPressed: onClose,
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  visualDensity: VisualDensity.compact,
                  icon: HugeIcon(
                    HugeIcons.cancel01,
                    size: 18,
                    color: scheme.onInverseSurface,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The default save action for an export: the system save dialog (or the
/// download folder the user set), the share sheet on the web.
Future<void> saveOfficeFile(
  BuildContext context,
  OfficeSavedFile file,
  OfficeNotify notify,
) async {
  final bool de = Localizations.maybeLocaleOf(context)?.languageCode == 'de';
  final int dot = file.name.lastIndexOf('.');
  final String? ext = dot > 0 ? file.name.substring(dot + 1) : null;
  final SaveResult result = await FileSaveService.save(
    bytes: file.bytes,
    suggestedName: file.name,
    dialogTitle: de ? 'Datei speichern' : 'Save file',
    allowedExtensions: ext == null ? null : <String>[ext],
  );
  switch (result.outcome) {
    case SaveOutcome.savedToFolder:
    case SaveOutcome.savedViaPicker:
    case SaveOutcome.savedViaShare:
      notify(de ? 'Gespeichert' : 'Saved');
    case SaveOutcome.cancelled:
      return;
    case SaveOutcome.failed:
      notify(
        de ? 'Die Datei konnte nicht gespeichert werden.' : 'Could not save.',
      );
  }
}

/// The default share action: the system share sheet on phones and macOS,
/// the clipboard on Linux and Windows (their share sheets are a mail link).
Future<void> shareOfficeLink(
  BuildContext context,
  OfficeShareRequested request, {
  OfficeNotify? notify,
}) async {
  final bool de = Localizations.maybeLocaleOf(context)?.languageCode == 'de';
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  void say(String message) {
    if (notify != null) {
      notify(message);
    } else if (messenger != null) {
      AppNotifications.showOn(messenger, message);
    }
  }

  // Never a link to this device's loopback server (SEC-02).
  final String? given = request.url;
  final String? url = given == null ? null : officePublicLink(given);
  if (url == null) {
    say(
      de
          ? 'Lege zuerst im Teilen-Dialog einen Link an.'
          : 'Create a link in the share dialog first.',
    );
    return;
  }
  final Uri? uri = Uri.tryParse(url);
  final bool sheet =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);
  if (sheet && uri != null) {
    try {
      await SharePlus.instance.share(
        ShareParams(uri: uri, subject: request.title, title: request.title),
      );
      return;
    } on Exception {
      // No share sheet: copy instead.
    }
  }
  await Clipboard.setData(ClipboardData(text: url));
  say(de ? 'Link kopiert' : 'Link copied');
}
