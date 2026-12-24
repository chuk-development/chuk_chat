import 'package:file_picker/file_picker.dart';

import 'package:chuk_chat/core/files/file_constants.dart';
import 'package:chuk_chat/features/workspaces/services/workspace_storage_service.dart';

/// What came out of [pickAndUploadWorkspaceFile].
class WorkspaceUploadOutcome {
  const WorkspaceUploadOutcome._({this.fileName}) : error = null, stack = null;

  /// The user closed the file picker, or declined the size confirmation.
  const WorkspaceUploadOutcome.cancelled() : this._();

  const WorkspaceUploadOutcome.uploaded(String fileName)
    : this._(fileName: fileName);

  const WorkspaceUploadOutcome.failed(Object this.error, [this.stack])
    : fileName = null;

  /// Name of the uploaded file, null unless the upload finished.
  final String? fileName;

  /// What made the upload fail, null unless it failed. Raw: the screen shows
  /// the sentence [describeError] picks for it, never its text (CHAT-434).
  final Object? error;

  /// Where [error] was thrown, for the debug log.
  final StackTrace? stack;
}

/// Asks for a file and uploads it to [workspaceId].
///
/// The callbacks report progress so the caller can drive its own widget
/// state: [onStart] once the name is known, [onProgress] per chunk,
/// [onConverting] when the server starts the markdown conversion, and
/// [onFinished] when the call ends, including a cancelled picker and a
/// picker that threw.
///
/// [confirmBytes] runs once the file is read and before anything is sent, so
/// a caller with a context budget can show the user what this file would cost
/// and let them back out. Return false to cancel.
Future<WorkspaceUploadOutcome> pickAndUploadWorkspaceFile({
  required String workspaceId,
  required void Function(String fileName) onStart,
  required void Function(double progress) onProgress,
  required void Function() onConverting,
  required void Function() onFinished,
  Future<bool> Function(int byteCount)? confirmBytes,
}) async {
  try {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: FileConstants.allowedExtensions,
    );

    if (result.isEmpty) {
      return const WorkspaceUploadOutcome.cancelled();
    }

    final file = result.first;
    // On web the picker hands back bytes and no path; on native the path is
    // what the conversion API needs. readAsBytes() covers both cases.
    final filePath = file.path;
    final fileName = file.name;
    onStart(fileName);

    final fileBytes = await file.readAsBytes();

    if (confirmBytes != null && !await confirmBytes(fileBytes.length)) {
      return const WorkspaceUploadOutcome.cancelled();
    }

    await WorkspaceStorageService.uploadFile(
      workspaceId,
      fileName,
      fileBytes,
      fileName.split('.').last,
      filePath: filePath,
      generateMarkdown: true,
      onUploadProgress: onProgress,
      onConversionStart: onConverting,
    );
    return WorkspaceUploadOutcome.uploaded(fileName);
  } catch (error, stack) {
    return WorkspaceUploadOutcome.failed(error, stack);
  } finally {
    onFinished();
  }
}
