import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_media_download.dart';
import 'package:chuk_chat/shared/expressive/expressive_screen.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_media.dart';

import '../../../support/test_app.dart';

class _Download extends PreviewMediaDownload {
  _Download()
    : super(client: MockClient((_) => throw StateError('unexpected')));

  int calls = 0;
  bool closed = false;
  final body = Completer<Uint8List>();

  @override
  Future<Uint8List> fetch(Uri url, {required bool pdf}) {
    calls++;
    return body.future;
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}

void main() {
  final url = Uri.parse('https://files.test/picture.png?x=42');
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
    '60e6kgAAAABJRU5ErkJggg==',
  );
  late _Download download;
  late PreviewOpen request;
  late bool closed;
  Uint8List? loaded;

  void setupMedia() {
    download = _Download();
    request = PreviewOpen(url);
    closed = false;
    loaded = null;
  }

  Widget app({Uint8List? bytes, bool pdf = false}) => testApp(
    ExpressiveScreen(
      showBack: false,
      builder: (_) => Center(
        child: SizedBox(
          width: 240,
          height: 420,
          child: bytes == null
              ? PreviewMedia(
                  chatId: 'research',
                  title: 'The research file with a long title',
                  pdf: pdf,
                  url: url,
                  request: request,
                  onClose: () => closed = true,
                  onLoaded: (data) => loaded = data,
                  createDownload: () => download,
                )
              : PreviewMedia.memory(
                  chatId: 'research',
                  title: 'Cached',
                  pdf: pdf,
                  bytes: bytes,
                  onClose: () => closed = true,
                ),
        ),
      ),
    ),
  );

  for (final kind in ['image', 'pdf', 'auto']) {
    testWidgets('a requested $kind loads once in the foreground', (
      tester,
    ) async {
      setupMedia();
      request = PreviewOpen(url, kind: kind);
      Widget pane(bool active) => TickerMode(
        enabled: active,
        child: app(pdf: kind == 'pdf'),
      );
      await tester.pumpWidget(pane(false));
      await tester.pump();
      expect(download.calls, 0);
      expect(find.text('Allow once'), findsNothing);
      await tester.pumpWidget(pane(true));
      await tester.pump();
      expect(download.calls, 1);
      expect(find.text('Allow once'), findsNothing);
      await tester.pumpWidget(pane(true));
      expect(download.calls, 1);
      request.cancel();
      await tester.pump();
      expect(download.closed, isTrue);
      download.body.complete(png);
      await tester.pump();
      expect(loaded, isNull);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a narrow tab displays the real origin before any request', (
    tester,
  ) async {
    setupMedia();
    await tester.pumpWidget(app(pdf: true));
    await tester.pumpAndSettle();
    expect(find.text('Load this PDF?'), findsOneWidget);
    expect(find.text(url.host), findsOneWidget);
    expect(find.text(url.toString()), findsOneWidget);
    expect(download.calls, 0);
    await tester.tap(find.text('Deny'));
    await tester.pump();
    expect(request.pending, isFalse);
    expect(request.approved, isFalse);
    expect(closed, isTrue);
    expect(download.calls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('expiration prevents late approval', (tester) async {
    setupMedia();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    request.cancel();
    await tester.pump();
    await tester.pump();
    expect(find.text('Allow once'), findsNothing);
    expect(download.calls, 0);
  });

  testWidgets('approval opens an image and cached bytes preserve zoom', (
    tester,
  ) async {
    setupMedia();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow once'));
    expect(download.calls, 1);
    expect(request.pending, isTrue);
    download.body.complete(png);
    await tester.pump();
    await tester.pump();
    expect(request.pending, isFalse);
    expect(request.approved, isTrue);
    expect(loaded, same(png));
    expect(download.closed, isTrue);
    final controller = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    expect(controller.value.getMaxScaleOnAxis(), greaterThan(1));
    await tester.pumpWidget(app(bytes: loaded));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController,
      same(controller),
    );
    await tester.tap(find.byTooltip('Fit to view'));
    await tester.pump();
    expect(controller.value.getMaxScaleOnAxis(), 1);
    expect(download.calls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('close cancels an active download and drops a late result', (
    tester,
  ) async {
    setupMedia();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow once'));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(download.closed, isTrue);
    download.body.complete(png);
    await tester.pump();
    expect(request.pending, isFalse);
    expect(request.approved, isFalse);
    expect(loaded, isNull);
    expect(tester.takeException(), isNull);
  });
}
