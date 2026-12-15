import 'package:flutter/material.dart';

import 'package:chuk_chat/features/workspaces/models/workspace_model.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/features/workspaces/widgets/workspace_common_widgets.dart';

class WorkspaceTabScaffold extends StatelessWidget {
  const WorkspaceTabScaffold({
    super.key,
    required this.workspace,
    required this.controller,
    required this.files,
    required this.chats,
    required this.settings,
    required this.filesIcon,
    this.actions,
    this.floatingActionButton,
  });
  final Workspace workspace;
  final TabController controller;
  final Widget files, chats, settings;
  final IconData filesIcon;
  final List<Widget>? actions;
  final Widget? floatingActionButton;

  @override
  Widget build(BuildContext context) {
    final displayColor = workspace.displayColor;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Tab tab(IconData icon, String label, [int count = 0]) => Tab(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(icon, size: 18),
          const SizedBox(width: 6),
          Text(label),
          if (count > 0)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: WorkspaceCountBadge(count: count, color: displayColor),
            ),
        ],
      ),
    );
    return FloatingPageScaffold(
      appBar: FloatingAppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: displayColor.withValues(alpha: isDark ? 0.2 : 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: AppIcon(
                workspace.displayIcon,
                color: displayColor,
                size: 16,
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(workspace.name, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        leading: FloatingHeaderButton(
          icon: Icons.arrow_back_rounded,
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: () => Navigator.pop(context),
        ),
        actions: actions,
        bottom: TabBar(
          controller: controller,
          indicatorColor: displayColor,
          labelColor: displayColor,
          tabs: [
            tab(filesIcon, 'Files', workspace.fileCount),
            tab(Icons.chat_bubble_outline, 'Chats', workspace.chatCount),
            tab(Icons.settings_outlined, 'Settings'),
          ],
        ),
      ),
      body: TabBarView(
        controller: controller,
        children: [files, chats, settings],
      ),
      floatingActionButton: floatingActionButton,
    );
  }
}
