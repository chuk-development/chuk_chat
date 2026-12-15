import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:webview_all_linux/webview_all_linux.dart';

/// The Linux plugin reports Rect.zero for an unpainted view. GTK applies the
/// supplied position and size even when hiding it. Preserve the last viewport
/// so Wayland cannot briefly map it at the window origin or reflow the page.
class PreviewWebViewController extends LinuxWebViewController {
  PreviewWebViewController(super.params);

  final _geometry = PreviewGeometry();

  @override
  Future<void> setFrame(
    Rect rect, {
    Rect? clipRect,
    List<RRect> roundedClips = const [],
    required bool visible,
  }) {
    final frame = _geometry.resolve(
      rect,
      clipRect ?? rect,
      roundedClips,
      visible: visible,
    );
    if (frame == null) return Future<void>.value();
    return super.setFrame(
      frame.bounds,
      clipRect: frame.clip,
      roundedClips: frame.rounded,
      visible: frame.visible,
    );
  }
}

typedef PreviewFrame = ({
  Rect bounds,
  Rect clip,
  List<RRect> rounded,
  bool visible,
});

@visibleForTesting
class PreviewGeometry {
  PreviewFrame? _last;

  PreviewFrame? resolve(
    Rect bounds,
    Rect clip,
    List<RRect> rounded, {
    required bool visible,
  }) {
    if (visible &&
        bounds.isFinite &&
        clip.isFinite &&
        !bounds.isEmpty &&
        !clip.isEmpty &&
        bounds.overlaps(clip)) {
      return _last = (
        bounds: bounds,
        clip: clip,
        rounded: rounded,
        visible: true,
      );
    }
    final last = _last;
    if (last == null || !last.visible) return null;
    return _last = (
      bounds: last.bounds,
      clip: last.clip,
      rounded: last.rounded,
      visible: false,
    );
  }
}

/// Keep the same native widget throughout the lifetime of a tab. While a
/// Flutter route owns the input, paint one decoded still behind the route.
/// Never swap WebKit for an empty box while the image is being captured.
class LinuxPreviewSurface extends StatefulWidget {
  const LinuxPreviewSurface({super.key, required this.controller});
  final LinuxWebViewController controller;

  @override
  State<LinuxPreviewSurface> createState() => _LinuxPreviewSurfaceState();
}

class _LinuxPreviewSurfaceState extends State<LinuxPreviewSurface> {
  ui.Image? _still;
  int _revision = 0;
  bool _covered = false;
  bool _foreground = true;
  bool _hide = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final foreground = TickerMode.valuesOf(context).enabled;
    final covered = !(ModalRoute.isCurrentOf(context) ?? true);
    if (foreground == _foreground && covered == _covered) return;
    _foreground = foreground;
    _covered = covered;
    final revision = ++_revision;
    if (!foreground) {
      _hide = true;
      _replace(null);
    } else if (covered) {
      if (_still != null) {
        _hide = true;
      } else {
        unawaited(_cover(revision));
      }
    } else {
      _hide = false;
      // Keep the backdrop through the frame where GTK remaps its child.
      if (_still != null) unawaited(_clearAfterShow(revision));
    }
  }

  bool _current(int revision) => mounted && revision == _revision;

  void _replace(ui.Image? image) {
    final old = _still;
    _still = image;
    old?.dispose();
  }

  Future<void> _cover(int revision) async {
    ui.Image? decoded;
    try {
      final image = await widget.controller.takeScreenshot().timeout(
        const Duration(milliseconds: 200),
      );
      if (!_current(revision)) return;
      if (image != null && image.isNotEmpty) {
        decoded = await decodeImageFromList(image);
      }
    } catch (_) {
      // A page may be navigating. The dialog must still receive the input.
    }
    if (!_current(revision)) {
      decoded?.dispose();
      return;
    }
    setState(() => _replace(decoded));
    await WidgetsBinding.instance.endOfFrame;
    if (_current(revision)) setState(() => _hide = true);
  }

  Future<void> _clearAfterShow(int revision) async {
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (_current(revision)) setState(() => _replace(null));
  }

  @override
  void dispose() {
    _replace(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      RawImage(image: _still, fit: BoxFit.fill),
      Offstage(
        offstage: _hide,
        child: LinuxWebViewWidget(
          LinuxWebViewWidgetCreationParams(controller: widget.controller),
        ).build(context),
      ),
    ],
  );
}
