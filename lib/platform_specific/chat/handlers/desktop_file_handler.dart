// lib/platform_specific/chat/handlers/desktop_file_handler.dart
import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:file_picker/file_picker.dart';
import 'package:uuid/uuid.dart';

import 'package:chuk_chat/constants/file_constants.dart';
import 'package:chuk_chat/models/chat_model.dart';
import 'package:chuk_chat/platform_specific/chat/chat_api_service.dart';
import 'package:chuk_chat/services/image_storage_service.dart';
import 'package:chuk_chat/services/image_byte_budget.dart';
import 'package:chuk_chat/services/offline_image_preparer.dart';
import 'package:chuk_chat/utils/io_helper.dart';
import 'package:chuk_chat/platform_specific/chat/handlers/agents_composer_files.dart';
import 'package:chuk_chat/platform_specific/chat/handlers/scanned_pdf_pages.dart';
import 'package:chuk_chat/services/agents/agents_attachment_store.dart';

/// Temporary container for validated files before upload.
class ValidatedFile {
  ValidatedFile({
    required this.file,
    required this.fileName,
    required this.fileSize,
    required this.isImage,
  });

  final File file;
  final String fileName;
  final int fileSize;
  final bool isImage;
  late String id;
}

/// Handles desktop-specific file attachment processing including:
/// - File picker (documents + images)
/// - Drag-and-drop file handling
/// - Web file processing (bytes-only)
/// - Encrypted image upload to Supabase Storage
/// - File removal with storage cleanup
class DesktopFileHandler {
  final List<AttachedFile> attachedFiles = [];
  final Uuid _uuid = const Uuid();
  late ChatApiService _chatApiService;

  // Callbacks
  void Function(String)? onShowSnackBar;
  VoidCallback? onUpdate;
  VoidCallback? onScrollToBottom;

  /// Whether the current model supports image input.
  /// Set by the parent widget before calling file processing methods.
  bool modelSupportsImageInput = false;

  /// True while the composer belongs to an Agents thread: any file up to
  /// 25 MB goes to the host as it is, and a picture is fine for any model.
  bool Function()? isAgentsThread;

  bool get _agents => isAgentsThread?.call() ?? false;

  bool get _imagesAllowed => modelSupportsImageInput || _agents;

  /// Guards against opening a second native picker while one is already open.
  /// The picker can take a moment to appear on Linux, so rapid taps on the
  /// add button would otherwise stack multiple picker windows.
  bool _isPicking = false;

  /// Uploads images kept offline once the network is back.
  late final OfflineAttachmentWatcher _offlineWatcher =
      OfflineAttachmentWatcher(
        attachments: () => attachedFiles,
        onChanged: () => onUpdate?.call(),
      );

  void initialize(ChatApiService apiService) {
    _chatApiService = apiService;
  }

  bool get hasAttachments => attachedFiles.isNotEmpty;
  bool get hasUploading => attachedFiles.any((f) => f.isUploading);

  List<AttachedFile> getUploadedFiles() =>
      attachedFiles.where((f) => !f.isUploading).toList();

  /// Processes a list of file paths (from drag and drop or file picker)
  Future<void> processFilePaths(List<String> filePaths) async {
    const int maxFileSize = 10 * 1024 * 1024; // 10MB

    // Separate images from non-images and validate all files first
    final List<ValidatedFile> validImages = [];
    final List<ValidatedFile> validDocuments = [];

    for (String filePath in filePaths) {
      final File file = File(filePath);
      if (!await file.exists()) continue;

      final int fileSize = await file.length();
      final String fileName = file.path.split(Platform.pathSeparator).last;
      final String fileExtension = fileName.contains('.')
          ? fileName.split('.').last.toLowerCase()
          : '';
      final bool isImage = FileConstants.imageExtensions.contains(
        fileExtension,
      );

      if (_agents && !isImage) {
        await _keepForAgents(
          fileName: fileName,
          fileSize: fileSize,
          readBytes: file.readAsBytes,
        );
        continue;
      }

      // Validate extension
      if (!FileConstants.allowedExtensions.contains(fileExtension)) {
        onShowSnackBar?.call('Unsupported file type: .$fileExtension');
        continue;
      }

      // Check file size (skip for images — they'll be compressed)
      if (!isImage && fileSize > maxFileSize) {
        onShowSnackBar?.call('"$fileName" exceeds 10 MB limit');
        continue;
      }

      if (isImage && !_imagesAllowed) {
        onShowSnackBar?.call(
          'Image uploads are not supported by the selected model.',
        );
        continue; // Skip this image but keep processing other files
      }

      final validated = ValidatedFile(
        file: file,
        fileName: fileName,
        fileSize: fileSize,
        isImage: isImage,
      );

      if (isImage) {
        validImages.add(validated);
      } else {
        validDocuments.add(validated);
      }
    }

    // Enforce max image limit (count existing images + new ones)
    final int existingImages = attachedFiles.where((f) => f.isImage).length;
    final int slotsLeft = FileConstants.maxImageAttachments - existingImages;
    if (validImages.length > slotsLeft) {
      final int dropped = validImages.length - slotsLeft;
      validImages.removeRange(
        slotsLeft.clamp(0, validImages.length),
        validImages.length,
      );
      if (dropped > 0) {
        onShowSnackBar?.call(
          'Maximum ${FileConstants.maxImageAttachments} images allowed'
          ' — $dropped image${dropped > 1 ? 's' : ''} skipped.',
        );
      }
    }

    // Add all valid files to the UI immediately (showing upload spinners)
    for (final vf in [...validImages, ...validDocuments]) {
      final String fileId = _uuid.v4();
      vf.id = fileId;
      attachedFiles.add(
        AttachedFile(
          id: fileId,
          fileName: vf.fileName,
          isUploading: true,
          localPath: vf.file.path,
          fileSizeBytes: vf.fileSize,
          isImage: vf.isImage,
        ),
      );
    }
    onUpdate?.call();
    onScrollToBottom?.call();

    // Upload non-image documents concurrently (they go through the API)
    for (final vf in validDocuments) {
      _chatApiService.performFileUpload(vf.file, vf.fileName, vf.id);
    }

    // Upload images sequentially to avoid rate limits
    for (final vf in validImages) {
      await _uploadEncryptedImage(vf.file, vf.fileName, vf.id);
    }
  }

  /// Upload image with compression and encryption
  Future<void> _uploadEncryptedImage(
    File file,
    String fileName,
    String fileId,
  ) async {
    try {
      // Read image bytes
      final Uint8List imageBytes = await file.readAsBytes();

      // Upload to encrypted storage (compression + encryption happens inside)
      // With a bad network the image is kept encrypted on the device (an
      // `offline://img/` path) and uploaded later, never dropped.
      final String storagePath = await ImageByteBudget.runWith(
        // The pictures of this message share one byte budget
        // (image_byte_budget.dart): smaller files with more pictures, and
        // smaller again on a phone.
        ImageByteBudget.forImage(
          imagesInRequest: attachedFiles.where((f) => f.isImage).length,
        ),
        () => OfflineImageAttach.uploadOrKeep(imageBytes),
      );
      // The name the host gets for the picture of an Agents task.
      AgentsAttachmentStore.rememberName(storagePath, fileName);

      // Update the attached file with the storage path
      final int index = attachedFiles.indexWhere((f) => f.id == fileId);
      if (index != -1) {
        attachedFiles[index] = attachedFiles[index].copyWith(
          encryptedImagePath: storagePath,
          isUploading: false,
        );
      }
      onUpdate?.call();
      _afterStore(storagePath, stillAttached: index != -1);

      if (kDebugMode) {
        debugPrint(
          'Image "$fileName" uploaded and encrypted successfully: $storagePath',
        );
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Failed to upload encrypted image "$fileName": $error');
      }

      onShowSnackBar?.call('Failed to upload image "$fileName": $error');

      // Remove failed upload
      attachedFiles.removeWhere((f) => f.id == fileId);
      onUpdate?.call();
    }
  }

  /// Opens file picker and processes selected files.
  Future<void> uploadFiles() async {
    // A picker is already open — ignore repeat taps so we never stack windows.
    if (_isPicking) return;
    _isPicking = true;
    final List<PlatformFile> pickedFiles;
    try {
      // An Agents thread takes any file: the host stores it as it is.
      pickedFiles = _agents
          ? await FilePicker.pickFiles(type: FileType.any)
          : await FilePicker.pickFiles(
              type: FileType.custom,
              allowedExtensions: FileConstants.allowedExtensions,
            );
    } finally {
      // Clear as soon as the native dialog closes, so processing/uploading the
      // selection does not block the user from opening the picker again.
      _isPicking = false;
    }

    if (pickedFiles.isNotEmpty) {
      if (kIsWeb) {
        await processWebFiles(pickedFiles);
      } else {
        List<String> filePaths = pickedFiles
            .where((f) => f.path != null)
            .map((f) => f.path!)
            .toList();
        await processFilePaths(filePaths);
      }
    } else {
      if (kDebugMode) {
        debugPrint('File picking canceled.');
      }
    }
  }

  /// Process files on web where we only have bytes, not file paths
  Future<void> processWebFiles(List<PlatformFile> platformFiles) async {
    const int maxFileSize = 10 * 1024 * 1024; // 10MB
    const int maxConcurrentUploads = 5;

    if (attachedFiles.where((f) => f.isUploading).length >=
        maxConcurrentUploads) {
      onShowSnackBar?.call('Please wait for current uploads to complete');
      return;
    }

    for (final platformFile in platformFiles) {
      final String fileName = platformFile.name;
      // Ask for the size, not the content: a file rejected below must never
      // have been loaded into the browser heap first.
      final int? fileSize = await platformFile.length();
      if (fileSize == null) {
        // The picker could not determine the length (failed read).
        onShowSnackBar?.call('Could not read $fileName');
        continue;
      }
      final String fileExtension = fileName.contains('.')
          ? fileName.split('.').last.toLowerCase()
          : '';

      final isImage = FileConstants.imageExtensions.contains(fileExtension);

      if (_agents && !isImage) {
        await _keepForAgents(
          fileName: fileName,
          fileSize: fileSize,
          readBytes: platformFile.readAsBytes,
        );
        continue;
      }

      // Check file size (skip for images)
      if (!isImage && fileSize > maxFileSize) {
        onShowSnackBar?.call('File "$fileName" exceeds 10MB limit');
        continue;
      }

      if (!FileConstants.allowedExtensions.contains(fileExtension)) {
        onShowSnackBar?.call(
          'Unsupported file type for "$fileName": .$fileExtension',
        );
        continue;
      }

      if (isImage && !_imagesAllowed) {
        onShowSnackBar?.call(
          'Image uploads are not supported by the selected model.',
        );
        continue;
      }

      if (attachedFiles.where((f) => f.isUploading).length >=
          maxConcurrentUploads) {
        continue;
      }

      final Uint8List bytes = await platformFile.readAsBytes();

      String fileId = _uuid.v4();

      attachedFiles.add(
        AttachedFile(
          id: fileId,
          fileName: fileName,
          isUploading: true,
          localPath: '',
          fileSizeBytes: fileSize,
          isImage: isImage,
        ),
      );
      onUpdate?.call();
      onScrollToBottom?.call();

      if (isImage) {
        unawaited(_uploadEncryptedImageFromBytes(bytes, fileName, fileId));
      } else {
        _chatApiService.performFileUploadFromBytes(bytes, fileName, fileId);
      }
    }
  }

  /// Upload image from bytes (web)
  Future<void> _uploadEncryptedImageFromBytes(
    Uint8List imageBytes,
    String fileName,
    String fileId,
  ) async {
    try {
      // With a bad network the image is kept encrypted on the device (an
      // `offline://img/` path) and uploaded later, never dropped.
      final String storagePath = await ImageByteBudget.runWith(
        // The pictures of this message share one byte budget
        // (image_byte_budget.dart): smaller files with more pictures, and
        // smaller again on a phone.
        ImageByteBudget.forImage(
          imagesInRequest: attachedFiles.where((f) => f.isImage).length,
        ),
        () => OfflineImageAttach.uploadOrKeep(imageBytes),
      );
      // The name the host gets for the picture of an Agents task.
      AgentsAttachmentStore.rememberName(storagePath, fileName);

      final int index = attachedFiles.indexWhere((f) => f.id == fileId);
      if (index != -1) {
        attachedFiles[index] = attachedFiles[index].copyWith(
          encryptedImagePath: storagePath,
          isUploading: false,
        );
      }
      onUpdate?.call();
      _afterStore(storagePath, stillAttached: index != -1);

      if (kDebugMode) {
        debugPrint(
          'Image "$fileName" uploaded and encrypted successfully: $storagePath',
        );
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Failed to upload encrypted image "$fileName": $error');
      }

      onShowSnackBar?.call('Failed to upload image "$fileName": $error');

      attachedFiles.removeWhere((f) => f.id == fileId);
      onUpdate?.call();
    }
  }

  /// An Agents thread: the file is sealed on this device and uploaded to
  /// the host when the message goes out. Read only after the checks.
  Future<void> _keepForAgents({
    required String fileName,
    required int fileSize,
    required Future<Uint8List> Function() readBytes,
  }) async {
    final String? refused = AgentsComposerFiles.refusal(
      fileName: fileName,
      sizeBytes: fileSize,
      attached: attachedFiles,
    );
    if (refused != null) {
      onShowSnackBar?.call(refused);
      return;
    }
    try {
      final AttachedFile kept = await AgentsComposerFiles.keep(
        id: _uuid.v4(),
        fileName: fileName,
        bytes: await readBytes(),
      );
      attachedFiles.add(kept);
      onUpdate?.call();
      onScrollToBottom?.call();
    } catch (error) {
      onShowSnackBar?.call('Could not keep "$fileName" for the agent: $error');
    }
  }

  /// Watches an offline image that is still attached, or deletes one whose
  /// attachment was removed while it was being stored.
  void _afterStore(String storagePath, {required bool stillAttached}) {
    if (!ImageStorageService.isOfflinePath(storagePath)) return;
    if (stillAttached) {
      _offlineWatcher.track();
    } else {
      unawaited(
        ImageStorageService.deleteOfflineImage(storagePath).catchError((_) {}),
      );
    }
  }

  /// Handles files dropped via drag and drop
  Future<void> handleDroppedFiles(List<String> filePaths) async {
    await processFilePaths(filePaths);
  }

  /// Remove an attached file by ID. Cleans up encrypted images from storage.
  void removeAttachedFile(String fileId) {
    // If this was an uploaded image, delete it from Supabase Storage
    final file = attachedFiles.where((f) => f.id == fileId).firstOrNull;
    if (AgentsAttachmentStore.isRef(file?.encryptedImagePath)) {
      unawaited(AgentsComposerFiles.discard(file?.encryptedImagePath));
    } else if (file != null && file.encryptedImagePath != null) {
      unawaited(
        ImageStorageService.deleteEncryptedImage(
          file.encryptedImagePath!,
        ).catchError((_) {
          // Silently ignore — the user chose to remove it
        }),
      );
    }

    attachedFiles.removeWhere((f) => f.id == fileId);
    onUpdate?.call();
  }

  /// Callback for upload status updates from ChatApiService.
  void handleFileUploadUpdate(
    String fileId,
    String? markdownContent,
    bool isUploading,
    String? snackBarMessage, {
    List<String>? pageImages,
  }) {
    int index = attachedFiles.indexWhere((f) => f.id == fileId);
    if (index != -1) {
      if (markdownContent != null) {
        // File successfully uploaded and content received. A scanned PDF
        // also carries page images: stay in the uploading state until they
        // are in encrypted storage so sending cannot race ahead of them.
        final bool hasPages = pageImages != null && pageImages.isNotEmpty;
        attachedFiles[index] = attachedFiles[index].copyWith(
          markdownContent: markdownContent,
          isUploading: hasPages,
        );
        if (hasPages) {
          unawaited(
            replaceWithScannedPages(
              dataUrls: pageImages,
              fileId: fileId,
              fileName: attachedFiles[index].fileName,
              note: markdownContent,
              attachedFiles: attachedFiles,
              onUpdate: onUpdate,
              onError: onShowSnackBar,
            ),
          );
        }
      } else if (!isUploading) {
        // Upload failed or file was removed by service, remove from list
        attachedFiles.removeAt(index);
      } else {
        // Just updating isUploading status
        attachedFiles[index] = attachedFiles[index].copyWith(
          isUploading: isUploading,
        );
      }
    }
    onUpdate?.call();
    if (snackBarMessage != null) {
      onShowSnackBar?.call(snackBarMessage);
    }
    onScrollToBottom?.call();
  }

  /// Adds a document that is ready as it is (no upload), e.g. a chat
  /// reference snapshot (ChatReferenceService).
  void addReadyFile(AttachedFile file) {
    attachedFiles.add(file);
    onUpdate?.call();
  }

  /// Clear all attachments.
  void clearAll() {
    for (final file in attachedFiles) {
      // An offline image may already belong to a queued message; the outbox
      // deletes it when that message is gone.
      if (file.encryptedImagePath != null &&
          !AgentsAttachmentStore.isRef(file.encryptedImagePath) &&
          !ImageStorageService.isOfflinePath(file.encryptedImagePath!)) {
        unawaited(
          ImageStorageService.deleteEncryptedImage(
            file.encryptedImagePath!,
          ).catchError((_) {}),
        );
      }
    }
    attachedFiles.clear();
  }

  /// Stops listening for the network. Call from the owner's dispose.
  void dispose() {
    _offlineWatcher.dispose();
  }
}
