// lib/app/bootstrap/update_asset.dart

/// How this copy of the app was installed, and so how it updates itself.
enum UpdateInstallKind {
  /// Android: the system package installer opens the APK.
  apk,

  /// Linux AppImage: the app replaces its own file.
  appImage,

  /// Linux `.deb`: apt installs the package after a password prompt.
  deb,

  /// Linux `.rpm`: dnf or zypper installs the package after a password prompt.
  rpm,

  /// Windows, installed with the setup program: the new setup runs silently.
  windowsSetup,
}

/// One downloadable file of a GitHub release.
class UpdateAsset {
  const UpdateAsset({
    required this.name,
    required this.url,
    required this.size,
    required this.sha256,
  });

  final String name;
  final String url;

  /// Size in bytes, as GitHub reports it.
  final int size;

  /// Lower-case hex SHA-256, from the `digest` field of the GitHub API.
  final String sha256;
}

/// Only files of the project's own releases are ever installed.
const String _downloadPrefix =
    'https://github.com/chuk-development/chuk_chat/releases/download/';

final RegExp _safeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._~+-]*$');
final RegExp _sha256Digest = RegExp(r'^sha256:([0-9a-fA-F]{64})$');

/// The end of the file name of the asset for [kind] on [arch] (the values of
/// `getCurrentArch()`), or null when no release has such a file.
String? updateAssetSuffix(
  UpdateInstallKind kind,
  String arch, {
  bool linuxFull = false,
}) {
  final variant = linuxFull ? '-full' : '';
  switch (kind) {
    case UpdateInstallKind.apk:
      return switch (arch) {
        'arm64' => '-android-arm64-v8a.apk',
        'arm' => '-android-armeabi-v7a.apk',
        'x64' => '-android-x86_64.apk',
        _ => null,
      };
    case UpdateInstallKind.deb:
      return switch (arch) {
        'x64' => '-linux-amd64$variant.deb',
        'arm64' => '-linux-arm64$variant.deb',
        _ => null,
      };
    case UpdateInstallKind.rpm:
      return switch (arch) {
        'x64' => '-linux-x86_64$variant.rpm',
        'arm64' => '-linux-aarch64$variant.rpm',
        _ => null,
      };
    case UpdateInstallKind.appImage:
      return switch (arch) {
        'x64' => '-linux-x86_64$variant.AppImage',
        'arm64' => '-linux-aarch64$variant.AppImage',
        _ => null,
      };
    case UpdateInstallKind.windowsSetup:
      // Windows on ARM runs the x64 build too.
      return '-windows-x64-setup.exe';
  }
}

/// Finds the file in [assets] (the raw `assets` list of a GitHub release)
/// that this install can update from. An asset without a SHA-256 digest, or
/// from another place than the project's releases, is not used.
UpdateAsset? pickUpdateAsset(
  List<dynamic> assets, {
  required UpdateInstallKind kind,
  required String arch,
  bool linuxFull = false,
}) {
  final suffix = updateAssetSuffix(kind, arch, linuxFull: linuxFull);
  if (suffix == null) return null;
  for (final raw in assets) {
    if (raw is! Map<String, dynamic>) continue;
    final name = raw['name'];
    final url = raw['browser_download_url'];
    final size = raw['size'];
    final digest = raw['digest'];
    if (name is! String || url is! String) continue;
    if (size is! int || size <= 0 || digest is! String) continue;
    if (!name.endsWith(suffix) || !_safeName.hasMatch(name)) continue;
    if (!url.startsWith(_downloadPrefix)) continue;
    final hash = _sha256Digest.firstMatch(digest)?.group(1);
    if (hash == null) continue;
    return UpdateAsset(
      name: name,
      url: url,
      size: size,
      sha256: hash.toLowerCase(),
    );
  }
  return null;
}
