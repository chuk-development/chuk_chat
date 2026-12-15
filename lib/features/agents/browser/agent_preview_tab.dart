import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';

/// A request from a Sidekick's live native tool. The shell still checks
/// visibility and asks the reader before loading any URL. The tab handle
/// belongs to the routed thread, never to the whole app.
class AgentPreviewTab {
  const AgentPreviewTab._(
    this.action,
    this.tabId, {
    this.kind,
    this.title,
    this.url,
    this.html,
  });

  final String action;
  final String tabId;
  final String? kind;
  final String? title;
  final Uri? url;
  final String? html;

  static final _id = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$');
  static final _unsafe = RegExp(
    r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',
  );

  /// Only the dedicated tool may request a tab. Its live-only UI marker
  /// never comes from model text, a tool result, an MCP name or a replay.
  static AgentPreviewTab? fromTool(AgentsRelayTool event) {
    final ui = event.raw['ui'];
    final args = event.argumentMap;
    if (event.name != 'preview_tab' ||
        event.replay ||
        event.failed ||
        event.status != 'completed' ||
        ui is! Map ||
        ui['preview_tab'] != true ||
        args == null) {
      return null;
    }

    final id = args['tab_id'];
    final action = args['action'];
    if (id is! String || !_id.hasMatch(id) || action is! String) return null;
    if (action == 'switch' || action == 'close') {
      if (args.length != 2) return null;
      return AgentPreviewTab._(action, id);
    }
    if (action != 'open') return null;

    final title = args['title'];
    if (title != null &&
        (title is! String ||
            title.runes.length > 120 ||
            _unsafe.hasMatch(title))) {
      return null;
    }
    final kind = args['kind'];
    final html = args['html'];
    final link = args['url'];
    Uri? url;
    switch (kind) {
      case 'image' || 'pdf' || 'url':
        if (link is! String || html != null) return null;
        url = previewAddress(link);
        if (url == null ||
            const {'localhost', '::1', '0.0.0.0'}.contains(url.host) ||
            url.host.startsWith('127.')) {
          return null;
        }
      case 'html':
        if (link != null ||
            html is! String ||
            html.runes.length > 256 * 1024 ||
            html.trim().isEmpty) {
          return null;
        }
      case 'browser':
        if (link != null || html != null) return null;
      default:
        return null;
    }
    return AgentPreviewTab._(
      action,
      id,
      kind: kind as String,
      title: (title as String?)?.trim(),
      url: url,
      html: html as String?,
    );
  }
}
