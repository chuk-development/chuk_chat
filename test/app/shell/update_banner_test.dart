import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/app/bootstrap/app_updater.dart';
import 'package:chuk_chat/app/bootstrap/release_channel.dart';
import 'package:chuk_chat/app/bootstrap/update_check_service.dart';
import 'package:chuk_chat/app/bootstrap/update_installer.dart';
import 'package:chuk_chat/app/shell/update_banner.dart';

Widget _host() => const MaterialApp(
  home: Scaffold(body: SizedBox(width: 280, child: UpdateBanner())),
);

UpdateInfo _info(String version, ReleaseChannel channel) => UpdateInfo(
  currentVersion: '1.0.115',
  latestVersion: version,
  downloadUrl: null,
  releasePageUrl: 'https://example.invalid/release',
  channel: channel,
);

void main() {
  tearDown(() => UpdateCheckService.updateAvailable.value = null);

  testWidgets('shows nothing without an update', (tester) async {
    UpdateCheckService.updateAvailable.value = null;
    await tester.pumpWidget(_host());
    expect(find.byKey(UpdateBanner.bannerKey), findsNothing);
  });

  testWidgets('names the Stable channel', (tester) async {
    UpdateCheckService.updateAvailable.value = _info(
      '1.0.116',
      ReleaseChannel.stable,
    );
    await tester.pumpWidget(_host());
    expect(find.byKey(UpdateBanner.bannerKey), findsOneWidget);
    expect(find.text('Update available'), findsOneWidget);
    expect(find.text('v1.0.116 · Stable'), findsOneWidget);
  });

  testWidgets('names the Nightly channel', (tester) async {
    UpdateCheckService.updateAvailable.value = _info(
      '1.0.117-nightly.4',
      ReleaseChannel.nightly,
    );
    await tester.pumpWidget(_host());
    expect(find.text('v1.0.117-nightly.4 · Nightly'), findsOneWidget);
  });

  testWidgets('dismiss hides the row', (tester) async {
    UpdateCheckService.updateAvailable.value = _info(
      '1.0.116',
      ReleaseChannel.stable,
    );
    await tester.pumpWidget(_host());
    await tester.tap(find.byType(IconButton));
    await tester.pump();
    expect(find.byKey(UpdateBanner.bannerKey), findsNothing);
  });

  testWidgets('shows the progress, then the error with its command', (
    tester,
  ) async {
    UpdateCheckService.updateAvailable.value = _info(
      '1.0.116',
      ReleaseChannel.stable,
    );
    final updater = AppUpdater(null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 280, child: UpdateBanner(updater: updater)),
        ),
      ),
    );
    updater.status.value = const UpdateStatus(
      UpdatePhase.downloading,
      progress: 0.42,
    );
    await tester.pump();
    expect(find.text('Downloading update'), findsOneWidget);
    expect(find.text('42 %'), findsOneWidget);
    expect(find.byKey(UpdateBanner.progressKey), findsOneWidget);

    updater.status.value = const UpdateStatus(
      UpdatePhase.failed,
      failure: UpdateFailure.install,
      command: 'sudo x',
    );
    await tester.pump();
    expect(find.text('Update failed'), findsOneWidget);
    expect(find.byKey(UpdateBanner.progressKey), findsNothing);
    expect(find.byTooltip('Copy terminal command'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
