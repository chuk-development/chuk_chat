part of '../relay_events.dart';

/// One tool call that ran, as reported by the executor.
///
/// The executor's `tool` payload carries `name`, `command`, `exit_code`,
/// `stdout`, `stderr` and `timed_out`. Those map onto a short argument form, a
/// short result form, the full detail for the expanded view, and success vs
/// failure. [duration] is only ever set when the host actually reports a
/// `duration_ms` — it is never guessed.
class AgentsRelayTool extends AgentsRelayInbound {
  const AgentsRelayTool(
    this.name, {
    this.status,
    this.arguments,
    this.result,
    this.detail,
    this.exitCode,
    this.timedOut = false,
    this.duration,
    this.failed = false,
    this.replay = false,
    this.mid,
    this.argumentMap,
    this.callId,
    this.startedAt,
    this.completedAt,
    this.raw = const {},
  });

  /// Builds a tool line from a decoded `tool` payload.
  factory AgentsRelayTool.fromPayload(Map<String, dynamic> payload) {
    final name = '${payload['name'] ?? payload['tool'] ?? 'tool'}';
    final status = payload['status'];
    final exitCode = relayWireInt(payload['exit_code']);
    final timedOut = payload['timed_out'] == true;
    final stdout = _asText(payload['stdout']);
    final stderr = _asText(payload['stderr']);
    // The native arguments (docs/WIRE_CONTRACT.md, "Tool events and
    // timestamps"): an object on a current host, a string the loop could not
    // parse, or absent on an old host that only sent `command`.
    final rawArguments = payload['arguments'];
    final argumentMap = rawArguments is Map
        ? Map<String, dynamic>.from(rawArguments)
        : null;
    final arguments = _asText(payload['command']) ?? _asText(rawArguments);
    // Failure is read from the protocol, never from the text: the host's own
    // verdict when it sent one, else a non-zero exit code, a timeout, or an
    // explicit error field.
    final failed =
        status == 'error' ||
        timedOut ||
        (exitCode != null && exitCode != 0) ||
        payload['error'] != null;
    final detailParts = <String>[
      if (stdout != null && stdout.isNotEmpty) stdout,
      if (stderr != null && stderr.isNotEmpty) stderr,
    ];
    // `result` is the text the model got; stdout/stderr are its projection on
    // the shell tools, and the fallback on an old host.
    final result =
        _asText(payload['result']) ??
        _asText(payload['error']) ??
        (stderr != null && stderr.isNotEmpty && failed ? stderr : stdout);
    return AgentsRelayTool(
      name,
      status: status is String ? status : null,
      arguments: arguments,
      result: result,
      detail: detailParts.isEmpty ? null : detailParts.join('\n'),
      exitCode: exitCode,
      timedOut: timedOut,
      duration: _asDuration(payload['duration_ms']),
      failed: failed,
      replay: payload['replay'] == true,
      mid: relayWireInt(payload['mid']),
      argumentMap: argumentMap,
      callId: _asText(payload['call_id']),
      startedAt: epochSecondsToDateTime(payload['started_at']),
      completedAt: epochSecondsToDateTime(payload['completed_at']),
      raw: payload,
    );
  }

  final String name;
  final String? status;

  /// Short form of what the tool was called with (for `run_command`: the
  /// command line).
  final String? arguments;

  /// Short form of what came back.
  final String? result;

  /// The full output, shown only when the line is expanded.
  final String? detail;

  final int? exitCode;
  final bool timedOut;

  /// Wall-clock duration, only when the host reported one.
  final Duration? duration;

  /// True when the protocol says the call failed (non-zero exit, timeout, or an
  /// explicit error).
  final bool failed;

  /// True when this tool line is part of a transcript replay, not a live run.
  final bool replay;

  /// The message-store row id of this call — the replay cursor. See
  /// [AgentsRelayDelta.mid].
  final int? mid;

  /// The native arguments as the model sent them, when the host forwarded
  /// them as an object. Null on an old host (only [arguments] then).
  final Map<String, dynamic>? argumentMap;

  /// The host's id for this call, when it sent one. Live and replay carry the
  /// same id for the same call, so a card keeps its identity across both.
  final String? callId;

  /// The host's clock for the call: when it was dispatched and when its result
  /// came back. Null on an old host; the ledger then uses its own clock.
  final DateTime? startedAt;
  final DateTime? completedAt;

  final Map<String, dynamic> raw;

  static String? _asText(Object? value) => value is String ? value : null;

  static Duration? _asDuration(Object? value) {
    final ms = relayWireInt(value);
    if (ms == null || ms < 0) return null;
    return Duration(milliseconds: ms);
  }
}

/// A file the agent produced and pushed into the thread (§9,
/// `send_file_to_user`).
///
/// The base64 body is decoded exactly **once**, here in the transport, and only
/// the resulting bytes travel on. The encoded string is never kept, so a big
/// screenshot does not sit in memory twice. A body that does not decode, or
/// whose length contradicts the declared [declaredSize], arrives with
/// [bytes] null and [error] set, so the UI can show a failure card instead of
/// crashing.
class AgentsRelayFile extends AgentsRelayInbound {
  const AgentsRelayFile({
    required this.name,
    required this.mimeType,
    required this.declaredSize,
    this.bytes,
    this.error,
    this.replay = false,
    this.mid,
    this.document,
  });

  final String name;
  final String mimeType;
  final int? declaredSize;
  final Uint8List? bytes;
  final String? error;
  final Map<String, dynamic>? document;

  /// True when this file came back from the host's transcript, not from a
  /// live run (docs/WIRE_CONTRACT.md, "Persisted subagent / file / approval
  /// events"). A replayed file carries its row id in [mid].
  final bool replay;
  final int? mid;

  bool get isImage => mimeType.startsWith('image/');
  bool get isValid => bytes != null && error == null;
}

/// One raw RFB byte chunk of the live browser view (§9.1). Opaque on purpose —
/// the RFB protocol is spoken by `flutter_rfb`, never parsed here.
class AgentsRelayBrowserData extends AgentsRelayInbound {
  const AgentsRelayBrowserData(this.bytes);
  final Uint8List bytes;
}

/// Status of the live browser view: `started`, `stopped`, or `error` (§9.1).
class AgentsRelayBrowserView extends AgentsRelayInbound {
  const AgentsRelayBrowserView({
    required this.status,
    this.message = '',
    this.password,
    this.inspectionStream,
    this.vncAvailable = false,
    this.reason = '',
  });
  final String status;
  final String message;

  /// The machine-readable half of [message] (`docs/WIRE_CONTRACT.md`,
  /// bead cowork-qp5i): `opening` / `no_browser` on `started`, and
  /// `no_sandbox` / `no_display` / `vnc_start_failed` / `exec_failed` /
  /// `bridge_failed` on `error`. Empty when there is nothing to explain, and
  /// empty from a host too old to send it — so a reader falls back to the
  /// text only when this is empty, and fails closed when it is a code it does
  /// not know.
  final String reason;

  /// Per-view VNC secret, only on `started` (§9.1 hardening). Never log it.
  final String? password;

  /// New hosts accept a structural element pick for this stream only.
  final String? inspectionStream;
  final bool vncAvailable;
}

class AgentsRelayDocuments extends AgentsRelayInbound {
  const AgentsRelayDocuments(this.payload);
  final Map<String, dynamic> payload;
}

/// Turns a `file` payload into a [AgentsRelayFile], decoding the base64 body
/// exactly once and never keeping the encoded copy. A body that does not
/// decode, is empty, or contradicts the declared size comes back as an error
/// card instead of throwing into the socket read loop.
AgentsRelayFile _fileFromPayload(Map<String, dynamic> payload) {
  final replay = payload['replay'] == true;
  final mid = relayWireInt(payload['mid']);
  final rawName = payload['name'];
  final name = rawName is String && rawName.trim().isNotEmpty
      ? rawName.trim()
      : 'unnamed file';
  final rawMime = payload['mime_type'] ?? payload['mimeType'];
  final mimeType = rawMime is String && rawMime.isNotEmpty
      ? rawMime
      : 'application/octet-stream';
  final rawSize = payload['size'];
  final declaredSize = rawSize is int
      ? rawSize
      : (rawSize is num ? rawSize.toInt() : null);
  AgentsRelayFile invalid(String error) => AgentsRelayFile(
    replay: replay,
    mid: mid,
    name: name,
    mimeType: mimeType,
    declaredSize: declaredSize,
    error: error,
  );
  final data = payload['data'];
  if (data is! String || data.isEmpty) {
    return invalid('The file arrived without a body.');
  }
  final Uint8List bytes;
  try {
    bytes = base64.decode(data);
  } on FormatException {
    return invalid('The file body is not valid base64.');
  }
  if (bytes.isEmpty) return invalid('The file is empty.');
  if (declaredSize != null && declaredSize != bytes.length) {
    return invalid(
      'The file body does not match the declared size '
      '($declaredSize bytes declared, ${bytes.length} received).',
    );
  }
  return AgentsRelayFile(
    replay: replay,
    mid: mid,
    name: name,
    mimeType: mimeType,
    declaredSize: declaredSize,
    bytes: bytes,
    document: payload['document'] is Map
        ? Map<String, dynamic>.from(payload['document'] as Map)
        : null,
  );
}
