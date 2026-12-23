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

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthState;

import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/authentication/services/profile_service.dart';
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

/// How the screen hands a share link to the system. Injected for tests.
typedef OfficeShareHandler = Future<void> Function(
  BuildContext context,
  OfficeShareRequested request,
);

/// Opens Chuk Office full screen, optionally with [document] open.
Future<void> openOfficeScreen(
  BuildContext context, {
  OfficeDocumentRef? document,
}) {
  // The root navigator: Office is full screen, also when the caller sits
  // in a nested navigator (a desktop pane, the phone menu sheet).
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      builder: (BuildContext context) => OfficeScreen(document: document),
    ),
  );
}

class OfficeScreen extends StatefulWidget {
  const OfficeScreen({
    super.key,
    this.document,
    this.user,
    this.index,
    this.viewBuilder,
    this.onShare,
  });

  /// A document to open once the page is ready.
  final OfficeDocumentRef? document;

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
  StreamSubscription<AuthState>? _authSub;

  @override
  void initState() {
    super.initState();
    _controller = OfficeHostController(
      index: widget.index ?? OfficeDocumentIndex(userId: _signedInUserId()),
      onShareRequested: _onShareRequested,
    );
    _controller.addListener(_onChange);
    final OfficeDocumentRef? doc = widget.document;
    if (doc != null) unawaited(_controller.openDocument(doc));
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
    if (mounted) setState(() {});
  }

  void _onShareRequested(OfficeShareRequested request) {
    if (!mounted) return;
    final OfficeShareHandler share = widget.onShare ?? shareOfficeLink;
    unawaited(share(context, request));
  }

  void _onPop(bool didPop, Object? result) {
    if (didPop) return;
    if (_controller.canGoBackInPage) unawaited(_controller.goBackInPage());
  }

  @override
  void dispose() {
    unawaited(_authSub?.cancel());
    _controller.removeListener(_onChange);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String title = _controller.title ?? officeEntryLabel(context);
    final bool de = Localizations.maybeLocaleOf(context)?.languageCode == 'de';
    return PopScope<Object?>(
      canPop: !_controller.canGoBackInPage,
      onPopInvokedWithResult: _onPop,
      child: FloatingPageScaffold(
        appBar: FloatingAppBar(
          title: Text(title, key: const ValueKey<String>('office-title')),
          actions: <Widget>[
            if (_controller.isDirty)
              FloatingHeaderButton(
                key: const ValueKey<String>('office-dirty'),
                hugeIcon: HugeIcons.cloudOff,
                parked: true,
                tooltip: de ? 'Nicht synchronisiert' : 'Not synced',
                onPressed: () => AppNotifications.show(
                  context,
                  de
                      ? 'Änderungen sind auf diesem Gerät gespeichert und '
                            'werden synchronisiert, sobald eine Verbindung '
                            'besteht.'
                      : 'Changes are saved on this device and sync when '
                            'a connection is back.',
                ),
              ),
          ],
        ),
        // The native view (Linux) is drawn above Flutter: it starts under
        // the header, never behind it.
        body: Padding(
          padding: floatingHeaderInset(context),
          child: ColoredBox(
            color: theme.scaffoldBackgroundColor,
            child:
                widget.viewBuilder?.call(context, _controller) ??
                OfficeWebView(controller: _controller),
          ),
        ),
      ),
    );
  }
}

/// The default share action: the system share sheet on phones and macOS,
/// the clipboard on Linux and Windows (their share sheets are a mail link).
Future<void> shareOfficeLink(
  BuildContext context,
  OfficeShareRequested request,
) async {
  final bool de = Localizations.maybeLocaleOf(context)?.languageCode == 'de';
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  final String? url = request.url;
  if (url == null) {
    if (messenger != null) {
      AppNotifications.showOn(
        messenger,
        de
            ? 'Lege zuerst im Teilen-Dialog einen Link an.'
            : 'Create a link in the share dialog first.',
      );
    }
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
  if (messenger != null) {
    AppNotifications.showOn(messenger, de ? 'Link kopiert' : 'Link copied');
  }
}
