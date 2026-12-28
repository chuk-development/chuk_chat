// lib/features/office/widgets/office_web_view_io.dart
//
// The native WebView that shows the Office bundle (docs/OFFICE.md):
//  * Android, iOS, macOS, Windows: flutter_inappwebview. The page calls
//    `window.flutter_inappwebview.callHandler('chukOffice', msg)`.
//  * Linux: WebKitGTK through webview_all_linux (the artifacts path). The
//    page calls the JavaScript channel `ChukOfficeHost.postMessage(json)`.
// Both load `http://127.0.0.1:<port>/` from OfficeBundleServer and send
// commands with `window.chukOffice.receive(...)`.
//
// Storage is persistent (not incognito): the web app keeps its offline
// copies in IndexedDB. Only pages of the bundle server may load; any other
// navigation is cancelled and offered as a link.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:webview_all_linux/webview_all_linux.dart';
import 'package:webview_platform_interface/webview_platform_interface.dart';

import 'package:chuk_chat/features/artifacts/html/artifact_navigation.dart';
import 'package:chuk_chat/features/artifacts/html/linux_preview_surface.dart';
import 'package:chuk_chat/features/artifacts/html/linux_webkit_check.dart';
import 'package:chuk_chat/features/office/server/office_bundle_server.dart';
import 'package:chuk_chat/features/office/services/office_host_controller.dart';
import 'package:chuk_chat/features/office/widgets/office_unavailable.dart';

/// The handler / channel name the page bridge looks for.
const String kOfficeHandlerName = 'chukOffice';
const String kOfficeChannelName = 'ChukOfficeHost';

enum _Mode { starting, inApp, linux, noBundle, noWebView, failed }

class OfficeWebView extends StatefulWidget {
  const OfficeWebView({super.key, required this.controller});

  final OfficeHostController controller;

  @override
  State<OfficeWebView> createState() => _OfficeWebViewState();
}

class _OfficeWebViewState extends State<OfficeWebView> {
  static final bool _underTest = Platform.environment.containsKey(
    'FLUTTER_TEST',
  );

  _Mode _mode = _Mode.starting;
  OfficeBundleServer? _server;

  @override
  void initState() {
    super.initState();
    if (_underTest) {
      _mode = _Mode.noWebView;
    } else if (Platform.isLinux && !linuxInlineWebViewAvailable()) {
      _mode = _Mode.noWebView;
    } else {
      unawaited(_start());
    }
  }

  Future<void> _start() async {
    try {
      final OfficeBundleServer server = await OfficeBundleServer.shared();
      if (!mounted) return;
      setState(() {
        _server = server;
        _mode = !server.hasBundle
            ? _Mode.noBundle
            : Platform.isLinux
            ? _Mode.linux
            : _Mode.inApp;
      });
    } catch (e) {
      if (kDebugMode) debugPrint('[office] server failed: ${e.runtimeType}');
      if (mounted) setState(() => _mode = _Mode.failed);
    }
  }

  void _onLinuxFailed(Object error) {
    widget.controller.detach();
    if (mounted) setState(() => _mode = _Mode.failed);
  }

  @override
  Widget build(BuildContext context) {
    final OfficeBundleServer? server = _server;
    switch (_mode) {
      case _Mode.starting:
        return const SizedBox.expand();
      case _Mode.noBundle:
        return const OfficeUnavailable(
          reason: OfficeUnavailableReason.noBundle,
        );
      case _Mode.noWebView:
        return const OfficeUnavailable(
          reason: OfficeUnavailableReason.noWebView,
        );
      case _Mode.failed:
        return const OfficeUnavailable(reason: OfficeUnavailableReason.failed);
      case _Mode.linux:
        if (server == null) return const SizedBox.expand();
        return _LinuxOfficeView(
          server: server,
          controller: widget.controller,
          background: Theme.of(context).scaffoldBackgroundColor,
          onFailed: _onLinuxFailed,
        );
      case _Mode.inApp:
        if (server == null) return const SizedBox.expand();
        return _InAppOfficeView(server: server, controller: widget.controller);
    }
  }
}

// ─── Android, iOS, macOS, Windows ────────────────────────────────────────

class _InAppTransport implements OfficeWebTransport {
  _InAppTransport(this._controller, this._server);

  final InAppWebViewController _controller;
  final OfficeBundleServer _server;

  @override
  Future<Object?> evaluate(String script) async {
    // Commands can carry keys: only into our own page.
    final WebUri? url = await _controller.getUrl();
    if (!_server.ownsUrl(url?.uriValue)) return null;
    return _controller.evaluateJavascript(source: script);
  }
}

class _InAppOfficeView extends StatelessWidget {
  const _InAppOfficeView({required this.server, required this.controller});

  final OfficeBundleServer server;
  final OfficeHostController controller;

  static final InAppWebViewSettings _settings = InAppWebViewSettings(
    javaScriptEnabled: true,
    javaScriptCanOpenWindowsAutomatically: false,
    supportMultipleWindows: false,
    useShouldOverrideUrlLoading: true,
    // Persistent storage: the web app keeps offline copies in IndexedDB.
    incognito: false,
    domStorageEnabled: true,
    databaseEnabled: true,
    thirdPartyCookiesEnabled: false,
    allowFileAccess: false,
    allowContentAccess: false,
    allowFileAccessFromFileURLs: false,
    allowUniversalAccessFromFileURLs: false,
    mediaPlaybackRequiresUserGesture: true,
    geolocationEnabled: false,
    isInspectable: kDebugMode,
    supportZoom: false,
    builtInZoomControls: false,
    displayZoomControls: false,
    transparentBackground: true,
    overScrollMode: OverScrollMode.NEVER,
  );

  @override
  Widget build(BuildContext context) {
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri.uri(server.homeUrl)),
      initialSettings: _settings,
      onWebViewCreated: (InAppWebViewController web) {
        web.addJavaScriptHandler(
          handlerName: kOfficeHandlerName,
          callback: (List<dynamic> args) {
            if (args.isNotEmpty) controller.handleMessage(args.first);
            return null;
          },
        );
        controller.attach(_InAppTransport(web, server));
      },
      onLoadStop: (InAppWebViewController web, WebUri? url) {
        if (server.ownsUrl(url?.uriValue)) {
          unawaited(controller.pageLoaded());
        }
      },
      shouldOverrideUrlLoading: (controller, action) async {
        final Uri? url = action.request.url?.uriValue;
        if (artifactNavigationAllowed(url, server.ownsUrl)) {
          return NavigationActionPolicy.ALLOW;
        }
        if (url != null && context.mounted) offerExternalLink(context, url);
        return NavigationActionPolicy.CANCEL;
      },
      onCreateWindow: (controller, action) async => false,
      onPermissionRequest: (controller, request) async => PermissionResponse(
        resources: request.resources,
        action: PermissionResponseAction.DENY,
      ),
    );
  }
}

// ─── Linux ───────────────────────────────────────────────────────────────

class _LinuxTransport implements OfficeWebTransport {
  _LinuxTransport(this._controller, this._server);

  final LinuxWebViewController _controller;
  final OfficeBundleServer _server;

  @override
  Future<Object?> evaluate(String script) async {
    final String? current = await _controller.currentUrl();
    if (!_server.ownsUrl(current == null ? null : Uri.tryParse(current))) {
      return null;
    }
    return _controller.runJavaScriptReturningResult(script);
  }
}

class _LinuxOfficeView extends StatefulWidget {
  const _LinuxOfficeView({
    required this.server,
    required this.controller,
    required this.background,
    required this.onFailed,
  });

  final OfficeBundleServer server;
  final OfficeHostController controller;
  final Color background;
  final ValueChanged<Object> onFailed;

  @override
  State<_LinuxOfficeView> createState() => _LinuxOfficeViewState();
}

class _LinuxOfficeViewState extends State<_LinuxOfficeView> {
  LinuxWebViewController? _web;
  _LinuxTransport? _transport;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    try {
      final LinuxWebViewController web = PreviewWebViewController(
        const LinuxWebViewControllerCreationParams(
          // Persistent: IndexedDB must survive a restart. Own profile, so
          // Office data stays apart from other web views of the app.
          profileName: 'chuk-office',
          developerExtrasEnabled: kDebugMode,
          downloadsEnabled: false,
          javascriptCanOpenWindowsAutomatically: false,
          allowFileAccessFromFileUrls: false,
          allowUniversalAccessFromFileUrls: false,
          mediaPlaybackRequiresUserGesture: true,
        ),
      );
      _web = web;
      unawaited(_configure(web));
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _configure(LinuxWebViewController web) async {
    try {
      final LinuxNavigationDelegate delegate = LinuxNavigationDelegate(
        const LinuxNavigationDelegateCreationParams(),
      );
      await delegate.setOnPageFinished((String url) {
        if (!mounted || _failed) return;
        if (widget.server.ownsUrl(Uri.tryParse(url))) {
          unawaited(widget.controller.pageLoaded());
        }
      });
      await delegate.setOnNavigationRequest((NavigationRequest request) {
        if (!mounted || _failed) return NavigationDecision.prevent;
        final Uri? url = Uri.tryParse(request.url);
        if (artifactNavigationAllowed(url, widget.server.ownsUrl)) {
          return NavigationDecision.navigate;
        }
        if (url != null && mounted) offerExternalLink(context, url);
        return NavigationDecision.prevent;
      });
      await web.setPlatformNavigationDelegate(delegate);
      await web.setOnProcessFailed((WebViewProcessFailure failure) {
        _fail(StateError('WebKit process failed'));
      });
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.addJavaScriptChannel(
        JavaScriptChannelParams(
          name: kOfficeChannelName,
          onMessageReceived: (JavaScriptMessage message) {
            widget.controller.handleMessage(message.message);
          },
        ),
      );
      await web.setBackgroundColor(widget.background);
      if (!mounted || _failed) return;
      final _LinuxTransport transport = _LinuxTransport(web, widget.server);
      _transport = transport;
      widget.controller.attach(transport);
      await web.loadRequest(LoadRequestParams(uri: widget.server.homeUrl));
    } catch (e) {
      _fail(e);
    }
  }

  void _fail(Object error) {
    if (!mounted || _failed) return;
    _failed = true;
    if (kDebugMode) {
      debugPrint('[office] Linux WebView failed: ${error.runtimeType}');
    }
    scheduleMicrotask(() {
      if (mounted) widget.onFailed(error);
    });
  }

  @override
  void dispose() {
    // Only our own page: a newer view of the same controller may be up.
    final _LinuxTransport? transport = _transport;
    if (transport != null) widget.controller.detach(transport);
    final LinuxWebViewController? web = _web;
    _web = null;
    if (web != null) unawaited(web.dispose().catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final LinuxWebViewController? web = _web;
    if (_failed || web == null) return const SizedBox.expand();
    return LinuxPreviewSurface(controller: web);
  }
}
