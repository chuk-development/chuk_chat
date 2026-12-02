// lib/widgets/artifact_html/linux_webkit_check.dart
//
// Run-time check for the inline HTML artifact view on Linux.
//
// The inline view uses the system WebKitGTK 4.1 (package webview_all_linux).
// The library itself is linked into the app, so when the app runs, the
// library is there. What can still be missing is WebKit's helper process
// (WebKitWebProcess): an AppImage that carries the library on a system
// without WebKitGTK, or a stripped container. Without the helper the view
// stays blank, so the app opens the page in the system browser instead.
//
// Override for tests and for broken GPU setups:
//   CHUK_ARTIFACT_WEBVIEW=browser   always use the browser fallback
//   CHUK_ARTIFACT_WEBVIEW=inline    skip the check

import 'dart:io';

/// The folders where distributions put `webkit2gtk-4.1/WebKitWebProcess`.
/// `<libdir>/<triplet>/` folders (Debian, Ubuntu) are found by a scan.
const List<String> _kLibRoots = <String>[
  '/usr/libexec',
  '/usr/lib',
  '/usr/lib64',
  '/usr/local/libexec',
  '/usr/local/lib',
  '/app/libexec', // Flatpak, library built into the app
  '/app/lib',
];

const String _kHelperRelative = 'webkit2gtk-4.1/WebKitWebProcess';

bool? _cached;

/// Result of the check, cached for the process lifetime.
bool linuxInlineWebViewAvailable() => _cached ??= checkLinuxWebKit(
  environment: Platform.environment,
  fileExists: (String p) => File(p).existsSync(),
  listDirs: _listDirs,
);

List<String> _listDirs(String path) {
  try {
    return Directory(path)
        .listSync(followLinks: false)
        .whereType<Directory>()
        .map((Directory d) => d.path)
        .toList();
  } catch (_) {
    return const <String>[];
  }
}

/// The pure check. Injected IO so tests can run it.
bool checkLinuxWebKit({
  required Map<String, String> environment,
  required bool Function(String path) fileExists,
  required List<String> Function(String path) listDirs,
}) {
  final String mode = (environment['CHUK_ARTIFACT_WEBVIEW'] ?? '')
      .trim()
      .toLowerCase();
  if (mode == 'browser' || mode == 'off') return false;
  if (mode == 'inline' || mode == 'on') return true;
  for (final String root in _kLibRoots) {
    if (fileExists('$root/$_kHelperRelative')) return true;
    // Debian/Ubuntu: /usr/lib/x86_64-linux-gnu/webkit2gtk-4.1/...
    if (root.endsWith('/lib')) {
      for (final String dir in listDirs(root)) {
        if (!dir.contains('-linux-')) continue;
        if (fileExists('$dir/$_kHelperRelative')) return true;
      }
    }
  }
  return false;
}
