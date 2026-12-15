/// Manage a room's members (§16.1): remove one, add an agent from the
/// roster, and set whether the agents may answer each other.
///
/// There is no member ceiling — a room takes as many agents as the roster
/// holds — so Add is never disabled by a count. The one bound left is the floor:
/// a room of one is not a room, so Remove is disabled at two members.
///
/// The sheet is a pure view over what it is given: the room and the candidates
/// (roster agents not already in it). Add/remove go out through callbacks; the
/// caller updates the room source and tells the host.
///
/// Everything below the title scrolls. The sheet carries two lists — the
/// members and the candidates to add — and a bare `Column` of rows ran off the
/// bottom of a short phone as soon as a room had a handful of members. One
/// `Flexible` `ListView` holds both sections, and its bottom padding carries
/// the keyboard inset so the last row stays reachable while a keyboard is up.
/// That matters more now that a room has no member ceiling at all.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/icons/icon_map.dart';

import 'package:chuk_chat/shared/expressive/agent_face.dart';
import 'package:chuk_chat/features/agents/models/agents_agent.dart';
import 'package:chuk_chat/features/agents/models/agents_room.dart';
import 'package:chuk_chat/features/agents/hosts/agents_host_tag.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';

class RoomMembersSheet extends StatelessWidget {
  const RoomMembersSheet({
    super.key,
    required this.room,
    required this.candidates,
    required this.onAdd,
    required this.onRemove,
    this.onAgentToAgentChanged,
    this.blockedReason,
  });

  /// Why a candidate cannot join this group (CHAT-177 phase 2), or null.
  /// A blocked candidate is shown without the add button, with the reason.
  final String? Function(AgentsAgent candidate)? blockedReason;

  final AgentsRoom room;

  /// Roster agents not already in the room, offered to add.
  final List<AgentsAgent> candidates;

  final void Function(AgentsRoomMember member) onAdd;
  final void Function(String agentId) onRemove;

  /// Reports a flip of the room's "agents can reply to each other" policy
  /// (`agent_to_agent`). The caller updates the room source and tells the host;
  /// a null callback leaves the switch visible but inert.
  final ValueChanged<bool>? onAgentToAgentChanged;

  bool get _atMinimum => room.members.length <= 2;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final double keyboard = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(room.name, style: theme.textTheme.titleMedium),
                ),
                Text(
                  '${room.members.length} members',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ListView(
                // The keyboard inset rides at the bottom of the scroll view:
                // the candidate list can sit under an open keyboard.
                padding: EdgeInsets.only(bottom: keyboard),
                children: [
                  ExpressiveGroup(
                    children: [
                      ExpressiveSwitchRow(
                        key: const ValueKey<String>('room-agent-to-agent'),
                        title: 'Agents can reply to each other',
                        subtitle: 'With this off, they only answer you.',
                        value: room.agentToAgent,
                        onChanged: onAgentToAgentChanged,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text('Members', style: theme.textTheme.labelLarge),
                  const SizedBox(height: 6),
                  ExpressiveGroup(
                    children: [
                      for (final m in room.members)
                        ExpressiveRow(
                          key: ValueKey<String>('room-member-${m.agentId}'),
                          title: '@${m.handle}',
                          leading: ExpressiveFace(
                            id: m.agentId,
                            label: m.handle,
                            size: 28,
                          ),
                          trailing: IconButton(
                            tooltip: _atMinimum
                                ? 'A room needs at least two members'
                                : 'Remove',
                            icon: const AppIcon(
                              Icons.remove_circle_outline,
                              size: 20,
                            ),
                            onPressed: _atMinimum
                                ? null
                                : () => onRemove(m.agentId),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text('Add an agent', style: theme.textTheme.labelLarge),
                  const SizedBox(height: 6),
                  if (candidates.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'No other agents to add.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    ExpressiveGroup(
                      children: [
                        for (final agent in candidates)
                          if (blockedReason?.call(agent)
                              case final String blocked)
                            ExpressiveRow(
                              key: ValueKey<String>(
                                'room-candidate-${agent.id}',
                              ),
                              title: agent.name,
                              subtitle: blocked,
                              leading: Opacity(
                                opacity: 0.5,
                                child: ExpressiveFace(
                                  id: agent.id,
                                  label: agent.name,
                                  size: 28,
                                ),
                              ),
                            )
                          else
                            ExpressiveRow(
                              key: ValueKey<String>(
                                'room-candidate-${agent.id}',
                              ),
                              title: agent.name,
                              subtitle: AgentsHostLabels.instance.labelFor(
                                agent.hostId,
                              ),
                              leading: ExpressiveFace(
                                id: agent.id,
                                label: agent.name,
                                size: 28,
                              ),
                              trailing: IconButton(
                                tooltip: 'Add',
                                icon: const AppIcon(
                                  Icons.add_circle_outline,
                                  size: 20,
                                ),
                                onPressed: () => onAdd(
                                  AgentsRoomMember(
                                    agentId: agent.id,
                                    handle: agent.name,
                                    hostId: agent.hostId,
                                  ),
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
      ),
    );
  }
}
