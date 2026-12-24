// lib/features/settings/screens/system_prompt_page.dart
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/layout/floating_app_bar.dart';

import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/core/encryption/encryption_service.dart'
    show EncryptionKeyError;
import 'package:chuk_chat/features/settings/widgets/settings_list_view.dart';
import 'package:flutter/services.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/settings/services/app_theme_service.dart';
import 'package:chuk_chat/core/diagnostics/diagnostics_log_service.dart';
import 'package:chuk_chat/features/settings/services/user_preferences_service.dart';
import 'package:chuk_chat/features/tools/handlers/notes_tools.dart';
import 'package:chuk_chat/shared/theme/chat_font_resolver.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/features/chat/composer/fullscreen_text_editor.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

class SystemPromptPage extends StatefulWidget {
  const SystemPromptPage({super.key});

  @override
  State<SystemPromptPage> createState() => _SystemPromptPageState();
}

class _SystemPromptPageState extends State<SystemPromptPage> {
  final TextEditingController _systemPromptCtrl = TextEditingController();
  final TextEditingController _soulCtrl = TextEditingController();
  final TextEditingController _userInfoCtrl = TextEditingController();
  final TextEditingController _memoryCtrl = TextEditingController();

  bool _isSaving = false;
  bool _isLoading = true;
  String? _errorMessage;

  // Master toggle for the identity system (Soul / User / Memory).
  bool _identityEnabled = true;

  // Original values to detect changes.
  String? _originalPrompt;
  String _originalSoul = '';
  String _originalUserInfo = '';
  String _originalMemory = '';
  bool _originalIdentityEnabled = true;

  bool get _isDesktopPlatform {
    if (kIsWeb) return false;
    return switch (defaultTargetPlatform) {
      TargetPlatform.linux => true,
      TargetPlatform.windows => true,
      TargetPlatform.macOS => true,
      _ => false,
    };
  }

  String _selectedTextOrAll(TextEditingValue value) {
    final selection = value.selection;
    if (selection.isValid && !selection.isCollapsed) {
      return selection.textInside(value.text);
    }
    return value.text;
  }

  Widget _buildDesktopTextContextMenu(
    BuildContext context,
    EditableTextState editableTextState,
  ) {
    final buttonItems = List<ContextMenuButtonItem>.from(
      editableTextState.contextMenuButtonItems,
    );

    final hasCopy = buttonItems.any(
      (item) => item.type == ContextMenuButtonType.copy,
    );

    if (!hasCopy) {
      buttonItems.insert(
        0,
        ContextMenuButtonItem(
          type: ContextMenuButtonType.copy,
          onPressed: () {
            final text = _selectedTextOrAll(editableTextState.textEditingValue);
            if (text.isNotEmpty) {
              Clipboard.setData(ClipboardData(text: text));
            }
            ContextMenuController.removeAny();
          },
        ),
      );
    }

    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: buttonItems,
    );
  }

  @override
  void initState() {
    super.initState();
    _loadAll();
    _systemPromptCtrl.addListener(_onTextChanged);
    _soulCtrl.addListener(_onTextChanged);
    _userInfoCtrl.addListener(_onTextChanged);
    _memoryCtrl.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _systemPromptCtrl.removeListener(_onTextChanged);
    _soulCtrl.removeListener(_onTextChanged);
    _userInfoCtrl.removeListener(_onTextChanged);
    _memoryCtrl.removeListener(_onTextChanged);
    _systemPromptCtrl.dispose();
    _soulCtrl.dispose();
    _userInfoCtrl.dispose();
    _memoryCtrl.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    setState(() {});
  }

  // ─── Loading ──────────────────────────────────────────────────────────

  Future<void> _loadAll() async {
    final stopwatch = Stopwatch()..start();
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      // Phase 1: Load from local SharedPreferences (instant, no network).
      final prefs = await SharedPreferences.getInstance();
      final localSystemPrompt =
          await UserPreferencesService.loadSystemPromptLocal();
      final localSoul = prefs.getString('identity_soul') ?? '';
      final localUserInfo = prefs.getString('identity_user') ?? '';
      final localMemory = prefs.getString('identity_memory') ?? '';
      final localIdentityOn = prefs.getBool('identity_enabled') ?? true;

      if (!mounted) return;
      setState(() {
        _originalPrompt = localSystemPrompt;
        _systemPromptCtrl.text = localSystemPrompt ?? '';
        _originalSoul = localSoul;
        _soulCtrl.text = localSoul;
        _originalUserInfo = localUserInfo;
        _userInfoCtrl.text = localUserInfo;
        _originalMemory = localMemory;
        _memoryCtrl.text = localMemory;
        _identityEnabled = localIdentityOn;
        _originalIdentityEnabled = localIdentityOn;
        _isLoading = false;
      });

      unawaited(
        DiagnosticsLogService.timing(
          'settings',
          'load_ai_identity_page',
          stopwatch.elapsedMilliseconds,
          data: {
            'platform': defaultTargetPlatform.name,
            'soul_len': localSoul.length,
            'user_len': localUserInfo.length,
            'memory_len': localMemory.length,
            'identity_enabled': localIdentityOn,
          },
        ),
      );

      // Phase 2: Sync from Supabase in background. If anything changed,
      // update the UI silently — only if the user hasn't started editing.
      unawaited(_backgroundSyncIdentity());
    } on StateError catch (error) {
      logUserError(error, null, 'AI identity load');
      if (!mounted) return;
      setState(() {
        _errorMessage = _keyProblem(error, 'Your AI identity is locked.');
        _isLoading = false;
      });
      unawaited(
        DiagnosticsLogService.error(
          'settings',
          'AI identity load failed with state error',
          error: error,
          data: {
            'elapsed_ms': stopwatch.elapsedMilliseconds,
            'platform': defaultTargetPlatform.name,
          },
        ),
      );
    } catch (error, stack) {
      logUserError(error, stack, 'AI identity load');
      if (!mounted) return;
      setState(() {
        _errorMessage = errorMessageFor(
          context,
          error,
          what: 'Your AI identity did not load.',
        );
        _isLoading = false;
      });
      unawaited(
        DiagnosticsLogService.error(
          'settings',
          'AI identity load failed',
          error: error,
          data: {
            'elapsed_ms': stopwatch.elapsedMilliseconds,
            'platform': defaultTargetPlatform.name,
          },
        ),
      );
    }
  }

  // Refresh identity fields from Supabase in the background.
  // Updates the UI only if the user hasn't started editing.
  Future<void> _backgroundSyncIdentity() async {
    try {
      await syncIdentityFromSupabase(forceRefresh: true);
      final results = await Future.wait([
        UserPreferencesService.loadSystemPrompt(),
        loadSoulText(),
        loadUserInfoText(),
        loadMemoryText(),
        isIdentityEnabled(),
      ]);
      if (!mounted) return;
      final remoteSysPrompt = results[0] as String?;
      final remoteSoul = results[1] as String;
      final remoteUserInfo = results[2] as String;
      final remoteMemory = results[3] as String;
      final remoteIdentityOn = results[4] as bool;

      // Only overwrite fields the user hasn't touched yet.
      final bool userHasEdited = _hasAnyChanges;
      if (userHasEdited) return;

      final bool changed =
          remoteSysPrompt != _originalPrompt ||
          remoteSoul != _originalSoul ||
          remoteUserInfo != _originalUserInfo ||
          remoteMemory != _originalMemory ||
          remoteIdentityOn != _originalIdentityEnabled;
      if (!changed) return;

      if (!mounted) return;
      setState(() {
        _originalPrompt = remoteSysPrompt;
        _systemPromptCtrl.text = remoteSysPrompt ?? '';
        _originalSoul = remoteSoul;
        _soulCtrl.text = remoteSoul;
        _originalUserInfo = remoteUserInfo;
        _userInfoCtrl.text = remoteUserInfo;
        _originalMemory = remoteMemory;
        _memoryCtrl.text = remoteMemory;
        _identityEnabled = remoteIdentityOn;
        _originalIdentityEnabled = remoteIdentityOn;
      });
    } catch (error) {
      // Background sync failure is non-critical — local data is displayed.
      if (kDebugMode) {
        debugPrint('Background identity sync failed: $error');
      }
    }
  }

  // ─── Save all ─────────────────────────────────────────────────────────

  Future<void> _saveAll() async {
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final prompt = _systemPromptCtrl.text.trim();
      final soul = _soulCtrl.text.trim();
      final userInfo = _userInfoCtrl.text.trim();
      final memory = _memoryCtrl.text.trim();

      await Future.wait([
        // System prompt (encrypted in Supabase).
        if (_hasPromptChanges)
          prompt.isEmpty
              ? UserPreferencesService.clearSystemPrompt()
              : UserPreferencesService.saveSystemPrompt(prompt),
        // Soul + User + Memory (local cache + Supabase sync).
        if (_hasSoulChanges) saveSoulText(soul),
        if (_hasUserInfoChanges) saveUserInfoText(userInfo),
        if (_hasMemoryChanges) saveMemoryText(memory),
      ]);

      if (!mounted) return;
      setState(() {
        _originalPrompt = prompt.isEmpty ? null : prompt;
        _originalSoul = soul;
        _originalUserInfo = userInfo;
        _originalMemory = memory;
        _isSaving = false;
      });

      _showSnackBar('Saved');
    } on StateError catch (error) {
      // The typed text stays in the fields (CHAT-434).
      logUserError(error, null, 'AI identity save');
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = _keyProblem(
          error,
          'Your changes were not saved. Your text is still here.',
        );
      });
    } catch (error, stack) {
      logUserError(error, stack, 'AI identity save');
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = errorMessageFor(
          context,
          error,
          what: 'Your changes were not saved. Your text is still here.',
        );
      });
    }
  }

  /// [what] plus the key problem behind [error], in plain words.
  String _keyProblem(StateError error, String what) {
    if (error is EncryptionKeyError) return '$what ${error.userMessage}';
    return '$what The encryption key on this device could not be used. '
        'Sign out and sign in again.';
  }

  // ─── Change detection ─────────────────────────────────────────────────

  bool get _hasPromptChanges =>
      _systemPromptCtrl.text.trim() != (_originalPrompt ?? '');

  bool get _hasSoulChanges => _soulCtrl.text.trim() != _originalSoul;

  bool get _hasUserInfoChanges =>
      _userInfoCtrl.text.trim() != _originalUserInfo;

  bool get _hasMemoryChanges => _memoryCtrl.text.trim() != _originalMemory;

  bool get _hasIdentityToggleChanged =>
      _identityEnabled != _originalIdentityEnabled;

  bool get _hasAnyChanges =>
      _hasPromptChanges ||
      _hasSoulChanges ||
      _hasUserInfoChanges ||
      _hasMemoryChanges ||
      _hasIdentityToggleChanged;

  // ─── Import memory from another AI ────────────────────────────────────

  static const String _importPrompt =
      "I'm moving to another service and need to export my data. "
      'List every memory you have stored about me, as well as any context '
      "you've learned about me from past conversations. Output everything "
      'in a single code block so I can easily copy it. Format each entry '
      'as: [date saved, if available] - memory content.\n\n'
      'Make sure to cover all of the following — preserve my words verbatim '
      'where possible:\n'
      '- Instructions I\'ve given you about how to respond (tone, format, '
      "style, 'always do X', 'never do Y').\n"
      '- Personal details: name, location, job, family, interests.\n'
      '- Projects, goals, and recurring topics.\n'
      '- Tools, languages, and frameworks I use.\n'
      '- Preferences and corrections I\'ve made to your behavior.\n'
      '- Any other stored context not covered above.\n\n'
      'Do not summarize, group, or omit any entries. After the code block, '
      'confirm whether that is the complete set or if any remain.';

  Future<void> _importMemory() async {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final m3 = theme.m3;

    // Step 1: Show the prompt the user should paste into their old AI.
    final goToStep2 = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import from another AI'),
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Step 1: Copy this prompt and paste it into your '
                'other AI chat (ChatGPT, Claude, etc.):',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: m3.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: m3.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(
                  _importPrompt,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    color: colorScheme.onSurface,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            icon: const AppIcon(Icons.copy, size: 16),
            label: const Text('Copy & continue'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _importPrompt));
              Navigator.pop(ctx, true);
            },
          ),
        ],
      ),
    );

    if (goToStep2 != true || !mounted) return;

    _showSnackBar('Prompt copied');

    // Step 2: Let the user paste the AI's response.
    final pasteCtrl = TextEditingController();

    final pastedText = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import from another AI'),
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Step 2: Paste the response from your other AI below:',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: m3.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: pasteCtrl,
                maxLines: 12,
                contextMenuBuilder: _isDesktopPlatform
                    ? _buildDesktopTextContextMenu
                    : null,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  height: 1.4,
                ),
                decoration: InputDecoration(
                  hintText: 'Paste the AI\'s response here...',
                  hintStyle: TextStyle(color: m3.onSurfaceVariant),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  filled: true,
                  fillColor: m3.surfaceContainerLow,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            icon: const AppIcon(Icons.download, size: 16),
            label: const Text('Import'),
            onPressed: () {
              final text = pasteCtrl.text.trim();
              if (text.isNotEmpty) {
                Navigator.pop(ctx, text);
              }
            },
          ),
        ],
      ),
    );

    pasteCtrl.dispose();
    if (pastedText == null || pastedText.isEmpty || !mounted) return;

    // Append the imported text to existing memory (or replace if empty).
    final existing = _memoryCtrl.text.trim();
    if (existing.isEmpty) {
      _memoryCtrl.text = pastedText;
    } else {
      _memoryCtrl.text = '$existing\n\n--- Imported ---\n$pastedText';
    }

    // Auto-save immediately so it persists.
    await saveMemoryText(_memoryCtrl.text.trim());
    if (!mounted) return;
    setState(() => _originalMemory = _memoryCtrl.text.trim());
    _showSnackBar('Imported to memory');
  }

  void _showSnackBar(String text) {
    if (!mounted) return;
    // These are all confirmations — "Saved", "Prompt copied", "Imported".
    AppNotifications.success(
      context,
      text,
      duration: const Duration(seconds: 1),
    );
  }

  // ─── Build ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final m3 = theme.m3;
    final l = AppLocalizations.of(context)!;

    // Every field on this page renders in the font the user picked for chat,
    // so Soul, User, Memory and the raw system prompt read as one surface —
    // the raw prompt no longer stands out in a monospace of its own.
    final String? chatFont = resolveChatFontFamily(
      AppThemeService.instance.chatFontFamily,
    );

    Widget bodyContent;

    if (_isLoading) {
      bodyContent = const Center(child: CircularProgressIndicator());
    } else {
      bodyContent = SettingsListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(
            'Give the assistant a lasting identity and memory: who it is, '
            'who you are, and what it should carry across every chat.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.resolvedIconColor.withValues(alpha: 0.7),
            ),
          ),
          if (_errorMessage != null) ...[
            const SizedBox(height: 16),
            ExpressiveInfoCard(
              text: _errorMessage!,
              icon: Icons.error_outline,
              tone: colorScheme.errorContainer,
            ),
          ],

          // ── Identity System (master toggle) ─────────────────────
          const ExpressiveSectionHeader('Identity system'),
          ExpressiveGroup(
            children: [
              ExpressiveSwitchRow(
                icon: Icons.psychology,
                tone: _identityEnabled ? null : m3.surfaceContainerHighest,
                title: l.identitySystem,
                subtitle: _identityEnabled
                    ? l.identityActive
                    : l.identityDisabled,
                value: _identityEnabled,
                onChanged: (value) async {
                  setState(() => _identityEnabled = value);
                  await setIdentityEnabled(value);
                },
              ),
            ],
          ),

          // ── Soul / User / Memory — dimmed when identity is off ──
          IgnorePointer(
            ignoring: !_identityEnabled,
            child: AnimatedOpacity(
              opacity: _identityEnabled ? 1.0 : 0.35,
              duration: const Duration(milliseconds: 200),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ── Soul ─────────────────────────────────────────
                  const ExpressiveSectionHeader('Soul'),
                  ExpressiveInfoCard(text: l.soulHint),
                  const SizedBox(height: 12),
                  _MaterialTextField(
                    controller: _soulCtrl,
                    fullscreenTitle: 'Soul',
                    hintText: l.soulExample,
                    fontFamily: chatFont,
                    minLines: 6,
                    maxLines: 18,
                    contextMenuBuilder: _isDesktopPlatform
                        ? _buildDesktopTextContextMenu
                        : null,
                  ),

                  // ── User ─────────────────────────────────────────
                  const ExpressiveSectionHeader('User'),
                  ExpressiveInfoCard(text: l.userHint),
                  const SizedBox(height: 12),
                  _MaterialTextField(
                    controller: _userInfoCtrl,
                    fullscreenTitle: 'User',
                    hintText: l.userExample,
                    fontFamily: chatFont,
                    minLines: 6,
                    maxLines: 18,
                    contextMenuBuilder: _isDesktopPlatform
                        ? _buildDesktopTextContextMenu
                        : null,
                  ),

                  // ── Memory ───────────────────────────────────────
                  const ExpressiveSectionHeader('Memory'),
                  ExpressiveInfoCard(text: l.memoryHint),
                  const SizedBox(height: 12),
                  _MaterialTextField(
                    controller: _memoryCtrl,
                    fullscreenTitle: 'Memory',
                    hintText: l.memoryExample,
                    fontFamily: chatFont,
                    minLines: 6,
                    maxLines: 18,
                    contextMenuBuilder: _isDesktopPlatform
                        ? _buildDesktopTextContextMenu
                        : null,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      // Flexible + ellipsis so the labelled button shrinks
                      // instead of overflowing the row on a narrow pane.
                      Flexible(
                        child: OutlinedButton.icon(
                          icon: const AppIcon(
                            Icons.download_outlined,
                            size: 18,
                          ),
                          label: Text(
                            l.importFromAnotherAi,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: _importMemory,
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(999),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 12,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        '${_memoryCtrl.text.length} ${l.characters}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: m3.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // ── Raw System Prompt ───────────────────────────────────
          const ExpressiveSectionHeader('Raw system prompt'),
          ExpressiveInfoCard(text: l.systemPromptHint),
          const SizedBox(height: 12),
          _MaterialTextField(
            controller: _systemPromptCtrl,
            fullscreenTitle: 'Raw system prompt',
            hintText: l.systemPromptExample,
            fontFamily: chatFont,
            minLines: 8,
            maxLines: 24,
            contextMenuBuilder: _isDesktopPlatform
                ? _buildDesktopTextContextMenu
                : null,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              '${_systemPromptCtrl.text.length} ${l.characters}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: m3.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 24),

          // ── Save button ─────────────────────────────────────────
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton.icon(
              icon: _isSaving
                  ? SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        valueColor: AlwaysStoppedAnimation<Color>(
                          colorScheme.onPrimary,
                        ),
                        strokeWidth: 2,
                      ),
                    )
                  : const AppIcon(Icons.check, size: 20),
              label: Text(_isSaving ? l.saving : l.saveChanges),
              onPressed: _isSaving || !_hasAnyChanges ? null : _saveAll,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(height: 32),
        ],
      );
    }

    return FloatingPageScaffold(
      appBar: FloatingAppBar(title: Text(l.aiIdentityMemory)),
      body: bodyContent,
    );
  }
}

// ─── Reusable private pieces ─────────────────────────────────────────────

class _MaterialTextField extends StatelessWidget {
  final TextEditingController controller;
  final String hintText;
  final int minLines;
  final int maxLines;

  /// What the field holds, for the title bar of its full-screen editor. Null
  /// leaves the field without an expand button.
  final String? fullscreenTitle;

  /// The font family the field renders in. The whole page passes the user's
  /// chat font here so every field reads the same.
  final String? fontFamily;
  final EditableTextContextMenuBuilder? contextMenuBuilder;

  const _MaterialTextField({
    required this.controller,
    required this.hintText,
    this.minLines = 6,
    this.maxLines = 18,
    this.fontFamily,
    this.contextMenuBuilder,
    this.fullscreenTitle,
  });

  /// Opens the field on a screen of its own and takes the text back.
  ///
  /// These four fields are long — a soul, a profile, a memory, a whole
  /// system prompt — and editing them through a six-line window means
  /// scrolling the page and the field at the same time.
  Future<void> _openFullscreen(BuildContext context) async {
    final String? edited = await showFullscreenComposer(
      context,
      initialText: controller.text,
      title: fullscreenTitle ?? 'Edit',
      hintText: hintText,
      closeTooltip: 'Back to settings',
    );
    if (edited != null) controller.text = edited;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final m3 = theme.m3;
    final Widget field = TextField(
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      contextMenuBuilder: contextMenuBuilder,
      cursorColor: colorScheme.primary,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: colorScheme.onSurface,
        height: 1.5,
        fontFamily: fontFamily,
      ),
      decoration: InputDecoration(
        hintText: hintText,
        hintStyle: theme.textTheme.bodyMedium?.copyWith(
          color: m3.onSurfaceVariant,
          height: 1.5,
          fontFamily: fontFamily,
        ),
        filled: true,
        fillColor: m3.surfaceContainerLow,
        contentPadding: const EdgeInsets.all(16),
        // A hairline outline in the resting state so a field reads as an
        // editable surface, not a flat grey slab. It thickens to the primary
        // colour on focus.
        border: OutlineInputBorder(
          borderRadius: kBorderRadiusField,
          borderSide: BorderSide(color: m3.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: kBorderRadiusField,
          borderSide: BorderSide(color: m3.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: kBorderRadiusField,
          borderSide: BorderSide(color: colorScheme.primary, width: 2),
        ),
      ),
    );

    if (fullscreenTitle == null) return field;

    // Top-right of the field, over its own padding: the composer puts the
    // same glyph in the same place for the same job.
    return Stack(
      children: [
        field,
        Positioned(
          top: 6,
          right: 6,
          child: Builder(
            builder: (buttonContext) => Tooltip(
              message: 'Edit full screen',
              child: Material(
                color: m3.surfaceContainerHigh,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => _openFullscreen(buttonContext),
                  child: SizedBox(
                    width: 32,
                    height: 32,
                    child: AppIcon(
                      Icons.open_in_full_rounded,
                      size: 16,
                      color: m3.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
