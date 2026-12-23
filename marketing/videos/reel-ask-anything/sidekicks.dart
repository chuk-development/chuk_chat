// The app's own Sidekick painter, 1200 px, 30 poses a second.
//   ./ft.sh sidekicks.dart   ->  _scratch/ask/app/sk_<prop>_<n>.png
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/shared/agent_avatar/avatar_rig.dart';
import 'package:chuk_chat/shared/agent_avatar/cube_figure.dart';

const _size = 1200;

/// The working loops of ../reel-features/avatars.dart, u from 0 to 1 in 3 s.
AvatarPose _pose(AvatarProp prop, double u) => AvatarPose(
  state: AgentAvatarState.work,
  seed: kWorkProps.indexOf(prop).toDouble(),
  t: switch (prop) {
    AvatarProp.laptop => 1.25 / .7 + (u - .5) * 13 / 4.5,
    AvatarProp.letter => math.pi / 1.8 + (u - .5) * 5 / 1.8,
    _ => .55 + u / .22,
  },
  look: ui.Offset(.48 * math.sin(2 * math.pi * u), 0),
  blink: (1 - (u - .64).abs() * 38).clamp(0, 1),
);

void main() {
  test('sidekicks', () async {
    final dir = Directory('_scratch/ask/app')..createSync(recursive: true);
    for (final (prop, accent, from) in [
      (AvatarProp.binoculars, const ui.Color(0xff52e9bd), .30),
      (AvatarProp.laptop, const ui.Color(0xff8892ff), .25),
      (AvatarProp.letter, const ui.Color(0xffffae80), .25),
    ]) {
      for (var n = 0; n < 76; n++) {
        final recorder = ui.PictureRecorder();
        paintRoundAvatar(
          ui.Canvas(recorder),
          _size.toDouble(),
          accent,
          _pose(prop, from + n / 90),
          dark: true,
        );
        final image = await recorder.endRecording().toImage(_size, _size);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        File('${dir.path}/sk_${prop.name}_$n.png')
            .writeAsBytesSync(data!.buffer.asUint8List());
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
