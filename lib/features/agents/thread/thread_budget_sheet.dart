import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/agents/services/agents_permissions_service.dart';
import 'package:chuk_chat/features/agents/widgets/agent_control_panel.dart'
    show WeeklyBudgetField;

/// "Change budget": the agent's weekly budget field in a sheet, the same
/// field the details pane shows. The host's answer fills it; a new value
/// applies from the next task.
Future<void> showThreadBudgetSheet(BuildContext context, String agentId) async {
  final AgentsPermissionsService service = AgentsPermissionsService.instance;
  service.attach();
  unawaited(service.refresh(agentId));
  final ThemeData theme = Theme.of(context);
  final AppLocalizations? l = AppLocalizations.of(context);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: theme.colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(36)),
    ),
    builder: (BuildContext sheetContext) => Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.viewInsetsOf(sheetContext).bottom,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          key: const ValueKey<String>('agents-budget-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              l?.budgetWeeklyLabel ?? 'Weekly budget',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            WeeklyBudgetField(agentId: agentId, service: service),
          ],
        ),
      ),
    ),
  );
}
