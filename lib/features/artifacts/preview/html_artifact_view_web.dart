// lib/features/artifacts/preview/html_artifact_view_web.dart
// Web implementation of HtmlArtifactView.
//
// Renders the user-provided HTML inside a sandboxed <iframe srcdoc>.
// Sandbox value is "allow-scripts" ONLY — crucially NOT
// "allow-same-origin", so scripts cannot read our cookies, local
// storage, or fetch from our origin. The iframe also cannot navigate
// the top frame or auto-open popups.
//
// The iframe holds the same secure wrapper as the native views
// (artifact_wrapper.dart): a CSP with `connect-src 'none'` and the artifact
// in a second sandboxed iframe. The shipped libraries (three.js, Chart.js,
// D3) load from this web app's own assets, not from a CDN.

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import 'package:chuk_chat/features/artifacts/preview/artifact_libs.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_inspector.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_preview_controller.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_wrapper.dart';

/// Matches the native predicate so the test surface is shared.
bool shouldLoadInWebView(Uri? uri) {
  if (uri == null) return true;
  final scheme = uri.scheme.toLowerCase();
  return scheme.isEmpty ||
      scheme == 'about' ||
      scheme == 'data' ||
      scheme == 'blob';
}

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

  /// Unused on web (PNG export of iframe contents is blocked by the
  /// browser sandbox anyway), kept for API parity.
  final GlobalKey? captureKey;

  @override
  State<HtmlArtifactView> createState() => _HtmlArtifactViewState();
}

class _HtmlArtifactViewState extends State<HtmlArtifactView> {
  int _revision = 0;
  final _localPreview = ArtifactPreviewController();
  VoidCallback? _detach;
  StreamSubscription<web.Event>? _loaded;

  ArtifactPreviewController? get _preview =>
      widget.controller ??
      (widget.onElementSelected == null ? null : _localPreview);

  void _release() {
    _revision++;
    _detach?.call();
    _detach = null;
    unawaited(_loaded?.cancel());
    _loaded = null;
  }

  @override
  void didUpdateWidget(covariant HtmlArtifactView old) {
    super.didUpdateWidget(old);
    if (old.html != widget.html ||
        old.controller != widget.controller ||
        (old.onElementSelected == null) != (widget.onElementSelected == null)) {
      _release();
    }
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  /// Absolute URL of the shipped library folder in this web app's assets.
  static String _libBase() {
    final String probe = ui_web.assetManager.getAssetUrl(
      '$kArtifactLibAssetDir/x',
    );
    final String folder = probe.substring(0, probe.length - 1);
    return Uri.base.resolve(folder).toString();
  }

  void _configure(web.HTMLIFrameElement iframe, int revision) {
    if (!mounted || revision != _revision) return;
    final controller = _preview;
    if (controller != null) {
      _loaded = iframe.onLoad.listen((_) {
        if (!mounted || revision != _revision) return;
        _detach?.call();
        _detach = controller.attach((command) => _send(iframe, command));
      });
    }
    iframe
      ..style.border = '0'
      ..style.width = '100%'
      ..style.height = '100%'
      ..setAttribute('sandbox', 'allow-scripts')
      ..setAttribute('referrerpolicy', 'no-referrer')
      ..srcdoc = buildArtifactWrapper(
        artifactHtml: widget.html,
        libBase: _libBase(),
        interactive: controller != null,
      ).toJS;
  }

  // The target has an opaque origin. Transfer a private reply port directly
  // to this iframe. Never listen to messages on the app's global window.
  Future<Object?> _send(
    web.HTMLIFrameElement frame,
    Map<String, String> command,
  ) async {
    final target = frame.contentWindow;
    if (target == null) return null;
    final channel = web.MessageChannel();
    final reply = Completer<String?>();
    try {
      channel.port1.onmessage = ((web.MessageEvent event) {
        if (reply.isCompleted) return;
        final data = event.data;
        reply.complete(
          data != null && data.isA<JSString>()
              ? (data as JSString).toDart
              : null,
        );
      }).toJS;
      target.postMessage(
        jsonEncode(command).toJS,
        '*'.toJS,
        <JSObject>[channel.port2].toJS,
      );
      return await reply.future.timeout(
        Duration(seconds: command['action'] == 'pick' ? 62 : 5),
      );
    } finally {
      channel.port1.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final iconFg = Theme.of(context).resolvedIconColor;
    final revision = _revision;
    final child = Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: iconFg.withValues(alpha: 0.15)),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: HtmlElementView.fromTagName(
        key: ValueKey(revision),
        tagName: 'iframe',
        onElementCreated: (element) =>
            _configure(element as web.HTMLIFrameElement, revision),
      ),
    );
    final controller = _preview;
    final select = widget.onElementSelected;
    if (controller == null || select == null) return child;
    return ArtifactInspector(
      key: ValueKey(revision),
      controller: controller,
      onElementSelected: select,
      child: child,
    );
  }
}
