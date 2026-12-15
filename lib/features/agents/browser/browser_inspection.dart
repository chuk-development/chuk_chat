import 'package:uuid/uuid.dart';

import 'package:chuk_chat/features/agents/relay/agents_reply_frames.dart';

/// One click in the live framebuffer. The sandbox returns a CSS path made
/// solely from structural positions and optional standard element names.
Future<String?> inspectBrowserElement({
  required String sessionKey,
  required String stream,
  required double x,
  required double y,
  required AgentsFrameSender send,
}) async {
  if (sessionKey.isEmpty ||
      stream.isEmpty ||
      !(x >= 0 && x < 1 && y >= 0 && y < 1)) {
    return null;
  }
  final pick = const Uuid().v4();
  final result = await AgentsReplyFrames.instance.request(
    <String, dynamic>{
      'type': 'browser_inspect',
      'selection_id': pick,
      'session_key': sessionKey,
      'inspection_stream': stream,
      'x': x,
      'y': y,
    },
    replyType: 'browser_inspected',
    matches: (reply) => reply['selection_id'] == pick,
    send: send,
    timeout: const Duration(seconds: 8),
  );
  final selector = result['selector'];
  if (selector is! String ||
      selector.length > 1200 ||
      !RegExp(r'^html(?: > [a-z0-9]{0,12}:nth-child\([1-9][0-9]{0,6}\)){1,48}$')
          .hasMatch(selector)) {
    return null;
  }
  return selector;
}
