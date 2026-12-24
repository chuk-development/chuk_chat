// lib/features/chat/composer/file_attachment_handler.dart
import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import 'package:chuk_chat/app/config/platform_config.dart' show kFeatureOffice;
import 'package:chuk_chat/core/files/file_constants.dart';
import 'package:chuk_chat/features/office/storage/office_original_cache.dart';
import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/features/chat/services/chat_api_service.dart';
import 'package:chuk_chat/features/chat/composer/agents_composer_files.dart';
import 'package:chuk_chat/features/chat/composer/scanned_pdf_pages.dart';
import 'package:chuk_chat/features/agents/files/agents_attachment_store.dart';
import 'package:chuk_chat/features/media/services/image_byte_budget.dart';
import 'package:chuk_chat/features/media/services/image_storage_service.dart';
import 'package:chuk_chat/features/chat/offline/offline_image_preparer.dart';
import 'package:chuk_chat/core/files/file_upload_validator.dart';
import 'package:chuk_chat/core/platform/io_helper.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';

/// Unified file and image attachment handler shared by desktop and mobile chat.
///
/// Covers:
/// - File picker (documents + images, native & web)
/// - Camera / photo gallery pickers (mobile)
/// - Drag-and-drop / pasted file paths (desktop) and share-sheet files (mobile)
/// - Encrypted image upload with offline fallback and byte budgeting
/// - Agents composer file sealing
class FileAttachmentHandler {
  final List<AttachedFile> _attachedFiles = [];
  final Uuid _uuid = const Uuid();
  final ImagePicker _imagePicker = ImagePicker();
  late final ChatApiService _chatApiService;

  // Callbacks
  void Function(String)? onError;
  VoidCallback? onUpdate;
  VoidCallback? onScrollToBottom;

  /// Default image capability used when callers omit `supportsImages` (desktop).
  bool modelSupportsImageInput = false;

  /// True while the composer belongs to an Agents thread: any file up to
  /// 100 MB goes to the host as it is, and a picture is fine for any model.
  bool Function()? isAgentsThread;

  bool get _agents => isAgentsThread?.call() ?? false;
  bool _allowsImages(bool? supportsImages) =>
      (supportsImages ?? modelSupportsImageInput) || _agents;

  /// Guards against opening a second native picker while one is already open.
  bool _isPicking = false;

  /// Uploads images kept offline once the network is back.
  late final OfflineAttachmentWatcher _offlineWatcher =
      OfflineAttachmentWatcher(
        attachments: () => _attachedFiles,
        onChanged: () => onUpdate?.call(),
      );

  List<AttachedFile> get attachedFiles => _attachedFiles;
  bool get hasAttachments => _attachedFiles.isNotEmpty;
  bool get hasUploading => _attachedFiles.any((f) => f.isUploading);

  void initialize(ChatApiService apiService) {
    _chatApiService = apiService;
  }

  /// Pick a single image from camera or gallery (mobile).
  Future<void> pickImageFromSource(
    ImageSource source, {
    required bool supportsImages,
  }) async {
    final allowed = _allowsImages(supportsImages);
    if (!allowed) {
      onError?.call(
        'Image uploads are not supported by the selected model. Choose a vision-capable model in Settings.',
      );
      return;
    }
    if (_isPicking) return;
    _isPicking = true;
    final XFile? pickedFile;
    try {
      pickedFile = await _imagePicker.pickImage(
        source: source,
        imageQuality: 90,
      );
    } catch (error, stack) {
      logUserError(error, stack, 'image picker');
      onError?.call(
        source == ImageSource.camera
            ? 'The camera did not open. Check that the app may use the camera, then try again.'
            : 'The photo picker did not open. Try again.',
      );
      return;
    } finally {
      _isPicking = false;
    }
    if (pickedFile == null) return;
    await _attachXFile(pickedFile, supportsImages: allowed);
  }

  /// Pick multiple images from gallery (mobile).
  Future<void> pickImagesFromGallery({required bool supportsImages}) async {
    final allowed = _allowsImages(supportsImages);
    if (!allowed) {
      onError?.call(
        'Image uploads are not supported by the selected model. Choose a vision-capable model in Settings.',
      );
      return;
    }
    if (_isPicking) return;
    _isPicking = true;
    final List<XFile> pickedImages;
    try {
      pickedImages = await _imagePicker.pickMultiImage(imageQuality: 90);
    } catch (error, stack) {
      logUserError(error, stack, 'photo library');
      onError?.call(
        'The photo library did not open. Check that the app may use your photos, then try again.',
      );
      return;
    } finally {
      _isPicking = false;
    }
    for (final XFile image in pickedImages) {
      await _attachXFile(image, supportsImages: allowed);
    }
  }

  Future<void> _attachXFile(
    XFile picked, {
    required bool supportsImages,
  }) async {
    final file = File(picked.path);
    final fileSize = await picked.length();
    final fileName = picked.name.isNotEmpty
        ? picked.name
        : picked.path.split('/').last;
    await _handleFileAttachment(
      file: file,
      fileName: fileName,
      fileSizeBytes: fileSize,
      supportsImages: supportsImages,
    );
  }

  /// Open the file picker and process selected files (desktop, mobile, web).
  Future<void> uploadFiles({bool? supportsImages}) async {
    if (_isPicking) return;
    if (_attachedFiles.where((f) => f.isUploading).length >=
        FileConstants.maxConcurrentUploads) {
      onError?.call('Please wait for current uploads to complete');
      return;
    }

    _isPicking = true;
    final List<PlatformFile> pickedFiles;
    try {
      pickedFiles = _agents
          ? await FilePicker.pickFiles(type: FileType.any)
          : await FilePicker.pickFiles(
              type: FileType.custom,
              allowedExtensions: FileConstants.allowedExtensions,
            );
    } catch (error) {
      if (kDebugMode) debugPrint('File picker failed: ${error.runtimeType}');
      onError?.call('Could not open the file picker. Try again.');
      return;
    } finally {
      _isPicking = false;
    }

    if (pickedFiles.isEmpty) {
      if (kDebugMode) {
        debugPrint('File picking canceled.');
      }
      return;
    }

    if (kIsWeb) {
      await processWebFiles(pickedFiles, supportsImages: supportsImages);
      return;
    }

    final paths = <String>[for (final f in pickedFiles) ?f.path];
    await processFilePaths(paths, supportsImages: supportsImages);
  }

  /// Process file paths from drag-and-drop, clipboard paste, or file picker.
  Future<void> processFilePaths(
    List<String> filePaths, {
    bool? supportsImages,
  }) async {
    final allowed = _allowsImages(supportsImages);
    final validImages = <({File file, String name, int size, String id})>[];
    final validDocs = <({File file, String name, int size, String id})>[];

    for (final filePath in filePaths) {
      final file = File(filePath);
      if (!await file.exists()) {
        // A dropped folder ends here, too: only files can be attached.
        final String name = filePath
            .split(Platform.pathSeparator)
            .lastWhere((String part) => part.isNotEmpty, orElse: () => '');
        onError?.call(
          await Directory(filePath).exists()
              ? '"$name" is a folder. Make a ZIP of it and drop that.'
              : 'Could not read "$name".',
        );
        continue;
      }

      final fileSize = await file.length();
      final fileName = file.path.split(Platform.pathSeparator).last;
      final extension = _extensionOf(fileName);
      final isImage = FileConstants.imageExtensions.contains(extension);

      if (_agents && !isImage) {
        await _keepForAgents(
          fileName: fileName,
          fileSizeBytes: fileSize,
          open: file.openRead,
        );
        continue;
      }

      if (extension.isEmpty ||
          !FileConstants.allowedExtensions.contains(extension)) {
        onError?.call('Unsupported file type: .$extension');
        continue;
      }

      if (!isImage && fileSize > FileConstants.maxFileSizeBytes) {
        onError?.call('"$fileName" exceeds 10 MB limit');
        continue;
      }

      if (isImage && !allowed) {
        onError?.call('Image uploads are not supported by the selected model.');
        continue;
      }

      final entry = (
        file: file,
        name: fileName,
        size: fileSize,
        id: _uuid.v4(),
      );
      if (isImage) {
        validImages.add(entry);
      } else {
        validDocs.add(entry);
      }
    }

    // Enforce max image limit across existing + newly added images.
    final existingImages = _attachedFiles.where((f) => f.isImage).length;
    final slotsLeft = FileConstants.maxImageAttachments - existingImages;
    if (validImages.length > slotsLeft) {
      final dropped = validImages.length - slotsLeft;
      validImages.removeRange(
        slotsLeft.clamp(0, validImages.length),
        validImages.length,
      );
      if (dropped > 0) {
        onError?.call(
          'Maximum ${FileConstants.maxImageAttachments} images allowed'
          ' — $dropped image${dropped > 1 ? 's' : ''} skipped.',
        );
      }
    }

    if (validImages.isEmpty && validDocs.isEmpty) return;

    for (final entry in [...validImages, ...validDocs]) {
      _attachedFiles.add(
        AttachedFile(
          id: entry.id,
          fileName: entry.name,
          isUploading: true,
          localPath: entry.file.path,
          fileSizeBytes: entry.size,
          isImage: validImages.contains(entry),
        ),
      );
    }
    onUpdate?.call();
    onScrollToBottom?.call();

    for (final doc in validDocs) {
      _chatApiService.performFileUpload(doc.file, doc.name, doc.id);
    }

    for (final img in validImages) {
      try {
        final bytes = await img.file.readAsBytes();
        await _uploadEncryptedImageFromBytes(bytes, img.name, img.id);
      } catch (error, stack) {
        onError?.call(_imageNotAttached(img.name, error, stack));
        _attachedFiles.removeWhere((f) => f.id == img.id);
        onUpdate?.call();
      }
    }
  }

  /// Handle files dropped via drag and drop (desktop).
  Future<void> handleDroppedFiles(List<String> filePaths) =>
      processFilePaths(filePaths);

  /// Process files on web where we only have bytes, not file paths.
  Future<void> processWebFiles(
    List<PlatformFile> platformFiles, {
    bool? supportsImages,
  }) async {
    if (_attachedFiles.where((f) => f.isUploading).length >=
        FileConstants.maxConcurrentUploads) {
      onError?.call('Please wait for current uploads to complete');
      return;
    }

    final allowed = _allowsImages(supportsImages);
    for (final platformFile in platformFiles) {
      final fileName = platformFile.name;
      // Ask for the size before reading bytes so rejected files never load
      // into the browser heap.
      final fileSize = await platformFile.length();
      if (fileSize == null) {
        onError?.call('Could not read $fileName');
        continue;
      }
      if (_attachedFiles.where((f) => f.isUploading).length >=
          FileConstants.maxConcurrentUploads) {
        continue;
      }
      await _handleWebFileAttachment(
        readBytes: platformFile.readAsBytes,
        fileName: fileName,
        fileSizeBytes: fileSize,
        supportsImages: allowed,
      );
    }
  }

  /// Attaches files already on disk (system share sheet on mobile).
  Future<void> attachLocalFiles(
    List<({String path, String name})> files, {
    required bool supportsImages,
  }) async {
    if (kIsWeb) return;
    for (final f in files) {
      final file = File(f.path);
      if (!await file.exists()) {
        onError?.call('Could not read ${f.name}');
        continue;
      }
      await _handleFileAttachment(
        file: file,
        fileName: f.name,
        fileSizeBytes: await file.length(),
        supportsImages: supportsImages,
      );
    }
  }

  Future<void> _handleFileAttachment({
    required File file,
    required String fileName,
    required int fileSizeBytes,
    required bool supportsImages,
  }) async {
    final extension = _extensionOf(fileName);
    final isImage = FileConstants.imageExtensions.contains(extension);
    if (_agents && !isImage) {
      await _keepForAgents(
        fileName: fileName,
        fileSizeBytes: fileSizeBytes,
        open: file.openRead,
      );
      return;
    }
    final allowed = _allowsImages(supportsImages);

    if (!isImage && fileSizeBytes > FileConstants.maxFileSizeBytes) {
      onError?.call('File "$fileName" exceeds 10MB limit');
      return;
    }

    if (extension.isEmpty ||
        !FileConstants.allowedExtensions.contains(extension)) {
      final detail = extension.isEmpty ? '' : ': .$extension';
      onError?.call('Unsupported file type for "$fileName"$detail');
      return;
    }

    if (isImage && !allowed) {
      onError?.call('Image uploads are not supported by the selected model.');
      return;
    }

    if (_attachedFiles.where((f) => f.isUploading).length >=
        FileConstants.maxConcurrentUploads) {
      onError?.call(
        'Skipping "$fileName": too many concurrent uploads. Try again soon.',
      );
      return;
    }

    final fileId = _uuid.v4();
    _attachedFiles.add(
      AttachedFile(
        id: fileId,
        fileName: fileName,
        isUploading: true,
        localPath: file.path,
        fileSizeBytes: fileSizeBytes,
        isImage: isImage,
      ),
    );
    onUpdate?.call();
    onScrollToBottom?.call();

    if (isImage) {
      final imageBytes = await file.readAsBytes();
      final validation = FileUploadValidator.validateImageBytes(
        imageBytes,
        fileName,
      );
      if (!validation.isValid) {
        onError?.call(validation.errorMessage ?? 'Invalid image file');
        _attachedFiles.removeWhere((f) => f.id == fileId);
        onUpdate?.call();
        return;
      }
      unawaited(_uploadEncryptedImageFromBytes(imageBytes, fileName, fileId));
    } else {
      _chatApiService.performFileUpload(file, fileName, fileId);
    }
  }

  Future<void> _handleWebFileAttachment({
    required Future<Uint8List> Function() readBytes,
    required String fileName,
    required int fileSizeBytes,
    required bool supportsImages,
  }) async {
    final extension = _extensionOf(fileName);
    final isImage = FileConstants.imageExtensions.contains(extension);
    if (_agents && !isImage) {
      await _keepForAgents(
        fileName: fileName,
        fileSizeBytes: fileSizeBytes,
        open: () => Stream<List<int>>.fromFuture(readBytes()),
      );
      return;
    }
    final allowed = _allowsImages(supportsImages);

    if (!isImage && fileSizeBytes > FileConstants.maxFileSizeBytes) {
      onError?.call('File "$fileName" exceeds 10MB limit');
      return;
    }

    if (extension.isEmpty ||
        !FileConstants.allowedExtensions.contains(extension)) {
      onError?.call('Unsupported file type for "$fileName"');
      return;
    }

    if (isImage && !allowed) {
      onError?.call('Image uploads are not supported by the selected model.');
      return;
    }

    final bytes = await readBytes();
    final fileId = _uuid.v4();
    _attachedFiles.add(
      AttachedFile(
        id: fileId,
        fileName: fileName,
        isUploading: true,
        localPath: '',
        fileSizeBytes: fileSizeBytes,
        isImage: isImage,
      ),
    );
    onUpdate?.call();
    onScrollToBottom?.call();

    if (isImage) {
      final validation = FileUploadValidator.validateImageBytes(
        bytes,
        fileName,
      );
      if (!validation.isValid) {
        onError?.call(validation.errorMessage ?? 'Invalid image file');
        _attachedFiles.removeWhere((f) => f.id == fileId);
        onUpdate?.call();
        return;
      }
      unawaited(_uploadEncryptedImageFromBytes(bytes, fileName, fileId));
    } else {
      _chatApiService.performFileUploadFromBytes(bytes, fileName, fileId);
    }
  }

  /// Compress, encrypt, and upload an image (or keep encrypted offline).
  Future<void> _uploadEncryptedImageFromBytes(
    Uint8List imageBytes,
    String fileName,
    String fileId,
  ) async {
    try {
      final storagePath = await ImageByteBudget.runWith(
        ImageByteBudget.forImage(
          imagesInRequest: _attachedFiles.where((f) => f.isImage).length,
        ),
        () => OfflineImageAttach.uploadOrKeep(imageBytes),
      );
      AgentsAttachmentStore.rememberName(storagePath, fileName);

      final index = _attachedFiles.indexWhere((f) => f.id == fileId);
      if (index != -1) {
        _attachedFiles[index] = _attachedFiles[index].copyWith(
          encryptedImagePath: storagePath,
          isUploading: false,
        );
        onUpdate?.call();
      } else if (!ImageStorageService.isOfflinePath(storagePath)) {
        unawaited(
          ImageStorageService.deleteEncryptedImage(storagePath)
              .catchError((_) {}),
        );
        return;
      }

      if (ImageStorageService.isOfflinePath(storagePath)) {
        if (index == -1) {
          unawaited(
            ImageStorageService.deleteOfflineImage(storagePath)
                .catchError((_) {}),
          );
        } else {
          _offlineWatcher.track();
        }
      }
    } catch (error, stack) {
      final index = _attachedFiles.indexWhere((f) => f.id == fileId);
      if (index == -1) return;
      onError?.call(_imageNotAttached(fileName, error, stack));
      _attachedFiles.removeAt(index);
      onUpdate?.call();
    }
  }

  /// An Agents thread: seal the file on this device for upload on send.
  Future<void> _keepForAgents({
    required String fileName,
    required int fileSizeBytes,
    required Stream<List<int>> Function() open,
  }) async {
    final refused = AgentsComposerFiles.refusal(
      fileName: fileName,
      sizeBytes: fileSizeBytes,
      attached: _attachedFiles,
    );
    if (refused != null) {
      onError?.call(refused);
      return;
    }
    // A large file takes some seconds: its tile shows the work.
    final String id = _uuid.v4();
    _attachedFiles.add(
      AttachedFile(
        id: id,
        fileName: fileName,
        isUploading: true,
        fileSizeBytes: fileSizeBytes,
      ),
    );
    onUpdate?.call();
    onScrollToBottom?.call();
    try {
      final kept = await AgentsComposerFiles.keep(
        id: id,
        fileName: fileName,
        sizeBytes: fileSizeBytes,
        source: open(),
      );
      final int index = _attachedFiles.indexWhere((f) => f.id == id);
      if (index < 0) {
        // Taken off the composer in the meantime.
        unawaited(AgentsComposerFiles.discard(kept.encryptedImagePath));
        return;
      }
      _attachedFiles[index] = kept;
      onUpdate?.call();
    } catch (error, stack) {
      logUserError(error, stack, 'keep file for agent');
      _attachedFiles.removeWhere((f) => f.id == id);
      onUpdate?.call();
      onError?.call(
        '"$fileName" was not attached. '
        '${describeUserError(null, classifyError(error))}',
      );
    }
  }

  /// The upload of an image failed and its tile left the composer: say so,
  /// so the user knows to attach it again. No raw error on screen (CHAT-434).
  static String _imageNotAttached(
    String fileName,
    Object error,
    StackTrace stack,
  ) {
    logUserError(error, stack, 'image upload');
    return '"$fileName" was not attached. '
        '${describeUserError(null, classifyError(error))}';
  }

  static String _extensionOf(String fileName) =>
      fileName.contains('.') ? fileName.split('.').last.toLowerCase() : '';

  /// Handle file upload status update from [ChatApiService].
  void handleUploadStatusUpdate(
    String fileId,
    String? markdownContent,
    bool isUploading, {
    String? snackBarMessage,
    List<String>? pageImages,
  }) {
    final index = _attachedFiles.indexWhere((f) => f.id == fileId);
    if (index != -1) {
      if (markdownContent != null) {
        // Office: keep the original for "In Office öffnen" (docs/OFFICE.md).
        if (kFeatureOffice) {
          unawaited(
            OfficeOriginalCache.keepFromPath(
              fileName: _attachedFiles[index].fileName,
              markdown: markdownContent,
              path: _attachedFiles[index].localPath ?? '',
            ),
          );
        }
        final hasPages = pageImages != null && pageImages.isNotEmpty;
        _attachedFiles[index] = _attachedFiles[index].copyWith(
          markdownContent: markdownContent,
          isUploading: hasPages,
        );
        if (hasPages) {
          unawaited(
            replaceWithScannedPages(
              dataUrls: pageImages,
              fileId: fileId,
              fileName: _attachedFiles[index].fileName,
              note: markdownContent,
              attachedFiles: _attachedFiles,
              onUpdate: onUpdate,
              onError: onError,
            ),
          );
        }
      } else if (!isUploading) {
        _attachedFiles.removeAt(index);
      } else {
        _attachedFiles[index] = _attachedFiles[index].copyWith(
          isUploading: isUploading,
        );
      }
      onUpdate?.call();
    }
    if (snackBarMessage != null) {
      onError?.call(snackBarMessage);
    }
    onScrollToBottom?.call();
  }

  /// Adapter matching [ChatApiService.onUploadStatusUpdate]'s 4-positional
  /// callback signature (desktop).
  void handleFileUploadUpdate(
    String fileId,
    String? markdownContent,
    bool isUploading,
    String? snackBarMessage, {
    List<String>? pageImages,
  }) => handleUploadStatusUpdate(
    fileId,
    markdownContent,
    isUploading,
    snackBarMessage: snackBarMessage,
    pageImages: pageImages,
  );

  /// Remove an attached file by ID, cleaning up encrypted images from storage.
  void removeFile(String fileId) {
    final file = _attachedFiles.where((f) => f.id == fileId).firstOrNull;
    final encryptedPath = file?.encryptedImagePath;
    if (AgentsAttachmentStore.isRef(encryptedPath)) {
      unawaited(AgentsComposerFiles.discard(encryptedPath));
    } else if (encryptedPath != null) {
      unawaited(
        ImageStorageService.deleteEncryptedImage(encryptedPath)
            .catchError((_) {}),
      );
    }
    _attachedFiles.removeWhere((f) => f.id == fileId);
    onUpdate?.call();
  }

  /// Adds a document that is ready as it is (no upload), e.g. a chat
  /// reference snapshot.
  void addReadyFile(AttachedFile file) {
    _attachedFiles.add(file);
    onUpdate?.call();
  }

  /// Clear all attachments.
  void clearAll() {
    _attachedFiles.clear();
    onUpdate?.call();
  }

  /// Stops listening for the network. Call from the owner's dispose.
  void dispose() {
    _offlineWatcher.dispose();
  }

  /// Get files with markdown content (successfully uploaded).
  List<AttachedFile> getUploadedFiles() => _attachedFiles
      .where(
        (f) =>
            f.markdownContent != null ||
            AgentsAttachmentStore.isRef(f.encryptedImagePath),
      )
      .toList();
}
