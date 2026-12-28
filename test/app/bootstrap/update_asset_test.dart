import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/app/bootstrap/update_asset.dart';

const _base =
    'https://github.com/chuk-development/chuk_chat/releases/download/v1.0.116';

Map<String, dynamic> _asset(String name, {String? url, String? digest}) => {
  'name': name,
  'browser_download_url': url ?? '$_base/$name',
  'size': 10,
  'digest': digest ?? 'sha256:${'AB' * 32}',
};

/// The real file names of a release, plus the stable aliases.
final _release = [
  for (final end in [
    'android-arm64-v8a.apk',
    'android-armeabi-v7a.apk',
    'android-x86_64.apk',
    'linux-aarch64.AppImage',
    'linux-aarch64.rpm',
    'linux-amd64-full.deb',
    'linux-amd64.deb',
    'linux-arm64.deb',
    'linux-x86_64.AppImage',
    'linux-x86_64.rpm',
    'windows-x64-portable.zip',
    'windows-x64-setup.exe',
  ])
    _asset('chuk_chat-v1.0.116-$end'),
];

void main() {
  String? pick(UpdateInstallKind kind, String arch, {bool full = false}) =>
      pickUpdateAsset(
        _release,
        kind: kind,
        arch: arch,
        linuxFull: full,
      )?.name.substring('chuk_chat-v1.0.116-'.length);

  test('each kind and CPU gets its own file', () {
    expect(pick(UpdateInstallKind.apk, 'arm64'), 'android-arm64-v8a.apk');
    expect(pick(UpdateInstallKind.apk, 'arm'), 'android-armeabi-v7a.apk');
    expect(pick(UpdateInstallKind.apk, 'x64'), 'android-x86_64.apk');
    expect(pick(UpdateInstallKind.deb, 'x64'), 'linux-amd64.deb');
    expect(
      pick(UpdateInstallKind.deb, 'x64', full: true),
      'linux-amd64-full.deb',
    );
    expect(pick(UpdateInstallKind.deb, 'arm64'), 'linux-arm64.deb');
    expect(pick(UpdateInstallKind.rpm, 'x64'), 'linux-x86_64.rpm');
    expect(pick(UpdateInstallKind.rpm, 'arm64'), 'linux-aarch64.rpm');
    expect(pick(UpdateInstallKind.appImage, 'x64'), 'linux-x86_64.AppImage');
    expect(
      pick(UpdateInstallKind.windowsSetup, 'x64'),
      'windows-x64-setup.exe',
    );
    expect(pick(UpdateInstallKind.apk, 'riscv64'), isNull);
  });

  test('refuses an asset without a digest, from elsewhere, or a bad name', () {
    UpdateAsset? one(Map<String, dynamic> asset) =>
        pickUpdateAsset([asset], kind: UpdateInstallKind.deb, arch: 'x64');
    const name = 'chuk_chat-v1.0.116-linux-amd64.deb';
    expect(one(_asset(name))?.sha256, 'ab' * 32);
    expect(one(_asset(name)..remove('digest')), isNull);
    expect(one(_asset(name, digest: 'md5:1234')), isNull);
    expect(one(_asset(name, url: 'https://example.invalid/$name')), isNull);
    expect(one(_asset('../../x-linux-amd64.deb', url: '$_base/x')), isNull);
  });
}
