// lib/features/artifacts/preview/html_artifact_view_io.dart
// Native implementation of HtmlArtifactView.
//
// Every native platform shows the artifact the same way: the app's
// loopback server (ArtifactLocalServer) serves it inside one secure wrapper
// page (artifact_wrapper.dart): CSP with `connect-src 'none'`, the artifact
// in `<iframe sandbox="allow-scripts">`, three.js / Chart.js / D3 from the
// app's own assets. See docs/research/WEBVIEW_ARTIFACTS_2026-12.md.
//
//  * Android, iOS, macOS, Windows: flutter_inappwebview (system WebView,
//    WKWebView, WebView2), incognito, no file or content access.
//  * Linux: the system WebKitGTK 4.1 through webview_all_linux, when its
//    helper process is installed (linux_webkit_check.dart). Otherwise, or
//    when the view fails, a button opens the same page in the browser.
//
// Under `flutter test` no WebView plugin exists, so the source view shows.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_inspector.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_local_server.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_navigation.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_preview_controller.dart';
import 'package:chuk_chat/features/artifacts/html/linux_inline_webview.dart';
import 'package:chuk_chat/features/artifacts/html/linux_webkit_check.dart';
import 'package:chuk_chat/features/artifacts/preview/html_artifact_view_source_fallback.dart';
import 'package:chuk_chat/shared/browser/linux_webview.dart';

/// Returns true for schemes that are allowed to load inside the WebView
/// (i.e. the artifact's own content). Everything else is cancelled; web
/// links are offered to the user (artifact_navigation.dart). The native
/// views also allow the app's own loopback pages, see
/// [artifactNavigationAllowed].
bool shouldLoadInWebView(Uri? uri) =>
    artifactNavigationAllowed(uri, (_) => false);

enum _Mode { starting, inline, linuxInline, browser, source, failed }

class HtmlArtifactView extends StatefulWidget {
  const HtmlArtifactView({
    super.key,
    required this.html,
    this.captureKey,
    this.controller,
    this.onElementSelected,
  });

  final String html;
  final ArtifactPreviewController? controller;
  final ValueChanged<ArtifactElement>? onElementSelected;

  /// RepaintBoundary key used by the artifact panel for PNG export.
  final GlobalKey? captureKey;

  @override
  State<HtmlArtifactView> createState() => _HtmlArtifactViewState();
}

class _HtmlArtifactViewState extends State<HtmlArtifactView> {
  static final bool _underTest = Platform.environment.containsKey(
    'FLUTTER_TEST',
  );

  _Mode _mode = _Mode.starting;
  ArtifactLocalServer? _server;
  Uri? _pageUrl;
  HtmlFallbackReason _browserReason = HtmlFallbackReason.unavailable;
  int _generation = 0;
  final _localPreview = ArtifactPreviewController();
  VoidCallback? _detach;

  ArtifactPreviewController? get _preview =>
      widget.controller ??
      (widget.onElementSelected == null ? null : _localPreview);

  @override
  void initState() {
    super.initState();
    if (_underTest) {
      _mode = _Mode.source;
      return;
    }
    if (Platform.isLinux && !linuxInlineWebViewAvailable()) {
      _mode = _Mode.browser;
      return;
    }
    unawaited(_publish());
  }

  @override
  void didUpdateWidget(covariant HtmlArtifactView old) {
    super.didUpdateWidget(old);
    if (old.html == widget.html &&
        old.controller == widget.controller &&
        (old.onElementSelected == null) == (widget.onElementSelected == null)) {
      return;
    }
    if (_mode == _Mode.inline ||
        _mode == _Mode.linuxInline ||
        _mode == _Mode.starting) {
      // A new version is a new page: the native view loads once.
      _release();
      setState(() => _mode = _Mode.starting);
      unawaited(_publish());
    }
  }

  Future<void> _publish() async {
    final int generation = ++_generation;
    try {
      final ArtifactLocalServer server = await ArtifactLocalServer.shared();
      if (!mounted || generation != _generation) return;
      final Uri url = server.register(
        widget.html,
        interactive: _preview != null,
      );
      setState(() {
        _server = server;
        _pageUrl = url;
        _mode = Platform.isLinux ? _Mode.linuxInline : _Mode.inline;
      });
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Artifact server failed to start: ${e.runtimeType}');
      }
      if (!mounted || generation != _generation) return;
      setState(() => _mode = _Mode.failed);
    }
  }

  void _release() {
    _detach?.call();
    _detach = null;
    final Uri? url = _pageUrl;
    _pageUrl = null;
    if (url != null) _server?.unregister(url);
  }

  void _onLinuxViewFailed(Object error) {
    if (!mounted) return;
    _release();
    setState(() {
      _mode = _Mode.browser;
      _browserReason = HtmlFallbackReason.renderFailed;
    });
  }

  bool _ownsUrl(Uri url) => _server?.ownsUrl(url) ?? false;

  @override
  void dispose() {
    _generation++;
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _preview;
    final select = widget.onElementSelected;
    final child = _buildView(context);
    if (controller == null ||
        select == null ||
        (_mode != _Mode.inline && _mode != _Mode.linuxInline)) {
      return child;
    }
    return ArtifactInspector(
      key: ValueKey(_pageUrl),
      controller: controller,
      onElementSelected: select,
      child: child,
    );
  }

  Widget _buildView(BuildContext context) {
    final Uri? pageUrl = _pageUrl;
    switch (_mode) {
      case _Mode.source:
        return HtmlSourceFallback(html: widget.html);
      case _Mode.browser:
        return LinuxWebView.html(
          html: widget.html,
          captureKey: widget.captureKey,
          reason: _browserReason,
        );
      case _Mode.failed:
        return LinuxWebView.html(
          html: widget.html,
          captureKey: widget.captureKey,
          reason: HtmlFallbackReason.serverFailed,
        );
      case _Mode.starting:
        return _frame(context, const SizedBox.expand());
      case _Mode.linuxInline:
        if (pageUrl == null) return _frame(context, const SizedBox.expand());
        // A native GTK overlay: no rounded clip, no RepaintBoundary capture.
        return LinuxInlineArtifactView(
          key: ValueKey<Uri?>(_pageUrl),
          pageUrl: pageUrl,
          ownsUrl: _ownsUrl,
          onFailed: _onLinuxViewFailed,
          preview: _preview,
        );
      case _Mode.inline:
        if (pageUrl == null) return _frame(context, const SizedBox.expand());
        return _frame(
          context,
          _InAppArtifactView(
            key: ValueKey<Uri?>(_pageUrl),
            pageUrl: pageUrl,
            ownsUrl: _ownsUrl,
            onLoading: () {
              if (mounted && pageUrl == _pageUrl) _detach?.call();
            },
            onReady: (controller) {
              if (!mounted || pageUrl != _pageUrl) return;
              _detach?.call();
              _detach = _preview?.attachNative(
                (source) => controller.evaluateJavascript(source: source),
                sandboxed: true,
              );
            },
          ),
        );
    }
  }

  Widget _frame(BuildContext context, Widget child) {
    final iconFg = Theme.of(context).resolvedIconColor;
    return RepaintBoundary(
      key: widget.captureKey,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: iconFg.withValues(alpha: 0.15)),
          borderRadius: BorderRadius.circular(8),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

/// Android, iOS, macOS, Windows.
class _InAppArtifactView extends StatelessWidget {
  const _InAppArtifactView({
    super.key,
    required this.pageUrl,
    required this.ownsUrl,
    required this.onLoading,
    required this.onReady,
  });

  final Uri pageUrl;
  final bool Function(Uri url) ownsUrl;
  final VoidCallback onLoading;
  final ValueChanged<InAppWebViewController> onReady;

  static final InAppWebViewSettings _settings = InAppWebViewSettings(
    javaScriptEnabled: true,
    javaScriptCanOpenWindowsAutomatically: false,
    supportMultipleWindows: false,
    // Without this flag shouldOverrideUrlLoading is never called.
    useShouldOverrideUrlLoading: true,
    // No persistent cookies, cache or storage (Android/iOS/macOS).
    incognito: true,
    cacheEnabled: false,
    thirdPartyCookiesEnabled: false,
    allowFileAccess: false,
    allowContentAccess: false,
    allowFileAccessFromFileURLs: false,
    allowUniversalAccessFromFileURLs: false,
    mediaPlaybackRequiresUserGesture: true,
    geolocationEnabled: false,
    isInspectable: false,
    supportZoom: true,
    transparentBackground: false,
  );

  @override
  Widget build(BuildContext context) {
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri.uri(pageUrl)),
      initialSettings: _settings,
      onLoadStart: (_, _) => onLoading(),
      onLoadStop: (controller, url) {
        if (url?.uriValue == pageUrl) onReady(controller);
      },
      shouldOverrideUrlLoading: (controller, action) async {
        final Uri? url = action.request.url?.uriValue;
        if (artifactNavigationAllowed(url, ownsUrl)) {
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
