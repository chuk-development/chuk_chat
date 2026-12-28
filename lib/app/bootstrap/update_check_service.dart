// lib/app/bootstrap/update_check_service.dart

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/app/bootstrap/app_updater.dart';
import 'package:chuk_chat/app/bootstrap/release_channel.dart';
import 'package:chuk_chat/app/bootstrap/update_asset.dart';
import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/core/platform/arch_helper.dart';
import 'package:chuk_chat/core/platform/io_helper.dart';

/// Checks for app updates via the GitHub Releases API.
/// Compares the installed version against the releases of this build's
/// channel ([kReleaseChannel], docs/RELEASES.md) and provides a
/// platform-specific direct download URL.
class UpdateCheckService {
  const UpdateCheckService._();

  static const String _owner = 'chuk-development';
  static const String _repo = 'chuk_chat';

  /// The newest releases, stable and nightly. Seven nightlies are kept, so
  /// the newest stable is always in the first page.
  static const String _apiUrl =
      'https://api.github.com/repos/$_owner/$_repo/releases?per_page=30';

  /// The answer has about 800 KB before compression. 5 seconds were too short
  /// for a slow connection, and then the app never found an update.
  static const Duration _httpTimeout = Duration(seconds: 20);

  /// Minimum interval between automatic checks (4 hours).
  static const Duration _checkInterval = Duration(hours: 4);

  /// Linux ships two flavours: the default "slim" AppImage/deb/rpm (no
  /// WebView backend, ~25 MB) and the `-full` variant that bundles CEF
  /// for real artifact rendering (~210 MB). `build-cross-platform.yml`
  /// passes `--dart-define=LINUX_VARIANT=full` from the `-full` jobs, so
  /// an installed full build always updates to a full build and never
  /// downgrades the user to the slim AppImage.
  static const String _linuxVariant = String.fromEnvironment(
    'LINUX_VARIANT',
    defaultValue: 'slim',
  );

  static bool get _isLinuxFull =>
      !kIsWeb && Platform.isLinux && _linuxVariant == 'full';

  /// Reactive notifier — widgets listen to this for update availability.
  static final ValueNotifier<UpdateInfo?> updateAvailable =
      ValueNotifier<UpdateInfo?>(null);

  static DateTime? _lastCheckTime;
  static bool _isChecking = false;

  /// Check for updates. Skips if checked recently (< 4 hours).
  /// Call this at app startup and when settings page is opened.
  static Future<void> checkForUpdate({bool force = false}) async {
    if (_isChecking) return;

    // Skip on web — web updates via Dokploy automatically
    if (kIsWeb) return;

    // A store build gets its updates from the store.
    if (Platform.isAndroid && !kFeatureSelfUpdate) return;

    // Respect check interval unless forced
    if (!force && _lastCheckTime != null) {
      final elapsed = DateTime.now().difference(_lastCheckTime!);
      if (elapsed < _checkInterval) return;
    }

    _isChecking = true;

    try {
      final response = await http
          .get(
            Uri.parse(_apiUrl),
            headers: {'Accept': 'application/vnd.github.v3+json'},
          )
          .timeout(_httpTimeout);

      if (response.statusCode != 200) {
        if (kDebugMode) {
          debugPrint(
            '[UpdateCheck] GitHub API returned ${response.statusCode}',
          );
        }
        return;
      }

      final releases = jsonDecode(response.body);
      if (releases is! List<dynamic>) return;

      // Get installed version
      final packageInfo = await PackageInfo.fromPlatform();
      final localVersion = packageInfo.version;
      final installed = installedReleaseVersion(localVersion);
      if (installed == null) return;

      final candidate = pickUpdate(
        releases,
        channel: kReleaseChannel,
        installed: installed,
      );

      if (candidate != null) {
        // Find the direct download URL for this platform/arch
        final downloadUrl = _findDownloadUrl(candidate.assets);
        final installKind = AppUpdater.instance.installKind;
        final asset = installKind == null
            ? null
            : pickUpdateAsset(
                candidate.assets,
                kind: installKind,
                arch: getCurrentArch(),
                linuxFull: _isLinuxFull,
              );
        final releasePage =
            'https://github.com/$_owner/$_repo/releases/tag/${candidate.tag}';

        updateAvailable.value = UpdateInfo(
          currentVersion: installed.toString(),
          latestVersion: candidate.version.toString(),
          downloadUrl: downloadUrl,
          releasePageUrl: releasePage,
          asset: asset,
          channel: candidate.version.channel ?? ReleaseChannel.stable,
        );

        if (kDebugMode) {
          debugPrint(
            '[UpdateCheck] Update available: $installed -> '
            '${candidate.version} (${kReleaseChannel.name} build)',
          );
        }
      } else {
        // Clear any previous update notification
        updateAvailable.value = null;
        unawaited(AppUpdater.instance.cleanUp());
        if (kDebugMode) {
          debugPrint('[UpdateCheck] Up to date ($installed)');
        }
      }

      _lastCheckTime = DateTime.now();
    } on TimeoutException {
      _lastCheckTime = DateTime.now(); // Prevent rapid retries on failure
      if (kDebugMode) {
        debugPrint('[UpdateCheck] Timeout');
      }
    } catch (e) {
      _lastCheckTime = DateTime.now(); // Prevent rapid retries on failure
      if (kDebugMode) {
        debugPrint('[UpdateCheck] Failed: $e');
      }
    } finally {
      _isChecking = false;
    }
  }

  /// Find the best matching download URL for the current platform and architecture.
  static String? _findDownloadUrl(List<dynamic> assets) {
    final assetNames = <String, String>{};
    for (final asset in assets) {
      if (asset is Map<String, dynamic>) {
        final name = asset['name'] as String?;
        final url = asset['browser_download_url'] as String?;
        if (name != null && url != null) {
          assetNames[name.toLowerCase()] = url;
        }
      }
    }

    if (assetNames.isEmpty) return null;

    // On Linux the release carries BOTH slim and `-full` artifacts
    // (`…-linux-amd64.deb` vs `…-linux-amd64-full.deb`). A substring
    // match for `linux-amd64` would accept either, so slim installs
    // would get auto-upgraded to the CEF bundle and vice versa. Filter
    // the candidate set by variant up front.
    final filteredAssets = !kIsWeb && Platform.isLinux
        ? Map<String, String>.fromEntries(
            assetNames.entries.where((e) {
              final isFullAsset = e.key.contains('-full');
              return _isLinuxFull ? isFullAsset : !isFullAsset;
            }),
          )
        : assetNames;

    if (filteredAssets.isEmpty) return null;

    // Determine what asset pattern to look for based on platform + arch
    final patterns = _getAssetPatterns();

    for (final pattern in patterns) {
      for (final entry in filteredAssets.entries) {
        if (entry.key.contains(pattern)) {
          return entry.value;
        }
      }
    }

    return null;
  }

  /// Get ordered list of asset name patterns to match for the current platform.
  /// First match wins — most specific patterns come first.
  /// Uses dart:ffi Abi for architecture detection (via arch_helper.dart).
  static List<String> _getAssetPatterns() {
    final arch = getCurrentArch(); // From arch_helper.dart

    if (Platform.isAndroid) {
      switch (arch) {
        case 'arm64':
          return ['android-armv8', 'android-arm64', 'android'];
        // The release names its APKs by ABI: arm64-v8a, armeabi-v7a,
        // x86_64. 'android-arm' alone would also match the arm64 file, so
        // the ABI's own name comes first.
        case 'arm':
          return ['android-armeabi', 'android-armv7', 'android-arm', 'android'];
        case 'x64':
          return ['android-x86_64', 'android-x64', 'android'];
        default:
          return ['android-armv8', 'android'];
      }
    }
    if (Platform.isLinux) {
      if (_isLinuxFull) {
        if (arch == 'arm64') {
          return [
            'linux-arm64-full.deb',
            'linux-aarch64-full.appimage',
            'linux-arm64-full',
            'linux-aarch64-full',
          ];
        }
        return [
          'linux-amd64-full.deb',
          'linux-x86_64-full.appimage',
          'linux-x86_64-full.rpm',
          'linux-amd64-full',
          'linux-x86_64-full',
        ];
      }
      if (arch == 'arm64') {
        return [
          'linux-arm64.deb',
          'linux-aarch64.appimage',
          'linux-arm64',
          'linux-aarch64',
        ];
      }
      // x86_64 default
      return [
        'linux-amd64.deb',
        'linux-x86_64.appimage',
        'linux-x86_64.rpm',
        'linux-amd64',
        'linux-x86_64',
      ];
    }
    if (Platform.isWindows) {
      return ['windows-x64-setup.exe', 'windows-x64-portable.zip', 'windows'];
    }
    if (Platform.isMacOS) {
      return ['macos.dmg', 'macos'];
    }
    if (Platform.isIOS) {
      return ['ios'];
    }
    return [];
  }

  /// Opens the download in the browser. Only for an install that cannot
  /// update itself, or when the update in the app failed (`AppUpdater`).
  /// Falls back to the release page if no direct download is available.
  static Future<void> launchDownload() async {
    final info = updateAvailable.value;
    if (info == null) return;

    final url = info.downloadUrl ?? info.releasePageUrl;
    final uri = Uri.parse(url);

    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (kDebugMode) {
        debugPrint('[UpdateCheck] Could not launch $url');
      }
    }
  }

  /// Dismiss the update notification (user chose to skip).
  static void dismiss() {
    updateAvailable.value = null;
  }
}

/// Information about an available update.
class UpdateInfo {
  final String currentVersion;
  final String latestVersion;

  /// Direct download URL for the current platform's asset, or null. The
  /// browser opens it when the app cannot update itself.
  final String? downloadUrl;

  /// URL to the GitHub releases page (always available).
  final String releasePageUrl;

  /// The file the app downloads and installs itself (`AppUpdater`), or null
  /// when this install cannot do that.
  final UpdateAsset? asset;

  /// Channel of the offered release. A nightly build can be offered a
  /// stable release when that one is newer.
  final ReleaseChannel channel;

  const UpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.downloadUrl,
    required this.releasePageUrl,
    this.asset,
    this.channel = ReleaseChannel.stable,
  });
}
