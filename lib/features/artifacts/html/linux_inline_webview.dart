// lib/features/artifacts/html/linux_inline_webview.dart
//
// Inline HTML artifact view on Linux: the system WebKitGTK 4.1 through
// webview_all_linux. The view is a native GTK widget in a GtkOverlay above
// the Flutter surface, not a texture. So Flutter cannot clip it to rounded
// corners or draw menus above it; the artifact panel keeps it as a plain
// rectangle.
//
// Settings: ephemeral WebKit context (no cookies, cache or storage on disk),
// no file access, no downloads, no developer tools, no automatic windows.
// The page comes from the app's loopback server (ArtifactLocalServer), so it
// gets the wrapper's CSP header.
//
// When the view fails to start (no WebKit helper, process crash), it calls
// [onFailed] and the parent shows the browser fallback.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_all_linux/webview_all_linux.dart';
import 'package:webview_platform_interface/webview_platform_interface.dart';

import 'package:chuk_chat/features/artifacts/html/artifact_navigation.dart';
import 'package:chuk_chat/features/artifacts/html/linux_preview_surface.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_preview_controller.dart';

class LinuxInlineArtifactView extends StatefulWidget {
  const LinuxInlineArtifactView({
    super.key,
    required this.pageUrl,
    required this.ownsUrl,
    required this.onFailed,
    this.preview,
    this.background = Colors.white,
  });

  /// What the view shows before the page paints. Home passes the theme
  /// background, so dark mode never flashes white.
  final Color background;

  /// The wrapper page on the loopback server.
  final Uri pageUrl;

  /// True for URLs of the app's own loopback server.
  final bool Function(Uri url) ownsUrl;

  /// Called once when the native view cannot be used.
  final ValueChanged<Object> onFailed;
  final ArtifactPreviewController? preview;

  @override
  State<LinuxInlineArtifactView> createState() =>
      _LinuxInlineArtifactViewState();
}

class _LinuxInlineArtifactViewState extends State<LinuxInlineArtifactView> {
  LinuxWebViewController? _controller;
  VoidCallback? _detach;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    try {
      final LinuxWebViewController controller = PreviewWebViewController(
        const LinuxWebViewControllerCreationParams(
          incognito: true,
          developerExtrasEnabled: false,
          downloadsEnabled: false,
          javascriptCanOpenWindowsAutomatically: false,
          allowFileAccessFromFileUrls: false,
          allowUniversalAccessFromFileUrls: false,
          mediaPlaybackRequiresUserGesture: true,
        ),
      );
      _controller = controller;
      unawaited(_configure(controller));
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _configure(LinuxWebViewController controller) async {
    try {
      final LinuxNavigationDelegate delegate = LinuxNavigationDelegate(
        const LinuxNavigationDelegateCreationParams(),
      );
      await delegate.setOnPageStarted((_) => _detach?.call());
      await delegate.setOnPageFinished((url) {
        if (!mounted || _failed || url != widget.pageUrl.toString()) return;
        _detach?.call();
        _detach = widget.preview?.attachNative(
          controller.runJavaScriptReturningResult,
          sandboxed: true,
        );
      });
      await delegate.setOnNavigationRequest((NavigationRequest request) {
        if (!mounted || _failed) return NavigationDecision.prevent;
        final Uri? url = Uri.tryParse(request.url);
        if (artifactNavigationAllowed(url, widget.ownsUrl)) {
          return NavigationDecision.navigate;
        }
        if (url != null && mounted) offerExternalLink(context, url);
        return NavigationDecision.prevent;
      });
      await controller.setPlatformNavigationDelegate(delegate);
      await controller.setOnProcessFailed((WebViewProcessFailure failure) {
        _fail(StateError('WebKit process failed: $failure'));
      });
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(widget.background);
      if (!mounted || _failed) return;
      await controller.loadRequest(LoadRequestParams(uri: widget.pageUrl));
    } catch (e) {
      _fail(e);
    }
  }

  void _fail(Object error) {
    if (!mounted || _failed) return;
    _failed = true;
    _detach?.call();
    if (kDebugMode) {
      debugPrint('Linux artifact WebView failed: ${error.runtimeType}');
    }
    // A missing plugin can fail synchronously in initState while the
    // parent is still building. Let it switch to its fallback afterwards.
    scheduleMicrotask(() {
      if (mounted) widget.onFailed(error);
    });
  }

  @override
  void dispose() {
    _detach?.call();
    final LinuxWebViewController? controller = _controller;
    _controller = null;
    if (controller != null) {
      unawaited(controller.dispose().catchError((Object _) {}));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final LinuxWebViewController? controller = _controller;
    if (_failed || controller == null) return const SizedBox.expand();
    return LinuxPreviewSurface(controller: controller);
  }
}
