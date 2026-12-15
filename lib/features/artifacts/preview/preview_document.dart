import 'dart:convert';

/// A whole HTML reply can bypass Markdown, which would otherwise interpret
/// its contents as links, tables, answer blocks or other message tags.
/// Keep ordinary prose with inline markup on the normal Markdown path.
bool isHtmlReply(String text) {
  final String source = text.trim();
  return source.startsWith('<') &&
      source.endsWith('>') &&
      _htmlStart.hasMatch(source) &&
      _htmlEnd.hasMatch(source);
}

final _htmlStart = RegExp(
  r'^<(?:!doctype\s+html|html|head|body|style|script|main|header|article|section|'
  r'div|h[1-6]|p|ol|ul|table|form|button|canvas|svg|details)(?=[\s>])',
  caseSensitive: false,
);
final _htmlEnd = RegExp(r'</[a-z][a-z0-9-]*\s*>$', caseSensitive: false);

/// Return a canonical language before building a preview. This keeps the
/// document allocation and script escaping off the transcript's scroll path.
String? webPreviewLanguage(String language, String source) {
  final String? kind = switch (language.trim().toLowerCase()) {
    'html' || 'htm' => 'html',
    'css' => 'css',
    'js' || 'javascript' => 'javascript',
    '' when isHtmlReply(source) => 'html',
    _ => null,
  };
  return kind == null || source.trim().isEmpty ? null : kind;
}

/// Convert web code to a document for HtmlArtifactView. Always run this in
/// the same sandbox as HTML artifacts, including the network restrictions.
/// Never interpolate the raw contents of a script or stylesheet into a tag
/// body. A literal closing tag in a string would terminate it prematurely.
String? previewDocument(String language, String source) {
  final String? kind = webPreviewLanguage(language, source);
  if (kind == null) return null;
  if (kind == 'html') return source;
  final String literal = jsonEncode(source).replaceAll('<', r'\u003c');
  if (kind == 'css') {
    return '''$_head
<body><script>document.head.appendChild(document.createElement('style')).textContent = $literal;</script>
<main class="container"><article class="card">
<h1 class="title">Heading</h1>
<p>Text with <strong>emphasis</strong> and <a href="#">a link</a>.</p>
<button class="button btn">Button</button>
</article></main></body></html>''';
  }
  return '''$_head
<body><div id="app"></div><script>
(() => {
  const output = document.createElement('pre');
  output.style.whiteSpace = 'pre-wrap';
  output.style.overflowWrap = 'anywhere';
  let remaining = 32768;
  function write(...values) {
    if (remaining <= 0) return;
    const text = values.map(value => {
      if (typeof value !== 'object' || value instanceof Error) return String(value);
      try { return JSON.stringify(value); } catch { return String(value); }
    }).join(' ') + '\\n';
    if (!output.isConnected) document.body.appendChild(output);
    output.append(text.slice(0, remaining));
    remaining -= text.length;
  }
  for (const method of ['log', 'info', 'warn', 'error', 'debug']) console[method] = write;
  window.addEventListener('error', event => write(event.message));
  window.addEventListener('unhandledrejection', event => write(event.reason));
  const script = document.createElement('script');
  script.textContent = $literal;
  document.body.appendChild(script);
})();
</script></body></html>''';
}

const String _head = '''<!doctype html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>:where(body){font:16px/1.5 system-ui,sans-serif;margin:1rem}</style></head>''';
