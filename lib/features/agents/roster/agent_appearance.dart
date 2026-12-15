// lib/features/agents/roster/agent_appearance.dart
//
// The agent changed its own look (CHAT-303, docs/WIRE_CONTRACT.md, "Agent
// appearance"): the host pushes `agent_appearance` after the agent's
// `set_appearance` tool. The frame names only what changed:
//
//   {"type": "agent_appearance", "agent_id": "local:...",
//    "round": true,                                  // optional
//    "picture": {"mime": "image/png", "data": "<b64>"} | null}  // optional
//
// `round` is the figure (round figure or cube), `picture` the face that
// replaces the figure; `picture: null` removes it. Both land in
// [AgentProfileStore], so the roster and the open chat redraw at once. An
// older host never sends the frame, and an older app ignores it.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/agents/roster/agent_profile_store.dart';

/// The largest picture the app takes from the host (the host sends at most
/// 512 KB; this leaves room for a host with other limits).
const int kAgentAppearanceMaxPictureBytes = 1024 * 1024;

/// Applies one `agent_appearance` frame. Returns whether anything changed.
Future<bool> applyAgentAppearanceFrame(
  Map<String, dynamic> payload, {
  AgentProfileStore? store,
}) async {
  final AgentProfileStore target = store ?? AgentProfileStore.instance;
  final Object? id = payload['agent_id'];
  if (id is! String || id.isEmpty) return false;
  await target.load();
  var changed = false;
  final Object? round = payload['round'];
  if (round is bool) {
    await target.update(id, round: round);
    changed = true;
  }
  if (payload.containsKey('picture')) {
    final Object? picture = payload['picture'];
    if (picture == null) {
      await target.clearPhoto(id);
      changed = true;
    } else if (picture is Map) {
      final Uint8List? bytes = _pictureBytes(picture);
      final String? ext = bytes == null ? null : _extension(bytes);
      if (bytes != null && ext != null) {
        changed =
            await target.setPhotoFromBytes(id, bytes, ext) != null || changed;
      }
    }
  }
  return changed;
}

Uint8List? _pictureBytes(Map<dynamic, dynamic> picture) {
  final Object? data = picture['data'];
  if (data is! String || data.isEmpty) return null;
  // Base64 grows by a third: refuse an oversized one before decoding it.
  if (data.length > kAgentAppearanceMaxPictureBytes * 4 ~/ 3 + 4) return null;
  try {
    final Uint8List bytes = base64Decode(data);
    if (bytes.isEmpty || bytes.length > kAgentAppearanceMaxPictureBytes) {
      return null;
    }
    return bytes;
  } catch (_) {
    return null;
  }
}

/// `.png` or `.jpg` by the bytes themselves, never by the frame's word.
String? _extension(Uint8List bytes) {
  if (bytes.length > 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return '.png';
  }
  if (bytes.length > 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return '.jpg';
  }
  return null;
}
