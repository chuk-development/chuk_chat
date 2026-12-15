import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:pdfrx/pdfrx.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/core/files/file_save_service.dart';
import 'package:chuk_chat/shared/expressive/file_kind.dart';
import 'package:chuk_chat/shared/text/format_bytes.dart';
import 'package:chuk_chat/core/data/input_validator.dart';
import 'package:chuk_chat/features/chat/documents/chat_document_view.dart';
import 'package:chuk_chat/features/chat/documents/file_viewer_shell.dart';
import 'package:chuk_chat/shared/feedback/nice_snackbar.dart';
import 'package:chuk_chat/features/artifacts/spreadsheet/widgets/spreadsheet_viewer.dart';

/// The same preview for a file sent by the user or delivered by a Sidekick.
/// Unsupported binaries still have a direct download action.
Future<void> openChatFile(
  BuildContext context, {
  required String filename,
  required String mime,
  required Uint8List bytes,
}) async {
  if (SpreadsheetViewer.handles(filename)) {
    await SpreadsheetViewer.open(context, fileName: filename, bytes: bytes);
    return;
  }
  final kind = FileKind.of(filename, mime: mime);
  final type = mime.split(';').first.trim().toLowerCase();
  final svg =
      type == 'image/svg+xml' || filename.toLowerCase().endsWith('.svg');
  if (kind == FileKind.pdf || kind == FileKind.image) {
    await showFileViewer<void>(
      context,
      builder: (context) => FileViewerShell(
        fileName: filename,
        subtitle: formatBytes(bytes.length),
        fillHeight: true,
        body: kind == FileKind.pdf
            ? PdfViewer.data(bytes, sourceName: filename)
            : InteractiveViewer(
                child: svg
                    ? SvgPicture.memory(bytes, fit: BoxFit.contain)
                    : Image.memory(bytes, fit: BoxFit.contain),
              ),
      ),
    );
    return;
  }
  final readable = switch (kind) {
    FileKind.markdown ||
    FileKind.web ||
    FileKind.code ||
    FileKind.data ||
    FileKind.shell ||
    FileKind.text => true,
    _ => type.startsWith('text/') || filename.toLowerCase().endsWith('.sql'),
  };
  if (!readable) {
    await saveChatFile(context, filename: filename, bytes: bytes);
    return;
  }
  final String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    NiceSnackBar.showError(context, 'File is not valid UTF-8 text.');
    return;
  }
  if (kind == FileKind.markdown || kind == FileKind.web) {
    await ChatDocumentView.open(context, <String, dynamic>{
      'title': filename,
      'text': text,
      if (kind == FileKind.web) 'kind': 'html',
    });
    return;
  }
  await showFileViewer<void>(
    context,
    builder: (_) => FileViewerShell(
      fileName: filename,
      subtitle: formatBytes(bytes.length),
      body: FileTextBody(
        text: text,
        kind: kind == FileKind.text ? FileTextKind.prose : FileTextKind.code,
      ),
    ),
  );
}

Future<void> saveChatFile(
  BuildContext context, {
  required String filename,
  required Uint8List bytes,
}) async {
  final safeName = InputValidator.sanitizeFileName(filename);
  final result = await FileSaveService.save(
    bytes: bytes,
    suggestedName: safeName,
  );
  if (!context.mounted) return;
  if (result.success) {
    NiceSnackBar.show(
      context,
      '${AppLocalizations.of(context)?.saved ?? 'Saved'} $safeName',
    );
  } else if (result.outcome == SaveOutcome.failed) {
    NiceSnackBar.showError(context, 'Could not save file');
  }
}
