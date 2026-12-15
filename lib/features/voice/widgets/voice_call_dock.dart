import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/features/voice/voice_call_controller.dart';
import 'package:chuk_chat/features/voice/voice_call_models.dart';
import 'package:chuk_chat/features/voice/widgets/voice_call_controls.dart';
import 'package:chuk_chat/features/voice/widgets/voice_call_fullscreen_page.dart'
    show runVoiceCallAction;

/// Plauder's recording pill, with call controls in place of the clock.
class VoiceCallDock extends StatelessWidget {
  const VoiceCallDock({super.key, this.controller});
  final VoiceCallController? controller;

  static const double width = 264;
  static const double height = 48;
  static const _background = Color(0xFF1B1A17);
  static const _foreground = Color(0xFFF2EFE7);
  static const _red = Color(0xFFE5675A);

  /// Whether the dock belongs on the screen of [chatId]: its call runs, or it
  /// just failed and says why.
  static bool showsFor(VoiceCallController c, String? chatId) =>
      chatId != null &&
      chatId.isNotEmpty &&
      c.chatId == chatId &&
      (c.isActive || c.phase == VoiceCallPhase.failed);

  /// The state line under the orb.
  static String statusOf(VoiceCallController c, AppLocalizations l10n) {
    switch (c.phase) {
      case VoiceCallPhase.failed:
        final String? error = c.error?.trim();
        return (error == null || error.isEmpty) ? l10n.voiceDockFailed : error;
      case VoiceCallPhase.connecting:
        return l10n.voiceDockConnecting;
      case VoiceCallPhase.ending:
        return l10n.voiceDockEnding;
      case VoiceCallPhase.idle:
      case VoiceCallPhase.live:
      case VoiceCallPhase.ended:
        break;
    }
    if (c.agentSpeaking) return l10n.voiceDockSpeaking;
    if (c.agentThinking) return l10n.voiceDockThinking;
    if (c.micMuted) return l10n.voiceDockMuted;
    return l10n.voiceDockListening;
  }

  @override
  Widget build(BuildContext context) {
    final c = controller ?? VoiceCallController.instance;
    final l10n =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final failed = c.phase == VoiceCallPhase.failed;
        final status = statusOf(c, l10n);
        return Material(
          key: const ValueKey<String>('voice-call-dock'),
          shape: const StadiumBorder(
            side: BorderSide(color: Color(0x33FFFFFF)),
          ),
          color: _background,
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: width,
            height: height,
            child: Row(
              children: [
                if (!failed)
                  IconButton(
                    tooltip: c.micMuted
                        ? l10n.voiceDockUnmute
                        : l10n.voiceDockMute,
                    onPressed: () => runVoiceCallAction(
                      context,
                      () => c.setMicMuted(!c.micMuted),
                    ),
                    icon: VoiceMicGlyph(
                      muted: c.micMuted,
                      size: 20,
                      color: c.micMuted ? _red : _foreground,
                      gapColor: _background,
                    ),
                  ),
                Expanded(
                  child: Tooltip(
                    message: status,
                    child:
                        failed ||
                            c.phase == VoiceCallPhase.connecting ||
                            c.phase == VoiceCallPhase.ending
                        ? Text(
                            status,
                            key: const ValueKey<String>('voice-dock-status'),
                            style: const TextStyle(
                              color: _foreground,
                              fontSize: 13,
                            ),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : _LiveMeter(
                            key: const ValueKey<String>(
                              'voice-dock-visualization',
                            ),
                            controller: c,
                          ),
                  ),
                ),
                IconButton(
                  tooltip: failed ? l10n.voiceDockClose : l10n.voiceDockEndCall,
                  onPressed: c.phase == VoiceCallPhase.ending
                      ? null
                      : () {
                          if (failed) {
                            c.dismiss();
                          } else {
                            unawaited(
                              runVoiceCallAction(context, () async {
                                await c.end();
                              }),
                            );
                          }
                        },
                  icon: HugeIcon(
                    failed ? HugeIcons.cancel01 : HugeIcons.callEnd01,
                    size: 21,
                    color: _red,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _LiveMeter extends StatefulWidget {
  const _LiveMeter({super.key, required this.controller});
  final VoiceCallController controller;

  @override
  State<_LiveMeter> createState() => _LiveMeterState();
}

class _LiveMeterState extends State<_LiveMeter> {
  final _levels = List<double>.filled(22, 0, growable: true);
  late final Timer _sample;

  @override
  void initState() {
    super.initState();
    _sample = Timer.periodic(const Duration(milliseconds: 80), (_) {
      final c = widget.controller;
      final level = c.micMuted && !c.agentSpeaking ? 0.0 : c.audioLevel.value;
      if (level == 0 && !_levels.any((v) => v > 0)) return;
      setState(() {
        _levels.removeAt(0);
        _levels.add(math.sqrt(level));
      });
    });
  }

  @override
  void dispose() {
    _sample.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size.fromHeight(24),
      painter: _BarsPainter(List.of(_levels), const Color(0xFFCBB9FF)),
    ),
  );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.levels, this.color);
  final List<double> levels;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final n = levels.length;
    final step = size.width / n;
    final w = math.max(2.0, step * 0.5);
    final p = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = w;
    final mid = size.height / 2;
    for (var i = 0; i < n; i++) {
      final h = math.max(w, levels[i] * size.height);
      final x = step * i + step / 2;
      canvas.drawLine(
        Offset(x, mid - h / 2 + w / 2),
        Offset(x, mid + h / 2 - w / 2),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => true;
}

/// Only the pill participates in hit testing. Dragging it never moves the
/// transcript, and resizing the chat keeps both controls within reach.
class VoiceCallDockSlot extends StatefulWidget {
  const VoiceCallDockSlot({super.key, required this.chatId, this.controller});
  final String? chatId;
  final VoiceCallController? controller;

  @override
  State<VoiceCallDockSlot> createState() => _VoiceCallDockSlotState();
}

class _VoiceCallDockSlotState extends State<VoiceCallDockSlot> {
  Offset? _position;
  int _lastReset = 0;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller ?? VoiceCallController.instance;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (_lastReset != c.dockReset) {
          _position = null;
          _lastReset = c.dockReset;
        }
        if (!VoiceCallDock.showsFor(c, widget.chatId)) {
          _position = null;
          return const SizedBox.shrink();
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = math.min(VoiceCallDock.width, constraints.maxWidth);
            final dx = constraints.maxWidth - width;
            final dy = math.max(
              0.0,
              constraints.maxHeight - VoiceCallDock.height,
            );
            final origin = _position ?? Offset(dx / 2, dy);
            Offset bound(Offset p) =>
                Offset(p.dx.clamp(0, dx), p.dy.clamp(0, dy));
            final point = bound(origin);
            return Stack(
              children: [
                Positioned(
                  left: point.dx,
                  top: point.dy,
                  width: width,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.move,
                    child: GestureDetector(
                      onPanUpdate: (event) => setState(
                        () => _position = bound(
                          bound(_position ?? point) + event.delta,
                        ),
                      ),
                      child: VoiceCallDock(controller: c),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Tells a chat screen when the dock comes or goes for its chat, so it can
/// make room for it (list padding). It calls [onChanged]
/// only when that answer flips, not on every change of the call.
class VoiceCallDockPresence {
  VoiceCallDockPresence({
    required this.chatId,
    required this.onChanged,
    VoiceCallController? controller,
  }) : _controller = controller ?? VoiceCallController.instance {
    _last = shown;
    _controller.addListener(_onCall);
  }

  final String? Function() chatId;
  final VoidCallback onChanged;
  final VoiceCallController _controller;
  late bool _last;

  /// Whether the dock is on the chat's screen now.
  bool get shown => VoiceCallDock.showsFor(_controller, chatId());

  void _onCall() {
    final bool now = shown;
    if (now == _last) return;
    _last = now;
    onChanged();
  }

  void dispose() => _controller.removeListener(_onCall);
}
