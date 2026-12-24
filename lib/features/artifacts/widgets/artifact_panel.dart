// lib/features/artifacts/widgets/artifact_panel.dart
import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:markdraw/markdraw.dart' as markdraw;

import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/core/network/api_config_service.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_storage_service.dart';
import 'package:chuk_chat/core/files/file_save_service.dart';
import 'package:chuk_chat/features/media/services/pdf_attachment_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/tools/handlers/typst_tools.dart'
    as typst_tools;
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';
import 'package:chuk_chat/features/artifacts/drawing/excalidraw_svg_export.dart';
import 'package:chuk_chat/features/artifacts/preview/html_artifact_view.dart';
import 'package:chuk_chat/shared/layout/pane_header.dart';
import 'package:chuk_chat/features/artifacts/preview/retained_preview.dart';
import 'package:chuk_chat/shared/components/components.dart';
import 'package:chuk_chat/features/artifacts/widgets/artifact_history_strip.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_toolbar_button.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_panel.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_document.dart';
import 'package:chuk_chat/shared/widgets/anchored_menu.dart';
import 'package:chuk_chat/shared/widgets/menu_tile_group.dart';
import 'package:chuk_chat/features/artifacts/drawing/technical_drawing_svg_export.dart';
import 'package:chuk_chat/features/artifacts/drawing/technical_drawing_widget.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/features/artifacts/widgets/artifact_version_diff.dart';

class ArtifactPanel extends StatefulWidget {
  const ArtifactPanel({
    super.key,
    required this.artifact,
    this.onClose,
    this.onOpenSourceChat,
    this.showHeader = true,
    this.local = false,
    this.tabbed = false,
    this.previewChatId,
    this.loadHistory = ArtifactStorageService.loadVersionHistory,
  });

  final ArtifactDocument artifact;
  final VoidCallback? onClose;

  /// Optional jump to the chat this artifact was generated in. When set,
  /// the panel shows a header button that lets the user open the source
  /// conversation in the main chat area.
  final void Function(String chatId)? onOpenSourceChat;
  final bool showHeader;

  /// Ephemeral files, including Sidekick output, have no encrypted row.
  final bool local;

  /// The desktop tab strip already carries the document title and close action.
  final bool tabbed;

  /// Only the active chat pane can send selections back to a composer.
  final String? previewChatId;
  final Future<List<ArtifactVersionSnapshot>> Function(
    String id, {
    required bool forceRefresh,
  })
  loadHistory;

  @override
  State<ArtifactPanel> createState() => _ArtifactPanelState();
}

enum _ArtifactViewMode { preview, code }

enum _HistoryTarget { page, before, after }

class _ArtifactPanelState extends State<ArtifactPanel> {
  bool _loadingVersions = true;
  final _preview = ArtifactPreviewController();
  bool _busy = false;
  List<ArtifactVersionSnapshot> _versions = const [];
  int? _selectedVersion;
  (int, int)? _comparison;
  _HistoryTarget? _history;
  String? _selectedVersionContent;
  _ArtifactViewMode _viewMode = _ArtifactViewMode.preview;

  /// True when the user has picked a snapshot older than the live row.
  /// Disables editing so saving from a historical view doesn't silently
  /// fork off the latest version.
  bool get _isViewingHistory =>
      _selectedVersion != null && _selectedVersion != widget.artifact.version;

  /// All artifacts currently available in this chat. Used for the
  /// switcher button in the header. Refreshed on mount + on every
  /// `ArtifactStorageService.changes` event.
  List<ArtifactDocument> _chatArtifacts = const [];
  StreamSubscription<void>? _artifactsChangesSub;

  /// Captures the visual rendering (SVG / technical drawing) for PNG export.
  final GlobalKey _visualCaptureKey = GlobalKey();
  final GlobalKey _historyCaptureKey = GlobalKey();

  /// Artifact types that have both a rendered preview and a source-code view.
  static const Set<ArtifactType> _dualViewTypes = {
    ArtifactType.markdown,
    ArtifactType.svg,
    ArtifactType.technicalDrawing,
    ArtifactType.typst,
    ArtifactType.excalidraw,
    ArtifactType.html,
  };

  bool get _hasDualView =>
      _dualViewTypes.contains(widget.artifact.type) ||
      (widget.artifact.type == ArtifactType.code &&
          webPreviewLanguage(
                widget.artifact.language ?? '',
                _effectiveContent,
              ) !=
              null);

  String get _codeLanguageHint => switch (widget.artifact.type) {
    ArtifactType.svg => 'xml',
    ArtifactType.markdown => 'markdown',
    ArtifactType.technicalDrawing => 'json',
    ArtifactType.typst => 'typst',
    ArtifactType.excalidraw => 'json',
    ArtifactType.html => 'html',
    ArtifactType.code => widget.artifact.language?.trim() ?? '',
    _ => '',
  };

  @override
  void initState() {
    super.initState();
    _selectedVersion = widget.artifact.version;
    if (widget.local) {
      _loadingVersions = false;
      return;
    }
    _loadVersions();
    if (!widget.tabbed) {
      _loadChatArtifacts();
      _artifactsChangesSub = ArtifactStorageService.changes.listen(
        (_) => _loadChatArtifacts(),
      );
    }
    ArtifactStorageService.pendingInitialOpen.addListener(
      _onPendingVersionChanged,
    );
  }

  Future<void> _loadChatArtifacts() async {
    final chatId = widget.artifact.chatId;
    try {
      final all = await ArtifactStorageService.loadArtifactsForChat(chatId);
      if (!mounted) return;
      setState(() => _chatArtifacts = all);
    } catch (_) {
      // Non-fatal: the switcher just won't populate on error.
    }
  }

  @override
  void didUpdateWidget(covariant ArtifactPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.artifact.id != widget.artifact.id ||
        oldWidget.artifact.version != widget.artifact.version) {
      _selectedVersion = widget.artifact.version;
      _selectedVersionContent = null;
      _comparison = null;
      _history = null;
      _versions = const [];
      if (!widget.local) _loadVersions();
    }
  }

  @override
  void dispose() {
    ArtifactStorageService.pendingInitialOpen.removeListener(
      _onPendingVersionChanged,
    );
    _artifactsChangesSub?.cancel();
    super.dispose();
  }

  void _switchActiveArtifact(ArtifactDocument target) {
    if (target.id == widget.artifact.id) return;
    ArtifactStorageService.activeArtifactNotifier.value = target;
    ArtifactStorageService.requestOpen(artifactId: target.id);
  }

  void _onPendingVersionChanged() {
    if (!mounted) return;
    // Apply immediately if versions are already loaded; otherwise
    // _loadVersions() will pick the pending value up after its fetch.
    if (!_loadingVersions && _versions.isNotEmpty) {
      _applyPendingInitialVersion();
    }
  }

  Future<void> _loadVersions() async {
    setState(() => _loadingVersions = true);
    final page = widget.artifact;
    bool current() =>
        mounted &&
        page.id == widget.artifact.id &&
        page.version == widget.artifact.version;
    try {
      final versions = await widget.loadHistory(page.id, forceRefresh: true);
      if (!current()) return;
      setState(() {
        _versions = versions;
        _loadingVersions = false;
      });
      _applyPendingInitialVersion();
    } catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint('Failed to load artifact versions: $error\n$stackTrace');
      }
      if (!current()) return;
      setState(() {
        _versions = const [];
        _loadingVersions = false;
      });
    }
  }

  void _applyPendingInitialVersion() {
    final pending = ArtifactStorageService.pendingInitialOpen.value;
    if (pending == null) return;
    // Do NOT consume a request targeting a different artifact — it belongs
    // to the panel state that will be built once the active artifact swaps
    // to `pending.artifactId`.
    if (pending.artifactId != widget.artifact.id) return;
    ArtifactStorageService.pendingInitialOpen.value = null;
    if (_comparison != null || _history != null) {
      setState(() {
        _comparison = null;
        _history = null;
      });
    }
    final target = pending.version;
    if (target == null || target == widget.artifact.version) {
      if (_selectedVersion != widget.artifact.version ||
          _selectedVersionContent != null) {
        setState(() {
          _selectedVersion = widget.artifact.version;
          _selectedVersionContent = null;
        });
      }
      return;
    }
    final found = _versions.where((v) => v.version == target).firstOrNull;
    if (found == null) return;
    setState(() {
      _selectedVersion = target;
      _selectedVersionContent = found.content;
    });
  }

  Future<void> _copyContent() async {
    await Clipboard.setData(ClipboardData(text: _effectiveContent));
    if (!mounted) return;
    AppNotifications.show(
      context,
      Localizations.localeOf(context).languageCode == 'de'
          ? 'Quelltext kopiert'
          : 'Source copied',
    );
  }

  /// Formats offered for download based on artifact type.
  List<_DownloadFormat> _availableFormats() {
    switch (widget.artifact.type) {
      case ArtifactType.technicalDrawing:
        return const [
          _DownloadFormat('PNG image', 'png'),
          _DownloadFormat('SVG vector', 'svg'),
          _DownloadFormat('JSON source', 'json'),
        ];
      case ArtifactType.svg:
        return const [
          _DownloadFormat('PNG image', 'png'),
          _DownloadFormat('SVG source', 'svg'),
        ];
      case ArtifactType.typst:
        return const [
          _DownloadFormat('PDF document', 'pdf'),
          _DownloadFormat('Word document (.docx)', 'docx'),
          _DownloadFormat('Typst source', 'typ'),
        ];
      case ArtifactType.excalidraw:
        return const [
          _DownloadFormat('Excalidraw file', 'excalidraw'),
          _DownloadFormat('SVG vector', 'svg'),
        ];
      case ArtifactType.html:
        return const [
          _DownloadFormat('HTML source', 'html'),
          _DownloadFormat('PNG screenshot', 'png'),
        ];
      case ArtifactType.code:
      case ArtifactType.markdown:
      case ArtifactType.mermaid:
        return [
          _DownloadFormat(
            '${widget.artifact.type.defaultExtension.toUpperCase()} file',
            _fileExtensionForArtifact(widget.artifact),
          ),
        ];
    }
  }

  Future<Uint8List?> _bytesForFormat(String ext) async {
    switch (ext) {
      case 'png':
        return _captureVisualAsPng();
      case 'svg':
        // Technical drawing → generate SVG from JSON
        if (widget.artifact.type == ArtifactType.technicalDrawing) {
          final svg = technicalDrawingToSvg(_effectiveContent);
          if (svg == null) return null;
          return Uint8List.fromList(utf8.encode(svg));
        }
        // Excalidraw → generate SVG from scene JSON
        if (widget.artifact.type == ArtifactType.excalidraw) {
          final svg = excalidrawToSvg(_effectiveContent);
          if (svg == null) return null;
          return Uint8List.fromList(utf8.encode(svg));
        }
        // SVG artifact → raw content
        return Uint8List.fromList(utf8.encode(_effectiveContent));
      case 'excalidraw':
        return Uint8List.fromList(utf8.encode(_effectiveContent));
      case 'pdf':
      case 'docx':
        if (widget.artifact.type == ArtifactType.typst) {
          final baseUrl = ApiConfigService.apiBaseUrl;
          final token = SupabaseService.auth.currentSession?.accessToken;
          if (baseUrl.isEmpty) {
            return null;
          }
          final result = await typst_tools.compileTypstToPdf(
            serverHttpUrl: baseUrl,
            accessToken: token,
            source: _effectiveContent,
            format: ext,
          );
          return result.bytes;
        }
        return null;
      default:
        return Uint8List.fromList(utf8.encode(_effectiveContent));
    }
  }

  Future<Uint8List?> _captureVisualAsPng() async {
    final ctx = (_isViewingHistory ? _historyCaptureKey : _visualCaptureKey)
        .currentContext;
    if (ctx == null) return null;
    final boundary = ctx.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final image = await boundary.toImage(pixelRatio: 3.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _showDownloadMenu(
    BuildContext anchor, {
    bool includeCopy = false,
  }) async {
    final formats = _availableFormats();
    if (!includeCopy && formats.length == 1) {
      return _downloadAs(formats.first.ext);
    }
    final selected = await showAnchoredMenu<String>(
      anchor,
      color: Theme.of(anchor).colorScheme.surfaceContainerLow,
      items: [
        if (includeCopy)
          PopupMenuItem<String>(
            value: 'copy_source',
            padding: EdgeInsets.zero,
            child: MenuActionRow(icon: Icons.copy_outlined, label: _copyLabel),
          ),
        for (final f in formats)
          PopupMenuItem<String>(
            value: f.ext,
            padding: EdgeInsets.zero,
            child: MenuActionRow(icon: Icons.download_outlined, label: f.label),
          ),
      ],
    );
    if (!mounted || selected == null) return;
    if (selected == 'copy_source') return _copyContent();
    await _downloadAs(selected);
  }

  Future<void> _downloadAs(String ext) async {
    if (_busy) return;
    setState(() => _busy = true);

    final artifact = widget.artifact;
    final suggestedName =
        '${artifact.id}-v${_selectedVersion ?? artifact.version}.$ext';

    try {
      final bytes = await _bytesForFormat(ext);
      if (bytes == null) {
        if (mounted) {
          AppNotifications.error(
            context,
            'This page could not be turned into a .$ext file. '
            'Try another format.',
          );
        }
        return;
      }

      final result = await FileSaveService.save(
        bytes: bytes,
        suggestedName: suggestedName,
        dialogTitle: 'Save page',
        allowedExtensions: [ext],
      );
      if (!mounted) return;
      switch (result.outcome) {
        case SaveOutcome.savedToFolder:
        case SaveOutcome.savedViaPicker:
          AppNotifications.show(context, 'Saved to ${result.path}');
        case SaveOutcome.savedViaShare:
        case SaveOutcome.cancelled:
          break;
        case SaveOutcome.failed:
          AppNotifications.error(
            context,
            'The page was not saved. Choose another folder and try again.',
            actionLabel: 'Try again',
            onAction: () => _downloadAs(ext),
          );
      }
    } catch (error, stackTrace) {
      if (mounted) {
        showErrorNotice(
          context,
          error,
          stack: stackTrace,
          what: 'The page was not saved.',
          onRetry: () => _downloadAs(ext),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  String _fileExtensionForArtifact(ArtifactDocument artifact) {
    if (artifact.type == ArtifactType.code &&
        artifact.language != null &&
        artifact.language!.trim().isNotEmpty) {
      final language = artifact.language!.trim().toLowerCase();
      const languageToExtension = <String, String>{
        'javascript': 'js',
        'typescript': 'ts',
        'python': 'py',
        'dart': 'dart',
        'kotlin': 'kt',
        'java': 'java',
        'csharp': 'cs',
        'cpp': 'cpp',
        'c++': 'cpp',
        'c': 'c',
        'objective-c': 'm',
        'swift': 'swift',
        'ruby': 'rb',
        'php': 'php',
        'go': 'go',
        'rust': 'rs',
        'shell': 'sh',
        'bash': 'sh',
        'json': 'json',
        'yaml': 'yaml',
        'yml': 'yml',
        'html': 'html',
        'css': 'css',
        'scss': 'scss',
        'sql': 'sql',
        'xml': 'xml',
      };
      return languageToExtension[language] ?? language;
    }
    return artifact.type.defaultExtension;
  }

  Future<void> _selectVersion(int? version) async {
    if (version == null || version == _selectedVersion) return;

    if (version == widget.artifact.version) {
      setState(() {
        _selectedVersion = version;
        _selectedVersionContent = null;
      });
      return;
    }

    final found = _versions.where((v) => v.version == version).firstOrNull;
    if (found == null) return;

    setState(() {
      _selectedVersion = version;
      _selectedVersionContent = found.content;
    });
  }

  String get _effectiveContent =>
      _selectedVersionContent ?? widget.artifact.content;

  ArtifactType get _effectiveType => widget.artifact.type;

  bool get _de => Localizations.localeOf(context).languageCode == 'de';
  String get _copyLabel => _de ? 'Quelltext kopieren' : 'Copy source';

  ArtifactVersionSnapshot _version(int version) {
    final page = widget.artifact;
    if (version == page.version) {
      return ArtifactVersionSnapshot(
        artifactId: page.id,
        version: version,
        content: page.content,
        attachmentPath: page.attachmentPath,
        createdAt: page.updatedAt,
      );
    }
    return _versions.firstWhere((snapshot) => snapshot.version == version);
  }

  void _compare() {
    final latest = widget.artifact.version;
    final older = _versions
        .where((snapshot) => snapshot.version < latest)
        .map((snapshot) => snapshot.version);
    if (older.isEmpty) return;
    final before = older.contains(_selectedVersion)
        ? _selectedVersion
        : older.reduce((a, b) => a > b ? a : b);
    if (before == null) return;
    setState(() {
      _comparison = (before, latest);
      _history = null;
    });
  }

  void _toggleHistory(_HistoryTarget target) => setState(() {
    _history = _history == target ? null : target;
  });

  Widget _historyStrip(_HistoryTarget target) {
    final pair = _comparison;
    final selected = pair == null
        ? _selectedVersion ?? widget.artifact.version
        : target == _HistoryTarget.before
        ? pair.$1
        : pair.$2;
    return ArtifactHistoryStrip(
      latest: widget.artifact,
      history: _versions,
      selected: selected,
      onCompare: pair == null ? _compare : null,
      onSelect: (v) {
        if (pair == null) {
          _selectVersion(v);
          return;
        }
        // Picking the other side swaps the pair instead of comparing a
        // snapshot with itself.
        setState(() {
          _comparison = target == _HistoryTarget.before
              ? (v, v == pair.$2 ? pair.$1 : pair.$2)
              : (v == pair.$1 ? pair.$2 : pair.$1, v);
        });
      },
    );
  }

  Widget _buttons(BuildContext context, BoxConstraints size) {
    final theme = Theme.of(context);
    final chat = widget.previewChatId;
    final canInspect =
        (_effectiveType == ArtifactType.html ||
            (_effectiveType == ArtifactType.code && _hasDualView)) &&
        chat != null &&
        chat == widget.artifact.chatId;
    final inspector =
        canInspect &&
        _viewMode == _ArtifactViewMode.preview &&
        !_isViewingHistory;
    final hasHistory =
        !widget.local && (widget.artifact.version > 1 || _versions.length > 1);
    final canCompare = _versions.any(
      (v) => v.version < widget.artifact.version,
    );
    final pair = _comparison;
    final extent = PreviewToolbarButton.extent(context);
    final modeWidth = _hasDualView ? _ViewModeToggle.width : 64.0;
    // Keep History under the pointer when the inspector disappears on a
    // snapshot. Otherwise a narrow pane can replace it with Copy mid-click.
    final baseWidth = (canInspect ? extent : 0) + (hasHistory ? 76 : 0);
    final narrow = size.maxWidth < modeWidth + baseWidth + extent * 2 + 8;
    Widget versionButton(int version, _HistoryTarget target, String label) =>
        SizedBox(
          width: 52,
          child: PreviewToolbarButton(
            tooltip: label,
            label: 'v$version',
            selected: _history == target,
            onPressed: () => _toggleHistory(target),
          ),
        );
    final actions = pair != null
        ? <Widget>[
            versionButton(
              pair.$1,
              _HistoryTarget.before,
              _de ? 'Vorher' : 'Before',
            ),
            const HugeIcon(HugeIcons.arrowRight01, size: 15),
            versionButton(
              pair.$2,
              _HistoryTarget.after,
              _de ? 'Nachher' : 'After',
            ),
            PreviewToolbarButton(
              icon: HugeIcons.cancel01,
              tooltip: _de ? 'Vergleich schließen' : 'Close comparison',
              onPressed: () => setState(() {
                _comparison = null;
                _history = null;
              }),
            ),
          ]
        : <Widget>[
            if (inspector)
              ArtifactInspector.button(
                key: ValueKey((widget.artifact.id, _selectedVersion)),
                controller: _preview,
                onElementSelected: (element) => referenceElement(
                  context,
                  chat,
                  element,
                  page: widget.artifact.id,
                ),
              ),
            if (hasHistory)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 76),
                child: PreviewToolbarButton(
                  icon: HugeIcons.clock01,
                  tooltip: _de ? 'Versionsverlauf' : 'Version history',
                  label: 'v${_selectedVersion ?? widget.artifact.version}',
                  selected: _history == _HistoryTarget.page,
                  busy: _loadingVersions,
                  onPressed: canCompare
                      ? () => _toggleHistory(_HistoryTarget.page)
                      : null,
                ),
              ),
            if (!narrow)
              PreviewToolbarButton(
                icon: HugeIcons.copy01,
                tooltip: _copyLabel,
                onPressed: _copyContent,
              ),
            Builder(
              builder: (anchor) => PreviewToolbarButton(
                icon: narrow ? HugeIcons.moreHorizontal : HugeIcons.download01,
                busy: _busy,
                tooltip: narrow
                    ? (_de ? 'Weitere Optionen' : 'More')
                    : (_de ? 'Herunterladen' : 'Download'),
                onPressed: _busy
                    ? null
                    : () => _showDownloadMenu(anchor, includeCopy: narrow),
              ),
            ),
          ];
    final view = _hasDualView
        ? _ViewModeToggle(
            mode: _viewMode,
            onChanged: (mode) => setState(() => _viewMode = mode),
          )
        : Text(
            _codeLanguageHint.isEmpty
                ? _effectiveType.displayLabel
                : _codeLanguageHint.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          );
    final actionWidth = pair != null
        ? 119 + extent
        : baseWidth + (narrow ? extent : extent * 2);
    if (size.maxWidth < actionWidth + modeWidth + 6) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(alignment: Alignment.centerLeft, child: view),
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: actions,
          ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(
          child: Align(alignment: Alignment.centerLeft, child: view),
        ),
        const SizedBox(width: 6),
        ...actions,
      ],
    );
  }

  Widget _renderer(
    ArtifactVersionSnapshot version, {
    required bool live,
    bool comparing = false,
  }) {
    final page = widget.artifact;
    return _ArtifactRenderer(
      type: page.type,
      language: page.language,
      content: version.content,
      attachmentPath: version.attachmentPath,
      artifactId: page.id,
      title: page.title,
      captureKey: comparing
          ? null
          : live
          ? _visualCaptureKey
          : _historyCaptureKey,
      forceCodeView:
          !comparing && _hasDualView && _viewMode == _ArtifactViewMode.code,
      codeLanguageHint: _codeLanguageHint,
      readOnly: widget.local || !live,
      previewChatId: live && widget.previewChatId == page.chatId
          ? widget.previewChatId
          : null,
      controller: _preview,
    );
  }

  Widget _comparisonBody((int, int) pair) {
    final before = _version(pair.$1);
    final after = _version(pair.$2);
    Widget changes() => ArtifactVersionDiff(
      before: before.content,
      after: after.content,
      language: _codeLanguageHint,
    );
    if (!_hasDualView) return changes();
    Widget pane(ArtifactVersionSnapshot snapshot) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 6),
            child: Text(
              'Version ${snapshot.version}',
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
          Expanded(
            child: PrimaryScrollController.none(
              child: _renderer(snapshot, live: false, comparing: true),
            ),
          ),
        ],
      ),
    );
    final code = _viewMode == _ArtifactViewMode.code;
    return Stack(
      fit: StackFit.expand,
      children: [
        RetainedPreview(
          visible: !code,
          child: LayoutBuilder(
            builder: (_, size) {
              final wide = size.maxWidth >= 720;
              return Flex(
                direction: wide ? Axis.horizontal : Axis.vertical,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  pane(before),
                  wide
                      ? const VerticalDivider(width: 18)
                      : const Divider(height: 18),
                  pane(after),
                ],
              );
            },
          ),
        ),
        if (code) changes(),
      ],
    );
  }

  Widget _body() {
    final pair = _comparison;
    // Keep the actual page alive while reading history. Historical panes
    // have no model bindings, selection tool or pending edit flusher.
    final latest = widget.artifact.version;
    final selected = _selectedVersion ?? latest;
    return Stack(
      fit: StackFit.expand,
      children: [
        RetainedPreview(
          visible: pair == null && selected == latest,
          child: _renderer(_version(latest), live: true),
        ),
        if (pair != null)
          _comparisonBody(pair)
        else if (selected != latest)
          _renderer(_version(selected), live: false),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        if (widget.showHeader) ...[
          if (!widget.tabbed)
            PaneHeader(
              icon: _iconForType(_effectiveType),
              title: _ArtifactSwitcher(
                current: widget.artifact,
                all: _chatArtifacts,
                onSelect: _switchActiveArtifact,
              ),
              actions: [
                if (widget.onOpenSourceChat case final open?)
                  FloatingHeaderButton(
                    icon: Icons.forum_outlined,
                    tooltip: _de
                        ? 'Ursprünglichen Chat öffnen'
                        : 'Open source chat',
                    onPressed: () => open(widget.artifact.chatId),
                  ),
                if (widget.onClose case final close?)
                  FloatingHeaderButton(
                    icon: Icons.close,
                    onPressed: close,
                    tooltip: MaterialLocalizations.of(context)
                        .closeButtonTooltip,
                  ),
              ],
            ),
          TooltipTheme(
            data: TooltipTheme.of(context).copyWith(preferBelow: false),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: theme.colorScheme.onSurface.withValues(alpha: .08),
                  ),
                ),
              ),
              child: LayoutBuilder(builder: _buttons),
            ),
          ),
        ],
        if (_history case final target?) _historyStrip(target),
        if (_comparison == null && _isViewingHistory && _history == null)
          _HistoryReadOnlyBanner(
            selectedVersion: _selectedVersion ?? widget.artifact.version,
            latestVersion: widget.artifact.version,
            onSwitchToLatest: () => _selectVersion(widget.artifact.version),
          ),
        Expanded(
          child: Padding(padding: const EdgeInsets.all(10), child: _body()),
        ),
      ],
    );
  }
}

class ArtifactBottomSheet extends StatelessWidget {
  const ArtifactBottomSheet({super.key, this.onOpenSourceChat});

  /// Mobile equivalent of the desktop side panel's source-chat button:
  /// dismisses the sheet and switches the underlying chat UI to the
  /// conversation that produced this artifact.
  final void Function(String chatId)? onOpenSourceChat;

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 1.0,
      minChildSize: 0.6,
      maxChildSize: 1.0,
      expand: false,
      snap: true,
      snapSizes: const [0.6, 1.0],
      builder: (context, scrollController) {
        return PrimaryScrollController(
          controller: scrollController,
          child: Material(
            color: Theme.of(context).scaffoldBackgroundColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                // Drag handle — tap/drag to dismiss.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragEnd: (details) {
                    if ((details.primaryVelocity ?? 0) > 250) {
                      Navigator.of(context).maybePop();
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Container(
                      width: 44,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.onSurface
                            .withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: ValueListenableBuilder<ArtifactDocument?>(
                    valueListenable:
                        ArtifactStorageService.activeArtifactNotifier,
                    builder: (context, artifact, _) {
                      if (artifact == null) {
                        return const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('No page selected.'),
                          ),
                        );
                      }
                      return ArtifactPanel(
                        artifact: artifact,
                        onClose: () => Navigator.of(context).maybePop(),
                        onOpenSourceChat: onOpenSourceChat == null
                            ? null
                            : (chatId) {
                                Navigator.of(context).maybePop();
                                onOpenSourceChat!(chatId);
                              },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ArtifactRenderer extends StatelessWidget {
  const _ArtifactRenderer({
    required this.controller,
    required this.type,
    required this.content,
    this.language,
    this.attachmentPath,
    this.artifactId,
    this.title,
    this.captureKey,
    this.forceCodeView = false,
    this.previewChatId,
    this.codeLanguageHint = '',
    this.readOnly = false,
  });

  final ArtifactPreviewController controller;
  final ArtifactType type;
  final String content;
  final String? language;
  final String? attachmentPath;
  final String? artifactId;
  final String? title;
  final bool forceCodeView;
  final String? previewChatId;
  final String codeLanguageHint;

  /// True when the user has selected a non-current snapshot. Forces
  /// editor widgets (e.g. markdraw) into a non-mutating mode so saves
  /// can't accidentally fork a new version off a historical body.
  final bool readOnly;

  /// Attached to visual artifacts (SVG, technical drawings) so parent can
  /// capture a PNG via RenderRepaintBoundary.toImage().
  final GlobalKey? captureKey;

  Widget _buildVisualView(BuildContext context, Color iconFg) {
    switch (type) {
      case ArtifactType.svg:
        return _ZoomableVisual(
          key: ValueKey('zoom_svg_${artifactId ?? ""}'),
          child: RepaintBoundary(
            key: captureKey,
            child: Container(
              color: Colors.white,
              child: SvgPicture.string(
                content,
                fit: BoxFit.contain,
                placeholderBuilder: (context) => const Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(),
                ),
              ),
            ),
          ),
        );
      case ArtifactType.technicalDrawing:
        return _ZoomableVisual(
          key: ValueKey('zoom_td_${artifactId ?? ""}'),
          child: RepaintBoundary(
            key: captureKey,
            child: TechnicalDrawingWidget(jsonString: content),
          ),
        );
      case ArtifactType.excalidraw:
        return RepaintBoundary(
          key: captureKey,
          child: _ExcalidrawMarkdrawEditor(
            // Key changes when readOnly flips so didUpdateWidget can't
            // be tricked into keeping a previously-registered flusher
            // alive on a historical view.
            key: ValueKey('mkdr_${artifactId ?? ""}_${readOnly ? "ro" : "rw"}'),
            artifactId: artifactId,
            title: title,
            jsonString: content,
            readOnly: readOnly,
          ),
        );
      case ArtifactType.typst:
        return _TypstPdfRenderer(
          key: ValueKey('typst_${artifactId ?? ""}'),
          source: content,
          attachmentPath: attachmentPath,
          artifactId: artifactId,
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _code() =>
      ArtifactSourceView(code: content, language: codeLanguageHint);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final iconFg = theme.resolvedIconColor;
    final Widget preview;
    if (type == ArtifactType.html || type == ArtifactType.code) {
      final html = type == ArtifactType.html
          ? content
          : previewDocument(language ?? '', content);
      if (html == null) return _code();
      final chat = previewChatId;
      preview = chat == null
          ? HtmlArtifactView(
              key: ValueKey(artifactId),
              html: html,
              captureKey: captureKey,
            )
          : InteractiveHtml(
              chatId: chat,
              html: html,
              page: artifactId,
              controller: controller,
              captureKey: captureKey,
            );
    } else if (type == ArtifactType.markdown) {
      preview = SingleChildScrollView(
        child: MarkdownMessage(
          text: content,
          textColor: iconFg,
          backgroundColor: theme.scaffoldBackgroundColor,
        ),
      );
    } else if (type == ArtifactType.mermaid) {
      return _code();
    } else {
      preview = _buildVisualView(context, iconFg);
    }

    // Only the foreground child may take focus or receive DOM commands.
    // The preview owns its live browser, PDF page or drawing editor.
    return Stack(
      fit: StackFit.expand,
      children: [
        RetainedPreview(visible: !forceCodeView, child: preview),
        if (forceCodeView) _code(),
      ],
    );
  }
}

/// Native cross-platform Excalidraw editor backed by the `markdraw`
/// package. Loads the scene JSON into a controller and lets the user
/// edit live — but **never** mutates existing artifact versions. Every
/// persisted change is a fresh version via
/// [ArtifactStorageService.rewriteArtifact]; user edits are held in
/// memory until the chat-send pipeline flushes them (or the editor is
/// disposed). That way "Version 1" stays exactly what the AI authored
/// and the user's scribbles land in "Version 2", "Version 3", ….
///
/// A flush callback is registered with
/// [ArtifactStorageService.registerPendingFlusher] so
/// `ArtifactContextService.buildArtifactsSystemMessage` can force any
/// pending edits to a new version before the AI's next request reads
/// the artifact body.
class _ExcalidrawMarkdrawEditor extends StatefulWidget {
  const _ExcalidrawMarkdrawEditor({
    super.key,
    required this.jsonString,
    this.artifactId,
    this.title,
    this.readOnly = false,
  });

  final String jsonString;
  final String? artifactId;

  /// Forwarded to the markdraw controller via `renameDocument` so the
  /// `appState.name` field in the serialized `.excalidraw` JSON carries
  /// the artifact title. Without this the export shows up nameless when
  /// the user downloads the scene file.
  final String? title;

  /// When true, the editor renders the scene but rejects all edits and
  /// never registers a pending-flusher. Used when the artifact panel is
  /// showing a historical snapshot — saving from there would create a
  /// new version off the OLD body, which is almost never what the user
  /// wants. The official "latest" body remains the only editable surface.
  final bool readOnly;

  @override
  State<_ExcalidrawMarkdrawEditor> createState() =>
      _ExcalidrawMarkdrawEditorState();
}

class _ExcalidrawMarkdrawEditorState extends State<_ExcalidrawMarkdrawEditor> {
  late final markdraw.MarkdrawController _controller;
  String _lastPersisted = '';
  bool _savingSelfTriggered = false;
  bool _busy = false;
  bool _hasUnsavedChanges = false;
  String? _saveError;

  /// The flush callback we registered with [ArtifactStorageService]. Held
  /// so `dispose` can unregister exactly the closure we installed (not a
  /// later one that replaced ours, e.g. after a chat switch).
  Future<void> Function()? _registeredFlush;

  @override
  void initState() {
    super.initState();
    _controller = markdraw.MarkdrawController();
    _loadIntoController(widget.jsonString);
    _applyTitleToController(widget.title);
    // Read-only views never register a flusher — that callback is what
    // would silently push the historical snapshot's body as a NEW
    // version on the next chat send. Skipping it keeps the historical
    // view truly read-only.
    if (!widget.readOnly) {
      _registerFlusher();
    }
    _scheduleAutoCenter();
  }

  /// Auto-fit the scene to the viewport on first paint. Has to wait
  /// for LayoutBuilder to deliver a non-zero size, otherwise zoomToFit
  /// has nothing to fit against. We retry a couple of frames in case
  /// the panel is still animating in.
  void _scheduleAutoCenter() {
    var attempts = 0;
    void tryCenter() {
      if (!mounted) return;
      if (_lastKnownCanvasSize.width > 0 && _lastKnownCanvasSize.height > 0) {
        try {
          _controller.zoomToFit(_lastKnownCanvasSize);
        } catch (error) {
          if (kDebugMode) debugPrint('auto-center zoomToFit failed: $error');
        }
        return;
      }
      attempts++;
      if (attempts > 10) return;
      WidgetsBinding.instance.addPostFrameCallback((_) => tryCenter());
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => tryCenter());
  }

  void _loadIntoController(String json) {
    if (json.trim().isEmpty) {
      _lastPersisted = json;
      return;
    }
    try {
      _controller.loadFromContent(json, 'scene.excalidraw');
      // markdraw's parser normalises the scene (fills defaults, drops
      // unknown excalidraw fields) — so the very next `serializeScene`
      // returns a string that differs from the raw AI-authored JSON even
      // though nothing was edited. Baseline the dedupe key off the
      // post-parse serialization so the first `onSceneChanged` doesn't
      // immediately overwrite the original artifact content with the
      // lossy round-trip.
      _lastPersisted = _controller.serializeScene(
        format: markdraw.DocumentFormat.excalidraw,
      );
    } catch (error, stack) {
      _lastPersisted = json;
      if (kDebugMode) {
        debugPrint('Markdraw load failed: $error\n$stack');
      }
    }
  }

  void _applyTitleToController(String? title) {
    // Empty string clears the name (matches markdraw's contract). Trim
    // so trailing whitespace from a paste doesn't leak into the export.
    final next = (title ?? '').trim();
    try {
      _controller.renameDocument(next);
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Markdraw renameDocument failed: $error');
      }
    }
  }

  void _registerFlusher() {
    final id = widget.artifactId;
    if (id == null || id.isEmpty) return;
    Future<void> flush() async {
      await _persistAsNewVersion();
    }

    _registeredFlush = flush;
    ArtifactStorageService.registerPendingFlusher(id, flush);
  }

  @override
  void didUpdateWidget(covariant _ExcalidrawMarkdrawEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Skip the rebuild that our OWN save triggered — otherwise we'd
    // re-load the just-serialized content back into the controller
    // and clobber the user's in-flight selection / undo history.
    if (_savingSelfTriggered) {
      _savingSelfTriggered = false;
      // The widget's `jsonString` is now whatever we serialized — but
      // since we just persisted it, our in-memory controller is already
      // canonical. Rebase the dedupe key off the current controller
      // state so we don't get tricked into re-saving a no-op.
      _lastPersisted = _safeSerialize();
      if (oldWidget.title != widget.title) {
        _applyTitleToController(widget.title);
      }
      return;
    }
    if (oldWidget.jsonString != widget.jsonString) {
      _loadIntoController(widget.jsonString);
      // Fresh content (artifact switched, or AI generated a new version
      // externally) — recentre so the user actually sees the new scene
      // instead of staring at the pan/zoom from the previous artifact.
      _scheduleAutoCenter();
    }
    if (oldWidget.title != widget.title) {
      _applyTitleToController(widget.title);
    }
    if (oldWidget.artifactId != widget.artifactId) {
      // Artifact identity changed (panel reused for a different artifact).
      // Drop the old flusher, register a fresh one keyed to the new id.
      final oldId = oldWidget.artifactId;
      if (oldId != null && oldId.isNotEmpty && _registeredFlush != null) {
        ArtifactStorageService.unregisterPendingFlusher(
          oldId,
          _registeredFlush,
        );
      }
      _registeredFlush = null;
      _registerFlusher();
    }
  }

  @override
  void dispose() {
    final id = widget.artifactId;
    if (id != null && id.isNotEmpty && _registeredFlush != null) {
      ArtifactStorageService.unregisterPendingFlusher(id, _registeredFlush);
    }
    _registeredFlush = null;
    // Read-only views never accepted edits, so there is nothing legitimate
    // to flush. Skip the dispose-time save so leaving a historical view
    // can't fork a new version off the OLD body.
    if (!widget.readOnly) {
      // Flush a final save if there are unsaved edits in the buffer. We
      // don't await — the framework's dispose can't be async — but kicking
      // it off ensures the request reaches the network. This is also a
      // safety net for the "user closes panel without sending a message"
      // path: the next AI turn still sees the latest scene.
      unawaited(_persistAsNewVersion());
    }
    _controller.dispose();
    super.dispose();
  }

  void _onSceneChanged(markdraw.Scene _) {
    // Hard ignore in read-only mode — the IgnorePointer should prevent
    // user input, but markdraw may still fire programmatic scene
    // updates (auto-fit, internal normalisation) which must not count
    // as "unsaved changes" or trigger flushes.
    if (widget.readOnly) return;
    // Live edits stay in memory only. We do NOT auto-save mid-drag —
    // every persisted change must be a fresh artifact version so the
    // existing snapshots stay immutable. The actual flush happens when
    // the user sends a chat message (via the pending-flusher registry)
    // or when the editor is disposed.
    final hasChanges = _safeSerialize() != _lastPersisted;
    if (hasChanges != _hasUnsavedChanges && mounted) {
      setState(() => _hasUnsavedChanges = hasChanges);
    }
  }

  String _safeSerialize() {
    try {
      return _controller.serializeScene(
        format: markdraw.DocumentFormat.excalidraw,
      );
    } catch (error) {
      if (kDebugMode) debugPrint('Markdraw serialize failed: $error');
      return _lastPersisted;
    }
  }

  /// Commits the current scene as a NEW artifact version. Called only
  /// by `flushPendingEdits` (chat send) and `dispose`. Never overwrites
  /// an existing version — `rewriteArtifact` always bumps. If the scene
  /// hasn't changed since the last flush, this is a no-op.
  Future<void> _persistAsNewVersion() async {
    final id = widget.artifactId;
    if (id == null || id.isEmpty) return;
    final serialized = _safeSerialize();
    if (serialized == _lastPersisted) return;
    _lastPersisted = serialized;
    _savingSelfTriggered = true;
    if (mounted) setState(() => _busy = true);
    try {
      final updated = await ArtifactStorageService.rewriteArtifact(
        artifactId: id,
        content: serialized,
        preserveMetadata: true,
      );
      ArtifactStorageService.activeArtifactNotifier.value = updated;
      if (mounted) {
        setState(() {
          _busy = false;
          _saveError = null;
          _hasUnsavedChanges = false;
        });
      }
    } catch (error, stack) {
      // The drawing stays on the canvas; the next send tries again.
      _lastPersisted = '';
      if (mounted) {
        setState(() {
          _busy = false;
          _saveError =
              'Your edits are not saved yet. They are sent again with the '
              'next message.';
        });
        showErrorNotice(
          context,
          error,
          stack: stack,
          what: 'Your edits were not saved.',
          onRetry: _persistAsNewVersion,
        );
      } else {
        logUserError(error, stack, 'Excalidraw save');
      }
    }
  }

  Size _lastKnownCanvasSize = const Size(800, 600);

  void _centerCanvas() {
    try {
      _controller.zoomToFit(_lastKnownCanvasSize);
    } catch (error) {
      if (kDebugMode) debugPrint('zoomToFit failed: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _lastKnownCanvasSize = Size(
          constraints.maxWidth,
          constraints.maxHeight,
        );
        return _buildStack(context);
      },
    );
  }

  Widget _buildStack(BuildContext context) {
    return Stack(
      children: [
        // ClipRect contains markdraw's floating PropertyPanel /
        // toolbar / overlays — they're built with `Positioned` inside
        // an internal Stack and will happily render outside our bounds
        // (into the chat area on the left) if we don't clip.
        Positioned.fill(
          child: ClipRect(
            // IgnorePointer (instead of AbsorbPointer) so a tap on the
            // historical view goes THROUGH to the banner's "Switch to
            // latest" button when overlaid. Markdraw has no native
            // read-only flag, so this is the cleanest way to suppress
            // all editing input without forking the package.
            child: IgnorePointer(
              ignoring: widget.readOnly,
              child: markdraw.MarkdrawEditor(
                controller: _controller,
                onSceneChanged: _onSceneChanged,
                config: const markdraw.MarkdrawEditorConfig(
                  // Hide menu/library buttons that would otherwise expose
                  // file-system Save/Open dialogs — persistence is driven
                  // by the artifact panel itself, not the editor chrome.
                  // Hide the markdown-panel toggle too: it opens the split
                  // pane showing the `.markdraw` source format, which would
                  // confuse the user (we only store `.excalidraw` JSON).
                  showMenu: false,
                  showLibraryPanel: false,
                  showMarkdownButton: false,
                ),
              ),
            ),
          ),
        ),
        // Fit-to-view button. markdraw ships its own bottom-left zoom
        // controls, but they're easy to miss and don't have an obvious
        // "centre the whole scene" affordance — when the user has
        // panned far away from the content this is the rescue button.
        Positioned(
          top: 8,
          left: 8,
          child: Material(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
            elevation: 1,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _centerCanvas,
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: AppIcon(Icons.center_focus_strong, size: 18),
              ),
            ),
          ),
        ),
        if (_busy)
          Positioned(
            top: 8,
            right: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 8),
                  Text('Saving…', style: TextStyle(fontSize: 11)),
                ],
              ),
            ),
          )
        else if (_hasUnsavedChanges)
          Positioned(
            top: 8,
            right: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.tertiaryContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                'Unsaved — sent on next chat message',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onTertiaryContainer,
                ),
              ),
            ),
          ),
        if (_saveError != null && !_busy)
          Positioned(
            bottom: 8,
            left: 8,
            right: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                _saveError!,
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onErrorContainer,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Renders a Typst artifact's PDF. Prefers the persisted encrypted
/// attachment (downloaded & decrypted client-side); falls back to a
/// live backend compile if no attachment exists or it can't be read.
class _TypstPdfRenderer extends StatefulWidget {
  const _TypstPdfRenderer({
    super.key,
    required this.source,
    this.attachmentPath,
    this.artifactId,
  });

  final String source;
  final String? attachmentPath;

  /// When non-null and [attachmentPath] is null, a successful live compile
  /// will upload the PDF and backfill the artifact row so subsequent opens
  /// skip the compile step.
  final String? artifactId;

  @override
  State<_TypstPdfRenderer> createState() => _TypstPdfRendererState();
}

class _TypstPdfRendererState extends State<_TypstPdfRenderer> {
  String? _error;

  /// The raw compiler message; shown in debug builds only.
  String? _debugDetail;
  bool _loading = true;
  Uint8List? _pdfBytes;
  // PdfViewerController extends ValueListenable and has no dispose() — it is
  // attached/detached via the widget lifecycle, so no explicit teardown.
  final PdfViewerController _pdfController = PdfViewerController();
  bool _ctrlHeld = false;

  @override
  void initState() {
    super.initState();
    _load();
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    super.dispose();
  }

  bool _onHardwareKey(KeyEvent event) {
    final isCtrl = HardwareKeyboard.instance.isControlPressed;
    if (isCtrl != _ctrlHeld && mounted) {
      setState(() => _ctrlHeld = isCtrl);
    }
    return false;
  }

  void _zoomUp() => _pdfController.zoomUp();
  void _zoomDown() => _pdfController.zoomDown();
  void _zoomReset() {
    if (!_pdfController.isReady) return;
    final matrices = _pdfController.calcFitZoomMatrices();
    if (matrices.isEmpty) return;
    _pdfController.goTo(matrices.first.matrix);
  }

  @override
  void didUpdateWidget(covariant _TypstPdfRenderer old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source ||
        old.attachmentPath != widget.attachmentPath) {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final path = widget.attachmentPath;
    if (kDebugMode) {
      debugPrint(
        '📄 [Typst] _load() — attachmentPath=${path ?? "NULL"}, '
        'artifactId=${widget.artifactId ?? "NULL"}, '
        'source=${widget.source.length} chars',
      );
    }
    if (path != null && path.isNotEmpty) {
      try {
        if (kDebugMode) {
          debugPrint('📄 [Typst] Downloading from Supabase Storage: $path');
        }
        final bytes = await PdfAttachmentService.download(path);
        if (!mounted) return;
        if (kDebugMode) {
          debugPrint(
            '📄 [Typst] ✅ Downloaded ${bytes.length} bytes — '
            'skipping compile',
          );
        }
        setState(() {
          _pdfBytes = bytes;
          _loading = false;
        });
        return;
      } catch (e) {
        if (kDebugMode) {
          debugPrint(
            '📄 [Typst] ❌ Download failed ($path): $e — '
            'falling back to compile',
          );
        }
      }
    }

    if (kDebugMode) {
      debugPrint('📄 [Typst] No attachment — compiling live');
    }
    await _compile();
  }

  Future<void> _compile() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    final baseUrl = ApiConfigService.apiBaseUrl;
    final token = SupabaseService.auth.currentSession?.accessToken;

    if (baseUrl.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'The app has no connection to the server.';
      });
      return;
    }

    if (kDebugMode) {
      debugPrint('📄 [Typst] Compiling via $baseUrl ...');
    }
    try {
      final result = await typst_tools.compileTypstToPdf(
        serverHttpUrl: baseUrl,
        accessToken: token,
        source: widget.source,
      );
      if (!mounted) return;
      if (kDebugMode) {
        debugPrint('📄 [Typst] ✅ Compiled ${result.bytes.length} bytes');
      }
      setState(() {
        _pdfBytes = result.bytes;
        _loading = false;
      });
      // Backfill: if this artifact had no stored PDF, persist the
      // compiled bytes so future opens skip the compile round-trip.
      if (widget.attachmentPath == null && widget.artifactId != null) {
        if (kDebugMode) {
          debugPrint(
            '📄 [Typst] Starting backfill for '
            '${widget.artifactId}...',
          );
        }
        _backfillAttachment(result.bytes, widget.artifactId!);
      }
    } catch (e, st) {
      logUserError(e, st, 'Typst compile');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = describeError(context, e);
        // The compiler's own words, for developers only (CHAT-434).
        _debugDetail = kDebugMode ? '$e' : null;
      });
    }
  }

  /// Upload compiled PDF and update the artifact row in the background.
  /// Best-effort — failures are silent; the next open just compiles again.
  static void _backfillAttachment(Uint8List bytes, String artifactId) {
    () async {
      try {
        final path = await PdfAttachmentService.upload(bytes);
        await ArtifactStorageService.setAttachmentPath(
          artifactId: artifactId,
          attachmentPath: path,
        );
        if (kDebugMode) {
          debugPrint(
            '[TypstPdfRenderer] Backfilled attachment for '
            '$artifactId → $path',
          );
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[TypstPdfRenderer] Backfill failed for $artifactId: $e');
        }
      }
    }();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('Compiling Typst…'),
          ],
        ),
      );
    }

    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const AppIcon(
              Icons.error_outline,
              size: 36,
              color: Colors.redAccent,
            ),
            const SizedBox(height: 12),
            const Text(
              'The document could not be shown',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(_error!, textAlign: TextAlign.center),
            if (_debugDetail case final String detail when kDebugMode) ...[
              const SizedBox(height: 8),
              SelectableText(
                detail,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: _compile,
              icon: const AppIcon(Icons.refresh),
              label: const Text('Try again'),
            ),
          ],
        ),
      );
    }

    final bytes = _pdfBytes;
    if (bytes == null) {
      return const SizedBox.shrink();
    }
    return Stack(
      children: [
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerSignal: (event) {
              if (event is PointerScrollEvent &&
                  HardwareKeyboard.instance.isControlPressed) {
                if (event.scrollDelta.dy < 0) {
                  _zoomUp();
                } else if (event.scrollDelta.dy > 0) {
                  _zoomDown();
                }
              }
            },
            child: PdfViewer.data(
              bytes,
              sourceName: 'typst.pdf',
              controller: _pdfController,
              // While Ctrl is held, zero out wheel scroll so Ctrl+Wheel only
              // zooms (via the outer Listener) instead of zooming AND
              // scrolling simultaneously.
              params: PdfViewerParams(
                layoutStrategy: const SequentialPagesLayout(
                  margin: 12,
                  spacing: 12,
                ),
                backgroundColor: const Color(0xFF202020),
                // Match the standard Flutter ListView wheel scroll feel
                // used in the chat UI — anything less than 1.0 makes the PDF
                // viewer feel sluggish relative to the rest of the app.
                scrollByMouseWheel: _ctrlHeld ? 0.0 : 1.0,
                enableKeyboardNavigation: true,
                textSelectionParams: const PdfTextSelectionParams(),
              ),
            ),
          ),
        ),
        Positioned(
          right: 8,
          bottom: 8,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ZoomButton(icon: Icons.add, onTap: _zoomUp),
              const SizedBox(height: 4),
              _ZoomButton(icon: Icons.remove, onTap: _zoomDown),
              const SizedBox(height: 4),
              _ZoomButton(icon: Icons.fit_screen, onTap: _zoomReset),
            ],
          ),
        ),
      ],
    );
  }
}

/// Preview / Code toggle shown in the artifact header for types that support
/// both a rendered preview and a plaintext source view.
class _ViewModeToggle extends StatelessWidget {
  static const double width = 148;
  const _ViewModeToggle({required this.mode, required this.onChanged});

  final _ArtifactViewMode mode;
  final ValueChanged<_ArtifactViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final on = theme.colorScheme.onSurface;
    Widget tab(_ArtifactViewMode value, String title) {
      final active = value == mode;
      return Expanded(
        flex: value == _ArtifactViewMode.preview ? 6 : 5,
        child: Semantics(
          selected: active,
          button: true,
          child: StateSurface(
            borderRadius: BorderRadius.circular(7),
            selected: active,
            selectedColor: on.withValues(alpha: .10),
            onTap: () => onChanged(value),
            child: Center(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: on.withValues(alpha: active ? .96 : .66),
                  fontSize: 13,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      width: width,
      height: PreviewToolbarButton.extent(context),
      child: Row(
        children: [
          tab(
            _ArtifactViewMode.preview,
            Localizations.localeOf(context).languageCode == 'de'
                ? 'Vorschau'
                : 'Preview',
          ),
          tab(_ArtifactViewMode.code, 'Code'),
        ],
      ),
    );
  }
}

IconData _iconForType(ArtifactType type) {
  switch (type) {
    case ArtifactType.code:
      return Icons.code;
    case ArtifactType.markdown:
      return Icons.article_outlined;
    case ArtifactType.html:
      return Icons.html;
    case ArtifactType.mermaid:
      return Icons.account_tree_outlined;
    case ArtifactType.svg:
      return Icons.image_outlined;
    case ArtifactType.technicalDrawing:
      return Icons.architecture;
    case ArtifactType.typst:
      return Icons.picture_as_pdf;
    case ArtifactType.excalidraw:
      return Icons.brush_outlined;
  }
}

/// Zoomable wrapper with +/- buttons for visual artifacts (SVG, drawings).
class _ZoomableVisual extends StatefulWidget {
  const _ZoomableVisual({super.key, required this.child});

  final Widget child;

  @override
  State<_ZoomableVisual> createState() => _ZoomableVisualState();
}

class _ZoomableVisualState extends State<_ZoomableVisual> {
  final TransformationController _ctrl = TransformationController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _zoom(double factor, {Offset? focal}) {
    final size = context.size;
    if (size == null) return;
    final current = _ctrl.value.clone();
    final center = focal ?? Offset(size.width / 2, size.height / 2);
    // Scale around given focal point (or viewport center).
    current
      ..translateByDouble(center.dx, center.dy, 0, 1.0)
      ..scaleByDouble(factor, factor, 1.0, 1.0)
      ..translateByDouble(-center.dx, -center.dy, 0, 1.0);
    _ctrl.value = current;
  }

  void _resetZoom() {
    _ctrl.value = Matrix4.identity();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerSignal: (event) {
              if (event is! PointerScrollEvent) return;
              final box = context.findRenderObject() as RenderBox?;
              final focal = box?.globalToLocal(event.position);
              final factor = event.scrollDelta.dy < 0 ? 1.15 : 1 / 1.15;
              _zoom(factor, focal: focal);
            },
            child: InteractiveViewer(
              transformationController: _ctrl,
              minScale: 0.05,
              maxScale: 1000.0,
              boundaryMargin: const EdgeInsets.all(double.infinity),
              child: Center(child: widget.child),
            ),
          ),
        ),
        Positioned(
          right: 8,
          bottom: 8,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ZoomButton(icon: Icons.add, onTap: () => _zoom(1.25)),
              const SizedBox(height: 4),
              _ZoomButton(icon: Icons.remove, onTap: () => _zoom(0.8)),
              const SizedBox(height: 4),
              _ZoomButton(icon: Icons.fit_screen, onTap: _resetZoom),
            ],
          ),
        ),
      ],
    );
  }
}

class _DownloadFormat {
  const _DownloadFormat(this.label, this.ext);
  final String label;
  final String ext;
}

/// Keep the route back to the live page visible when history is folded.
class _HistoryReadOnlyBanner extends StatelessWidget {
  const _HistoryReadOnlyBanner({
    required this.selectedVersion,
    required this.latestVersion,
    required this.onSwitchToLatest,
  });

  final int selectedVersion;
  final int latestVersion;
  final VoidCallback onSwitchToLatest;

  @override
  Widget build(BuildContext context) {
    final de = Localizations.localeOf(context).languageCode == 'de';
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.onSurface.withValues(alpha: .04),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
        child: Row(
          children: [
            HugeIcon(
              HugeIcons.clock01,
              size: 16,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                de
                    ? 'v$selectedVersion · Schreibgeschützt'
                    : 'v$selectedVersion · Read-only',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
            PreviewToolbarButton(
              onPressed: onSwitchToLatest,
              tooltip: de ? 'Aktuelle Version öffnen' : 'Open latest version',
              label: de
                  ? 'Zurück zu v$latestVersion'
                  : 'Back to v$latestVersion',
            ),
          ],
        ),
      ),
    );
  }
}

/// Header title + switcher. When the current chat has more than one artifact,
/// the title becomes a popup button that lists all of them so the user can
/// jump between "Quantum Doc", "Test Doc", etc. without going back to the
/// chat. For a single-artifact chat it renders as plain text.
class _ArtifactSwitcher extends StatelessWidget {
  const _ArtifactSwitcher({
    required this.current,
    required this.all,
    required this.onSelect,
  });

  final ArtifactDocument current;
  final List<ArtifactDocument> all;
  final ValueChanged<ArtifactDocument> onSelect;

  @override
  Widget build(BuildContext context) {
    const titleStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);

    if (all.length <= 1) {
      return Text(
        current.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: titleStyle,
      );
    }

    return PopupMenuButton<String>(
      tooltip: 'Switch page',
      position: PopupMenuPosition.under,
      onSelected: (id) {
        final target = all.firstWhere((a) => a.id == id, orElse: () => current);
        onSelect(target);
      },
      itemBuilder: (_) => all
          .map(
            (a) => PopupMenuItem<String>(
              value: a.id,
              child: Row(
                children: [
                  AppIcon(_iconForType(a.type), size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      a.title.isEmpty ? a.id : a.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: a.id == current.id
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'v${a.version}',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).hintColor,
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              current.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: titleStyle,
            ),
          ),
          const SizedBox(width: 4),
          const AppIcon(Icons.arrow_drop_down, size: 20),
        ],
      ),
    );
  }
}

class _ZoomButton extends StatelessWidget {
  const _ZoomButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: AppIcon(icon, size: 18),
        ),
      ),
    );
  }
}
