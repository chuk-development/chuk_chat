import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:webview_all_linux/webview_all_linux.dart';

/// WebKit's GTK child sits above the entire Flutter surface. Detach just
/// its geometry widget under another route, retaining the native controller
/// (and the DOM) until the owning page is actually closed.
class LinuxPreviewSurface extends StatefulWidget {
  const LinuxPreviewSurface({super.key, required this.controller});
  final LinuxWebViewController controller;

  @override
  State<LinuxPreviewSurface> createState() => _LinuxPreviewSurfaceState();
}

class _LinuxPreviewSurfaceState extends State<LinuxPreviewSurface> {
  Uint8List? _snapshot;
  bool _covered = false;
  int _revision = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final foreground = TickerMode.valuesOf(context).enabled;
    final modal = !(ModalRoute.of(context)?.isCurrent ?? true);
    final covered = !foreground || modal;
    if (covered == _covered) return;
    _covered = covered;
    _revision++;
    _snapshot = null;
    // A single, in-memory still keeps the dimmed backdrop under the dialog.
    // No frame capture while browsing, changing tabs, or reading source.
    if (foreground && modal) unawaited(_capture(_revision));
  }

  Future<void> _capture(int revision) async {
    try {
      final image = await widget.controller.takeScreenshot();
      if (mounted &&
          revision == _revision &&
          image != null &&
          image.isNotEmpty) {
        setState(() => _snapshot = image);
      }
    } catch (_) {
      // The WebKit process may have navigated or closed during capture.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_covered) {
      final still = _snapshot;
      if (still == null) return const SizedBox.expand();
      return Image.memory(
        still,
        fit: BoxFit.fill,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => const SizedBox.expand(),
      );
    }
    return LinuxWebViewWidget(
      LinuxWebViewWidgetCreationParams(controller: widget.controller),
    ).build(context);
  }
}
