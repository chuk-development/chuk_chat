/// Paints an agent's face as a Direct Share icon for the Android share sheet.
///
/// The PNG is laid out as an adaptive icon: the launcher shows only the middle
/// 72 of 108 units, cut by its own mask (mostly a circle). So the background
/// fills the whole square, a light tint of the agent's colour, and the face
/// (the same round figure as [AgentAvatar], at rest) sits in the visible
/// middle. An agent with a picture shows the picture edge to edge.
///
/// With `badge: true` the same face is drawn as a round badge for a
/// notification icon: a circle that fills the square, transparent corners,
/// and the figure the agent's profile picks (cube or round).
library;

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'package:chuk_chat/features/agents/roster/agent_profile_store.dart';
import 'package:chuk_chat/shared/agent_avatar/avatar_rig.dart';
import 'package:chuk_chat/shared/agent_avatar/cube_figure.dart';
import 'package:chuk_chat/shared/expressive/agent_face.dart';
import 'package:chuk_chat/shared/expressive/face_image.dart';

const double _kCanvas = 432;

/// The share of the canvas the launcher mask leaves visible (72 / 108 dp).
const double _kVisible = 72 / 108;

/// The face's size inside that visible circle.
const double _kFaceInVisible = 0.78;

/// The face's size inside a notification badge.
const double _kFaceInBadge = 0.74;

/// Paints the icon as PNG bytes. [size] is the edge in pixels. [badge]
/// selects the round notification badge (see the library comment).
Future<Uint8List?> paintShareTargetIcon({
  required String agentId,
  required String name,
  AgentProfileStore? store,
  double size = _kCanvas,
  bool badge = false,
}) async {
  final AgentProfileStore profiles = store ?? AgentProfileStore.instance;
  final AgentProfile profile = profiles.profileOf(agentId);
  final ui.Image? photo = await _loadPhoto(profile.photoPath);

  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final Canvas canvas = Canvas(recorder);
  final Rect full = Rect.fromLTWH(0, 0, size, size);
  if (badge) canvas.clipPath(Path()..addOval(full));

  if (photo != null) {
    paintImage(
      canvas: canvas,
      rect: full,
      image: photo,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.high,
    );
    photo.dispose();
  } else {
    final Color accent = agentAccentFor(agentId, dark: false, store: profiles);
    canvas.drawRect(
      full,
      Paint()
        ..color = Color.alphaBlend(
          accent.withValues(alpha: 0.18),
          const Color(0xFFFFFFFF),
        ),
    );
    final double face = badge
        ? size * _kFaceInBadge
        : size * _kVisible * _kFaceInVisible;
    final Rect faceRect = Rect.fromCenter(
      center: full.center,
      width: face,
      height: face,
    );
    canvas.save();
    canvas.translate(faceRect.left, faceRect.top);
    if (badge && profile.round != true) {
      paintCubeAvatar(canvas, face, accent, const AvatarPose());
    } else {
      paintRoundAvatar(canvas, face, accent, const AvatarPose());
    }
    canvas.restore();
  }

  final ui.Picture picture = recorder.endRecording();
  final ui.Image image = await picture.toImage(size.round(), size.round());
  picture.dispose();
  try {
    final ByteData? data = await image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    return data?.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

Future<ui.Image?> _loadPhoto(String? path) async {
  final ImageProvider<Object>? provider = faceImageProvider(path);
  if (provider == null) return null;
  final Completer<ui.Image?> done = Completer<ui.Image?>();
  final ImageStream stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (ImageInfo info, bool _) {
      if (!done.isCompleted) done.complete(info.image.clone());
      info.dispose();
      stream.removeListener(listener);
    },
    onError: (Object _, StackTrace? _) {
      if (!done.isCompleted) done.complete(null);
      stream.removeListener(listener);
    },
  );
  stream.addListener(listener);
  return done.future.timeout(
    const Duration(seconds: 5),
    onTimeout: () {
      stream.removeListener(listener);
      return null;
    },
  );
}
