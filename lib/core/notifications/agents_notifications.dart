/// The one entry point the app touches for "answer ready" notifications.
///
/// It applies WS-7's anti-duplicate rule on the app side:
///
///  * **attached + foreground** — the user is watching: nothing.
///  * **attached + background** — the app itself shows a local toast on the
///    live `done` ([onLiveDone]); the host sees a controller and does NOT
///    push. The toast is the only one for the run: the chat screen's own
///    completion toast stands down for Agents threads
///    (`NotificationService.showCompletionNotification`).
///  * **not attached** — the host pushes (Supabase → FCM) and toasts on its
///    own desktop; the app only learns about it later, when a replay lands
///    with `while_away` ([onAnswerReplayed]): then the row is consumed and
///    any OS toast for the thread is cleared.
///
/// "Foreground" is `WidgetsBinding.lifecycleState == resumed`. On desktop
/// that is not enough (docs/research/AGENT_UX_2026-12-02.md, F1): a window
/// that runs 24/7 stays "resumed" while nobody sits at the PC. So on desktop
/// the window must also have had user input (pointer or key) in the last
/// [desktopIdleLimit], and a null state (no lifecycle event yet) is NOT
/// foreground. The thread view sends a `run_ack` with `visible: true` only
/// when [isThreadVisible] holds; the host stops the phone's push only for
/// such an ack.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:chuk_chat/core/notifications/local_notifications.dart';
import 'package:chuk_chat/core/notifications/push_service.dart';
import 'package:chuk_chat/core/notifications/run_notifications.dart';

/// Resolves the label a toast carries for a thread — the agent's name.
/// The shell knows the roster; the services do not.
typedef ThreadLabelResolver = String Function(String sessionKey);

/// Resolves the agent that owns a thread, for the avatar icon. Null when
/// no agent owns it.
typedef ThreadAgentResolver = String? Function(String sessionKey);

/// Whether a thread is open on screen right now (a push for it then needs
/// no toast).
typedef ThreadOnScreenResolver = bool Function(String sessionKey);

class AgentsNotifications {
  AgentsNotifications._();

  static final AgentsNotifications instance = AgentsNotifications._();

  /// Set by the shell. Default: a neutral label.
  ThreadLabelResolver threadLabel = (String sessionKey) => 'Chuk Chat';

  /// Set by the shell. Default: no agent, so the toast shows the app logo.
  ThreadAgentResolver threadAgentId = (String sessionKey) => null;

  /// Set by the shell. Default: no thread is on screen.
  ThreadOnScreenResolver threadOnScreen = (String sessionKey) => false;

  /// Whether the user sees [sessionKey] now: the app is in front and the
  /// shell shows that thread.
  bool isThreadVisible(String sessionKey) =>
      _inForeground && threadOnScreen(sessionKey);

  /// Test seam: overrides the lifecycle the rule reads.
  @visibleForTesting
  AppLifecycleState? lifecycleOverride;

  /// Test seam: overrides whether the desktop rules apply.
  @visibleForTesting
  bool? desktopOverride;

  /// On desktop, how long after the last pointer or key event the user still
  /// counts as present.
  static const Duration desktopIdleLimit = Duration(minutes: 5);

  /// The last pointer or key event the app saw (desktop presence).
  DateTime? lastUserInput;

  bool _initialized = false;
  bool _inputHooked = false;

  bool get _isDesktop =>
      desktopOverride ??
      (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.linux ||
              defaultTargetPlatform == TargetPlatform.windows ||
              defaultTargetPlatform == TargetPlatform.macOS));

  /// Starts recording user input for the desktop presence rule. Safe to call
  /// twice. Called by [initialize].
  void hookUserInput() {
    if (_inputHooked || !_isDesktop) return;
    try {
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
      HardwareKeyboard.instance.addHandler(_onKey);
      _inputHooked = true;
    } catch (_) {
      // No binding yet (a test, or a call before runApp): no presence
      // signal, so desktop counts as "not seen" and the push goes.
    }
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent ||
        event is PointerMoveEvent ||
        event is PointerHoverEvent ||
        event is PointerScrollEvent) {
      lastUserInput = DateTime.now();
      if (_pendingClear.isNotEmpty) unawaited(flushPending());
    }
  }

  bool _onKey(KeyEvent event) {
    lastUserInput = DateTime.now();
    if (_pendingClear.isNotEmpty) unawaited(flushPending());
    return false;
  }

  /// Initialises the local plugin and starts push registration. Both are
  /// best-effort and independent of each other. Safe to call twice.
  Future<void> initialize({
    LocalNotificationsBackend? localBackend,
    bool startPush = true,
  }) async {
    if (_initialized) return;
    _initialized = true;
    hookUserInput();
    _hookLifecycle();
    await LocalNotifications.instance.initialize(backend: localBackend);
    await LocalNotifications.instance.checkLaunchNotification();
    if (startPush) await PushService.instance.start();
  }

  bool get _inForeground {
    final AppLifecycleState? state =
        lifecycleOverride ?? WidgetsBinding.instance.lifecycleState;
    if (!_isDesktop) {
      return state == null || state == AppLifecycleState.resumed;
    }
    if (state != AppLifecycleState.resumed) return false;
    final DateTime? input = lastUserInput;
    return input != null &&
        DateTime.now().difference(input) <= desktopIdleLimit;
  }

  /// A live `done` reached the thread view for [sessionKey]. Toast only when
  /// the app is not in front of the user. The title is the agent's name,
  /// the icon its face. [answer] becomes a short preview in the body unless
  /// the user turned the preview setting off
  /// ([LocalNotifications.showAnswerPreviewKey], default on).
  /// [stopped] is a run that ended without finishing.
  Future<void> onLiveDone(
    String sessionKey, {
    String? runId,
    String? answer,
    bool stopped = false,
  }) async {
    if (_inForeground) return;
    await LocalNotifications.instance.showAnswerReady(
      sessionKey: sessionKey,
      threadLabel: threadLabel(sessionKey),
      runId: runId,
      preview: answer,
      stopped: stopped,
      agentId: threadAgentId(sessionKey),
    );
  }

  /// A replayed run terminal with `while_away` landed for [sessionKey]. When
  /// the user sees the thread now, close the host's notification row and
  /// clear the OS toast.
  ///
  /// When the user does not see it, nothing is cleared yet: the replay also
  /// lands while the app is in the background (a push wakes the relay, the
  /// thread asks for the run, the run comes back `while_away`). Clearing
  /// then removed the toast with the agent's face a moment after it was
  /// shown (CHAT-382). The key waits in [_pendingClear] until the thread is
  /// on screen ([flushPending]: app back in front, user input, thread
  /// shown) or the user taps the toast.
  Future<void> onAnswerReplayed(String sessionKey, {String? runId}) async {
    if (!isThreadVisible(sessionKey)) {
      _pendingClear[sessionKey] = runId;
      return;
    }
    _pendingClear.remove(sessionKey);
    await Future.wait(<Future<void>>[
      RunNotifications.instance.consumeForSession(sessionKey, runId: runId),
      LocalNotifications.instance.cancelForSession(sessionKey),
    ]);
  }

  /// Replayed answers whose toast stays until the user sees the thread:
  /// session key to run id.
  final Map<String, String?> _pendingClear = <String, String?>{};

  /// Whether a replayed answer for [sessionKey] still waits to be cleared.
  @visibleForTesting
  bool isClearPending(String sessionKey) =>
      _pendingClear.containsKey(sessionKey);

  /// Clears the toast and row of every waiting thread the user sees now.
  /// Cheap when nothing waits. Called when the app comes back to the front,
  /// on desktop input, and by the thread view when it shows a thread.
  Future<void> flushPending() async {
    if (_pendingClear.isEmpty) return;
    for (final MapEntry<String, String?> entry in Map<String, String?>.of(
      _pendingClear,
    ).entries) {
      if (!isThreadVisible(entry.key)) continue;
      await onAnswerReplayed(entry.key, runId: entry.value);
    }
  }

  AppLifecycleListener? _lifecycle;

  void _hookLifecycle() {
    if (_lifecycle != null) return;
    try {
      _lifecycle = AppLifecycleListener(
        onResume: () => unawaited(flushPending()),
      );
    } catch (_) {
      // No binding (a test without one): the thread view and the tap still
      // clear the toast.
    }
  }

  /// The user tapped a notification for [sessionKey]; the shell opened the
  /// thread. Same bookkeeping as a replay.
  Future<void> onOpenedFromNotification(
    String sessionKey, {
    String? runId,
  }) async {
    _pendingClear.remove(sessionKey);
    await Future.wait(<Future<void>>[
      if (runId != null) RunNotifications.instance.consumeRun(runId),
      RunNotifications.instance.consumeForSession(sessionKey),
      LocalNotifications.instance.cancelForSession(sessionKey),
    ]);
  }

  /// Test seam.
  @visibleForTesting
  void reset() {
    _initialized = false;
    lifecycleOverride = null;
    desktopOverride = null;
    lastUserInput = null;
    _pendingClear.clear();
    threadLabel = (String sessionKey) => 'Chuk Chat';
    threadAgentId = (String sessionKey) => null;
    threadOnScreen = (String sessionKey) => false;
  }
}
