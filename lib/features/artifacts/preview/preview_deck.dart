import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_tabs.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/features/artifacts/widgets/artifact_panel.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_media.dart';
import 'package:chuk_chat/features/artifacts/preview/retained_preview.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_panel.dart';
import 'package:chuk_chat/features/office/chat/office_chat_panel.dart';

/// The tab controls live above all native views. Each child has its own
/// stable key, including when a neighbouring tab closes or a title changes.
class PreviewDeck extends StatefulWidget {
  const PreviewDeck({
    super.key,
    required this.tabs,
    required this.chatId,
    this.onNew,
    this.sidekick,
  });

  final PreviewTabs tabs;
  final String chatId;
  final VoidCallback? onNew;
  final Widget Function(VoidCallback close)? sidekick;

  @override
  State<PreviewDeck> createState() => _PreviewDeckState();
}

class _PreviewDeckState extends State<PreviewDeck> {
  final _activeKey = GlobalKey();
  PreviewTab? _previous;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _wheel(PointerSignalEvent event) {
    if (event is PointerScrollEvent &&
        event.scrollDelta.dx == 0 &&
        _scroll.hasClients) {
      final position = _scroll.position;
      _scroll.jumpTo(
        (_scroll.offset + event.scrollDelta.dy).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _activeKey.currentContext;
      if (target == null || !_scroll.hasClients) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: .5,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  Widget _body(PreviewTab tab) {
    final chat = widget.chatId;
    void close() => widget.tabs.close(tab.id);
    switch (tab.kind) {
      case PreviewKind.artifact:
        final page = tab.document;
        if (page == null) return const SizedBox.shrink();
        return ArtifactPanel(
          artifact: page,
          previewChatId: chat,
          local: tab.local,
          tabbed: true,
        );
      case PreviewKind.html:
        final epoch = DateTime.fromMillisecondsSinceEpoch(0);
        return ArtifactPanel(
          tabbed: true,
          local: true,
          previewChatId: chat,
          artifact: ArtifactDocument(
            id: tab.id,
            userId: '',
            chatId: chat,
            title: tab.title,
            type: ArtifactType.html,
            content: tab.html ?? '',
            version: 1,
            createdAt: epoch,
            updatedAt: epoch,
          ),
        );
      case PreviewKind.site:
        return WebPreviewPanel(
          chatId: chat,
          html: tab.html,
          request: tab.request,
          restoredUrl: tab.url,
          onClose: close,
          onNavigate: (url) {
            if (!mounted || widget.tabs.byId(tab.id) != tab || tab.url == url) {
              return;
            }
            setState(() {
              tab.url = url;
              if (tab.request?.title == null ||
                  tab.request?.url.host != url.host) {
                tab.title = url.host;
              }
            });
          },
        );
      case PreviewKind.image:
      case PreviewKind.pdf:
        final pdf = tab.kind == PreviewKind.pdf;
        final bytes = tab.bytes;
        if (bytes != null) {
          return PreviewMedia.memory(
            chatId: chat,
            bytes: bytes,
            pdf: pdf,
            title: tab.title,
            onClose: close,
          );
        }
        final url = tab.url;
        if (url == null) return const SizedBox.shrink();
        return PreviewMedia(
          chatId: chat,
          url: url,
          pdf: pdf,
          title: tab.title,
          onClose: close,
          request: tab.request,
          onLoaded: (data) => tab.bytes = data,
        );
      case PreviewKind.sidekick:
        return widget.sidekick?.call(close) ?? const SizedBox.shrink();
      case PreviewKind.office:
        final officeChat = tab.officeChatId;
        if (officeChat == null) return const SizedBox.shrink();
        return OfficeChatPanel(chatId: officeChat);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs;
    final active = tabs.selected;
    if (active == null) return const SizedBox.shrink();
    if (_previous != active) {
      _previous = active;
      _reveal();
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final de = Localizations.localeOf(context).languageCode == 'de';
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Listener(
                  onPointerSignal: _wheel,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final tab in tabs.all)
                          Padding(
                            key: ObjectKey(tab),
                            padding: const EdgeInsets.only(right: 4),
                            child: _TabButton(
                              key: active == tab ? _activeKey : null,
                              tab: tab,
                              active: active == tab,
                              onTap: () => tabs.select(tab.id),
                              onClose: () => tabs.close(tab.id),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (widget.onNew != null)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: de ? 'Neuer Tab' : 'New tab',
                  icon: AppIcon(
                    Icons.add_rounded,
                    size: 19,
                    color: colors.onSurfaceVariant,
                  ),
                  onPressed: widget.onNew,
                ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              for (final tab in tabs.all)
                RetainedPreview(
                  key: ObjectKey(tab),
                  visible: tab == active,
                  child: PrimaryScrollController.none(child: _body(tab)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    super.key,
    required this.tab,
    required this.active,
    required this.onTap,
    required this.onClose,
  });
  final PreviewTab tab;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onClose;

  IconData get _icon => switch (tab.kind) {
    PreviewKind.image => Icons.image_outlined,
    PreviewKind.pdf => Icons.picture_as_pdf_outlined,
    PreviewKind.sidekick => Icons.desktop_windows_outlined,
    PreviewKind.office => Icons.description_outlined,
    PreviewKind.site => Icons.language_rounded,
    PreviewKind.html => Icons.web_rounded,
    PreviewKind.artifact => switch (tab.document?.type) {
      ArtifactType.html => Icons.web_rounded,
      ArtifactType.code => Icons.code_rounded,
      ArtifactType.typst => Icons.picture_as_pdf_outlined,
      ArtifactType.mermaid => Icons.account_tree_outlined,
      ArtifactType.technicalDrawing ||
      ArtifactType.excalidraw => Icons.gesture_rounded,
      ArtifactType.svg => Icons.image_outlined,
      _ => Icons.article_outlined,
    },
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fg = active ? colors.onSurface : colors.onSurfaceVariant;
    final label = tab.title.isEmpty
        ? (Localizations.localeOf(context).languageCode == 'de'
              ? 'Neuer Tab'
              : 'New tab')
        : tab.title;
    return Semantics(
      selected: active,
      child: StateSurface(
        selected: active,
        selectedColor: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        padding: const EdgeInsets.only(left: 12, right: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(_icon, size: 16, color: active ? colors.primary : fg),
            const SizedBox(width: 7),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 140),
              child: Tooltip(
                message: label,
                preferBelow: false,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontSize: 13,
                    color: fg,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              constraints: const BoxConstraints.tightFor(width: 32, height: 34),
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.standard,
              tooltip:
                  '${MaterialLocalizations.of(context).closeButtonTooltip} · $label',
              icon: AppIcon(
                Icons.close_rounded,
                size: 15,
                color: fg.withValues(alpha: .75),
              ),
              onPressed: onClose,
            ),
          ],
        ),
      ),
    );
  }
}
