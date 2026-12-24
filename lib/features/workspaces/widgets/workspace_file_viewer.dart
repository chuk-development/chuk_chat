// lib/features/workspaces/widgets/workspace_file_viewer.dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:pdfx/pdfx.dart';
import 'package:chuk_chat/features/workspaces/models/workspace_model.dart';
import 'package:chuk_chat/features/workspaces/services/workspace_storage_service.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

/// Dialog to view and edit workspace files and their markdown summaries
class WorkspaceFileViewer extends StatefulWidget {
  final WorkspaceFile file;
  final String workspaceId;

  const WorkspaceFileViewer({
    super.key,
    required this.file,
    required this.workspaceId,
  });

  static Future<void> show(
    BuildContext context,
    WorkspaceFile file,
    String workspaceId,
  ) {
    return showDialog(
      context: context,
      builder: (context) =>
          WorkspaceFileViewer(file: file, workspaceId: workspaceId),
    );
  }

  @override
  State<WorkspaceFileViewer> createState() => _WorkspaceFileViewerState();
}

class _WorkspaceFileViewerState extends State<WorkspaceFileViewer>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  bool _isLoading = true;
  String? _error;

  // Original file content
  String? _textContent;
  Uint8List? _imageBytes;
  PdfControllerPinch? _pdfController;
  PdfDocument? _document;
  bool _pdfNotSupported = false; // True if pdfx doesn't support this platform

  // Markdown summary
  String? _markdownSummary;

  // Editing state
  bool _isEditingContent = false;
  bool _isEditingMarkdown = false;
  final TextEditingController _contentController = TextEditingController();
  final TextEditingController _markdownController = TextEditingController();

  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _markdownSummary = widget.file.markdownSummary;
    _markdownController.text = _markdownSummary ?? '';
    _loadFileContent();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _contentController.dispose();
    _markdownController.dispose();
    _pdfController?.dispose();
    unawaited(_document?.close());
    super.dispose();
  }

  Future<void> _loadFileContent() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _pdfNotSupported = false;
    });

    try {
      final bytes = await WorkspaceStorageService.downloadFile(
        widget.workspaceId,
        widget.file.id,
      );

      if (!mounted) return;
      if (widget.file.isPdf) {
        // Try to load PDF - may not be supported on all platforms (e.g., Linux)
        try {
          // Await the document to catch async errors
          final pdfDocument = await PdfDocument.openData(bytes);
          if (!mounted) {
            await pdfDocument.close();
            return;
          }
          _document = pdfDocument;
          _pdfController = PdfControllerPinch(
            document: Future.value(pdfDocument),
          );
        } catch (e) {
          // pdfx doesn't support this platform (Linux, etc.)
          if (kDebugMode) {
            debugPrint('PDF preview failed: ${e.runtimeType}');
          }
          _pdfNotSupported = true;
        }
      } else if (widget.file.isImage) {
        _imageBytes = bytes;
      } else {
        _textContent = utf8.decode(bytes, allowMalformed: true);
        _contentController.text = _textContent ?? '';
      }

      if (mounted) setState(() => _isLoading = false);
    } catch (e, st) {
      logUserError(e, st, 'WorkspaceFileViewer.load');
      if (mounted) {
        setState(() {
          _error = describeError(context, e);
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _saveContent() async {
    if (_isSaving) return;

    setState(() => _isSaving = true);

    try {
      final newContent = _contentController.text;
      final newBytes = Uint8List.fromList(utf8.encode(newContent));

      await WorkspaceStorageService.updateFileContent(
        widget.workspaceId,
        widget.file.id,
        newBytes,
      );

      _textContent = newContent;
      if (mounted) setState(() => _isEditingContent = false);

      if (mounted) {
        AppNotifications.show(context, 'File saved');
      }
    } catch (e, st) {
      // The edit stays in the field, so nothing typed is lost.
      if (mounted) {
        showErrorNotice(
          context,
          e,
          stack: st,
          what: 'The file was not saved.',
          onRetry: _saveContent,
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _saveMarkdown() async {
    if (_isSaving) return;

    setState(() => _isSaving = true);

    try {
      final newMarkdown = _markdownController.text.trim();

      await WorkspaceStorageService.updateFileMarkdown(
        widget.workspaceId,
        widget.file.id,
        newMarkdown.isEmpty ? null : newMarkdown,
      );

      _markdownSummary = newMarkdown.isEmpty ? null : newMarkdown;
      if (mounted) setState(() => _isEditingMarkdown = false);

      if (mounted) {
        AppNotifications.show(context, 'Markdown saved');
      }
    } catch (e, st) {
      // The edit stays in the field, so nothing typed is lost.
      if (mounted) {
        showErrorNotice(
          context,
          e,
          stack: st,
          what: 'The summary was not saved.',
          onRetry: _saveMarkdown,
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final iconFg = Theme.of(context).resolvedIconColor;
    final bgColor = Theme.of(context).scaffoldBackgroundColor;
    final accentColor = Theme.of(context).colorScheme.primary;
    final screenSize = MediaQuery.of(context).size;

    final dialogWidth = screenSize.width * 0.8;
    final dialogHeight = screenSize.height * 0.85;

    return Dialog(
      backgroundColor: bgColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        width: dialogWidth.clamp(400.0, 1000.0),
        height: dialogHeight.clamp(400.0, 800.0),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                AppIcon(widget.file.fileIcon, color: accentColor, size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.file.fileName,
                        style: TextStyle(
                          color: iconFg,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        widget.file.fileSizeFormatted,
                        style: TextStyle(
                          color: iconFg.withValues(alpha: 0.6),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                FloatingHeaderButton(
                  icon: Icons.close,
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),

            const SizedBox(height: 16),

            // Tab bar
            TabBar(
              controller: _tabController,
              labelColor: accentColor,
              unselectedLabelColor: iconFg.withValues(alpha: 0.6),
              indicatorColor: accentColor,
              tabs: [
                Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppIcon(
                        widget.file.isPdf
                            ? Icons.picture_as_pdf
                            : widget.file.isImage
                            ? Icons.image
                            : Icons.code,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      const Text('Original'),
                    ],
                  ),
                ),
                Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const AppIcon(Icons.description, size: 18),
                      const SizedBox(width: 8),
                      const Text('Markdown'),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            // Tab content
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildOriginalContent(iconFg, accentColor),
                  _buildMarkdownContent(iconFg, accentColor),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOriginalContent(Color iconFg, Color accentColor) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIcon(Icons.error_outline, color: Colors.red, size: 48),
            const SizedBox(height: 16),
            Text(
              'The file could not be opened',
              style: TextStyle(color: iconFg, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(
                color: iconFg.withValues(alpha: 0.6),
                fontSize: 12,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _loadFileContent,
              child: const Text('Try again'),
            ),
          ],
        ),
      );
    }

    // PDF content - platform not supported fallback
    if (widget.file.isPdf && _pdfNotSupported) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIcon(Icons.picture_as_pdf, color: accentColor, size: 64),
            const SizedBox(height: 16),
            Text(
              'PDF Preview Not Available',
              style: TextStyle(
                color: iconFg,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'PDF viewing is not supported on this platform.\nUse the Markdown tab to see the AI-generated summary.',
              style: TextStyle(
                color: iconFg.withValues(alpha: 0.6),
                fontSize: 13,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            if (widget.file.hasMarkdownSummary)
              OutlinedButton.icon(
                onPressed: () => _tabController.animateTo(1),
                icon: const AppIcon(Icons.description, size: 18),
                label: const Text('View Markdown Summary'),
              ),
          ],
        ),
      );
    }

    // PDF content
    if (widget.file.isPdf && _pdfController != null) {
      return Column(
        children: [
          // PDF page indicator
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: PdfPageNumber(
              controller: _pdfController!,
              builder: (_, loadingState, page, pagesCount) => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: iconFg.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  loadingState == PdfLoadingState.loading
                      ? 'Loading...'
                      : 'Page $page of $pagesCount',
                  style: TextStyle(color: iconFg, fontSize: 12),
                ),
              ),
            ),
          ),
          // PDF viewer
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: iconFg.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: iconFg.withValues(alpha: 0.2)),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: PdfViewPinch(
                  controller: _pdfController!,
                  builders: PdfViewPinchBuilders<DefaultBuilderOptions>(
                    options: const DefaultBuilderOptions(),
                    documentLoaderBuilder: (_) =>
                        const Center(child: CircularProgressIndicator()),
                    pageLoaderBuilder: (_) =>
                        const Center(child: CircularProgressIndicator()),
                    errorBuilder: (_, error) {
                      logUserError(error, null, 'WorkspaceFileViewer.pdf');
                      return const Center(
                        child: Text(
                          'This PDF could not be shown. It may be damaged.',
                          style: TextStyle(color: Colors.red),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    // Image content
    if (widget.file.isImage && _imageBytes != null) {
      return InteractiveViewer(
        minScale: 0.5,
        maxScale: 4.0,
        child: Center(child: Image.memory(_imageBytes!, fit: BoxFit.contain)),
      );
    }

    // Text content
    if (_textContent != null) {
      return Column(
        children: [
          // Edit toggle
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (_isEditingContent) ...[
                TextButton(
                  onPressed: () {
                    _contentController.text = _textContent ?? '';
                    setState(() => _isEditingContent = false);
                  },
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _isSaving ? null : _saveContent,
                  child: _isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Save'),
                ),
              ] else
                IconButton(
                  icon: AppIcon(Icons.edit, color: iconFg),
                  onPressed: () => setState(() => _isEditingContent = true),
                  tooltip: 'Edit',
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: iconFg.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: iconFg.withValues(alpha: 0.2)),
              ),
              child: _isEditingContent
                  ? TextField(
                      controller: _contentController,
                      maxLines: null,
                      expands: true,
                      style: TextStyle(
                        color: iconFg,
                        fontFamily: 'monospace',
                        fontSize: 13,
                      ),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.all(12),
                      ),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: SelectableText(
                        _textContent!,
                        style: TextStyle(
                          color: iconFg,
                          fontFamily: 'monospace',
                          fontSize: 13,
                        ),
                      ),
                    ),
            ),
          ),
        ],
      );
    }

    return Center(
      child: Text(
        'No content available',
        style: TextStyle(color: iconFg.withValues(alpha: 0.6)),
      ),
    );
  }

  Widget _buildMarkdownContent(Color iconFg, Color accentColor) {
    return Column(
      children: [
        // Edit toggle
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (_isEditingMarkdown) ...[
              TextButton(
                onPressed: () {
                  _markdownController.text = _markdownSummary ?? '';
                  setState(() => _isEditingMarkdown = false);
                },
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: _isSaving ? null : _saveMarkdown,
                child: _isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save'),
              ),
            ] else
              IconButton(
                icon: AppIcon(Icons.edit, color: iconFg),
                onPressed: () => setState(() => _isEditingMarkdown = true),
                tooltip: 'Edit',
              ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: iconFg.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: iconFg.withValues(alpha: 0.2)),
            ),
            child: _isEditingMarkdown
                ? TextField(
                    controller: _markdownController,
                    maxLines: null,
                    expands: true,
                    style: TextStyle(color: iconFg, fontSize: 14),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.all(12),
                      hintText: 'Enter markdown summary...',
                      hintStyle: TextStyle(
                        color: iconFg.withValues(alpha: 0.4),
                      ),
                    ),
                  )
                : _markdownSummary != null && _markdownSummary!.isNotEmpty
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: MarkdownWidget(
                      data: _markdownSummary!,
                      selectable: true,
                      config: MarkdownConfig(
                        configs: [
                          PConfig(
                            textStyle: TextStyle(color: iconFg, fontSize: 14),
                          ),
                          H1Config(
                            style: TextStyle(
                              color: iconFg,
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          H2Config(
                            style: TextStyle(
                              color: iconFg,
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          H3Config(
                            style: TextStyle(
                              color: iconFg,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          CodeConfig(
                            style: TextStyle(
                              color: accentColor,
                              fontFamily: 'monospace',
                            ),
                          ),
                          PreConfig(
                            textStyle: TextStyle(
                              color: accentColor,
                              fontFamily: 'monospace',
                            ),
                            decoration: BoxDecoration(
                              color: iconFg.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AppIcon(
                          Icons.description_outlined,
                          size: 48,
                          color: iconFg.withValues(alpha: 0.3),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'No markdown summary yet',
                          style: TextStyle(
                            color: iconFg.withValues(alpha: 0.6),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: () =>
                              setState(() => _isEditingMarkdown = true),
                          icon: const AppIcon(Icons.add),
                          label: const Text('Add summary'),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}
