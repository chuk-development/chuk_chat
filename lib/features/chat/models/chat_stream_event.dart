/// Events that can be received from chat streaming services.
///
/// This sealed class represents all possible events that can occur during
/// a streaming chat session, whether over HTTP streaming or WebSocket.
///
/// Used by:
/// - `StreamingChatService` (HTTP streaming)
/// - `WebSocketChatService` (WebSocket streaming)
/// - `StreamingManager` (unified interface)
sealed class ChatStreamEvent {
  const ChatStreamEvent();

  const factory ChatStreamEvent.content(String text) = ContentEvent;
  const factory ChatStreamEvent.finalContent(String text) = FinalContentEvent;
  const factory ChatStreamEvent.reasoning(String text) = ReasoningEvent;
  const factory ChatStreamEvent.usage(Map<String, dynamic> usage) = UsageEvent;
  const factory ChatStreamEvent.meta(Map<String, dynamic> meta) = MetaEvent;
  const factory ChatStreamEvent.tps(double tokensPerSecond) = TpsEvent;
  const factory ChatStreamEvent.toolCalls(List<NativeToolCall> calls) =
      ToolCallsEvent;
  const factory ChatStreamEvent.error(
    String message, {
    String? code,
    String? errorClass,
    double? retryAfterSeconds,
  }) = ErrorEvent;
  const factory ChatStreamEvent.heartbeat({int seq, double? elapsedSeconds}) =
      HeartbeatEvent;
  const factory ChatStreamEvent.done() = DoneEvent;
}

/// A native OpenAI-format tool call assembled from the provider stream.
///
/// The backend accumulates the streamed `delta.tool_calls` fragments (id/name
/// arrive once, `arguments` in pieces) and relays complete calls in one frame.
/// [arguments] is the raw JSON string exactly as assembled — parse it
/// defensively, providers occasionally emit malformed or truncated JSON.
class NativeToolCall {
  final String id;
  final String name;
  final String arguments;

  const NativeToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });

  factory NativeToolCall.fromJson(Map<String, dynamic> json) {
    final fn = json['function'];
    final fnMap = fn is Map ? fn : const <dynamic, dynamic>{};
    return NativeToolCall(
      id: (json['id'] ?? '').toString(),
      name: (fnMap['name'] ?? '').toString(),
      arguments: (fnMap['arguments'] ?? '').toString(),
    );
  }
}

/// Event carrying one or more native tool calls the model requested this turn.
class ToolCallsEvent extends ChatStreamEvent {
  final List<NativeToolCall> calls;
  const ToolCallsEvent(this.calls);
}

/// Event containing message content text.
class ContentEvent extends ChatStreamEvent {
  final String text;
  const ContentEvent(this.text);
}

/// Authoritative completed answer. Replaces streamed provisional content;
/// it is not a delta and must never be appended to an existing answer.
class FinalContentEvent extends ChatStreamEvent {
  final String text;
  const FinalContentEvent(this.text);
}

/// Event containing reasoning/thinking process text.
class ReasoningEvent extends ChatStreamEvent {
  final String text;
  const ReasoningEvent(this.text);
}

/// Event containing token usage information.
class UsageEvent extends ChatStreamEvent {
  final Map<String, dynamic> usage;
  const UsageEvent(this.usage);
}

/// Event containing metadata about the response.
class MetaEvent extends ChatStreamEvent {
  final Map<String, dynamic> meta;
  const MetaEvent(this.meta);
}

/// Event containing tokens per second (TPS) metric.
class TpsEvent extends ChatStreamEvent {
  final double tokensPerSecond;
  const TpsEvent(this.tokensPerSecond);
}

/// Event indicating an error occurred.
class ErrorEvent extends ChatStreamEvent {
  /// Human-readable text. Safe to show, useless to branch on — the server
  /// sends the same sentence for several unrelated failure classes.
  final String message;

  /// Machine-readable failure class from the server (`upstream_network`,
  /// `upstream_status`, `upstream_no_stream`, `cache_miss`, …).
  ///
  /// This is what retry decisions must key off. Classifying by [message]
  /// substrings breaks the moment the wording or the language changes, and
  /// it cannot tell a transient stall from a flat rejection. Null for errors
  /// raised locally rather than by the server.
  final String? code;

  /// Coarse failure class from the server's `class` field (`auth`, `quota`,
  /// `rate_limit`, `context_window_exceeded`, `invalid_request`, `server`).
  /// Null on older servers and for locally raised errors.
  final String? errorClass;

  /// Poll hint of a `duplicate_in_flight` frame (seconds, 1 to 5): the same
  /// request is still running on the server. Null for every other error.
  final double? retryAfterSeconds;

  const ErrorEvent(
    this.message, {
    this.code,
    this.errorClass,
    this.retryAfterSeconds,
  });

  /// Whether this error means the user is out of credits or free messages.
  /// Only the server's `billing` code says that; the UI then shows the
  /// upgrade dialog instead of an error line.
  ///
  /// The `quota` class is NOT enough: it marks any upstream 402 or "out of
  /// credits" body, and that is usually the operator's provider account
  /// (e.g. an empty OpenRouter balance, code `provider_unavailable`). A
  /// paying user then saw "Free Messages Used" and a subscribe button.
  bool get isPaymentRequired => code == StreamErrorCodes.billing;
}

/// Proof of life: the host says the run behind this stream is still running.
///
/// It carries no content and finishes nothing. A model reading a 290k-token
/// prompt sends no token until the prefill is done, and a shell command sends
/// none while it works, so a healthy run can be silent for minutes — this is
/// the only frame that tells that silence apart from a host that is gone.
///
/// [seq] counts up from 1 per run, so a gap in the sequence is visible in the
/// log; [elapsedSeconds] is how long the host says the run has been going.
/// Both are diagnostics — nothing branches on them. A host that never sends a
/// heartbeat is not broken: the app must treat it as an addition, never as a
/// requirement.
class HeartbeatEvent extends ChatStreamEvent {
  final int seq;
  final double? elapsedSeconds;
  const HeartbeatEvent({this.seq = 0, this.elapsedSeconds});
}

/// Event indicating the stream has completed.
class DoneEvent extends ChatStreamEvent {
  const DoneEvent();
}

/// Signature for stream error callbacks.
///
/// [code] is [ErrorEvent.code] where the failure came from the server, and
/// null for locally raised errors. Retry logic must branch on it rather than
/// on the text of [error].
typedef StreamErrorCallback = void Function(String error, {String? code});

/// Failure classes carried on [ErrorEvent.code].
///
/// The server emits the first group; the client raises the second. Both exist
/// so a retry decision is a set lookup instead of a guess at what English
/// sentence the backend happened to send.
abstract final class StreamErrorCodes {
  /// Server ⇄ provider network failure. The server already retried with
  /// backoff and provider fallback before giving up.
  static const String upstreamNetwork = 'upstream_network';

  /// The provider *rejected* the request (e.g. 400/413 on an oversized
  /// payload). Deterministic — the identical request fails the same way.
  static const String upstreamStatus = 'upstream_status';

  /// Provider returned 200 headers and then never sent a body token.
  static const String upstreamNoStream = 'upstream_no_stream';
  static const String upstreamFirstByteTimeout = 'upstream_first_byte_timeout';

  /// The WebSocket died with the request in flight.
  static const String connectionLost = 'connection_lost';

  /// No event arrived within an idle window.
  ///
  /// Raised by `StreamingManager`'s 60-second idle timer in a chuk_chat build.
  /// An Agents build has no such timer — a run reading a 290k-token prompt is
  /// silent for longer than that while working perfectly — but a server that
  /// really did time out may still send this code, and it is worth retrying.
  static const String idleTimeout = 'idle_timeout';

  /// The event stream itself raised.
  static const String streamFailure = 'stream_failure';

  /// The server says the provider stream broke before it finished. What
  /// arrived is a cut answer, not a complete one.
  static const String upstreamInterrupted = 'upstream_interrupted';

  /// The event stream closed without a `done` frame. Raised locally by
  /// `StreamingManager`; the content so far is a cut answer.
  static const String streamInterrupted = 'stream_interrupted';

  /// Out of credits or free messages. Not retryable; the UI shows the
  /// upgrade dialog (see [ErrorEvent.isPaymentRequired]).
  static const String billing = 'billing';

  /// Request idempotency (`client_request_id`, api_server CLAUDE.md
  /// "/v2/ws"). The server still runs the request this id names. Raised by
  /// the multiplex layer for a `duplicate_in_flight` frame; the send layer
  /// polls again and never passes it on.
  static const String duplicateInFlight = 'duplicate_in_flight';

  /// The id names a different request. The send layer re-sends once with a
  /// fresh id.
  static const String clientRequestIdConflict = 'client_request_id_conflict';

  /// The server refused the id's form. The send layer re-sends once with a
  /// fresh id.
  static const String invalidClientRequestId = 'invalid_client_request_id';

  /// Raised locally: the server answered this id before, but kept only a
  /// minimal record (`duplicate` with `truncated: true` and no content). The
  /// answer was billed and cannot be shown; only a new request (new id)
  /// gives one. Counts as accepted: the server had the request.
  static const String duplicateUnavailable = 'duplicate_unavailable';

  /// Raised locally: the request still ran on the server after every poll.
  /// The same id gets the answer later; counts as accepted.
  static const String requestPending = 'request_pending';

  /// Failures where re-sending the SAME `client_request_id` later is safe:
  /// the server either still runs the request (detached after the socket
  /// died) or answers the re-send from its record, so nothing is billed
  /// twice. The headless outbox turn re-queues such a turn instead of
  /// storing the error (docs/OFFLINE_SEND.md).
  static const Set<String> resendSameId = <String>{
    connectionLost,
    requestPending,
  };

  /// Failures worth re-issuing the pass for.
  ///
  /// [upstreamStatus] is deliberately absent: a rejection is not transient,
  /// so retrying burns tokens and the user's time for a guaranteed repeat.
  /// The stall and network classes are in — the server exhausted *its*
  /// options against one provider pin, and a fresh request is routed anew.
  static const Set<String> retryable = <String>{
    upstreamNetwork,
    upstreamNoStream,
    upstreamFirstByteTimeout,
    connectionLost,
    idleTimeout,
    streamFailure,
    upstreamInterrupted,
    streamInterrupted,
    // The pass re-sends the same id, so the server answers it from its
    // record once the running request ends.
    requestPending,
  };
}
