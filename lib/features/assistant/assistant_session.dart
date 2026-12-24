import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/assistant/assistant_account.dart';
import 'package:chuk_chat/features/assistant/assistant_bridge.dart';
import 'package:chuk_chat/features/assistant/assistant_config.dart';
import 'package:chuk_chat/features/assistant/assistant_microphone.dart';
import 'package:chuk_chat/features/assistant/assistant_result.dart';
import 'package:chuk_chat/features/assistant/assistant_tools.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/chat/services/chat_api_service.dart';
import 'package:chuk_chat/core/network/api_config_service.dart';
import 'package:chuk_chat/core/errors/user_error.dart';
import 'package:chuk_chat/features/chat/streaming/websocket_chat_service.dart';
import 'package:chuk_chat/core/platform/permission_handler_stub.dart'
    if (dart.library.io) 'package:permission_handler/permission_handler.dart';

/// Where one assistant turn currently stands.
enum AssistantPhase {
  starting,
  listening,
  transcribing,
  thinking,
  acting,
  paused,
  error,
}

/// The history to send with [message].
///
/// The server appends a non-empty `message` as the last user turn itself
/// (`api_server/routers/ai/multiplex.py`, after the history loop). The session
/// records the transcript in its history before the first pass, so sending
/// both put the same question in front of the model twice. When the history
/// ends with that very user turn and [message] is not empty, the turn is left
/// out of the history. Later passes send an empty message (the tool results
/// are the input) and keep the full history.
@visibleForTesting
List<Map<String, dynamic>> assistantRequestHistory(
  List<Map<String, dynamic>> history,
  String message,
) {
  final copy = List<Map<String, dynamic>>.from(history);
  if (message.isEmpty || copy.isEmpty) return copy;
  final last = copy.last;
  if (last['role'] == 'user' && last['content'] == message) {
    copy.removeLast();
  }
  return copy;
}

/// The whole assistant turn: endpointed microphone, transcription through the
/// API proxy, one hard-wired model with native tool calls, and device tools.
///
/// Everything goes through the same proxy the chat uses — `/v1/ai/transcribe-
/// audio` for speech and the multiplexed `/v2/ws` socket for the model — so
/// there is no second API key and no second account on the device.
///
/// The answer is **written, never spoken.** Reading it out is slower than
/// showing it, it cannot carry a list or a card, and it forces the microphone
/// to pause for the length of the answer.
class AssistantSession extends ChangeNotifier {
  AssistantSession({
    ChatApiService? apiService,
    Future<String?> Function()? accessToken,
    Future<PermissionStatus> Function()? permission,
    Stream<Uint8List> Function()? audio,
  }) : _api = apiService ?? const ChatApiService(),
       _accessToken = accessToken ?? AssistantAccount.current.token,
       _permission = permission ?? (() => Permission.microphone.request()),
       _audio = audio ?? AssistantBridge.audio;

  final ChatApiService _api;
  final Future<String?> Function() _accessToken;
  final Future<PermissionStatus> Function() _permission;
  final Stream<Uint8List> Function() _audio;
  final List<Map<String, dynamic>> _history = <Map<String, dynamic>>[];
  StreamSubscription<Uint8List>? _capture;
  Timer? _firstFrame;
  Uint8List? _pendingAudio;
  bool _permissionBlocked = false;
  bool get permissionBlocked => _permissionBlocked;
  bool get canRetryAudio =>
      _pendingAudio != null && _phase == AssistantPhase.error;

  AssistantSettings _settings = const AssistantSettings();

  AssistantPhase _phase = AssistantPhase.starting;
  String _userText = '';
  String _answer = '';
  String _error = '';
  final level = ValueNotifier<double>(0);
  bool _muted = false;
  int _generation = 0;
  bool _disposed = false;
  List<AssistantToolRun> _tools = <AssistantToolRun>[];
  AssistantCard? _card;

  AssistantPhase get phase => _phase;
  AssistantSettings get settings => _settings;

  /// The transcribed user utterance of the current turn.
  String get userText => _userText;

  /// The assistant answer text.
  String get answer => _answer;

  /// Non-empty when the session cannot continue.
  String get error => _error;

  bool get muted => _muted;
  bool get listening => _phase == AssistantPhase.listening;

  /// Tool calls of the current turn, oldest first.
  List<AssistantToolRun> get tools => List.unmodifiable(_tools);

  /// The visual result of the current turn, if a tool produced one.
  AssistantCard? get card => _card;

  bool get busy =>
      _phase == AssistantPhase.starting ||
      _phase == AssistantPhase.transcribing ||
      _phase == AssistantPhase.thinking ||
      _phase == AssistantPhase.acting;

  String get statusLabel => switch (_phase) {
    AssistantPhase.starting => 'Mikrofon startet …',
    AssistantPhase.listening => 'Ich höre zu',
    AssistantPhase.transcribing => 'Erkenne Sprache …',
    AssistantPhase.thinking => 'Denke nach …',
    AssistantPhase.acting => 'Führe aus …',
    AssistantPhase.paused => 'Mikrofon pausiert',
    AssistantPhase.error => 'Fehler',
  };

  Future<void> start() async {
    if (_disposed || _generation != 0) return;
    _history
      ..clear()
      ..add({'role': 'system', 'content': _systemPrompt()});
    unawaited(_loadSettings());
    // Resolve the account in parallel. Only a completed utterance needs it.
    // The account service shares an in-flight recovery with the send path.
    unawaited(_accessToken().then<void>((_) {}, onError: (Object _) {}));
    await _listen();
  }

  Future<void> _loadSettings() async {
    try {
      _settings = await AssistantSettingsStore.load();
    } catch (_) {
      // The default language also works without preferences.
    }
  }

  Future<void> _listen() async {
    if (_disposed) return;
    final generation = ++_generation;
    _muted = false;
    _permissionBlocked = false;
    _set(AssistantPhase.starting);
    try {
      final permission = await _permission();
      if (_disposed || generation != _generation) return;
      if (!permission.isGranted) {
        _permissionBlocked = permission.isPermanentlyDenied;
        _fail('Erlaube Chuk Chat den Zugriff auf das Mikrofon.');
        return;
      }
      final mic = AssistantMicrophone(
        onUtterance: (wav) => unawaited(_onUtterance(wav)),
        onLevel: (value) => level.value = value,
      );
      void interrupted() {
        if (_disposed || generation != _generation) return;
        _stopCapture();
        _fail('Das Mikrofon liefert keinen Ton. Bitte erneut versuchen.');
      }

      _firstFrame = Timer(const Duration(seconds: 4), interrupted);
      _capture = _audio().listen(
        (frame) {
          if (_disposed || generation != _generation || frame.isEmpty) return;
          if (_firstFrame != null) {
            _firstFrame?.cancel();
            _firstFrame = null;
            _set(AssistantPhase.listening);
          }
          mic.feed(frame);
        },
        onError: (Object _) => interrupted(),
        onDone: interrupted,
      );
    } catch (_) {
      if (_disposed || generation != _generation) return;
      _stopCapture();
      _fail('Mikrofon konnte nicht gestartet werden.');
    }
  }

  void _stopCapture() {
    ++_generation;
    _firstFrame?.cancel();
    _firstFrame = null;
    unawaited(_capture?.cancel());
    _capture = null;
    level.value = 0;
  }

  Future<void> toggleMute() async {
    if (_disposed || busy) return;
    if (_permissionBlocked) {
      await AssistantBridge.openAppDetailsSettings();
      return;
    }
    final pending = _pendingAudio;
    if (pending != null) {
      await _onUtterance(pending);
    } else if (listening) {
      _stopCapture();
      _muted = true;
      _set(AssistantPhase.paused);
    } else {
      await _listen();
    }
  }

  /// Push the visible screen text into the conversation, so the next question
  /// already has the context without spending a tool round on it.
  Future<void> attachScreenContext() async {
    try {
      final context = await AssistantBridge.getCurrentContext();
      final text = (context['visibleText'] ?? '').toString();
      if (text.trim().isEmpty) return;
      _history.add({
        'role': 'system',
        'content':
            'Sichtbarer Bildschirm (${context['packageName']}):\n'
            '${text.length > 4000 ? text.substring(0, 4000) : text}',
      });
      _notify();
    } catch (error) {
      if (kDebugMode) {
        debugPrint('assistant screen context failed: ${error.runtimeType}');
      }
    }
  }

  Future<void> _onUtterance(Uint8List wav) async {
    if (_disposed || _muted || busy) return;
    _stopCapture();
    _tools = <AssistantToolRun>[];
    _card = null;
    _answer = '';
    _userText = '';
    _pendingAudio = wav;
    _set(AssistantPhase.transcribing);
    try {
      await _runTurn(wav);
    } catch (error) {
      if (_disposed) return;
      if (error is TranscriptionException &&
          !TranscriptionException.shouldRetry(error)) {
        _pendingAudio = null;
      }
      _fail(_humanError(error));
    }
    if (!_disposed && _phase != AssistantPhase.error) await _listen();
  }

  Future<void> _runTurn(Uint8List wav) async {
    var token = await _accessToken().timeout(const Duration(seconds: 30));
    if (_disposed) return;
    if (token == null || token.isEmpty) {
      _pendingAudio = null;
      _fail('Öffne Chuk Chat und melde dich an, um Sprache zu erkennen.');
      return;
    }
    Future<TranscriptionResult> upload(String current) =>
        _api.transcribeAudioBytes(
          bytes: wav,
          filename: 'assistant.wav',
          accessToken: current,
          language: _settings.language,
        );

    TranscriptionResult transcription;
    try {
      transcription = await upload(token);
    } on TranscriptionException catch (error) {
      if (_disposed || error.statusCode != 401) rethrow;
      // The launcher may have rotated the pair during the upload. Never
      // force a second rotation or resend with the same rejected token.
      final updated = await _accessToken().timeout(const Duration(seconds: 30));
      if (_disposed) return;
      if (updated == null || updated.isEmpty || updated == token) rethrow;
      token = updated;
      transcription = await upload(updated);
    }
    if (_disposed) return;
    _pendingAudio = null;
    final transcript = transcription.text.trim();
    if (transcript.isEmpty) return;

    final activeToken = token;
    _userText = transcript;
    _history.add({'role': 'user', 'content': transcript});
    _set(AssistantPhase.thinking);

    final runtime = AssistantToolRuntime(
      serverUrl: ApiConfigService.apiBaseUrl,
      serverHeaders: {'Authorization': 'Bearer $token'},
      describeScreenshot: (question, base64Jpeg) =>
          _describeScreenshot(question, base64Jpeg, activeToken),
      language: _settings.language,
    );

    var nextMessage = transcript;
    for (var round = 0; round < kAssistantMaxToolRounds; round++) {
      final pass = await _chatPass(message: nextMessage, token: token);
      if (_disposed) return;
      if (pass.error != null) {
        _fail(pass.error!);
        return;
      }

      if (pass.toolCalls.isEmpty) {
        _answer = pass.content.trim();
        break;
      }

      _set(AssistantPhase.acting);
      _history.add({
        'role': 'assistant',
        'content': pass.content.trim().isEmpty ? null : pass.content.trim(),
        'tool_calls': [
          for (final call in pass.toolCalls)
            {
              'id': call.id,
              'type': 'function',
              'function': {'name': call.name, 'arguments': call.arguments},
            },
        ],
      });

      for (final call in pass.toolCalls) {
        final tool = assistantToolsByName[call.name];
        final args = _decodeArguments(call.arguments);
        final run = AssistantToolRun(
          name: call.name,
          label: tool?.label(args) ?? call.name,
        );
        _tools = [..._tools, run];
        _notify();

        if (_disposed) return;
        await runAssistantTool(run: run, args: args, runtime: runtime);
        if (_disposed) return;
        if (run.card != null) _card = run.card;
        _history.add({
          'role': 'tool',
          'tool_call_id': call.id,
          'content': run.content,
        });
        _notify();
      }

      // The tool results ARE the model's next input, not a synthetic user
      // turn — the same shape the chat tool loop uses.
      nextMessage = '';
    }

    if (_answer.isEmpty) {
      _answer = 'Dazu habe ich keine Antwort gefunden.';
    }
    _history.add({'role': 'assistant', 'content': _answer});
    _trimHistory();
  }

  /// One request to the model. Returns the assembled content and any native
  /// tool calls it asked for.
  Future<_AssistantPass> _chatPass({
    required String message,
    required String token,
  }) async {
    final content = StringBuffer();
    final toolCalls = <NativeToolCall>[];
    String? error;

    await for (final event in WebSocketChatService.sendStreamingChat(
      accessToken: token,
      message: message,
      modelId: kAssistantModelId,
      providerSlug: kAssistantProviderSlug,
      history: assistantRequestHistory(_history, message),
      maxTokens: kAssistantMaxTokens,
      temperature: 0.3,
      reasoningEffort: kAssistantReasoningEffort,
      tools: assistantToolSchemas,
    )) {
      if (_disposed) break;
      switch (event) {
        case ContentEvent(text: final chunk):
          content.write(chunk);
        case FinalContentEvent(text: final text):
          content
            ..clear()
            ..write(text);
        case ToolCallsEvent(calls: final incoming):
          toolCalls.addAll(incoming);
        case ErrorEvent(message: final failure):
          error ??= failure;
        default:
          break;
      }
    }

    return _AssistantPass(
      content: content.toString(),
      toolCalls: toolCalls,
      error: error,
    );
  }

  /// One-shot vision call for `look_at_screen`. GLM 5.3 Flash is multimodal,
  /// so the screenshot goes to the same model as a data URI.
  Future<String> _describeScreenshot(
    String question,
    String base64Jpeg,
    String token,
  ) async {
    final buffer = StringBuffer();
    await for (final event in WebSocketChatService.sendStreamingChat(
      accessToken: token,
      message: question,
      modelId: kAssistantModelId,
      providerSlug: kAssistantProviderSlug,
      systemPrompt:
          'Beschreibe knapp und sachlich, was auf dem Bildschirmfoto zu sehen '
          'ist, und beantworte die Frage dazu. Keine Aufzaehlungen.',
      maxTokens: 400,
      temperature: 0.2,
      reasoningEffort: kAssistantReasoningEffort,
      images: ['data:image/jpeg;base64,$base64Jpeg'],
    )) {
      if (_disposed) return '';
      if (event is ContentEvent) buffer.write(event.text);
      if (event is FinalContentEvent) {
        buffer
          ..clear()
          ..write(event.text);
      }
      if (event is ErrorEvent) return 'Bild konnte nicht gelesen werden.';
    }
    final text = buffer.toString().trim();
    return text.isEmpty
        ? 'Auf dem Bild war nichts Eindeutiges zu sehen.'
        : text;
  }

  void _trimHistory() {
    // Keep the system prompt plus the last 24 turn messages.
    if (_history.length <= 25) return;
    final system = _history.first;
    final tail = _history.sublist(_history.length - 24);
    // A tool message must never lead, it would reference a dropped call.
    while (tail.isNotEmpty && tail.first['role'] == 'tool') {
      tail.removeAt(0);
    }
    _history
      ..clear()
      ..add(system)
      ..addAll(tail);
  }

  String _systemPrompt() {
    final now = DateTime.now();
    return '''
Du bist der Assistent von Chuk Chat auf einem Android-Telefon. Du liegst als
Fläche über der App, die der Nutzer gerade offen hat.

Regeln:
- Antworte auf Deutsch und kurz. Die Antwort wird gelesen, nicht vorgelesen.
- Markdown ist erlaubt und erwünscht, solange es die Antwort schneller lesbar
  macht: **fett** für die eine Zahl oder den einen Namen, auf den es ankommt,
  eine kurze Liste für mehrere gleichartige Dinge, `code` für Befehle und
  Werte. Keine Überschriften, keine Tabellen, keine Absätze zum Aufwärmen.
- Höchstens drei Sätze oder fünf Listenpunkte.
- Wenn der Nutzer sich auf "das hier", "diese Seite" oder den Bildschirm bezieht,
  rufe zuerst read_screen auf.
- Für Bilder, Karten oder Layout-Fragen nutze look_at_screen.
- Will der Nutzer irgendwo hin, rufe sofort open_maps mit navigate=true auf.
  Nicht nachfragen, nicht die Adresse vorlesen, nicht erst bestätigen lassen.
  Danach ein Satz, wohin es geht — mehr nicht.
- Soll ein Ort nur gezeigt werden, dasselbe Werkzeug mit navigate=false.
- Für Orte und Lokale in der Nähe zuerst get_location, dann search_places oder
  search_restaurants. Die Liste sieht der Nutzer, zähle sie nicht auf: sage, wie
  viele es sind und nenne höchstens den besten Treffer.
- Für Fakten, Preise und Nachrichten nutze web_search.
- Führe Geräteaktionen nur aus, wenn der Nutzer sie verlangt.
- Erfinde keine Werte. Wenn ein Werkzeug einen Fehler liefert, sage das kurz.

Aktuelle Zeit: ${now.toIso8601String()}.
''';
  }

  static Map<String, dynamic> _decodeArguments(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (error) {
      if (kDebugMode) {
        // The arguments carry user content — an SMS body, a contact name, a
        // search query. Length only.
        debugPrint(
          'assistant tool arguments are not valid JSON '
          '(${trimmed.length} chars)',
        );
      }
    }
    return <String, dynamic>{};
  }

  /// What the assistant (German only) says when a turn failed. The status
  /// or the error type picks the sentence; neither is shown (CHAT-434). The
  /// wording follows the app's own error sentences (`err*` in strings_de).
  static String _humanError(Object error) {
    logUserError(error, null, 'AssistantSession');
    if (error is TranscriptionException) {
      return switch (error.statusCode) {
        401 => 'Die Sitzung konnte nicht bestätigt werden. Öffne Chuk Chat.',
        402 => 'Dein Guthaben für die Spracherkennung ist aufgebraucht.',
        429 => 'Zu viele Versuche in kurzer Zeit. Warte eine Minute.',
        final int code when code >= 500 =>
          'Die Spracherkennung hat gerade ein Problem. Versuch es in einer '
              'Minute noch mal.',
        _ =>
          'Die Spracherkennung ist gerade nicht erreichbar. Versuch es noch '
              'mal.',
      };
    }
    return switch (classifyError(error).kind) {
      UserErrorKind.offline => 'Keine Internetverbindung.',
      UserErrorKind.timeout => 'Der Server hat zu lange nicht geantwortet.',
      UserErrorKind.signedOut =>
        'Die Sitzung konnte nicht bestätigt werden. Öffne Chuk Chat.',
      UserErrorKind.noCredit => 'Dein Guthaben ist aufgebraucht.',
      UserErrorKind.rateLimited =>
        'Zu viele Versuche in kurzer Zeit. Warte eine Minute.',
      UserErrorKind.serverDown =>
        'Unser Server hat gerade ein Problem. Versuch es in einer Minute '
            'noch mal.',
      _ => 'Das hat nicht geklappt. Versuch es gleich noch mal.',
    };
  }

  void _set(AssistantPhase phase) {
    _phase = phase;
    if (phase != AssistantPhase.error) _error = '';
    _notify();
  }

  void _fail(String message) {
    _error = message;
    _phase = AssistantPhase.error;
    _notify();
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopCapture();
    _pendingAudio = null;
    level.dispose();
    super.dispose();
  }
}

@immutable
class _AssistantPass {
  const _AssistantPass({
    required this.content,
    required this.toolCalls,
    this.error,
  });

  final String content;
  final List<NativeToolCall> toolCalls;
  final String? error;
}
