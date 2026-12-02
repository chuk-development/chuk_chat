// lib/platform_specific/chat/handlers/file_attachment_handler.dart
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:chuk_chat/utils/io_helper.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import 'package:chuk_chat/constants/file_constants.dart';
import 'package:chuk_chat/models/chat_model.dart';
import 'package:chuk_chat/platform_specific/chat/chat_api_service.dart';
import 'package:chuk_chat/services/image_storage_service.dart';
import 'package:chuk_chat/services/image_byte_budget.dart';
import 'package:chuk_chat/services/offline_image_preparer.dart';
import 'package:chuk_chat/utils/file_upload_validator.dart';
import 'package:chuk_chat/platform_specific/chat/handlers/agents_composer_files.dart';
import 'package:chuk_chat/platform_specific/chat/handlers/scanned_pdf_pages.dart';
import 'package:chuk_chat/services/agents/agents_attachment_store.dart';

/// Handles file and image attachments
class FileAttachmentHandler {
  final List<AttachedFile> _attachedFiles = [];
  final Uuid _uuid = const Uuid();
  final ImagePicker _imagePicker = ImagePicker();
  late final ChatApiService _chatApiService;

  // Callbacks
  Function(String)? onError;
  VoidCallback? onUpdate;

  /// True while the composer belongs to an Agents thread: any file up to
  /// 25 MB goes to the host as it is, and a picture is fine for any model
  /// (the host keeps it as a file).
  bool Function()? isAgentsThread;

  bool get _agents => isAgentsThread?.call() ?? false;

  /// Guards against opening a second native picker (files, camera or gallery)
  /// while one is already open. The picker can take a moment to appear, so
  /// rapid taps on the add button would otherwise stack multiple pickers.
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

  /// Pick image from camera or gallery
  Future<void> pickImageFromSource(
    ImageSource source, {
    required bool supportsImages,
  }) async {
    supportsImages = supportsImages || _agents;
    if (!supportsImages) {
      onError?.call(
        'Image uploads are not supported by the selected model. Choose a vision-capable model in Settings.',
      );
      return;
    }

    // A picker is already open — ignore repeat taps so we never stack windows.
    if (_isPicking) return;
    _isPicking = true;
    final XFile? pickedFile;
    try {
      pickedFile = await _imagePicker.pickImage(
        source: source,
        imageQuality: 90,
      );
    } catch (error) {
      final String sourceName = source == ImageSource.camera
          ? 'camera'
          : 'photo picker';
      onError?.call('Unable to open $sourceName: $error');
      return;
    } finally {
      // Own the flag only for the picker call: clearing it here, before the
      // async processing below, keeps a later tap from releasing it while a
      // newer picker is still open.
      _isPicking = false;
    }

    if (pickedFile == null) return;

    final File file = File(pickedFile.path);
    final int fileSize = await pickedFile.length();
    final String fileName = pickedFile.name.isNotEmpty
        ? pickedFile.name
        : pickedFile.path.split('/').last;

    await _handleFileAttachment(
      file: file,
      fileName: fileName,
      fileSizeBytes: fileSize,
      supportsImages: supportsImages,
    );
  }

  /// Pick multiple images from gallery
  Future<void> pickImagesFromGallery({required bool supportsImages}) async {
    supportsImages = supportsImages || _agents;
    if (!supportsImages) {
      onError?.call(
        'Image uploads are not supported by the selected model. Choose a vision-capable model in Settings.',
      );
      return;
    }

    // A picker is already open — ignore repeat taps so we never stack windows.
    if (_isPicking) return;
    _isPicking = true;
    final List<XFile> pickedImages;
    try {
      pickedImages = await _imagePicker.pickMultiImage(imageQuality: 90);
    } catch (error) {
      onError?.call('Unable to access photo library: $error');
      return;
    } finally {
      // Own the flag only for the picker call: clearing it here, before the
      // async processing below, keeps a later tap from releasing it while a
      // newer picker is still open.
      _isPicking = false;
    }

    if (pickedImages.isEmpty) return;

    for (final XFile image in pickedImages) {
      final File file = File(image.path);
      final int fileSize = await image.length();
      final String fileName = image.name.isNotEmpty
          ? image.name
          : image.path.split('/').last;
      await _handleFileAttachment(
        file: file,
        fileName: fileName,
        fileSizeBytes: fileSize,
        supportsImages: supportsImages,
      );
    }
  }

  /// Upload files using file picker
  Future<void> uploadFiles({required bool supportsImages}) async {
    // A picker is already open — ignore repeat taps so we never stack windows.
    if (_isPicking) return;

    if (_attachedFiles.where((f) => f.isUploading).length >=
        FileConstants.maxConcurrentUploads) {
      onError?.call('Please wait for current uploads to complete');
      return;
    }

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

    if (pickedFiles.isEmpty) {
      if (kDebugMode) {
        debugPrint('File picking canceled.');
      }
      return;
    }

    for (final platformFile in pickedFiles) {
      // null means the picker could not determine the length (failed read).
      final int? fileSizeBytes = await platformFile.length();
      if (fileSizeBytes == null) {
        onError?.call('Could not read ${platformFile.name}');
        continue;
      }
      if (kIsWeb) {
        // Size first, bytes only once the file passed the checks — reading a
        // rejected 200 MB selection would take the browser heap with it.
        await _handleWebFileAttachment(
          readBytes: platformFile.readAsBytes,
          fileName: platformFile.name,
          fileSizeBytes: fileSizeBytes,
          supportsImages: supportsImages,
        );
      } else {
        final String? path = platformFile.path;
        if (path == null) continue;
        await _handleFileAttachment(
          file: File(path),
          fileName: platformFile.name,
          fileSizeBytes: fileSizeBytes,
          supportsImages: supportsImages,
        );
      }
    }
  }

  /// Attaches files that are already on disk (content shared into the app
  /// from the system share sheet). Each one passes the same type and size
  /// checks as a picked file.
  Future<void> attachLocalFiles(
    List<({String path, String name})> files, {
    required bool supportsImages,
  }) async {
    if (kIsWeb) return;
    for (final f in files) {
      final File file = File(f.path);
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
    final String extension = fileName.contains('.')
        ? fileName.split('.').last.toLowerCase()
        : '';
    if (_agents && !_isImageExtension(extension)) {
      await _keepForAgents(
        fileName: fileName,
        fileSizeBytes: fileSizeBytes,
        readBytes: file.readAsBytes,
      );
      return;
    }
    supportsImages = supportsImages || _agents;

    // Skip size check for images - they'll be compressed automatically (no size limit)
    if (!_isImageExtension(extension) &&
        fileSizeBytes > FileConstants.maxFileSizeBytes) {
      onError?.call('File "$fileName" exceeds 10MB limit');
      return;
    }

    if (extension.isEmpty ||
        !FileConstants.allowedExtensions.contains(extension)) {
      final String detail = extension.isEmpty ? '' : ': .$extension';
      onError?.call('Unsupported file type for "$fileName"$detail');
      return;
    }

    if (_isImageExtension(extension) && !supportsImages) {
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

    final String fileId = _uuid.v4();
    final bool isImage = _isImageExtension(extension);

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

    // Handle images differently - compress, encrypt, and upload to storage
    if (isImage) {
      // Validate image magic bytes before uploading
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
      _uploadEncryptedImageFromBytes(imageBytes, fileName, fileId);
    } else {
      _chatApiService.performFileUpload(file, fileName, fileId);
    }
  }

  /// Handle file attachment from bytes (web).
  ///
  /// [readBytes] is called only after the file passed the type and size
  /// checks, so a rejected file is never loaded into memory.
  Future<void> _handleWebFileAttachment({
    required Future<Uint8List> Function() readBytes,
    required String fileName,
    required int fileSizeBytes,
    required bool supportsImages,
  }) async {
    final String extension = fileName.contains('.')
        ? fileName.split('.').last.toLowerCase()
        : '';
    if (_agents && !_isImageExtension(extension)) {
      await _keepForAgents(
        fileName: fileName,
        fileSizeBytes: fileSizeBytes,
        readBytes: readBytes,
      );
      return;
    }
    supportsImages = supportsImages || _agents;

    if (!_isImageExtension(extension) &&
        fileSizeBytes > FileConstants.maxFileSizeBytes) {
      onError?.call('File "$fileName" exceeds 10MB limit');
      return;
    }

    if (extension.isEmpty ||
        !FileConstants.allowedExtensions.contains(extension)) {
      onError?.call('Unsupported file type for "$fileName"');
      return;
    }

    if (_isImageExtension(extension) && !supportsImages) {
      onError?.call('Image uploads are not supported by the selected model.');
      return;
    }

    final Uint8List bytes = await readBytes();

    final String fileId = _uuid.v4();
    final bool isImage = _isImageExtension(extension);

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

    if (isImage) {
      // Validate image magic bytes before uploading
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
      _uploadEncryptedImageFromBytes(bytes, fileName, fileId);
    } else {
      _chatApiService.performFileUploadFromBytes(bytes, fileName, fileId);
    }
  }

  /// Compress, encrypt and upload an image. With a bad network the image is
  /// kept encrypted on the device instead (an `offline://img/` path) and
  /// uploaded later; it is never dropped for that reason.
  Future<void> _uploadEncryptedImageFromBytes(
    Uint8List imageBytes,
    String fileName,
    String fileId,
  ) async {
    try {
      final String storagePath = await ImageByteBudget.runWith(
        // The pictures of this message share one byte budget
        // (image_byte_budget.dart): smaller files with more pictures, and
        // smaller again on a phone.
        ImageByteBudget.forImage(
          imagesInRequest: _attachedFiles.where((f) => f.isImage).length,
        ),
        () => OfflineImageAttach.uploadOrKeep(imageBytes),
      );
      // The name the host gets for the picture of an Agents task.
      AgentsAttachmentStore.rememberName(storagePath, fileName);

      int index = _attachedFiles.indexWhere((f) => f.id == fileId);
      if (index != -1) {
        _attachedFiles[index] = _attachedFiles[index].copyWith(
          encryptedImagePath: storagePath,
          isUploading: false,
        );
        onUpdate?.call();
      } else if (!ImageStorageService.isOfflinePath(storagePath)) {
        // Removed while it uploaded: the user cancelled it, so the copy
        // that reached the server goes too.
        unawaited(
          ImageStorageService.deleteEncryptedImage(storagePath)
              .catchError((_) {}),
        );
        return;
      }
      if (ImageStorageService.isOfflinePath(storagePath)) {
        if (index == -1) {
          // Removed while it was being stored: do not leave the file behind.
          unawaited(
            ImageStorageService.deleteOfflineImage(storagePath)
                .catchError((_) {}),
          );
        } else {
          _offlineWatcher.track();
        }
      }
    } catch (error) {
      int index = _attachedFiles.indexWhere((f) => f.id == fileId);
      // Removed while it uploaded: a cancel, not an error to report.
      if (index == -1) return;
      onError?.call('Failed to upload image "$fileName": $error');
      _attachedFiles.removeAt(index);
      onUpdate?.call();
    }
  }

  /// An Agents thread: the file is sealed on this device and uploaded to
  /// the host when the message goes out. Read only after the checks.
  Future<void> _keepForAgents({
    required String fileName,
    required int fileSizeBytes,
    required Future<Uint8List> Function() readBytes,
  }) async {
    final String? refused = AgentsComposerFiles.refusal(
      fileName: fileName,
      sizeBytes: fileSizeBytes,
      attached: _attachedFiles,
    );
    if (refused != null) {
      onError?.call(refused);
      return;
    }
    try {
      final AttachedFile kept = await AgentsComposerFiles.keep(
        id: _uuid.v4(),
        fileName: fileName,
        bytes: await readBytes(),
      );
      _attachedFiles.add(kept);
      onUpdate?.call();
    } catch (error) {
      onError?.call('Could not keep "$fileName" for the agent: $error');
    }
  }

  bool _isImageExtension(String extension) {
    return FileConstants.imageExtensions.contains(extension);
  }

  /// Handle file upload status update from ChatApiService
  void handleUploadStatusUpdate(
    String fileId,
    String? markdownContent,
    bool isUploading, {
    List<String>? pageImages,
  }) {
    int index = _attachedFiles.indexWhere((f) => f.id == fileId);
    if (index != -1) {
      if (markdownContent != null) {
        // A scanned PDF comes back as page images instead of text. Stay in
        // the uploading state until they are in encrypted storage, so
        // sending cannot race ahead of them, then swap the PDF out for the
        // pages themselves.
        final bool hasPages = pageImages != null && pageImages.isNotEmpty;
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
  }

  // Agents's private _replaceWithScannedPages/_discardPages lived here.
  // Upstream extracted the identical code into
  // handlers/scanned_pdf_pages.dart (replaceWithScannedPages /
  // discardScannedPages); handleUploadStatusUpdate above calls that one, so
  // the private copy was a duplicate and is gone. No behaviour was dropped.
  /// Remove an attached file.
  /// If the file was an uploaded image, silently deletes it from Supabase Storage.
  void removeFile(String fileId) {
    final file = _attachedFiles.where((f) => f.id == fileId).firstOrNull;
    if (AgentsAttachmentStore.isRef(file?.encryptedImagePath)) {
      unawaited(AgentsComposerFiles.discard(file?.encryptedImagePath));
    } else if (file != null && file.encryptedImagePath != null) {
      ImageStorageService.deleteEncryptedImage(file.encryptedImagePath!)
          .catchError((_) {
            // Silently ignore — user chose to remove it
          });
    }
    _attachedFiles.removeWhere((f) => f.id == fileId);
    onUpdate?.call();
  }

  /// Adds a document that is ready as it is (no upload), e.g. a chat
  /// reference snapshot (ChatReferenceService).
  void addReadyFile(AttachedFile file) {
    _attachedFiles.add(file);
    onUpdate?.call();
  }

  /// Clear all attachments
  void clearAll() {
    _attachedFiles.clear();
    onUpdate?.call();
  }

  /// Stops listening for the network. Call from the owner's dispose.
  void dispose() {
    _offlineWatcher.dispose();
  }

  /// Get files with markdown content (successfully uploaded)
  List<AttachedFile> getUploadedFiles() {
    return _attachedFiles
        .where(
          (f) =>
              f.markdownContent != null ||
              AgentsAttachmentStore.isRef(f.encryptedImagePath),
        )
        .toList();
  }
}
