// lib/features/chat/composer/composer_send_button.dart
//
// The composer's primary target, shared by the desktop and the phone
// composer (both chat and Agents thread). One button, four faces:
//
// - voice: the field is empty and the chat can call. Tap starts the call.
// - send:  the field holds text or an attachment (or the microphone is
//          open). Tap sends. With an empty field and no call it is the same
//          send target, disabled.
// - stop:  a response streams. Tap stops it. The caller decides when.
// - loading: a recording is transcribed. No tap.
//
// The face changes with a short cross-fade and scale. The fill is flat: no
// glow, no coloured shadow (docs/DESIGN.md).
//
// The chat composer ([ComposerSendButton.chat]) adds a second target while
// the stop face shows and the chat can call (CHAT-335): the voice-call glyph
// on a tonal, outlined target directly left of stop, so the user can switch
// into the call while the answer keeps streaming. Stop stays where it is.
// The composer reserves room for it with [ComposerSendButton.chatInsetFor].

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

/// What the composer's primary target shows.
enum ComposerSendFace { send, voice, stop, loading }

/// How long the face change takes.
const Duration kComposerSendSwap = Duration(milliseconds: 150);

class ComposerSendButton extends StatelessWidget {
  const ComposerSendButton({
    super.key,
    required this.controller,
    required this.onSend,
    required this.width,
    required this.height,
    required this.radius,
    this.hasOtherContent = false,
    this.onVoice,
    this.onStop,
    this.stopping = false,
    this.loading = false,
    this.sendIcon = Icons.north_rounded,
    this.iconSize = 18,
    this.stopIconSize,
    this.sendIconScaleY = 1,
    this.spinnerSize,
    this.spinnerStroke = 2,
    this.semanticsId = 'send_button',
    this.sendTooltip,
    this.voiceBesideStop = false,
  });

  static const double chatWidth = 44;
  static const double chatHeight = 36;

  /// Gap between the two targets, and between the targets and the text.
  static const double chatGap = 8;
  static const double chatInset = chatWidth + chatGap;

  /// The right inset of the composer content while the voice target stands
  /// beside stop: both targets and their gaps.
  static const double chatInsetWithVoice = chatInset + chatWidth + chatGap;

  /// Semantics id and key of the voice target beside stop.
  static const String voiceBesideStopId = 'composer_voice_while_streaming';

  /// Pinned chat target shared by the desktop and phone layouts. Recording
  /// always takes precedence over stopping a streaming answer.
  ComposerSendButton.chat({
    super.key,
    required this.controller,
    required bool hasAttachments,
    required bool recording,
    required bool busy,
    required this.loading,
    required this.onStop,
    required VoidCallback sendRecording,
    required VoidCallback sendText,
    required this.onVoice,
    this.semanticsId = 'send_button',
    this.sendTooltip,
  }) : voiceBesideStop = true,
       hasOtherContent = hasAttachments || recording,
       stopping = stopsWhile(busy: busy, micActive: recording),
       onSend = recording ? sendRecording : sendText,
       width = chatWidth,
       height = chatHeight,
       radius = 20,
       sendIcon = Icons.arrow_upward_rounded,
       iconSize = 26,
       stopIconSize = 22,
       sendIconScaleY = 0.95,
       spinnerSize = 20,
       spinnerStroke = 2.5;

  /// The composer's text. The face follows it as the user types.
  final TextEditingController controller;

  /// Content that is not text: an attachment, an open microphone.
  final bool hasOtherContent;

  /// Sends what the composer holds.
  final VoidCallback onSend;

  /// Starts the voice call. Null: this build or this chat has no call, so
  /// the target stays a send target.
  final VoidCallback? onVoice;

  /// Stops the streaming response.
  final VoidCallback? onStop;

  /// A response streams and the target is the stop target.
  final bool stopping;

  /// A recording is transcribed. The target shows a spinner and takes no tap.
  final bool loading;

  final double width;
  final double height;
  final double radius;

  /// The send glyph, as today's composer drew it.
  final IconData sendIcon;

  /// Size of the send glyph. The voice glyph uses the same size.
  final double iconSize;

  /// Size of the stop glyph. Null: [iconSize].
  final double? stopIconSize;

  /// The desktop arrow is drawn slightly flattened.
  final double sendIconScaleY;

  /// Null: the button's short side less 16.
  final double? spinnerSize;
  final double spinnerStroke;

  final String semanticsId;

  /// Tooltip on the send face, e.g. "Send (Enter)" from the shortcut
  /// registry. Null: no tooltip (the phone).
  final String? sendTooltip;

  /// While the stop face shows and [onVoice] is set, a second target with
  /// the voice-call glyph stands left of stop. The chat composer only.
  final bool voiceBesideStop;

  /// Whether the voice target stands beside stop for a composer state: the
  /// stop face shows (not while recording or transcribing) and the chat can
  /// call.
  static bool showsVoiceBesideStop({
    required bool stopping,
    required bool voiceAvailable,
    bool loading = false,
  }) =>
      voiceAvailable &&
      faceFor(
            hasContent: false,
            voiceAvailable: voiceAvailable,
            stopping: stopping,
            loading: loading,
          ) ==
          ComposerSendFace.stop;

  /// The right inset the chat composer keeps free for its targets, so text
  /// never runs under them. Same inputs as [showsVoiceBesideStop].
  static double chatInsetFor({
    required bool stopping,
    required bool voiceAvailable,
    bool loading = false,
  }) =>
      showsVoiceBesideStop(
        stopping: stopping,
        voiceAvailable: voiceAvailable,
        loading: loading,
      )
      ? chatInsetWithVoice
      : chatInset;

  /// The face for a composer state. Loading wins, then stop, then content.
  /// Whether a busy chat (a response streams, or a send is in flight) makes
  /// the target the stop target. Not while the microphone is open: then the
  /// target sends the recording, and the transcription is queued as a
  /// pending message. The desktop and the phone composer both use this.
  static bool stopsWhile({required bool busy, required bool micActive}) =>
      busy && !micActive;

  static ComposerSendFace faceFor({
    required bool hasContent,
    required bool voiceAvailable,
    bool stopping = false,
    bool loading = false,
  }) {
    if (loading) return ComposerSendFace.loading;
    if (stopping) return ComposerSendFace.stop;
    if (hasContent) return ComposerSendFace.send;
    return voiceAvailable ? ComposerSendFace.voice : ComposerSendFace.send;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (BuildContext context, TextEditingValue value, Widget? _) {
        final bool hasContent = hasOtherContent || value.text.trim().isNotEmpty;
        final ComposerSendFace face = faceFor(
          hasContent: hasContent,
          voiceAvailable: onVoice != null,
          stopping: stopping,
          loading: loading,
        );
        return _build(context, face, hasContent);
      },
    );
  }

  Widget _build(BuildContext context, ComposerSendFace face, bool hasContent) {
    final ThemeData theme = Theme.of(context);
    final Color fill = face == ComposerSendFace.stop
        ? Colors.red
        : theme.colorScheme.primary;
    final Color on = theme.accentButtonForeground(fill);
    final VoidCallback? onTap = switch (face) {
      ComposerSendFace.loading => null,
      ComposerSendFace.stop => onStop,
      ComposerSendFace.voice => onVoice,
      ComposerSendFace.send => hasContent ? onSend : null,
    };
    final String label = switch (face) {
      ComposerSendFace.loading => 'Transcribing',
      ComposerSendFace.stop => 'Stop',
      ComposerSendFace.voice => 'Voice call',
      ComposerSendFace.send => 'Send',
    };
    final BorderRadius shape = BorderRadius.circular(radius);
    Widget target = _target(face, onTap, label, shape, fill, on);
    final String? tip = sendTooltip;
    // Always wrapped once a tooltip is asked for, so a face change does not
    // remount the target and drop the swap animation.
    if (tip != null) {
      target = Tooltip(
        message: face == ComposerSendFace.send ? tip : label,
        excludeFromSemantics: true,
        child: target,
      );
    }
    if (!voiceBesideStop) return target;
    // Always the same row, so the voice target coming and going does not
    // remount the primary target.
    final VoidCallback? voice = onVoice;
    final bool beside = face == ComposerSendFace.stop && voice != null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        AnimatedSwitcher(
          duration: kComposerSendSwap,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: _swap,
          child: beside
              ? Padding(
                  key: const ValueKey<String>('composer-voice-beside-slot'),
                  padding: const EdgeInsets.only(right: chatGap),
                  child: _voiceBeside(theme, voice, shape),
                )
              : const SizedBox.shrink(
                  key: ValueKey<String>('composer-voice-beside-none'),
                ),
        ),
        target,
      ],
    );
  }

  static Widget _swap(Widget child, Animation<double> a) => FadeTransition(
    opacity: a,
    child: ScaleTransition(
      scale: Tween<double>(begin: 0.6, end: 1).animate(a),
      child: child,
    ),
  );

  /// The secondary voice target: same size and shape as the primary, a
  /// tonal fill with an accent outline, the voice glyph in the accent. Not
  /// filled, so stop stays the one strong target.
  Widget _voiceBeside(ThemeData theme, VoidCallback onTap, BorderRadius shape) {
    final Color accent = theme.colorScheme.primary;
    final Color glyph = theme.accentForegroundOn();
    return Tooltip(
      message: 'Voice call',
      excludeFromSemantics: true,
      child: Semantics(
        identifier: voiceBesideStopId,
        button: true,
        label: 'Voice call',
        child: _ink(
          key: const ValueKey<String>(voiceBesideStopId),
          onTap: onTap,
          shape: shape,
          child: Container(
            width: width,
            height: height,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              borderRadius: shape,
              border: Border.all(
                color: accent.withValues(alpha: 0.55),
                width: 1.5,
              ),
            ),
            child: Center(
              child: HugeIcon(
                HugeIcons.voiceSolid,
                key: const ValueKey<String>('composer-voice-beside-glyph'),
                size: iconSize,
                color: glyph,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The one press surface of both targets: same shape at rest and pressed.
  static Widget _ink({
    required Key key,
    required VoidCallback? onTap,
    required BorderRadius shape,
    required Widget child,
  }) => Material(
    color: Colors.transparent,
    borderRadius: shape,
    child: InkWell(key: key, onTap: onTap, borderRadius: shape, child: child),
  );

  Widget _target(
    ComposerSendFace face,
    VoidCallback? onTap,
    String label,
    BorderRadius shape,
    Color fill,
    Color on,
  ) {
    return Semantics(
      identifier: semanticsId,
      button: true,
      enabled: onTap != null,
      label: label,
      // One stable key: a key per face would remount the switcher and drop
      // the swap animation.
      child: _ink(
        key: const ValueKey<String>('composer-send-target'),
        onTap: onTap,
        shape: shape,
        child: AnimatedContainer(
          duration: kComposerSendSwap,
          curve: Curves.easeOutCubic,
          width: width,
          height: height,
          decoration: BoxDecoration(color: fill, borderRadius: shape),
          child: AnimatedSwitcher(
            duration: kComposerSendSwap,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: _swap,
            layoutBuilder: (Widget? current, List<Widget> previous) => Stack(
              alignment: Alignment.center,
              children: <Widget>[...previous, ?current],
            ),
            child: SizedBox(
              key: ValueKey<ComposerSendFace>(face),
              width: width,
              height: height,
              child: Center(child: _glyph(face, on)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _glyph(ComposerSendFace face, Color on) {
    switch (face) {
      case ComposerSendFace.loading:
        final double s =
            spinnerSize ?? ((width < height ? width : height) - 16);
        return SizedBox(
          width: s,
          height: s,
          child: CircularProgressIndicator(
            strokeWidth: spinnerStroke,
            valueColor: AlwaysStoppedAnimation<Color>(on),
            backgroundColor: on.withValues(alpha: 0.2),
          ),
        );
      case ComposerSendFace.stop:
        return AppIcon(
          Icons.stop_rounded,
          color: on,
          size: stopIconSize ?? iconSize,
        );
      case ComposerSendFace.voice:
        return HugeIcon(
          HugeIcons.voiceSolid,
          key: const ValueKey<String>('composer-voice-glyph'),
          size: iconSize,
          color: on,
        );
      case ComposerSendFace.send:
        final Widget arrow = AppIcon(sendIcon, color: on, size: iconSize);
        if (sendIconScaleY == 1) return arrow;
        return Transform(
          transform: Matrix4.diagonal3Values(1, sendIconScaleY, 1),
          alignment: Alignment.center,
          child: arrow,
        );
    }
  }
}
