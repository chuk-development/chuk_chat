import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/html/artifact_wrapper.dart';

void main() {
  const String base = 'http://127.0.0.1:9/tok/lib/';

  group('artifactCsp', () {
    test('blocks the network and allows only the library path', () {
      final String csp = artifactCsp(libSource: base);
      expect(csp, contains("connect-src 'none'"));
      expect(csp, contains("default-src 'none'"));
      expect(csp, contains("form-action 'none'"));
      expect(csp, contains("base-uri 'none'"));
      expect(csp, contains('script-src '));
      expect(csp, contains(base));
      expect(csp, isNot(contains('https:')));
      expect(csp, isNot(contains('frame-ancestors')));
      expect(
        artifactCsp(libSource: base, forHeader: true),
        contains("frame-ancestors 'none'"),
      );
    });
  });

  group('buildArtifactWrapper', () {
    test('puts the artifact in a scripts-only sandbox', () {
      final String page = buildArtifactWrapper(
        artifactHtml: '<p>hi</p>',
        libBase: base,
      );
      expect(page, contains('<iframe sandbox="allow-scripts"'));
      expect(page, isNot(contains('allow-same-origin')));
      expect(page, isNot(contains('allow-top-navigation')));
      expect(page, isNot(contains('allow-popups')));
      expect(page, contains('Content-Security-Policy'));
    });

    test('escapes the artifact for the srcdoc attribute', () {
      final String page = buildArtifactWrapper(
        artifactHtml: '<a title="x">a&b</a>"><script>alert(1)</script>',
        libBase: base,
      );
      final String srcdoc = RegExp(r'srcdoc="([^"]*)"').firstMatch(page)![1]!;
      expect(srcdoc, contains('&quot;x&quot;'));
      expect(srcdoc, contains('a&amp;b'));
      // Only one srcdoc attribute: the quote in the artifact did not end it.
      expect('srcdoc='.allMatches(page).length, 1);
    });

    test('rewrites library URLs in the artifact', () {
      final String page = buildArtifactWrapper(
        artifactHtml: '<script src="https://cdn.jsdelivr.net/npm/d3@7.9.0/dist/d3.min.js"></script>',
        libBase: base,
      );
      expect(page, contains('${base}d3.min.js'));
      expect(page, isNot(contains('cdn.jsdelivr.net')));
    });
  });

  group('injectCspMeta', () {
    test('goes after the doctype', () {
      final String out = injectCspMeta('<!DOCTYPE html><html></html>', 'x');
      expect(
        out,
        startsWith(
          '<!DOCTYPE html><meta http-equiv="Content-Security-Policy" content="x">',
        ),
      );
    });

    test('goes first without a doctype', () {
      expect(
        injectCspMeta('<p>x</p>', "a 'b'"),
        '<meta http-equiv="Content-Security-Policy" content="a \'b\'"><p>x</p>',
      );
    });
  });
}
