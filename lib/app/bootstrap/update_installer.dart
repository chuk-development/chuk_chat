// lib/app/bootstrap/update_installer.dart

import 'package:chuk_chat/app/bootstrap/update_asset.dart';

export 'update_installer_stub.dart'
    if (dart.library.io) 'update_installer_io.dart';

/// What [UpdateInstaller.install] did.
enum UpdateInstallOutcome {
  /// The new version is on disk. It runs after a restart of the app.
  restartNeeded,

  /// The system installer took over (Android), and it ends this process when
  /// it installs. Or the user closed the password prompt. The downloaded file
  /// stays, so the user can start the install again.
  handedOver,
}

/// Why an update failed.
enum UpdateFailure { download, checksum, install }

class UpdateException implements Exception {
  const UpdateException(this.failure, {this.command});

  final UpdateFailure failure;

  /// A terminal command that does the install by hand, or null.
  final String? command;

  @override
  String toString() => 'UpdateException(${failure.name})';
}

/// Thrown by [UpdateInstaller.download] after a cancel.
class UpdateCancelled implements Exception {
  const UpdateCancelled();
}

/// The platform work behind `AppUpdater`: download, check, install, restart.
abstract interface class UpdateInstaller {
  /// Null when this copy cannot update itself (a Flatpak, the portable
  /// Windows ZIP, a local build, macOS, iOS, a store build).
  UpdateInstallKind? get kind;

  /// Android: may this app install packages? Always true elsewhere.
  Future<bool> hasPermission();

  /// Opens the system page where the user gives that permission.
  Future<void> openPermissionSettings();

  /// Downloads [asset], checks size and SHA-256, and returns the file path.
  Future<String> download(
    UpdateAsset asset, {
    required void Function(double fraction) onProgress,
    required bool Function() isCancelled,
  });

  Future<UpdateInstallOutcome> install(String path);

  /// Ends this process and starts the new version.
  Future<void> restart();

  /// Deletes downloaded files.
  Future<void> cleanUp();
}
