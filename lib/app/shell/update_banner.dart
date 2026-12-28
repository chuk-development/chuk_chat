// lib/app/shell/update_banner.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:chuk_chat/app/bootstrap/app_updater.dart';
import 'package:chuk_chat/app/bootstrap/update_check_service.dart';
import 'package:chuk_chat/app/bootstrap/update_installer.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

String _title(AppLocalizations l, UpdateStatus status) =>
    switch (status.phase) {
      UpdatePhase.idle => l.updateBannerTitle,
      UpdatePhase.permission => l.updatePermission,
      UpdatePhase.downloading => l.updateDownloading,
      UpdatePhase.ready => l.updateReady,
      UpdatePhase.installing => l.updateInstalling,
      UpdatePhase.restart => l.updateInstalled,
      UpdatePhase.failed => l.updateFailed,
    };

String _detail(AppLocalizations l, UpdateInfo info, UpdateStatus status) =>
    switch (status.phase) {
      UpdatePhase.idle || UpdatePhase.installing =>
        'v${info.latestVersion} \u00b7 ${info.channel.label}',
      UpdatePhase.permission => l.updatePermissionHint,
      UpdatePhase.downloading => '${(status.progress * 100).round()} %',
      UpdatePhase.ready => l.updateReadyHint,
      UpdatePhase.restart => l.updateRestartHint,
      UpdatePhase.failed => switch (status.failure) {
        UpdateFailure.download => l.updateFailedDownload,
        UpdateFailure.checksum => l.updateFailedChecksum,
        UpdateFailure.install || null => l.updateFailedInstall,
      },
    };

/// The state of the update in one line, for a badge.
String updateStatusText(
  AppLocalizations l,
  UpdateInfo info,
  UpdateStatus status,
) => '${_title(l, status)} \u00b7 ${_detail(l, info, status)}';

/// A compact banner shown in the sidebar when a new app version is available.
/// It names the release channel (Stable or Nightly) of the offered version.
/// A tap does the next step: download, install, restart ([AppUpdater]).
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, this.updater});

  /// A test gives its own; the app uses [AppUpdater.instance].
  final AppUpdater? updater;

  static const Key bannerKey = ValueKey('update-banner');
  static const Key versionKey = ValueKey('update-banner-version');
  static const Key progressKey = ValueKey('update-banner-progress');

  @override
  Widget build(BuildContext context) {
    final updater = this.updater ?? AppUpdater.instance;
    return ValueListenableBuilder<UpdateInfo?>(
      valueListenable: UpdateCheckService.updateAvailable,
      builder: (context, info, _) {
        if (info == null) return const SizedBox.shrink();
        return ValueListenableBuilder<UpdateStatus>(
          valueListenable: updater.status,
          builder: (context, status, _) =>
              _buildBanner(context, info, status, updater),
        );
      },
    );
  }

  Widget _buildBanner(
    BuildContext context,
    UpdateInfo info,
    UpdateStatus status,
    AppUpdater updater,
  ) {
    final theme = Theme.of(context);
    final l =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final failed = status.phase == UpdatePhase.failed;
    final accent = failed ? theme.colorScheme.error : theme.colorScheme.primary;
    final bg = theme.brightness == Brightness.dark
        ? accent.withValues(alpha: 0.12)
        : accent.withValues(alpha: 0.08);
    final borderColor = accent.withValues(alpha: 0.3);
    final command = status.command;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16.0, 4.0, 16.0, 4.0),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: bannerKey,
          borderRadius: BorderRadius.circular(10),
          onTap: status.isBusy ? null : updater.advance,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: borderColor, width: 0.5),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    AppIcon(
                      failed
                          ? Icons.error_outline
                          : Icons.system_update_outlined,
                      size: 18,
                      color: accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _title(l, status),
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.onSurface,
                              fontSize: 12,
                            ),
                          ),
                          Text(
                            _detail(l, info, status),
                            key: versionKey,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (command != null)
                      _action(
                        theme,
                        icon: Icons.content_copy,
                        tooltip: l.updateCopyCommand,
                        onPressed: () => _copyCommand(context, l, command),
                      )
                    else if (failed)
                      _action(
                        theme,
                        icon: Icons.open_in_new,
                        tooltip: l.updateOpenInBrowser,
                        onPressed: UpdateCheckService.launchDownload,
                      ),
                    if (status.phase != UpdatePhase.installing)
                      _action(
                        theme,
                        icon: Icons.close,
                        tooltip: l.updateDismiss,
                        onPressed: updater.dismiss,
                      ),
                  ],
                ),
                if (status.isBusy) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    key: progressKey,
                    value: status.phase == UpdatePhase.downloading
                        ? status.progress
                        : null,
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(2),
                    color: accent,
                    backgroundColor: accent.withValues(alpha: 0.2),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _action(
    ThemeData theme, {
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: SizedBox(
      width: 24,
      height: 24,
      child: IconButton(
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(),
        iconSize: 16,
        tooltip: tooltip,
        onPressed: onPressed,
        icon: AppIcon(
          icon,
          color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
        ),
      ),
    ),
  );

  void _copyCommand(BuildContext context, AppLocalizations l, String command) {
    unawaited(Clipboard.setData(ClipboardData(text: command)));
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(l.updateCommandCopied)));
  }
}
