import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/core/files/file_save_service.dart';
import 'package:chuk_chat/features/voice/voice_call_models.dart';
import 'package:chuk_chat/features/voice/widgets/voice_call_stage.dart';
import 'package:chuk_chat/features/voice/widgets/voice_file_stage.dart';

/// A 1x1 transparent PNG.
final Uint8List _png = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(
    body: Center(child: SizedBox(width: 360, height: 420, child: child)),
  ),
);

VoiceCard _card(String kind, String name, String mime) => VoiceCard(
  id: 'artifact-blob/$name',
  kind: kind,
  title: name,
  at: DateTime.utc(2026),
  data: <String, dynamic>{
    'storagePath': 'blob/$name',
    'filename': name,
    'mime': mime,
    'sizeBytes': 1536,
  },
);

void main() {
  late Future<Uint8List> Function(String) oldBytes;
  late Future<SaveOutcome> Function(Uint8List, String) oldSave;
  final List<String> reads = <String>[];
  final List<String> saved = <String>[];

  setUp(() {
    oldBytes = voiceArtifactBytes;
    oldSave = voiceArtifactSave;
    reads.clear();
    saved.clear();
    voiceArtifactBytes = (String path) async {
      reads.add(path);
      return _png;
    };
    voiceArtifactSave = (Uint8List bytes, String name) async {
      saved.add(name);
      return SaveOutcome.cancelled;
    };
  });

  tearDown(() {
    voiceArtifactBytes = oldBytes;
    voiceArtifactSave = oldSave;
  });

  testWidgets('a host picture draws from its stored bytes on the stage', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      _host(
        VoiceCardStage(
          card: _card('image', 'hall.png', 'image/png'),
          onClose: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(reads, <String>['blob/hall.png']);
    expect(find.byType(VoiceArtifactImage), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('hall.png'), findsOneWidget);
  });

  testWidgets('a zip is a file card with its size and a Save button', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      _host(
        VoiceCardStage(
          card: _card('file', 'hall.zip', 'application/zip'),
          onClose: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(VoiceFileCard), findsOneWidget);
    expect(find.text('hall.zip'), findsOneWidget);
    expect(find.text('1.5 KB'), findsOneWidget);
    // Nothing is read before the user asks for the file.
    expect(reads, isEmpty);

    await tester.tap(find.byKey(const ValueKey<String>('voice-file-save')));
    await tester.pumpAndSettle();
    expect(reads, <String>['blob/hall.zip']);
    expect(saved, <String>['hall.zip']);
  });

  testWidgets('a stored picture that cannot be read shows a placeholder', (
    WidgetTester tester,
  ) async {
    voiceArtifactBytes = (String path) async => throw StateError('gone');
    await tester.pumpWidget(
      _host(VoiceArtifactImage(card: _card('image', 'x.png', 'image/png'))),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
