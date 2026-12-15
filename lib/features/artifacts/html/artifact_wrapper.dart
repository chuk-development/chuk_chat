// lib/features/artifacts/html/artifact_wrapper.dart
//
// The one secure wrapper page that every platform uses to show an HTML
// artifact. Pure Dart, no platform imports, so web and native share it and
// tests can check it directly.
//
// Rules (docs/research/WEBVIEW_ARTIFACTS_2026-12.md, section 4):
//
//  * The artifact runs in `<iframe sandbox="allow-scripts" srcdoc=...>`.
//    No `allow-same-origin`, so it has an opaque origin: no cookies, no
//    storage, no access to the wrapper. No `allow-top-navigation`,
//    `allow-popups` or `allow-forms`.
//  * The wrapper has a CSP with `connect-src 'none'`. A srcdoc frame
//    inherits the CSP of its parent, and the same policy is also put into
//    the artifact's own head as a second layer. The page cannot send data
//    out with fetch, XHR, WebSocket or beacons, and it can load scripts only
//    from the app's own library path (see artifact_libs.dart).
//  * Nothing from the app (tokens, chat content, user data) goes into the
//    page except the artifact itself.

import 'package:chuk_chat/features/artifacts/preview/artifact_libs.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_dom.dart';

/// The Content-Security-Policy for the wrapper and the artifact.
///
/// [libSource] is a CSP source expression for the library path, for example
/// `http://127.0.0.1:41234/<token>/lib/`. A trailing slash makes it a path
/// prefix, so only the library files match, not the whole origin.
///
/// [forHeader] adds `frame-ancestors 'none'`, which a `<meta>` CSP ignores.
String artifactCsp({required String libSource, bool forHeader = false}) {
  final List<String> directives = <String>[
    "default-src 'none'",
    "script-src 'unsafe-inline' 'unsafe-eval' 'wasm-unsafe-eval' blob: $libSource",
    "style-src 'unsafe-inline'",
    'img-src data: blob:',
    'font-src data:',
    'media-src data: blob:',
    "connect-src 'none'",
    'worker-src blob:',
    'frame-src data: blob: about:',
    "form-action 'none'",
    "base-uri 'none'",
    if (forHeader) "frame-ancestors 'none'",
  ];
  return directives.join('; ');
}

/// Escapes [value] for a double-quoted HTML attribute.
String escapeHtmlAttribute(String value) =>
    value.replaceAll('&', '&amp;').replaceAll('"', '&quot;');

/// `<!doctype ...>` at the start of a page (after optional whitespace/BOM).
final RegExp _kLeadingDoctype = RegExp(
  r'^﻿?\s*<!doctype[^>]*>',
  caseSensitive: false,
);

/// Puts a CSP `<meta>` at the top of the artifact page.
///
/// It goes after the doctype (a tag before the doctype switches the page to
/// quirks mode). The HTML parser then opens `<head>` for it, and the page's
/// own `<html>`/`<head>` tags merge into those elements. Extra CSPs only
/// restrict, so a policy that the page brings itself cannot widen this one.
String injectCspMeta(
  String artifactHtml,
  String csp, {
  bool interactive = false,
}) {
  final String meta =
      '<meta http-equiv="Content-Security-Policy" '
      'content="${escapeHtmlAttribute(csp)}">'
      '${interactive ? artifactInspectorScript : ''}';
  final Match? doctype = _kLeadingDoctype.firstMatch(artifactHtml);
  if (doctype == null) return '$meta$artifactHtml';
  return '${artifactHtml.substring(0, doctype.end)}$meta'
      '${artifactHtml.substring(doctype.end)}';
}

/// Builds the wrapper document around [artifactHtml].
///
/// [libBase] is the URL prefix of the shipped libraries (ends with `/`);
/// CDN URLs of those libraries in the artifact are rewritten to it.
/// [libSource] is the CSP source for the same path (normally equal to
/// [libBase]).
String buildArtifactWrapper({
  required String artifactHtml,
  required String libBase,
  String? libSource,
  bool interactive = false,
}) {
  final String csp = artifactCsp(libSource: libSource ?? libBase);
  final String page = injectCspMeta(
    rewriteLibraryUrls(artifactHtml, libBase),
    csp,
    interactive: interactive,
  );
  return '<!doctype html>\n'
      '<html><head><meta charset="utf-8">\n'
      '<meta name="viewport" content="width=device-width, initial-scale=1">\n'
      '<meta http-equiv="Content-Security-Policy" '
      'content="${escapeHtmlAttribute(csp)}">\n'
      '<meta name="referrer" content="no-referrer">\n'
      '<title>Artifact</title>\n'
      '<style>html,body{margin:0;padding:0;width:100%;height:100%;'
      'overflow:hidden;background:#fff}'
      'iframe{display:block;border:0;width:100%;height:100%}</style>\n'
      '</head><body>'
      '<iframe sandbox="allow-scripts" referrerpolicy="no-referrer" '
      'title="Artifact" srcdoc="${escapeHtmlAttribute(page)}"></iframe>'
      '${interactive ? artifactWebRelay : ''}'
      '</body></html>\n';
}
