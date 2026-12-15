import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;
import 'package:pdfrx/pdfrx.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/artifacts/preview/media_link.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_media_download.dart';
import 'package:chuk_chat/shared/expressive/loading_indicator.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/features/media/widgets/display_size_image.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/layout/pane_header.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_panel.dart';

/// A read-only tab for a direct image or PDF link, or a chat attachment.
/// Only an image or PDF requested for this viewer can load directly. A site
/// request repurposed as a download still needs confirmation of its origin.
class PreviewMedia extends StatefulWidget {
  const PreviewMedia({
    super.key,
    required this.chatId,
    required Uri this.url,
    required this.pdf,
    required this.title,
    required this.onClose,
    this.request,
    this.onLoaded,
    this.createDownload = PreviewMediaDownload.new,
  }) : bytes = null;

  const PreviewMedia.memory({
    super.key,
    required this.chatId,
    required Uint8List this.bytes,
    required this.pdf,
    required this.title,
    required this.onClose,
  }) : url = null,
       request = null,
       onLoaded = null,
       createDownload = PreviewMediaDownload.new;

  final String chatId;
  final Uri? url;
  final Uint8List? bytes;
  final bool pdf;
  final String title;
  final VoidCallback onClose;
  final PreviewOpen? request;
  final ValueChanged<Uint8List>? onLoaded;
  final PreviewMediaDownload Function() createDownload;

  @override
  State<PreviewMedia> createState() => _PreviewMediaState();
}

class _PreviewMediaState extends State<PreviewMedia> {
  PreviewMediaDownload? _download;
  Uint8List? _bytes;
  bool _failed = false;

  bool get _de => Localizations.localeOf(context).languageCode == 'de';

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(PreviewMedia oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.chatId == oldWidget.chatId && widget.pdf == oldWidget.pdf) {
      // The parent can retain the bytes after an approved download. Handing
      // them back to the same tab should not reset the page or zoom.
      if (widget.bytes != null && identical(widget.bytes, _bytes)) return;
      if (widget.url == oldWidget.url &&
          widget.request == oldWidget.request &&
          widget.bytes == oldWidget.bytes) {
        return;
      }
    }
    oldWidget.request?.cancel();
    _stop();
    _failed = false;
    _start();
  }

  void _start() {
    _bytes = widget.bytes;
    if (_bytes != null) return;
    final request = widget.request;
    if (request == null) {
      unawaited(_load());
    } else {
      if (request.url != widget.url) request.cancel();
      // A late tap must never revive an expired tool call.
      unawaited(
        request.result.then((_) {
          if (mounted &&
              request == widget.request &&
              _bytes == null &&
              !_failed) {
            setState(_stop);
          }
        }),
      );
    }
  }

  void _stop() {
    _download?.close();
    _download = null;
  }

  @override
  void dispose() {
    widget.request?.cancel();
    _stop();
    super.dispose();
  }

  void _close() {
    widget.request?.cancel();
    _stop();
    widget.onClose();
  }

  Future<void> _load() async {
    final url = widget.url;
    final request = widget.request;
    if (url == null || _download != null) return;
    if (request != null &&
        (!_failed && !request.pending ||
            request.url != url ||
            !previewInFront(context))) {
      return;
    }
    final download = widget.createDownload();
    setState(() {
      _failed = false;
      _download = download;
    });
    final Uint8List bytes;
    try {
      bytes = await download.fetch(url, pdf: widget.pdf);
    } catch (_) {
      if (!mounted || _download != download) return;
      setState(_stop);
      _failed = true;
      request?.finish(previewError('Media could not load.'));
      return;
    }
    if (!mounted || _download != download) return;
    setState(_stop);
    _bytes = bytes;
    request?.finish({'ok': true});
    widget.onLoaded?.call(bytes);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        PaneHeader.text(
          icon: widget.pdf
              ? Icons.picture_as_pdf_outlined
              : Icons.image_outlined,
          text: widget.title,
          actions: [
            FloatingHeaderButton(
              hugeIcon: HugeIcons.cancel01,
              tooltip: AppLocalizations.of(context)?.close ?? 'Close',
              onPressed: _close,
            ),
          ],
        ),
        Expanded(child: _body()),
      ],
    );
  }

  Widget _body() {
    final bytes = _bytes;
    if (bytes != null) {
      return _Viewer(
        key: ValueKey((widget.chatId, widget.pdf, bytes)),
        pdf: widget.pdf,
        bytes: bytes,
        title: widget.title,
        error: _error,
      );
    }
    if (_download != null) return const Center(child: M3LoadingIndicator());
    if (_failed) return _error();
    final request = widget.request;
    if (request == null || !request.pending || request.url != widget.url) {
      return Center(
        child: Text(_de ? 'Anfrage abgelaufen' : 'Request expired'),
      );
    }
    // Wait for this tab to be foregrounded. A dialog or another selected
    // tab can temporarily cover it when the tool request first arrives.
    final requested = request.kind == 'auto'
        ? MediaLink.fromUrl(request.url)?.name
        : request.kind;
    if (requested == (widget.pdf ? 'pdf' : 'image')) {
      if (previewInFront(context)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && request == widget.request && request.pending) {
            unawaited(_load());
          }
        });
      }
      return const Center(child: M3LoadingIndicator());
    }
    final kind = widget.pdf ? 'PDF' : (_de ? 'Bild' : 'image');
    return _message([
      Text(
        _de ? '$kind laden?' : 'Load this $kind?',
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17),
      ),
      const SizedBox(height: 12),
      Text(
        request.url.host,
        textDirection: TextDirection.ltr,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 4),
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 112),
        child: SingleChildScrollView(
          primary: false,
          child: Text(
            request.url.toString(),
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ),
      const SizedBox(height: 20),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        children: [
          ExpressiveButton(
            label: _de ? 'Ablehnen' : 'Deny',
            tonal: true,
            dense: true,
            onTap: _close,
          ),
          ExpressiveButton(
            label: _de ? 'Einmal erlauben' : 'Allow once',
            dense: true,
            onTap: _load,
          ),
        ],
      ),
    ]);
  }

  Widget _message(List<Widget> children) => Center(
    child: SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );

  Widget _error() => _message([
    Text(
      _de
          ? 'Diese Datei lässt sich nicht anzeigen.'
          : 'This file could not be displayed.',
      textAlign: TextAlign.center,
    ),
    if (_failed && widget.url != null) ...[
      const SizedBox(height: 16),
      Center(
        child: ExpressiveButton(
          label: AppLocalizations.of(context)?.retry ?? 'Retry',
          dense: true,
          onTap: _load,
        ),
      ),
    ],
  ]);
}

class _Viewer extends StatefulWidget {
  const _Viewer({
    required super.key,
    required this.pdf,
    required this.bytes,
    required this.title,
    required this.error,
  });

  final bool pdf;
  final Uint8List bytes;
  final String title;
  final Widget Function() error;

  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  // PDFium holds documents by source name. Two tabs may have identical
  // filenames and different contents. Never use a signed URL.
  static int _nextPdf = 0;
  late final String _pdfName = 'preview-${_nextPdf++}.pdf';
  final _pdf = PdfViewerController();
  final _image = TransformationController();
  bool get _de => Localizations.localeOf(context).languageCode == 'de';

  @override
  void dispose() {
    _image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Stack(
      fit: StackFit.expand,
      children: [
        if (widget.pdf)
          PdfViewer.data(
            widget.bytes,
            sourceName: _pdfName,
            controller: _pdf,
            params: PdfViewerParams(
              scrollByMouseWheel: 1.0,
              textSelectionParams: const PdfTextSelectionParams(),
              errorBannerBuilder: (_, _, _, _) => widget.error(),
            ),
          )
        else
          InteractiveViewer(
            transformationController: _image,
            maxScale: 8,
            minScale: 1,
            child: Image(
              image: DisplaySizeImage(
                MemoryImage(widget.bytes),
                width: 3072,
                height: 3072,
              ),
              fit: BoxFit.contain,
              semanticLabel: widget.title,
              errorBuilder: (_, _, _) => widget.error(),
            ),
          ),
        Positioned(
          bottom: 12,
          right: 12,
          child: Row(
            spacing: 4,
            children: [
              ExpressiveIconButton(
                hugeIcon: HugeIcons.remove01,
                size: 36,
                tooltip: _de ? 'Verkleinern' : 'Zoom out',
                onTap: () => _zoom(-1, box.biggest),
              ),
              ExpressiveIconButton(
                hugeIcon: HugeIcons.plusSign,
                size: 36,
                tooltip: _de ? 'Vergrößern' : 'Zoom in',
                onTap: () => _zoom(1, box.biggest),
              ),
              ExpressiveIconButton(
                hugeIcon: HugeIcons.maximize01,
                size: 36,
                tooltip: _de ? 'Einpassen' : 'Fit to view',
                onTap: () => _zoom(0, box.biggest),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  void _zoom(int direction, Size size) {
    if (widget.pdf) {
      if (!_pdf.isReady) return;
      if (direction == 0) {
        final fit = _pdf.calcFitZoomMatrices();
        if (fit.isNotEmpty) unawaited(_pdf.goTo(fit.first.matrix));
      } else {
        unawaited(direction > 0 ? _pdf.zoomUp() : _pdf.zoomDown());
      }
      return;
    }
    final scale = _image.value.getMaxScaleOnAxis();
    final next = (scale * (direction > 0 ? 1.25 : .8)).clamp(1.0, 8.0);
    if (direction == 0 || next == 1) {
      _image.value = Matrix4.identity();
      return;
    }
    final center = size.center(Offset.zero);
    _image.value = Matrix4.identity()
      ..translateByDouble(center.dx, center.dy, 0, 1)
      ..scaleByDouble(next / scale, next / scale, 1, 1)
      ..translateByDouble(-center.dx, -center.dy, 0, 1)
      ..multiply(_image.value);
  }
}
