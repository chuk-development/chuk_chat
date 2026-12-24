// Merge note: upstream's page (Scaffold + FloatingAppBar, Material dropdowns)
// is kept over Agents's ExpressiveScreen, in both builds. The one Agents
// addition is the "Full log" switch, with FEATURE_AGENTS on only: it decides
// what the host's thread shows, so it is a setting only that build has.
// Agents had also deleted upstream's auto-title rows and the Downloads row
// because its product has neither; the merged app has both, so they stay.
// lib/features/settings/screens/customization_page.dart
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/composer/busy_mode_setting.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';

import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/features/settings/services/device_crawl_setting.dart';
import 'package:chuk_chat/app/shell/device_crawl_switch.dart';
import 'package:chuk_chat/features/settings/widgets/settings_list_view.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/app/shell/app_shell_config.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/settings/screens/download_settings_page.dart';
import 'package:chuk_chat/core/diagnostics/diagnostics_log_service.dart';
import 'package:chuk_chat/core/notifications/local_notifications.dart';
import 'package:chuk_chat/core/notifications/push_service.dart';
import 'package:chuk_chat/shared/theme/chat_font_resolver.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/chat/services/title_generation_service.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/shared/expressive/connected_group.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/features/settings/services/tool_detail_service.dart';
import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/settings/services/computer_in_chats_setting.dart';
import 'package:chuk_chat/features/settings/services/workspaces_setting.dart';

class CustomizationPage extends StatefulWidget {
  final AppShellConfig config;

  const CustomizationPage({super.key, required this.config});

  @override
  State<CustomizationPage> createState() => _CustomizationPageState();
}

class _CustomizationPageState extends State<CustomizationPage> {
  late bool _selectedAutoSendVoiceTranscription;
  late bool _selectedShowReasoningTokens;
  late bool _selectedShowModelInfo;
  late bool _selectedShowTps;
  late double _selectedChatFontSize;
  late String _selectedChatFontFamily;
  late double _selectedUiScale;
  // AI context state
  late bool _selectedIncludeRecentImagesInHistory;
  late bool _selectedIncludeAllImagesInHistory;
  late bool _selectedIncludeReasoningInHistory;
  late bool _selectedIncludeToolResultsInHistory;
  // Language selection state
  late String _selectedLocale;

  /// The languages the picker offers, in the order it shows them.
  static const Map<String, String> _localeNames = <String, String>{
    'en': 'English',
    'de': 'Deutsch',
    'es': 'Español',
    'fr': 'Français',
    'pt': 'Português',
  };
  // Auto title generation state
  bool _autoGenerateTitles = false;
  bool _isLoadingTitleSetting = true;
  bool _hasCustomPrompt = false;
  final TextEditingController _promptController = TextEditingController();
  bool _isPromptExpanded = false;
  // Answer text in OS notifications. Default on (CHAT-128).
  bool _notificationAnswerPreview = true;
  bool _isLoadingNotificationPreview = true;

  /// True while a write is in flight. The switch is locked meanwhile, so two
  /// quick toggles can never land out of order and leave previews on while
  /// the switch shows off.
  bool _isSavingNotificationPreview = false;

  @override
  void initState() {
    super.initState();
    _selectedAutoSendVoiceTranscription =
        widget.config.autoSendVoiceTranscription;
    _selectedShowReasoningTokens = widget.config.showReasoningTokens;
    _selectedShowModelInfo = widget.config.showModelInfo;
    _selectedShowTps = widget.config.showTps;
    _selectedChatFontSize = widget.config.chatFontSize.clamp(
      kMinChatFontSize,
      kMaxChatFontSize,
    );
    _selectedChatFontFamily =
        kSupportedChatFontFamilies.contains(widget.config.chatFontFamily)
        ? widget.config.chatFontFamily
        : kDefaultChatFontFamily;
    _selectedUiScale = widget.config.uiScale.clamp(kMinUiScale, kMaxUiScale);
    _selectedIncludeRecentImagesInHistory =
        widget.config.includeRecentImagesInHistory;
    _selectedIncludeAllImagesInHistory =
        widget.config.includeAllImagesInHistory;
    _selectedIncludeReasoningInHistory =
        widget.config.includeReasoningInHistory;
    _selectedIncludeToolResultsInHistory =
        widget.config.includeToolResultsInHistory;
    // Fall back to English if a previously stored locale is no longer offered.
    _selectedLocale =
        AppLocalizations.supportedLocales.any(
          (l) => l.languageCode == widget.config.uiLocale,
        )
        ? widget.config.uiLocale
        : 'en';
    _loadAutoTitleSetting();
    _loadNotificationPreviewSetting();
  }

  Future<void> _loadNotificationPreviewSetting() async {
    // A failed read shows off (the safe side) and still enables the switch.
    bool enabled = false;
    try {
      enabled = await LocalNotifications.answerPreviewEnabled();
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Answer preview setting read failed: ${error.runtimeType}');
      }
    }
    if (!mounted) return;
    setState(() {
      _notificationAnswerPreview = enabled;
      _isLoadingNotificationPreview = false;
    });
  }

  Future<void> _setNotificationPreview(bool value) async {
    if (_isSavingNotificationPreview) return;
    final bool previous = _notificationAnswerPreview;
    setState(() {
      _notificationAnswerPreview = value;
      _isSavingNotificationPreview = true;
    });
    try {
      await LocalNotifications.setAnswerPreviewEnabled(value);
      if (mounted) setState(() => _isSavingNotificationPreview = false);
    } catch (error) {
      if (!mounted) return;
      // Show the stored state again, so the switch never claims a value
      // that was not saved.
      setState(() {
        _notificationAnswerPreview = previous;
        _isSavingNotificationPreview = false;
      });
      if (kDebugMode) {
        debugPrint('Answer preview setting write failed: ${error.runtimeType}');
      }
      final AppLocalizations? l = AppLocalizations.of(context);
      AppNotifications.error(
        context,
        l?.settingSaveFailed ?? 'Could not save the setting',
        actionLabel: l?.errActionTryAgain,
        onAction: () => _setNotificationPreview(value),
      );
    }
  }

  Future<void> _loadAutoTitleSetting() async {
    final stopwatch = Stopwatch()..start();
    try {
      // Load local cache first to keep page transitions smooth.
      final values = await Future.wait<dynamic>([
        TitleGenerationService.isEnabled(),
        TitleGenerationService.getSystemPrompt(),
      ]);
      final enabled = values[0] as bool;
      final prompt = values[1] as String;
      final hasCustom =
          prompt.trim() != TitleGenerationService.defaultSystemPrompt.trim();
      if (!mounted) return;

      setState(() {
        _autoGenerateTitles = enabled;
        _hasCustomPrompt = hasCustom;
        _promptController.text = prompt;
        _isLoadingTitleSetting = false;
      });

      unawaited(
        DiagnosticsLogService.timing(
          'settings',
          'load_customization_page_title_settings_local',
          stopwatch.elapsedMilliseconds,
          data: {
            'platform': Theme.of(context).platform.name,
            'auto_generate_titles': enabled,
            'has_custom_prompt': hasCustom,
          },
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoadingTitleSetting = false;
      });
      unawaited(
        DiagnosticsLogService.warning(
          'settings',
          'Failed to load customization title settings locally',
          data: {'error': error.toString()},
        ),
      );
    }

    // Pull from remote after first paint so navigation remains responsive.
    unawaited(_refreshAutoTitleSettingFromSupabase());
  }

  Future<void> _refreshAutoTitleSettingFromSupabase() async {
    final stopwatch = Stopwatch()..start();
    try {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await TitleGenerationService.syncSettingsFromSupabase(
        forceRefresh: false,
      );
      final values = await Future.wait<dynamic>([
        TitleGenerationService.isEnabled(),
        TitleGenerationService.getSystemPrompt(),
      ]);
      final enabled = values[0] as bool;
      final prompt = values[1] as String;
      final hasCustom =
          prompt.trim() != TitleGenerationService.defaultSystemPrompt.trim();
      if (!mounted) return;

      setState(() {
        _autoGenerateTitles = enabled;
        _hasCustomPrompt = hasCustom;
        // Avoid clobbering in-progress edits while the prompt editor is open.
        if (!_isPromptExpanded) {
          _promptController.text = prompt;
        }
      });

      unawaited(
        DiagnosticsLogService.timing(
          'settings',
          'refresh_customization_page_title_settings_remote',
          stopwatch.elapsedMilliseconds,
          data: {
            'platform': Theme.of(context).platform.name,
            'auto_generate_titles': enabled,
            'has_custom_prompt': hasCustom,
          },
        ),
      );
    } catch (error) {
      unawaited(
        DiagnosticsLogService.warning(
          'settings',
          'Remote customization title settings refresh failed',
          data: {'error': error.toString()},
        ),
      );
    }
  }

  Future<void> _saveSystemPrompt() async {
    final bool hasCustom;
    try {
      await TitleGenerationService.setSystemPrompt(_promptController.text);
      hasCustom = await TitleGenerationService.hasCustomSystemPrompt();
    } catch (error, stack) {
      // The typed prompt stays in the field (CHAT-434).
      if (!mounted) return;
      showErrorNotice(
        context,
        error,
        stack: stack,
        what: 'The title prompt was not saved. Your text is still here.',
        onRetry: _saveSystemPrompt,
      );
      return;
    }
    if (mounted) {
      setState(() {
        _hasCustomPrompt = hasCustom;
      });
      AppNotifications.show(
        context,
        AppLocalizations.of(context)?.systemPromptSaved ??
            'System prompt saved',
        duration: Duration(seconds: 2),
      );
    }
  }

  Future<void> _resetSystemPrompt() async {
    await TitleGenerationService.resetSystemPrompt();
    if (mounted) {
      setState(() {
        _hasCustomPrompt = false;
        _promptController.text = TitleGenerationService.defaultSystemPrompt;
      });
      AppNotifications.show(
        context,
        AppLocalizations.of(context)?.systemPromptResetToDefault ??
            'System prompt reset to default',
        duration: Duration(seconds: 2),
      );
    }
  }

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final m3 = theme.m3;
    final l = AppLocalizations.of(context)!;

    return FloatingPageScaffold(
      appBar: FloatingAppBar(title: Text(l.customization)),
      body: SettingsListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          // The top: what a normal user sets here (bead chuk_chat-pjom,
          // docs/SETTINGS_ORDER.md): language, notifications, text size.
          // Everything else sits in the closed "Advanced" fold below.
          // Language.
          ExpressiveSectionHeader(l.language),
          ExpressiveGroup(
            children: [
              ExpressiveRow(
                icon: Icons.language,
                title: l.language,
                subtitle: l.languageSubtitle,
                trailing: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    icon: const AppIcon(Icons.keyboard_arrow_down_rounded),
                    value: _selectedLocale,
                    dropdownColor: m3.surfaceContainerHigh,
                    borderRadius: kBorderRadiusMenu,
                    focusColor: Colors.transparent,
                    items: [
                      for (final MapEntry<String, String> entry
                          in _localeNames.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                    ],
                    onChanged: (String? value) {
                      if (value != null && value != _selectedLocale) {
                        setState(() {
                          _selectedLocale = value;
                        });
                        widget.config.setUiLocale(value);
                      }
                    },
                  ),
                ),
              ),
            ],
          ),

          // Notifications: answer text in the OS toast (default on), and a
          // line on how to get push when this phone has none.
          ExpressiveSectionHeader(l.notificationsSection),
          ValueListenableBuilder<PushChannel>(
            valueListenable: PushService.instance.channel,
            builder: (BuildContext context, PushChannel channel, Widget? _) =>
                ExpressiveGroup(
                  children: [
                    ExpressiveSwitchRow(
                      icon: Icons.notifications_outlined,
                      title: l.notificationAnswerPreview,
                      subtitle: l.notificationAnswerPreviewSubtitle,
                      value: _notificationAnswerPreview,
                      onChanged:
                          _isLoadingNotificationPreview ||
                              _isSavingNotificationPreview
                          ? null
                          : _setNotificationPreview,
                    ),
                    if (channel == PushChannel.unavailable)
                      ExpressiveRow(
                        icon: Icons.notifications_off_outlined,
                        title: l.notificationPushUnavailable,
                        subtitle: l.notificationPushUnavailableSubtitle,
                      ),
                  ],
                ),
          ),

          if (DeviceCrawlSetting.supported) ...[
            ExpressiveSectionHeader(l.toolWebSearch),
            const ExpressiveGroup(children: [DeviceCrawlSwitch()]),
          ],

          // Workspaces: a setting, off by default (no build flag).
          ExpressiveSectionHeader(l.workspaces),
          ExpressiveGroup(
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: WorkspacesSetting.instance,
                builder: (BuildContext context, bool enabled, Widget? _) =>
                    ExpressiveSwitchRow(
                      icon: Icons.folder_outlined,
                      title: l.workspacesEnable,
                      subtitle: l.workspacesEnableSubtitle,
                      value: enabled,
                      onChanged: (bool value) => unawaited(
                        WorkspacesSetting.instance.setEnabled(value),
                      ),
                    ),
              ),
            ],
          ),

          // The user's computer in normal chats (docs/agents/BOX_FOR_CHATS.md):
          // only the Agents build pairs computers.
          if (kFeatureAgents) ...[
            ExpressiveSectionHeader(l.computerInChats),
            ExpressiveGroup(
              children: [
                ValueListenableBuilder<ComputerInChatsChoice>(
                  valueListenable: ComputerInChatsSetting.instance,
                  builder: (context, choice, _) => ExpressiveSwitchRow(
                    icon: Icons.cloud_outlined,
                    title: l.computerInChatsCloud,
                    subtitle: l.computerInChatsCloudSubtitle,
                    value: choice.cloud,
                    onChanged: (bool value) => unawaited(
                      ComputerInChatsSetting.instance.setCloud(value),
                    ),
                  ),
                ),
                ValueListenableBuilder<ComputerInChatsChoice>(
                  valueListenable: ComputerInChatsSetting.instance,
                  builder: (context, choice, _) => ExpressiveSwitchRow(
                    icon: Icons.computer_outlined,
                    title: l.computerInChatsPc,
                    subtitle: l.computerInChatsPcSubtitle,
                    value: choice.pc,
                    onChanged: (bool value) =>
                        unawaited(ComputerInChatsSetting.instance.setPc(value)),
                  ),
                ),
              ],
            ),
          ],

          // Typography.
          const ExpressiveSectionHeader('Typography'),
          ExpressiveGroup(
            children: [
              ExpressiveCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _CardLabel(
                      title: l.chatFontSize,
                      subtitle: l.chatFontSizeSubtitle,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Slider(
                            value: _selectedChatFontSize,
                            min: kMinChatFontSize,
                            max: kMaxChatFontSize,
                            divisions: (kMaxChatFontSize - kMinChatFontSize)
                                .round(),
                            label:
                                '${_selectedChatFontSize.toStringAsFixed(0)} pt',
                            onChanged: (double value) {
                              setState(() {
                                _selectedChatFontSize = value;
                              });
                            },
                            onChangeEnd: (double value) {
                              widget.config.setChatFontSize(value);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 56,
                          child: Text(
                            '${_selectedChatFontSize.toStringAsFixed(0)} pt',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              color: cs.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),

          ExpressiveAdvancedSection(
            title: l.settingsAdvanced,
            children: [
              // Voice transcription.
              ExpressiveSectionHeader(l.voiceTranscription),
              ExpressiveGroup(
                children: [
                  ExpressiveSwitchRow(
                    icon: Icons.mic_outlined,
                    title: l.autoSendVoice,
                    subtitle: l.autoSendVoiceSubtitle,
                    value: _selectedAutoSendVoiceTranscription,
                    onChanged: (bool value) {
                      setState(() {
                        _selectedAutoSendVoiceTranscription = value;
                      });
                      widget.config.setAutoSendVoiceTranscription(value);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ExpressiveInfoCard(text: l.autoSendVoiceInfo),

              // What Enter does while a reply runs (queue or steer).
              const ComposerBusyModeSetting(),

              // Message display (toggles only; typography is its own section).
              ExpressiveSectionHeader(l.messageDisplay),
              ExpressiveGroup(
                children: [
                  ExpressiveSwitchRow(
                    icon: Icons.psychology_alt_outlined,
                    title: l.showReasoningTokens,
                    subtitle: l.showReasoningTokensSubtitle,
                    value: _selectedShowReasoningTokens,
                    onChanged: (bool value) {
                      setState(() {
                        _selectedShowReasoningTokens = value;
                      });
                      widget.config.setShowReasoningTokens(value);
                    },
                  ),
                  ExpressiveSwitchRow(
                    icon: Icons.info_outline,
                    title: l.showModelInfo,
                    subtitle: l.showModelInfoSubtitle,
                    value: _selectedShowModelInfo,
                    onChanged: (bool value) {
                      setState(() {
                        _selectedShowModelInfo = value;
                      });
                      widget.config.setShowModelInfo(value);
                    },
                  ),
                  const _ToolDetailRow(),
                  ExpressiveSwitchRow(
                    icon: Icons.speed_outlined,
                    title: l.showTps,
                    subtitle: l.showTpsSubtitle,
                    value: _selectedShowTps,
                    onChanged: (bool value) {
                      setState(() {
                        _selectedShowTps = value;
                      });
                      widget.config.setShowTps(value);
                    },
                  ),
                ],
              ),

              // The chat font (also on the Theme page).
              ExpressiveSectionHeader(l.themeFonts),
              ExpressiveGroup(
                children: [
                  ExpressiveCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _CardLabel(
                          title: l.chatFontFamily,
                          subtitle: l.chatFontFamilySubtitle,
                        ),
                        const SizedBox(height: 10),
                        ExpressiveField(
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              icon: const AppIcon(
                                Icons.keyboard_arrow_down_rounded,
                              ),
                              value: _selectedChatFontFamily,
                              isExpanded: true,
                              dropdownColor: m3.surfaceContainerHigh,
                              borderRadius: kBorderRadiusMenu,
                              // The default focus tint is a full-bleed
                              // rectangle drawn behind the rounded
                              // container — it is what makes a focused
                              // dropdown look square. The container
                              // already carries the shape.
                              focusColor: Colors.transparent,
                              items: kSupportedChatFontFamilies
                                  .map(
                                    (id) => DropdownMenuItem<String>(
                                      value: id,
                                      child: Text(_fontFamilyLabel(id, l)),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (String? value) {
                                if (value == null ||
                                    value == _selectedChatFontFamily) {
                                  return;
                                }
                                setState(() {
                                  _selectedChatFontFamily = value;
                                });
                                widget.config.setChatFontFamily(value);
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        ExpressiveField(
                          padding: const EdgeInsets.all(14),
                          child: SizedBox(
                            width: double.infinity,
                            child: Text(
                              l.fontSizePreview,
                              style: TextStyle(
                                color: cs.onSurface,
                                fontSize: _selectedChatFontSize,
                                fontFamily: resolveChatFontFamily(
                                  _selectedChatFontFamily,
                                ),
                                height: 1.38,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              // UI scale.
              ExpressiveSectionHeader(l.uiScale),
              ExpressiveGroup(
                children: [
                  ExpressiveCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _CardLabel(
                          title: l.uiScalePercentage(
                            (_selectedUiScale * 100).round().toString(),
                          ),
                          subtitle: l.uiScaleSubtitle,
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Slider(
                                value: _selectedUiScale,
                                min: kMinUiScale,
                                max: kMaxUiScale,
                                // 5% steps across the 80%-150% range => 14 divisions.
                                divisions: 14,
                                label: '${(_selectedUiScale * 100).round()}%',
                                onChanged: (double value) {
                                  setState(() {
                                    _selectedUiScale = value;
                                  });
                                },
                                onChangeEnd: (double value) {
                                  widget.config.setUiScale(value);
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 56,
                              child: Text(
                                '${(_selectedUiScale * 100).round()}%',
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  color: cs.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Builder(
                          builder: (context) {
                            const List<double> presets = <double>[
                              0.8,
                              1.0,
                              1.2,
                            ];
                            return ConnectedGroup(
                              labels: <String>[
                                for (final double preset in presets)
                                  '${(preset * 100).round()}%',
                              ],
                              // A free slider value between the presets lights
                              // no segment.
                              selected: presets.indexWhere(
                                (preset) =>
                                    (_selectedUiScale - preset).abs() < 0.001,
                              ),
                              onSelected: (int i) {
                                final double preset = presets[i];
                                setState(() {
                                  _selectedUiScale = preset;
                                });
                                widget.config.setUiScale(preset);
                              },
                              margin: EdgeInsets.zero,
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              // AI context.
              ExpressiveSectionHeader(l.aiContext),
              ExpressiveInfoCard(text: l.aiContextInfo),
              const SizedBox(height: 8),
              ExpressiveGroup(
                children: [
                  ExpressiveSwitchRow(
                    icon: Icons.image_outlined,
                    title: l.recentImagesInContext,
                    subtitle: l.recentImagesInContextSubtitle,
                    value: _selectedIncludeRecentImagesInHistory,
                    onChanged: (bool value) {
                      setState(() {
                        _selectedIncludeRecentImagesInHistory = value;
                      });
                      widget.config.setIncludeRecentImagesInHistory(value);
                    },
                  ),
                  ExpressiveSwitchRow(
                    icon: Icons.photo_library_outlined,
                    title: l.allImagesInContext,
                    subtitle: l.allImagesInContextSubtitle,
                    value: _selectedIncludeAllImagesInHistory,
                    onChanged: (bool value) {
                      setState(() {
                        _selectedIncludeAllImagesInHistory = value;
                      });
                      widget.config.setIncludeAllImagesInHistory(value);
                    },
                  ),
                  ExpressiveSwitchRow(
                    icon: Icons.psychology_outlined,
                    title: l.reasoningInContext,
                    subtitle: l.reasoningInContextSubtitle,
                    value: _selectedIncludeReasoningInHistory,
                    onChanged: (bool value) {
                      setState(() {
                        _selectedIncludeReasoningInHistory = value;
                      });
                      widget.config.setIncludeReasoningInHistory(value);
                    },
                  ),
                  ExpressiveSwitchRow(
                    icon: Icons.build_outlined,
                    title: l.toolResultsInContext,
                    subtitle: l.toolResultsInContextSubtitle,
                    value: _selectedIncludeToolResultsInHistory,
                    onChanged: (bool value) {
                      setState(() {
                        _selectedIncludeToolResultsInHistory = value;
                      });
                      widget.config.setIncludeToolResultsInHistory(value);
                    },
                  ),
                ],
              ),

              // AGENTS: whether a thread shows every command, MCP call and browser
              // step, or just the answer (docs/PRODUCT_PHILOSOPHY.md). Default off.
              // Agents put this where it had deleted upstream's auto-title rows;
              // the merged app keeps both, so it sits next to them instead.
              // Only an Agents thread reads it (the relay transport and the thread
              // view); a chuk_chat chat in the same build shows its tool calls as
              // it always did. So it stays an Agents-build row, and says whose
              // threads it changes.
              if (agentsChatCore) ExpressiveSectionHeader('Detail'),
              if (agentsChatCore)
                ListenableBuilder(
                  listenable: VerboseService.instance,
                  builder: (context, _) => ExpressiveGroup(
                    children: [
                      ExpressiveSwitchRow(
                        icon: Icons.terminal_outlined,
                        title: 'Full log',
                        subtitle:
                            'Show every command, tool call and browser step in an '
                            'Agents thread, not just the answer.',
                        value: VerboseService.instance.enabled,
                        onChanged: (bool value) =>
                            VerboseService.instance.setEnabled(value),
                      ),
                    ],
                  ),
                ),

              // Downloads: nav row into DownloadSettingsPage.
              ExpressiveSectionHeader(l.downloads),
              ExpressiveGroup(
                children: [
                  ExpressiveRow(
                    icon: Icons.folder_outlined,
                    title: l.downloads,
                    subtitle: l.downloadsSubtitle,
                    trailing: AppIcon(
                      Icons.chevron_right,
                      size: 20,
                      color: m3.onSurfaceVariant,
                    ),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const DownloadSettingsPage(),
                        ),
                      );
                    },
                  ),
                ],
              ),

              // Auto chat titles.
              ExpressiveSectionHeader(l.chatTitles),
              ExpressiveGroup(
                children: [
                  ExpressiveSwitchRow(
                    icon: Icons.auto_awesome_outlined,
                    title: l.autoGenerateTitles,
                    subtitle: l.autoGenerateTitlesSubtitle,
                    value: _isLoadingTitleSetting ? false : _autoGenerateTitles,
                    onChanged: _isLoadingTitleSetting
                        ? null
                        : (bool value) async {
                            setState(() {
                              _autoGenerateTitles = value;
                            });
                            await TitleGenerationService.setEnabled(value);
                          },
                  ),
                  if (_autoGenerateTitles && !_isLoadingTitleSetting)
                    ..._systemPromptEditor(l),
                ],
              ),
              const SizedBox(height: 8),
              ExpressiveInfoCard(text: l.titleGenInfo),
            ],
          ),

          // Image generation is now handled via tool calling (generate_image tool)
        ],
      ),
    );
  }

  String _fontFamilyLabel(String id, AppLocalizations l) {
    switch (id) {
      case kChatFontFamilySystem:
        return l.fontFamilySystem;
      case kChatFontFamilyInter:
        return l.fontFamilyInter;
      case kChatFontFamilyMerriweather:
        return l.fontFamilyMerriweather;
      case kChatFontFamilyJetBrainsMono:
        return l.fontFamilyJetBrainsMono;
      case kChatFontFamilyArimo:
      default:
        return l.fontFamilyArimo;
    }
  }

  /// The prompt editor is two tiles of the same group: the row that opens it,
  /// and the editor itself once it is open.
  List<Widget> _systemPromptEditor(AppLocalizations l) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final m3 = theme.m3;

    return [
      ExpressiveRow(
        icon: Icons.edit_note,
        title: l.titleGenerationPrompt,
        subtitle: _hasCustomPrompt ? l.usingCustomPrompt : l.usingDefaultPrompt,
        trailing: AppIcon(
          _isPromptExpanded ? Icons.expand_less : Icons.expand_more,
          color: m3.onSurfaceVariant,
        ),
        onTap: () {
          setState(() {
            _isPromptExpanded = !_isPromptExpanded;
          });
        },
      ),
      if (_isPromptExpanded)
        ExpressiveCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'System prompt used to generate titles:',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: m3.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _promptController,
                maxLines: 6,
                style: TextStyle(
                  color: cs.onSurface,
                  fontFamily: 'monospace',
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: _resetSystemPrompt,
                    icon: const AppIcon(Icons.restore, size: 18),
                    label: Text(l.reset),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _saveSystemPrompt,
                    icon: const AppIcon(Icons.save, size: 18),
                    label: Text(l.save),
                  ),
                ],
              ),
            ],
          ),
        ),
    ];
  }
}

/// Title and explanation at the top of a card that is not a row.
class _CardLabel extends StatelessWidget {
  const _CardLabel({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: theme.colorScheme.onSurface,
          ),
        ),
        if (subtitle?.isNotEmpty ?? false) ...[
          const SizedBox(height: 2),
          Text(
            subtitle!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.m3.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

/// "Tool detail": Compact / Standard / Detailed / Verbose, how much of a
/// turn's tool work the chat shows (`ToolDetailService`).
class _ToolDetailRow extends StatelessWidget {
  const _ToolDetailRow();

  static String _label(AppLocalizations l, ToolDetailMode mode) {
    final (String key, String english) = switch (mode) {
      ToolDetailMode.compact => ('modeCompact', 'Compact'),
      ToolDetailMode.standard => ('modeStandard', 'Standard'),
      ToolDetailMode.detailed => ('modeDetailed', 'Detailed'),
      ToolDetailMode.verbose => ('modeVerbose', 'Verbose'),
    };
    final String text = l.toolActivityText(key);
    return text.startsWith('toolActivity_') ? english : text;
  }

  static String _text(AppLocalizations l, String key, String english) {
    final String text = l.toolActivityText(key);
    return text.startsWith('toolActivity_') ? english : text;
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = AppLocalizations.of(context)!;
    final ThemeData theme = Theme.of(context);
    return ValueListenableBuilder<ToolDetailMode>(
      valueListenable: ToolDetailService.instance,
      builder: (BuildContext context, ToolDetailMode mode, _) => ExpressiveRow(
        key: const ValueKey<String>('tool-detail-row'),
        icon: Icons.terminal_outlined,
        title: _text(l, 'toolDetail', 'Tool detail'),
        subtitle: _text(
          l,
          'toolDetailSubtitle',
          'How much of the tool work the chat shows',
        ),
        trailing: DropdownButtonHideUnderline(
          child: DropdownButton<ToolDetailMode>(
            key: const ValueKey<String>('tool-detail-dropdown'),
            icon: const AppIcon(Icons.keyboard_arrow_down_rounded),
            value: mode,
            dropdownColor: theme.m3.surfaceContainerHigh,
            borderRadius: kBorderRadiusMenu,
            focusColor: Colors.transparent,
            items: <DropdownMenuItem<ToolDetailMode>>[
              for (final ToolDetailMode m in ToolDetailMode.values)
                DropdownMenuItem<ToolDetailMode>(
                  value: m,
                  child: Text(_label(l, m)),
                ),
            ],
            onChanged: (ToolDetailMode? value) {
              if (value != null) ToolDetailService.instance.setMode(value);
            },
          ),
        ),
      ),
    );
  }
}
