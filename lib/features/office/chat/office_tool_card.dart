// lib/features/office/chat/office_tool_card.dart
//
// The card under an Office tool call in the chat: the document's title and
// kind and a button "In Office öffnen" that shows it next to the chat (or
// full screen). One card per document per message; the message bubble
// builds them from the tool calls (bubble/tools.dart).

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/chat/office_chat_panel.dart';
import 'package:chuk_chat/features/office/chat/office_chat_session.dart';
import 'package:chuk_chat/features/office/chat/office_chat_tools.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

/// One document an Office tool call worked on.
class OfficeToolCardData {
  const OfficeToolCardData({
    required this.docId,
    required this.callId,
    this.app,
    this.title,
  });

  final String docId;

  /// The last tool call of this document in the message.
  final String callId;
  final OfficeApp? app;
  final String? title;
}

/// The cards of [calls] (name, arguments, result, completed), one per
/// document, in first-seen order with the latest call's data.
List<OfficeToolCardData> officeToolCards(
  Iterable<
    ({String id, String name, Map<String, dynamic> args, String? result})
  >
  calls,
) {
  final Map<String, OfficeToolCardData> out = <String, OfficeToolCardData>{};
  for (final call in calls) {
    if (!kOfficeChatToolNames.contains(call.name)) continue;
    final String? docId = officeDocIdOf(call.result);
    if (docId == null) continue;
    final OfficeToolCardData? old = out[docId];
    // Only create and open describe the document; other results carry
    // its content, which is never read as a title.
    final bool describes =
        call.name == 'office_create' || call.name == 'office_open';
    final OfficeApp? app =
        OfficeApp.tryParse(call.args['type']) ??
        (describes ? _appIn(call.result) : null) ??
        old?.app;
    final Object? t = call.name == 'office_create' ? call.args['title'] : null;
    out[docId] = OfficeToolCardData(
      docId: docId,
      callId: call.id,
      app: app,
      title:
          (describes ? _titleIn(call.result) : null) ??
          (t is String && t.trim().isNotEmpty ? t.trim() : null) ??
          old?.title,
    );
  }
  return out.values.toList();
}

OfficeApp? _appIn(String? result) {
  final RegExpMatch? m = RegExp(r'the (docs|sheets|slides) document')
      .firstMatch(result ?? '');
  return OfficeApp.tryParse(m?.group(1));
}

String? _titleIn(String? result) {
  final RegExpMatch? m = RegExp(r'document "([^"\n]{1,160})"')
      .firstMatch(result ?? '');
  final String? t = m?.group(1)?.trim();
  return t == null || t.isEmpty ? null : t;
}

class OfficeToolCard extends StatelessWidget {
  const OfficeToolCard({super.key, required this.data, required this.chatId});

  final OfficeToolCardData data;
  final String? chatId;

  IconData get _icon => switch (data.app) {
    OfficeApp.sheets => Icons.table_chart_outlined,
    OfficeApp.slides => Icons.slideshow_outlined,
    _ => Icons.description_outlined,
  };

  String _kind(bool de) => switch (data.app) {
    OfficeApp.docs => de ? 'Dokument' : 'Document',
    OfficeApp.sheets => de ? 'Tabelle' : 'Spreadsheet',
    OfficeApp.slides => de ? 'Präsentation' : 'Presentation',
    null => 'Office',
  };

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool de = Localizations.maybeLocaleOf(context)?.languageCode == 'de';
    final String label = de ? 'In Office öffnen' : 'Open in Office';
    void open() =>
        openOfficeFromChat(context, chatId: chatId, docId: data.docId);
    return StateSurface(
      key: ValueKey<String>('office-tool-card-${data.docId}'),
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(24),
      onTap: open,
      padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
      child: Row(
        children: <Widget>[
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.onSurface.withValues(alpha: .065),
              borderRadius: BorderRadius.circular(16),
            ),
            child: SizedBox.square(
              dimension: 44,
              child: Center(
                child: AppIcon(_icon, size: 22, color: colors.onSurface),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  data.title ??
                      OfficeChatHub.instance.index.lookup(data.docId)?.title ??
                      'Office',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Chuk Office · ${_kind(de)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonal(
            key: const ValueKey<String>('office-tool-card-open'),
            style: FilledButton.styleFrom(
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              minimumSize: const Size(0, 36),
              backgroundColor: colors.onSurface.withValues(alpha: .09),
              foregroundColor: colors.onSurface,
            ),
            onPressed: open,
            child: Text(label),
          ),
        ],
      ),
    );
  }
}
