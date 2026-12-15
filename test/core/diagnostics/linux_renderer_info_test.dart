import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/core/diagnostics/linux_renderer_info.dart';

void main() {
  test('fromMap reads the runner map', () {
    final info = LinuxRendererInfo.fromMap({
      'backend': 'wayland',
      'eglVendor': 'NVIDIA',
      'glVendor': 'NVIDIA Corporation',
      'glRenderer': 'NVIDIA GeForce RTX 3060/PCIe/SSE2',
      'glVersion': 'OpenGL ES 3.2 NVIDIA 610.57.04',
      'software': false,
      'nvidiaExplicitSyncDisabled': true,
    });
    expect(info.backend, 'wayland');
    expect(info.software, isFalse);
    expect(info.nvidiaExplicitSyncDisabled, isTrue);
    expect(info.error, isNull);
    expect(info.toMap()['glRenderer'], 'NVIDIA GeForce RTX 3060/PCIe/SSE2');
  });

  test('fromMap tolerates a failed query', () {
    final info = LinuxRendererInfo.fromMap({
      'backend': 'x11',
      'software': true,
      'error': 'no EGL display',
    });
    expect(info.glRenderer, '');
    expect(info.software, isTrue);
    expect(info.error, 'no EGL display');
  });
}
