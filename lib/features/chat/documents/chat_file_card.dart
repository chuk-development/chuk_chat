import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/expressive/bubble_kind.dart';
import 'package:chuk_chat/shared/expressive/bubble_shape.dart'
    show kBubbleRadiusBig;
import 'package:chuk_chat/shared/expressive/file_kind.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/text/format_bytes.dart';

/// A sent or received file. The name determines the width up to the edge of
/// the message lane. The download target stays reachable even for long names.
class ChatFileCard extends StatelessWidget {
  const ChatFileCard({
    super.key,
    required this.filename,
    required this.mime,
    required this.sizeBytes,
    this.onOpen,
    this.onSave,
    this.borderRadius,
    this.leading,
    this.trailing,
  });

  final String filename;
  final String mime;
  final int? sizeBytes;
  final VoidCallback? onOpen;
  final VoidCallback? onSave;
  final BorderRadius? borderRadius;
  final Widget? leading;

  /// An extra action before the download button (e.g. "In Office öffnen").
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bubble = agentBubbleColors(scheme, AgentBubbleKind.answer);
    return StateSurface(
      color: bubble.fill,
      borderRadius: borderRadius ?? BorderRadius.circular(kBubbleRadiusBig),
      onTap: onOpen,
      padding: EdgeInsets.fromLTRB(10, 10, onSave == null ? 16 : 8, 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          leading ??
              FileKindTile(kind: FileKind.of(filename, mime: mime), size: 40),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                ChatFileName(filename: filename),
                if (sizeBytes case final size?) ...[
                  const SizedBox(height: 2),
                  Text(
                    formatBytes(size),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing case final Widget action) ...[
            const SizedBox(width: 8),
            action,
          ],
          if (onSave != null) ...[
            SizedBox(width: trailing == null ? 12 : 0),
            IconButton(
              onPressed: onSave,
              icon: HugeIcon(
                HugeIcons.download01,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
              tooltip: AppLocalizations.of(context)?.download ?? 'Download',
              visualDensity: VisualDensity.compact,
            ),
          ],
        ],
      ),
    );
  }
}

/// The file name, with the extension in the quieter colour.
///
/// `Marktdaten_TEST_2026-09-11.md` is read as a name and a kind, and the kind
/// is the part a reader does not need in full strength. Nothing is hidden: the
/// whole name is there, it simply stops shouting the last four characters.
class ChatFileName extends StatelessWidget {
  const ChatFileName({super.key, required this.filename});

  final String filename;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final int dot = filename.lastIndexOf('.');
    final bool hasExtension = dot > 0 && dot < filename.length - 1;
    final String stem = hasExtension ? filename.substring(0, dot) : filename;
    final String extension = hasExtension ? filename.substring(dot) : '';
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: stem),
          if (extension.isNotEmpty)
            TextSpan(
              text: extension,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
        ],
      ),
      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}
