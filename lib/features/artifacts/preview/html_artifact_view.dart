// lib/features/artifacts/preview/html_artifact_view.dart
// All views share the same sandbox and optional element inspector.
export '../html/artifact_inspector.dart';
export '../html/artifact_preview_controller.dart';
export 'html_artifact_view_io.dart'
    if (dart.library.js_interop) 'html_artifact_view_web.dart';
