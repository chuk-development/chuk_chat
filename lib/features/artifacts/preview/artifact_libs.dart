// lib/features/artifacts/preview/artifact_libs.dart
//
// The JavaScript libraries an HTML artifact may use, shipped inside the app.
//
// The artifact page may not reach the network (its CSP has
// `connect-src 'none'` and allows scripts only from the app's own library
// path). So a `<script src="https://cdn...">` would fail. Instead the app
// ships pinned copies of three.js, Chart.js and D3 in `assets/artifact_libs/`
// and rewrites the well-known CDN URLs of these libraries to the local
// copies before the page loads.
//
// The model gets the canonical URLs in its prompt ([artifactLibraryPrompt]).
// They are real jsDelivr URLs of the exact same files, so a page that is
// saved or shared outside the app still works.
//
// Licenses: three.js MIT, Chart.js MIT, D3 ISC. Texts in
// `assets/artifact_libs/LICENSES.txt`.

/// One library file that the app ships.
class ArtifactLibrary {
  const ArtifactLibrary({
    required this.file,
    required this.canonicalUrl,
    required this.matcher,
    required this.description,
  });

  /// File name in `assets/artifact_libs/` and in the served library path.
  final String file;

  /// The URL the model is told to use. A real CDN URL of the same bytes.
  final String canonicalUrl;

  /// Matches the CDN path (host and leading slash removed) of every URL that
  /// is rewritten to this file. Version-tolerant on purpose: a page that asks
  /// for three r140 gets r128, which runs most such pages; a page that is
  /// not rewritten does not load at all.
  final RegExp matcher;

  /// One line for the model prompt.
  final String description;

  String get assetKey => '$kArtifactLibAssetDir/$file';
}

/// Asset folder of the shipped libraries (listed in `pubspec.yaml`).
const String kArtifactLibAssetDir = 'assets/artifact_libs';

/// The shipped libraries. Order matters only for the prompt.
final List<ArtifactLibrary> kArtifactLibraries = <ArtifactLibrary>[
  ArtifactLibrary(
    file: 'three.min.js',
    canonicalUrl:
        'https://cdn.jsdelivr.net/npm/three@0.128.0/build/three.min.js',
    // jsdelivr/unpkg: three@<v>/build/three(.min).js
    // cdnjs:          three.js/<v>/three(.min).js
    matcher: RegExp(
      r'^(?:npm/)?three(?:@[^/]*)?/build/three(?:\.min)?\.js$|'
      r'^ajax/libs/three\.js/[^/]+/three(?:\.min)?\.js$',
    ),
    description: 'three.js r128 (global `THREE`)',
  ),
  ArtifactLibrary(
    file: 'OrbitControls.js',
    canonicalUrl: 'https://cdn.jsdelivr.net/npm/three@0.128.0/examples/js/controls/OrbitControls.js',
    matcher: RegExp(
      r'^(?:npm/)?three(?:@[^/]*)?/examples/js/controls/OrbitControls(?:\.min)?\.js$',
    ),
    description: 'three.js OrbitControls (`THREE.OrbitControls`, load after three.min.js)',
  ),
  ArtifactLibrary(
    file: 'chart.umd.js',
    canonicalUrl:
        'https://cdn.jsdelivr.net/npm/chart.js@4.4.1/dist/chart.umd.js',
    // Versions 3 and 4 only (same API); 2.x has a different options shape.
    // jsdelivr/unpkg: chart.js@<v>/dist/chart(.umd)(.min).js, also the bare
    // package path `npm/chart.js` that jsdelivr resolves to the UMD file.
    // cdnjs:          Chart.js/<v>/chart(.umd)(.min).js
    matcher: RegExp(
      r'^(?:npm/)?chart\.js(?:@[34][^/]*)?(?:/dist/chart(?:\.umd)?(?:\.min)?\.js)?$|'
      r'^ajax/libs/Chart\.js/[34]\.[^/]+/(?:chart|Chart)(?:\.umd)?(?:\.min)?\.js$',
    ),
    description: 'Chart.js 4.4.1 (global `Chart`)',
  ),
  ArtifactLibrary(
    file: 'd3.min.js',
    canonicalUrl: 'https://cdn.jsdelivr.net/npm/d3@7.9.0/dist/d3.min.js',
    // jsdelivr/unpkg: d3@7.x/dist/d3(.min).js, d3js.org/d3.v7(.min).js
    // cdnjs:          d3/7.x/d3(.min).js
    matcher: RegExp(
      r'^(?:npm/)?d3@7[^/]*/dist/d3(?:\.min)?\.js$|'
      r'^ajax/libs/d3/7[^/]*/d3(?:\.min)?\.js$|'
      r'^d3\.v7(?:\.min)?\.js$',
    ),
    description: 'D3 7.9.0 (global `d3`)',
  ),
];

/// CDN hosts whose library URLs are rewritten to the shipped copies.
const Set<String> _kCdnHosts = <String>{
  'cdn.jsdelivr.net',
  'unpkg.com',
  'cdnjs.cloudflare.com',
  'd3js.org',
};

/// The library a CDN [url] names, or null if the app does not ship it.
ArtifactLibrary? libraryForUrl(String url) {
  final Uri? uri = Uri.tryParse(url.trim());
  if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) {
    return null;
  }
  if (!_kCdnHosts.contains(uri.host.toLowerCase())) return null;
  var path = uri.path;
  if (path.startsWith('/')) path = path.substring(1);
  for (final ArtifactLibrary lib in kArtifactLibraries) {
    if (lib.matcher.hasMatch(path)) return lib;
  }
  return null;
}

/// Every absolute CDN URL in the page. The character class has no nested
/// quantifier, so the scan is linear even on a large one-line page.
final RegExp _kCdnUrl = RegExp(
  r'''https?://(?:cdn\.jsdelivr\.net|unpkg\.com|cdnjs\.cloudflare\.com|d3js\.org)/[^\s"'<>`)]+''',
);

/// A `<script ...>` start tag. `[^>]*` cannot backtrack into itself.
final RegExp _kScriptTag = RegExp(r'<script\b[^>]*>', caseSensitive: false);

/// An `integrity="..."` or `crossorigin` attribute inside a tag.
final RegExp _kIntegrityAttr = RegExp(
  r'''\s(?:integrity|crossorigin)(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+))?''',
  caseSensitive: false,
);

/// Rewrites every CDN URL of a shipped library in [html] to
/// `<libBase><file>`. [libBase] must end with a slash.
///
/// In a `<script>` tag whose source was rewritten, `integrity` and
/// `crossorigin` are dropped: the hash of the model's version may not match
/// the shipped file, and a CORS request from the sandboxed (opaque) frame is
/// not needed for a classic script.
String rewriteLibraryUrls(String html, String libBase) {
  if (html.isEmpty) return html;
  String rewriteUrls(String text) => text.replaceAllMapped(_kCdnUrl, (m) {
    final String url = m.group(0) ?? '';
    final ArtifactLibrary? lib = libraryForUrl(url);
    return lib == null ? url : '$libBase${lib.file}';
  });

  final String withTags = html.replaceAllMapped(_kScriptTag, (m) {
    final String tag = m.group(0) ?? '';
    final String rewritten = rewriteUrls(tag);
    if (rewritten == tag) return tag;
    return rewritten.replaceAll(_kIntegrityAttr, '');
  });
  // Script loaders in inline code (`s.src = "https://..."`).
  return rewriteUrls(withTags);
}

/// The prompt lines that tell the model which library URLs work.
String artifactLibraryPrompt() {
  final StringBuffer out = StringBuffer()
    ..writeln(
      'HTML artifacts run offline in a sandbox: no network, no fetch/XHR, '
      'no external images or fonts. Put CSS and JS inline. '
      'Only these script URLs load (use them exactly, as classic '
      '`<script src>` tags, no ES modules or import maps):',
    );
  for (final ArtifactLibrary lib in kArtifactLibraries) {
    out.writeln('  - ${lib.description}: ${lib.canonicalUrl}');
  }
  return out.toString().trimRight();
}
