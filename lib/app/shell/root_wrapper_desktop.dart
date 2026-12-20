// lib/app/shell/root_wrapper_desktop.dart
import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/core/diagnostics/startup_trace.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';

import 'dart:math' as math;

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/app/shell/app_shell_config.dart';
import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/chat/screens/mobile_chat_chrome.dart'
    show ChromeChip;
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_panel.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_scope.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/sidebar/desktop_sidebar_state.dart';
import 'package:chuk_chat/app/shell/shortcut_registry.dart';
import 'package:chuk_chat/features/chat/widgets/desktop_chat_shortcuts.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_desktop.dart';
import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_desktop.dart';
import 'package:chuk_chat/features/workspaces/screens/workspace_detail_page.dart';
import 'package:chuk_chat/features/workspaces/screens/workspaces_page.dart';
import 'package:chuk_chat/features/media/screens/desktop_media_modal.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_chrome.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_common.dart'
    show kSidebarAddComputerLabel;
import 'package:chuk_chat/features/settings/screens/desktop_settings_modal.dart';
import 'package:chuk_chat/features/settings/services/developer_options_service.dart';
import 'package:chuk_chat/app/bootstrap/tour_key_registry.dart';
import 'package:chuk_chat/app/desktop/tray_action_bus.dart';
import 'package:chuk_chat/shared/layout/top_centre_slot.dart';
import 'package:chuk_chat/shared/components/sidebar_frame.dart';
import 'package:chuk_chat/features/artifacts/preview/media_link.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_tabs.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_deck.dart';
import 'package:chuk_chat/features/chat/services/debug_chat_formatter.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:chuk_chat/features/chat/controllers/chat_debug_snapshot.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/features/settings/services/workspaces_setting.dart';

/* ---------- ROOT WRAPPER DESKTOP (for Desktop, Web, and Tablets) ---------- */
class RootWrapperDesktop extends StatefulWidget {
  final AppShellConfig config;

  /// Floats at the top centre of the window, on the line of the chrome
  /// buttons, kept clear of the menu button, the copy button and any open
  /// panel. The Agents build puts its Chat | Agents switch here. Shown in a
  /// new chat only; an open chat hides it. Null draws nothing, as chuk_chat
  /// always has.
  final Widget? headerCenter;

  /// Reads the chat in view. Null reads `ChatStorageService.selectedChatId`,
  /// the app-wide pointer, as chuk_chat always has. The Agents build shares
  /// that pointer with its agent thread, so it hands in a reader that
  /// always answers with this chat.
  final ValueGetter<String?>? selectedChatIdReader;

  /// The Agents build's "Add your computer" entry, drawn as a sidebar row
  /// (and its icon in the folded rail). Null, as in chuk_chat, draws nothing.
  final VoidCallback? onAddComputer;

  /// Drawn at the foot of the open sidebar, above the account line. The
  /// Agents build hands in its Chats | Sidekicks switch here too; while the
  /// sidebar is open, [headerCenter] then stays hidden.
  final Widget? sidebarFooter;

  /// The sidebar's open/closed state, shared with the Agents roster in the
  /// Agents build: open in one half is open in the other (CHAT-262). Null,
  /// as in chuk_chat, keeps the state in this wrapper (folded at start).
  final DesktopSidebarState? sidebarState;

  const RootWrapperDesktop({
    super.key,
    required this.config,
    this.headerCenter,
    this.selectedChatIdReader,
    this.onAddComputer,
    this.sidebarFooter,
    this.sidebarState,
  });

  @override
  State<RootWrapperDesktop> createState() => _RootWrapperDesktopState();
}

class _RootWrapperDesktopState extends State<RootWrapperDesktop> {
  /// What [RootWrapperDesktop.headerCenter] keeps clear on the right: the
  /// copy button (48 wide, 12 from the edge) and a gap.
  static const double _kCopyButtonReserve = 12 + 48 + 8;

  /// The same in a workspace chat: the workspace panel's 300 px and a gap.
  static const double _kWorkspacePanelReserve = 300 + 8;

  /// The bottom of the [RootWrapperDesktop.headerCenter] band: a 48 px box
  /// centred on the line of the 40 px chrome buttons.
  static const double _kHeaderCenterBottom =
      kTopInitialSpacing + (kButtonVisualHeight + kMinInteractiveDimension) / 2;

  /// Bottom of the last icon of the folded rail with [count] icons.
  static double _miniRailBottom(int count) => count == 0
      ? kTopInitialSpacing + kMenuButtonHeight
      : sbNavRowTop(count - 1) + kSbNavIconTop + kSbNavIconTile;

  /// Top of the folded rail's settings gear tile, from the bottom edge
  /// (it is placed by its centre, see [_sidebarSettingsGear]).
  static const double _kRailGearTopFromBottom =
      kSbFooterSettingsCentreFromBottom + kSbNavIconTile / 2;

  /// Open or folded. The open and the close themselves (the panel's fade,
  /// the chat's glide, the gear's flight) are [SidebarFrame]'s, the one
  /// mechanism the Agents roster uses too.
  /// Read from [RootWrapperDesktop.sidebarState] when there is one.
  bool get _isSidebarExpanded =>
      widget.sidebarState?.value ?? _ownSidebarExpanded;

  /// The state when no [RootWrapperDesktop.sidebarState] is handed in.
  bool _ownSidebarExpanded = false;

  void _onSharedSidebarChanged() {
    if (mounted) setState(() {});
  }

  String? _activeProjectId;

  /// 'workspaces' for the full-page workspace list, or null.
  String? _activePanel;
  final List<VoidCallback> _unbindPreview = [];
  late final _sessions = PreviewSessions(_onTabsChanged);
  PreviewTabs get _tabs => _sessions.forChat(_selectedChatId ?? '');

  bool get _canPreview =>
      kFeatureArtifacts &&
      MediaQuery.sizeOf(context).width >= kCompactModeBreakpoint;

  bool _canControl(String chatId) =>
      mounted &&
      _selectedChatId == chatId &&
      _canPreview &&
      _activePanel == null &&
      previewInFront(context);

  void _onTabsChanged() {
    if (!mounted) return;
    if (_isSidebarExpanded &&
        _canPreview &&
        MediaQuery.sizeOf(context).width < kDesktopSidebarWidth + 620) {
      _toggleSidebar();
    }
    setState(() {});
  }

  bool _openLink(String chatId, PreviewOpen request) {
    if (!_canControl(chatId)) return false;
    final kind = request.kind == 'auto'
        ? MediaLink.fromUrl(request.url)?.name
        : request.kind;
    if (kind == 'image' || kind == 'pdf') {
      _tabs.media(
        request.url,
        pdf: kind == 'pdf',
        request: request,
        title: request.title,
      );
    } else {
      _tabs.site(request: request);
    }
    return true;
  }

  Future<PreviewResult> _handleTabs(
    String chatId,
    String action,
    String? id,
  ) async {
    final tabs = _tabs;
    if (action == 'list_tabs') return tabs.summary();
    if (id == null) return previewError('Missing tab or page ID.');
    if (action == 'show_artifact') {
      final pages = await ArtifactStorageService.loadArtifactsForChat(chatId);
      final doc = pages
          .where((page) => page.id == id && page.chatId == chatId)
          .firstOrNull;
      if (doc == null || !_canControl(chatId)) {
        return previewError('That page is unavailable in this chat.');
      }
      ArtifactStorageService.activeArtifactNotifier.value = doc;
      ArtifactStorageService.requestOpen(artifactId: doc.id);
    } else if (!(action == 'close_tab' ? tabs.close(id) : tabs.select(id))) {
      return previewError('Tab not found. Use list_tabs.');
    }
    // A following DOM command must reach the newly visible pane.
    await WidgetsBinding.instance.endOfFrame;
    return _canControl(chatId) ? tabs.summary() : previewError('Chat changed.');
  }

  /// User-preferred artifact panel width. Null = default 50%.
  double? _userArtifactPanelWidth;

  final GlobalKey<ChukChatUIDesktopState> _chatUIKey = GlobalKey();
  final GlobalKey<SidebarDesktopState> _sidebarKey = GlobalKey();

  /// The chat in view (see [RootWrapperDesktop.selectedChatIdReader]).
  String? get _selectedChatId {
    final ValueGetter<String?>? read = widget.selectedChatIdReader;
    return read != null ? read() : ChatStorageService.selectedChatId;
  }

  void _onWorkspacesSettingChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    StartupTrace.shellMounted();
    widget.sidebarState?.addListener(_onSharedSidebarChanged);
    // Workspaces is a setting now: rebuild when it is switched.
    WorkspacesSetting.instance.addListener(_onWorkspacesSettingChanged);
    if (kFeatureSystemTray) {
      TrayActionBus.instance.newChatRequested.addListener(_onTrayNewChat);
      TrayActionBus.instance.chatOpenRequested.addListener(_onTrayOpenChat);
      TrayActionBus.instance.settingsRequested.addListener(_onTraySettings);
    }
    if (kFeatureArtifacts) {
      if (!kIsWeb && !MobileLayout.isTouchPlatform) {
        _unbindPreview.add(PreviewActions.bindBrowser(_openLink));
        _unbindPreview.add(
          PreviewActions.bindTabs(
            (chat, action, target) =>
                _canControl(chat) ? _handleTabs(chat, action, target) : null,
          ),
        );
        // The model hears which tabs are open in the chat it answers
        // (CHAT-297), only while this window can drive them.
        _unbindPreview.add(
          PreviewActions.bindTabSummary(
            (chat) =>
                _canControl(chat) ? _sessions.lookup(chat)?.summary() : null,
          ),
        );
      }
      ArtifactStorageService.activeArtifactNotifier.addListener(
        _onArtifactChanged,
      );

      // When the user explicitly requests to open an artifact (inline chat
      // card or media manager tap), yield the side panel slot to the
      // artifact panel — otherwise an open media/projects panel would hide
      // it because `_activePanel` wins over `hasArtifact` in `effectivePanel`.
      ArtifactStorageService.openRequestNotifier.addListener(
        _onArtifactOpenRequested,
      );
    }
    // Defer non-critical startup work to keep first interactions responsive.
    unawaited(
      Future<void>.delayed(const Duration(seconds: 8), () async {
        if (!mounted) return;
        try {
          await DeveloperOptionsService.initialize();
          await DeveloperOptionsService.syncFromSupabase(forceRefresh: false);
        } catch (error) {
          if (kDebugMode) {
            debugPrint(
              '⚠️ [RootDesktop] Deferred dev options init failed: $error',
            );
          }
        }
      }),
    );
    if (kFeatureArtifacts) {
      unawaited(
        Future<void>.delayed(const Duration(seconds: 2), () async {
          if (!mounted) return;
          try {
            await ArtifactStorageService.setActiveChat(
              _selectedChatId,
              forceRefresh: false,
            );
          } catch (error) {
            if (kDebugMode) {
              debugPrint(
                '⚠️ [RootDesktop] Deferred artifact activation failed: $error',
              );
            }
          }
        }),
      );
    }
  }

  @override
  void didUpdateWidget(RootWrapperDesktop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sidebarState != widget.sidebarState) {
      oldWidget.sidebarState?.removeListener(_onSharedSidebarChanged);
      widget.sidebarState?.addListener(_onSharedSidebarChanged);
    }
  }

  @override
  void dispose() {
    for (final unbind in _unbindPreview) {
      unbind();
    }
    _sessions.clear();
    widget.sidebarState?.removeListener(_onSharedSidebarChanged);
    WorkspacesSetting.instance.removeListener(_onWorkspacesSettingChanged);
    if (kFeatureSystemTray) {
      TrayActionBus.instance.newChatRequested.removeListener(_onTrayNewChat);
      TrayActionBus.instance.chatOpenRequested.removeListener(_onTrayOpenChat);
      TrayActionBus.instance.settingsRequested.removeListener(_onTraySettings);
    }
    if (kFeatureArtifacts) {
      ArtifactStorageService.activeArtifactNotifier.removeListener(
        _onArtifactChanged,
      );
      ArtifactStorageService.openRequestNotifier.removeListener(
        _onArtifactOpenRequested,
      );
    }
    super.dispose();
  }

  void _onArtifactChanged() {
    final doc = ArtifactStorageService.activeArtifactNotifier.value;
    if (!mounted || doc == null || doc.chatId != _selectedChatId) return;
    // Loading an existing chat must never create a new tab by itself.
    _sessions.lookup(doc.chatId)?.refresh(doc);
  }

  void _onArtifactOpenRequested() {
    if (!mounted) return;
    final doc = ArtifactStorageService.activeArtifactNotifier.value;
    if (doc == null ||
        doc.chatId != _selectedChatId ||
        (ArtifactStorageService.pendingInitialOpen.value?.artifactId ??
                doc.id) !=
            doc.id) {
      return;
    }
    _activePanel = null;
    _tabs.document(doc);
  }

  void _closeArtifactPanel() {
    final tabs = _tabs;
    final current = tabs.selected;
    if (current != null) tabs.close(current.id);
  }

  // Jump to the chat that produced the currently shown artifact. We close
  // any side panel (media/workspaces) so the chat area becomes visible, and
  // also exit any active workspace scope so the chat lands in its real home.
  void _openSourceChatForArtifact(ArtifactDocument doc) {
    final chatId = doc.chatId;
    if (ChatStorageService.isLoadingChat) return;
    setState(() {
      _tabs.cancelPending();
      _activePanel = null;
      _activeProjectId = null;
      ChatStorageService.selectedChatId = chatId;
      _sessions.forChat(chatId).document(doc);
    });
    if (kFeatureArtifacts) {
      unawaited(
        ArtifactStorageService.setActiveChat(chatId, forceRefresh: false),
      );
    }
  }

  void _openSettingsPage() {
    if (_isSidebarExpanded) _toggleSidebar();
    // Desktop shows settings as a modal popup over the chat UI (left rail +
    // content pane) instead of a full-screen route. See desktop_settings_modal.
    unawaited(showDesktopSettingsModal(context, config: widget.config));
  }

  void _openWorkspacesPage() {
    setState(() {
      if (_activePanel == 'workspaces') {
        _activePanel = null;
      } else {
        _activePanel = 'workspaces';
      }
    });
  }

  void _openWorkspace(String workspaceId) {
    // Open the workspace edit/settings page first; from there the user
    // can launch a new chat via the FAB. Previous behaviour skipped the
    // detail view and jumped straight into a fresh chat.
    setState(() {
      _activePanel = null; // Close workspace list/panel
    });
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WorkspaceDetailPage(
          workspaceId: workspaceId,
          onStartNewChat: (id) {
            Navigator.of(context).pop();
            _startWorkspaceChat(id ?? workspaceId);
          },
        ),
      ),
    );
  }

  void _startWorkspaceChat(String workspaceId) {
    setState(() {
      _tabs.cancelPending();
      _sessions.forget('');
      _activeProjectId = workspaceId;
      _activePanel = null;
      _chatUIKey.currentState?.newChat();
    });
    if (kFeatureArtifacts) {
      unawaited(ArtifactStorageService.setActiveChat(null, forceRefresh: true));
    }
  }

  void _exitProject() {
    setState(() {
      _activeProjectId = null;
    });
  }

  // The media library opens as its own floating panel over the app, not as a
  // third column: a wall of thumbnails in a 320 px slot was never a library,
  // and it took its width off the chat for as long as it stayed open.
  void _openMediaPage() {
    unawaited(
      showDesktopMediaModal(context, onOpenSource: _openSourceChatForArtifact),
    );
  }

  void _handleChatSelected(String? chatId) {
    // CRITICAL: Block rapid chat switching while another chat is loading
    // This is a second line of defense (sidebar also checks this)
    if (ChatStorageService.isLoadingChat) {
      if (kDebugMode) {
        debugPrint('');
      }
      if (kDebugMode) {
        debugPrint(
          '┌─────────────────────────────────────────────────────────────',
        );
      }
      if (kDebugMode) {
        debugPrint('│ 🚫 [ROOT-DESKTOP] BLOCKED - Chat is still loading');
      }
      if (kDebugMode) {
        debugPrint('│ 🚫 [ROOT-DESKTOP] Ignoring selection: $chatId');
      }
      if (kDebugMode) {
        debugPrint(
          '└─────────────────────────────────────────────────────────────',
        );
      }
      return;
    }
    if (kDebugMode) {
      debugPrint('');
    }
    if (kDebugMode) {
      debugPrint(
        '┌─────────────────────────────────────────────────────────────',
      );
    }
    if (kDebugMode) {
      debugPrint('│ 📥 [ROOT-DESKTOP] _handleChatSelected called');
    }
    if (kDebugMode) {
      debugPrint('│ 📥 [ROOT-DESKTOP] New chatId: $chatId');
    }
    if (kDebugMode) {
      debugPrint(
        '│ 📥 [ROOT-DESKTOP] Old selectedChatId: ${ChatStorageService.selectedChatId}',
      );
    }
    if (kDebugMode) {
      debugPrint('│ 📥 [ROOT-DESKTOP] Calling setState() to rebuild...');
    }
    if (kDebugMode) {
      debugPrint(
        '└─────────────────────────────────────────────────────────────',
      );
    }
    setState(() {
      if (_selectedChatId != chatId) _tabs.cancelPending();
      ChatStorageService.selectedChatId = chatId;
      // Close workspaces full-page view when a chat is selected
      if (_activePanel == 'workspaces') {
        _activePanel = null;
      }
    });
    if (kFeatureArtifacts) {
      unawaited(
        ArtifactStorageService.setActiveChat(chatId, forceRefresh: false),
      );
    }
    // On desktop, the sidebar typically remains open after selecting a chat.
    // if (_isSidebarExpanded) _toggleSidebar();
  }

  void _searchChats() {
    if (_isSidebarExpanded) {
      _sidebarKey.currentState?.focusSearch();
      return;
    }
    // SidebarFrame mounts its panel lazily on the first open.
    _toggleSidebar();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isSidebarExpanded && previewInFront(context)) {
        _sidebarKey.currentState?.focusSearch();
      }
    });
  }

  void _toggleSidebar() {
    // An offstage search field can still accept text after Ctrl+B.
    if (_isSidebarExpanded &&
        _sidebarKey.currentState?.searchFocus.hasFocus == true) {
      _chatUIKey.currentState?.composerFocusNode.requestFocus();
    }
    // Allow opening sidebar even while streaming - streams continue in background
    final DesktopSidebarState? shared = widget.sidebarState;
    if (shared != null) {
      // The listener rebuilds this wrapper and the Agents half.
      shared.toggle();
      return;
    }
    setState(() => _ownSidebarExpanded = !_ownSidebarExpanded);
  }

  void _copyDebugChat() {
    final state = _chatUIKey.currentState;
    final messages = state?.debugMessages;
    if (messages == null || messages.isEmpty) {
      AppNotifications.show(context, 'No messages to copy');
      return;
    }
    final text = DebugChatFormatter.format(
      messages,
      context: chatDebugContext(state, platform: 'desktop'),
    );
    Clipboard.setData(ClipboardData(text: text));
    AppNotifications.show(
      context,
      'Copied ${messages.length} messages (debug, images redacted)',
      duration: Duration(seconds: 2),
    );
  }

  // Mini-rail icons. Visible only when the sidebar is folded.
  //
  // Each one is the SAME tonal tile the matching navigation card carries,
  // at the SAME position: `sbNavRowTop` gives both the row, and the tile's
  // left edge is the card's own. Folding the panel therefore takes the card
  // and the label away and leaves the icon exactly where it was — nothing
  // the reader is aiming at moves.
  List<Widget> _buildMiniRail(AppLocalizations l) {
    final List<Widget> items = [];
    int rowIndex = 0;
    Widget railIcon({
      required IconData icon,
      required String tooltip,
      required VoidCallback onPressed,
    }) {
      final double top = sbNavRowTop(rowIndex) + kSbNavIconTop;
      rowIndex++;
      return Positioned(
        top: top,
        left: kSbNavIconLeft,
        child: _railTile(icon: icon, tooltip: tooltip, onPressed: onPressed),
      );
    }

    items.add(
      railIcon(
        icon: Icons.edit_square,
        tooltip: AppShortcuts.tooltip(l.newChat, AppShortcuts.newChat),
        onPressed: _handleNewChatFromSidebar,
      ),
    );
    if (workspacesEnabled) {
      items.add(
        railIcon(
          icon: Icons.folder_rounded,
          tooltip: l.workspaces,
          onPressed: _openWorkspacesPage,
        ),
      );
    }
    if (kFeatureMediaManager) {
      items.add(
        railIcon(
          icon: Icons.image_rounded,
          tooltip: l.media,
          onPressed: _openMediaPage,
        ),
      );
    }
    final VoidCallback? addComputer = widget.onAddComputer;
    if (addComputer != null) {
      items.add(
        railIcon(
          icon: Icons.computer,
          tooltip: kSidebarAddComputerLabel,
          onPressed: addComputer,
        ),
      );
    }
    return items;
  }

  /// One icon of the left column: the glyph in its tile, round ink.
  Widget _railTile({
    Key? key,
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      key: key,
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SbNavIcon(icon: icon, size: kSbNavIconTile),
        ),
      ),
    );
  }

  /// The sidebar's one settings gear. Folded, it stands at the foot of the
  /// rail, on the column of the icons above it. Open, it sits at the right
  /// end of the account line, in the place [SidebarDesktop] keeps free for
  /// it. In between it flies along the bottom with [progress], the
  /// value the panel fades with, so the two always move together.
  Widget _sidebarSettingsGear(
    AppLocalizations l,
    double panelWidth,
    Animation<double> progress,
  ) {
    const double railCentre = kSbNavIconCentre;
    final double openCentre = panelWidth - kSbFooterSettingsCentreFromRight;
    final Widget gear = _railTile(
      key: kSbRailSettingsKey,
      icon: Icons.settings_rounded,
      tooltip: l.settings,
      onPressed: _openSettingsPage,
    );
    return AnimatedBuilder(
      animation: progress,
      child: gear,
      builder: (context, child) {
        final double t = progress.value;
        final double centre = railCentre + (openCentre - railCentre) * t;
        return Positioned(
          left: centre - kSbNavIconTile / 2,
          bottom: kSbFooterSettingsCentreFromBottom - kSbNavIconTile / 2,
          child: child ?? gear,
        );
      },
    );
  }

  // Fired from the desktop system tray "New Chat" menu item. Reuses the exact
  // sidebar path so a tray-started chat behaves identically to a sidebar one.
  void _onTrayNewChat() {
    if (!mounted) return;
    _handleNewChatFromSidebar();
  }

  // Fired from a tray "recent chat" item. Same path as a sidebar tap, after
  // closing any full-page panel and workspace scope that would hide the chat.
  void _onTrayOpenChat() {
    if (!mounted) return;
    final String? chatId = TrayActionBus.instance.requestedChatId;
    if (chatId == null || ChatStorageService.isLoadingChat) return;
    if (_activePanel != null || _activeProjectId != null) {
      setState(() {
        _activePanel = null;
        _activeProjectId = null;
      });
    }
    _handleChatSelected(chatId);
  }

  // Fired from the tray "Settings" item.
  void _onTraySettings() {
    if (!mounted) return;
    _openSettingsPage();
  }

  void _handleNewChatFromSidebar() {
    if (ChatStorageService.isLoadingChat) {
      if (kDebugMode) {
        debugPrint('🚫 [ROOT-DESKTOP] BLOCKED newChat - Chat is still loading');
      }
      return;
    }
    // Close any right-side panel (workspaces/media) AND drop the workspace
    // scope before creating the new chat — otherwise the new chat is
    // hidden behind a full-page panel and the user has to back out manually.
    setState(() {
      _activePanel = null;
      _activeProjectId = null;
    });
    _tabs.cancelPending();
    _sessions.forget('');
    _chatUIKey.currentState?.newChat();
    if (kFeatureArtifacts) {
      unawaited(ArtifactStorageService.setActiveChat(null, forceRefresh: true));
    }
    if (_isSidebarExpanded) _toggleSidebar();
  }

  Future<void> _handleChatDeleted(String deletedChatId) async {
    _sessions.forget(deletedChatId);
    // deleteChat() clears selectedChatId when the active chat is deleted.
    // If selectedChatId is null here, reset the chat UI to a fresh state.
    final shouldStartFresh = _selectedChatId == null;
    if (shouldStartFresh) {
      _activeProjectId = null;
      _chatUIKey.currentState?.newChat();
      if (kFeatureArtifacts) {
        unawaited(
          ArtifactStorageService.setActiveChat(null, forceRefresh: true),
        );
      }
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // sizeOf, not of(): `of` also subscribes to the keyboard insets, so on a
    // tablet the whole window rebuilt on every frame of the keyboard.
    final double screenWidth = MediaQuery.sizeOf(context).width;
    final Color iconFg = Theme.of(context).resolvedIconColor;
    final l = AppLocalizations.of(context)!;

    final bool isCompactMode = screenWidth < kCompactModeBreakpoint;

    final double sidebarVisibleWidth = isCompactMode
        ? screenWidth * 0.85
        : kDesktopSidebarWidth;
    final double effectiveSidebarWidth = math.min(
      screenWidth,
      sidebarVisibleWidth,
    );

    // The header slot (the Chat | Agents switch) belongs to a new chat only.
    // An open chat gets chuk_chat's plain layout: no switch, no inset.
    // With the switch at the foot of the open sidebar, the top stays empty.
    final Widget? headerCenter =
        _selectedChatId == null &&
            !(_isSidebarExpanded && widget.sidebarFooter != null)
        ? widget.headerCenter
        : null;

    final bool isWorkspacesFullPage = _activePanel == 'workspaces';
    final bool showContent =
        (!isCompactMode || !_isSidebarExpanded) && !isWorkspacesFullPage;
    // Right panel width for Projects/Media/Artifacts.
    // Minimum chat width of 300px required to show panel
    const double minChatWidth = 300.0;
    const double minPanelWidth = 320.0;
    final double sidebarWidth = _isSidebarExpanded ? effectiveSidebarWidth : 0;
    final double availableForPanel = screenWidth - sidebarWidth - minChatWidth;
    final chatId = _selectedChatId ?? '';
    final tabs = _tabs;
    final bool hasArtifact = kFeatureArtifacts && tabs.selected != null;
    // Artifacts use user-dragged width (default 50%); other panels cap at 400px.
    final double contentWidth = screenWidth - sidebarWidth;
    // The default width does not follow the sidebar: half of the room next
    // to the OPEN sidebar, folded or not. Opening or folding the sidebar
    // then moves the chat, not the docked panel (CHAT-274); only the clamp
    // below narrows it when the window has no room for both.
    final double dockedRoom = isCompactMode
        ? contentWidth
        : screenWidth - effectiveSidebarWidth;
    final double defaultArtifactWidth = (dockedRoom * 0.5).clamp(
      minPanelWidth,
      math.max(minPanelWidth, contentWidth - minChatWidth),
    );
    final double maxPanelWidth = hasArtifact
        ? (_userArtifactPanelWidth ?? defaultArtifactWidth).clamp(
            minPanelWidth,
            math.max(minPanelWidth, contentWidth - minChatWidth),
          )
        : 400.0;
    final double panelWidth = availableForPanel >= minPanelWidth
        ? math.min(maxPanelWidth, availableForPanel)
        : 0;
    // The workspace list is full-page and the media library is a modal, so
    // the side slot only ever carries an artifact.
    final String? effectivePanel = hasArtifact ? 'artifact' : null;
    final bool showPanel =
        showContent &&
        effectivePanel != null &&
        !isCompactMode &&
        panelWidth > 0;

    // The folded rail's icons sit over the chat's left edge unless an
    // artifact panel pushed the chat 48 px right of them.
    final List<Widget> miniRail = _isSidebarExpanded
        ? const <Widget>[]
        : _buildMiniRail(l);
    final bool railOverChat =
        !_isSidebarExpanded && !(showPanel && effectivePanel == 'artifact');
    final Widget chatArea = ChukChatUIDesktop(
      key: _chatUIKey,
      onToggleSidebar: _toggleSidebar,
      selectedChatId: _selectedChatId,
      onChatIdChanged: (newId) {
        // Update the global state when chat UI creates/changes a chat
        // Use setState to ensure parent rebuilds with new ID
        setState(() {
          // A first send gives an unsaved conversation its permanent id.
          if (chatId.isEmpty && newId != null) {
            _sessions.assignFirstChat(newId);
          } else if (chatId != newId) {
            tabs.cancelPending();
          }
          ChatStorageService.selectedChatId = newId;
        });
        if (kFeatureArtifacts) {
          unawaited(
            ArtifactStorageService.setActiveChat(newId, forceRefresh: false),
          );
        }
      },
      isSidebarExpanded: _isSidebarExpanded,
      isCompactMode: isCompactMode,
      // "More models" in the composer opens the redesigned settings modal on
      // the model section, not the standalone old page.
      onOpenModelSettings: () => showDesktopSettingsModal(
        context,
        config: widget.config,
        initialSectionId: 'model',
      ),
      showReasoningTokens: widget.config.showReasoningTokens,
      showModelInfo: widget.config.showModelInfo,
      showTps: widget.config.showTps,
      workspaceId: _activeProjectId,
      onExitProject: _exitProject,
      // Image generation settings
      imageGenEnabled: widget.config.imageGenEnabled,
      imageGenDefaultSize: widget.config.imageGenDefaultSize,
      imageGenCustomWidth: widget.config.imageGenCustomWidth,
      imageGenCustomHeight: widget.config.imageGenCustomHeight,
      imageGenUseCustomSize: widget.config.imageGenUseCustomSize,
      includeRecentImagesInHistory: widget.config.includeRecentImagesInHistory,
      includeAllImagesInHistory: widget.config.includeAllImagesInHistory,
      includeReasoningInHistory: widget.config.includeReasoningInHistory,
      includeToolResultsInHistory: widget.config.includeToolResultsInHistory,
      toolCallingEnabled: widget.config.toolCallingEnabled,
      toolDiscoveryMode: widget.config.toolDiscoveryMode,
      showToolCalls: widget.config.showToolCalls,
      autoSendVoiceTranscription: widget.config.autoSendVoiceTranscription,
      // With a header slot (the Agents build's Chat | Agents switch) the
      // first message starts below the slot's line instead of under the
      // switch, as the Agents half's thread starts below its header row.
      // Without one, chuk_chat's layout is unchanged.
      topInset: headerCenter == null ? 0 : _kHeaderCenterBottom,
      // The folded sidebar's icons and gear stand over the chat's left edge,
      // in the column of the message rail.
      railColumnTop: railOverChat ? _miniRailBottom(miniRail.length) : 0,
      railColumnBottom: railOverChat ? _kRailGearTopFromBottom : 0,
    );

    // Debug: Log panel state when active
    if (effectivePanel != null) {
      if (kDebugMode) {
        debugPrint(
          '📐 Panel: type=$effectivePanel, screen=$screenWidth, sidebar=$sidebarWidth, available=$availableForPanel, panelWidth=$panelWidth, showPanel=$showPanel',
        );
      }
    }

    // Reserve 48px for collapsed sidebar icons when artifact panel is open,
    // so chat content doesn't slide under the hamburger.
    final double collapsedLeft = showPanel && effectivePanel == 'artifact'
        ? 48
        : 0;

    final Widget window = Scaffold(
      // The open and the close are the shared SidebarFrame's: the panel
      // fades at its full width, the chat glides with it, the gear flies.
      body: SidebarFrame(
        conversation: (chatId, isWorkspacesFullPage),
        expanded: _isSidebarExpanded,
        panelWidth: effectiveSidebarWidth,
        // Always keep chatArea in the tree to avoid GlobalKey
        // removal/insertion conflicts.  Hide via Offstage when the
        // sidebar covers the full screen in compact mode or assistants
        // is showing full-page.
        content: Offstage(
          offstage: !showContent,
          child: _canPreview
              ? WebPreviewScope.tabs(
                  tabs: tabs,
                  chatId: chatId,
                  openBrowser: _unbindPreview.isEmpty
                      ? null
                      : () => tabs.site(),
                  child: chatArea,
                )
              : chatArea,
        ),
        collapsedInset: collapsedLeft,
        expandedInset: isCompactMode ? collapsedLeft : effectiveSidebarWidth,
        contentRight: showPanel ? panelWidth : 0,
        panel: SidebarDesktop(
          key: _sidebarKey,
          onChatSelected: _handleChatSelected,
          onSettingsTapped: _openSettingsPage,
          onWorkspacesTapped: _openWorkspacesPage,
          onMediaTapped: _openMediaPage,
          onNewChatTapped: _handleNewChatFromSidebar,
          onChatDeleted: _handleChatDeleted,
          selectedChatId: _selectedChatId,
          isCompactMode: isCompactMode,
          showWorkspacesButton: !isCompactMode || _isSidebarExpanded,
          onAddComputerTapped: widget.onAddComputer,
          // The gear is drawn above the panel, so it can fly.
          showSettingsGear: false,
          footer: widget.sidebarFooter,
        ),
        behindPanel: (BuildContext context, Animation<double> _) => <Widget>[
          // Full-page workspaces view (replaces chat area)
          if (isWorkspacesFullPage)
            Positioned.fill(
              left: _isSidebarExpanded
                  ? effectiveSidebarWidth
                  : 48, // Leave space for collapsed sidebar buttons
              child: WorkspacesPage(
                onOpenWorkspace: (workspaceId) {
                  _openWorkspace(workspaceId);
                },
              ),
            ),

          // Right Panel (Projects/Media/Artifact)
          if (showPanel)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: panelWidth,
              child: Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  border: Border(
                    left: BorderSide(color: iconFg.withValues(alpha: 0.2)),
                  ),
                ),
                // Artifacts are the only side panel left: the media
                // library and the workspace list each open as their own
                // screen now, so nothing else competes for this slot.
                child: PreviewDeck(
                  key: ObjectKey(tabs),
                  tabs: tabs,
                  chatId: chatId,
                  onNew: _unbindPreview.isEmpty ? null : () => tabs.site(),
                ),
              ),
            ),

          // Draggable divider — only for artifact panel (user can resize).
          if (showPanel && effectivePanel == 'artifact')
            Positioned(
              right: panelWidth - 3,
              top: 0,
              bottom: 0,
              width: 6,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragUpdate: (details) {
                    setState(() {
                      final newW =
                          (_userArtifactPanelWidth ?? panelWidth) -
                          details.delta.dx;
                      _userArtifactPanelWidth = newW.clamp(
                        minPanelWidth,
                        math.max(minPanelWidth, contentWidth - minChatWidth),
                      );
                    });
                  },
                  child: Center(
                    child: Container(
                      width: 1,
                      color: iconFg.withValues(alpha: 0.15),
                    ),
                  ),
                ),
              ),
            ),
        ],
        // The sidebar panel itself (lazy-mounted on the first open) sits
        // between these two lists.
        abovePanel: (BuildContext context, Animation<double> progress) =>
            <Widget>[
              // Hamburger menu — stays anchored at the top-left, never moves.
              // Uses an IconButton sized 48×40 so its elliptical splash matches
              // the mini-rail icons below (which are also 48-wide IconButtons
              // sized to kButtonVisualHeight). Without the 48×40 box the
              // splash would render as a perfect circle instead of the egg-
              // shaped ellipse the rail icons have, and the two wouldn't
              // match visually when the sidebar is collapsed.
              Positioned(
                top:
                    kTopInitialSpacing +
                    (kMenuButtonHeight - kButtonVisualHeight) / 2,
                // Centred on the same line as the icons below it, not inset from
                // the panel edge: its box is wider than theirs.
                left: kSbNavIconCentre - kMenuButtonHeight / 2,
                child: KeyedSubtree(
                  key: TourKeyRegistry.instance.anchorFor(TourSlots.menuButton),
                  child: SizedBox(
                    width: kMenuButtonHeight,
                    height: kButtonVisualHeight,
                    child: IconButton(
                      tooltip: AppShortcuts.tooltip(
                        AppShortcuts.describe(AppShortcuts.toggleSidebar, l),
                        AppShortcuts.toggleSidebar,
                      ),
                      icon: AppIcon(
                        Icons.menu_rounded,
                        color: iconFg,
                        size: 24,
                      ),
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.standard,
                      constraints: const BoxConstraints.tightFor(
                        width: kMenuButtonHeight,
                        height: kButtonVisualHeight,
                      ),
                      onPressed: _toggleSidebar,
                    ),
                  ),
                ),
              ),

              // Mini rail — visible only when sidebar is collapsed. Each icon's
              // visual centre lines up *exactly* with the matching SbRailRow in
              // the expanded sidebar: brand row is kMenuButtonHeight (48) tall,
              // then nav rows are kButtonVisualHeight (40) tall. Search is NOT
              // in the mini-rail — only New chat, Workspaces, Media.
              ...miniRail,
              _sidebarSettingsGear(l, effectiveSidebarWidth, progress),

              // Copy full chat button (top-right of chat area)
              if (showContent && _activeProjectId == null)
                // A chrome chip like the Agents header, centred on the line of
                // the chrome buttons (48 px press on a 40 px line).
                Positioned(
                  top:
                      kTopInitialSpacing +
                      (kButtonVisualHeight - kMinInteractiveDimension) / 2,
                  right: (showPanel ? panelWidth : 0) + 12,
                  child: ChromeChip(
                    icon: Icons.copy_all_rounded,
                    tooltip: 'Copy full chat',
                    semanticsId: 'desktop_copy_full_chat',
                    onTap: _copyDebugChat,
                  ),
                ),

              // The optional header slot: a 48 px band centred on the line of
              // the chrome buttons, across the whole window. Its free part starts
              // right of the menu button (or of the open sidebar) and ends left
              // of the copy button, the workspace panel and the side panel.
              if (headerCenter != null &&
                  (!isCompactMode || !_isSidebarExpanded))
                Positioned(
                  key: const ValueKey<String>('root-desktop-header-center'),
                  top:
                      kTopInitialSpacing +
                      (kButtonVisualHeight - kMinInteractiveDimension) / 2,
                  left: 0,
                  right: 0,
                  height: kMinInteractiveDimension,
                  child: TopCentreSlot(
                    left:
                        math.max(
                          _isSidebarExpanded ? effectiveSidebarWidth : 0,
                          kSbNavIconCentre + kMenuButtonHeight / 2,
                        ) +
                        8,
                    right:
                        (showPanel ? panelWidth : 0) +
                        (_activeProjectId != null
                            ? _kWorkspacePanelReserve
                            : _kCopyButtonReserve),
                    child: headerCenter,
                  ),
                ),
            ],
      ),
    );
    return DesktopChatShortcuts(
      onNewChat: _handleNewChatFromSidebar,
      onSearch: _searchChats,
      onToggleSidebar: _toggleSidebar,
      onUndoCompletion: () =>
          _sidebarKey.currentState?.undoChatCompletion() ?? false,
      child: _tabletBack(showPanel: showPanel, child: window),
    );
  }

  /// A tablet (the wide layout on a touch device) has a system back:
  /// it closes the artifact panel first, then the open sidebar, and only
  /// then leaves the app. Behind the other half of the Agents build
  /// (`KeptTabs` turns its tickers off) it does nothing. A desktop OS keeps
  /// its behaviour: [child] as it is.
  Widget _tabletBack({required bool showPanel, required Widget child}) {
    if (!MobileLayout.isTouchPlatform) return child;
    final bool inFront = TickerMode.valuesOf(context).enabled;
    final bool open = showPanel || _isSidebarExpanded;
    return PopScope(
      canPop: !inFront || !open,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (didPop || !inFront) return;
        if (showPanel) {
          _closeArtifactPanel();
        } else if (_isSidebarExpanded) {
          _toggleSidebar();
        }
      },
      child: child,
    );
  }
}
