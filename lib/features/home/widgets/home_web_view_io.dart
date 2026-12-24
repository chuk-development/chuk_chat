// lib/features/home/widgets/home_web_view_io.dart
//
// Draws the Home page in the app's sandboxed WebView (docs/HOME_HTML.md §6):
// flutter_inappwebview on Android (and iOS, macOS, Windows), the WebKitGTK
// inline view on Linux, the same path as HTML artifacts. The page is served
// by the app's loopback server and talks to the app only through its
// HomeChannel.
//
// It loads once. A change of widget states goes to the page as a `state`
// event (no reload); a change of design, theme or device class goes as a
// `swap` (the wrapper loads the new page hidden and shows it when ready).
//
// Under `flutter test`, and on Linux without WebKit, it shows the plain
// fallback list.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'package:chuk_chat/features/artifacts/html/artifact_local_server.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_navigation.dart';
import 'package:chuk_chat/features/artifacts/html/linux_inline_webview.dart';
import 'package:chuk_chat/features/artifacts/html/linux_webkit_check.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_strings.dart';
import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/render/home_channel.dart';
import 'package:chuk_chat/features/home/render/home_page_html.dart';
import 'package:chuk_chat/features/home/render/home_weather_view.dart';
import 'package:chuk_chat/features/home/services/home_controller.dart';
import 'package:chuk_chat/features/home/services/home_weather.dart';
import 'package:chuk_chat/features/home/widgets/home_fallback_view.dart';
import 'package:chuk_chat/features/home/widgets/home_theme.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';

enum _Mode { starting, inline, linuxInline, fallback }

class HomeWebView extends StatefulWidget {
  const HomeWebView({super.key, required this.controller, this.onAsk});

  final HomeController controller;

  /// `chuk.ask(prompt)` from the page.
  final ValueChanged<String>? onAsk;

  @override
  State<HomeWebView> createState() => _HomeWebViewState();
}

class _HomeWebViewState extends State<HomeWebView> {
  static final bool _underTest = Platform.environment.containsKey(
    'FLUTTER_TEST',
  );

  _Mode _mode = _Mode.starting;
  ArtifactLocalServer? _server;
  HomeChannel? _channel;
  Uri? _url;
  HomeTheme? _theme;
  String _device = 'phone';
  Color _background = Colors.white;
  bool _publishing = false;

  /// The design the page shows, and the state it has per widget
  /// ([_signature]).
  HomeDocument? _shown;
  final Map<String, String> _states = <String, String>{};

  /// The built-in weather widgets as the page sees them (§9), and what each
  /// view was made from. Pictures only for the page, never stored.
  final Map<String, Map<String, dynamic>> _weather =
      <String, Map<String, dynamic>>{};
  final Map<String, String> _weatherKeys = <String, String>{};
  AppLocalizations _strings = AppLocalizations(const Locale('en'));
  bool _h12 = false;

  @override
  void initState() {
    super.initState();
    if (_underTest || (Platform.isLinux && !linuxInlineWebViewAvailable())) {
      _mode = _Mode.fallback;
    }
    widget.controller.addListener(_onDocument);
  }

  @override
  void didUpdateWidget(covariant HomeWebView old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_onDocument);
      widget.controller.addListener(_onDocument);
      _onDocument();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final HomeTheme theme = homeThemeOf(context);
    _background = Theme.of(context).scaffoldBackgroundColor;
    _strings = weatherStrings(context);
    _h12 = uses12h(context);
    if (_channel != null) unawaited(_syncWeather());
    if (theme != _theme) {
      _theme = theme;
      _swap();
    }
  }

  String _page() => buildHomePage(
    widget.controller.document,
    theme: _theme ?? HomeTheme.light,
    device: _device,
    stateOf: _pageState,
  );

  /// The state the page gets for [w]: a weather widget gets its view.
  Map<String, dynamic> _pageState(HomeWidget w) => w.isWeather
      ? _weather[w.id] ?? homeWeatherPlaceholder(w, _strings)
      : w.state;

  /// Paints the weather widgets that changed and sends them to the page:
  /// first the current hour, then the whole day. The future ends after the
  /// first step, so the page can start with a picture.
  Future<void> _syncWeather() async {
    final List<HomeWidget> widgets = <HomeWidget>[
      for (final HomeWidget w in widget.controller.document.widgets)
        if (w.isWeather) w,
    ];
    final Set<String> ids = <String>{for (final HomeWidget w in widgets) w.id};
    _weather.removeWhere((String id, _) => !ids.contains(id));
    _weatherKeys.removeWhere((String id, _) => !ids.contains(id));
    for (final HomeWidget w in widgets) {
      final String key = jsonEncode(<Object?>[
        w.state,
        w.size.name,
        _strings.locale.languageCode,
        _h12,
      ]);
      if (_weatherKeys[w.id] == key) continue;
      _weatherKeys[w.id] = key;
      if (await _paintWeather(
        w,
        key,
        onlySlot: homeWeatherNowSlot(w.state, DateTime.now()),
      )) {
        unawaited(_paintWeather(w, key));
      }
    }
  }

  Future<bool> _paintWeather(HomeWidget w, String key, {int? onlySlot}) async {
    final Map<String, dynamic> view;
    try {
      view = await buildHomeWeatherView(
        w,
        strings: _strings,
        h12: _h12,
        onlySlot: onlySlot,
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[home] weather view: ${e.runtimeType}');
      return false;
    }
    if (!mounted || _weatherKeys[w.id] != key) return false;
    _weather[w.id] = view;
    _pushChanged();
    return true;
  }

  Future<void> _publish() async {
    if (_publishing || _channel != null || _mode == _Mode.fallback) return;
    _publishing = true;
    try {
      final ArtifactLocalServer server = await ArtifactLocalServer.shared();
      await _syncWeather();
      if (!mounted) return;
      final HomeChannel channel = HomeChannel(
        page: _page,
        onMessage: _onMessage,
      );
      _remember(widget.controller.document);
      final Uri url = server.registerHome(
        channel,
        background: cssColor(_background),
      );
      setState(() {
        _server = server;
        _channel = channel;
        _url = url;
        _mode = Platform.isLinux ? _Mode.linuxInline : _Mode.inline;
      });
      // The document may have changed while the first picture was painted.
      unawaited(_syncWeather());
    } catch (e) {
      if (kDebugMode) debugPrint('[home] page server failed: ${e.runtimeType}');
      if (mounted) setState(() => _mode = _Mode.fallback);
    } finally {
      _publishing = false;
    }
  }

  void _remember(HomeDocument doc) {
    _shown = doc;
    _states
      ..clear()
      ..addAll(<String, String>{
        for (final HomeWidget w in doc.widgets) w.id: _signature(w),
      });
  }

  /// A new page: theme, device class or design changed.
  void _swap() {
    final HomeChannel? channel = _channel;
    if (channel == null) return;
    _remember(widget.controller.document);
    channel.swap();
  }

  void _onDocument() {
    if (!mounted) return;
    final HomeChannel? channel = _channel;
    if (channel == null) {
      if (_mode == _Mode.fallback) setState(() {});
      return;
    }
    unawaited(_syncWeather());
    final HomeDocument doc = widget.controller.document;
    final HomeDocument? shown = _shown;
    if (shown == null || !doc.sameDesign(shown)) {
      _swap();
      return;
    }
    _shown = doc;
    _pushChanged();
  }

  /// Sends the widget states that differ from what the page has. One event
  /// per widget: a weather view is large, and the page limits a message.
  void _pushChanged() {
    final HomeChannel? channel = _channel;
    if (channel == null) return;
    for (final HomeWidget w in widget.controller.document.widgets) {
      final String signature = _signature(w);
      if (_states[w.id] == signature) continue;
      _states[w.id] = signature;
      channel.pushStates(<String, Map<String, dynamic>>{w.id: _pageState(w)});
    }
  }

  /// Changes when [_pageState] changes. A weather view is hundreds of kB of
  /// pictures, so it counts by identity and is not encoded on every tap.
  String _signature(HomeWidget w) => w.isWeather
      ? '${identityHashCode(_weather[w.id])}|${homeWeatherPlace(w.state)}'
      : jsonEncode(w.state);

  void _onMessage(Map<String, dynamic> m) {
    if (!mounted) return;
    switch (m['t']) {
      case 'state':
        final String id = m['id'] as String;
        final Map<String, dynamic> state = m['state'] as Map<String, dynamic>;
        // A built-in widget is drawn from the app's data only.
        if (widget.controller.document.widget(id)?.isWeather ?? false) return;
        // The page has drawn it already: do not echo it back.
        _states[id] = jsonEncode(state);
        if (!widget.controller.setWidgetState(id, state)) {
          // Refused: the page goes back to the stored state.
          final HomeWidget? w = widget.controller.document.widget(id);
          if (w != null) {
            _states[id] = jsonEncode(w.state);
            _channel?.pushStates(<String, Map<String, dynamic>>{id: w.state});
          }
        }
      case 'ask':
        final ValueChanged<String>? ask =
            widget.onAsk ?? widget.controller.onAsk;
        ask?.call(m['prompt'] as String);
    }
  }

  void _onLinuxFailed(Object error) {
    if (!mounted) return;
    _release();
    setState(() => _mode = _Mode.fallback);
  }

  void _release() {
    final Uri? url = _url;
    _url = null;
    _channel = null;
    if (url != null) _server?.unregister(url);
  }

  bool _ownsUrl(Uri url) => _server?.ownsUrl(url) ?? false;

  @override
  void dispose() {
    widget.controller.removeListener(_onDocument);
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        final String device = homeDeviceFor(box.maxWidth);
        if (device != _device) {
          _device = device;
          if (_channel != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _swap());
          }
        }
        if (_mode == _Mode.starting && _channel == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_publish());
          });
        }
        return ColoredBox(color: _background, child: _view(context));
      },
    );
  }

  Widget _view(BuildContext context) {
    final Uri? url = _url;
    switch (_mode) {
      case _Mode.fallback:
        return HomeFallbackView(controller: widget.controller);
      case _Mode.starting:
        return const SizedBox.expand();
      case _Mode.linuxInline:
        if (url == null) return const SizedBox.expand();
        return LinuxInlineArtifactView(
          key: ValueKey<Uri>(url),
          pageUrl: url,
          ownsUrl: _ownsUrl,
          onFailed: _onLinuxFailed,
          background: _background,
        );
      case _Mode.inline:
        if (url == null) return const SizedBox.expand();
        return _InAppHomeView(
          key: ValueKey<Uri>(url),
          pageUrl: url,
          ownsUrl: _ownsUrl,
        );
    }
  }
}

/// Android, iOS, macOS, Windows. Transparent, so the Flutter background
/// shows until the page paints: no white flash in dark mode.
class _InAppHomeView extends StatelessWidget {
  const _InAppHomeView({
    super.key,
    required this.pageUrl,
    required this.ownsUrl,
  });

  final Uri pageUrl;
  final bool Function(Uri url) ownsUrl;

  static final InAppWebViewSettings _settings = InAppWebViewSettings(
    javaScriptEnabled: true,
    javaScriptCanOpenWindowsAutomatically: false,
    supportMultipleWindows: false,
    useShouldOverrideUrlLoading: true,
    incognito: true,
    cacheEnabled: false,
    thirdPartyCookiesEnabled: false,
    allowFileAccess: false,
    allowContentAccess: false,
    allowFileAccessFromFileURLs: false,
    allowUniversalAccessFromFileURLs: false,
    mediaPlaybackRequiresUserGesture: true,
    geolocationEnabled: false,
    isInspectable: false,
    supportZoom: false,
    builtInZoomControls: false,
    displayZoomControls: false,
    transparentBackground: true,
    overScrollMode: OverScrollMode.NEVER,
    disableContextMenu: true,
    disableLongPressContextMenuOnLinks: true,
  );

  @override
  Widget build(BuildContext context) {
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri.uri(pageUrl)),
      initialSettings: _settings,
      shouldOverrideUrlLoading: (controller, action) async {
        final Uri? url = action.request.url?.uriValue;
        if (artifactNavigationAllowed(url, ownsUrl)) {
          return NavigationActionPolicy.ALLOW;
        }
        if (url != null && context.mounted) offerExternalLink(context, url);
        return NavigationActionPolicy.CANCEL;
      },
      onCreateWindow: (controller, action) async => false,
      onPermissionRequest: (controller, request) async => PermissionResponse(
        resources: request.resources,
        action: PermissionResponseAction.DENY,
      ),
    );
  }
}
