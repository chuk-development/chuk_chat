// From the repository root:
// flutter test --no-pub marketing/videos/reel-features/avatars.dart
// The app's rig and painter produce these transparent 30 fps sprites.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/shared/agent_avatar/avatar_rig.dart';
import 'package:chuk_chat/shared/agent_avatar/cube_figure.dart';

const _fps = 30;
const _size = 600;
const _periwinkle = ui.Color(0xff8892ff);
const _peach = ui.Color(0xffffae80);
const _mint = ui.Color(0xff52e9bd);

AvatarPose _working(AvatarProp prop, int frame) {
  final u = frame / (_fps * 3);
  // Sample complete cycles of the original rig between prop changes.
  // Align the gaze on both sides of the typing loop.
  final t = switch (prop) {
    AvatarProp.laptop => 1.25 / .7 + (u - .5) * 13 / 4.5,
    AvatarProp.letter => math.pi / 1.8 + (u - .5) * 5 / 1.8,
    AvatarProp.binoculars => .55 + u / .22,
    _ => throw ArgumentError.value(prop),
  };
  return AvatarPose(
    state: AgentAvatarState.work,
    seed: kWorkProps.indexOf(prop).toDouble(),
    t: t,
    look: ui.Offset(.48 * math.sin(2 * math.pi * u), 0),
    blink: (1 - (u - .64).abs() * 38).clamp(0, 1),
  );
}

Future<void> _export(
  String name,
  ui.Color accent,
  int frames,
  AvatarPose Function(int) pose,
) async {
  final dir = Directory('_scratch/features/avatars/$name')
    ..createSync(recursive: true);
  for (var n = 0; n < frames; n++) {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    paintRoundAvatar(canvas, _size.toDouble(), accent, pose(n), dark: true);
    final picture = recorder.endRecording();
    final image = await picture.toImage(_size, _size);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    final frame = n.toString().padLeft(3, '0');
    File('${dir.path}/$frame.png').writeAsBytesSync(data!.buffer.asUint8List());
  }
}

void main() {
  test('render the Sidekick reel with the app avatar painter', () async {
    for (final (prop, accent) in [
      (AvatarProp.laptop, _periwinkle),
      (AvatarProp.letter, _peach),
      (AvatarProp.binoculars, _mint),
    ]) {
      await _export(prop.name, accent, 3 * _fps, (n) => _working(prop, n));
    }
    await _export('cheer', _periwinkle, (kCheerSeconds * _fps).round(), (n) {
      final time = n / _fps;
      return AvatarPose(
        state: AgentAvatarState.done,
        prev: AgentAvatarState.work,
        t: _working(AvatarProp.laptop, 0).t + time,
        stateT: time,
      );
    });
  }, timeout: const Timeout(Duration(minutes: 3)));
}
