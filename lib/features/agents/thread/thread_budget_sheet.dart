import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/agents/services/agents_permissions_service.dart';
import 'package:chuk_chat/features/agents/widgets/agent_control_panel.dart'
    show WeeklyBudgetField;
import 'package:chuk_chat/shared/components/app_sheet.dart';

/// "Change budget": the agent's weekly budget field in a sheet, the same
/// field the details pane shows. The host's answer fills it; a new value
/// applies from the next task.
Future<void> showThreadBudgetSheet(BuildContext context, String agentId) async {
  final AgentsPermissionsService service = AgentsPermissionsService.instance;
  service.attach();
  unawaited(service.refresh(agentId));
  final AppLocalizations? l = AppLocalizations.of(context);
  await showAppSheet<void>(
    context,
    title: l?.budgetWeeklyLabel ?? 'Weekly budget',
    builder: (_) => KeyedSubtree(
      key: const ValueKey<String>('agents-budget-sheet'),
      child: WeeklyBudgetField(agentId: agentId, service: service),
    ),
  );
}
