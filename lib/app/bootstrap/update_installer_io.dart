// lib/app/bootstrap/update_installer_io.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'package:chuk_chat/app/bootstrap/update_asset.dart';
import 'package:chuk_chat/app/bootstrap/update_installer.dart';
import 'package:chuk_chat/app/config/platform_config.dart';

UpdateInstaller? createUpdateInstaller() => IoUpdateInstaller();

typedef ProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Where the `.deb` and the `.rpm` put the app (`scripts/linux_repo/`).
const String _packagedDir = '/opt/chuk-chat/';
const String _packagedBinary = '${_packagedDir}chuk_chat';

/// Finds out how this copy was installed. The arguments are the facts it
/// looks at, so that a test can give its own.
UpdateInstallKind? detectInstallKind({
  required String operatingSystem,
  required String executable,
  required Map<String, String> environment,
  required bool Function(String path) fileExists,
}) {
  switch (operatingSystem) {
    case 'android':
      return kFeatureSelfUpdate ? UpdateInstallKind.apk : null;
    case 'windows':
      // Inno Setup puts its uninstaller next to the app. The portable ZIP
      // has none.
      final dir = executable.substring(0, executable.lastIndexOf(r'\') + 1);
      return fileExists('${dir}unins000.exe')
          ? UpdateInstallKind.windowsSetup
          : null;
    case 'linux':
      if (fileExists('/.flatpak-info')) return null;
      // A terminal or an IDE that is itself an AppImage hands its APPIMAGE
      // variable to every program it starts. Only when this binary runs from
      // the mount of that AppImage is the file ours to replace.
      final appImage = environment['APPIMAGE'] ?? '';
      final appDir = environment['APPDIR'] ?? '';
      if (appImage.isNotEmpty &&
          appDir.isNotEmpty &&
          executable.startsWith('$appDir/')) {
        return UpdateInstallKind.appImage;
      }
      if (!executable.startsWith(_packagedDir)) return null;
      if (fileExists('/var/lib/dpkg/info/chuk-chat.list') ||
          fileExists('/var/lib/dpkg/info/chuk-chat-full.list')) {
        return UpdateInstallKind.deb;
      }
      // Only our packages use this directory, and dpkg does not know it.
      if (fileExists('/usr/bin/rpm')) return UpdateInstallKind.rpm;
      return null;
    default:
      return null;
  }
}

/// The command, without `pkexec`/`sudo`, that installs the package at [path].
List<String> packageInstallCommand(
  UpdateInstallKind kind,
  String path, {
  required bool Function(String path) fileExists,
}) {
  if (kind == UpdateInstallKind.deb) {
    return [
      '/usr/bin/apt-get',
      'install',
      '-y',
      // Wait for another apt run (automatic updates) instead of failing.
      '-o',
      'DPkg::Lock::Timeout=120',
      path,
    ];
  }
  if (fileExists('/usr/bin/dnf')) {
    // The file is checked against its SHA-256. Only the copy in the dnf
    // repository has an rpm signature (docs/LINUX_BUILDS.md).
    return ['/usr/bin/dnf', 'install', '-y', '--nogpgcheck', path];
  }
  if (fileExists('/usr/bin/zypper')) {
    return [
      '/usr/bin/zypper',
      '--non-interactive',
      'install',
      '--allow-unsigned-rpm',
      path,
    ];
  }
  return ['/usr/bin/rpm', '-U', path];
}

class IoUpdateInstaller implements UpdateInstaller {
  IoUpdateInstaller({
    http.Client Function()? clientFactory,
    Future<Directory> Function()? cacheDirectory,
    ProcessRunner? runProcess,
    UpdateInstallKind? kind,
    Map<String, String>? environment,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _cacheDirectory = cacheDirectory ?? getApplicationCacheDirectory,
       _runProcess = runProcess ?? Process.run,
       _kindOverride = kind,
       _environment = environment ?? Platform.environment;

  static const MethodChannel _channel = MethodChannel('chuk/app_update');

  /// No byte for this long means that the connection is dead.
  static const Duration _stallTimeout = Duration(seconds: 30);

  /// `pkexec`: the user closed the password prompt.
  static const int _pkexecDismissed = 126;

  final http.Client Function() _clientFactory;
  final Future<Directory> Function() _cacheDirectory;
  final ProcessRunner _runProcess;
  final UpdateInstallKind? _kindOverride;
  final Map<String, String> _environment;

  static bool _fileExists(String path) {
    try {
      return File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  @override
  late final UpdateInstallKind? kind =
      _kindOverride ??
      detectInstallKind(
        operatingSystem: Platform.operatingSystem,
        executable: Platform.resolvedExecutable,
        environment: _environment,
        fileExists: _fileExists,
      );

  @override
  Future<bool> hasPermission() async {
    if (kind != UpdateInstallKind.apk) return true;
    return await _channel.invokeMethod<bool>('canInstall') ?? false;
  }

  @override
  Future<void> openPermissionSettings() =>
      _channel.invokeMethod<void>('openInstallSettings');

  Future<Directory> _updatesDir() async {
    final cache = await _cacheDirectory();
    return Directory('${cache.path}${Platform.pathSeparator}updates');
  }

  @override
  Future<void> cleanUp() async {
    try {
      final dir = await _updatesDir();
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      if (kDebugMode) debugPrint('[Update] Clean-up failed: $e');
    }
  }

  @override
  Future<String> download(
    UpdateAsset asset, {
    required void Function(double fraction) onProgress,
    required bool Function() isCancelled,
  }) async {
    await cleanUp();
    final client = _clientFactory();
    IOSink? sink;
    File? part;
    try {
      final dir = await _updatesDir();
      await dir.create(recursive: true);
      final target = '${dir.path}${Platform.pathSeparator}${asset.name}';
      part = File('$target.part');

      final response = await client
          .send(http.Request('GET', Uri.parse(asset.url)))
          .timeout(_stallTimeout);
      if (response.statusCode != 200) {
        throw const UpdateException(UpdateFailure.download);
      }

      Digest? digest;
      final hasher = sha256.startChunkedConversion(
        ChunkedConversionSink<Digest>.withCallback((d) => digest = d.single),
      );
      final out = sink = part.openWrite();
      var received = 0;
      // addStream-like back-pressure: flush every few MB, so that a fast
      // connection does not fill the memory of a slow phone.
      var unflushed = 0;
      await for (final chunk in response.stream.timeout(_stallTimeout)) {
        if (isCancelled()) throw const UpdateCancelled();
        received += chunk.length;
        if (received > asset.size) {
          throw const UpdateException(UpdateFailure.checksum);
        }
        hasher.add(chunk);
        out.add(chunk);
        unflushed += chunk.length;
        if (unflushed > 4 * 1024 * 1024) {
          await out.flush();
          unflushed = 0;
        }
        onProgress(received / asset.size);
      }
      hasher.close();
      await out.close();
      sink = null;
      if (isCancelled()) throw const UpdateCancelled();
      if (received != asset.size) {
        throw const UpdateException(UpdateFailure.download);
      }
      if (digest?.toString() != asset.sha256) {
        throw const UpdateException(UpdateFailure.checksum);
      }
      await part.rename(target);
      return target;
    } catch (e) {
      try {
        await sink?.close();
        if (part != null && await part.exists()) await part.delete();
      } catch (_) {
        // The next download deletes the directory.
      }
      if (e is UpdateException || e is UpdateCancelled) rethrow;
      if (kDebugMode) debugPrint('[Update] Download failed: $e');
      throw const UpdateException(UpdateFailure.download);
    } finally {
      client.close();
    }
  }

  @override
  Future<UpdateInstallOutcome> install(String path) async {
    switch (kind) {
      case UpdateInstallKind.apk:
        try {
          await _channel.invokeMethod<void>('install', {'path': path});
        } on PlatformException {
          throw const UpdateException(UpdateFailure.install);
        }
        return UpdateInstallOutcome.handedOver;
      case UpdateInstallKind.appImage:
        return _installAppImage(path);
      case UpdateInstallKind.deb:
      case UpdateInstallKind.rpm:
        return _runAsRoot(
          packageInstallCommand(
            kind ?? UpdateInstallKind.deb,
            path,
            fileExists: _fileExists,
          ),
        );
      case UpdateInstallKind.windowsSetup:
        // The setup needs no administrator (PrivilegesRequired=lowest). It
        // starts the new version itself when it runs silently
        // (build-cross-platform.yml, [Run]).
        try {
          await Process.start(path, const [
            '/SILENT',
            '/SP-',
            '/CLOSEAPPLICATIONS',
            '/NORESTART',
          ], mode: ProcessStartMode.detached);
        } on ProcessException {
          throw const UpdateException(UpdateFailure.install);
        }
        // Windows cannot replace a running program.
        exit(0);
      case null:
        throw const UpdateException(UpdateFailure.install);
    }
  }

  Future<UpdateInstallOutcome> _installAppImage(String path) async {
    final target = _environment['APPIMAGE'] ?? '';
    if (target.isEmpty) throw const UpdateException(UpdateFailure.install);
    // Copy next to the old file, then rename: at no time is there a half
    // AppImage, and the running one keeps its open file.
    final staged = File('$target.update');
    try {
      await File(path).copy(staged.path);
      final chmod = await _runProcess('chmod', ['755', staged.path]);
      if (chmod.exitCode != 0) {
        throw const UpdateException(UpdateFailure.install);
      }
      await staged.rename(target);
      return UpdateInstallOutcome.restartNeeded;
    } on FileSystemException {
      // A directory of root, for example /opt.
      try {
        if (await staged.exists()) await staged.delete();
      } catch (_) {
        // Nothing more to do.
      }
      return _runAsRoot(['/usr/bin/install', '-m', '755', path, target]);
    }
  }

  /// Runs [command] through `pkexec`, which shows the password prompt of the
  /// desktop.
  Future<UpdateInstallOutcome> _runAsRoot(List<String> command) async {
    int code;
    try {
      code = (await _runProcess('pkexec', command)).exitCode;
    } on ProcessException {
      code = 127; // pkexec is not installed
    }
    if (code == 0) return UpdateInstallOutcome.restartNeeded;
    if (code == _pkexecDismissed) return UpdateInstallOutcome.handedOver;
    if (kDebugMode) debugPrint('[Update] Install ended with code $code');
    throw UpdateException(
      UpdateFailure.install,
      command: 'sudo ${command.map(_shellQuote).join(' ')}',
    );
  }

  static String _shellQuote(String value) =>
      RegExp(r'^[A-Za-z0-9_./:=+~-]+$').hasMatch(value)
      ? value
      : "'${value.replaceAll("'", r"'\''")}'";

  @override
  Future<void> restart() async {
    final String binary;
    switch (kind) {
      case UpdateInstallKind.appImage:
        binary = _environment['APPIMAGE'] ?? '';
      case UpdateInstallKind.deb:
      case UpdateInstallKind.rpm:
        binary = _packagedBinary;
      default:
        return;
    }
    await cleanUp();
    // The app holds a single-instance lock, so the new one may start only
    // after this process is gone.
    await Process.start(
      '/bin/sh',
      [
        '-c',
        r'while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; exec "$2"',
        'sh',
        '$pid',
        binary,
      ],
      environment: restartEnvironment(_environment),
      includeParentEnvironment: false,
      workingDirectory: '/',
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }
}

/// [environment] without what the old AppImage added. Its mount is gone when
/// the new version starts.
@visibleForTesting
Map<String, String> restartEnvironment(Map<String, String> environment) {
  final appDir = environment['APPDIR'] ?? '';
  final clean = Map<String, String>.of(environment);
  if (appDir.isEmpty) return clean;
  for (final key in const ['APPDIR', 'APPIMAGE', 'ARGV0', 'OWD']) {
    clean.remove(key);
  }
  final libraries = (clean.remove('LD_LIBRARY_PATH') ?? '')
      .split(':')
      .where((p) => p.isNotEmpty && !p.startsWith(appDir))
      .join(':');
  if (libraries.isNotEmpty) clean['LD_LIBRARY_PATH'] = libraries;
  return clean;
}
