/// Web: there is no file system to stream an export from. The import screen
/// offers only the copy-paste way there (CHAT-267).
library;

import 'package:chuk_chat/features/assistant/transfer/export_parsers.dart';
import 'package:chuk_chat/features/assistant/transfer/transfer_models.dart';

/// Import from files is not possible on this platform.
const bool kExportFilesSupported = false;

Future<ParsedExport> parseExportFileInBackground(
  String path, {
  AssistantSource? expected,
  bool includeArchive = false,
  ImportCaps caps = const ImportCaps(),
}) => throw UnsupportedError('Import from a file needs a native build');
