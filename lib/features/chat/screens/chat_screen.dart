import 'package:flutter/widgets.dart';
import 'package:chuk_chat/shared/theme/constants.dart';

/// Shared inputs for a conversation. Each layout adds its own navigation
/// and input options without having to duplicate the model defaults.
abstract class ChatScreen extends StatefulWidget {
  final VoidCallback onToggleSidebar;
  final String? selectedChatId;
  final Function(String?) onChatIdChanged;
  final bool isSidebarExpanded;
  final bool showReasoningTokens;
  final bool showModelInfo;
  final bool showTps;
  final bool autoSendVoiceTranscription;

  /// Extra top padding for the message list so its first row scrolls under
  /// the host's floating, translucent top bar instead of starting behind it.
  /// The bar overlays the chat (rather than sitting in its own solid band),
  /// which is what lets the chat show through the frosted chrome.
  final double topInset;
  // Image generation settings
  final bool imageGenEnabled;
  final String imageGenDefaultSize;
  final int imageGenCustomWidth;
  final int imageGenCustomHeight;
  final bool imageGenUseCustomSize;
  // AI context settings
  final bool includeRecentImagesInHistory;
  final bool includeAllImagesInHistory;
  final bool includeReasoningInHistory;
  final bool includeToolResultsInHistory;
  // Tool-calling settings
  final bool toolCallingEnabled;
  final bool toolDiscoveryMode;
  final bool showToolCalls;

  /// The app shell embeds the same chat in an Agents thread.
  bool get isAgentsChat;

  /// Host activity survives the lifetime of a local streaming subscription.
  /// Only set from an observed live run, never inferred from offline history.
  ///
  final bool hostRunActive;

  /// A row drawn after the last message, inside the transcript's scroll (the
  /// Agents browser takeover card). It scrolls with the messages and never
  /// covers one. The list scrolls to it when it appears.
  final Widget? transcriptFooter;

  /// AGENTS: drawn right above the composer (the goal strip, the todo card,
  /// the plan-mode chip, the sandbox banner).
  final Widget? composerAbove;

  /// AGENTS: takes the composer's seat while it is set (a question card or
  /// an approval the run waits on).
  final Widget? composerSeat;

  /// The agent's name (agents_thread_view passes it). The voice call uses it
  /// as the agent's name, as on the desktop.
  final String? agentsTitle;

  /// When the reader last had this thread open, before this visit. Rows the
  /// agent wrote after it are new; a pill jumps to the first one while it is
  /// off screen (bead chuk_chat-f5wd). Null: no pill.
  final DateTime? unreadSince;

  /// The first new row was on screen: the pill is done for this visit.
  final VoidCallback? onUnreadSeen;

  const ChatScreen({
    super.key,
    required this.onToggleSidebar,
    required this.selectedChatId,
    required this.onChatIdChanged,
    required this.isSidebarExpanded,
    required this.showReasoningTokens,
    required this.showModelInfo,
    required this.showTps,
    this.autoSendVoiceTranscription = false,
    this.topInset = 0,
    this.imageGenEnabled = false,
    this.imageGenDefaultSize = 'landscape_4_3',
    this.imageGenCustomWidth = 1024,
    this.imageGenCustomHeight = 768,
    this.imageGenUseCustomSize = false,
    this.includeRecentImagesInHistory = true,
    this.includeAllImagesInHistory = false,
    this.includeReasoningInHistory = false,
    this.includeToolResultsInHistory = kDefaultIncludeToolResultsInHistory,
    this.toolCallingEnabled = true,
    this.toolDiscoveryMode = true,
    this.showToolCalls = true,
    this.hostRunActive = false,
    this.transcriptFooter,
    this.composerAbove,
    this.composerSeat,
    this.agentsTitle,
    this.unreadSince,
    this.onUnreadSeen,
  });
}
