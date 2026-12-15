/// The group's title pill in the desktop thread header (CHAT-286): the
/// Sidekick's pill ([AgentChromePill]) with the group in it — the members'
/// faces, the group's name and, in the status line, who is in it. A tap opens
/// the group's details, as a tap on a Sidekick's pill opens its details.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/agents/models/agents_room.dart';
import 'package:chuk_chat/features/chat/screens/mobile_chat_chrome.dart';
import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/features/agents/roster/agent_profile_store.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/layout/floating_chrome_surface.dart';
import 'package:chuk_chat/features/agents/rooms/room_faces.dart';

/// The faces' slot: the Sidekick pill's face size.
const double _kFaces = 30;

class RoomChromePill extends StatelessWidget {
  const RoomChromePill({
    super.key,
    required this.room,
    required this.onTap,
    this.profiles,
  });

  final AgentsRoom room;
  final VoidCallback? onTap;
  final AgentProfileStore? profiles;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color iconFg = theme.resolvedIconColor;
    final String members = roomMembersLabel(room);
    final Widget pill = FloatingChromeSurface(
      radius: kMobileChromePillRadius,
      padding: const EdgeInsets.fromLTRB(6, 5, 16, 5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          RoomFaces(members: room.members, size: _kFaces, store: profiles),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                // The Sidekick pill's title: 15, heavy, the icon colour.
                Text(
                  room.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: iconFg.withValues(alpha: 0.92),
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                  ),
                ),
                if (members.isNotEmpty)
                  Text(
                    members,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 11,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    return Semantics(
      identifier: 'room_header_pill',
      button: onTap != null,
      label: room.name,
      child: Tooltip(
        message: members.isEmpty ? room.name : '${room.name} · $members',
        child: MorphTap(
          onTap: onTap,
          color: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kMobileChromePillRadius),
          ),
          pressedScale: 0.97,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: MobileLayout.minTouchTarget,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              heightFactor: 1,
              child: pill,
            ),
          ),
        ),
      ),
    );
  }
}
