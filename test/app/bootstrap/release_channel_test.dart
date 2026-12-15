import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/app/bootstrap/release_channel.dart';

ReleaseVersion v(String s) => ReleaseVersion.tryParse(s)!;

Map<String, dynamic> release(
  String tag, {
  bool prerelease = false,
  bool draft = false,
}) => {
  'tag_name': tag,
  'prerelease': prerelease,
  'draft': draft,
  'assets': [
    {
      'name': 'chuk_chat-$tag-android-arm64-v8a.apk',
      'browser_download_url': 'https://example.invalid/$tag.apk',
    },
  ],
};

void main() {
  group('ReleaseVersion.tryParse', () {
    test('reads stable, nightly and old pre tags', () {
      expect(v('v1.0.115').isStable, isTrue);
      expect(v('1.0.115').toString(), '1.0.115');
      expect(v('v1.0.116-nightly.3').nightly, 3);
      expect(v('v1.0.116-nightly.3').channel, ReleaseChannel.nightly);
      expect(v('v1.0.113-pre.2').pre, 2);
      expect(v('v1.0.113-pre.2').channel, isNull);
    });

    test('refuses other shapes', () {
      for (final s in ['', 'v1.0', 'v1.0.1-rc.1', '1.0.1+5', 'latest']) {
        expect(ReleaseVersion.tryParse(s), isNull, reason: s);
      }
    });
  });

  group('ordering', () {
    test('a nightly sorts above the last stable and below its own stable', () {
      expect(v('v1.0.116-nightly.1') > v('v1.0.115'), isTrue);
      expect(v('v1.0.116-nightly.9') < v('v1.0.116'), isTrue);
      expect(v('v1.0.116') < v('v1.0.117-nightly.1'), isTrue);
    });

    test('nightly numbers compare as integers', () {
      expect(v('v1.0.116-nightly.10') > v('v1.0.116-nightly.9'), isTrue);
    });

    test('old pre tags sort below nightlies of the same base', () {
      expect(v('v1.0.115-pre.5') < v('v1.0.115-nightly.1'), isTrue);
      expect(v('v1.0.115-pre.5') < v('v1.0.115'), isTrue);
    });
  });

  group('Android versionCode', () {
    test('stable codes keep the existing formula', () {
      expect(v('v1.0.109').androidVersionCode, 100109);
      expect(v('v2.3.4').androidVersionCode, 203004);
    });

    test('codes never go down along the release order', () {
      final order = [
        'v1.0.115',
        'v1.0.116-nightly.1',
        'v1.0.116-nightly.2',
        'v1.0.116-nightly.3',
        'v1.0.116',
        'v1.0.117-nightly.1',
        'v1.0.117',
        'v1.1.0-nightly.1',
        'v1.1.0',
      ].map(v).toList();
      for (var i = 1; i < order.length; i++) {
        expect(order[i] > order[i - 1], isTrue, reason: '${order[i]}');
        expect(
          order[i].androidVersionCode,
          greaterThanOrEqualTo(order[i - 1].androidVersionCode),
          reason: '${order[i - 1]} -> ${order[i]}',
        );
      }
    });

    test('nightly installs over the last stable (higher code)', () {
      expect(
        v('v1.0.116-nightly.1').androidVersionCode,
        greaterThan(v('v1.0.115').androidVersionCode),
      );
    });

    test('stable installs over a nightly of its version (equal code)', () {
      expect(
        v('v1.0.116').androidVersionCode,
        v('v1.0.116-nightly.7').androidVersionCode,
      );
    });

    test('nightly installs over nightly (equal code)', () {
      expect(
        v('v1.0.116-nightly.2').androidVersionCode,
        v('v1.0.116-nightly.1').androidVersionCode,
      );
    });

    test('the largest code stays below the documented ceiling', () {
      // CLAUDE.md: the base code must stay under 2 100 000.
      expect(v('v20.99.999').androidVersionCode, lessThan(2100000));
    });
  });

  group('installedReleaseVersion', () {
    test('a release build uses its tag', () {
      expect(
        installedReleaseVersion('1.0.116', releaseTag: 'v1.0.116-nightly.4'),
        v('v1.0.116-nightly.4'),
      );
    });

    test('a local build falls back to the package version', () {
      expect(installedReleaseVersion('1.0.115', releaseTag: ''), v('1.0.115'));
    });
  });

  group('pickUpdate', () {
    final releases = <dynamic>[
      release('v1.0.117-nightly.2', prerelease: true),
      release('v1.0.117-nightly.1', prerelease: true),
      release('v1.0.116'),
      release('v1.0.116-nightly.5', prerelease: true),
      release('v1.0.115'),
      release('v1.0.115-pre.1', prerelease: true),
      release('v1.0.118', draft: true),
    ];

    test('stable sees only stable releases', () {
      final pick = pickUpdate(
        releases,
        channel: ReleaseChannel.stable,
        installed: v('1.0.115'),
      );
      expect(pick?.tag, 'v1.0.116');
    });

    test('stable on the newest stable sees nothing', () {
      expect(
        pickUpdate(
          releases,
          channel: ReleaseChannel.stable,
          installed: v('1.0.116'),
        ),
        isNull,
      );
    });

    test('stable skips a stable-shaped tag marked pre-release', () {
      final pick = pickUpdate(
        [release('v1.0.116', prerelease: true)],
        channel: ReleaseChannel.stable,
        installed: v('1.0.115'),
      );
      expect(pick, isNull);
    });

    test('nightly sees the newest nightly', () {
      final pick = pickUpdate(
        releases,
        channel: ReleaseChannel.nightly,
        installed: v('v1.0.117-nightly.1'),
      );
      expect(pick?.tag, 'v1.0.117-nightly.2');
      expect(pick?.version.channel, ReleaseChannel.nightly);
    });

    test('nightly gets the stable when the stable is newer', () {
      final pick = pickUpdate(
        [release('v1.0.116'), release('v1.0.116-nightly.5', prerelease: true)],
        channel: ReleaseChannel.nightly,
        installed: v('v1.0.116-nightly.5'),
      );
      expect(pick?.tag, 'v1.0.116');
      expect(pick?.version.channel, ReleaseChannel.stable);
    });

    test('drafts and old pre-releases are never offered', () {
      final pick = pickUpdate(
        [
          release('v1.0.118', draft: true),
          release('v1.0.119-pre.1', prerelease: true),
        ],
        channel: ReleaseChannel.nightly,
        installed: v('1.0.115'),
      );
      expect(pick, isNull);
    });

    test('the candidate carries the release assets', () {
      final pick = pickUpdate(
        releases,
        channel: ReleaseChannel.stable,
        installed: v('1.0.115'),
      );
      expect(pick?.assets, hasLength(1));
    });
  });

  test('ReleaseChannel.parse defaults to stable', () {
    expect(ReleaseChannel.parse('nightly'), ReleaseChannel.nightly);
    expect(ReleaseChannel.parse('NIGHTLY'), ReleaseChannel.nightly);
    expect(ReleaseChannel.parse(''), ReleaseChannel.stable);
    expect(ReleaseChannel.parse(null), ReleaseChannel.stable);
    expect(ReleaseChannel.parse('beta'), ReleaseChannel.stable);
  });
}
