// lib/core/diagnostics/renderer_info.dart
//
// Which GPU draws the app, for the top of the debug panel. The owner's app
// once drew on the CPU (llvmpipe) for days and nobody saw it, so the panel
// shows the renderer and warns in red when it is software.
//
// One function, [loadRendererInfo]. It first asks the Linux runner
// ([LinuxRendererInfo], CHAT-232: GL_RENDERER over EGL). Without an answer
// (an older runner, another platform) it falls back, on Linux only, to the
// libraries this process has mapped (`/proc/self/maps`): a Mesa software driver (libgallium + libLLVM
// with no hardware driver, swrast, softpipe) against a hardware one
// (libnvidia-eglcore, radeonsi, iris, ...) or a mapped GPU device node.
import 'package:flutter/foundation.dart';

import 'package:chuk_chat/core/diagnostics/linux_renderer_info.dart';
import 'package:chuk_chat/core/platform/io_helper.dart';

/// What draws the app.
class RendererInfo {
  const RendererInfo({
    required this.renderer,
    required this.software,
    required this.source,
    this.vendor,
  });

  /// The renderer string (GL_RENDERER) or the driver library found.
  final String renderer;
  final String? vendor;

  /// True for a CPU renderer: llvmpipe, softpipe, swrast, lavapipe.
  final bool software;

  /// `channel` (the runner said so) or `maps` (guessed from the libraries).
  final String source;

  static const RendererInfo unknown = RendererInfo(
    renderer: 'unknown',
    software: false,
    source: 'none',
  );
}

final RegExp _softwareName = RegExp(
  r'llvmpipe|softpipe|swrast|lavapipe|software',
  caseSensitive: false,
);

/// Whether [renderer] names a CPU renderer.
bool isSoftwareRenderer(String renderer) => _softwareName.hasMatch(renderer);

/// The renderer of this process. Never throws.
Future<RendererInfo> loadRendererInfo() async {
  if (kIsWeb) return RendererInfo.unknown;
  LinuxRendererInfo? runner;
  try {
    runner = await LinuxRendererInfo.get();
  } catch (_) {
    runner = null;
  }
  if (runner != null && runner.glRenderer.isNotEmpty) {
    return RendererInfo(
      renderer:
          '${runner.glRenderer}'
          '${runner.backend.isEmpty ? '' : ' (${runner.backend})'}',
      vendor: runner.glVendor.isEmpty ? null : runner.glVendor,
      software: runner.software || isSoftwareRenderer(runner.glRenderer),
      source: 'channel',
    );
  }
  if (!Platform.isLinux) return RendererInfo.unknown;
  try {
    final String maps = await File('/proc/self/maps').readAsString();
    return rendererFromMaps(maps);
  } catch (_) {
    return RendererInfo.unknown;
  }
}

/// The renderer guessed from the text of `/proc/<pid>/maps`.
@visibleForTesting
RendererInfo rendererFromMaps(String maps) {
  const List<(String, String)> hardware = <(String, String)>[
    ('libnvidia-eglcore', 'NVIDIA (proprietary)'),
    ('libnvidia-glcore', 'NVIDIA (proprietary)'),
    ('radeonsi', 'AMD radeonsi'),
    ('libvulkan_radeon', 'AMD RADV'),
    ('iris_dri', 'Intel iris'),
    ('libvulkan_intel', 'Intel ANV'),
    ('nouveau', 'NVIDIA nouveau'),
    ('crocus', 'Intel crocus'),
    ('virtio_gpu', 'virtio-gpu'),
  ];
  for (final (String lib, String name) in hardware) {
    if (maps.contains(lib)) {
      return RendererInfo(renderer: name, software: false, source: 'maps');
    }
  }
  // Since Mesa 24 radeonsi and iris live inside libgallium too, and radeonsi
  // links libLLVM, so the libraries alone cannot tell a GPU from llvmpipe. A
  // GPU driver maps buffers from its device node; llvmpipe never does.
  if (maps.contains('/dev/dri/') || maps.contains('/dev/nvidia')) {
    return const RendererInfo(
      renderer: 'GPU (Mesa, device node mapped)',
      software: false,
      source: 'maps',
    );
  }
  if (maps.contains('swrast') ||
      maps.contains('libvulkan_lvp') ||
      (maps.contains('libgallium') && maps.contains('libLLVM'))) {
    return const RendererInfo(
      renderer: 'llvmpipe (software, Mesa)',
      software: true,
      source: 'maps',
    );
  }
  return RendererInfo.unknown;
}
