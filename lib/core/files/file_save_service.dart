// lib/core/files/file_save_service.dart
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

import 'package:chuk_chat/features/settings/services/download_preferences_service.dart';
import 'package:chuk_chat/core/platform/io_helper.dart';

/// Outcome of a save attempt. Callers use this to drive snackbars or follow-up
/// actions without needing to know which underlying mechanism ran.
class SaveResult {
  const SaveResult._({required this.outcome, this.path});

  final SaveOutcome outcome;
  final String? path;

  bool get success =>
      outcome == SaveOutcome.savedToFolder ||
      outcome == SaveOutcome.savedViaPicker ||
      outcome == SaveOutcome.savedViaShare;
}

enum SaveOutcome {
  savedToFolder,
  savedViaPicker,
  savedViaShare,
  cancelled,
  failed,
}

/// Longest file name [safeFileName] keeps, in UTF-16 code units (most file
/// systems allow 255 bytes; this leaves room for a collision suffix and for
/// multi-byte characters).
const int kMaxSafeFileNameLength = 120;

/// [name] reduced to a plain file name that cannot leave the target folder
/// (SEC-10): the last path segment only, no `/ \ :` or control characters,
/// no leading dots (no `..`, no hidden files), Windows-reserved characters
/// and trailing dots/spaces removed, at most [kMaxSafeFileNameLength]
/// characters with the extension kept. An empty result becomes [fallback].
String safeFileName(String name, {String fallback = 'Datei'}) {
  // Last segment of either separator style.
  var s = name.split(RegExp(r'[/\\]')).last;
  s = s.replaceAll(RegExp(r'[\x00-\x1f\x7f:*?"<>|]'), '_');
  s = s.replaceFirst(RegExp(r'^[.\s]+'), '');
  s = s.replaceFirst(RegExp(r'[.\s]+$'), '');
  // Windows device names (CON, NUL, COM1 ...) cannot be file names there.
  final dot0 = s.indexOf('.');
  final stem = (dot0 < 0 ? s : s.substring(0, dot0)).toUpperCase();
  if (RegExp(r'^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])$').hasMatch(stem)) {
    s = '_$s';
  }
  if (s.length > kMaxSafeFileNameLength) {
    final dot = s.lastIndexOf('.');
    final ext = dot > 0 && s.length - dot <= 10 ? s.substring(dot) : '';
    s = s.substring(0, kMaxSafeFileNameLength - ext.length).trimRight() + ext;
  }
  return s.isEmpty ? fallback : s;
}

/// Centralised file-save entry point. Every download in the app should funnel
/// through here so the user's prompt-vs-default-folder preference is always
/// respected, regardless of which screen triggered the save.
class FileSaveService {
  const FileSaveService._();

  /// Save [bytes] to disk under [suggestedName].
  ///
  /// Behaviour:
  /// - Web: hands off to the system share sheet (no real filesystem).
  /// - Native + "always ask" enabled OR no default folder configured →
  ///   open a save dialog so the user picks a destination.
  /// - Native + default folder configured + "always ask" disabled →
  ///   write straight to that folder, suffixing on filename collision.
  ///
  /// [allowedExtensions] is a hint for the picker; [dialogTitle] is used by
  /// the picker on platforms that show one.
  static Future<SaveResult> save({
    required Uint8List bytes,
    required String suggestedName,
    String? dialogTitle,
    List<String>? allowedExtensions,
  }) async {
    // The name can come from a document title someone else wrote: never let
    // it become a path (SEC-10).
    final String name = safeFileName(suggestedName);
    await DownloadPreferencesService.ensureLoaded();

    if (kIsWeb) {
      try {
        await SharePlus.instance.share(
          ShareParams(files: [XFile.fromData(bytes, name: name)]),
        );
        return const SaveResult._(outcome: SaveOutcome.savedViaShare);
      } catch (error, stack) {
        if (kDebugMode) {
          debugPrint('FileSaveService web share failed: $error\n$stack');
        }
        return const SaveResult._(outcome: SaveOutcome.failed);
      }
    }

    final folder = DownloadPreferencesService.defaultFolder;
    if (DownloadPreferencesService.shouldSkipPrompt &&
        folder != null &&
        folder.isNotEmpty) {
      try {
        final path = await _writeWithCollisionSuffix(
          folder: folder,
          fileName: name,
          bytes: bytes,
        );
        return SaveResult._(outcome: SaveOutcome.savedToFolder, path: path);
      } catch (error, stack) {
        if (kDebugMode) {
          debugPrint(
            'FileSaveService default-folder write failed: $error\n$stack',
          );
        }
        // Fall through to picker so the user can still save somewhere.
      }
    }

    try {
      final savedUri = await FilePicker.saveFile(
        dialogTitle: dialogTitle ?? 'Save file',
        fileName: name,
        type: allowedExtensions == null ? FileType.any : FileType.custom,
        allowedExtensions: allowedExtensions,
        bytes: bytes,
      );
      if (savedUri == null) {
        return const SaveResult._(outcome: SaveOutcome.cancelled);
      }
      // file_picker writes the bytes itself on every platform now. Only a
      // `file:` URI carries a path we can hand back — Android SAF returns
      // `content:`, which is saved but has no filesystem location.
      return SaveResult._(
        outcome: SaveOutcome.savedViaPicker,
        path: savedUri.scheme == 'file' ? savedUri.toFilePath() : null,
      );
    } catch (error, stack) {
      if (kDebugMode) {
        debugPrint('FileSaveService picker save failed: $error\n$stack');
      }
      return const SaveResult._(outcome: SaveOutcome.failed);
    }
  }

  static Future<String> _writeWithCollisionSuffix({
    required String folder,
    required String fileName,
    required Uint8List bytes,
  }) async {
    final dir = Directory(folder);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final separator = Platform.pathSeparator;
    final dot = fileName.lastIndexOf('.');
    final base = dot > 0 ? fileName.substring(0, dot) : fileName;
    final ext = dot > 0 ? fileName.substring(dot) : '';

    var path = '$folder$separator$fileName';
    var counter = 1;
    while (await File(path).exists()) {
      path = '$folder$separator${base}_$counter$ext';
      counter++;
    }
    final file = File(path);
    await file.writeAsBytes(bytes, flush: true);
    return path;
  }
}
