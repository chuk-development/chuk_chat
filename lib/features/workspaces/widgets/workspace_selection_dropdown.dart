// lib/features/workspaces/widgets/workspace_selection_dropdown.dart
import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:chuk_chat/features/workspaces/models/workspace_model.dart';
import 'package:chuk_chat/features/workspaces/services/workspace_storage_service.dart';
import 'package:chuk_chat/features/chat/composer/composer_targets.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

class WorkspaceSelectionDropdown extends StatefulWidget {
  final String? selectedWorkspaceId;
  final ValueChanged<String?> onWorkspaceSelected;
  final FocusNode textFieldFocusNode;

  const WorkspaceSelectionDropdown({
    super.key,
    required this.selectedWorkspaceId,
    required this.onWorkspaceSelected,
    required this.textFieldFocusNode,
  });

  @override
  State<WorkspaceSelectionDropdown> createState() =>
      _WorkspaceSelectionDropdownState();
}

class _WorkspaceSelectionDropdownState
    extends State<WorkspaceSelectionDropdown> {
  List<Workspace> _projects = [];
  StreamSubscription<void>? _projectChangesSubscription;

  @override
  void initState() {
    super.initState();
    // Use cached data immediately - don't trigger network on every chat switch
    _loadProjects();
    _projectChangesSubscription = WorkspaceStorageService.changes.listen((_) {
      _loadProjects();
    });
  }

  @override
  void dispose() {
    _projectChangesSubscription?.cancel();
    super.dispose();
  }

  void _loadProjects() {
    if (mounted) {
      setState(() {
        _projects = WorkspaceStorageService.activeProjects;
      });
    }
  }

  Workspace? get _selectedProject {
    if (widget.selectedWorkspaceId == null) return null;
    try {
      return _projects.firstWhere((p) => p.id == widget.selectedWorkspaceId);
    } catch (_) {
      return null;
    }
  }

  bool get _hasProject => _selectedProject != null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final iconFgColor = theme.resolvedIconColor;
    final bgColor = theme.scaffoldBackgroundColor;
    final selectedProject = _selectedProject;
    // The composer's own targets: a round one with nothing picked, the pill
    // with the name of the workspace in use. The menu button takes the tap.
    final Widget buttonContent = IgnorePointer(
      child: selectedProject == null
          ? const ComposerIconTarget(
              icon: Icons.folder_outlined,
              iconSize: 20,
              label: 'Workspace',
              filled: true,
              onTap: null,
            )
          : ComposerPill(
              leading: AppIcon(
                selectedProject.displayIcon,
                size: 18,
                color: selectedProject.displayColor,
              ),
              label: selectedProject.name,
              maxLabelWidth: 120,
              onTap: null,
            ),
    );

    return PopupMenuButton<String?>(
      color: bgColor,
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 280),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: iconFgColor.withValues(alpha: 0.2), width: 1.5),
      ),
      onCanceled: () => widget.textFieldFocusNode.requestFocus(),
      onSelected: (value) {
        if (kDebugMode) {
          debugPrint('[ProjectDropdown] Selected: $value');
        }
        widget.textFieldFocusNode.requestFocus();
        // Convert empty string back to null for "No Workspace"
        final workspaceId = (value == null || value.isEmpty) ? null : value;
        widget.onWorkspaceSelected(workspaceId);
      },
      itemBuilder: (context) {
        final items = <PopupMenuEntry<String?>>[];

        // "No Workspace" option - use empty string instead of null
        items.add(
          PopupMenuItem<String?>(
            value: '',
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                AppIcon(
                  Icons.folder_off_outlined,
                  color: iconFgColor.withValues(alpha: 0.5),
                  size: 18,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'No Workspace',
                    style: TextStyle(
                      color: !_hasProject
                          ? iconFgColor
                          : iconFgColor.withValues(alpha: 0.7),
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
                if (!_hasProject)
                  AppIcon(Icons.check, color: iconFgColor, size: 18),
              ],
            ),
          ),
        );

        if (_projects.isNotEmpty) {
          items.add(const PopupMenuDivider(height: 8));

          // Workspace options
          for (final workspace in _projects) {
            final isSelected = widget.selectedWorkspaceId == workspace.id;
            final pColor = workspace.displayColor;
            items.add(
              PopupMenuItem<String?>(
                value: workspace.id,
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    // Color dot
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: pColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: AppIcon(
                        workspace.displayIcon,
                        size: 14,
                        color: pColor,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            workspace.name,
                            style: TextStyle(
                              color: isSelected
                                  ? iconFgColor
                                  : iconFgColor.withValues(alpha: 0.8),
                              fontSize: 14,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${workspace.fileCount} files, ${workspace.chatCount} chats',
                            style: TextStyle(
                              fontSize: 11,
                              color: iconFgColor.withValues(alpha: 0.4),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isSelected)
                      AppIcon(Icons.check, color: pColor, size: 18),
                  ],
                ),
              ),
            );
          }
        } else {
          // No workspaces yet
          items.add(
            PopupMenuItem<String?>(
              enabled: false,
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'No workspaces yet',
                style: TextStyle(
                  color: iconFgColor.withValues(alpha: 0.5),
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          );
        }

        return items;
      },
      child: buttonContent,
    );
  }
}
