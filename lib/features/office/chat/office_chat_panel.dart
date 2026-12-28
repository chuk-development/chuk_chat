// lib/features/office/chat/office_chat_panel.dart
//
// Where a chat shows its Office page (docs/OFFICE.md, "Office in the
// chat"):
//  * desktop with the side panel: a tab of the chat's preview deck
//    (PreviewKind.office), the page next to the conversation;
//  * phone, or a window too narrow for the panel: a full-screen
//    OfficeScreen on the root navigator, over the chat.
//
// [OfficeChatHostBinding] sits in each chat screen. It binds an opener for
// its chat id ([OfficeChatHub.bindHost]); the chat's Office tools and the
// "In Office öffnen" button of a tool block go through it.

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/app/config/platform_config.dart' show kFeatureOffice;
import 'package:chuk_chat/features/artifacts/preview/web_preview_scope.dart';
import 'package:chuk_chat/features/office/chat/office_chat_session.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';
import 'package:chuk_chat/features/office/screens/office_screen.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';

/// The page of [chatId]'s Office session, without a header: the body of
/// the side-panel tab.
class OfficeChatPanel extends StatelessWidget {
  const OfficeChatPanel({super.key, required this.chatId, this.hub});

  final String chatId;

  /// Null: [OfficeChatHub.instance].
  final OfficeChatHub? hub;

  @override
  Widget build(BuildContext context) {
    final OfficeChatSession session = (hub ?? OfficeChatHub.instance)
        .sessionFor(chatId);
    return OfficeScreen(
      key: ObjectKey(session),
      controller: session.controller,
      embedded: true,
    );
  }
}

/// Binds the Office view of [chatId] while it is on screen.
class OfficeChatHostBinding extends StatefulWidget {
  const OfficeChatHostBinding({
    super.key,
    required this.chatId,
    required this.child,
    this.hub,
    this.enabled = kFeatureOffice,
  });

  /// The chat on screen; null or empty binds nothing (an unsaved chat).
  final String? chatId;
  final Widget child;
  final OfficeChatHub? hub;
  final bool enabled;

  @override
  State<OfficeChatHostBinding> createState() => _OfficeChatHostBindingState();
}

class _OfficeChatHostBindingState extends State<OfficeChatHostBinding> {
  VoidCallback? _unbind;
  String? _bound;
  Route<void>? _sheet;

  OfficeChatHub get _hub => widget.hub ?? OfficeChatHub.instance;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rebind();
  }

  @override
  void didUpdateWidget(OfficeChatHostBinding oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatId != widget.chatId ||
        oldWidget.hub != widget.hub ||
        oldWidget.enabled != widget.enabled) {
      _rebind();
    }
  }

  void _rebind() {
    final String? id = widget.enabled ? widget.chatId : null;
    final String? chat = id == null || id.isEmpty ? null : id;
    if (chat == _bound && _unbind != null) return;
    _unbind?.call();
    _unbind = null;
    _bound = chat;
    if (chat != null) _unbind = _hub.bindHost(chat, _open);
  }

  Future<bool> _open(OfficeChatSession session) async {
    if (!mounted) return false;
    // The side panel, when this window has one.
    final void Function(String chatId, String title)? openTab = context
        .getInheritedWidgetOfExactType<WebPreviewScope>()
        ?.openOffice;
    if (openTab != null) {
      openTab(session.chatId, session.documentTitle ?? 'Office');
      return true;
    }
    // Otherwise the page full screen over the chat.
    if (_sheet?.isActive ?? false) return true;
    final NavigatorState navigator = Navigator.of(context, rootNavigator: true);
    final Route<void> route = MaterialPageRoute<void>(
      builder: (_) =>
          OfficeScreen(key: ObjectKey(session), controller: session.controller),
    );
    _sheet = route;
    unawaited(
      navigator.push<void>(route).whenComplete(() {
        if (identical(_sheet, route)) _sheet = null;
      }),
    );
    return true;
  }

  @override
  void dispose() {
    _unbind?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Opens [docId] of [chatId] in Office: the chat's panel when the chat is
/// on screen, else the full Office screen. For the "In Office öffnen"
/// button of a tool block.
Future<void> openOfficeFromChat(
  BuildContext context, {
  required String? chatId,
  required String docId,
  OfficeChatHub? hub,
}) async {
  final OfficeChatHub h = hub ?? OfficeChatHub.instance;
  final OfficeDocumentIndex index = h.index;
  await index.load();
  final OfficeDocumentRef? ref = index.lookup(docId);
  if (!context.mounted) return;
  if (ref == null) {
    final bool de = Localizations.maybeLocaleOf(context)?.languageCode == 'de';
    AppNotifications.show(
      context,
      de
          ? 'Dieses Dokument ist auf diesem Gerät nicht bekannt.'
          : 'This document is not known on this device.',
    );
    return;
  }
  if (chatId != null && chatId.isNotEmpty && h.hasHost(chatId)) {
    if (await h.show(chatId, document: ref)) return;
  }
  if (!context.mounted) return;
  await openOfficeScreen(context, document: ref);
}
