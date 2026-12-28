// lib/app/bootstrap/app_updater.dart

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:chuk_chat/app/bootstrap/update_asset.dart';
import 'package:chuk_chat/app/bootstrap/update_check_service.dart';
import 'package:chuk_chat/app/bootstrap/update_installer.dart';

enum UpdatePhase {
  /// Nothing started yet.
  idle,

  /// Android: the user must allow this app to install packages.
  permission,
  downloading,

  /// The file is here and checked; a tap starts the install.
  ready,
  installing,

  /// Installed; a tap restarts the app.
  restart,
  failed,
}

class UpdateStatus {
  const UpdateStatus(
    this.phase, {
    this.progress = 0,
    this.failure,
    this.command,
  });

  final UpdatePhase phase;

  /// 0 to 1 while downloading.
  final double progress;
  final UpdateFailure? failure;

  /// A terminal command the user can run when the install failed, or null.
  final String? command;

  bool get isBusy =>
      phase == UpdatePhase.downloading || phase == UpdatePhase.installing;
}

/// Downloads and installs the update that [UpdateCheckService] found, inside
/// the app. An install that cannot update itself opens the browser instead.
class AppUpdater {
  AppUpdater(this._installer);

  static final AppUpdater instance = AppUpdater(createUpdateInstaller());

  final UpdateInstaller? _installer;

  final ValueNotifier<UpdateStatus> status = ValueNotifier<UpdateStatus>(
    const UpdateStatus(UpdatePhase.idle),
  );

  AppLifecycleListener? _permissionListener;
  UpdateAsset? _downloadedAsset;
  String? _downloadedPath;

  /// Counts the runs. A cancel increases it, so an old run sees that it is
  /// no longer the current one and stops.
  int _run = 0;

  UpdateInstallKind? get installKind => _installer?.kind;

  /// The one action behind the update row: does the next step.
  Future<void> advance() async {
    final info = UpdateCheckService.updateAvailable.value;
    final installer = _installer;
    if (info == null || status.value.isBusy) return;
    final asset = info.asset;
    if (installer == null || installer.kind == null || asset == null) {
      await UpdateCheckService.launchDownload();
      return;
    }

    final run = ++_run;
    bool current() => run == _run;
    try {
      if (status.value.phase == UpdatePhase.restart) {
        await installer.restart();
        return;
      }
      if (!await installer.hasPermission()) {
        if (!current()) return;
        status.value = const UpdateStatus(UpdatePhase.permission);
        _continueAfterPermission(installer);
        await installer.openPermissionSettings();
        return;
      }
      if (!current()) return;
      _stopWaitingForPermission();

      var path = _downloadedAsset?.sha256 == asset.sha256
          ? _downloadedPath
          : null;
      if (path == null) {
        status.value = const UpdateStatus(UpdatePhase.downloading);
        path = await installer.download(
          asset,
          isCancelled: () => !current(),
          onProgress: (fraction) {
            if (!current()) return;
            // A new value for each percent is enough for the row.
            final percent = (fraction * 100).floor() / 100;
            if (percent == status.value.progress) return;
            status.value = UpdateStatus(
              UpdatePhase.downloading,
              progress: percent,
            );
          },
        );
        if (!current()) return;
        _downloadedAsset = asset;
        _downloadedPath = path;
      }

      status.value = const UpdateStatus(UpdatePhase.installing);
      final outcome = await installer.install(path);
      if (!current()) return;
      status.value = UpdateStatus(
        outcome == UpdateInstallOutcome.restartNeeded
            ? UpdatePhase.restart
            : UpdatePhase.ready,
      );
    } on UpdateCancelled {
      return;
    } catch (e) {
      if (!current()) return;
      final error = e is UpdateException ? e : null;
      // With a command for the terminal the file must stay. Without one, the
      // next try downloads it again: the file can be gone from the cache.
      if (error?.command == null) {
        _downloadedAsset = null;
        _downloadedPath = null;
      }
      status.value = UpdateStatus(
        UpdatePhase.failed,
        failure: error?.failure ?? UpdateFailure.install,
        command: error?.command,
      );
    }
  }

  /// The user comes back from the system settings: go on without a new tap.
  void _continueAfterPermission(UpdateInstaller installer) {
    _stopWaitingForPermission();
    _permissionListener = AppLifecycleListener(
      onResume: () async {
        if (status.value.phase != UpdatePhase.permission) return;
        try {
          if (await installer.hasPermission()) await advance();
        } catch (_) {
          // The row still says what to do; a tap tries again.
        }
      },
    );
  }

  void _stopWaitingForPermission() {
    _permissionListener?.dispose();
    _permissionListener = null;
  }

  /// Closes the update row. Stops a running download. An install that runs
  /// cannot be stopped, so the row stays then.
  void dismiss() {
    if (status.value.phase == UpdatePhase.installing) return;
    _run++;
    _stopWaitingForPermission();
    status.value = const UpdateStatus(UpdatePhase.idle);
    UpdateCheckService.dismiss();
  }

  /// Called when the app is up to date: old downloads are not needed.
  Future<void> cleanUp() async {
    if (status.value.phase != UpdatePhase.idle) return;
    _downloadedAsset = null;
    _downloadedPath = null;
    await _installer?.cleanUp();
  }
}
