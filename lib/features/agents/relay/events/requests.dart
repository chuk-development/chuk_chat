part of '../relay_events.dart';

/// The executor is asking the user to approve one here.now publish before it
/// runs (the connector's `ask` mode). The run **blocks** on the executor until
/// the app answers with a matching decision, so the UI must surface this as a
/// standing prompt, not a transient one. The reply goes back through
/// [AgentsRelayController.sendApprovalDecision], correlated by [approvalId].
class AgentsRelayApprovalRequest extends AgentsRelayInbound {
  const AgentsRelayApprovalRequest({
    required this.approvalId,
    required this.action,
    required this.path,
    required this.name,
    required this.fileCount,
    required this.totalBytes,
    required this.baseUrl,
    required this.public,
    this.replay = false,
    this.mid,
    this.decision,
    this.decisionReason,
    this.sessionKey,
    this.takeoverKind,
    this.site,
    this.reason,
    this.url,
    // ── F1: approvals + cost ──
    this.actionClass,
    this.options = const <String>[],
    this.summary,
    this.tool,
    this.details,
    this.decisionScope,
    // ── end F1 ──
    this.plan,
  });

  /// The [action] of a plan from plan mode (docs/WIRE_CONTRACT.md, "Plan
  /// mode"): Approve / Keep planning, with an optional feedback text.
  static const String planReviewAction = 'plan_review';

  /// The scope of "Always allow `git push`" on a shell command approval
  /// (docs/WIRE_CONTRACT.md, "Shell command rules").
  static const String scopeAlwaysPrefix = 'always_this_prefix';

  /// The plan's markdown, on a plan review only.
  final String? plan;

  /// True for a plan review rather than an action approval.
  bool get isPlanReview =>
      action == planReviewAction || actionClass == planReviewAction;

  // ── F1: approvals + cost ──
  /// The [action] of a per-action approval (docs/WIRE_CONTRACT.md,
  /// "Per-action approvals"): a mail, a destructive connector tool or a
  /// page-changing browser step that the agent's policy says to ask about.
  static const String actionApprovalAction = 'action_approval';

  /// The answers a card may offer, as the host names them in [options].
  static const String scopeOnce = 'once';
  static const String scopeAlwaysAgent = 'always_this_agent';
  static const String scopeAlwaysSite = 'always_this_site';
  static const String scopeDeny = 'deny';

  /// True for a per-action approval rather than a publish or a takeover.
  bool get isActionApproval => action == actionApprovalAction;

  /// The host named the answers this card offers. A request without them is
  /// an old host's publish (two buttons, no scope on the decision).
  bool get hasOptions => options.isNotEmpty;

  /// `publish`, `send_external`, `mcp_destructive` or `browser_act`. Null on
  /// an old host and for a takeover.
  final String? actionClass;

  /// The answers to offer, in order (`once`, `always_this_agent`,
  /// `always_this_site`, `deny`). Empty on an old host.
  final List<String> options;

  /// The host's one line for the card.
  final String? summary;

  /// The registry tool the agent wants to call.
  final String? tool;

  /// What the card shows per class (recipients, connector arguments, the
  /// browser target). Never a typed text, a form value or a password.
  final Map<String, dynamic>? details;

  /// What the user's answer covered, on a replayed decided row.
  final String? decisionScope;
  // ── end F1 ──

  /// The [action] of a takeover request: the agent's browser reached a step
  /// only the user can do (a login, a 2FA code, a CAPTCHA) and the run waits
  /// until the user did it in the live view and said so (docs/WIRE_CONTRACT.md,
  /// "Browser takeover"). `approved` then means "done", `denied` "skip".
  static const String takeoverAction = 'browser_takeover';

  /// True for a takeover request rather than a here.now publish.
  bool get isTakeover => action == takeoverAction;

  /// What the agent hit, on a takeover: `login`, `two_factor`, `captcha` or
  /// `other`. Null on a publish and on a host that leaves it off.
  final String? takeoverKind;

  /// The site the agent is on (a host name, e.g. `accounts.google.com`).
  final String? site;

  /// The model's one-line reason, shown on the card. May be empty.
  final String? reason;

  /// The page the agent's browser shows, for information only.
  final String? url;

  /// The thread whose run is waiting on this decision, when the host says
  /// (`session_key`, additive). A view for another thread leaves the prompt
  /// to the view that owns it; null (an older host) means "the thread on this
  /// socket", as before (review F9).
  final String? sessionKey;

  /// True when the request came back from the host's transcript. A replayed
  /// request with a [decision] is information, never a prompt, and no
  /// `approval_decision` is sent for it (docs/WIRE_CONTRACT.md, "Persisted
  /// subagent / file / approval events"). One without a decision is a host
  /// still waiting — only possible while the run is in flight.
  final bool replay;
  final int? mid;

  /// `approved` / `denied` once the host knows the outcome; null while open.
  final String? decision;

  /// `user` / `timeout` / `stopped`; null while open.
  final String? decisionReason;

  bool get isDecided => decision?.isNotEmpty ?? false;
  bool get isApproved => decision == 'approved';

  /// Builds an approval request from a decoded `approval_request` payload, or
  /// null when the id is missing (nothing to correlate a decision to). Dropped,
  /// never thrown, so a malformed frame cannot break the socket read loop.
  static AgentsRelayApprovalRequest? fromPayload(Map<String, dynamic> payload) {
    final id = payload['approval_id'];
    if (id is! String || id.isEmpty) return null;
    final rawName = payload['name'];
    final rawPath = payload['path'];
    return AgentsRelayApprovalRequest(
      approvalId: id,
      action: '${payload['action'] ?? 'publish'}',
      path: rawPath is String ? rawPath : '',
      name: rawName is String && rawName.trim().isNotEmpty
          ? rawName.trim()
          : (rawPath is String ? rawPath : ''),
      fileCount: relayWireInt(payload['file_count']) ?? 0,
      totalBytes: relayWireInt(payload['total_bytes']) ?? 0,
      baseUrl: '${payload['base_url'] ?? 'here.now'}',
      public: payload['public'] != false,
      replay: payload['replay'] == true,
      mid: relayWireInt(payload['mid']),
      decision: _nonEmptyString(payload['decision']),
      decisionReason: payload['decision_reason'] is String
          ? payload['decision_reason'] as String
          : null,
      sessionKey: _nonEmptyString(payload['session_key']),
      takeoverKind: _nonEmpty(payload['kind']),
      site: _nonEmpty(payload['site']),
      reason: _nonEmpty(payload['reason']),
      url: _nonEmpty(payload['url']),
      // ── F1: approvals + cost ──
      actionClass: _nonEmpty(payload['action_class']),
      options: <String>[
        if (payload['options'] is List)
          for (final Object? option in payload['options'] as List)
            if (option is String && option.trim().isNotEmpty) option.trim(),
      ],
      summary: _nonEmpty(payload['summary']),
      tool: _nonEmpty(payload['tool']),
      details: payload['details'] is Map
          ? (payload['details'] as Map).map(
              (Object? k, Object? v) => MapEntry('$k', v),
            )
          : null,
      decisionScope: _nonEmpty(payload['decision_scope']),
      // ── end F1 ──
      plan: payload['plan'] is String ? payload['plan'] as String : null,
    );
  }

  static String? _nonEmpty(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  /// Correlates the decision back to this request.
  final String approvalId;

  /// What is being approved (today always `herenow_publish`).
  final String action;

  /// The workspace path going out, and a friendly name for it.
  final String path;
  final String name;

  /// How much is going out: file count and total byte size.
  final int fileCount;
  final int totalBytes;

  /// The here.now host the site will live under.
  final String baseUrl;

  /// True when the site will be publicly viewable by anyone with the link
  /// (always true on the anonymous free tier).
  final bool public;
}

/// The model asked for secrets by name (`request_secrets`) and the run is
/// BLOCKED on the executor until the app answers with a `secrets` frame
/// (docs/WIRE_CONTRACT.md, "Secrets"). The UI shows one field per name over
/// the thread [sessionKey] names; the answer goes back through
/// `SecretsService` (`setMany(..., requestId:)` or `answerUnchanged`), which
/// sends the WHOLE set with this [requestId].
class AgentsRelaySecretRequest extends AgentsRelayInbound {
  const AgentsRelaySecretRequest({
    required this.requestId,
    required this.names,
    this.purpose = '',
    this.sessionKey,
  });

  /// Correlates the `secrets` answer back to this request.
  final String requestId;

  /// Environment-variable style names, in the order the model asked.
  final List<String> names;

  /// The model's one-line reason, shown in the card.
  final String purpose;

  /// The thread whose run waits; null on an older host means this socket's.
  final String? sessionKey;

  /// Builds a request from a decoded `secret_request` payload, or null when
  /// nothing can be correlated or asked. Dropped, never thrown.
  static AgentsRelaySecretRequest? fromPayload(Map<String, dynamic> payload) {
    final id = payload['request_id'];
    if (id is! String || id.isEmpty) return null;
    final rawNames = payload['names'];
    if (rawNames is! List) return null;
    final names = <String>[
      for (final n in rawNames)
        if (n is String && n.isNotEmpty) n,
    ];
    if (names.isEmpty) return null;
    final purpose = payload['purpose'];
    final sessionKey = payload['session_key'];
    return AgentsRelaySecretRequest(
      requestId: id,
      names: List<String>.unmodifiable(names),
      purpose: purpose is String ? purpose : '',
      sessionKey: _nonEmptyString(sessionKey),
    );
  }
}
