import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/chat/services/chat_api_service.dart'
    show ChatApiService;
import 'package:chuk_chat/features/chat/screens/chat_ui_desktop.dart';
import 'package:chuk_chat/features/chat/composer/audio_recording_handler.dart';

class _Recorder extends Fake implements AudioRecordingHandler {
  @override
  bool get isMicActive => true;
  @override
  bool get isTranscribingAudio => false;
  @override
  Future<TranscriptionResult?> stopAndTranscribe({
    required ChatApiService apiService,
    required Future<String?> Function() getAccessToken,
    Future<String?> Function()? prompt,
    VoidCallback? onStateChanged,
  }) async => TranscriptionResult(success: true, text: 'dictated question');
}

class _Chat extends ChukChatUIDesktop {
  _Chat({required super.autoSendVoiceTranscription})
    : super(
        onToggleSidebar: () {},
        selectedChatId: null,
        onChatIdChanged: (_) {},
        isSidebarExpanded: false,
        isCompactMode: false,
        showReasoningTokens: false,
        showModelInfo: false,
        showTps: false,
      );

  @override
  ChukChatUIDesktopState createState() => _ChatState();
}

class _ChatState extends ChukChatUIDesktopState {
  @override
  final AudioRecordingHandler audioHandler = _Recorder();

  String? sent;
  @override
  Future<void> sendMessage() async {
    sent = composerController.text;
  }
}

void main() {
  for (final autoSend in [true, false]) {
    testWidgets('idle desktop dictation, auto-send = $autoSend', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      const record = MethodChannel('com.llfbandit.record/messages');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(record, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(record, null));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: _Chat(autoSendVoiceTranscription: autoSend),
        ),
      );
      await tester.pumpAndSettle();
      final state = tester.state<_ChatState>(find.byType(_Chat));
      state.activeChatId = 'existing-chat';
      await state.handleAudioSend();
      expect(state.followUps.isEmpty, isTrue);
      expect(state.sent, autoSend ? 'dictated question' : null);
      if (!autoSend) expect(state.composerController.text, 'dictated question');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
}
