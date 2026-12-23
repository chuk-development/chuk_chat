// lib/features/office/widgets/office_web_view.dart
//
// The WebView that shows the Office bundle. Native: office_web_view_io.dart.
// Web: office_web_view_web.dart (the web build has no bundle server).

export 'office_web_view_io.dart'
    if (dart.library.js_interop) 'office_web_view_web.dart';
