// lib/features/chat/composer/composer_recording.dart
//
// What the composer looks like while the microphone is open.
//
// Shared by both platforms on purpose: dictating on the phone and dictating
// on the desktop are the same act, and they used to look like two different
// features — the phone drew a live waveform over the text field, the desktop
// a red dot and a small visualiser down in its toolbar.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/agents/thread/agent_thread_accent.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/widgets/waveform.dart';

/// Row one of the mobile composer: the text field, and — while the microphone
/// is open — the live waveform drawn in its place.
///
/// The field is kept in the layout while it is hidden ([Visibility] with
/// `maintainSize`), so the composer keeps exactly the height it had at rest.
/// Recording must not make the box taller: a taller box pushes the thread up
/// the moment the microphone opens. Do not replace this with a branch that
/// swaps in a row of its own height.
class ComposerInputRow extends StatelessWidget {
  const ComposerInputRow({
    super.key,
    required this.isRecording,
    required this.audioLevels,
    required this.accentColor,
    required this.timeColor,
    required this.child,
    this.levelsListenable,
  });

  final bool isRecording;

  /// The recorder's rolling level buffer (0..1, oldest first).
  final List<double> audioLevels;

  /// Fires on each new level ([AudioRecordingHandler.levelsListenable]).
  /// With it the bars repaint on their own and the screen around them never
  /// rebuilds for a level; without it the bars follow [audioLevels] at the
  /// parent's rebuilds.
  final Listenable? levelsListenable;

  /// The colour of the bars.
  final Color accentColor;

  /// The colour of the elapsed time.
  final Color timeColor;

  /// The text field of the composer.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        Visibility(
          visible: !isRecording,
          maintainSize: true,
          maintainState: true,
          maintainAnimation: true,
          // A keystroke and the caret blink repaint the field only, not the
          // icons of the composer around it.
          child: RepaintBoundary(child: child),
        ),
        if (isRecording)
          Positioned.fill(
            child: RecordingWaveformBar(
              audioLevels: audioLevels,
              levelsListenable: levelsListenable,
              color: accentColor,
              timeColor: timeColor,
            ),
          ),
      ],
    );
  }
}

/// The open microphone: the live waveform, and the elapsed time beside it.
class RecordingWaveformBar extends StatefulWidget {
  const RecordingWaveformBar({
    super.key,
    required this.audioLevels,
    required this.color,
    required this.timeColor,
    this.levelsListenable,
  });

  final List<double> audioLevels;
  final Listenable? levelsListenable;
  final Color color;
  final Color timeColor;

  @override
  State<RecordingWaveformBar> createState() => _RecordingWaveformBarState();
}

class _RecordingWaveformBarState extends State<RecordingWaveformBar> {
  final Stopwatch _clock = Stopwatch();
  Timer? _ticker;
  Duration _elapsed = Duration.zero;

  @override
  void initState() {
    super.initState();
    _clock.start();
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (Timer _) {
      if (!mounted) return;
      setState(() => _elapsed = _clock.elapsed);
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _clock.stop();
    super.dispose();
  }

  static String _format(Duration value) {
    final int minutes = value.inMinutes;
    final int seconds = value.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = accentForegroundFor(
      AgentThreadAccent.colorOf(context) ?? widget.color,
      scheme.surface,
    );
    return Row(
      children: <Widget>[
        const SizedBox(width: 6),
        Expanded(
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final double room = constraints.maxHeight.isFinite
                  ? constraints.maxHeight
                  : 26;
              return LiveWaveform(
                levels: widget.audioLevels,
                repaint: widget.levelsListenable,
                color: accent,
                height: math.min(26, math.max(12, room)),
              );
            },
          ),
        ),
        const SizedBox(width: 10),
        DecoratedBox(
          decoration: ShapeDecoration(
            color: accent.withValues(alpha: 0.10),
            shape: const StadiumBorder(),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            child: Text(
              _format(_elapsed),
              style: TextStyle(
                color: widget.timeColor,
                fontSize: 13,
                height: 1.0,
                fontWeight: FontWeight.w600,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}

/// Selection controls for the composer that leave out the collapsed cursor
/// handle — the accent teardrop Android parks under the caret.
///
/// The handle stays on screen after a message is sent, because the field is
/// still focused with an empty value, and it then sits on top of the buttons
/// in the row below. Real selection handles are untouched, so selecting and
/// dragging over text works exactly as before.
class ComposerSelectionControls extends MaterialTextSelectionControls {
  ComposerSelectionControls._();

  static final ComposerSelectionControls instance =
      ComposerSelectionControls._();

  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textHeight, [
    VoidCallback? onTap,
  ]) {
    if (type == TextSelectionHandleType.collapsed) {
      return const SizedBox.shrink();
    }
    return super.buildHandle(context, type, textHeight, onTap);
  }
}
