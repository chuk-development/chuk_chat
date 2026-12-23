// lib/features/office/widgets/office_open_action.dart
//
// "In Office öffnen" on a chat file card (docs/OFFICE.md, "Open a chat
// attachment in Office"). Shown only with FEATURE_OFFICE, only for kinds the
// page imports, and only when the original file is there: a Markdown file
// is its own original; a docx/xlsx/pptx/odt/ods/csv needs the copy kept at
// send time (OfficeOriginalCache). The tap opens Office and hands the file
// over with `importFile`; the page makes a new document from it.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/screens/office_screen.dart';
import 'package:chuk_chat/features/office/storage/office_original_cache.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';

/// Opens [file] in Office as a new document.
typedef OfficeOpenFile = Future<void> Function(
  BuildContext context,
  OfficeImportFile file,
);

Future<void> _openInOffice(BuildContext context, OfficeImportFile file) =>
    openOfficeScreen(context, importFile: file);

bool _isMarkdown(String name) {
  final String lower = name.toLowerCase();
  return lower.endsWith('.md') || lower.endsWith('.markdown');
}

/// The Office button for a sent file card, or null when there is none:
/// the flag is off, the build is web, or Office cannot import the kind.
/// [plainBytes] gives the bytes of a Markdown file (its own original).
Widget? officeOpenAction({
  required String fileName,
  required String markdown,
  Uint8List Function()? plainBytes,
  bool enabled = kFeatureOffice,
  OfficeOpenFile? open,
}) {
  if (!enabled || kIsWeb || !officeCanImport(fileName)) return null;
  return OfficeOpenAction(
    key: ValueKey<String>('office-open-$fileName'),
    fileName: fileName,
    markdown: markdown,
    plainBytes: plainBytes,
    open: open,
  );
}

class OfficeOpenAction extends StatefulWidget {
  const OfficeOpenAction({
    super.key,
    required this.fileName,
    required this.markdown,
    this.plainBytes,
    this.open,
  });

  final String fileName;
  final String markdown;
  final Uint8List Function()? plainBytes;
  final OfficeOpenFile? open;

  @override
  State<OfficeOpenAction> createState() => _OfficeOpenActionState();
}

class _OfficeOpenActionState extends State<OfficeOpenAction> {
  bool _available = false;
  bool _busy = false;

  bool get _ownOriginal =>
      _isMarkdown(widget.fileName) && widget.plainBytes != null;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(OfficeOpenAction old) {
    super.didUpdateWidget(old);
    if (old.fileName != widget.fileName || old.markdown != widget.markdown) {
      _check();
    }
  }

  void _check() {
    if (_ownOriginal) {
      _available = true;
      return;
    }
    _available = false;
    final String name = widget.fileName;
    final String markdown = widget.markdown;
    unawaited(
      OfficeOriginalCache.has(name, markdown).then((bool has) {
        if (!mounted ||
            widget.fileName != name ||
            widget.markdown != markdown) {
          return;
        }
        if (has != _available) setState(() => _available = has);
      }),
    );
  }

  Future<void> _onTap() async {
    if (_busy) return;
    setState(() => _busy = true);
    final bool de = Localizations.maybeLocaleOf(context)?.languageCode == 'de';
    try {
      final Uint8List Function()? plain = widget.plainBytes;
      final Uint8List? bytes = _ownOriginal && plain != null
          ? plain()
          : await OfficeOriginalCache.read(widget.fileName, widget.markdown);
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        setState(() => _available = false);
        AppNotifications.show(
          context,
          de
              ? 'Die Originaldatei ist auf diesem Gerät nicht mehr da.'
              : 'The original file is no longer on this device.',
        );
        return;
      }
      if (bytes.length > kOfficeMaxImportBytes) {
        AppNotifications.show(
          context,
          de
              ? 'Die Datei ist größer als 25 MB.'
              : 'The file is larger than 25 MB.',
        );
        return;
      }
      final OfficeImportFile file = OfficeImportFile(
        name: widget.fileName,
        bytes: bytes,
      );
      await (widget.open ?? _openInOffice)(context, file);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_available) return const SizedBox.shrink();
    final bool de = Localizations.maybeLocaleOf(context)?.languageCode == 'de';
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return IconButton(
      onPressed: _busy ? null : _onTap,
      tooltip: de ? 'In Office öffnen' : 'Open in Office',
      visualDensity: VisualDensity.compact,
      icon: HugeIcon(
        HugeIcons.fileEdit,
        size: 20,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}
