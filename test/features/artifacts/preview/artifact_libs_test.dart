import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/preview/artifact_libs.dart';

void main() {
  group('libraryForUrl', () {
    test('every canonical URL maps to its own file', () {
      for (final ArtifactLibrary lib in kArtifactLibraries) {
        expect(libraryForUrl(lib.canonicalUrl)?.file, lib.file);
      }
    });

    test('every shipped file is in the asset folder', () {
      for (final ArtifactLibrary lib in kArtifactLibraries) {
        expect(File(lib.assetKey).existsSync(), isTrue, reason: lib.assetKey);
      }
      expect(File('$kArtifactLibAssetDir/LICENSES.txt').existsSync(), isTrue);
    });

    test('maps the usual CDN spellings', () {
      const Map<String, String> cases = <String, String>{
        'https://cdnjs.cloudflare.com/ajax/libs/three.js/r128/three.min.js':
            'three.min.js',
        'https://unpkg.com/three@0.150.0/build/three.min.js': 'three.min.js',
        'https://cdn.jsdelivr.net/npm/three@0.128/examples/js/controls/OrbitControls.js':
            'OrbitControls.js',
        'https://cdn.jsdelivr.net/npm/chart.js': 'chart.umd.js',
        'https://cdn.jsdelivr.net/npm/chart.js@4.4.0/dist/chart.umd.min.js':
            'chart.umd.js',
        'https://cdnjs.cloudflare.com/ajax/libs/Chart.js/4.4.1/chart.umd.js':
            'chart.umd.js',
        'https://cdnjs.cloudflare.com/ajax/libs/d3/7.8.5/d3.min.js':
            'd3.min.js',
        'https://d3js.org/d3.v7.min.js': 'd3.min.js',
      };
      cases.forEach((String url, String file) {
        expect(libraryForUrl(url)?.file, file, reason: url);
      });
    });

    test('leaves other libraries, versions and hosts alone', () {
      for (final String url in <String>[
        'https://cdnjs.cloudflare.com/ajax/libs/Chart.js/2.9.4/Chart.min.js',
        'https://cdn.jsdelivr.net/npm/d3@5/dist/d3.min.js',
        'https://cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js',
        'https://evil.example/npm/three@0.128.0/build/three.min.js',
        'https://cdn.jsdelivr.net/npm/lodash@4/lodash.min.js',
        'ftp://cdn.jsdelivr.net/npm/d3@7.9.0/dist/d3.min.js',
        'not a url',
      ]) {
        expect(libraryForUrl(url), isNull, reason: url);
      }
    });
  });

  group('rewriteLibraryUrls', () {
    const String base = 'http://127.0.0.1:9/tok/lib/';

    test('rewrites script tags and drops integrity and crossorigin', () {
      const String html =
          '<script src="https://cdnjs.cloudflare.com/ajax/libs/three.js/r128/three.min.js" '
          'integrity="sha512-abc" crossorigin="anonymous" referrerpolicy="no-referrer"></script>'
          '<script>new THREE.Scene()</script>';
      final String out = rewriteLibraryUrls(html, base);
      expect(out, contains('src="${base}three.min.js"'));
      expect(out, isNot(contains('integrity')));
      expect(out, isNot(contains('crossorigin')));
      expect(out, contains('referrerpolicy="no-referrer"'));
      expect(out, contains('<script>new THREE.Scene()</script>'));
    });

    test('keeps integrity on a script it did not rewrite', () {
      const String html =
          '<script src="https://cdn.jsdelivr.net/npm/lodash@4/lodash.min.js" integrity="sha-x"></script>';
      expect(rewriteLibraryUrls(html, base), html);
    });

    test('rewrites loader URLs in inline code', () {
      const String html =
          "<script>s.src='https://cdn.jsdelivr.net/npm/d3@7.9.0/dist/d3.min.js';</script>";
      expect(
        rewriteLibraryUrls(html, base),
        "<script>s.src='${base}d3.min.js';</script>",
      );
    });

    test('is fast on a large one-line page', () {
      final String big = 'x' * 2000000;
      final Stopwatch watch = Stopwatch()..start();
      rewriteLibraryUrls('<script src="$big', base);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  test('the prompt lists every canonical URL', () {
    final String prompt = artifactLibraryPrompt();
    for (final ArtifactLibrary lib in kArtifactLibraries) {
      expect(prompt, contains(lib.canonicalUrl));
    }
    expect(prompt, contains('no fetch'));
  });
}
