import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:chuk_chat/core/platform/io_helper.dart';

/// Which GPU path the Linux runner renders through.
///
/// Read from the runner (`linux/runner/renderer_info.cc`) over the channel
/// `dev.chuk.chat/renderer`, method `rendererInfo`. [software] is true when
/// frames are drawn on the CPU (Mesa llvmpipe and friends), which is a launch
/// bug: see docs/LINUX_BUILDS.md, "GPU rendering".
@immutable
class LinuxRendererInfo {
  const LinuxRendererInfo({
    required this.backend,
    required this.eglVendor,
    required this.glVendor,
    required this.glRenderer,
    required this.glVersion,
    required this.software,
    required this.nvidiaExplicitSyncDisabled,
    this.error,
  });

  factory LinuxRendererInfo.fromMap(Map<Object?, Object?> map) {
    String str(String key) => map[key] as String? ?? '';
    return LinuxRendererInfo(
      backend: str('backend'),
      eglVendor: str('eglVendor'),
      glVendor: str('glVendor'),
      glRenderer: str('glRenderer'),
      glVersion: str('glVersion'),
      software: map['software'] == true,
      nvidiaExplicitSyncDisabled: map['nvidiaExplicitSyncDisabled'] == true,
      error: map['error'] as String?,
    );
  }

  /// GDK display backend: `wayland`, `x11` or `unknown`.
  final String backend;
  final String eglVendor;
  final String glVendor;
  final String glRenderer;
  final String glVersion;

  /// True when the frames are drawn on the CPU instead of the GPU.
  final bool software;

  /// True when the runner turned NVIDIA explicit sync off (Wayland freeze
  /// workaround, `linux/runner/main.cc`).
  final bool nvidiaExplicitSyncDisabled;

  /// Set only when the runner could not query EGL/GL.
  final String? error;

  static const MethodChannel channel = MethodChannel('dev.chuk.chat/renderer');

  static Future<LinuxRendererInfo?>? _cached;

  /// The renderer of this process, or null off Linux or when the runner does
  /// not answer (e.g. in tests). Queried once, then cached. In debug builds
  /// a software renderer is logged once.
  static Future<LinuxRendererInfo?> get() => _cached ??= _query();

  static Future<LinuxRendererInfo?> _query() async {
    if (kIsWeb || !Platform.isLinux) return null;
    try {
      final map = await channel.invokeMapMethod<Object?, Object?>(
        'rendererInfo',
      );
      if (map == null) return null;
      final info = LinuxRendererInfo.fromMap(map);
      if (kDebugMode && info.software) {
        debugPrint(
          'Renderer: software rendering (${info.glRenderer}), '
          'frames are drawn on the CPU',
        );
      }
      return info;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @visibleForTesting
  static void resetCache() => _cached = null;

  Map<String, Object?> toMap() => {
    'backend': backend,
    'eglVendor': eglVendor,
    'glVendor': glVendor,
    'glRenderer': glRenderer,
    'glVersion': glVersion,
    'software': software,
    'nvidiaExplicitSyncDisabled': nvidiaExplicitSyncDisabled,
    if (error != null) 'error': error,
  };
}
