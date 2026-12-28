// Shared state and behavior for the desktop and mobile sidebars.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/app/bootstrap/tour_key_registry.dart';
import 'package:chuk_chat/features/payments/widgets/credit_display.dart';
import 'package:chuk_chat/app/shell/update_banner.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/core/network/network_status_service.dart';
import 'package:chuk_chat/features/authentication/services/profile_service.dart';
import 'package:chuk_chat/features/chat/streaming/streaming_manager.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/app/bootstrap/update_check_service.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_chrome.dart';
import 'package:chuk_chat/features/voice/voice_call_summary.dart'
    show voiceCallPreview;
import 'package:chuk_chat/features/settings/services/workspaces_setting.dart';
import 'package:chuk_chat/features/office/office_config.dart';
import 'package:chuk_chat/features/office/screens/office_screen.dart';

const int kSidebarPageSize = 40;

Widget sidebarActionIcon(
  IconData icon, {
  required Color color,
  required double size,
}) => icon == Icons.check_rounded
    ? HugeIcon(HugeIcons.tickBold, size: size, color: color)
    : AppIcon(icon, size: size, color: color);

final RegExp _kTitlePrefix = RegExp(r'^\s*title\s*:\s*', caseSensitive: false);
final RegExp _kHeadingPrefix = RegExp(r'^\s*#+\s*');
final RegExp _kWhitespaceRun = RegExp(r'\s+');
final List<RegExp> _kTitleWrappers = <RegExp>[
  RegExp(r'^\*\*(.+)\*\*$', dotAll: true),
  RegExp(r'^__(.+)__$', dotAll: true),
  RegExp(r'^\*(.+)\*$', dotAll: true),
  RegExp(r'^_(.+)_$', dotAll: true),
  RegExp(r'^`(.+)`$', dotAll: true),
];

/// Results of [normalizeSidebarTitle], by raw title. The sidebar and the
/// phone's swipe strip ask for every chat's title on each rebuild; the
/// regular expressions made that the biggest cost of a chat switch on a
/// phone with many chats.
final Map<String, String> _normalizedTitles = <String, String>{};
const int _kNormalizedTitlesMax = 4096;

/// Strips generated Markdown decoration from a chat title before display.
String normalizeSidebarTitle(String title) {
  final String? hit = _normalizedTitles[title];
  if (hit != null) return hit;
  if (_normalizedTitles.length >= _kNormalizedTitlesMax) {
    _normalizedTitles.clear();
  }
  return _normalizedTitles[title] = _normalizeSidebarTitle(title);
}

String _normalizeSidebarTitle(String title) {
  var normalized = title.trim();
  normalized = normalized.replaceFirst(_kTitlePrefix, '');
  normalized = normalized.replaceFirst(_kHeadingPrefix, '');

  var changed = true;
  while (changed) {
    changed = false;
    for (final pattern in _kTitleWrappers) {
      final match = pattern.firstMatch(normalized);
      if (match == null) continue;
      final inner = match.group(1)?.trim() ?? '';
      if (inner.isEmpty) continue;
      normalized = inner;
      changed = true;
    }
  }

  return normalized.replaceAll(_kWhitespaceRun, ' ').trim();
}

String deriveSidebarChatTitle(StoredChat chat) {
  final rawTitle =
      chat.customName ?? voiceCallPreview(chat.title ?? chat.previewText);
  final normalized = normalizeSidebarTitle(rawTitle);
  return normalized.isEmpty ? 'New chat' : normalized;
}

/// What one row of a chat list shows, as a value that compares by content:
/// the title, the pin, the lock, the working flag and the minute of the date
/// line. A stream checkpoint changes none of them after its first save, so a
/// list keyed on these rows does not rebuild for it (CHAT-247).
Object sidebarRowKey(StoredChat chat) => (
  chat.id,
  chat.isLocked ? null : deriveSidebarChatTitle(chat),
  chat.isStarred,
  chat.isLocked,
  (chat.updatedAt ?? chat.createdAt).millisecondsSinceEpoch ~/ 60000,
  StreamingManager().isStreaming(chat.id),
);

/// [sidebarRowKey] of every chat in order, after the current day: the time
/// groups ("Today", "This week") move at midnight without any chat changing.
List<Object> sidebarListKey(List<StoredChat> chats) {
  final DateTime now = DateTime.now();
  return <Object>[
    (now.year, now.month, now.day),
    for (final StoredChat chat in chats) sidebarRowKey(chat),
  ];
}

String sidebarDisplayName(ProfileRecord? profile) {
  if (profile == null) return 'Account';
  if (profile.displayName.trim().isNotEmpty) {
    return profile.displayName.trim();
  }
  if (profile.email.trim().isNotEmpty) return profile.email.trim();
  return 'Account';
}

/// The Agents build's install entry: its label and its key. English, as the
/// rest of the Agents UI is.
const String kSidebarAddComputerLabel = 'Add your computer';
const ValueKey<String> kSidebarAddComputerKey = ValueKey<String>(
  'sidebar-add-computer',
);

/// The Chuk Office entry of both sidebars.
const ValueKey<String> kSidebarOfficeKey = ValueKey<String>('sidebar-office');

/// The destinations shared by both sidebars, with a platform-owned search
/// entry because mobile morphs that card into a field while desktop does not.
///
/// New chat leads the block, on the row the collapsed rail puts its own
/// new-chat icon on: the panel folds and unfolds without the one command
/// people use most moving anywhere.
List<Widget> buildSidebarNavigationCards({
  required BuildContext context,
  required bool showWorkspaces,
  required VoidCallback onWorkspacesTapped,
  required VoidCallback onMediaTapped,
  required VoidCallback onNewChatTapped,
  required Widget searchEntry,

  /// The phone keeps its one new-chat action in the head bar, so the list
  /// there starts at Media. The desktop keeps the row because its collapsed
  /// rail is built from these same rows.
  bool showNewChat = true,
  Widget? newChatTrailing,

  /// The Agents build's "Add your computer" entry. Null, as in chuk_chat and
  /// on any device that already has a computer, draws no row.
  VoidCallback? onAddComputerTapped,

  /// The Chuk Office entry ("Dokumente", docs/OFFICE.md). A parameter only
  /// so tests can draw both states of the build flag.
  bool showOffice = kFeatureOffice,
}) {
  final l = AppLocalizations.of(context);
  return <Widget>[
    if (showNewChat)
      SbNavCard(
        icon: Icons.edit_square,
        label: l?.newChat ?? 'New chat',
        onTap: onNewChatTapped,
        trailing: newChatTrailing,
      ),
    if (workspacesEnabled && showWorkspaces)
      SbNavCard(
        icon: Icons.folder_rounded,
        label: l?.workspaces ?? 'Workspaces',
        onTap: onWorkspacesTapped,
      ),
    if (kFeatureMediaManager)
      SbNavCard(
        icon: Icons.image_rounded,
        label: l?.media ?? 'Media',
        onTap: onMediaTapped,
      ),
    if (showOffice)
      SbNavCard(
        key: kSidebarOfficeKey,
        icon: Icons.description_rounded,
        label: officeEntryLabel(context),
        onTap: () => unawaited(openOfficeScreen(context)),
      ),
    if (onAddComputerTapped != null)
      SbNavCard(
        key: kSidebarAddComputerKey,
        icon: Icons.computer,
        label: kSidebarAddComputerLabel,
        onTap: onAddComputerTapped,
      ),
    searchEntry,
  ];
}

/// Common state, mutations, and grouped-list construction for both sidebars.
///
/// The hosts retain only their platform-specific filtering, layout, chat tile,
/// and menu behavior.
mixin SidebarStateCommon<T extends StatefulWidget> on State<T> {
  final TextEditingController searchController = TextEditingController();
  final ScrollController scrollController = ScrollController();
  final FocusNode searchFocus = FocusNode();
  static const _doneGroup = 'completed-chats';
  static const _doneSearchGroup = 'completed-search-results';
  final Set<String> collapsedGroups = <String>{_doneGroup};
  bool _hasMoreChats = false;
  final List<String> _completionHistory = [];
  String? _completionNoticeId;

  String searchQuery = '';
  List<StoredChat> filteredRecentChats = <StoredChat>[];
  int displayLimit = kSidebarPageSize;
  ProfileRecord? profile;
  bool isOfflineMode = false;

  StreamSubscription<String?>? _chatUpdatesSubscription;
  Timer? _deleteNotificationTimer;

  /// [sidebarListKey] of the unfiltered list the sidebar shows now, or null
  /// while a search is on (or before the first fill). A change event whose
  /// key is the same changed only message text: no rebuild (CHAT-247).
  List<Object>? _shownListKey;
  String? _lastDeletedChatTitle;

  Future<void> Function(String chatId)? get onChatDeletedCallback;

  /// Desktop filters synchronously; mobile may hand this work to an isolate.
  Future<void> applyChatFilter();

  void initSidebarCommon() {
    ChatStorageService.completedChats.addListener(_onCompletionChanged);
    scrollController.addListener(onScrollForAutoLoad);
    isOfflineMode = !NetworkStatusService.isOnline;
    unawaited(loadSidebarProfile());
    _chatUpdatesSubscription = ChatStorageService.changes.listen((_) {
      if (!mounted) return;
      // A stream checkpoint saves the chat every 2 s with new text only.
      // Without a search nothing the list shows changed: skip the copy, the
      // sort and the rebuild. With a search the text can change the hits.
      final List<Object>? shown = _shownListKey;
      if (shown != null &&
          searchQuery.isEmpty &&
          listEquals(shown, sidebarListKey(ChatStorageService.savedChats))) {
        return;
      }
      // The filtered list holds immutable StoredChat snapshots. A rebuild
      // alone keeps rendering the old title after a single-chat rename.
      unawaited(applyChatFilter());
    });
    NetworkStatusService.isOnlineListenable.addListener(
      onSidebarNetworkStatusChanged,
    );
    unawaited(UpdateCheckService.checkForUpdate());
  }

  /// Called by the platform filter each time it fills [filteredRecentChats]:
  /// [unfiltered] is the list it came from, or null for a search result.
  void rememberShownList(List<StoredChat>? unfiltered) {
    if (unfiltered != null) collapsedGroups.remove(_doneSearchGroup);
    _shownListKey = unfiltered == null ? null : sidebarListKey(unfiltered);
  }

  void disposeSidebarCommon() {
    final chatUpdatesSubscription = _chatUpdatesSubscription;
    if (chatUpdatesSubscription != null) {
      unawaited(chatUpdatesSubscription.cancel());
    }
    _deleteNotificationTimer?.cancel();
    NetworkStatusService.isOnlineListenable.removeListener(
      onSidebarNetworkStatusChanged,
    );
    ChatStorageService.completedChats.removeListener(_onCompletionChanged);
    scrollController.removeListener(onScrollForAutoLoad);
    scrollController.dispose();
    searchController.dispose();
    searchFocus.dispose();
  }

  void handleSidebarWidgetUpdate({required bool selectedChatChanged}) {
    if (selectedChatChanged && mounted) setState(() {});
    if (ChatStorageService.savedChats.length != filteredRecentChats.length &&
        searchQuery.isEmpty) {
      unawaited(applyChatFilter());
    }
  }

  void onScrollForAutoLoad() {
    if (!scrollController.hasClients) return;
    final position = scrollController.position;
    if (position.pixels < position.maxScrollExtent - 240) return;

    if (!_hasMoreChats) return;
    setState(() => displayLimit += kSidebarPageSize);
  }

  void toggleSidebarGroup(String label) {
    setState(() {
      if (!collapsedGroups.remove(label)) collapsedGroups.add(label);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) onScrollForAutoLoad();
    });
  }

  void onSidebarNetworkStatusChanged() {
    if (!mounted) return;
    setState(() => isOfflineMode = !NetworkStatusService.isOnline);
  }

  Future<void> loadSidebarProfile() async {
    if (!SupabaseService.isInitialized) return;
    final userId = SupabaseService.auth.currentUser?.id;
    if (userId == null) return;

    try {
      final record = await const ProfileService().loadOrCreateProfile();
      if (!mounted || SupabaseService.auth.currentUser?.id != userId) return;
      setState(() => profile = record);
    } catch (_) {
      // The account row can use its fallback label when profile loading fails.
    }
  }

  void showSidebarNotification(
    ScaffoldMessengerState messenger,
    String message, {
    AppNotificationKind kind = AppNotificationKind.info,
  }) {
    if (!mounted) return;
    AppNotifications.showOn(messenger, message, kind: kind);
  }

  /// Shows a failed sidebar action: [what] did not happen, then why, in
  /// plain words. The raw error only goes to the debug log (CHAT-434).
  void showSidebarError(
    ScaffoldMessengerState messenger,
    Object error,
    String what, {
    StackTrace? stack,
    VoidCallback? onRetry,
  }) {
    logUserError(error, stack, what);
    if (!mounted) return;
    final AppLocalizations? l = AppLocalizations.of(context);
    final UserError classified = classifyError(error);
    final bool retry = onRetry != null && classified.canRetry;
    AppNotifications.showOn(
      messenger,
      '$what ${describeUserError(l, classified)}',
      kind: AppNotificationKind.error,
      duration: Duration(seconds: retry ? 7 : 5),
      actionLabel: retry ? (l?.errActionTryAgain ?? 'Try again') : null,
      onAction: retry ? onRetry : null,
    );
  }

  void _onCompletionChanged() {
    setState(() {});
  }

  String completionLabel(bool done) {
    final l = AppLocalizations.of(context);
    return done
        ? l?.restoreChat ?? 'Mark as active'
        : l?.markChatDone ?? 'Mark as done';
  }

  // The keyboard command outlives the short visual confirmation. Only
  // explicit checks in this sidebar belong to its undo history.
  bool undoChatCompletion() {
    while (_completionHistory.isNotEmpty) {
      final id = _completionHistory.removeLast();
      final chat = ChatStorageService.getChatById(id);
      if (chat == null || !ChatStorageService.completedChats.contains(id)) {
        continue;
      }
      unawaited(setSidebarChatDone(chat, false));
      return true;
    }
    return false;
  }

  Future<void> setSidebarChatDone(StoredChat chat, bool done) async {
    if (!mounted || ChatStorageService.getChatById(chat.id) == null) return;
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    _completionHistory.remove(chat.id);
    if (done) {
      _completionHistory.add(chat.id);
    } else if (_completionNoticeId == chat.id) {
      messenger.hideCurrentSnackBar();
    }
    try {
      await ChatStorageService.completedChats.setCompleted(chat.id, done);
    } catch (_) {
      if (mounted) {
        showSidebarNotification(
          messenger,
          l?.chatCompletionFailed ?? 'Could not save chat status.',
          kind: AppNotificationKind.error,
        );
      }
      return;
    }
    if (!mounted ||
        !done ||
        !ChatStorageService.completedChats.contains(chat.id)) {
      return;
    }
    if (_completionHistory.lastOrNull != chat.id) return;
    _completionNoticeId = chat.id;
    final notice = AppNotifications.showOn(
      messenger,
      l?.chatMarkedDone ?? 'Chat done',
      kind: AppNotificationKind.success,
      actionLabel: l?.undoChatCompletion ?? 'Undo',
      onAction: () => unawaited(setSidebarChatDone(chat, false)),
    );
    await notice.closed;
    if (_completionNoticeId == chat.id) _completionNoticeId = null;
  }

  Future<void> toggleSidebarChatStarred(StoredChat chat) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ChatStorageService.setChatStarred(chat.id, !chat.isStarred);
    } catch (error, stack) {
      showSidebarError(
        messenger,
        error,
        chat.isStarred
            ? 'The star was not removed.'
            : 'The chat was not starred.',
        stack: stack,
        onRetry: () => unawaited(toggleSidebarChatStarred(chat)),
      );
      return;
    }

    if (!mounted) return;
    await _refreshSidebarAfterMutation(messenger, 'Star update');
  }

  Future<void> renameSidebarChat(StoredChat chat) async {
    final controller = TextEditingController(
      text: deriveSidebarChatTitle(chat),
    );
    final messenger = ScaffoldMessenger.of(context);
    final newName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Rename chat'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Chat name',
            hintText: 'Enter new name',
          ),
          onSubmitted: (value) {
            Navigator.of(dialogContext).pop(value.trim());
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop(controller.text.trim());
            },
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (newName == null ||
        newName.isEmpty ||
        newName == deriveSidebarChatTitle(chat)) {
      return;
    }

    await _renameSidebarChatTo(chat, newName, messenger);
  }

  /// Renames [chat] to the name the user typed. On failure the retry
  /// button uses the same name, so the typed text is not lost.
  Future<void> _renameSidebarChatTo(
    StoredChat chat,
    String newName,
    ScaffoldMessengerState messenger,
  ) async {
    try {
      await ChatStorageService.renameChat(chat.id, newName);
    } catch (error, stack) {
      showSidebarError(
        messenger,
        error,
        'The chat was not renamed.',
        stack: stack,
        onRetry: () =>
            unawaited(_renameSidebarChatTo(chat, newName, messenger)),
      );
      return;
    }

    if (!mounted) return;
    await _refreshSidebarAfterMutation(messenger, 'Rename');
  }

  Future<void> confirmAndDeleteSidebarChat(StoredChat chat) async {
    final messenger = ScaffoldMessenger.of(context);
    final derivedTitle = deriveSidebarChatTitle(chat);
    final chatTitle = derivedTitle.length > 40
        ? '${derivedTitle.substring(0, 40)}...'
        : derivedTitle;
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete chat?'),
        content: Text(
          '"$chatTitle"\n\nThis will be removed forever. Once deleted, it cannot be recovered.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (shouldDelete != true) return;

    await _deleteSidebarChat(chat, chatTitle, messenger);
  }

  Future<void> _deleteSidebarChat(
    StoredChat chat,
    String chatTitle,
    ScaffoldMessengerState messenger,
  ) async {
    try {
      await ChatStorageService.deleteChat(chat.id);
    } catch (error, stack) {
      showSidebarError(
        messenger,
        error,
        'The chat was not deleted.',
        stack: stack,
        onRetry: () =>
            unawaited(_deleteSidebarChat(chat, chatTitle, messenger)),
      );
      return;
    }

    if (!mounted) return;
    try {
      await onChatDeletedCallback?.call(chat.id);
    } catch (error, stack) {
      logUserError(error, stack, 'sidebar delete refresh');
      showSidebarNotification(
        messenger,
        'The chat was deleted. The screen did not update; open another chat.',
        kind: AppNotificationKind.error,
      );
    }
    if (!mounted) return;
    _showDebouncedDeleteNotification(chatTitle);
  }

  Future<void> _refreshSidebarAfterMutation(
    ScaffoldMessengerState messenger,
    String action,
  ) async {
    try {
      await applyChatFilter();
    } catch (error, stack) {
      logUserError(error, stack, '$action list refresh');
      showSidebarNotification(
        messenger,
        'The change was saved. The chat list did not update yet.',
        kind: AppNotificationKind.error,
      );
    }
  }

  void _showDebouncedDeleteNotification(String chatTitle) {
    _lastDeletedChatTitle = chatTitle;
    _deleteNotificationTimer?.cancel();
    _deleteNotificationTimer = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      final String title = _lastDeletedChatTitle ?? chatTitle;
      _lastDeletedChatTitle = null;
      final displayTitle = title.length > 30
          ? '${title.substring(0, 30)}...'
          : title;
      showSidebarNotification(
        ScaffoldMessenger.of(context),
        '"$displayTitle" deleted',
      );
    });
  }

  void showLockedSidebarChatDialog({required Color accentColor}) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Row(
            children: [
              AppIcon(Icons.lock, color: accentColor, size: 20),
              const SizedBox(width: 8),
              const Text('Locked Chat'),
            ],
          ),
          content: const Text(
            'This chat is encrypted with a previous password and can\'t be '
            'opened with your current one. Go to Account Settings → Chat '
            'Recovery and enter your old password to unlock it.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(AppLocalizations.of(dialogContext)?.close ?? 'Close'),
            ),
          ],
        ),
      ),
    );
  }

  /// The desktop can insert a row above the account and reserve the gear
  /// slot for its floating animation. Phones use their safe-area insets.
  Widget buildSidebarFooter({
    required VoidCallback onSettings,
    required double bottomInset,
    double sideInset = kSbBlockInset,
    bool settingsSlot = false,
    Widget? extra,
  }) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const UpdateBanner(),
        if (extra != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              kSbBlockInset,
              6,
              kSbBlockInset,
              0,
            ),
            child: extra,
          ),
        KeyedSubtree(
          key: TourKeyRegistry.instance.anchorFor(TourSlots.settingsEntry),
          child: Padding(
            padding: EdgeInsets.fromLTRB(sideInset, 6, sideInset, bottomInset),
            child: SbAccountLine(
              name: sidebarDisplayName(profile),
              onTap: onSettings,
              onSettings: onSettings,
              settingsSlot: settingsSlot,
              balance: BalanceBadge(
                textStyle: TextStyle(
                  color: theme.colorScheme.primary,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
                placeholderStyle: TextStyle(
                  color: theme.m3.onSurfaceVariant,
                  fontSize: 13,
                ),
                padding: EdgeInsets.zero,
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> buildSidebarChatSlivers({
    required List<Widget> leadingSlivers,
    required Color emptyTextColor,
    required Widget Function(StoredChat chat) itemBuilder,
  }) {
    final pinnedChats = <StoredChat>[];
    final restChats = <StoredChat>[];
    final completed = <StoredChat>[];
    for (final chat in filteredRecentChats) {
      // Completion takes precedence without changing the saved pin.
      if (ChatStorageService.completedChats.contains(chat.id)) {
        completed.add(chat);
      } else if (chat.isStarred) {
        pinnedChats.add(chat);
      } else {
        restChats.add(chat);
      }
    }
    final slivers = <Widget>[...leadingSlivers];
    _hasMoreChats = false;

    if (filteredRecentChats.isEmpty) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
            child: Text(
              searchQuery.isEmpty
                  ? 'No recent chats yet.'
                  : 'No chats found for "$searchQuery".',
              style: TextStyle(color: emptyTextColor),
            ),
          ),
        ),
      );
      slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 12)));
      return slivers;
    }

    if (pinnedChats.isNotEmpty) {
      slivers.addAll(
        _buildSidebarGroup(
          AppLocalizations.of(context)?.pinned ?? 'Pinned',
          pinnedChats,
          itemBuilder,
        ),
      );
    }

    final localizations = MaterialLocalizations.of(context);
    final l = AppLocalizations.of(context);
    final groups = sbGroupByTime<StoredChat>(
      restChats,
      (chat) => chat.updatedAt ?? chat.createdAt,
      monthLabel: localizations.formatMonthYear,
      todayLabel: l?.today ?? 'Today',
      weekLabel: l?.thisWeek ?? 'This week',
      thisMonthLabel: l?.thisMonth ?? 'This month',
    );
    // Search exposes completed hits without opening the normal history.
    final doneKey = searchQuery.isEmpty ? _doneGroup : _doneSearchGroup;
    final doneGroup = SbChatGroup(l?.completedChats ?? 'Done', completed);
    if (completed.isNotEmpty) groups.add(doneGroup);
    var budget = displayLimit;
    for (final group in groups) {
      final key = group == doneGroup ? doneKey : group.label;
      final folded = collapsedGroups.contains(key);
      if (!folded && budget <= 0) {
        _hasMoreChats = true;
        break;
      }
      final shown = folded ? 0 : math.min(budget, group.items.length);
      budget -= shown;
      slivers.addAll(
        _buildSidebarGroup(
          group.label,
          group.items.take(shown).toList(),
          itemBuilder,
          total: group.items.length,
          groupKey: key,
        ),
      );
      if (!folded && shown < group.items.length) {
        _hasMoreChats = true;
        break;
      }
    }

    // No spacer after the last group: the sidebar's SbFloatingList puts the
    // end gap (kSbListEndGap) above its foot, the same in every sidebar.
    return slivers;
  }

  List<Widget> _buildSidebarGroup(
    String label,
    List<StoredChat> chats,
    Widget Function(StoredChat chat) itemBuilder, {
    int? total,
    String? groupKey,
  }) {
    final key = groupKey ?? label;
    final collapsed = collapsedGroups.contains(key);
    return <Widget>[
      SliverToBoxAdapter(
        child: SbGroupHeader(
          label: label,
          count: total ?? chats.length,
          collapsed: collapsed,
          onToggle: () => toggleSidebarGroup(key),
        ),
      ),
      if (!collapsed)
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) => Padding(
              padding: const EdgeInsets.fromLTRB(
                kSbBlockInset,
                kSbCardGap,
                kSbBlockInset,
                0,
              ),
              child: SbCardShape(
                // The group header occupies the first place in the block.
                radius: sbBlockRadiusFor(
                  index: index + 1,
                  length: chats.length + 1,
                ),
                child: itemBuilder(chats[index]),
              ),
            ),
            childCount: chats.length,
          ),
        ),
    ];
  }
}
