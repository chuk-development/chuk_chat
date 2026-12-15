// lib/features/chat/models/chat_failure_codes.dart
//
// Every failure code a chat turn can end on, in one table: the codes the
// server sends on `/v2/ws` (api_server `chat/failure_codes.py`, keep the
// two the same) and the codes the app raises itself
// ([StreamErrorCodes]). docs/OFFLINE_SEND.md, "Failure codes".
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';

/// The failure family of a code (the names of the deepseek-harness
/// `LLM_FAILURE_CODES`).
enum ChatFailureKind {
  rateLimit,
  server,
  timeout,
  transport,
  emptyResponse,
  streamClosed,
  invalidToolArguments,
  billing,
  rejected,
  protocol,
  cancelled,
}

/// One row of the table.
class ChatFailureCode {
  const ChatFailureCode(
    this.code,
    this.kind, {
    this.local = false,
    this.byClass = false,
  });

  final String code;
  final ChatFailureKind kind;

  /// Raised by the app, never sent by the server.
  final bool local;

  /// When the upstream `class` is known, it decides (`rate_limit` and
  /// `server` are transient, every other class is a rejection); without
  /// one, [kind] does.
  final bool byClass;
}

abstract final class ChatFailureCodes {
  /// Kinds after which "Continue generating" makes sense: the failure was
  /// transient, a new request of the same turn can succeed.
  static const Set<ChatFailureKind> continuableKinds = <ChatFailureKind>{
    ChatFailureKind.rateLimit,
    ChatFailureKind.server,
    ChatFailureKind.timeout,
    ChatFailureKind.transport,
    ChatFailureKind.emptyResponse,
    ChatFailureKind.streamClosed,
    ChatFailureKind.invalidToolArguments,
  };

  /// Upstream classes (`ErrorEvent.errorClass`) that are transient.
  static const Set<String> transientClasses = <String>{'rate_limit', 'server'};

  /// Raised by the tool loop when a tool call's arguments are not valid
  /// JSON. The loop does not fail the turn: it tells the model which call
  /// broke and asks once more (`ToolCallHandler`, malformed arguments).
  static const String invalidToolArguments = 'invalid_tool_arguments';

  static const List<ChatFailureCode> all = <ChatFailureCode>[
    // Server: upstream (provider) failures.
    ChatFailureCode(
      StreamErrorCodes.upstreamNetwork,
      ChatFailureKind.transport,
    ),
    ChatFailureCode(
      StreamErrorCodes.upstreamNoStream,
      ChatFailureKind.emptyResponse,
    ),
    ChatFailureCode('upstream_no_output', ChatFailureKind.emptyResponse),
    ChatFailureCode(
      StreamErrorCodes.upstreamFirstByteTimeout,
      ChatFailureKind.timeout,
    ),
    ChatFailureCode(
      StreamErrorCodes.upstreamInterrupted,
      ChatFailureKind.streamClosed,
    ),
    ChatFailureCode(
      StreamErrorCodes.upstreamStatus,
      ChatFailureKind.server,
      byClass: true,
    ),
    ChatFailureCode(
      'upstream_rejected',
      ChatFailureKind.rejected,
      byClass: true,
    ),
    ChatFailureCode('provider_unavailable', ChatFailureKind.server),
    ChatFailureCode('model_unavailable', ChatFailureKind.rejected),
    ChatFailureCode('image_unsupported', ChatFailureKind.rejected),
    ChatFailureCode('invalid_provider', ChatFailureKind.rejected),
    ChatFailureCode('chat_unconfigured', ChatFailureKind.server),
    // Server: its own checks.
    ChatFailureCode('rate_limited', ChatFailureKind.rateLimit),
    ChatFailureCode(StreamErrorCodes.billing, ChatFailureKind.billing),
    ChatFailureCode('cache_miss', ChatFailureKind.protocol),
    ChatFailureCode('invalid_payload', ChatFailureKind.protocol),
    ChatFailureCode('invalid_history', ChatFailureKind.protocol),
    ChatFailureCode(
      StreamErrorCodes.invalidClientRequestId,
      ChatFailureKind.protocol,
    ),
    ChatFailureCode(
      StreamErrorCodes.clientRequestIdConflict,
      ChatFailureKind.protocol,
    ),
    ChatFailureCode('cancelled', ChatFailureKind.cancelled),
    // Server: socket frames.
    ChatFailureCode('too_large', ChatFailureKind.protocol),
    ChatFailureCode('too_many_inflight', ChatFailureKind.rateLimit),
    ChatFailureCode('duplicate_req_id', ChatFailureKind.protocol),
    ChatFailureCode('invalid_json', ChatFailureKind.protocol),
    ChatFailureCode('invalid_frame', ChatFailureKind.protocol),
    ChatFailureCode('invalid_req_id', ChatFailureKind.protocol),
    ChatFailureCode('invalid_type', ChatFailureKind.protocol),
    ChatFailureCode('invalid_tool', ChatFailureKind.protocol),
    ChatFailureCode('unknown_tool', ChatFailureKind.protocol),
    // App: raised locally.
    ChatFailureCode(
      StreamErrorCodes.connectionLost,
      ChatFailureKind.transport,
      local: true,
    ),
    ChatFailureCode(
      StreamErrorCodes.idleTimeout,
      ChatFailureKind.timeout,
      local: true,
    ),
    ChatFailureCode(
      StreamErrorCodes.streamFailure,
      ChatFailureKind.streamClosed,
      local: true,
    ),
    ChatFailureCode(
      StreamErrorCodes.streamInterrupted,
      ChatFailureKind.streamClosed,
      local: true,
    ),
    ChatFailureCode(
      StreamErrorCodes.requestPending,
      ChatFailureKind.server,
      local: true,
    ),
    ChatFailureCode(
      StreamErrorCodes.duplicateInFlight,
      ChatFailureKind.server,
      local: true,
    ),
    // Billed, but the server kept no copy: a continue has nothing to go on
    // from, only a new send gives an answer.
    ChatFailureCode(
      StreamErrorCodes.duplicateUnavailable,
      ChatFailureKind.rejected,
      local: true,
    ),
    ChatFailureCode(
      invalidToolArguments,
      ChatFailureKind.invalidToolArguments,
      local: true,
    ),
  ];

  static final Map<String, ChatFailureCode> _byCode = <String, ChatFailureCode>{
    for (final ChatFailureCode c in all) c.code: c,
  };

  /// The table row of [code], or null for a code the table does not know.
  static ChatFailureCode? of(String? code) =>
      code == null ? null : _byCode[code];

  /// Whether a turn that ended on [code] may offer "Continue generating".
  /// [errorClass] is the server's `class` (`ErrorEvent.errorClass`).
  static bool continuable(String? code, {String? errorClass}) {
    final ChatFailureCode? row = of(code);
    if (row == null) return false;
    if (row.byClass && errorClass != null) {
      return transientClasses.contains(errorClass);
    }
    return continuableKinds.contains(row.kind);
  }
}
