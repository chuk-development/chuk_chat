// lib/voice/widgets/voice_call_dock.dart
//
// The call as a layer over the chat (CHAT-299). The chat stays on screen and
// scrolls; low in the chat area, just above the composer, sits a round orb
// with the call's visualizer in it and a short state line under it. Mute and
// the sound route sit on its left, full screen and end call on its right.
//
// The chat screen mounts [VoiceCallDockSlot] above its composer and makes
// room for it with [VoiceCallDockPresence]. The full call page stays one tap
// away (the orb or the expand button).

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/ui/expressive/huge_icon.dart';
import 'package:chuk_chat/ui/expressive/motion.dart';
import 'package:chuk_chat/voice/voice_call_controller.dart';
import 'package:chuk_chat/voice/voice_call_models.dart';
import 'package:chuk_chat/voice/widgets/voice_call_buttons.dart';
import 'package:chuk_chat/voice/widgets/voice_call_controls.dart';
import 'package:chuk_chat/voice/widgets/voice_call_fullscreen_page.dart';
import 'package:chuk_chat/voice/widgets/voice_visualizer.dart';

/// The orb, its state line and the call controls.
class VoiceCallDock extends StatelessWidget {
  const VoiceCallDock({super.key, this.controller, this.onExpand});

  /// The app-wide controller when null.
  final VoiceCallController? controller;

  /// Opens the full call page when null.
  final VoidCallback? onExpand;

  static const double orbSize = 104;
  static const double buttonSize = 44;
  static const double _buttonGap = 8;
  static const double _sideGap = 16;

  /// The height the dock takes on screen: the orb, a gap and the state line.
  static const double height = orbSize + 6 + 20;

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
    final VoiceCallController c = controller ?? VoiceCallController.instance;
    final AppLocalizations l10n =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    return ListenableBuilder(
      listenable: c,
      builder: (BuildContext context, Widget? _) {
        final ThemeData theme = Theme.of(context);
        final ColorScheme scheme = theme.colorScheme;
        final bool failed = c.phase == VoiceCallPhase.failed;
        final String status = statusOf(c, l10n);
        void expand() {
          if (onExpand case final VoidCallback open) {
            open();
            return;
          }
          unawaited(VoiceCallFullscreenPage.show(context, controller: c));
        }

        final VoiceOutputRoute? current = voiceOutputRouteOf(c);
        final VoiceOutputRoute? route =
            !failed && current != null && voiceOutputRouteShown(c, current)
            ? current
            : null;
        const double side = 2 * buttonSize + _buttonGap;

        final List<Widget> left = <Widget>[
          if (route != null)
            _DockButton(
              semanticsId: 'voice-dock-speaker',
              tooltip: c.changingSpeaker
                  ? 'Switching…'
                  : voiceOutputRouteLabel(route),
              tone: voiceOutputRouteTone(route),
              onPressed: c.changingSpeaker
                  ? null
                  : (BuildContext buttonContext) => unawaited(
                      pickVoiceOutputRoute(buttonContext, c, route),
                    ),
              icon: (Color ink, Color _) =>
                  HugeIcon(voiceOutputRouteGlyph(route), size: 20, color: ink),
            ),
          if (!failed)
            _DockButton(
              semanticsId: 'voice-dock-mute',
              tooltip: c.micMuted ? l10n.voiceDockUnmute : l10n.voiceDockMute,
              tone: c.micMuted ? VoiceButtonTone.muted : VoiceButtonTone.plain,
              onPressed: (BuildContext buttonContext) => unawaited(
                runVoiceCallAction(
                  buttonContext,
                  () => c.setMicMuted(!c.micMuted),
                ),
              ),
              icon: (Color ink, Color fill) => VoiceMicGlyph(
                muted: c.micMuted,
                size: 20,
                color: ink,
                gapColor: fill,
              ),
            ),
        ];
        final List<Widget> right = <Widget>[
          if (!failed)
            _DockButton(
              semanticsId: 'voice-dock-expand',
              tooltip: l10n.voiceDockExpand,
              onPressed: (_) => expand(),
              icon: (Color ink, Color _) =>
                  HugeIcon(HugeIcons.maximize01, size: 20, color: ink),
            ),
          _DockButton(
            semanticsId: failed ? 'voice-dock-close' : 'voice-dock-end',
            tooltip: failed ? l10n.voiceDockClose : l10n.voiceDockEndCall,
            tone: failed ? VoiceButtonTone.plain : VoiceButtonTone.muted,
            onPressed: c.phase == VoiceCallPhase.ending
                ? null
                : (BuildContext buttonContext) {
                    if (failed) {
                      c.dismiss();
                      return;
                    }
                    unawaited(
                      runVoiceCallAction(buttonContext, () async {
                        await c.end();
                      }),
                    );
                  },
            icon: (Color ink, Color _) => HugeIcon(
              failed ? HugeIcons.cancel01 : HugeIcons.callEnd01,
              size: 20,
              color: ink,
            ),
          ),
        ];

        Widget sideRow(List<Widget> buttons, Alignment align) => SizedBox(
          width: side,
          child: Align(
            alignment: align,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (int i = 0; i < buttons.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: _buttonGap),
                  buttons[i],
                ],
              ],
            ),
          ),
        );

        return Column(
          key: const ValueKey<String>('voice-call-dock'),
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                sideRow(left, Alignment.centerRight),
                const SizedBox(width: _sideGap),
                _Orb(
                  controller: c,
                  status: status,
                  onTap: failed ? null : expand,
                ),
                const SizedBox(width: _sideGap),
                sideRow(right, Alignment.centerLeft),
              ],
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 20,
              child: Text(
                status,
                key: const ValueKey<String>('voice-dock-status'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: failed ? scheme.error : scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The round orb with the call's five pills inside. A tap opens the full
/// call page.
class _Orb extends StatelessWidget {
  const _Orb({required this.controller, required this.status, this.onTap});

  final VoiceCallController controller;
  final String status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final VoiceCallController c = controller;
    // A calm filled circle, no shadow (docs/DESIGN.md: no glow).
    final Widget orb = Container(
      width: VoiceCallDock.orbSize,
      height: VoiceCallDock.orbSize,
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: SizedBox(
        width: 66,
        height: 50,
        child: VoiceVisualizer(
          key: const ValueKey<String>('voice-dock-visualization'),
          state: voiceBarsStateOf(c),
          track: c.agentAudioTrack,
          muted: c.micMuted || c.phase == VoiceCallPhase.failed,
          color: scheme.onPrimaryContainer,
          maxBarWidth: 10,
          spacing: 4,
        ),
      ),
    );
    return Semantics(
      identifier: 'voice-dock-orb',
      button: onTap != null,
      label: status,
      excludeSemantics: true,
      child: onTap == null ? orb : MorphTap(onTap: onTap, child: orb),
    );
  }
}

/// One round control next to the orb.
class _DockButton extends StatelessWidget {
  const _DockButton({
    required this.semanticsId,
    required this.tooltip,
    required this.icon,
    this.onPressed,
    this.tone = VoiceButtonTone.plain,
  });

  final String semanticsId;
  final String tooltip;

  /// Built with the ink and the fill of the tone.
  final Widget Function(Color ink, Color fill) icon;

  /// Gets the button's own context, so a menu can hang off it. Null disables.
  final void Function(BuildContext context)? onPressed;
  final VoiceButtonTone tone;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final (Color fill, Color ink) = VoiceButtonGroup.colorsFor(scheme, tone);
    final void Function(BuildContext context)? press = onPressed;
    final bool enabled = press != null;
    final Color shownFill = enabled ? fill : fill.withValues(alpha: 0.5);
    return Semantics(
      identifier: semanticsId,
      button: true,
      enabled: enabled,
      label: tooltip,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        child: MorphTap(
          onTap: press == null ? null : () => press(context),
          child: AnimatedContainer(
            duration: kExpressiveShort,
            curve: kExpressiveDecelerate,
            width: VoiceCallDock.buttonSize,
            height: VoiceCallDock.buttonSize,
            decoration: BoxDecoration(color: shownFill, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: icon(enabled ? ink : ink.withValues(alpha: 0.5), shownFill),
          ),
        ),
      ),
    );
  }
}

/// The dock as the chat screen mounts it: it shows only while the call of
/// [chatId] runs (or just failed) and grows in and out on the M3 spring.
class VoiceCallDockSlot extends StatelessWidget {
  const VoiceCallDockSlot({
    super.key,
    required this.chatId,
    this.controller,
    this.onExpand,
  });

  final String? chatId;
  final VoiceCallController? controller;
  final VoidCallback? onExpand;

  @override
  Widget build(BuildContext context) {
    final VoiceCallController c = controller ?? VoiceCallController.instance;
    return ListenableBuilder(
      listenable: c,
      builder: (BuildContext context, Widget? _) {
        final bool shown = VoiceCallDock.showsFor(c, chatId);
        return AnimatedSwitcher(
          duration: springSettleDuration(kM3eSpatialDefault),
          reverseDuration: kExpressiveShort,
          transitionBuilder: (Widget child, Animation<double> animation) {
            final Animation<double> fade = CurvedAnimation(
              parent: animation,
              curve: kExpressiveDecelerate,
            );
            final Animation<double> scale = Tween<double>(begin: 0.8, end: 1)
                .animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: SpringCurve(kM3eSpatialDefault),
                    reverseCurve: kExpressiveDecelerate,
                  ),
                );
            return FadeTransition(
              opacity: fade,
              child: ScaleTransition(
                scale: scale,
                alignment: Alignment.bottomCenter,
                child: child,
              ),
            );
          },
          child: shown
              ? VoiceCallDock(
                  key: ValueKey<String>('voice-dock-$chatId'),
                  controller: c,
                  onExpand: onExpand,
                )
              : const SizedBox.shrink(key: ValueKey<String>('voice-dock-off')),
        );
      },
    );
  }
}

/// Tells a chat screen when the dock comes or goes for its chat, so it can
/// make room for it (list padding, the band behind it). It calls [onChanged]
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
