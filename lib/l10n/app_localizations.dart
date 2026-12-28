// lib/l10n/app_localizations.dart
// Simple manual localization — no code generation needed.

import 'package:flutter/material.dart';
import 'package:chuk_chat/l10n/strings_en.dart';
import 'package:chuk_chat/l10n/strings_de.dart';
import 'package:chuk_chat/l10n/strings_es.dart';
import 'package:chuk_chat/l10n/strings_fr.dart';
import 'package:chuk_chat/l10n/strings_pt.dart';

/// Holds all translated UI strings for the current locale.
///
/// Access via `AppLocalizations.of(context)!.someKey`.
class AppLocalizations {
  AppLocalizations(this.locale);

  final Locale locale;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static const List<Locale> supportedLocales = [
    Locale('en'),
    Locale('de'),
    Locale('es'),
    Locale('fr'),
    Locale('pt'),
  ];

  static const Map<String, Map<String, String> Function()> _localeMap = {
    'de': _getDe,
    'es': _getEs,
    'fr': _getFr,
    'pt': _getPt,
  };

  static Map<String, String> _getDe() => stringsDe;
  static Map<String, String> _getEs() => stringsEs;
  static Map<String, String> _getFr() => stringsFr;
  static Map<String, String> _getPt() => stringsPt;

  late final Map<String, String> _strings =
      _localeMap[locale.languageCode]?.call() ?? stringsEn;

  String _get(String key) => _strings[key] ?? stringsEn[key] ?? key;

  // ── Settings page ──────────────────────────────────────────
  String get settings => _get('settings');
  String get settingsAdvanced => _get('settingsAdvanced');
  String get themeSettings => _get('themeSettings');
  String get themeSettingsSubtitle => _get('themeSettingsSubtitle');
  String get customization => _get('customization');
  String get customizationSubtitle => _get('customizationSubtitle');
  String get toolCalling => _get('toolCalling');
  String get toolCallingSubtitle => _get('toolCallingSubtitle');
  String get connectorsSubtitle => _get('connectorsSubtitle');
  String get skills => _get('skills');
  String get skillsSubtitle => _get('skillsSubtitle');
  String get skillsExplainer => _get('skillsExplainer');
  String get skillsYours => _get('skillsYours');
  String get skillsYoursEmpty => _get('skillsYoursEmpty');
  String get skillsBuiltin => _get('skillsBuiltin');
  String get skillsSearchHint => _get('skillsSearchHint');
  String skillsNoMatches(String query) =>
      _get('skillsNoMatches').replaceAll('{query}', query);
  String get skillNew => _get('skillNew');
  String get skillEdit => _get('skillEdit');
  String get skillDeleteTitle => _get('skillDeleteTitle');
  String skillDeleteBody(String name) =>
      _get('skillDeleteBody').replaceAll('{name}', name);
  String get skillEditorHint => _get('skillEditorHint');
  String get skillSaveFailed => _get('skillSaveFailed');
  String get assistantSurface => _get('assistantSurface');
  String get assistantSurfaceSubtitle => _get('assistantSurfaceSubtitle');
  String get developerOptions => _get('developerOptions');
  String get developerOptionsSubtitle => _get('developerOptionsSubtitle');
  String get modelSelection => _get('modelSelection');
  String get modelDefaultAgentsInfo => _get('modelDefaultAgentsInfo');
  String get modelSelectionSubtitle => _get('modelSelectionSubtitle');
  String get aiIdentityMemory => _get('aiIdentityMemory');
  String get aiIdentityMemorySubtitle => _get('aiIdentityMemorySubtitle');
  String get pricingPlans => _get('pricingPlans');
  String get pricingPlansSubtitle => _get('pricingPlansSubtitle');
  String get accountSettings => _get('accountSettings');
  String get exportChats => _get('exportChats');
  String get exportChatsSubtitle => _get('exportChatsSubtitle');
  String get about => _get('about');
  String get aboutSubtitle => _get('aboutSubtitle');
  String get logout => _get('logout');
  String get logoutFailed => _get('logoutFailed');
  String get noChatsToExport => _get('noChatsToExport');
  String get copiedToClipboard => _get('copiedToClipboard');
  String savedToPath(String path) =>
      _get('savedToPath').replaceAll('{path}', path);
  String get exportCancelled => _get('exportCancelled');
  String get shareOpened => _get('shareOpened');
  String exportFailed(String error) =>
      _get('exportFailed').replaceAll('{error}', error);
  String get saveChatExport => _get('saveChatExport');

  // ── Customization page ─────────────────────────────────────
  String get language => _get('language');
  String get languageSubtitle => _get('languageSubtitle');
  String get voiceTranscription => _get('voiceTranscription');
  String get autoSendVoice => _get('autoSendVoice');
  String get autoSendVoiceSubtitle => _get('autoSendVoiceSubtitle');
  String get autoSendVoiceInfo => _get('autoSendVoiceInfo');
  String get messageDisplay => _get('messageDisplay');
  String get showReasoningTokens => _get('showReasoningTokens');
  String get showReasoningTokensSubtitle => _get('showReasoningTokensSubtitle');
  String get showModelInfo => _get('showModelInfo');
  String get showModelInfoSubtitle => _get('showModelInfoSubtitle');
  String get showTps => _get('showTps');
  String get showTpsSubtitle => _get('showTpsSubtitle');
  String get chatFontSize => _get('chatFontSize');
  String get chatFontSizeSubtitle => _get('chatFontSizeSubtitle');
  String get uiScale => _get('uiScale');
  String get uiScaleSubtitle => _get('uiScaleSubtitle');
  String uiScalePercentage(String percent) =>
      _get('uiScalePercentage').replaceAll('{percent}', percent);
  String get fontSizePreview => _get('fontSizePreview');
  String get chatFontFamily => _get('chatFontFamily');
  String get chatFontFamilySubtitle => _get('chatFontFamilySubtitle');
  String get fontFamilySystem => _get('fontFamilySystem');
  String get fontFamilyInter => _get('fontFamilyInter');
  String get fontFamilyArimo => _get('fontFamilyArimo');
  String get fontFamilyMerriweather => _get('fontFamilyMerriweather');
  String get fontFamilyJetBrainsMono => _get('fontFamilyJetBrainsMono');
  // Theme editor: presets, contrast and fonts.
  String get themePresets => _get('themePresets');
  String get themePresetPack => _get('themePresetPack');
  String get themePresetPackSubtitle => _get('themePresetPackSubtitle');
  String get themePresetCustom => _get('themePresetCustom');
  String get themeResetDefault => _get('themeResetDefault');
  String get themeResetDefaultSubtitle => _get('themeResetDefaultSubtitle');
  String get themeContrast => _get('themeContrast');
  String get themeContrastStrength => _get('themeContrastStrength');
  String get themeContrastSubtitle => _get('themeContrastSubtitle');
  String get themeFonts => _get('themeFonts');
  String get interfaceFont => _get('interfaceFont');
  String get interfaceFontSubtitle => _get('interfaceFontSubtitle');
  String get downloads => _get('downloads');
  String get downloadsSubtitle => _get('downloadsSubtitle');
  String get downloadsAlwaysAsk => _get('downloadsAlwaysAsk');
  String get downloadsAlwaysAskHintCan => _get('downloadsAlwaysAskHintCan');
  String get downloadsAlwaysAskHintNoFolder =>
      _get('downloadsAlwaysAskHintNoFolder');
  String get downloadsDefaultFolder => _get('downloadsDefaultFolder');
  String get downloadsDefaultFolderUnset => _get('downloadsDefaultFolderUnset');
  String get downloadsChooseFolderDialog => _get('downloadsChooseFolderDialog');
  String get downloadsClear => _get('downloadsClear');
  String get downloadsInfo => _get('downloadsInfo');
  String get aiContext => _get('aiContext');
  String get recentImagesInContext => _get('recentImagesInContext');
  String get recentImagesInContextSubtitle =>
      _get('recentImagesInContextSubtitle');
  String get allImagesInContext => _get('allImagesInContext');
  String get allImagesInContextSubtitle => _get('allImagesInContextSubtitle');
  String get reasoningInContext => _get('reasoningInContext');
  String get reasoningInContextSubtitle => _get('reasoningInContextSubtitle');
  String get toolResultsInContext => _get('toolResultsInContext');
  String get toolResultsInContextSubtitle =>
      _get('toolResultsInContextSubtitle');
  String get aiContextInfo => _get('aiContextInfo');
  String get chatTitles => _get('chatTitles');
  String get autoGenerateTitles => _get('autoGenerateTitles');
  String get autoGenerateTitlesSubtitle => _get('autoGenerateTitlesSubtitle');
  String get titleGenerationPrompt => _get('titleGenerationPrompt');
  String get notificationsSection => _get('notificationsSection');
  String get settingSaveFailed => _get('settingSaveFailed');
  String get notificationAnswerPreview => _get('notificationAnswerPreview');
  String get notificationAnswerPreviewSubtitle =>
      _get('notificationAnswerPreviewSubtitle');
  String get notificationPushUnavailable => _get('notificationPushUnavailable');
  String get notificationPushUnavailableSubtitle =>
      _get('notificationPushUnavailableSubtitle');
  String get usingCustomPrompt => _get('usingCustomPrompt');
  String get usingDefaultPrompt => _get('usingDefaultPrompt');
  String get titleGenInfo => _get('titleGenInfo');
  String get systemPromptSaved => _get('systemPromptSaved');
  String get systemPromptResetToDefault => _get('systemPromptResetToDefault');
  String get reset => _get('reset');
  String get save => _get('save');

  // ── Per-model system prompt ──────────────────────────────────
  String get perModelPromptTitle => _get('perModelPromptTitle');
  String get perModelPromptHint => _get('perModelPromptHint');
  String get perModelPromptPlaceholder => _get('perModelPromptPlaceholder');
  String get perModelPromptEdit => _get('perModelPromptEdit');
  String get perModelPromptEditConfigured =>
      _get('perModelPromptEditConfigured');
  String get perModelPromptRemove => _get('perModelPromptRemove');
  String get perModelPromptSaveFailed => _get('perModelPromptSaveFailed');
  String get perModelPromptDeleteFailed => _get('perModelPromptDeleteFailed');
  String get perModelPromptModeLabel => _get('perModelPromptModeLabel');
  String get perModelPromptModeOff => _get('perModelPromptModeOff');
  String get perModelPromptModeAppend => _get('perModelPromptModeAppend');
  String get perModelPromptModePrepend => _get('perModelPromptModePrepend');
  String get perModelPromptModeReplace => _get('perModelPromptModeReplace');
  String get perModelPromptModeOffHint => _get('perModelPromptModeOffHint');
  String get perModelPromptModeAppendHint =>
      _get('perModelPromptModeAppendHint');
  String get perModelPromptModePrependHint =>
      _get('perModelPromptModePrependHint');
  String get perModelPromptModeReplaceHint =>
      _get('perModelPromptModeReplaceHint');

  // ── Theme page ─────────────────────────────────────────────
  String get darkMode => _get('darkMode');
  String get darkModeSubtitle => _get('darkModeSubtitle');
  String get accentColor => _get('accentColor');
  String get accentColorSubtitle => _get('accentColorSubtitle');
  String get iconFgColor => _get('iconFgColor');
  String get iconFgColorSubtitle => _get('iconFgColorSubtitle');
  String get backgroundColor => _get('backgroundColor');
  String get backgroundColorSubtitle => _get('backgroundColorSubtitle');
  String get dynamicColor => _get('dynamicColor');
  String get dynamicColorSubtitle => _get('dynamicColorSubtitle');
  String get colorDynamicNote => _get('colorDynamicNote');
  String get customHexColor => _get('customHexColor');
  String get pickCustomColor => _get('pickCustomColor');
  String get pickAColor => _get('pickAColor');
  String get hue => _get('hue');
  String get saturation => _get('saturation');
  String get brightness => _get('brightness');
  String get useColor => _get('useColor');
  String get searchWorkspacesHint => _get('searchWorkspacesHint');
  String get newWorkspace => _get('newWorkspace');
  String editedAt(String date) => _get('editedAt').replaceAll('{date}', date);
  String get aiDisclaimer => _get('aiDisclaimer');
  String get agentsAiDisclaimer => _get('agentsAiDisclaimer');
  String get archive => _get('archive');
  // Agents: the live status line and the browser takeover card.
  String get agentsPhaseSending => _get('agentsPhaseSending');
  String get agentsPhaseNoAnswer => _get('agentsPhaseNoAnswer');
  String get agentsPhaseOffline => _get('agentsPhaseOffline');
  String get agentsPhaseHostOffline => _get('agentsPhaseHostOffline');
  String get agentsPhaseReceived => _get('agentsPhaseReceived');
  String get agentsPhaseQueued => _get('agentsPhaseQueued');
  String agentsPhaseRetryingIn(String seconds) =>
      _get('agentsPhaseRetryingIn').replaceAll('{seconds}', seconds);
  String get agentsPhaseRetryingNow => _get('agentsPhaseRetryingNow');
  String get agentsPhasePreparing => _get('agentsPhasePreparing');
  String get agentsPhaseThinking => _get('agentsPhaseThinking');
  String get agentsPhaseWorking => _get('agentsPhaseWorking');
  String get agentsPhaseWriting => _get('agentsPhaseWriting');
  String get agentsPhaseWaitingForYou => _get('agentsPhaseWaitingForYou');
  String get agentsPhaseNotDelivered => _get('agentsPhaseNotDelivered');
  String get agentsTurnPaused => _get('agentsTurnPaused');
  String get agentsPhaseRetry => _get('agentsPhaseRetry');
  // UI audit fixes A: tool phase, automation states, phone agent page.
  String get agentsToolSearchingWeb => _get('agentsToolSearchingWeb');
  String get agentsToolSearching => _get('agentsToolSearching');
  String get agentsToolReadingPage => _get('agentsToolReadingPage');
  String get agentsToolCompiling => _get('agentsToolCompiling');
  String get agentsToolGeneratingImage => _get('agentsToolGeneratingImage');
  String get agentsToolRunningCommand => _get('agentsToolRunningCommand');
  String get agentsToolSendingFile => _get('agentsToolSendingFile');
  String agentsToolRunning(String tool) =>
      _get('agentsToolRunning').replaceAll('{tool}', tool);
  String get agentsAutomationStateActive => _get('agentsAutomationStateActive');
  String get agentsAutomationStatePaused => _get('agentsAutomationStatePaused');
  String get agentsAutomationStateDone => _get('agentsAutomationStateDone');
  String get agentsAutomationStateFailed => _get('agentsAutomationStateFailed');
  String get agentsCwTitle => _get('agentsCwTitle');
  String get agentsCwGone => _get('agentsCwGone');
  String get agentsCwEdit => _get('agentsCwEdit');
  String agentsCwRemoveTitle(String name) =>
      _get('agentsCwRemoveTitle').replaceAll('{name}', name);
  String get agentsCwRemoveBody => _get('agentsCwRemoveBody');
  String get agentsCwRemove => _get('agentsCwRemove');
  String get agentsCwRemoveAgent => _get('agentsCwRemoveAgent');
  String get agentsCwRoleFallback => _get('agentsCwRoleFallback');
  String get agentsCwModel => _get('agentsCwModel');
  String get agentsCwModelSubtitle => _get('agentsCwModelSubtitle');
  String get agentsCwProfile => _get('agentsCwProfile');
  String get agentsCwProfileSubtitle => _get('agentsCwProfileSubtitle');
  String get agentsCwHost => _get('agentsCwHost');
  String get agentsCwHostSubtitle => _get('agentsCwHostSubtitle');
  String get agentsCwSharedFiles => _get('agentsCwSharedFiles');
  String get agentsCwDocuments => _get('agentsCwDocuments');
  String get agentsCwDocumentsSubtitle => _get('agentsCwDocumentsSubtitle');
  String get agentsCwConversation => _get('agentsCwConversation');
  String get agentsCwShowThinking => _get('agentsCwShowThinking');
  String get agentsCwShowThinkingSubtitle =>
      _get('agentsCwShowThinkingSubtitle');
  String get agentsCwShowWork => _get('agentsCwShowWork');
  String get agentsCwShowWorkSubtitle => _get('agentsCwShowWorkSubtitle');
  String get agentsCwExport => _get('agentsCwExport');
  String get agentsCwAgentTools => _get('agentsCwAgentTools');
  String get agentsCwSchedules => _get('agentsCwSchedules');
  String get agentsCwSchedulesSubtitle => _get('agentsCwSchedulesSubtitle');
  String get agentsCwConnections => _get('agentsCwConnections');
  String get agentsCwConnectedApps => _get('agentsCwConnectedApps');
  String get agentsCwConnectedAppsSubtitle =>
      _get('agentsCwConnectedAppsSubtitle');
  String get agentsCwApiKeys => _get('agentsCwApiKeys');
  String get agentsCwControlRooms => _get('agentsCwControlRooms');
  String get agentsCwOpenScreen => _get('agentsCwOpenScreen');
  String get agentsCwApp => _get('agentsCwApp');
  String get agentsCwAccountSettings => _get('agentsCwAccountSettings');
  String get agentsCwAccountSettingsSubtitle =>
      _get('agentsCwAccountSettingsSubtitle');
  String get agentsCwActionChat => _get('agentsCwActionChat');
  String get agentsCwActionFiles => _get('agentsCwActionFiles');
  String get agentsCwActionSchedules => _get('agentsCwActionSchedules');
  String get agentsCwActionSkills => _get('agentsCwActionSkills');
  String takeoverTitle(String name) =>
      _get('takeoverTitle').replaceAll('{name}', name);
  String get takeoverSomeone => _get('takeoverSomeone');
  String get takeoverThisSite => _get('takeoverThisSite');
  String takeoverLogin(String site) =>
      _get('takeoverLogin').replaceAll('{site}', site);
  String takeoverTwoFactor(String site) =>
      _get('takeoverTwoFactor').replaceAll('{site}', site);
  String takeoverCaptcha(String site) =>
      _get('takeoverCaptcha').replaceAll('{site}', site);
  String takeoverOther(String site) =>
      _get('takeoverOther').replaceAll('{site}', site);
  String get takeoverOpen => _get('takeoverOpen');
  String get takeoverDone => _get('takeoverDone');
  String get takeoverSkip => _get('takeoverSkip');
  String takeoverContinues(String name) =>
      _get('takeoverContinues').replaceAll('{name}', name);
  // Agents: the agent's channels section label.
  String get agentsChannels => _get('agentsChannels');

  // ── Tool calling page ──────────────────────────────────────
  String get engine => _get('engine');
  String get enableToolCalling => _get('enableToolCalling');
  String get enableToolCallingSubtitle => _get('enableToolCallingSubtitle');
  String get behavior => _get('behavior');
  String get requireDiscoveryFirst => _get('requireDiscoveryFirst');
  String get requireDiscoverySubtitle => _get('requireDiscoverySubtitle');
  String get display => _get('display');
  String get showToolActivity => _get('showToolActivity');
  String get showToolActivitySubtitle => _get('showToolActivitySubtitle');
  String get toolCallingTip => _get('toolCallingTip');
  String get toolAlwaysOn => _get('toolAlwaysOn');
  String get toolArtifacts => _get('toolArtifacts');
  String get toolArtifactsSubtitle => _get('toolArtifactsSubtitle');
  String get toolGroupCodeArtifacts => _get('toolGroupCodeArtifacts');
  String get connectors => _get('connectors');
  String get mcpStatusSignInExpired => _get('mcpStatusSignInExpired');
  String get mcpStatusNoAnswer => _get('mcpStatusNoAnswer');
  String get mcpStatusHostError => _get('mcpStatusHostError');
  String get mcpSignInExpiredDetail => _get('mcpSignInExpiredDetail');
  String get mcpStatusSignedIn => _get('mcpStatusSignedIn');
  String get mcpStatusChecking => _get('mcpStatusChecking');
  String get mcpStatusConnecting => _get('mcpStatusConnecting');
  String get mcpActionSignInAgain => _get('mcpActionSignInAgain');
  String get mcpDetails => _get('mcpDetails');
  String agentsReconnectTitle(String name) =>
      _get('agentsReconnectTitle').replaceAll('{name}', name);
  String agentsReconnectButton(String name) =>
      _get('agentsReconnectButton').replaceAll('{name}', name);
  String agentsReconnectDone(String name) =>
      _get('agentsReconnectDone').replaceAll('{name}', name);
  String agentsReconnectFailed(String name) =>
      _get('agentsReconnectFailed').replaceAll('{name}', name);
  String agentsReconnectContinue(String name) =>
      _get('agentsReconnectContinue').replaceAll('{name}', name);
  String get agentsReconnectBusy => _get('agentsReconnectBusy');
  String mcpSignInExpiredNamed(String name) =>
      _get('mcpSignInExpiredNamed').replaceAll('{name}', name);
  String mcpNoAnswerDetail(String reason) =>
      _get('mcpNoAnswerDetail').replaceAll('{reason}', reason);
  String mcpHostErrorDetail(String reason) =>
      _get('mcpHostErrorDetail').replaceAll('{reason}', reason);

  // ── Chukdoo connector ──
  String get chukdooConnectorSubtitle => _get('chukdooConnectorSubtitle');
  String get chukdooConnectorDescription => _get('chukdooConnectorDescription');
  String get chukdooConnect => _get('chukdooConnect');
  String get chukdooDisconnect => _get('chukdooDisconnect');
  String get chukdooCancel => _get('chukdooCancel');
  String get chukdooConnected => _get('chukdooConnected');
  String chukdooToolsCount(int count) =>
      _get('chukdooToolsCount').replaceAll('{count}', '$count');
  String get chukdooPairTitle => _get('chukdooPairTitle');
  String get chukdooPairHint => _get('chukdooPairHint');
  String get chukdooPairWaiting => _get('chukdooPairWaiting');
  String chukdooPairExpires(String time) =>
      _get('chukdooPairExpires').replaceAll('{time}', time);
  String get chukdooCodeCopied => _get('chukdooCodeCopied');
  String get chukdooCopyCode => _get('chukdooCopyCode');
  String get chukdooConnectedNotice => _get('chukdooConnectedNotice');
  String get chukdooDisconnectedNotice => _get('chukdooDisconnectedNotice');
  String get chukdooRevoked => _get('chukdooRevoked');
  String get chukdooSyncedNote => _get('chukdooSyncedNote');
  String chukdooPairedSince(String date) =>
      _get('chukdooPairedSince').replaceAll('{date}', date);
  String get chukdooTools => _get('chukdooTools');
  String get chukdooPairStartFailed => _get('chukdooPairStartFailed');
  String get chukdooDisconnectFailed => _get('chukdooDisconnectFailed');
  String get chukdooDisconnectConfirmTitle =>
      _get('chukdooDisconnectConfirmTitle');
  String get chukdooDisconnectConfirmBody =>
      _get('chukdooDisconnectConfirmBody');
  String get loadingToolSettings => _get('loadingToolSettings');
  String get noToolsRegistered => _get('noToolsRegistered');
  String get catSearchWeb => _get('catSearchWeb');
  String get catUtilities => _get('catUtilities');
  String get catMapsLocation => _get('catMapsLocation');
  String get catDevice => _get('catDevice');
  String get catBashTerminal => _get('catBashTerminal');
  String get catGitHub => _get('catGitHub');
  String get catSlack => _get('catSlack');
  String get catGoogleCalGmail => _get('catGoogleCalGmail');
  String get catSearchWebDesc => _get('catSearchWebDesc');
  String get catUtilitiesDesc => _get('catUtilitiesDesc');
  String get catMapsLocationDesc => _get('catMapsLocationDesc');
  String get catDeviceDesc => _get('catDeviceDesc');
  String get catBashTerminalDesc => _get('catBashTerminalDesc');
  String get catGitHubDesc => _get('catGitHubDesc');
  String get catSlackDesc => _get('catSlackDesc');
  String get catGoogleCalGmailDesc => _get('catGoogleCalGmailDesc');
  String get connect => _get('connect');
  String get disconnect => _get('disconnect');
  String disconnectCategory(String label) =>
      _get('disconnectCategory').replaceAll('{label}', label);
  String get removeCredentialsWarning => _get('removeCredentialsWarning');
  String get cancel => _get('cancel');
  String get toolWebSearch => _get('toolWebSearch');
  String get toolWebCrawl => _get('toolWebCrawl');
  String get toolImageGen => _get('toolImageGen');
  String get toolFetchImage => _get('toolFetchImage');
  String get toolFetchFiles => _get('toolFetchFiles');
  String get toolViewChatImages => _get('toolViewChatImages');
  String get toolCryptoData => _get('toolCryptoData');
  String get toolWeather => _get('toolWeather');
  String get toolPlaceSearch => _get('toolPlaceSearch');
  String get toolRestaurantSearch => _get('toolRestaurantSearch');
  String get toolGeocoding => _get('toolGeocoding');
  String get toolRouting => _get('toolRouting');
  String get toolCalculator => _get('toolCalculator');
  String get toolClock => _get('toolClock');
  String get toolRandomNumber => _get('toolRandomNumber');
  String get toolCoinFlip => _get('toolCoinFlip');
  String get toolDiceRoll => _get('toolDiceRoll');
  String get toolCountdown => _get('toolCountdown');
  String get toolPasswordGen => _get('toolPasswordGen');
  String get toolUuidGen => _get('toolUuidGen');
  String get toolNotes => _get('toolNotes');
  String get toolQrGen => _get('toolQrGen');
  String get resetToolSettingsTitle => _get('resetToolSettingsTitle');
  String get resetToolSettingsBody => _get('resetToolSettingsBody');
  String get resetAllToolPrefs => _get('resetAllToolPrefs');

  // ── Account settings page ──────────────────────────────────
  String get profile => _get('profile');
  String get displayName => _get('displayName');
  String get displayNameHint => _get('displayNameHint');
  String get emailAddress => _get('emailAddress');
  String get emailAddressHint => _get('emailAddressHint');
  String get security => _get('security');
  String get changePassword => _get('changePassword');
  String get currentPassword => _get('currentPassword');
  String get newPassword => _get('newPassword');
  String get minCharsPassword => _get('minCharsPassword');
  String get confirmNewPassword => _get('confirmNewPassword');
  String get updatePassword => _get('updatePassword');
  String get encryptedChatRecovery => _get('encryptedChatRecovery');
  String lockedChatsCount(int count) =>
      _get(count == 1 ? 'lockedChatsSingular' : 'lockedChatsPlural')
          .replaceAll('{count}', count.toString());
  String get recoverOldChatsAvailable => _get('recoverOldChatsAvailable');
  String get chatsFromPreviousPassword => _get('chatsFromPreviousPassword');
  String get recoverChats => _get('recoverChats');
  String get deleteAccountWarning => _get('deleteAccountWarning');
  String get deleteAccount => _get('deleteAccount');
  String get unableToLoadProfile => _get('unableToLoadProfile');
  String get retry => _get('retry');

  // ── user-facing errors (CHAT-434) ──
  String get errOffline => _get('errOffline');
  String get errTimeout => _get('errTimeout');
  String get errSignedOut => _get('errSignedOut');
  String get errNoCredit => _get('errNoCredit');
  String get errForbidden => _get('errForbidden');
  String get errNotFound => _get('errNotFound');
  String get errTooLarge => _get('errTooLarge');
  String get errRateLimited => _get('errRateLimited');
  String get errServerDown => _get('errServerDown');
  String get errWrongCredentials => _get('errWrongCredentials');
  String get errEmailNotConfirmed => _get('errEmailNotConfirmed');
  String get errEmailTaken => _get('errEmailTaken');
  String get errWeakPassword => _get('errWeakPassword');
  String get errUnreadable => _get('errUnreadable');
  String get errUnknown => _get('errUnknown');
  String get errActionTryAgain => _get('errActionTryAgain');
  String get errActionSignIn => _get('errActionSignIn');
  String get errActionAddCredit => _get('errActionAddCredit');

  // ── Chat maintenance (payload v3 rewrite) ──────────────────
  String get maintenanceTitle => _get('maintenanceTitle');
  String get maintenanceBody => _get('maintenanceBody');
  String get maintenanceMigrating => _get('maintenanceMigrating');
  String get maintenanceVerifying => _get('maintenanceVerifying');
  String maintenanceCount(int n, int total) =>
      _get('maintenanceCount')
          .replaceAll('{n}', '$n')
          .replaceAll('{total}', '$total');
  String get maintenanceFailedTitle => _get('maintenanceFailedTitle');
  String get maintenanceFailedBody => _get('maintenanceFailedBody');
  String get maintenanceContinue => _get('maintenanceContinue');
  String get saved => _get('saved');
  String emailUpdated(String email) =>
      _get('emailUpdated').replaceAll('{email}', email);
  String failedToLoadProfile(String error) =>
      _get('failedToLoadProfile').replaceAll('{error}', error);
  String failedToSaveProfile(String error) =>
      _get('failedToSaveProfile').replaceAll('{error}', error);
  String get emailCannotBeEmpty => _get('emailCannotBeEmpty');
  String get passwordsDoNotMatch => _get('passwordsDoNotMatch');
  String failedToChangePassword(String error) =>
      _get('failedToChangePassword').replaceAll('{error}', error);
  String get deleteAccountQuestion => _get('deleteAccountQuestion');
  String get deleteAccountConfirmBody => _get('deleteAccountConfirmBody');
  String get yesDelete => _get('yesDelete');
  String get thisIsPermanent => _get('thisIsPermanent');
  String get finalDeleteWarning => _get('finalDeleteWarning');
  String get noKeepMyAccount => _get('noKeepMyAccount');
  String get deleteEverything => _get('deleteEverything');
  String get confirmYourPassword => _get('confirmYourPassword');
  String get confirmPasswordBody => _get('confirmPasswordBody');
  String get password => _get('password');
  String get passwordRequired => _get('passwordRequired');
  String verificationFailed(String error) =>
      _get('verificationFailed').replaceAll('{error}', error);
  String get verifyAndDelete => _get('verifyAndDelete');
  String failedToDeleteAccount(String error) =>
      _get('failedToDeleteAccount').replaceAll('{error}', error);

  // ── System prompt / Identity page ──────────────────────────
  String get identitySystem => _get('identitySystem');
  String get identityActive => _get('identityActive');
  String get identityDisabled => _get('identityDisabled');
  String get soul => _get('soul');
  String get soulHint => _get('soulHint');
  String get soulExample => _get('soulExample');
  String get user => _get('user');
  String get userHint => _get('userHint');
  String get userExample => _get('userExample');
  String get memory => _get('memory');
  String get memoryHint => _get('memoryHint');
  String get memoryExample => _get('memoryExample');
  String get importFromAnotherAi => _get('importFromAnotherAi');
  String get systemPrompt => _get('systemPrompt');
  String get systemPromptHint => _get('systemPromptHint');
  String get systemPromptExample => _get('systemPromptExample');
  String get characters => _get('characters');
  String get saving => _get('saving');
  String get saveChanges => _get('saveChanges');

  // ── About page ─────────────────────────────────────────────
  String get chukChat => _get('chukChat');
  String get openSourceLicenses => _get('openSourceLicenses');
  String get openSourceLicensesSubtitle => _get('openSourceLicensesSubtitle');
  String get termsOfService => _get('termsOfService');
  String get privacyPolicy => _get('privacyPolicy');
  String versionText(String version) =>
      _get('versionText').replaceAll('{version}', version);
  String builtOn(String date) => _get('builtOn').replaceAll('{date}', date);
  String updateAvailable(String version) =>
      _get('updateAvailable').replaceAll('{version}', version);
  String get updateBannerTitle => _get('updateBannerTitle');
  String get updateDownloading => _get('updateDownloading');
  String get updatePermission => _get('updatePermission');
  String get updatePermissionHint => _get('updatePermissionHint');
  String get updateReady => _get('updateReady');
  String get updateReadyHint => _get('updateReadyHint');
  String get updateInstalling => _get('updateInstalling');
  String get updateInstalled => _get('updateInstalled');
  String get updateRestartHint => _get('updateRestartHint');
  String get updateFailed => _get('updateFailed');
  String get updateFailedDownload => _get('updateFailedDownload');
  String get updateFailedChecksum => _get('updateFailedChecksum');
  String get updateFailedInstall => _get('updateFailedInstall');
  String get updateCopyCommand => _get('updateCopyCommand');
  String get updateCommandCopied => _get('updateCommandCopied');
  String get updateOpenInBrowser => _get('updateOpenInBrowser');
  String get updateDismiss => _get('updateDismiss');
  String get versionUnavailable => _get('versionUnavailable');
  String copyrightYear(String year) =>
      _get('copyrightYear').replaceAll('{year}', year);
  String get licenses => _get('licenses');
  String get unableToLoadLicenses => _get('unableToLoadLicenses');
  String get tapToViewLicense => _get('tapToViewLicense');
  String get devOptionsEnabled => _get('devOptionsEnabled');
  String get devOptionsAlreadyEnabled => _get('devOptionsAlreadyEnabled');
  String devOptionsTaps(int taps) =>
      _get(taps == 1 ? 'devOptionsTapSingular' : 'devOptionsTapsPlural')
          .replaceAll('{taps}', taps.toString());

  // ── Pricing page ───────────────────────────────────────────
  String get subscription => _get('subscription');
  String get openUsageDetailsInfo => _get('openUsageDetailsInfo');
  String get openUsageDetails => _get('openUsageDetails');
  String get currentPlan => _get('currentPlan');
  String get plus => _get('plus');
  String get pricePerMonth => _get('pricePerMonth');
  String get monthlyCredits => _get('monthlyCredits');
  String get unusedCreditsExpire => _get('unusedCreditsExpire');
  String get manageBilling => _get('manageBilling');
  String get manageBillingSubtitle => _get('manageBillingSubtitle');
  String get paymentsDisabledInBuild => _get('paymentsDisabledInBuild');
  String get active => _get('active');
  String get getCreditsMonthly => _get('getCreditsMonthly');
  String get accessAllModels => _get('accessAllModels');
  String get imageGeneration => _get('imageGeneration');
  String get voiceMode => _get('voiceMode');
  String get textChatReasoning => _get('textChatReasoning');
  String get creditsExplanation => _get('creditsExplanation');
  String get immediateAccessAck => _get('immediateAccessAck');
  String get rightOfWithdrawal => _get('rightOfWithdrawal');
  String get onceServiceBegins => _get('onceServiceBegins');
  String get subscribeNow => _get('subscribeNow');
  String get viewSubscription => _get('viewSubscription');
  String get consentTermsSuffix => _get('consentTermsSuffix');
  String get cancelContractHere => _get('cancelContractHere');
  String get cancelContractHereSubtitle => _get('cancelContractHereSubtitle');
  String get withdrawContract => _get('withdrawContract');
  String get withdrawContractSubtitle => _get('withdrawContractSubtitle');
  String linkOpenFailed(String url) =>
      _get('linkOpenFailed').replaceAll('{url}', url);
  String get alreadySubscribed => _get('alreadySubscribed');
  String get opening => _get('opening');
  String get agreeToTermsFirst => _get('agreeToTermsFirst');

  // ── Login page ─────────────────────────────────────────────
  String get welcomeToChukChat => _get('welcomeToChukChat');
  String get signInWithEmail => _get('signInWithEmail');
  String get createAccountWithEmail => _get('createAccountWithEmail');
  String get supabaseNotConfigured => _get('supabaseNotConfigured');
  String get howOthersSeeYou => _get('howOthersSeeYou');
  String get email => _get('email');
  String get emailPlaceholder => _get('emailPlaceholder');
  String get confirmPassword => _get('confirmPassword');
  String get forgotPassword => _get('forgotPassword');
  String get enterYourPassword => _get('enterYourPassword');
  String get pleaseConfirmPassword => _get('pleaseConfirmPassword');
  String get signIn => _get('signIn');
  String get createAccount => _get('createAccount');
  String get noAccountSignUp => _get('noAccountSignUp');
  String get haveAccountSignIn => _get('haveAccountSignIn');
  String get agreeToTerms => _get('agreeToTerms');
  String get andText => _get('andText');
  String get confirmAge16 => _get('confirmAge16');
  String get mustAgreeToTerms => _get('mustAgreeToTerms');
  String get mustBe16 => _get('mustBe16');
  String unexpectedError(String error) =>
      _get('unexpectedError').replaceAll('{error}', error);

  // ── Email OTP verification (signup + recovery) ─────────────
  String get verifyEmailTitle => _get('verifyEmailTitle');
  String verifySignupBody(String email) =>
      _get('verifySignupBody').replaceAll('{email}', email);
  String verifyRecoveryBody(String email) =>
      _get('verifyRecoveryBody').replaceAll('{email}', email);
  String get verificationCode => _get('verificationCode');
  String get verificationCodeHint => _get('verificationCodeHint');
  String get verifyButton => _get('verifyButton');
  String get verifying => _get('verifying');
  String get resendCode => _get('resendCode');
  String resendCodeIn(String seconds) =>
      _get('resendCodeIn').replaceAll('{seconds}', seconds);
  String get codeResent => _get('codeResent');
  String get enterVerificationCode => _get('enterVerificationCode');
  String get invalidCode => _get('invalidCode');
  String get tooManyAttempts => _get('tooManyAttempts');
  String get otpVerificationFailed => _get('otpVerificationFailed');
  String get changeEmailAddress => _get('changeEmailAddress');

  // ── Recover chats page ─────────────────────────────────────
  String get recoverEncryptedChats => _get('recoverEncryptedChats');
  String get noLockedChats => _get('noLockedChats');
  String get allChatsAccessible => _get('allChatsAccessible');
  String get recoverChatsInfo => _get('recoverChatsInfo');
  String encryptedWithVersion(int version) =>
      _get('encryptedWithVersion').replaceAll('{version}', version.toString());
  String get oldPassword => _get('oldPassword');
  String get enterOldPassword => _get('enterOldPassword');
  String lockedChatCount(int count) =>
      _get(count == 1 ? 'lockedChatCountSingular' : 'lockedChatCountPlural')
          .replaceAll('{count}', count.toString());
  String get deleteLockedChatsTitle => _get('deleteLockedChatsTitle');
  String deleteLockedChatsBody(int count) => _get(
    count == 1
        ? 'deleteLockedChatsBodySingular'
        : 'deleteLockedChatsBodyPlural',
  ).replaceAll('{count}', count.toString());
  String get deletePermanently => _get('deletePermanently');
  String get areYouSure => _get('areYouSure');
  String confirmDeleteChats(int count) =>
      _get('confirmDeleteChats').replaceAll('{count}', count.toString());
  String get typeDelete => _get('typeDelete');
  String get confirmDelete => _get('confirmDelete');
  String get pleaseEnterOldPassword => _get('pleaseEnterOldPassword');
  String get derivingKey => _get('derivingKey');
  String recoveredChats(int count) =>
      _get(count == 1 ? 'recoveredChatsSingular' : 'recoveredChatsPlural')
          .replaceAll('{count}', count.toString());
  String get recoveryFailed => _get('recoveryFailed');
  String deletedChats(int count) =>
      _get(count == 1 ? 'deletedChatsSingular' : 'deletedChatsPlural')
          .replaceAll('{count}', count.toString());
  String get deletionFailed => _get('deletionFailed');
  String get recover => _get('recover');
  String get delete => _get('delete');
  String get deleting => _get('deleting');

  // ── Set new password page ──────────────────────────────────
  String get setNewPassword => _get('setNewPassword');
  String get setNewPasswordInfo => _get('setNewPasswordInfo');
  String get setNewPasswordButton => _get('setNewPasswordButton');
  String get noAuthenticatedUser => _get('noAuthenticatedUser');
  String get failedToPreserveEncryption => _get('failedToPreserveEncryption');
  String get failedToSetNewPassword => _get('failedToSetNewPassword');

  // ── Diagnostics page ───────────────────────────────────────
  String get devOptionsToggle => _get('devOptionsToggle');
  String get devOptionsToggleSubtitle => _get('devOptionsToggleSubtitle');
  String get enableDiagnosticsLogging => _get('enableDiagnosticsLogging');
  String get enableDiagnosticsSubtitle => _get('enableDiagnosticsSubtitle');
  String get diagnosticsEnabled => _get('diagnosticsEnabled');
  String get diagnosticsDisabled => _get('diagnosticsDisabled');
  String get notInitializedYet => _get('notInitializedYet');
  String get refresh => _get('refresh');
  String get copyRecent => _get('copyRecent');
  String get copyFocusedDebug => _get('copyFocusedDebug');
  String get shareFile => _get('shareFile');
  String get clear => _get('clear');
  String get copiedRecentLogs => _get('copiedRecentLogs');
  String get noFocusedDebugData => _get('noFocusedDebugData');
  String get copiedFocusedDebug => _get('copiedFocusedDebug');
  String failedFocusedDebug(String error) =>
      _get('failedFocusedDebug').replaceAll('{error}', error);
  String get noDiagnosticsLog => _get('noDiagnosticsLog');
  String get diagnosticsLogNotFound => _get('diagnosticsLogNotFound');
  String failedToShareLog(String error) =>
      _get('failedToShareLog').replaceAll('{error}', error);
  String get diagnosticsLogCleared => _get('diagnosticsLogCleared');
  String failedToClearLog(String error) =>
      _get('failedToClearLog').replaceAll('{error}', error);
  String get devOptionsDisabledMsg => _get('devOptionsDisabledMsg');
  String get noLogsYet => _get('noLogsYet');

  // ── Connector detail page ──────────────────────────────────
  String get back => _get('back');
  String get enabled => _get('enabled');
  String get disabled => _get('disabled');
  String get modelPrompt => _get('modelPrompt');
  String get modelPromptHint => _get('modelPromptHint');
  String get customPromptActive => _get('customPromptActive');
  String get savePrompt => _get('savePrompt');
  String get parameters => _get('parameters');

  // ── Usage details page ─────────────────────────────────────
  String get usageDetails => _get('usageDetails');
  String get unableToLoadUsage => _get('unableToLoadUsage');
  String get usageAndBilling => _get('usageAndBilling');
  String get usageReadOnly => _get('usageReadOnly');
  String get period => _get('period');
  String get totals => _get('totals');
  String get mediaRequestsNote => _get('mediaRequestsNote');
  String get noRequestsFound => _get('noRequestsFound');
  String get cachedTokens => _get('cachedTokens');

  // ── Model selector page ────────────────────────────────────
  String get sessionExpired => _get('sessionExpired');
  String get free => _get('free');
  String get best => _get('best');
  String get autoCheapest => _get('autoCheapest');

  /// Under "Auto": the provider it uses now, with its prices and speed.
  String autoNow(String provider, String details) =>
      _get('autoNow')
          .replaceAll('{provider}', provider)
          .replaceAll('{details}', details);
  String get providerSearchHint => _get('providerSearchHint');
  String get providerDisabled => _get('providerDisabled');

  // ── Pickers ────────────────────────────────────────────────
  String get pickerEmpty => _get('pickerEmpty');
  String pickerNoMatchFor(String query) =>
      _get('pickerNoMatchFor').replaceAll('{query}', query);

  // ── Message bubble / chat ──────────────────────────────────
  String get openInMailApp => _get('openInMailApp');
  String get unableToSaveImage => _get('unableToSaveImage');
  String get image => _get('image');
  String get open => _get('open');

  // ── Misc / shared ─────────────────────────────────────────
  String get original => _get('original');
  String get markdown => _get('markdown');
  String get deleteFile => _get('deleteFile');
  String deleteFailed(String error) =>
      _get('deleteFailed').replaceAll('{error}', error);

  // ── Chat UI ────────────────────────────────────────────────
  String get askMeAnything => _get('askMeAnything');
  String get queuedLabel => _get('queuedLabel');
  String get composerSteerLabel => _get('composerSteerLabel');
  String get composerSteerPending => _get('composerSteerPending');
  String get composerQueueEdit => _get('composerQueueEdit');
  String get composerQueueSave => _get('composerQueueSave');
  String get composerQueueRemove => _get('composerQueueRemove');
  String get composerQueueSteerNow => _get('composerQueueSteerNow');
  String get composerQueueTitle => _get('composerQueueTitle');
  String get composerContinueLabel => _get('composerContinueLabel');
  String get composerContinueAction => _get('composerContinueAction');
  String get outboxEditDraft => _get('outboxEditDraft');
  String get composerBusyModeTitle => _get('composerBusyModeTitle');
  String get composerBusyModeQueue => _get('composerBusyModeQueue');
  String get composerBusyModeSteer => _get('composerBusyModeSteer');
  String get composerBusyModeHelp => _get('composerBusyModeHelp');
  String get composerSecretTitle => _get('composerSecretTitle');
  String get composerSecretBody => _get('composerSecretBody');
  String get composerSecretSend => _get('composerSecretSend');
  String get composerSecretEdit => _get('composerSecretEdit');
  String get composerMenuSkills => _get('composerMenuSkills');
  String get composerMenuCommands => _get('composerMenuCommands');
  String get composerMenuFiles => _get('composerMenuFiles');
  String get composerMenuAgents => _get('composerMenuAgents');
  String get composerMenuWorkspaces => _get('composerMenuWorkspaces');
  String get composerMenuChats => _get('composerMenuChats');
  String get composerMenuNoMatch => _get('composerMenuNoMatch');
  String get composerMenuHint => _get('composerMenuHint');
  String get composerCmdCompact => _get('composerCmdCompact');
  String get composerCompactRunning => _get('composerCompactRunning');
  String get composerCompactDone => _get('composerCompactDone');
  String get composerCompactNothing => _get('composerCompactNothing');
  String get composerCompactBusy => _get('composerCompactBusy');
  String get composerCompactFailed => _get('composerCompactFailed');
  String get composerCmdModel => _get('composerCmdModel');
  String get composerCmdExport => _get('composerCmdExport');
  String get composerCmdNewChat => _get('composerCmdNewChat');
  String get composerQuestionTitle => _get('composerQuestionTitle');
  String queuedMessagesCount(String count) =>
      _get('queuedMessagesCount').replaceAll('{count}', count);
  String get editYourMessage => _get('editYourMessage');
  String get addMessageOrDocs => _get('addMessageOrDocs');
  String get micAccessFailed => _get('micAccessFailed');
  String get transcriptionFailed => _get('transcriptionFailed');
  String get voiceMessage => _get('voiceMessage');
  String get voiceMessageShowTranscript => _get('voiceMessageShowTranscript');
  String get voiceMessageHideTranscript => _get('voiceMessageHideTranscript');
  String get nothingToResend => _get('nothingToResend');
  String get freeMessagesUsed => _get('freeMessagesUsed');
  String get ok => _get('ok');
  String get camera => _get('camera');
  String get photos => _get('photos');
  String get files => _get('files');

  // ── Model selector ─────────────────────────────────────────
  String get models => _get('models');
  String get searchModels => _get('searchModels');
  String get pickerManageModels => _get('pickerManageModels');
  String get composerAdd => _get('composerAdd');
  String get composerDictate => _get('composerDictate');
  String get composerStopRecording => _get('composerStopRecording');
  String get composerFullScreen => _get('composerFullScreen');
  String get composerNoImages => _get('composerNoImages');
  String get pickerMoreModels => _get('pickerMoreModels');
  String get pickerThinking => _get('pickerThinking');
  String get pickerYourModels => _get('pickerYourModels');
  String get pickerAllModels => _get('pickerAllModels');
  String get pickerNoMatches => _get('pickerNoMatches');
  String get pickerReasoning => _get('pickerReasoning');
  String? pickerEffort(String level) => _strings['pickerEffort_$level'];
  String get modelProvider => _get('modelProvider');
  String get chooseProvider => _get('chooseProvider');
  String get modelPromptCustom => _get('modelPromptCustom');
  String availableModels(int count) =>
      (count == 1 ? _get('availableModelsOne') : _get('availableModelsMany'))
          .replaceAll('{count}', count.toString());
  String modelsFound(int count) =>
      (count == 1 ? _get('modelsFoundOne') : _get('modelsFoundMany'))
          .replaceAll('{count}', count.toString());
  String modelError(String error) =>
      _get('modelError').replaceAll('{error}', error);

  // ── Message bubble extras ──────────────────────────────────
  String get generatingImage => _get('generatingImage');

  // ── Free message display ───────────────────────────────────
  String freeTotal(String count) =>
      _get('freeTotal').replaceAll('{count}', count);
  String freeRemaining(String remaining, String total) =>
      _get('freeRemaining')
          .replaceAll('{remaining}', remaining)
          .replaceAll('{total}', total);

  // ── Model selection dropdown ───────────────────────────────
  String get selectModel => _get('selectModel');
  String get noEnabledModels => _get('noEnabledModels');

  // ── Navigation / sidebar ────────────────────────────────────
  String get newChat => _get('newChat');
  String get workspaces => _get('workspaces');
  String get workspacesEnable => _get('workspacesEnable');
  String get workspacesEnableSubtitle => _get('workspacesEnableSubtitle');
  String get computerInChats => _get('computerInChats');
  String get computerInChatsCloud => _get('computerInChatsCloud');
  String get computerInChatsCloudSubtitle =>
      _get('computerInChatsCloudSubtitle');
  String get computerInChatsPc => _get('computerInChatsPc');
  String get computerInChatsPcSubtitle => _get('computerInChatsPcSubtitle');
  String get media => _get('media');
  String get search => _get('search');
  String get retryConnection => _get('retryConnection');
  String get today => _get('today');
  String get yesterday => _get('yesterday');
  String get thisWeek => _get('thisWeek');
  String get thisMonth => _get('thisMonth');
  String get pinned => _get('pinned');
  String get completedChats => _get('completedChats');
  String get markChatDone => _get('markChatDone');
  String get restoreChat => _get('restoreChat');
  String get chatMarkedDone => _get('chatMarkedDone');
  String get undoChatCompletion => _get('undoChatCompletion');
  String get chatCompletionFailed => _get('chatCompletionFailed');
  String get searchChatsHint => _get('searchChatsHint');
  String get hideSidebar => _get('hideSidebar');
  String get checkForUpdates => _get('checkForUpdates');

  // ── Media manager ──────────────────────────────────────────
  String get mediaManager => _get('mediaManager');
  String get imageUsedInChats => _get('imageUsedInChats');
  String get imageUsedInChatsBody => _get('imageUsedInChatsBody');
  String get deleteImageShowDeleted => _get('deleteImageShowDeleted');
  String get deleteImageConfirm => _get('deleteImageConfirm');
  String get deleteAnyway => _get('deleteAnyway');
  String get deleteImageTitle => _get('deleteImageTitle');
  String get deleteImageBody => _get('deleteImageBody');
  String get imageDeleted => _get('imageDeleted');
  String failedToDeleteImage(String error) =>
      _get('failedToDeleteImage').replaceAll('{error}', error);
  String get someImagesUsedInChats => _get('someImagesUsedInChats');
  String get deletedImagesWarning => _get('deletedImagesWarning');
  String deleteAllCount(int count) =>
      _get('deleteAllCount').replaceAll('{count}', count.toString());
  String get deleteAll => _get('deleteAll');
  String get deleteSelectedImages => _get('deleteSelectedImages');
  String deleteSelectedCount(int count) =>
      _get('deleteSelectedCount').replaceAll('{count}', count.toString());
  String deletedImagesResult(int deleted, int failed) =>
      _get('deletedImagesResult')
          .replaceAll('{deleted}', deleted.toString())
          .replaceAll('{failed}', failed.toString());
  String deletedImagesSuccess(int count) =>
      _get('deletedImagesSuccess').replaceAll('{count}', count.toString());
  String get downloadSelected => _get('downloadSelected');
  String get deleteSelected => _get('deleteSelected');
  String get errorLoadingImages => _get('errorLoadingImages');
  String get noImagesStored => _get('noImagesStored');
  String get imagesAppearHere => _get('imagesAppearHere');
  String get download => _get('download');

  // ── Attachment preview bar ─────────────────────────────────
  String removeFile(String name) =>
      _get('removeFile').replaceAll('{name}', name);
  String get edit => _get('edit');
  String get close => _get('close');

  // ── Subscription dialogs ───────────────────────────────────

  // ── Workspace (project) detail ─────────────────────────────
  String get projectPrivate => _get('projectPrivate');
  String get projectPublic => _get('projectPublic');
  String get projectKnowledge => _get('projectKnowledge');
  String get projectInstructions => _get('projectInstructions');
  String get projectInstructionsEmpty => _get('projectInstructionsEmpty');
  String get projectInstructionsSubtitle => _get('projectInstructionsSubtitle');
  String get projectLatestChats => _get('projectLatestChats');
  String get projectNoChatsHint => _get('projectNoChatsHint');
  String get workspacePersonaComplete => _get('workspacePersonaComplete');
  String get workspacePersonaCompleteSubtitle =>
      _get('workspacePersonaCompleteSubtitle');
  String get workspacePersonaRuntimeContext =>
      _get('workspacePersonaRuntimeContext');
  String get workspacePersonaRuntimeContextSubtitle =>
      _get('workspacePersonaRuntimeContextSubtitle');
  String get chatReferenceAction => _get('chatReferenceAction');
  String get chatReferenceSearchHint => _get('chatReferenceSearchHint');
  String get chatReferenceEmpty => _get('chatReferenceEmpty');
  String get chatReferenceLoadFailed => _get('chatReferenceLoadFailed');
  String get projectNewChat => _get('projectNewChat');
  String projectFileCount(int count) =>
      _get(count == 1 ? 'projectFileCountSingular' : 'projectFileCountPlural')
          .replaceAll('{count}', count.toString());
  String get projectNoFiles => _get('projectNoFiles');
  String get projectAddContent => _get('projectAddContent');
  String get projectUploadFromDevice => _get('projectUploadFromDevice');
  String get projectTakePhoto => _get('projectTakePhoto');
  String get projectPickImage => _get('projectPickImage');
  String get projectCreateDocument => _get('projectCreateDocument');
  String get projectNewDocument => _get('projectNewDocument');
  String get projectDocumentTitleHint => _get('projectDocumentTitleHint');
  String get projectDocumentContentHint => _get('projectDocumentContentHint');
  String get projectEditProject => _get('projectEditProject');
  String get projectDeleteProject => _get('projectDeleteProject');
  String get projectDeleteProjectBody => _get('projectDeleteProjectBody');
  String get projectWorkspaceNotFound => _get('projectWorkspaceNotFound');
  String get projectName => _get('projectName');
  String get projectDescriptionLabel => _get('projectDescriptionLabel');
  String get projectDiscardChangesTitle => _get('projectDiscardChangesTitle');
  String get projectDiscardChangesBody => _get('projectDiscardChangesBody');
  String get projectKeepEditing => _get('projectKeepEditing');
  String get projectDiscardAction => _get('projectDiscardAction');
  String projectSaveFailed(String error) =>
      _get('projectSaveFailed').replaceAll('{error}', error);
  String projectLoadFailed(String error) =>
      _get('projectLoadFailed').replaceAll('{error}', error);
  String projectDeleteFailed(String error) =>
      _get('projectDeleteFailed').replaceAll('{error}', error);
  String projectUploaded(String name) =>
      _get('projectUploaded').replaceAll('{name}', name);
  String projectCameraFailed(String error) =>
      _get('projectCameraFailed').replaceAll('{error}', error);
  String projectImagePickFailed(String error) =>
      _get('projectImagePickFailed').replaceAll('{error}', error);
  String get projectContextBudgetTitle => _get('projectContextBudgetTitle');
  String projectContextBudgetBody(int tokens) =>
      _get('projectContextBudgetBody')
          .replaceAll('{tokens}', tokens.toString());
  String get projectUploadAnyway => _get('projectUploadAnyway');
  String get projectEncryptingUploading => _get('projectEncryptingUploading');
  String get projectConvertingMarkdown => _get('projectConvertingMarkdown');
  String get projectDeleteFileTitle => _get('projectDeleteFileTitle');
  String projectDeleteFileBody(String name) =>
      _get('projectDeleteFileBody').replaceAll('{name}', name);
  String get projectView => _get('projectView');
  String get projectNotSupportedPlatform => _get('projectNotSupportedPlatform');
  String get projectEditProjectTitle => _get('projectEditProjectTitle');

  // ── Offline queue ──────────────────────────────────────────
  String get messagePending => _get('messagePending');
  String get messageFailed => _get('messageFailed');
  String get messageRetry => _get('messageRetry');
  String get outboxWaitingForNetwork => _get('outboxWaitingForNetwork');
  String get outboxUploading => _get('outboxUploading');
  String get outboxTranscribing => _get('outboxTranscribing');
  String get outboxSending => _get('outboxSending');
  String get outboxDelete => _get('outboxDelete');
  String get outboxSend => _get('outboxSend');
  String get outboxTranscriptReady => _get('outboxTranscriptReady');
  String get voiceSavedOffline => _get('voiceSavedOffline');
  String get imageSavedOffline => _get('imageSavedOffline');
  String get outboxQueuedSnack => _get('outboxQueuedSnack');
  String outboxPendingCount(int count) =>
      _get('outboxPendingCount').replaceAll('{count}', count.toString());

  // ── Onboarding ─────────────────────────────────────────────
  String get onboardingReplayTile => _get('onboardingReplayTile');
  String get onboardingReplayTileSubtitle =>
      _get('onboardingReplayTileSubtitle');

  // Interactive guided tour
  String get tourSkip => _get('tourSkip');
  String get tourEndTour => _get('tourEndTour');
  String get tourContinue => _get('tourContinue');
  String get tourGetStarted => _get('tourGetStarted');
  String get tourFinish => _get('tourFinish');
  String get tourWelcomeTitle => _get('tourWelcomeTitle');
  String get tourWelcomeBody => _get('tourWelcomeBody');
  String get tourModelTitle => _get('tourModelTitle');
  String get tourSettingsModelBody => _get('tourSettingsModelBody');
  String get tourSettingsTitle => _get('tourSettingsTitle');
  String get tourSettingsPageBody => _get('tourSettingsPageBody');
  String get tourSettingsTapHere => _get('tourSettingsTapHere');
  String get tourMenuTitle => _get('tourMenuTitle');
  String get tourMenuBody => _get('tourMenuBody');
  String get tourProviderPillBody => _get('tourProviderPillBody');
  String get tourSettingsPricingTitle => _get('tourSettingsPricingTitle');
  String get tourSettingsPricingBody => _get('tourSettingsPricingBody');
  String get tourSettingsAiIdentityTitle => _get('tourSettingsAiIdentityTitle');
  String get tourSettingsAiIdentityBody => _get('tourSettingsAiIdentityBody');
  String get tourAssistantTitle => _get('tourAssistantTitle');
  String get tourAssistantBody => _get('tourAssistantBody');
  String get tourDoneTitle => _get('tourDoneTitle');
  String get tourDoneBody => _get('tourDoneBody');

  // ── Battery optimization prompt ────────────────────────────
  String get batteryOptimizationTitle => _get('batteryOptimizationTitle');
  String get batteryOptimizationBody => _get('batteryOptimizationBody');
  String get batteryOptimizationAllow => _get('batteryOptimizationAllow');
  String get batteryOptimizationLater => _get('batteryOptimizationLater');
  String get bashSandboxFolder => _get('bashSandboxFolder');
  String get bashSandboxFolderUnset => _get('bashSandboxFolderUnset');
  String get bashSandboxChooseDialog => _get('bashSandboxChooseDialog');

  // ── Agent mail (docs/AGENT_MAIL.md §6) ────────────────────
  String get agentMail => _get('agentMail');
  String get agentMailSubtitle => _get('agentMailSubtitle');
  String get agentMailAddressHint => _get('agentMailAddressHint');
  String get agentMailCopyAddress => _get('agentMailCopyAddress');
  String get agentMailAliasesHint => _get('agentMailAliasesHint');
  String get agentMailAddressCopied => _get('agentMailAddressCopied');
  String get agentMailContacts => _get('agentMailContacts');
  String get agentMailContactsSubtitle => _get('agentMailContactsSubtitle');
  String get agentMailFrozen => _get('agentMailFrozen');
  String get agentMailSendSuspended => _get('agentMailSendSuspended');
  String get agentMailPrivacy => _get('agentMailPrivacy');
  String get agentMailFolderInbox => _get('agentMailFolderInbox');
  String get agentMailFolderUnknown => _get('agentMailFolderUnknown');
  String get agentMailFolderDrafts => _get('agentMailFolderDrafts');
  String get agentMailFolderSent => _get('agentMailFolderSent');
  String get agentMailFolderArchive => _get('agentMailFolderArchive');
  String get agentMailArchiveSubtitle => _get('agentMailArchiveSubtitle');
  String get agentMailEmptyInbox => _get('agentMailEmptyInbox');
  String get agentMailEmptyUnknown => _get('agentMailEmptyUnknown');
  String get agentMailEmptyDrafts => _get('agentMailEmptyDrafts');
  String get agentMailEmptySent => _get('agentMailEmptySent');
  String get agentMailEmptyArchive => _get('agentMailEmptyArchive');
  String get agentMailEmptyHint => _get('agentMailEmptyHint');
  String get agentMailUnknownInfo => _get('agentMailUnknownInfo');
  String get agentMailDraftsInfo => _get('agentMailDraftsInfo');
  String get agentMailLoadMore => _get('agentMailLoadMore');
  String get agentMailNoSubscription => _get('agentMailNoSubscription');
  String get agentMailSeePlans => _get('agentMailSeePlans');
  String get agentMailUnavailable => _get('agentMailUnavailable');
  String get agentMailLoadFailed => _get('agentMailLoadFailed');
  String agentMailTo(String names) =>
      _get('agentMailTo').replaceAll('{names}', names);
  String get agentMailNoSubject => _get('agentMailNoSubject');
  String get agentMailTrustOwner => _get('agentMailTrustOwner');
  String get agentMailTrustTrusted => _get('agentMailTrustTrusted');
  String get agentMailTrustUnknown => _get('agentMailTrustUnknown');
  String get agentMailBulk => _get('agentMailBulk');
  String get agentMailDraftBadge => _get('agentMailDraftBadge');
  String get agentMailNotDelivered => _get('agentMailNotDelivered');
  String get agentMailMessage => _get('agentMailMessage');
  String get agentMailFrom => _get('agentMailFrom');
  String get agentMailToLabel => _get('agentMailToLabel');
  String get agentMailCc => _get('agentMailCc');
  String get agentMailDate => _get('agentMailDate');
  String get agentMailSenderCheck => _get('agentMailSenderCheck');
  String agentMailDkimAligned(String domain) =>
      _get('agentMailDkimAligned').replaceAll('{domain}', domain);
  String get agentMailDkimNotAligned => _get('agentMailDkimNotAligned');
  String get agentMailAgentNote => _get('agentMailAgentNote');
  String get agentMailImportanceHigh => _get('agentMailImportanceHigh');
  String get agentMailImportanceNormal => _get('agentMailImportanceNormal');
  String get agentMailImportanceLow => _get('agentMailImportanceLow');
  String get agentMailUnknownSenderInfo => _get('agentMailUnknownSenderInfo');
  String get agentMailText => _get('agentMailText');
  String get agentMailNoText => _get('agentMailNoText');
  String get agentMailAttachments => _get('agentMailAttachments');
  String get agentMailAttachmentTooLarge => _get('agentMailAttachmentTooLarge');
  String get agentMailDownload => _get('agentMailDownload');
  String agentMailSaved(String path) =>
      _get('agentMailSaved').replaceAll('{path}', path);
  String get agentMailDownloadFailed => _get('agentMailDownloadFailed');
  String get agentMailActions => _get('agentMailActions');
  String get agentMailArchive => _get('agentMailArchive');
  String get agentMailMoveToInbox => _get('agentMailMoveToInbox');
  String get agentMailMoveToSent => _get('agentMailMoveToSent');
  String get agentMailTrustSender => _get('agentMailTrustSender');
  String get agentMailTrustSenderSubtitle =>
      _get('agentMailTrustSenderSubtitle');
  String get agentMailBlockSender => _get('agentMailBlockSender');
  String get agentMailBlockSenderSubtitle =>
      _get('agentMailBlockSenderSubtitle');
  String get agentMailDelete => _get('agentMailDelete');
  String get agentMailDeleteTitle => _get('agentMailDeleteTitle');
  String get agentMailDeleteBody => _get('agentMailDeleteBody');
  String agentMailBlockTitle(String address) =>
      _get('agentMailBlockTitle').replaceAll('{address}', address);
  String get agentMailBlockBody => _get('agentMailBlockBody');
  String get agentMailBlock => _get('agentMailBlock');
  String get agentMailTrust => _get('agentMailTrust');
  String get agentMailArchived => _get('agentMailArchived');
  String get agentMailMovedToInbox => _get('agentMailMovedToInbox');
  String get agentMailMovedToSent => _get('agentMailMovedToSent');
  String get agentMailDeleted => _get('agentMailDeleted');
  String get agentMailSenderTrusted => _get('agentMailSenderTrusted');
  String get agentMailSenderBlocked => _get('agentMailSenderBlocked');
  String get agentMailDraft => _get('agentMailDraft');
  String get agentMailDraftInfo => _get('agentMailDraftInfo');
  String get agentMailSubject => _get('agentMailSubject');
  String get agentMailBody => _get('agentMailBody');
  String get agentMailSend => _get('agentMailSend');
  String get agentMailDiscard => _get('agentMailDiscard');
  String get agentMailDiscardTitle => _get('agentMailDiscardTitle');
  String get agentMailDiscardBody => _get('agentMailDiscardBody');
  String get agentMailSent => _get('agentMailSent');
  String get agentMailKeptAsDraft => _get('agentMailKeptAsDraft');
  String get agentMailDiscarded => _get('agentMailDiscarded');
  String get agentMailLoadMessageFailed => _get('agentMailLoadMessageFailed');
  String get agentMailErrNoSubscription => _get('agentMailErrNoSubscription');
  String get agentMailErrFrozen => _get('agentMailErrFrozen');
  String get agentMailErrSuspended => _get('agentMailErrSuspended');
  String get agentMailErrTooManyRecipients =>
      _get('agentMailErrTooManyRecipients');
  String get agentMailErrRateLimited => _get('agentMailErrRateLimited');
  String get agentMailErrQuota => _get('agentMailErrQuota');
  String get agentMailErrSignedOut => _get('agentMailErrSignedOut');
  String get agentMailErrNetwork => _get('agentMailErrNetwork');
  String get agentMailErrNotFound => _get('agentMailErrNotFound');
  String agentMailErrGeneric(String code) =>
      _get('agentMailErrGeneric').replaceAll('{code}', code);
  String get agentMailUnreadable => _get('agentMailUnreadable');
  String get agentMailContactUnreadable => _get('agentMailContactUnreadable');
  String get agentMailErrUnseal => _get('agentMailErrUnseal');
  String get agentMailErrKeyLocked => _get('agentMailErrKeyLocked');
  String get agentMailErrKeyUnreadable => _get('agentMailErrKeyUnreadable');
  String get agentMailErrNoKey => _get('agentMailErrNoKey');
  String get agentMailErrKeyRefused => _get('agentMailErrKeyRefused');
  String get agentMailErrAttachmentsTooLarge =>
      _get('agentMailErrAttachmentsTooLarge');
  String get agentMailErrRecipientSuppressed =>
      _get('agentMailErrRecipientSuppressed');
  String get agentMailContactsIntro => _get('agentMailContactsIntro');
  String get agentMailTrusted => _get('agentMailTrusted');
  String get agentMailBlocked => _get('agentMailBlocked');
  String get agentMailNoTrusted => _get('agentMailNoTrusted');
  String get agentMailNoBlocked => _get('agentMailNoBlocked');
  String get agentMailContactInbound => _get('agentMailContactInbound');
  String get agentMailContactOutbound => _get('agentMailContactOutbound');
  String get agentMailContactDomain => _get('agentMailContactDomain');
  String get agentMailRemoveContact => _get('agentMailRemoveContact');
  String get agentMailContactRemoved => _get('agentMailContactRemoved');
  String get agentMailAddContact => _get('agentMailAddContact');
  String get agentMailAddContactSubtitle => _get('agentMailAddContactSubtitle');
  String get agentMailAddressLabel => _get('agentMailAddressLabel');
  String get agentMailAddressInvalid => _get('agentMailAddressInvalid');
  String get agentMailContactSaved => _get('agentMailContactSaved');
  // ── UI audit fixes B (agent B) ──
  String get agentsRoomEmptyHint => _get('agentsRoomEmptyHint');
  String get agentsRoomConnectHostHint => _get('agentsRoomConnectHostHint');
  String get agentsGroups => _get('agentsGroups');
  String get agentsGroupNew => _get('agentsGroupNew');
  String get agentsNewAgentOrGroup => _get('agentsNewAgentOrGroup');
  String get agentsGroupNoneYet => _get('agentsGroupNoneYet');
  String get agentsGroupName => _get('agentsGroupName');
  String get agentsGroupNameHint => _get('agentsGroupNameHint');
  String get agentsGroupNameMissing => _get('agentsGroupNameMissing');
  String get agentsGroupRename => _get('agentsGroupRename');
  String get agentsGroupDelete => _get('agentsGroupDelete');
  String get agentsGroupManageMembers => _get('agentsGroupManageMembers');
  String get agentsGroupMembers => _get('agentsGroupMembers');
  String agentsGroupSelected(String count) =>
      _get('agentsGroupSelected').replaceAll('{count}', count);
  String get agentsGroupSearchAgents => _get('agentsGroupSearchAgents');
  String get agentsGroupNoAgents => _get('agentsGroupNoAgents');
  String get agentsGroupNoMatch => _get('agentsGroupNoMatch');
  String get agentsGroupCreate => _get('agentsGroupCreate');
  String get agentsGroupWhoAnswers => _get('agentsGroupWhoAnswers');
  String get agentsGroupResponderEveryone =>
      _get('agentsGroupResponderEveryone');
  String get agentsGroupResponderEveryoneHint =>
      _get('agentsGroupResponderEveryoneHint');
  String get agentsGroupResponderMentions =>
      _get('agentsGroupResponderMentions');
  String get agentsGroupResponderMentionsHint =>
      _get('agentsGroupResponderMentionsHint');
  String get agentsGroupResponderAuto => _get('agentsGroupResponderAuto');
  String get agentsGroupResponderAutoHint =>
      _get('agentsGroupResponderAutoHint');
  String get agentsGroupResponderLead => _get('agentsGroupResponderLead');
  String get agentsGroupResponderLeadHint =>
      _get('agentsGroupResponderLeadHint');
  String get agentsGroupLeadMember => _get('agentsGroupLeadMember');
  String get agentsGroupFallbackMember => _get('agentsGroupFallbackMember');
  String get agentsGroupFallbackHint => _get('agentsGroupFallbackHint');
  String get agentsGroupNoMember => _get('agentsGroupNoMember');
  String get agentsGroupInstructions => _get('agentsGroupInstructions');
  String get agentsGroupInstructionsHint => _get('agentsGroupInstructionsHint');
  String get agentsGroupSharedFolder => _get('agentsGroupSharedFolder');
  String get agentsGroupSharedFolderHint => _get('agentsGroupSharedFolderHint');
  String get agentsGroupSave => _get('agentsGroupSave');
  String get agentsGroupAgentToAgent => _get('agentsGroupAgentToAgent');
  String get agentsGroupAgentToAgentHint => _get('agentsGroupAgentToAgentHint');
  String get agentsGroupAddMember => _get('agentsGroupAddMember');
  String get agentsGroupRemoveMember => _get('agentsGroupRemoveMember');
  String get agentsGroupMinMembers => _get('agentsGroupMinMembers');
  String get agentsGroupDetails => _get('agentsGroupDetails');
  String get agentsGroupMessageHint => _get('agentsGroupMessageHint');
  String get agentsGroupReopenToSend => _get('agentsGroupReopenToSend');
  String get agentsGroupConnectionChanged =>
      _get('agentsGroupConnectionChanged');
  String agentsGroupWorking(String name) =>
      _get('agentsGroupWorking').replaceAll('{name}', name);
  String agentsGroupPickedByAuto(String percent) =>
      _get('agentsGroupPickedByAuto').replaceAll('{percent}', percent);
  String get agentsGroupPickedByAutoPlain =>
      _get('agentsGroupPickedByAutoPlain');
  String get agentsGroupPickedByAutoFallback =>
      _get('agentsGroupPickedByAutoFallback');
  String get agentsGroupStop => _get('agentsGroupStop');
  String get agentsGroupStopNoMoreMentions =>
      _get('agentsGroupStopNoMoreMentions');
  String get agentsGroupStopRounds => _get('agentsGroupStopRounds');
  String get agentsGroupStopMessages => _get('agentsGroupStopMessages');
  String get agentsGroupStopStopped => _get('agentsGroupStopStopped');
  String get agentsGroupStopTurnFailed => _get('agentsGroupStopTurnFailed');
  String get agentsGroupStopNoSuchRoom => _get('agentsGroupStopNoSuchRoom');
  String get agentsGroupStopAgentToAgentOff =>
      _get('agentsGroupStopAgentToAgentOff');
  String get agentsGroupStopNoAddressee => _get('agentsGroupStopNoAddressee');
  String get agentsHostYourComputer => _get('agentsHostYourComputer');
  String get agentsModeChats => _get('agentsModeChats');
  String get agentsModeHome => _get('agentsModeHome');
  String get agentsModeAgents => _get('agentsModeAgents');
  String get agentsYourAssistant => _get('agentsYourAssistant');
  String get agentsMakeMainAgent => _get('agentsMakeMainAgent');
  String get agentsMakeMainAgentSubtitle => _get('agentsMakeMainAgentSubtitle');
  String get agentsMarkUnread => _get('agentsMarkUnread');
  String get agentsDefaultAssistantName => _get('agentsDefaultAssistantName');
  String get agentModelListFailed => _get('agentModelListFailed');
  String get profileSaveFailedPlain => _get('profileSaveFailedPlain');
  // ── F2: automations + cost totals ──
  String get automationsTitle => _get('automationsTitle');
  String get automationNew => _get('automationNew');
  String get automationEdit => _get('automationEdit');
  String get automationEditTooltip => _get('automationEditTooltip');
  String get automationKindSchedule => _get('automationKindSchedule');
  String get automationKindPage => _get('automationKindPage');
  String get automationKindMail => _get('automationKindMail');
  String get automationTriggerClock => _get('automationTriggerClock');
  String get automationTriggerPage => _get('automationTriggerPage');
  String get automationTriggerMail => _get('automationTriggerMail');
  String get automationTriggerScript => _get('automationTriggerScript');
  String get automationScheduleLabel => _get('automationScheduleLabel');
  String get automationScheduleHelp => _get('automationScheduleHelp');
  String get automationUrlLabel => _get('automationUrlLabel');
  String get automationIntervalLabel => _get('automationIntervalLabel');
  String get automationIntervalHelp => _get('automationIntervalHelp');
  String get automationMailFromLabel => _get('automationMailFromLabel');
  String get automationMailSubjectLabel => _get('automationMailSubjectLabel');
  String get automationMailAliasLabel => _get('automationMailAliasLabel');
  String get automationMailHelp => _get('automationMailHelp');
  String get automationPromptLabel => _get('automationPromptLabel');
  String get automationNameLabel => _get('automationNameLabel');
  String get automationAgentLabel => _get('automationAgentLabel');
  String get automationNotifyOnChange => _get('automationNotifyOnChange');
  String get automationNotifyOnChangeHelp =>
      _get('automationNotifyOnChangeHelp');
  String get automationCreate => _get('automationCreate');
  String get automationErrPrompt => _get('automationErrPrompt');
  String get automationErrSchedule => _get('automationErrSchedule');
  String get automationErrUrl => _get('automationErrUrl');
  String get automationErrInterval => _get('automationErrInterval');
  String get automationErrMail => _get('automationErrMail');
  String get automationErrMailAlias => _get('automationErrMailAlias');
  String get automationErrTooLong => _get('automationErrTooLong');
  String get automationErrAgent => _get('automationErrAgent');
  String get automationNothingChanged => _get('automationNothingChanged');
  String get automationSaved => _get('automationSaved');
  String get automationNotConnected => _get('automationNotConnected');
  String get automationNotifyAlwaysShort => _get('automationNotifyAlwaysShort');
  String get automationNotifyChangeShort => _get('automationNotifyChangeShort');
  String get automationQuietOne => _get('automationQuietOne');
  String automationQuietMany(String count) =>
      _get('automationQuietMany').replaceAll('{count}', count);
  String automationNextCheck(String when) =>
      _get('automationNextCheck').replaceAll('{when}', when);
  String automationSkipped(String count) =>
      _get('automationSkipped').replaceAll('{count}', count);
  String automationRetryAt(String when) =>
      _get('automationRetryAt').replaceAll('{when}', when);
  String get automationNoChange => _get('automationNoChange');
  String get chatCompactedDivider => _get('chatCompactedDivider');
  String get automationLastResult => _get('automationLastResult');
  String get costHeading => _get('costHeading');
  String get costThisThread => _get('costThisThread');
  String get costToday => _get('costToday');
  String get costThisWeek => _get('costThisWeek');
  String get costLastRun => _get('costLastRun');
  String costWeekOfBudget(String spent, String budget) =>
      _get('costWeekOfBudget')
          .replaceAll('{spent}', spent)
          .replaceAll('{budget}', budget);
  String get costBudgetWarning => _get('costBudgetWarning');
  String get costBudgetExceeded => _get('costBudgetExceeded');
  String get budgetWeeklyLabel => _get('budgetWeeklyLabel');
  String get budgetNoLimit => _get('budgetNoLimit');
  String get budgetHelp => _get('budgetHelp');
  String get budgetInvalid => _get('budgetInvalid');
  String get budgetSendFailed => _get('budgetSendFailed');
  // ── end F2 ──
  // ── F1: approvals + cost ──
  String get approvalTitleFallback => _get('approvalTitleFallback');
  String get approvalAllowOnce => _get('approvalAllowOnce');
  String approvalAlwaysAgent(String name) =>
      _get('approvalAlwaysAgent').replaceAll('{name}', name);
  String approvalAlwaysConnector(String name) =>
      _get('approvalAlwaysConnector').replaceAll('{name}', name);
  String approvalAlwaysSite(String site) =>
      _get('approvalAlwaysSite').replaceAll('{site}', site);
  String get approvalDeny => _get('approvalDeny');
  String get approvalThisAgent => _get('approvalThisAgent');
  String get approvalThisSite => _get('approvalThisSite');
  String get approvalMailTo => _get('approvalMailTo');
  String get approvalMailCc => _get('approvalMailCc');
  String get approvalMailSubject => _get('approvalMailSubject');
  String get approvalMailReply => _get('approvalMailReply');
  String get approvalMailAttachments => _get('approvalMailAttachments');
  String get approvalDraftChanged => _get('approvalDraftChanged');
  String unreadJumpPill(int count) =>
      _get('unreadJumpPill').replaceAll('{count}', '$count');
  String get scheduleModeDaily => _get('scheduleModeDaily');
  String get scheduleModeWeekdays => _get('scheduleModeWeekdays');
  String get scheduleModeHours => _get('scheduleModeHours');
  String get scheduleModeCustom => _get('scheduleModeCustom');
  String get scheduleAtTime => _get('scheduleAtTime');
  String get scheduleDaysLabel => _get('scheduleDaysLabel');
  String scheduleEveryHours(int n) => n == 1
      ? _get('scheduleEveryHour')
      : _get('scheduleEveryHours').replaceAll('{n}', '$n');
  String get scheduleFewerHours => _get('scheduleFewerHours');
  String get scheduleMoreHours => _get('scheduleMoreHours');
  String scheduleNextRun(String when) =>
      _get('scheduleNextRun').replaceAll('{when}', when);
  String get approvalConnector => _get('approvalConnector');
  String get approvalConnectorTool => _get('approvalConnectorTool');
  String get approvalBrowserSite => _get('approvalBrowserSite');
  String get approvalBrowserTarget => _get('approvalBrowserTarget');
  String approvalBrowserTargetSubmit(String target) =>
      _get('approvalBrowserTargetSubmit').replaceAll('{target}', target);
  String get approvalBrowserKey => _get('approvalBrowserKey');
  String get approvalBrowserFields => _get('approvalBrowserFields');
  String get approvalBrowserFiles => _get('approvalBrowserFiles');
  String get approvalPublicSite => _get('approvalPublicSite');
  String get approvalDecidedOnce => _get('approvalDecidedOnce');
  String approvalDecidedAlwaysAgent(String name) =>
      _get('approvalDecidedAlwaysAgent').replaceAll('{name}', name);
  String approvalDecidedAlwaysSite(String site) =>
      _get('approvalDecidedAlwaysSite').replaceAll('{site}', site);
  String get approvalDecidedDenied => _get('approvalDecidedDenied');
  String get approvalClosedTimedOut => _get('approvalClosedTimedOut');
  String get approvalClosedStopped => _get('approvalClosedStopped');
  String get approvalClosedAllowed => _get('approvalClosedAllowed');
  String approvalRowApproved(String what) =>
      _get('approvalRowApproved').replaceAll('{what}', what);
  String approvalRowDenied(String what) =>
      _get('approvalRowDenied').replaceAll('{what}', what);
  String approvalRowRevoked(String what) =>
      _get('approvalRowRevoked').replaceAll('{what}', what);
  String get approvalRowAlways => _get('approvalRowAlways');
  String get approvalRowUndo => _get('approvalRowUndo');
  String get approvalRowUndoFailed => _get('approvalRowUndoFailed');
  String get approvalNotConnected => _get('approvalNotConnected');
  String get approvalsHeading => _get('approvalsHeading');
  String get approvalsSendExternal => _get('approvalsSendExternal');
  String get approvalsSendExternalHelp => _get('approvalsSendExternalHelp');
  String get approvalsMcpDestructive => _get('approvalsMcpDestructive');
  String get approvalsMcpDestructiveHelp => _get('approvalsMcpDestructiveHelp');
  String get approvalsBrowserAct => _get('approvalsBrowserAct');
  String get approvalsBrowserActHelp => _get('approvalsBrowserActHelp');
  String get approvalsPublish => _get('approvalsPublish');
  String get approvalsPublishHelp => _get('approvalsPublishHelp');
  String get approvalsModeAsk => _get('approvalsModeAsk');
  String get approvalsModeAllow => _get('approvalsModeAllow');
  String get approvalsModeDeny => _get('approvalsModeDeny');
  String approvalsDefault(String mode) =>
      _get('approvalsDefault').replaceAll('{mode}', mode);
  String get approvalsSites => _get('approvalsSites');
  String get approvalsNoSites => _get('approvalsNoSites');
  String approvalsRemoveSite(String site) =>
      _get('approvalsRemoveSite').replaceAll('{site}', site);
  String get approvalsApplies => _get('approvalsApplies');
  String get approvalsNotConnected => _get('approvalsNotConnected');
  String runCostTokens(String count) =>
      _get('runCostTokens').replaceAll('{count}', count);
  String runCostContext(String used) =>
      _get('runCostContext').replaceAll('{used}', used);
  String runCostContextOf(String used, String window, String percent) =>
      _get('runCostContextOf')
          .replaceAll('{used}', used)
          .replaceAll('{window}', window)
          .replaceAll('{percent}', percent);
  String get runCostCompacted => _get('runCostCompacted');
  String get runCostSheetTitle => _get('runCostSheetTitle');
  String get runCostTotal => _get('runCostTotal');
  String get runCostLineRun => _get('runCostLineRun');
  String get runCostLineAux => _get('runCostLineAux');
  String get runCostLineBrowser => _get('runCostLineBrowser');
  String get runCostNoPrice => _get('runCostNoPrice');
  String runCostCached(String count) =>
      _get('runCostCached').replaceAll('{count}', count);
  String get runCostDetails => _get('runCostDetails');
  String budgetNoticeWarning(String spent, String budget) =>
      _get('budgetNoticeWarning')
          .replaceAll('{spent}', spent)
          .replaceAll('{budget}', budget);
  String budgetNoticeExceeded(String spent, String budget) =>
      _get('budgetNoticeExceeded')
          .replaceAll('{spent}', spent)
          .replaceAll('{budget}', budget);
  String get budgetNoticeWarningPlain => _get('budgetNoticeWarningPlain');
  String get budgetNoticeExceededPlain => _get('budgetNoticeExceededPlain');
  String get budgetRefusedTitle => _get('budgetRefusedTitle');
  String get budgetRunAnyway => _get('budgetRunAnyway');
  String get budgetChange => _get('budgetChange');
  String get budgetDismiss => _get('budgetDismiss');
  String get budgetRunAnywayFailed => _get('budgetRunAnywayFailed');
  // ── end F1 ──
  // ── templates ──
  String get tplPickerTitle => _get('tplPickerTitle');
  String get tplPickerSubtitle => _get('tplPickerSubtitle');
  String get tplSearchHint => _get('tplSearchHint');
  String get tplCategoryAll => _get('tplCategoryAll');
  String get tplCategoryWork => _get('tplCategoryWork');
  String get tplCategoryWatch => _get('tplCategoryWatch');
  String get tplCategoryPersonal => _get('tplCategoryPersonal');
  String get tplBlankName => _get('tplBlankName');
  String get tplBlankDesc => _get('tplBlankDesc');
  String get tplNoMatch => _get('tplNoMatch');
  String get tplNameLabel => _get('tplNameLabel');
  String get tplNameHint => _get('tplNameHint');
  String get tplNameLater => _get('tplNameLater');
  String get tplNameEmpty => _get('tplNameEmpty');
  String get tplUses => _get('tplUses');
  String get tplPersonaTitle => _get('tplPersonaTitle');
  String get tplPersonaNote => _get('tplPersonaNote');
  String get tplStarterTitle => _get('tplStarterTitle');
  String get tplBack => _get('tplBack');
  String get tplCancel => _get('tplCancel');
  String get tplCreate => _get('tplCreate');
  String tplStarterFailed(String name, String error) =>
      _get('tplStarterFailed')
          .replaceAll('{name}', name)
          .replaceAll('{error}', error);

  /// An agent template's string by its catalogue key: `tpl.<id>.name`,
  /// `tpl.<id>.desc`, `tpl.<id>.starter`, `tpl.<id>.starterWhen`,
  /// `tpl.tool.<tool>` (lib/features/agents/roster/agent_templates.dart).
  String tpl(String key) => _get(key);
  // ── end templates ──

  // ── skill proposals ──
  String get skillProposalTitle => _get('skillProposalTitle');
  String get skillProposalShowSteps => _get('skillProposalShowSteps');
  String get skillProposalHideSteps => _get('skillProposalHideSteps');
  String get skillProposalEdit => _get('skillProposalEdit');
  String get skillProposalSave => _get('skillProposalSave');
  String get skillProposalDismiss => _get('skillProposalDismiss');
  String get skillProposalCancel => _get('skillProposalCancel');

  /// Holds `{name}`; the card draws the name in code style in its place.
  String get skillProposalSaved => _get('skillProposalSaved');
  String get skillProposalNotSaved => _get('skillProposalNotSaved');
  String get skillProposalScrubbed => _get('skillProposalScrubbed');
  String get skillProposalNameLabel => _get('skillProposalNameLabel');
  String get skillProposalNameHelp => _get('skillProposalNameHelp');
  String get skillProposalDescriptionLabel =>
      _get('skillProposalDescriptionLabel');
  String get skillProposalBodyLabel => _get('skillProposalBodyLabel');
  String get skillProposalErrNameEmpty => _get('skillProposalErrNameEmpty');
  String get skillProposalErrNameTooLong => _get('skillProposalErrNameTooLong');
  String get skillProposalErrNameInvalid => _get('skillProposalErrNameInvalid');
  String get skillProposalErrDescriptionEmpty =>
      _get('skillProposalErrDescriptionEmpty');
  String get skillProposalErrDescriptionTooLong =>
      _get('skillProposalErrDescriptionTooLong');
  String get skillProposalErrDescriptionMultiline =>
      _get('skillProposalErrDescriptionMultiline');
  String get skillProposalErrBodyEmpty => _get('skillProposalErrBodyEmpty');
  String get skillProposalErrBodyTooLong => _get('skillProposalErrBodyTooLong');
  String get skillProposalErrNotConnected =>
      _get('skillProposalErrNotConnected');
  String get skillProposalErrNoAnswer => _get('skillProposalErrNoAnswer');
  String get skillProposalErrNotFound => _get('skillProposalErrNotFound');
  // ── end skill proposals ──

  // ── polish ──
  /// The New-agent flow could not send `agent_create`: the agent exists
  /// in the roster, not on the host.
  String tplAgentCreateFailed(String name) =>
      _get('tplAgentCreateFailed').replaceAll('{name}', name);

  /// The phone agent page's row to its permissions page.
  String get agentsCwPermissions => _get('agentsCwPermissions');
  String get agentsCwPermissionsSubtitle => _get('agentsCwPermissionsSubtitle');
  String get agentsCwSectionAbilities => _get('agentsCwSectionAbilities');
  String get agentsCwSectionMachine => _get('agentsCwSectionMachine');
  String get agentsCwSectionActivity => _get('agentsCwSectionActivity');
  String get agentsCwSectionDanger => _get('agentsCwSectionDanger');
  String get agentsCwSkillsSubtitle => _get('agentsCwSkillsSubtitle');
  String get agentsCwScreenSubtitle => _get('agentsCwScreenSubtitle');
  String get agentsCwHide => _get('agentsCwHide');
  String get agentsCwHideSubtitle => _get('agentsCwHideSubtitle');
  String agentsCwHidden(String name) =>
      _get('agentsCwHidden').replaceAll('{name}', name);
  // ── end polish ──
  // ── own browser ──
  String ubSubtitlePaired(String browser) =>
      _get('ubSubtitlePaired').replaceAll('{browser}', browser);
  String get ubSubtitlePairedGeneric => _get('ubSubtitlePairedGeneric');
  String ubSubtitleInUseHere(String browser) =>
      _get('ubSubtitleInUseHere').replaceAll('{browser}', browser);
  String ubInUseBy(String name) => _get('ubInUseBy').replaceAll('{name}', name);
  String get ubAnotherAgent => _get('ubAnotherAgent');
  String get ubSubtitleNotConnected => _get('ubSubtitleNotConnected');
  String get ubSubtitleNotSetUp => _get('ubSubtitleNotSetUp');
  String get ubSubtitleStopped => _get('ubSubtitleStopped');
  String get ubSubtitleNoBroker => _get('ubSubtitleNoBroker');
  String get ubSetupTitleNotSetUp => _get('ubSetupTitleNotSetUp');
  String get ubSetupTitleNotConnected => _get('ubSetupTitleNotConnected');
  String get ubSetupIntro => _get('ubSetupIntro');
  String get ubSetupIntroNotConnected => _get('ubSetupIntroNotConnected');
  String get ubSetupStep1 => _get('ubSetupStep1');
  String get ubSetupStep2 => _get('ubSetupStep2');
  String get ubSetupStep3 => _get('ubSetupStep3');
  String get ubSetupCopy => _get('ubSetupCopy');
  String get ubSetupCopied => _get('ubSetupCopied');
  String get ubSetupCheckAgain => _get('ubSetupCheckAgain');
  String get ubSetupNotConnectedHost => _get('ubSetupNotConnectedHost');
  String get ubSetupHowTo => _get('ubSetupHowTo');
  String get ubNoticeStopped => _get('ubNoticeStopped');
  String get ubNoticeNotSetUp => _get('ubNoticeNotSetUp');
  String get ubLabelUserBrowser => _get('ubLabelUserBrowser');
  String ubLabelUserBrowserNamed(String browser) =>
      _get('ubLabelUserBrowserNamed').replaceAll('{browser}', browser);
  String get ubLabelSandbox => _get('ubLabelSandbox');
  String get ubScreenTooltip => _get('ubScreenTooltip');
  String get ubScreenExplain => _get('ubScreenExplain');
  String get ubApprovalInOwnBrowser => _get('ubApprovalInOwnBrowser');
  String get ubApprovalAddress => _get('ubApprovalAddress');
  String get ubApprovalTab => _get('ubApprovalTab');
  // ── end own browser ──
  // ── browser resume ──
  String get ubAllowAgain => _get('ubAllowAgain');
  String get ubNoticeStoppedApp => _get('ubNoticeStoppedApp');
  String get ubAllowAgainFailed => _get('ubAllowAgainFailed');
  String ubAllowAgainRefused(String reason) =>
      _get('ubAllowAgainRefused').replaceAll('{reason}', reason);
  // ── end browser resume ──

  // ── OpenUI (generated UI in chat answers) ──
  String get openUiFieldRequired => _get('openUiFieldRequired');
  String get openUiOptionRequired => _get('openUiOptionRequired');
  String get openUiInvalidEmail => _get('openUiInvalidEmail');
  String get openUiInvalidUrl => _get('openUiInvalidUrl');
  String get openUiMustBeNumber => _get('openUiMustBeNumber');
  String openUiMinValue(String n) =>
      _get('openUiMinValue').replaceAll('{n}', n);
  String openUiMaxValue(String n) =>
      _get('openUiMaxValue').replaceAll('{n}', n);
  String openUiMinLength(String n) =>
      _get('openUiMinLength').replaceAll('{n}', n);
  String openUiMaxLength(String n) =>
      _get('openUiMaxLength').replaceAll('{n}', n);
  String get openUiInvalidFormat => _get('openUiInvalidFormat');
  String get openUiRequiredSuffix => _get('openUiRequiredSuffix');
  String get openUiSelectPlaceholder => _get('openUiSelectPlaceholder');
  String get openUiPickDate => _get('openUiPickDate');
  String get openUiPickDateRange => _get('openUiPickDateRange');
  String get openUiOneChange => _get('openUiOneChange');
  String openUiChanges(String n) => _get('openUiChanges').replaceAll('{n}', n);
  String get openUiReset => _get('openUiReset');
  String get openUiSaveChanges => _get('openUiSaveChanges');
  String get openUiEditCell => _get('openUiEditCell');
  String openUiEditColumn(String name) =>
      _get('openUiEditColumn').replaceAll('{name}', name);
  String get openUiOpenLink => _get('openUiOpenLink');
  String openUiPageRange(String first, String last, String total) =>
      _get('openUiPageRange')
          .replaceAll('{first}', first)
          .replaceAll('{last}', last)
          .replaceAll('{total}', total);
  String get openUiPreviousPage => _get('openUiPreviousPage');
  String get openUiNextPage => _get('openUiNextPage');
  String get openUiPrevious => _get('openUiPrevious');
  String get openUiNext => _get('openUiNext');
  String get openUiClose => _get('openUiClose');
  String get openUiShowPassword => _get('openUiShowPassword');
  String get openUiHidePassword => _get('openUiHidePassword');
  String get openUiTotal => _get('openUiTotal');
  String openUiSeriesN(String n) => _get('openUiSeriesN').replaceAll('{n}', n);
  String openUiItemN(String n) => _get('openUiItemN').replaceAll('{n}', n);
  String get openUiSource => _get('openUiSource');
  String get openUiSeparator => _get('openUiSeparator');
  String get openUiViewFailed => _get('openUiViewFailed');
  String get openUiPleaseWait => _get('openUiPleaseWait');
  // ── end OpenUI ──
  // ── Home dashboard ──
  String get dashGoodMorning => _get('dashGoodMorning');
  String get dashGoodAfternoon => _get('dashGoodAfternoon');
  String get dashGoodEvening => _get('dashGoodEvening');
  String get dashGoodNight => _get('dashGoodNight');
  String get dashEmptyTitle => _get('dashEmptyTitle');
  String get dashEmptyBody => _get('dashEmptyBody');
  String get homeEmptyBody => _get('homeEmptyBody');
  String get dashSuggestPushups => _get('dashSuggestPushups');
  String get dashSuggestPushupsPrompt => _get('dashSuggestPushupsPrompt');
  String get dashSuggestWater => _get('dashSuggestWater');
  String get dashSuggestWaterPrompt => _get('dashSuggestWaterPrompt');
  String get dashSuggestWeather => _get('dashSuggestWeather');
  String get dashSuggestWeatherPrompt => _get('dashSuggestWeatherPrompt');
  String get dashEdit => _get('dashEdit');
  String get dashDone => _get('dashDone');
  String get dashEditHint => _get('dashEditHint');
  String dashRemoveTitle(String title) =>
      _get('dashRemoveTitle').replaceAll('{title}', title);
  String get dashRemoveBody => _get('dashRemoveBody');
  String get dashRemove => _get('dashRemove');
  String get dashCancel => _get('dashCancel');
  String get dashSizeHalf => _get('dashSizeHalf');
  String get dashSizeFull => _get('dashSizeFull');
  String get dashOffline => _get('dashOffline');
  String dashPendingN(String n) => _get('dashPendingN').replaceAll('{n}', n);
  String get dashPending1 => _get('dashPending1');
  String get dashJustNow => _get('dashJustNow');
  String dashMinAgo(String n) => _get('dashMinAgo').replaceAll('{n}', n);
  String dashHourAgo(String n) => _get('dashHourAgo').replaceAll('{n}', n);
  String get dashYesterday => _get('dashYesterday');
  String dashDaysAgo(String n) => _get('dashDaysAgo').replaceAll('{n}', n);
  String dashOfGoal(String goal, String unit) =>
      _get('dashOfGoal').replaceAll('{goal}', goal).replaceAll('{unit}', unit);
  String dashStreakDays(String n) =>
      _get('dashStreakDays').replaceAll('{n}', n);
  String dashStreakWeeks(String n) =>
      _get('dashStreakWeeks').replaceAll('{n}', n);
  String get dashNoStreak => _get('dashNoStreak');
  String get dashGoalReached => _get('dashGoalReached');
  String dashUndoLast(String value) =>
      _get('dashUndoLast').replaceAll('{value}', value);
  String get dashNothingToUndo => _get('dashNothingToUndo');
  String dashLogged(String value) =>
      _get('dashLogged').replaceAll('{value}', value);
  String get dashMoreOptions => _get('dashMoreOptions');
  String dashChecklistCount(String done, String total) =>
      _get('dashChecklistCount')
          .replaceAll('{done}', done)
          .replaceAll('{total}', total);
  String get dashChecklistEmpty => _get('dashChecklistEmpty');
  String get dashAgendaEmpty => _get('dashAgendaEmpty');
  String get dashAgendaAllDay => _get('dashAgendaAllDay');
  String get dashAgendaNow => _get('dashAgendaNow');
  String get dashTypeTracker => _get('dashTypeTracker');
  String get dashTypeMetric => _get('dashTypeMetric');
  String get dashTypeChecklist => _get('dashTypeChecklist');
  String get dashTypeNote => _get('dashTypeNote');
  String get dashTypeChart => _get('dashTypeChart');
  String get dashTypeAgenda => _get('dashTypeAgenda');
  String get dashTypePrompts => _get('dashTypePrompts');
  String get dashTypeWeather => _get('dashTypeWeather');
  String get dashRefreshFailed => _get('dashRefreshFailed');
  String get dashLoading => _get('dashLoading');
  String get dashAskAgent => _get('dashAskAgent');
  String dashAskAgentPrompt(String title) =>
      _get('dashAskAgentPrompt').replaceAll('{title}', title);
  String get dashCheckedOff => _get('dashCheckedOff');
  String dashTodayTitle(String date) =>
      _get('dashTodayTitle').replaceAll('{date}', date);
  String get dashGetStarted => _get('dashGetStarted');
  String get dashSuggestPushupsDesc => _get('dashSuggestPushupsDesc');
  String get dashSuggestWaterDesc => _get('dashSuggestWaterDesc');
  String get dashSuggestWeatherDesc => _get('dashSuggestWeatherDesc');
  String get dashAskAssistant => _get('dashAskAssistant');
  String dashAskNamed(String name) =>
      _get('dashAskNamed').replaceAll('{name}', name);
  String dashInDuration(String d) =>
      _get('dashInDuration').replaceAll('{d}', d);
  // ── end Home dashboard ──
  // ── Chats half, swipe mode (phone) ──
  String get chatSwipeMenu => _get('chatSwipeMenu');
  String get chatSwipeMore => _get('chatSwipeMore');
  String sidebarSummaryCount(int count) =>
      _get('sidebarSummaryCount').replaceAll('{count}', '$count');
  String sidebarSummaryWorking(int count) =>
      _get('sidebarSummaryWorking').replaceAll('{count}', '$count');
  String sidebarSummaryUnread(int count) =>
      _get('sidebarSummaryUnread').replaceAll('{count}', '$count');
  String get sidebarNoMessagesYet => _get('sidebarNoMessagesYet');
  String get sidebarComputerOnline => _get('sidebarComputerOnline');
  String get sidebarComputerConnecting => _get('sidebarComputerConnecting');
  String get chatSwipeCopyChat => _get('chatSwipeCopyChat');
  String get chatSwipeRename => _get('chatSwipeRename');
  String get chatSwipeStripHint => _get('chatSwipeStripHint');
  String get chatSwipeWorking => _get('chatSwipeWorking');
  String get chatSwipeNoMatch => _get('chatSwipeNoMatch');
  // ── Agents phone: swipe pager ──
  String get agentsHomeDashboard => _get('agentsHomeDashboard');
  String get agentsNewAgent => _get('agentsNewAgent');
  String get agentsAgentProfile => _get('agentsAgentProfile');
  String get agentsStripHint => _get('agentsStripHint');
  String get agentsNoAgentMatch => _get('agentsNoAgentMatch');
  String get agentsHomeAskAssistant => _get('agentsHomeAskAssistant');
  String agentsHomeAskNamed(String name) =>
      _get('agentsHomeAskNamed').replaceAll('{name}', name);
  // ── end Agents phone: swipe pager ──
  // ── end Chats half, swipe mode ──
  // ── Chat UI: tool activity ──
  /// A tool-activity string by its key stem (`run_webSearch`,
  /// `diffShowAll`, …). A missing key returns `toolActivity_<key>`; callers
  /// fall back to English then (`tool_activity_category.dart`).
  String toolActivityText(String key) => _get('toolActivity_$key');
  // ── end Chat UI: tool activity ──
  // ── Chat UI: stats row and turn rail ──
  String chatStatsTokPerSec(String n) =>
      _get('chatStatsTokPerSec').replaceAll('{n}', n);
  String chatStatsCacheHit(String pct) =>
      _get('chatStatsCacheHit').replaceAll('{pct}', pct);
  String chatStatsCacheLeft(String time) =>
      _get('chatStatsCacheLeft').replaceAll('{time}', time);
  String chatStatsCacheLeftApprox(String time) =>
      _get('chatStatsCacheLeftApprox').replaceAll('{time}', time);
  String get chatStatsCacheExpired => _get('chatStatsCacheExpired');
  String get chatStatsCacheLikelyExpired => _get('chatStatsCacheLikelyExpired');
  String chatStatsCacheTip(String provider, String ttl) =>
      _get('chatStatsCacheTip')
          .replaceAll('{provider}', provider)
          .replaceAll('{ttl}', ttl);
  String chatStatsCacheTipApprox(String provider, String ttl) =>
      _get('chatStatsCacheTipApprox')
          .replaceAll('{provider}', provider)
          .replaceAll('{ttl}', ttl);
  String chatStatsContext(String used, String limit) =>
      _get('chatStatsContext')
          .replaceAll('{used}', used)
          .replaceAll('{limit}', limit);
  String chatStatsPrompt(String n) =>
      _get('chatStatsPrompt').replaceAll('{n}', n);
  String chatStatsCached(String n) =>
      _get('chatStatsCached').replaceAll('{n}', n);
  String chatStatsCacheTurn(
    String hit,
    String cached,
    String prompt,
    String passes,
  ) =>
      _get('chatStatsCacheTurn')
          .replaceAll('{hit}', hit)
          .replaceAll('{cached}', cached)
          .replaceAll('{prompt}', prompt)
          .replaceAll('{passes}', passes);
  String chatStatsCacheLastPass(String hit) =>
      _get('chatStatsCacheLastPass').replaceAll('{hit}', hit);
  String chatStatsCompletion(String n) =>
      _get('chatStatsCompletion').replaceAll('{n}', n);
  String get chatStatsUnknown => _get('chatStatsUnknown');
  String get chatTurnRailLabel => _get('chatTurnRailLabel');
  // ── end Chat UI: stats row and turn rail ──
  // ── Chat UI: shortcuts ──
  /// A shortcut description by its l10n key (`ShortcutRegistry.describe`).
  String shortcutDescription(String key) => _get(key);
  String get shortcutsTitle => _get('shortcutsTitle');
  String get shortcutsSearchHint => _get('shortcutsSearchHint');
  String get shortcutsNoMatch => _get('shortcutsNoMatch');
  String get shortcutsGroupChat => _get('shortcutsGroupChat');
  String get shortcutsGroupAgents => _get('shortcutsGroupAgents');
  String get shortcutsClose => _get('shortcutsClose');
  // ── end Chat UI: shortcuts ──
  // ── Chat UI: feedback and secret mask ──
  String get secretShow => _get('secretShow');
  String get secretHide => _get('secretHide');
  String get secretMaskedLabel => _get('secretMaskedLabel');
  String get secretComposerWarning => _get('secretComposerWarning');
  // ── end Chat UI: feedback and secret mask ──
  // ── Agents modes (goal, plan, todo, questions) ──
  String get agentsGoalTitle => _get('agentsGoalTitle');
  String agentsGoalRounds(String n, String max) =>
      _get('agentsGoalRounds').replaceAll('{n}', n).replaceAll('{max}', max);
  String agentsGoalRoundsOpen(String n) =>
      _get('agentsGoalRoundsOpen').replaceAll('{n}', n);
  String get agentsGoalActive => _get('agentsGoalActive');
  String get agentsGoalPaused => _get('agentsGoalPaused');
  String get agentsGoalBlocked => _get('agentsGoalBlocked');
  String get agentsGoalComplete => _get('agentsGoalComplete');
  String get agentsGoalDisarmed => _get('agentsGoalDisarmed');
  String get agentsGoalRoundLimit => _get('agentsGoalRoundLimit');
  String get agentsGoalPause => _get('agentsGoalPause');
  String get agentsGoalResume => _get('agentsGoalResume');
  String get agentsGoalClear => _get('agentsGoalClear');
  String get agentsNotConnected => _get('agentsNotConnected');
  String get agentsPlanReviewTitle => _get('agentsPlanReviewTitle');
  String get agentsPlanApprove => _get('agentsPlanApprove');
  String get agentsPlanKeepPlanning => _get('agentsPlanKeepPlanning');
  String get agentsPlanFeedbackHint => _get('agentsPlanFeedbackHint');
  String get agentsPlanSendFeedback => _get('agentsPlanSendFeedback');
  String get agentsPlanApproved => _get('agentsPlanApproved');
  String get agentsPlanKeptPlanning => _get('agentsPlanKeptPlanning');
  String get agentsPlanClosed => _get('agentsPlanClosed');
  String get agentsTodoTitle => _get('agentsTodoTitle');
  String agentsTodoProgress(String done, String total) =>
      _get('agentsTodoProgress')
          .replaceAll('{done}', done)
          .replaceAll('{total}', total);
  String get agentsQuestionTitle => _get('agentsQuestionTitle');
  String get agentsQuestionRecommended => _get('agentsQuestionRecommended');
  String get agentsQuestionCustomHint => _get('agentsQuestionCustomHint');
  String get agentsQuestionSkip => _get('agentsQuestionSkip');
  String get agentsQuestionNext => _get('agentsQuestionNext');
  String get agentsQuestionBack => _get('agentsQuestionBack');
  String get agentsQuestionSend => _get('agentsQuestionSend');
  String agentsQuestionPager(String n, String total) =>
      _get('agentsQuestionPager')
          .replaceAll('{n}', n)
          .replaceAll('{total}', total);
  String get agentsQuestionPending => _get('agentsQuestionPending');
  String get agentsQuestionSendFailed => _get('agentsQuestionSendFailed');
  String get agentsQuestionSkipped => _get('agentsQuestionSkipped');
  String approvalAlwaysPrefix(String prefix) =>
      _get('approvalAlwaysPrefix').replaceAll('{prefix}', prefix);
  String approvalDecidedAlwaysPrefix(String prefix) =>
      _get('approvalDecidedAlwaysPrefix').replaceAll('{prefix}', prefix);
  String get approvalKeysHint => _get('approvalKeysHint');
  String get agentsSourceGoal => _get('agentsSourceGoal');
  String get agentsSourceSchedule => _get('agentsSourceSchedule');
  String get agentsSourceJob => _get('agentsSourceJob');
  String get agentsSourceSkill => _get('agentsSourceSkill');
  String get agentsSourceMail => _get('agentsSourceMail');
  String get agentsSourceSubagent => _get('agentsSourceSubagent');
  String get agentsSourceReview => _get('agentsSourceReview');
  String get agentsSourcePlan => _get('agentsSourcePlan');
  String get agentsSourceTime => _get('agentsSourceTime');
  String get agentsSourceAnswer => _get('agentsSourceAnswer');
  String get agentsSourceOther => _get('agentsSourceOther');
  String get agentsWaitApproval => _get('agentsWaitApproval');
  String get agentsWaitAnswer => _get('agentsWaitAnswer');
  String get agentsWaitPlanReview => _get('agentsWaitPlanReview');
  String get agentsWaitNeedsYou => _get('agentsWaitNeedsYou');
  String get agentsSandboxFallbackBanner => _get('agentsSandboxFallbackBanner');
  String get agentsSandboxFallbackWarning =>
      _get('agentsSandboxFallbackWarning');
  String get permPresetLabel => _get('permPresetLabel');
  String get permPresetFull => _get('permPresetFull');
  String get permPresetCareful => _get('permPresetCareful');
  String get permPresetLocked => _get('permPresetLocked');
  String get permPresetCustom => _get('permPresetCustom');
  String get permPresetHelp => _get('permPresetHelp');
  String get permExternalAgentsTitle => _get('permExternalAgentsTitle');
  String get permExternalAgentsHelp => _get('permExternalAgentsHelp');
  String get automationTargetLabel => _get('automationTargetLabel');
  String get automationTargetThis => _get('automationTargetThis');
  String get automationTargetNewOnce => _get('automationTargetNewOnce');
  String get automationTargetNew => _get('automationTargetNew');
  String get automationTargetHelp => _get('automationTargetHelp');
  String get automationChaining => _get('automationChaining');
  String get automationChainingHelp => _get('automationChainingHelp');
  String get automationCatchUpLabel => _get('automationCatchUpLabel');
  String get automationCatchUpHelp => _get('automationCatchUpHelp');
  String get automationErrCatchUp => _get('automationErrCatchUp');
  String get agentsDerivedThreadSubtitle => _get('agentsDerivedThreadSubtitle');
  // ── end Agents modes ──
  // ── Spreadsheet preview ──
  String get spreadsheetLoading => _get('spreadsheetLoading');
  String get spreadsheetEmpty => _get('spreadsheetEmpty');
  String spreadsheetTruncated(String cells) =>
      _get('spreadsheetTruncated').replaceAll('{cells}', cells);
  String spreadsheetNotShown(String features) =>
      _get('spreadsheetNotShown').replaceAll('{features}', features);
  String get spreadsheetFeatureCharts => _get('spreadsheetFeatureCharts');
  String get spreadsheetFeatureImages => _get('spreadsheetFeatureImages');
  String get spreadsheetFeatureConditionalFormatting =>
      _get('spreadsheetFeatureConditionalFormatting');
  String get spreadsheetFeaturePivotTables =>
      _get('spreadsheetFeaturePivotTables');
  String get spreadsheetFeatureMacros => _get('spreadsheetFeatureMacros');
  String get spreadsheetErrorTooLarge => _get('spreadsheetErrorTooLarge');
  String get spreadsheetErrorXls => _get('spreadsheetErrorXls');
  String get spreadsheetErrorTimeout => _get('spreadsheetErrorTimeout');
  String get spreadsheetErrorInvalid => _get('spreadsheetErrorInvalid');
  String get spreadsheetReadOnly => _get('spreadsheetReadOnly');
  // ── end Spreadsheet preview ──
  // ── esc ──
  String get approvalsLocalActions => _get('approvalsLocalActions');
  String get approvalsLocalActionsHelp => _get('approvalsLocalActionsHelp');
  String get approvalsModeReview => _get('approvalsModeReview');
  String get approvalsModeReviewStrict => _get('approvalsModeReviewStrict');
  String get approvalsModeAllowHelp => _get('approvalsModeAllowHelp');
  String get approvalsModeAskHelp => _get('approvalsModeAskHelp');
  String get approvalsModeReviewHelp => _get('approvalsModeReviewHelp');
  String get approvalsModeReviewStrictHelp =>
      _get('approvalsModeReviewStrictHelp');
  String get approvalsModeDenyHelp => _get('approvalsModeDenyHelp');
  String get escTitle => _get('escTitle');
  String get escNeeds => _get('escNeeds');
  String get escPermNetwork => _get('escPermNetwork');
  String get escPermWorkspaceWrite => _get('escPermWorkspaceWrite');
  String get escPermSudo => _get('escPermSudo');
  String get escOneCall => _get('escOneCall');
  String get escShowAll => _get('escShowAll');
  String get escShowLess => _get('escShowLess');
  String reviewLine(String risk, String reason) =>
      _get('reviewLine')
          .replaceAll('{risk}', risk)
          .replaceAll('{reason}', reason);
  String reviewLineNoReason(String risk) =>
      _get('reviewLineNoReason').replaceAll('{risk}', risk);
  String get reviewInvalid => _get('reviewInvalid');
  String get reviewRiskLow => _get('reviewRiskLow');
  String get reviewRiskMedium => _get('reviewRiskMedium');
  String get reviewRiskHigh => _get('reviewRiskHigh');
  String get localActionCommand => _get('localActionCommand');
  String get localActionScript => _get('localActionScript');
  String get localActionWrite => _get('localActionWrite');
  String get localActionEdit => _get('localActionEdit');
  String get localActionPatch => _get('localActionPatch');
  String get localActionFile => _get('localActionFile');
  String get localActionFiles => _get('localActionFiles');
  String get localActionNote => _get('localActionNote');
  // ── end esc ──
  // ── checkpoints ──
  String get ckTitle => _get('ckTitle');
  String get ckIntro => _get('ckIntro');
  String get ckEmpty => _get('ckEmpty');
  String get ckRewind => _get('ckRewind');
  String get ckUntitled => _get('ckUntitled');
  String get ckNotConnected => _get('ckNotConnected');
  String get ckTimeout => _get('ckTimeout');
  String ckBusy(String name) => _get('ckBusy').replaceAll('{name}', name);
  String ckRunningHint(String name) =>
      _get('ckRunningHint').replaceAll('{name}', name);
  String get ckConflictTitle => _get('ckConflictTitle');
  String get ckConflictBody => _get('ckConflictBody');
  String get ckKeepEdits => _get('ckKeepEdits');
  String get ckMerge => _get('ckMerge');
  String get ckOverwrite => _get('ckOverwrite');
  String get ckOverwriteTitle => _get('ckOverwriteTitle');
  String get ckOverwriteBody => _get('ckOverwriteBody');
  String get ckCancel => _get('ckCancel');
  String ckMore(String count) => _get('ckMore').replaceAll('{count}', count);
  String get ckDone => _get('ckDone');
  String get ckNothing => _get('ckNothing');
  String ckRestored(String files) =>
      _get('ckRestored').replaceAll('{files}', files);
  String ckMerged(String files) =>
      _get('ckMerged').replaceAll('{files}', files);
  String ckKept(String files) => _get('ckKept').replaceAll('{files}', files);
  String ckRefused(String files) =>
      _get('ckRefused').replaceAll('{files}', files);
  String get ckOutside => _get('ckOutside');
  String get ckFork => _get('ckFork');
  String get ckForked => _get('ckForked');
  String ckForkTitle(String text) =>
      _get('ckForkTitle').replaceAll('{text}', text);
  String ckFailed(String error) =>
      _get('ckFailed').replaceAll('{error}', error);
  String get ckThisAgent => _get('ckThisAgent');
  // ── end checkpoints ──
  // ── loginvault ──
  String get loginVaultTitle => _get('loginVaultTitle');
  String get loginVaultRowSubtitle => _get('loginVaultRowSubtitle');
  String get loginVaultIntro => _get('loginVaultIntro');
  String get loginVaultSection => _get('loginVaultSection');
  String get loginVaultEmpty => _get('loginVaultEmpty');
  String get loginVaultEmptyHelp => _get('loginVaultEmptyHelp');
  String get loginVaultAdd => _get('loginVaultAdd');
  String get loginVaultAddHelp => _get('loginVaultAddHelp');
  String get loginVaultBadge2fa => _get('loginVaultBadge2fa');
  String loginVaultLastUsed(String when) =>
      _get('loginVaultLastUsed').replaceAll('{when}', when);
  String get loginVaultNeverUsed => _get('loginVaultNeverUsed');
  String loginVaultOptions(String origin) =>
      _get('loginVaultOptions').replaceAll('{origin}', origin);
  String get loginVaultEdit => _get('loginVaultEdit');
  String get loginVaultDelete => _get('loginVaultDelete');
  String loginVaultDeleteTitle(String origin) =>
      _get('loginVaultDeleteTitle').replaceAll('{origin}', origin);
  String get loginVaultDeleteBody => _get('loginVaultDeleteBody');
  String get loginVaultCancel => _get('loginVaultCancel');
  String get loginVaultEditTitle => _get('loginVaultEditTitle');
  String get loginVaultSite => _get('loginVaultSite');
  String loginVaultSiteKeeps(String origin) =>
      _get('loginVaultSiteKeeps').replaceAll('{origin}', origin);
  String get loginVaultSiteInvalid => _get('loginVaultSiteInvalid');
  String get loginVaultUsername => _get('loginVaultUsername');
  String get loginVaultPassword => _get('loginVaultPassword');
  String get loginVaultPasswordEditHelp => _get('loginVaultPasswordEditHelp');
  String get loginVaultShowPassword => _get('loginVaultShowPassword');
  String get loginVaultHidePassword => _get('loginVaultHidePassword');
  String get loginVaultTotp => _get('loginVaultTotp');
  String get loginVaultTotpHelp => _get('loginVaultTotpHelp');
  String get loginVaultTotpKeep => _get('loginVaultTotpKeep');
  String get loginVaultTotpRemove => _get('loginVaultTotpRemove');
  String get loginVaultLabel => _get('loginVaultLabel');
  String get loginVaultSave => _get('loginVaultSave');
  String get loginVaultModelNever => _get('loginVaultModelNever');
  String get loginVaultInfo => _get('loginVaultInfo');
  String get loginVaultNotConnected => _get('loginVaultNotConnected');
  String get loginVaultNoReply => _get('loginVaultNoReply');
  String get loginVaultErrUsername => _get('loginVaultErrUsername');
  String get loginVaultErrPassword => _get('loginVaultErrPassword');
  // ── end loginvault ──
  // ── attach ──
  String attachTooLarge(String name) =>
      _get('attachTooLarge').replaceAll('{name}', name);
  String attachHostLimit(String name) =>
      _get('attachHostLimit').replaceAll('{name}', name);
  String get attachTooLargeAny => _get('attachTooLargeAny');
  String get attachTooMany => _get('attachTooMany');
  String attachEmpty(String name) =>
      _get('attachEmpty').replaceAll('{name}', name);
  String get attachMissing => _get('attachMissing');
  String get attachFailed => _get('attachFailed');
  String get attachUploading => _get('attachUploading');
  String attachProgress(int received, int count) =>
      _get('attachProgress')
          .replaceAll('{received}', '$received')
          .replaceAll('{count}', '$count');
  String attachChipLabel(String name, String size) =>
      _get('attachChipLabel')
          .replaceAll('{name}', name)
          .replaceAll('{size}', size);
  // ── end attach ──
  // ── webhooks ──
  String get automationKindWebhook => _get('automationKindWebhook');
  String get webhookSecretLabel => _get('webhookSecretLabel');
  String get webhookSecretHelp => _get('webhookSecretHelp');
  String get webhookErrSecret => _get('webhookErrSecret');
  String get webhookSecretSet => _get('webhookSecretSet');
  String get webhookRemoveSecret => _get('webhookRemoveSecret');
  String get webhookSecretRemoved => _get('webhookSecretRemoved');
  String get webhookFilterLabel => _get('webhookFilterLabel');
  String get webhookFilterHelp => _get('webhookFilterHelp');
  String get webhookFilterPath => _get('webhookFilterPath');
  String get webhookFilterHeader => _get('webhookFilterHeader');
  String get webhookFilterTargetPath => _get('webhookFilterTargetPath');
  String get webhookFilterTargetHeader => _get('webhookFilterTargetHeader');
  String get webhookFilterValue => _get('webhookFilterValue');
  String get webhookFilterJson => _get('webhookFilterJson');
  String get webhookFilterJsonHelp => _get('webhookFilterJsonHelp');
  String get webhookErrFilter => _get('webhookErrFilter');
  String get webhookErrFilterJson => _get('webhookErrFilterJson');
  String get webhookDebounceLabel => _get('webhookDebounceLabel');
  String get webhookDebounceHelp => _get('webhookDebounceHelp');
  String get webhookMaxWaitLabel => _get('webhookMaxWaitLabel');
  String get webhookErrDebounce => _get('webhookErrDebounce');
  String get webhookErrMaxWait => _get('webhookErrMaxWait');
  String get webhookUrlTitle => _get('webhookUrlTitle');
  String get webhookUrlNote => _get('webhookUrlNote');
  String get webhookCopy => _get('webhookCopy');
  String get webhookCopied => _get('webhookCopied');
  String get webhookDone => _get('webhookDone');
  String get webhookErrTooMany => _get('webhookErrTooMany');
  String get webhookErrNetwork => _get('webhookErrNetwork');
  String webhookErrServer(String code) =>
      _get('webhookErrServer').replaceAll('{code}', code);
  String get webhookListTitle => _get('webhookListTitle');
  String get webhookOn => _get('webhookOn');
  String get webhookOff => _get('webhookOff');
  String get webhookDelete => _get('webhookDelete');
  String get webhookDeleteTitle => _get('webhookDeleteTitle');
  String get webhookDeleteBody => _get('webhookDeleteBody');
  String get webhookCancel => _get('webhookCancel');
  String webhookLastCall(String when) =>
      _get('webhookLastCall').replaceAll('{when}', when);
  String get webhookNoCalls => _get('webhookNoCalls');
  String get webhookNoAutomation => _get('webhookNoAutomation');
  String webhookMerged(String count) =>
      _get('webhookMerged').replaceAll('{count}', count);
  String get webhookFailed => _get('webhookFailed');
  String get webhookRollbackFailed => _get('webhookRollbackFailed');
  // ── end webhooks ──
  // ── tray menu ──
  String get trayModeChats => _get('trayModeChats');
  String get trayModeAgents => _get('trayModeAgents');
  String get trayRecentChats => _get('trayRecentChats');
  String get trayNoRecentChats => _get('trayNoRecentChats');
  String get trayShowWindow => _get('trayShowWindow');
  String get trayHideWindow => _get('trayHideWindow');
  String get trayQuit => _get('trayQuit');

  // ── cloud computer (CHAT-164) ──
  String get cloudBoxTitle => _get('cloudBoxTitle');
  String get cloudBoxSettingUpTitle => _get('cloudBoxSettingUpTitle');
  String get cloudBoxSettingUpBody => _get('cloudBoxSettingUpBody');
  String get cloudBoxSlowTitle => _get('cloudBoxSlowTitle');
  String get cloudBoxSlowBody => _get('cloudBoxSlowBody');
  String get cloudBoxLinkingTitle => _get('cloudBoxLinkingTitle');
  String get cloudBoxSuspendedTitle => _get('cloudBoxSuspendedTitle');
  String get cloudBoxSuspendedBody => _get('cloudBoxSuspendedBody');
  String get cloudBoxOpenBilling => _get('cloudBoxOpenBilling');
  String get cloudBoxFailedTitle => _get('cloudBoxFailedTitle');
  String get cloudBoxFailedBody => _get('cloudBoxFailedBody');
  String get cloudBoxRetry => _get('cloudBoxRetry');
  String get cloudBoxUseOwnComputer => _get('cloudBoxUseOwnComputer');
  String get cloudBoxStateNone => _get('cloudBoxStateNone');
  String get cloudBoxStateSettingUp => _get('cloudBoxStateSettingUp');
  String get cloudBoxStateRunning => _get('cloudBoxStateRunning');
  String get cloudBoxStateSuspended => _get('cloudBoxStateSuspended');
  String cloudBoxLastBackup(String when) =>
      _get('cloudBoxLastBackup').replaceAll('{when}', when);
  String get cloudBoxNoBackup => _get('cloudBoxNoBackup');
  String get agentsPlansHeader => _get('agentsPlansHeader');
  String get agentsPlansIntro => _get('agentsPlansIntro');
  String get agentsPlanSmall => _get('agentsPlanSmall');
  String get agentsPlanMedium => _get('agentsPlanMedium');
  String get agentsPlanLarge => _get('agentsPlanLarge');
  String agentsPlanPrice(String price) =>
      _get('agentsPlanPrice').replaceAll('{price}', price);
  String get agentsPlanCloudBox => _get('agentsPlanCloudBox');
  String agentsPlanCredit(String amount) =>
      _get('agentsPlanCredit').replaceAll('{amount}', amount);
  String get agentsPlanCreditSmall => _get('agentsPlanCreditSmall');
  String get agentsPlanCreditMedium => _get('agentsPlanCreditMedium');
  String get agentsPlanCreditLarge => _get('agentsPlanCreditLarge');
  String get agentsPlanChoose => _get('agentsPlanChoose');
  String get cloudBoxRecommended => _get('cloudBoxRecommended');
  String get cloudBoxAddonBody => _get('cloudBoxAddonBody');
  String get cloudBoxAddonToggle => _get('cloudBoxAddonToggle');
  String cloudBoxSizeLabel(String label) =>
      _get('cloudBoxSizeLabel').replaceAll('{label}', label);
  String cloudBoxSizeSpecs(String vcpu, String ram, String disk) =>
      _get('cloudBoxSizeSpecs')
          .replaceAll('{vcpu}', vcpu)
          .replaceAll('{ram}', ram)
          .replaceAll('{disk}', disk);
  String cloudBoxPricePerMonth(String price) =>
      _get('cloudBoxPricePerMonth').replaceAll('{price}', price);
  String cloudBoxAddonPrice(String price) =>
      _get('cloudBoxAddonPrice').replaceAll('{price}', price);
  String get cloudBoxMonthlyCancel => _get('cloudBoxMonthlyCancel');
  String agentsTotalWithBox(String price) =>
      _get('agentsTotalWithBox').replaceAll('{price}', price);
  String cloudBoxSetupFee(String price) =>
      _get('cloudBoxSetupFee').replaceAll('{price}', price);
  String agentsTotalFirstInvoice(String first, String price) =>
      _get('agentsTotalFirstInvoice')
          .replaceAll('{first}', first)
          .replaceAll('{price}', price);
  String agentsTotalPlanOnly(String price) =>
      _get('agentsTotalPlanOnly').replaceAll('{price}', price);
  String get cloudBoxBook => _get('cloudBoxBook');
  String cloudBoxBookSubtitle(String price) =>
      _get('cloudBoxBookSubtitle').replaceAll('{price}', price);
  String cloudBoxBookConfirm(String price) =>
      _get('cloudBoxBookConfirm').replaceAll('{price}', price);
  String cloudBoxBookTerms(String price) =>
      _get('cloudBoxBookTerms').replaceAll('{price}', price);
  String get cloudBoxBooked => _get('cloudBoxBooked');
  String get cloudBoxAlreadyBooked => _get('cloudBoxAlreadyBooked');
  String get cloudBoxNeedsPlan => _get('cloudBoxNeedsPlan');
  String get cloudBoxActionFailed => _get('cloudBoxActionFailed');
  String get cloudBoxChangeSize => _get('cloudBoxChangeSize');
  String get cloudBoxCurrent => _get('cloudBoxCurrent');
  String get cloudBoxUpgradeNote => _get('cloudBoxUpgradeNote');
  String get cloudBoxDowngradeNote => _get('cloudBoxDowngradeNote');
  String cloudBoxResizeConfirm(String label) =>
      _get('cloudBoxResizeConfirm').replaceAll('{label}', label);
  String cloudBoxPendingChange(String label, String date) =>
      _get('cloudBoxPendingChange')
          .replaceAll('{label}', label)
          .replaceAll('{date}', date);
  String cloudBoxPendingChangeSoon(String label) =>
      _get('cloudBoxPendingChangeSoon').replaceAll('{label}', label);
  String get cloudBoxResized => _get('cloudBoxResized');
  String get cloudBoxResizeScheduled => _get('cloudBoxResizeScheduled');
  String get cloudBoxDoesNotFit => _get('cloudBoxDoesNotFit');
  String get cloudBoxNoSubscription => _get('cloudBoxNoSubscription');
  String get cloudBoxConfirmPayment => _get('cloudBoxConfirmPayment');
  String get cloudBoxConfirmPaymentNote => _get('cloudBoxConfirmPaymentNote');
  String get cloudBoxPaymentFailed => _get('cloudBoxPaymentFailed');
  String get cloudBoxPaymentDetails => _get('cloudBoxPaymentDetails');
  String get cloudBoxCancel => _get('cloudBoxCancel');
  String get cloudBoxCancelSubtitle => _get('cloudBoxCancelSubtitle');
  String get cloudBoxCancelTitle => _get('cloudBoxCancelTitle');
  String get cloudBoxCancelBody => _get('cloudBoxCancelBody');
  String get cloudBoxCancelConfirm => _get('cloudBoxCancelConfirm');
  String get cloudBoxKeep => _get('cloudBoxKeep');
  String get cloudBoxCancelled => _get('cloudBoxCancelled');
  // ── end tray menu ──
  // ── CHAT-197..199: login vault, webhooks, automations ──
  String takeoverSaveLogin(String site) =>
      _get('takeoverSaveLogin').replaceAll('{site}', site);
  String get takeoverSaveLoginHelp => _get('takeoverSaveLoginHelp');
  String get loginVaultScanQr => _get('loginVaultScanQr');
  String get loginVaultPasteTotp => _get('loginVaultPasteTotp');
  String get loginVaultQrHint => _get('loginVaultQrHint');
  String get loginVaultQrNotTotp => _get('loginVaultQrNotTotp');
  String get loginVaultQrCameraError => _get('loginVaultQrCameraError');
  String loginVaultTotpRead(String name) =>
      _get('loginVaultTotpRead').replaceAll('{name}', name);
  String get webhookShowUrl => _get('webhookShowUrl');
  String get webhookUrlGone => _get('webhookUrlGone');
  String automationsIntroChat(String chat) =>
      _get('automationsIntroChat').replaceAll('{chat}', chat);
  String get automationsIntroAll => _get('automationsIntroAll');
  String get automationsThisChat => _get('automationsThisChat');
  String get automationsOffline => _get('automationsOffline');
  String get automationsEmpty => _get('automationsEmpty');
  String get automationsWaiting => _get('automationsWaiting');
  String get automationsHideFinished => _get('automationsHideFinished');
  String automationsShowFinished(int count) =>
      _get('automationsShowFinished').replaceAll('{count}', '$count');
  String get takeoverSaveLoginNotNow => _get('takeoverSaveLoginNotNow');
  // ── end CHAT-197..199 ──
  // ── feedback ──
  // ── end feedback ──
  // ── CHAT-299: in-chat voice call dock ──
  String get voiceDockListening => _get('voiceDockListening');
  String get voiceDockSpeaking => _get('voiceDockSpeaking');
  String get voiceDockThinking => _get('voiceDockThinking');
  String get voiceDockConnecting => _get('voiceDockConnecting');
  String get voiceDockEnding => _get('voiceDockEnding');
  String get voiceDockMuted => _get('voiceDockMuted');
  String get voiceDockFailed => _get('voiceDockFailed');
  String get voiceDockMute => _get('voiceDockMute');
  String get voiceDockUnmute => _get('voiceDockUnmute');
  String get voiceDockRecenter => _get('voiceDockRecenter');
  String get voiceCallSummary => _get('voiceCallSummary');
  String get voiceCallSummarizing => _get('voiceCallSummarizing');
  String get voiceCallSummaryFailed => _get('voiceCallSummaryFailed');
  String get voiceCallSent => _get('voiceCallSent');
  String get voiceCallPending => _get('voiceCallPending');
  String get voiceCallHandOver => _get('voiceCallHandOver');
  String get voiceCallYou => _get('voiceCallYou');
  String get voiceDockEndCall => _get('voiceDockEndCall');
  String get voiceDockClose => _get('voiceDockClose');
  // ── CHAT-303: create sidekicks ──
  String approvalCreateAgentsTitle(int count) =>
      _get('approvalCreateAgentsTitle').replaceAll('{count}', '$count');
  String get approvalCreateAgentsTitleOne =>
      _get('approvalCreateAgentsTitleOne');
  String approvalCreateAgentsAll(int count) =>
      _get('approvalCreateAgentsAll').replaceAll('{count}', '$count');
  String get approvalCreateAgentsOne => _get('approvalCreateAgentsOne');
  String get approvalCreateAgentsNo => _get('approvalCreateAgentsNo');
  String get approvalCreateAgentsFirstTask =>
      _get('approvalCreateAgentsFirstTask');
  String get approvalCreateAgentsConfirmed =>
      _get('approvalCreateAgentsConfirmed');
  // ── end CHAT-303 ──
  // ── CHAT-423: history of the memory ──
  String get memHistTitle => _get('memHistTitle');
  String get memHistOpen => _get('memHistOpen');
  String memHistOf(String title) =>
      _get('memHistOf').replaceAll('{title}', title);
  String get memHistWhoUser => _get('memHistWhoUser');
  String get memHistWhoAgent => _get('memHistWhoAgent');
  String get memHistWhoImport => _get('memHistWhoImport');
  String get memHistWhoUpkeep => _get('memHistWhoUpkeep');
  String get memHistWhoTakeover => _get('memHistWhoTakeover');
  String get memHistSourceVoice => _get('memHistSourceVoice');
  String get memHistSourceChat => _get('memHistSourceChat');
  String get memHistSourceNote => _get('memHistSourceNote');
  String get memHistAddedOne => _get('memHistAddedOne');
  String memHistAddedMany(int n) =>
      _get('memHistAddedMany').replaceAll('{n}', '$n');
  String get memHistChangedOne => _get('memHistChangedOne');
  String memHistChangedMany(int n) =>
      _get('memHistChangedMany').replaceAll('{n}', '$n');
  String get memHistEndedOne => _get('memHistEndedOne');
  String memHistEndedMany(int n) =>
      _get('memHistEndedMany').replaceAll('{n}', '$n');
  String get memHistRemovedOne => _get('memHistRemovedOne');
  String memHistRemovedMany(int n) =>
      _get('memHistRemovedMany').replaceAll('{n}', '$n');
  String memHistAlsoAdded(int n) =>
      _get('memHistAlsoAdded').replaceAll('{n}', '$n');
  String memHistAlsoChanged(int n) =>
      _get('memHistAlsoChanged').replaceAll('{n}', '$n');
  String memHistAlsoEnded(int n) =>
      _get('memHistAlsoEnded').replaceAll('{n}', '$n');
  String memHistAlsoRemoved(int n) =>
      _get('memHistAlsoRemoved').replaceAll('{n}', '$n');
  String get memHistNotesEdited => _get('memHistNotesEdited');
  String get memHistWentBack => _get('memHistWentBack');
  String get memHistStart => _get('memHistStart');
  String get memHistStartText => _get('memHistStartText');
  String memHistMoved(String place) =>
      _get('memHistMoved').replaceAll('{place}', place);
  String memHistAndMore(int n) =>
      _get('memHistAndMore').replaceAll('{n}', '$n');
  String memHistMore(String first, int n) =>
      _get('memHistMore').replaceAll('{first}', first).replaceAll('{n}', '$n');
  String get memHistDayUnknown => _get('memHistDayUnknown');
  String get memHistToday => _get('memHistToday');
  String get memHistYesterday => _get('memHistYesterday');
  String get memHistGoBackDay => _get('memHistGoBackDay');
  String get memHistEmptyTitle => _get('memHistEmptyTitle');
  String get memHistEmptyText => _get('memHistEmptyText');
  String get memHistOfflineTitle => _get('memHistOfflineTitle');
  String get memHistOfflineText => _get('memHistOfflineText');
  String get memHistOldHostText => _get('memHistOldHostText');
  String get memHistOldHostTitle => _get('memHistOldHostTitle');
  String get memHistErrorTitle => _get('memHistErrorTitle');
  String get memHistEntryErrorTitle => _get('memHistEntryErrorTitle');
  String get memHistTimeout => _get('memHistTimeout');
  String get memHistRetry => _get('memHistRetry');
  String get memHistEntryGone => _get('memHistEntryGone');
  String get memHistChoose => _get('memHistChoose');
  String get memHistEntryTitle => _get('memHistEntryTitle');
  String get memHistNew => _get('memHistNew');
  String get memHistBefore => _get('memHistBefore');
  String get memHistAfter => _get('memHistAfter');
  String get memHistNow => _get('memHistNow');
  String get memHistEnded => _get('memHistEnded');
  String get memHistDeleted => _get('memHistDeleted');
  String get memHistComesBack => _get('memHistComesBack');
  String get memHistGoesAway => _get('memHistGoesAway');
  String get memHistAfterwards => _get('memHistAfterwards');
  String get memHistNothingThere => _get('memHistNothingThere');
  String get memHistTakeBack => _get('memHistTakeBack');
  String get memHistTakeAllBack => _get('memHistTakeAllBack');
  String get memHistTakeThisBack => _get('memHistTakeThisBack');
  String get memHistTaken => _get('memHistTaken');
  String get memHistDone => _get('memHistDone');
  String get memHistDayDone => _get('memHistDayDone');
  String get memHistUndo => _get('memHistUndo');
  String get memHistUndone => _get('memHistUndone');
  String get memHistNothing => _get('memHistNothing');
  String get memHistKept => _get('memHistKept');
  String memHistDayAsk(String day) =>
      _get('memHistDayAsk').replaceAll('{day}', day);
  String get memHistDayText => _get('memHistDayText');
  String get memHistDayChanges => _get('memHistDayChanges');
  String get memHistDayNewer => _get('memHistDayNewer');
  String get memHistDayYes => _get('memHistDayYes');
  String get memHistCancel => _get('memHistCancel');
  String get memHistClose => _get('memHistClose');
  String get memHistCollisionTitle => _get('memHistCollisionTitle');
  String get memHistCollisionText => _get('memHistCollisionText');
  String get memHistUseOldOne => _get('memHistUseOldOne');
  String get memHistUseOldMany => _get('memHistUseOldMany');
  String get memHistKeepNow => _get('memHistKeepNow');
  String get memHistFileUser => _get('memHistFileUser');
  String get memHistFileMemory => _get('memHistFileMemory');
  String get memHistFileSoul => _get('memHistFileSoul');
  String get memHistFileAgents => _get('memHistFileAgents');
  String get memHistFileNames => _get('memHistFileNames');
  // ── end CHAT-423 ──
  // ── CHAT-423: memory screen ──
  String get memTitle => _get('memTitle');
  String get memRowSubtitle => _get('memRowSubtitle');
  String get memSearchHint => _get('memSearchHint');
  String memOfflineText(String name) =>
      _get('memOfflineText').replaceAll('{name}', name);
  String memOldHostText(String name) =>
      _get('memOldHostText').replaceAll('{name}', name);
  String get memErrorTitle => _get('memErrorTitle');
  String get memErrorUnknown => _get('memErrorUnknown');
  String get memEmptyTitle => _get('memEmptyTitle');
  String memEmptyText(String name) =>
      _get('memEmptyText').replaceAll('{name}', name);
  String memStale(String problem) =>
      _get('memStale').replaceAll('{problem}', problem);
  String get memPleaseCheck => _get('memPleaseCheck');
  String get memRecent => _get('memRecent');
  String get memShowLess => _get('memShowLess');
  String get memShowAll => _get('memShowAll');
  String get memNothingNew => _get('memNothingNew');
  String get memTopics => _get('memTopics');
  String get memOther => _get('memOther');
  String memSearchNone(String name, String query) =>
      _get('memSearchNone')
          .replaceAll('{name}', name)
          .replaceAll('{query}', query);
  String memUntil(String date) => _get('memUntil').replaceAll('{date}', date);
  String get memWhatIsNew => _get('memWhatIsNew');
  String get memQuestionOne => _get('memQuestionOne');
  String memQuestionMany(int n) =>
      _get('memQuestionMany').replaceAll('{n}', '$n');
  String get memFactOne => _get('memFactOne');
  String memFactMany(int n) => _get('memFactMany').replaceAll('{n}', '$n');
  String get memOldFactOne => _get('memOldFactOne');
  String memOldFactMany(int n) =>
      _get('memOldFactMany').replaceAll('{n}', '$n');
  String memChangedWhen(String when) =>
      _get('memChangedWhen').replaceAll('{when}', when);
  String get memJustNow => _get('memJustNow');
  String memMinutesAgo(int n) => _get('memMinutesAgo').replaceAll('{n}', '$n');
  String get memToday => _get('memToday');
  String get memYesterday => _get('memYesterday');
  String memDaysAgo(int n) => _get('memDaysAgo').replaceAll('{n}', '$n');
  String get memKindUpdated => _get('memKindUpdated');
  String get memKindMoved => _get('memKindMoved');
  String get memBothRight => _get('memBothRight');
  String get memReading => _get('memReading');
  String memReadingCount(String done, String total) =>
      _get('memReadingCount')
          .replaceAll('{done}', done)
          .replaceAll('{total}', total);
  String memReadingFailed(int n) =>
      _get('memReadingFailed').replaceAll('{n}', '$n');
  String get memSourceImport => _get('memSourceImport');
  String get memSourceUser => _get('memSourceUser');
  String get memTopicGoneTitle => _get('memTopicGoneTitle');
  String get memTopicGoneText => _get('memTopicGoneText');
  String get memTopicErrorTitle => _get('memTopicErrorTitle');
  String get memNothingCurrent => _get('memNothingCurrent');
  String get memResolved => _get('memResolved');
  String get memBothStay => _get('memBothStay');
  String get memOfflineNote => _get('memOfflineNote');
  String get memMoveTo => _get('memMoveTo');
  String memMovedTo(String title) =>
      _get('memMovedTo').replaceAll('{title}', title);
  String get memForgetAsk => _get('memForgetAsk');
  String get memForgetText => _get('memForgetText');
  String get memForget => _get('memForget');
  String get memForgotten => _get('memForgotten');
  String get memYouSaid => _get('memYouSaid');
  String get memNoSource => _get('memNoSource');
  String get memEdit => _get('memEdit');
  String get memMove => _get('memMove');
  String get memSave => _get('memSave');
  String get memEditHint => _get('memEditHint');
  // ── end CHAT-423 screen ──
  // ── pixel weather card ──
  String get pxwSunny => _get('pxwSunny');
  String get pxwClearNight => _get('pxwClearNight');
  String get pxwPartlyCloudy => _get('pxwPartlyCloudy');
  String get pxwCloudingOver => _get('pxwCloudingOver');
  String get pxwBrightSpells => _get('pxwBrightSpells');
  String get pxwMorningMist => _get('pxwMorningMist');
  String get pxwOvercast => _get('pxwOvercast');
  String get pxwFog => _get('pxwFog');
  String get pxwDrizzle => _get('pxwDrizzle');
  String get pxwRain => _get('pxwRain');
  String get pxwHeavyRain => _get('pxwHeavyRain');
  String get pxwSnow => _get('pxwSnow');
  String get pxwThunderstorm => _get('pxwThunderstorm');
  String pxwSunriseAt(String time) =>
      _get('pxwSunriseAt').replaceAll('{time}', time);
  String pxwSunsetAt(String time) =>
      _get('pxwSunsetAt').replaceAll('{time}', time);
  String get pxwSunrise => _get('pxwSunrise');
  String get pxwSunset => _get('pxwSunset');
  String get pxwFeelsLike => _get('pxwFeelsLike');
  String get pxwHumidity => _get('pxwHumidity');
  String get pxwWind => _get('pxwWind');
  String get pxwPrecipitation => _get('pxwPrecipitation');
  String get pxwNow => _get('pxwNow');
  String get pxwNoon => _get('pxwNoon');
  String get pxwToday => _get('pxwToday');
  String get pxwForecast => _get('pxwForecast');
  String get pxwNext24h => _get('pxwNext24h');
  String get pxwOpenDetails => _get('pxwOpenDetails');
  String get pxwAddToHome => _get('pxwAddToHome');
  String get pxwAddedToHome => _get('pxwAddedToHome');
  String get pxwAlreadyOnHome => _get('pxwAlreadyOnHome');
  String get pxwAddToHomeFailed => _get('pxwAddToHomeFailed');
  String get pxwNoData => _get('pxwNoData');
  String get pxwAsOf => _get('pxwAsOf');
  // ── end pixel weather card ──
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      ['en', 'de', 'es', 'fr', 'pt'].contains(locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      AppLocalizations(locale);

  @override
  bool shouldReload(covariant LocalizationsDelegate<AppLocalizations> old) =>
      false;
}
