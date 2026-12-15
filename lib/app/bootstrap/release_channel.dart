// lib/app/bootstrap/release_channel.dart

/// Release channels and version ordering for the in-app update check.
///
/// Two channels exist (docs/RELEASES.md):
/// - **Stable**: tags `vX.Y.Z`. What normal users update to.
/// - **Nightly**: tags `vX.Y.Z-nightly.N`, built every night from `master`
///   when it changed. `X.Y.Z` is the NEXT stable version, so a nightly sorts
///   above the last stable and below the stable it leads to.
///
/// The release workflow writes the channel and the tag into the build with
/// `--dart-define=RELEASE_CHANNEL=stable|nightly` and
/// `--dart-define=RELEASE_TAG=<tag>`. A local build has neither and counts
/// as stable.
library;

/// The channel a build or a release belongs to.
enum ReleaseChannel {
  stable,
  nightly;

  /// The name the UI shows.
  String get label => switch (this) {
    ReleaseChannel.stable => 'Stable',
    ReleaseChannel.nightly => 'Nightly',
  };

  static ReleaseChannel parse(String? value) =>
      value?.trim().toLowerCase() == 'nightly'
      ? ReleaseChannel.nightly
      : ReleaseChannel.stable;
}

/// Channel of this build, set by the release workflow.
const String _kReleaseChannelDefine = String.fromEnvironment(
  'RELEASE_CHANNEL',
  defaultValue: 'stable',
);

/// Tag of this build (`v1.0.116-nightly.3`), set by the release workflow.
/// Empty in local builds.
const String kReleaseTag = String.fromEnvironment('RELEASE_TAG');

final ReleaseChannel kReleaseChannel = ReleaseChannel.parse(
  _kReleaseChannelDefine,
);

/// One release version: `X.Y.Z`, `X.Y.Z-nightly.N`, or an old
/// `X.Y.Z-pre.N` (history only; no new pre-releases are cut).
class ReleaseVersion implements Comparable<ReleaseVersion> {
  const ReleaseVersion(
    this.major,
    this.minor,
    this.patch, {
    this.nightly,
    this.pre,
  }) : assert(nightly == null || pre == null);

  final int major;
  final int minor;
  final int patch;

  /// Nightly number N of `-nightly.N`, or null.
  final int? nightly;

  /// Number N of an old `-pre.N` tag, or null.
  final int? pre;

  static final RegExp _pattern = RegExp(
    r'^v?(\d+)\.(\d+)\.(\d+)(?:-(nightly|pre)\.(\d+))?$',
  );

  /// Parses a tag or version string. Returns null for any other shape
  /// (also for a `+build` suffix or an `-rc.1` tag).
  static ReleaseVersion? tryParse(String? value) {
    if (value == null) return null;
    final match = _pattern.firstMatch(value.trim());
    if (match == null) return null;
    final major = int.parse(match.group(1) ?? '0');
    final minor = int.parse(match.group(2) ?? '0');
    final patch = int.parse(match.group(3) ?? '0');
    final kind = match.group(4);
    final number = int.tryParse(match.group(5) ?? '');
    return ReleaseVersion(
      major,
      minor,
      patch,
      nightly: kind == 'nightly' ? number : null,
      pre: kind == 'pre' ? number : null,
    );
  }

  bool get isStable => nightly == null && pre == null;
  bool get isNightly => nightly != null;

  /// Channel of this release. An old `-pre.N` counts as neither channel.
  ReleaseChannel? get channel {
    if (isStable) return ReleaseChannel.stable;
    if (isNightly) return ReleaseChannel.nightly;
    return null;
  }

  /// `X.Y.Z` without a suffix.
  String get base => '$major.$minor.$patch';

  /// Android versionCode before `--split-per-abi` adds `abi * 1000`.
  ///
  /// Same formula as `build-cross-platform.yml`, `build.sh` and
  /// `android/fastlane/Fastfile`: `major*100000 + minor*1000 + patch`.
  /// A nightly gets the code of its base version, which is the NEXT stable.
  /// So nightly N+1 installs over nightly N (equal code), the next stable
  /// installs over every nightly of its version (equal code), and a nightly
  /// installs over the last stable (higher code). Android refuses only a
  /// LOWER code. Stable codes are consecutive integers, so no free code
  /// exists between two stables; a code that grows per night would pass
  /// the next stable and block its install.
  int get androidVersionCode => major * 100000 + minor * 1000 + patch;

  /// Sort order: base version first. For one base version, old `-pre.N`
  /// sorts below `-nightly.N`, and both sort below the stable release.
  @override
  int compareTo(ReleaseVersion other) {
    final byBase = _compareInts(
      [major, minor, patch],
      [other.major, other.minor, other.patch],
    );
    if (byBase != 0) return byBase;
    return _compareInts(_suffixKey, other._suffixKey);
  }

  /// (rank, number): pre = 0, nightly = 1, stable = 2.
  List<int> get _suffixKey {
    final pre = this.pre;
    if (pre != null) return [0, pre];
    final nightly = this.nightly;
    if (nightly != null) return [1, nightly];
    return [2, 0];
  }

  static int _compareInts(List<int> a, List<int> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return a[i].compareTo(b[i]);
    }
    return 0;
  }

  bool operator >(ReleaseVersion other) => compareTo(other) > 0;
  bool operator <(ReleaseVersion other) => compareTo(other) < 0;

  @override
  bool operator ==(Object other) =>
      other is ReleaseVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, nightly, pre);

  @override
  String toString() {
    if (nightly != null) return '$base-nightly.$nightly';
    if (pre != null) return '$base-pre.$pre';
    return base;
  }
}

/// A release from the GitHub API that a build may update to.
class ReleaseCandidate {
  const ReleaseCandidate({
    required this.tag,
    required this.version,
    required this.assets,
  });

  final String tag;
  final ReleaseVersion version;

  /// The raw `assets` list of the GitHub release.
  final List<dynamic> assets;
}

/// The version this build runs. A release build carries its tag
/// ([kReleaseTag]); a local build falls back to the package version.
ReleaseVersion? installedReleaseVersion(
  String packageVersion, {
  String releaseTag = kReleaseTag,
}) =>
    ReleaseVersion.tryParse(releaseTag) ??
    ReleaseVersion.tryParse(packageVersion);

/// Picks the newest release that [installed] on [channel] may update to.
///
/// [releases] is the JSON list of `GET /repos/{owner}/{repo}/releases`.
/// Drafts and tags of another shape are ignored. A stable build sees only
/// stable releases that GitHub does not mark as pre-release. A nightly build
/// sees nightly and stable releases and takes the newest one. Returns null
/// when nothing is newer than [installed].
ReleaseCandidate? pickUpdate(
  List<dynamic> releases, {
  required ReleaseChannel channel,
  required ReleaseVersion installed,
}) {
  ReleaseCandidate? best;
  for (final raw in releases) {
    if (raw is! Map<String, dynamic>) continue;
    if (raw['draft'] == true) continue;
    final tag = raw['tag_name'];
    if (tag is! String) continue;
    final version = ReleaseVersion.tryParse(tag);
    if (version == null) continue;
    final releaseChannel = version.channel;
    if (releaseChannel == null) continue; // old -pre.N
    if (channel == ReleaseChannel.stable) {
      if (releaseChannel != ReleaseChannel.stable) continue;
      if (raw['prerelease'] == true) continue;
    }
    if (!(version > installed)) continue;
    if (best == null || version > best.version) {
      best = ReleaseCandidate(
        tag: tag,
        version: version,
        assets: raw['assets'] as List<dynamic>? ?? const [],
      );
    }
  }
  return best;
}
