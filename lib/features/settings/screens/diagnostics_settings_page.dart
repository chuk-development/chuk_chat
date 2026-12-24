// lib/features/settings/screens/diagnostics_settings_page.dart
import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/features/settings/widgets/settings_list_view.dart';
import 'package:flutter/services.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/core/network/api_config_service.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_service.dart';
import 'package:chuk_chat/features/settings/services/developer_options_service.dart';
import 'package:chuk_chat/core/diagnostics/diagnostics_log_service.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/core/platform/io_helper.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/shared/feedback/nice_snackbar.dart';
import 'package:share_plus/share_plus.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

class DeveloperOptionsPage extends StatefulWidget {
  const DeveloperOptionsPage({super.key});

  @override
  State<DeveloperOptionsPage> createState() => _DeveloperOptionsPageState();
}

class _DeveloperOptionsPageState extends State<DeveloperOptionsPage> {
  bool _loading = true;
  bool _developerOptionsEnabled = false;
  bool _enabled = false;
  bool _busy = false;
  String _logPreview = '';
  String? _logPath;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final developerEnabled = await DeveloperOptionsService.isEnabled();
    final enabled = await DiagnosticsLogService.isEnabled();
    final path = await DiagnosticsLogService.getLogFilePath();
    final preview = await DiagnosticsLogService.readRecentLogs(maxLines: 180);
    if (!mounted) return;
    setState(() {
      _developerOptionsEnabled = developerEnabled;
      _enabled = enabled;
      _logPath = path;
      _logPreview = preview;
      _loading = false;
    });
  }

  Future<void> _setDeveloperOptionsEnabled(bool value) async {
    setState(() => _busy = true);
    await DeveloperOptionsService.setEnabled(value);
    if (!value && _enabled) {
      await DiagnosticsLogService.setEnabled(false);
    }
    if (!value && DebugTrace.on) await DebugTrace.instance.setEnabled(false);
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);

    if (!mounted) return;
    final l = AppLocalizations.of(context)!;
    NiceSnackBar.show(
      context,
      value ? l.devOptionsEnabled : l.devOptionsDisabledMsg,
    );

    if (!value) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _setEnabled(bool value) async {
    setState(() => _busy = true);
    await DiagnosticsLogService.setEnabled(value);
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    final l = AppLocalizations.of(context)!;
    NiceSnackBar.show(
      context,
      value ? l.diagnosticsEnabled : l.diagnosticsDisabled,
    );
  }

  Future<void> _refreshLogs() async {
    setState(() => _busy = true);
    final path = await DiagnosticsLogService.getLogFilePath();
    final preview = await DiagnosticsLogService.readRecentLogs(maxLines: 180);
    if (!mounted) return;
    setState(() {
      _logPath = path;
      _logPreview = preview;
      _busy = false;
    });
  }

  Future<void> _copyRecentLogs() async {
    if (_logPreview.trim().isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _logPreview));
    if (!mounted) return;
    final l = AppLocalizations.of(context)!;
    NiceSnackBar.show(context, l.copiedRecentLogs);
  }

  Future<void> _copyFocusedModelMenuDebug() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final report = await DiagnosticsLogService.readModelMenuDebugReport();
      if (!mounted) return;
      final l = AppLocalizations.of(context)!;
      if (report.trim().isEmpty) {
        NiceSnackBar.show(context, l.noFocusedDebugData);
        setState(() => _busy = false);
        return;
      }
      await Clipboard.setData(ClipboardData(text: report));
      if (!mounted) return;
      NiceSnackBar.show(context, l.copiedFocusedDebug);
      setState(() => _busy = false);
    } catch (error, stack) {
      logUserError(error, stack, 'diagnostics');
      if (!mounted) return;
      setState(() => _busy = false);
      final l = AppLocalizations.of(context)!;
      NiceSnackBar.showError(
        context,
        l.failedFocusedDebug(describeError(context, error)),
      );
    }
  }

  Future<void> _copyApiBase() async {
    await Clipboard.setData(ClipboardData(text: ApiConfigService.apiBaseUrl));
    if (!mounted) return;
    NiceSnackBar.show(context, 'API base copied');
  }

  Future<void> _shareLogFile() async {
    final path = await DiagnosticsLogService.getLogFilePath();
    if (path == null) {
      if (!mounted) return;
      final l = AppLocalizations.of(context)!;
      NiceSnackBar.show(context, l.noDiagnosticsLog);
      return;
    }
    final file = File(path);
    if (!await file.exists()) {
      if (!mounted) return;
      final l = AppLocalizations.of(context)!;
      NiceSnackBar.show(context, l.diagnosticsLogNotFound);
      return;
    }

    try {
      await SharePlus.instance.share(
        ShareParams(files: [XFile(path)], subject: 'Chuk Chat diagnostics log'),
      );
    } catch (error, stack) {
      logUserError(error, stack, 'diagnostics share');
      if (!mounted) return;
      final l = AppLocalizations.of(context)!;
      NiceSnackBar.showError(
        context,
        l.failedToShareLog(describeError(context, error)),
      );
    }
  }

  Future<void> _clearLogs() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await DiagnosticsLogService.clearLogs();
      final path = await DiagnosticsLogService.getLogFilePath();
      final preview = await DiagnosticsLogService.readRecentLogs(maxLines: 180);
      if (!mounted) return;
      setState(() {
        _logPath = path;
        _logPreview = preview;
        _busy = false;
      });
      final l = AppLocalizations.of(context)!;
      NiceSnackBar.show(context, l.diagnosticsLogCleared);
    } catch (error, stack) {
      logUserError(error, stack, 'diagnostics');
      if (!mounted) return;
      setState(() => _busy = false);
      final l = AppLocalizations.of(context)!;
      NiceSnackBar.showError(
        context,
        l.failedToClearLog(describeError(context, error)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final m3 = theme.m3;
    final l = AppLocalizations.of(context)!;

    return FloatingPageScaffold(
      appBar: FloatingAppBar(title: Text(l.developerOptions)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SettingsListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                ExpressiveInfoCard(
                  text: 'Advanced options — mainly for debugging and support.',
                  icon: Icons.warning_amber_rounded,
                  tone: m3.warningContainer,
                ),
                const ExpressiveSectionHeader('Feature toggles'),
                ExpressiveGroup(
                  children: [
                    ExpressiveSwitchRow(
                      icon: Icons.developer_mode,
                      title: l.devOptionsToggle,
                      subtitle: l.devOptionsToggleSubtitle,
                      value: _developerOptionsEnabled,
                      onChanged: _busy ? null : _setDeveloperOptionsEnabled,
                    ),
                    ExpressiveSwitchRow(
                      icon: Icons.description_outlined,
                      title: l.enableDiagnosticsLogging,
                      subtitle: l.enableDiagnosticsSubtitle,
                      value: _enabled,
                      onChanged: _busy || !_developerOptionsEnabled
                          ? null
                          : _setEnabled,
                    ),
                    // CHAT-258: the live panel beside the chat. Per device,
                    // off by default; collects nothing while off.
                    ValueListenableBuilder<bool>(
                      valueListenable: DebugTrace.instance.enabled,
                      builder: (context, on, _) => ExpressiveSwitchRow(
                        icon: Icons.bug_report_outlined,
                        title: 'Debug panel',
                        subtitle:
                            'Live requests, timings, tool calls and errors '
                            'beside the chat (this device only)',
                        value: on,
                        onChanged: _busy || !_developerOptionsEnabled
                            ? null
                            : DebugTrace.instance.setEnabled,
                      ),
                    ),
                  ],
                ),
                // Agents only: the endpoint this build talks to, and the
                // full-log switch that only an Agents thread reads. Neither is
                // about one chat, so the gate stays on the build.
                if (agentsChatCore) ...[
                  const ExpressiveSectionHeader('Sidekicks'),
                  ExpressiveGroup(
                    children: [
                      ExpressiveRow(
                        icon: Icons.cloud_outlined,
                        title: 'API base',
                        subtitle: ApiConfigService.apiBaseUrl,
                        trailing: IconButton(
                          tooltip: 'Copy',
                          icon: const AppIcon(Icons.copy, size: 18),
                          onPressed: _copyApiBase,
                        ),
                      ),
                      // The same switch as Customization > Full log. Both
                      // drive [VerboseService], so they always agree.
                      ListenableBuilder(
                        listenable: VerboseService.instance,
                        builder: (context, _) => ExpressiveSwitchRow(
                          icon: Icons.receipt_long_outlined,
                          title: 'Verbose view',
                          subtitle:
                              'Show every command, tool call, and browser '
                              'action in an Agents thread',
                          value: VerboseService.instance.enabled,
                          onChanged: VerboseService.instance.setEnabled,
                        ),
                      ),
                    ],
                  ),
                ],
                const ExpressiveSectionHeader('Log file'),
                ExpressiveCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExpressiveField(
                        padding: const EdgeInsets.all(14),
                        child: SizedBox(
                          width: double.infinity,
                          child: SelectableText(
                            _logPath ?? l.notInitializedYet,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 13,
                              color: m3.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _busy || !_developerOptionsEnabled
                                ? null
                                : _refreshLogs,
                            icon: const AppIcon(Icons.refresh, size: 18),
                            label: Text(l.refresh),
                          ),
                          OutlinedButton.icon(
                            onPressed:
                                _busy ||
                                    !_developerOptionsEnabled ||
                                    _logPreview.isEmpty
                                ? null
                                : _copyRecentLogs,
                            icon: const AppIcon(Icons.copy, size: 18),
                            label: Text(l.copyRecent),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy || !_developerOptionsEnabled
                                ? null
                                : _copyFocusedModelMenuDebug,
                            icon: const AppIcon(
                              Icons.bug_report_outlined,
                              size: 18,
                            ),
                            label: Text(l.copyFocusedDebug),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy || !_developerOptionsEnabled
                                ? null
                                : _shareLogFile,
                            icon: const AppIcon(Icons.ios_share, size: 18),
                            label: Text(l.shareFile),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy || !_developerOptionsEnabled
                                ? null
                                : _clearLogs,
                            icon: AppIcon(
                              Icons.delete_outline,
                              size: 18,
                              color: cs.error,
                            ),
                            label: Text(
                              l.clear,
                              style: TextStyle(color: cs.error),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: cs.error,
                              side: BorderSide(
                                color: cs.error.withValues(alpha: 0.5),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const ExpressiveSectionHeader('Recent log lines'),
                ExpressiveCard(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 160),
                    child: SizedBox(
                      width: double.infinity,
                      child: SelectableText(
                        !_developerOptionsEnabled
                            ? l.devOptionsDisabledMsg
                            : _logPreview.isEmpty
                            ? l.noLogsYet
                            : _logPreview,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          height: 1.5,
                          color: m3.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
