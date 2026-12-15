import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/html/artifact_navigation.dart';
import 'package:chuk_chat/features/artifacts/html/linux_webkit_check.dart';

void main() {
  bool owns(Uri url) => url.host == '127.0.0.1' && url.port == 9;

  group('artifactNavigationAllowed', () {
    test('allows the artifact itself and the own server', () {
      expect(artifactNavigationAllowed(null, owns), isTrue);
      expect(
        artifactNavigationAllowed(Uri.parse('about:srcdoc'), owns),
        isTrue,
      );
      expect(
        artifactNavigationAllowed(Uri.parse('data:text/html,x'), owns),
        isTrue,
      );
      expect(
        artifactNavigationAllowed(
          Uri.parse('http://127.0.0.1:9/t/doc/x'),
          owns,
        ),
        isTrue,
      );
    });

    test('blocks the web, files and script URLs', () {
      for (final String url in <String>[
        'https://example.com/?leak=1',
        'http://127.0.0.1:10/t/doc/x',
        'file:///etc/passwd',
        'javascript:alert(1)',
        'intent://x',
      ]) {
        expect(
          artifactNavigationAllowed(Uri.parse(url), owns),
          isFalse,
          reason: url,
        );
      }
    });

    test('only web links are offered', () {
      expect(isOfferableWebLink(Uri.parse('https://example.com')), isTrue);
      expect(isOfferableWebLink(Uri.parse('javascript:x')), isFalse);
      expect(isOfferableWebLink(Uri.parse('file:///x')), isFalse);
      expect(isOfferableWebLink(null), isFalse);
    });
  });

  group('checkLinuxWebKit', () {
    bool check(
      Map<String, String> env,
      Set<String> files, [
      Map<String, List<String>> dirs = const {},
    ]) => checkLinuxWebKit(
      environment: env,
      fileExists: files.contains,
      listDirs: (String p) => dirs[p] ?? const <String>[],
    );

    test('finds the helper on Debian/Ubuntu', () {
      expect(
        check(
          const {},
          {'/usr/lib/x86_64-linux-gnu/webkit2gtk-4.1/WebKitWebProcess'},
          {
            '/usr/lib': ['/usr/lib/x86_64-linux-gnu', '/usr/lib/jvm'],
          },
        ),
        isTrue,
      );
    });

    test('finds the helper on Fedora and Arch', () {
      expect(
        check(const {}, {'/usr/libexec/webkit2gtk-4.1/WebKitWebProcess'}),
        isTrue,
      );
      expect(
        check(const {}, {'/usr/lib/webkit2gtk-4.1/WebKitWebProcess'}),
        isTrue,
      );
    });

    test('is false without the helper', () {
      expect(check(const {}, const {}), isFalse);
    });

    test('the environment overrides the scan', () {
      const Set<String> helper = {
        '/usr/libexec/webkit2gtk-4.1/WebKitWebProcess',
      };
      expect(
        check(const {'CHUK_ARTIFACT_WEBVIEW': 'browser'}, helper),
        isFalse,
      );
      expect(
        check(const {'CHUK_ARTIFACT_WEBVIEW': 'inline'}, const {}),
        isTrue,
      );
    });
  });
}
