import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chuk_chat/app/bootstrap/update_asset.dart';
import 'package:chuk_chat/app/bootstrap/update_installer.dart';
import 'package:chuk_chat/app/bootstrap/update_installer_io.dart';

void main() {
  group('detectInstallKind', () {
    UpdateInstallKind? detect(
      String executable, {
      String os = 'linux',
      Map<String, String> env = const {},
      Set<String> files = const {},
    }) => detectInstallKind(
      operatingSystem: os,
      executable: executable,
      environment: env,
      fileExists: files.contains,
    );

    const mount = '/tmp/.mount_chukAB';
    const appImageEnv = {'APPIMAGE': '/home/u/chuk.AppImage', 'APPDIR': mount};

    test('Linux', () {
      expect(
        detect('$mount/usr/bin/chuk_chat', env: appImageEnv),
        UpdateInstallKind.appImage,
      );
      expect(
        detect(
          '/opt/chuk-chat/chuk_chat',
          files: {'/var/lib/dpkg/info/chuk-chat.list'},
        ),
        UpdateInstallKind.deb,
      );
      expect(
        detect('/opt/chuk-chat/chuk_chat', files: {'/usr/bin/rpm'}),
        UpdateInstallKind.rpm,
      );
      expect(detect('/home/u/.local/opt/chuk-chat-dev/chuk_chat'), isNull);
      expect(detect('/app/chuk_chat', files: {'/.flatpak-info'}), isNull);
    });

    test('never takes the AppImage of the terminal that started the app', () {
      expect(detect('/home/u/dev/chuk_chat', env: appImageEnv), isNull);
      expect(
        detect(
          '/opt/chuk-chat/chuk_chat',
          env: appImageEnv,
          files: {'/var/lib/dpkg/info/chuk-chat.list'},
        ),
        UpdateInstallKind.deb,
      );
    });

    test('Windows: setup install yes, portable ZIP no', () {
      const exe = r'C:\Users\u\AppData\Local\Programs\Chuk Chat\chuk_chat.exe';
      const uninstaller =
          r'C:\Users\u\AppData\Local\Programs\Chuk Chat\unins000.exe';
      expect(
        detect(exe, os: 'windows', files: {uninstaller}),
        UpdateInstallKind.windowsSetup,
      );
      expect(detect(exe, os: 'windows'), isNull);
    });
  });

  group('IoUpdateInstaller', () {
    late Directory tmp;
    final bytes = List<int>.generate(100000, (i) => i % 251);
    final calls = <List<String>>[];
    var exitCode = 0;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('chuk_update_test');
      calls.clear();
      exitCode = 0;
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    IoUpdateInstaller installer(
      UpdateInstallKind kind, {
      List<int>? body,
      int status = 200,
      Map<String, String> environment = const {},
    }) => IoUpdateInstaller(
      kind: kind,
      environment: environment,
      cacheDirectory: () async => tmp,
      clientFactory: () =>
          MockClient((_) async => http.Response.bytes(body ?? bytes, status)),
      runProcess: (executable, arguments) async {
        calls.add([executable, ...arguments]);
        if (executable == 'chmod') return Process.run(executable, arguments);
        return ProcessResult(1, exitCode, '', '');
      },
    );

    UpdateAsset asset() => UpdateAsset(
      name: 'chuk_chat-v1.0.116-linux-amd64.deb',
      url: 'https://example.invalid/a.deb',
      size: bytes.length,
      sha256: sha256.convert(bytes).toString(),
    );

    Future<String> download(
      IoUpdateInstaller i, {
      void Function(double)? onProgress,
      bool Function()? isCancelled,
    }) => i.download(
      asset(),
      onProgress: onProgress ?? (_) {},
      isCancelled: isCancelled ?? () => false,
    );

    Matcher fails(UpdateFailure failure) => throwsA(
      isA<UpdateException>().having((e) => e.failure, 'failure', failure),
    );

    void expectNoFiles() => expect(
      tmp.listSync(recursive: true).whereType<File>().toList(),
      isEmpty,
    );

    test('downloads and checks the file', () async {
      final progress = <double>[];
      final path = await download(
        installer(UpdateInstallKind.deb),
        onProgress: progress.add,
      );
      expect(File(path).readAsBytesSync(), bytes);
      expect(progress.last, 1);
    });

    test('a changed, short or missing file is not kept', () async {
      final changed = [...bytes]..[5] ^= 1;
      await expectLater(
        download(installer(UpdateInstallKind.deb, body: changed)),
        fails(UpdateFailure.checksum),
      );
      expectNoFiles();
      await expectLater(
        download(installer(UpdateInstallKind.deb, body: bytes.sublist(0, 500))),
        fails(UpdateFailure.download),
      );
      expectNoFiles();
      await expectLater(
        download(installer(UpdateInstallKind.deb, status: 404)),
        fails(UpdateFailure.download),
      );
      expectNoFiles();
    });

    test('a cancel stops the download', () async {
      await expectLater(
        download(installer(UpdateInstallKind.deb), isCancelled: () => true),
        throwsA(isA<UpdateCancelled>()),
      );
      expectNoFiles();
    });

    test('.deb: apt through pkexec, and what each exit code means', () async {
      final i = installer(UpdateInstallKind.deb);
      expect(await i.install('/c/a.deb'), UpdateInstallOutcome.restartNeeded);
      expect(calls.single.take(3), ['pkexec', '/usr/bin/apt-get', 'install']);
      expect(calls.single.last, '/c/a.deb');

      exitCode = 126; // the user closed the prompt
      expect(await i.install('/c/a.deb'), UpdateInstallOutcome.handedOver);

      exitCode = 127; // no prompt possible
      await expectLater(
        i.install('/c/my file.deb'),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.command,
            'command',
            allOf(
              startsWith('sudo /usr/bin/apt-get'),
              endsWith("'/c/my file.deb'"),
            ),
          ),
        ),
      );
    });

    test('.rpm: picks the package manager that is there', () {
      List<String> command(Set<String> files) => packageInstallCommand(
        UpdateInstallKind.rpm,
        '/c/a.rpm',
        fileExists: files.contains,
      );
      expect(command({'/usr/bin/dnf'}).first, '/usr/bin/dnf');
      expect(command({'/usr/bin/zypper'}).first, '/usr/bin/zypper');
      expect(command({}).first, '/usr/bin/rpm');
    });

    test('AppImage: replaces its own file and makes it executable', () async {
      final target = File('${tmp.path}/My Chuk.AppImage')
        ..writeAsStringSync('old');
      final fresh = File('${tmp.path}/new')..writeAsStringSync('new');
      final outcome = await installer(
        UpdateInstallKind.appImage,
        environment: {'APPIMAGE': target.path},
      ).install(fresh.path);
      expect(outcome, UpdateInstallOutcome.restartNeeded);
      expect(target.readAsStringSync(), 'new');
      expect(target.statSync().mode & 0x1ff, 0x1ed); // 0755
      expect(File('${target.path}.update').existsSync(), isFalse);
    }, skip: Platform.isWindows);

    test('AppImage in a directory it cannot write asks for root', () async {
      final fresh = File('${tmp.path}/new')..writeAsStringSync('new');
      final outcome = await installer(
        UpdateInstallKind.appImage,
        environment: {'APPIMAGE': '/nonexistent/Chuk.AppImage'},
      ).install(fresh.path);
      expect(outcome, UpdateInstallOutcome.restartNeeded);
      expect(calls.single, [
        'pkexec',
        '/usr/bin/install',
        '-m',
        '755',
        fresh.path,
        '/nonexistent/Chuk.AppImage',
      ]);
    });
  });

  test('the restart drops what the old AppImage set', () {
    expect(
      restartEnvironment({
        'HOME': '/home/u',
        'APPDIR': '/tmp/.mount_x',
        'APPIMAGE': '/home/u/a.AppImage',
        'LD_LIBRARY_PATH': '/tmp/.mount_x/usr/bin/lib:/opt/own:',
      }),
      {'HOME': '/home/u', 'LD_LIBRARY_PATH': '/opt/own'},
    );
  });
}
