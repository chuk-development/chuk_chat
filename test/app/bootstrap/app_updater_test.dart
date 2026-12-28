import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/app/bootstrap/app_updater.dart';
import 'package:chuk_chat/app/bootstrap/update_asset.dart';
import 'package:chuk_chat/app/bootstrap/update_check_service.dart';
import 'package:chuk_chat/app/bootstrap/update_installer.dart';

class _FakeInstaller implements UpdateInstaller {
  bool permission = true;
  UpdateInstallOutcome outcome = UpdateInstallOutcome.restartNeeded;
  UpdateException? installError;
  Completer<void>? holdDownload;
  final log = <String>[];

  @override
  UpdateInstallKind? kind = UpdateInstallKind.apk;

  @override
  Future<bool> hasPermission() async => permission;

  @override
  Future<void> openPermissionSettings() async => log.add('settings');

  @override
  Future<String> download(
    UpdateAsset asset, {
    required void Function(double fraction) onProgress,
    required bool Function() isCancelled,
  }) async {
    log.add('download');
    onProgress(0.5);
    await holdDownload?.future;
    if (isCancelled()) throw const UpdateCancelled();
    return '/updates/${asset.name}';
  }

  @override
  Future<UpdateInstallOutcome> install(String path) async {
    log.add('install $path');
    final error = installError;
    if (error != null) throw error;
    return outcome;
  }

  @override
  Future<void> restart() async => log.add('restart');

  @override
  Future<void> cleanUp() async => log.add('cleanUp');
}

void main() {
  late _FakeInstaller installer;
  late AppUpdater updater;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    installer = _FakeInstaller();
    updater = AppUpdater(installer);
    UpdateCheckService.updateAvailable.value = const UpdateInfo(
      currentVersion: '1.0.115',
      latestVersion: '1.0.116',
      downloadUrl: null,
      releasePageUrl: 'https://example.invalid/',
      asset: UpdateAsset(name: 'a.apk', url: 'u', size: 1, sha256: 'x'),
    );
  });
  tearDown(() => UpdateCheckService.updateAvailable.value = null);

  test('download, install, restart', () async {
    await updater.advance();
    expect(updater.status.value.phase, UpdatePhase.restart);
    await updater.advance();
    expect(installer.log, ['download', 'install /updates/a.apk', 'restart']);
  });

  testWidgets('asks for the permission first and goes on after it', (
    tester,
  ) async {
    installer
      ..permission = false
      ..outcome = UpdateInstallOutcome.handedOver;
    await updater.advance();
    expect(updater.status.value.phase, UpdatePhase.permission);
    expect(installer.log, ['settings']);

    void away() {
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    away(); // back without giving it
    await tester.pump();
    expect(updater.status.value.phase, UpdatePhase.permission);

    installer.permission = true;
    away();
    await tester.pump();
    expect(updater.status.value.phase, UpdatePhase.ready);
    expect(installer.log, ['settings', 'download', 'install /updates/a.apk']);
  });

  test('a closed installer keeps the file for the next tap', () async {
    installer.outcome = UpdateInstallOutcome.handedOver;
    await updater.advance();
    await updater.advance();
    expect(installer.log.where((e) => e == 'download'), hasLength(1));
    expect(installer.log.where((e) => e.startsWith('install')), hasLength(2));
  });

  test('a failed install offers its command and can be tried again', () async {
    installer.installError = const UpdateException(
      UpdateFailure.install,
      command: 'sudo x',
    );
    await updater.advance();
    expect(updater.status.value.phase, UpdatePhase.failed);
    expect(updater.status.value.command, 'sudo x');
    installer.installError = null;
    await updater.advance();
    expect(updater.status.value.phase, UpdatePhase.restart);
    expect(installer.log.where((e) => e == 'download'), hasLength(1));
  });

  test('dismiss stops a running download', () async {
    final hold = installer.holdDownload = Completer<void>();
    final run = updater.advance();
    await pumpEventQueue();
    expect(updater.status.value.progress, 0.5);
    await updater.advance(); // a second tap does nothing
    updater.dismiss();
    hold.complete();
    await run;
    expect(installer.log, ['download']);
    expect(updater.status.value.phase, UpdatePhase.idle);
    expect(UpdateCheckService.updateAvailable.value, isNull);
  });
}
