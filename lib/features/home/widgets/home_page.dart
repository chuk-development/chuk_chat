// lib/features/home/widgets/home_page.dart
//
// Home: the user's own HTML page (docs/HOME_HTML.md). It replaces the native
// dashboard page. The page starts under the shell's top chrome, never under
// it: on Linux the WebView is a native view drawn above Flutter.
//
// No "Ask …" pill and no composer any more (CHAT-362): a user who wants an
// ask box asks the model for one; it calls `chuk.ask`.

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/agents/services/main_agent_launcher.dart';
import 'package:chuk_chat/features/dashboard/services/dashboard_controller.dart';
import 'package:chuk_chat/features/home/services/home_controller.dart';
import 'package:chuk_chat/features/home/services/home_weather.dart';
import 'package:chuk_chat/features/home/widgets/home_web_view.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';

/// The room the shell's floating switch takes above Home on a desktop.
const double kHomeTopChrome = 64;

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.controller,
    this.topChrome = kHomeTopChrome,
    this.onAsk,
    this.followHost = true,
    this.weather,
  });

  /// Test seam; the app uses [HomeController.instance].
  final HomeController? controller;

  /// The room the shell's chrome takes above the page, under the status bar.
  final double topChrome;

  /// `chuk.ask(prompt)`; the default opens the main agent with the prompt in
  /// the composer (the user presses Send).
  final ValueChanged<String>? onAsk;

  /// Folds the host dashboard into Home (§7). Off in tests.
  final bool followHost;

  /// Test seam; the app uses the one refresher of the controller.
  final HomeWeatherRefresher? weather;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final HomeController _controller =
      widget.controller ?? HomeController.instance;
  DateTime _lastRefresh = DateTime.fromMillisecondsSinceEpoch(0);
  bool _visible = true;
  bool _opening = false;
  late final HomeWeatherRefresher _weather =
      widget.weather ?? HomeWeatherRefresher.of(_controller);
  late final AppLifecycleListener _lifecycle;
  Timer? _weatherTimer;

  @override
  void initState() {
    super.initState();
    if (widget.followHost) {
      _controller.attachHost(DashboardController.instance);
    }
    _controller.notice.addListener(_showNotice);
    // A weather widget that was just added, or got another place.
    _controller.addListener(_checkWeather);
    // Back from the background, and Home left open for hours: stale weather
    // loads again (docs/HOME_HTML.md §9).
    _lifecycle = AppLifecycleListener(onResume: _checkWeather);
    _weatherTimer = Timer.periodic(
      const Duration(minutes: 15),
      (_) => _checkWeather(),
    );
    _refresh();
  }

  /// Not an opening: at most one try per place and hour.
  void _checkWeather() {
    if (_visible && !_opening) unawaited(_weather.refresh());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Home stays mounted behind other pages: read again when it comes back.
    final bool visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_visible) _refresh();
    _visible = visible;
  }

  void _refresh() {
    final DateTime now = DateTime.now();
    if (now.difference(_lastRefresh) < const Duration(seconds: 10)) return;
    _lastRefresh = now;
    unawaited(_open());
  }

  /// First the document (another device may have fresh weather already),
  /// then the weather, one try.
  Future<void> _open() async {
    _opening = true;
    await _controller.refresh();
    if (mounted) await _weather.refresh(opening: true);
    _opening = false;
  }

  void _showNotice() {
    final String? message = _controller.notice.value;
    if (message == null || !mounted) return;
    if (ScaffoldMessenger.maybeOf(context) == null) return;
    _controller.notice.value = null;
    AppNotifications.error(context, message);
  }

  void _ask(String prompt) {
    final ValueChanged<String>? ask = widget.onAsk;
    if (ask != null) {
      ask(prompt);
      return;
    }
    MainAgentLauncher.instance.openWithPrompt(prompt);
  }

  @override
  void dispose() {
    _controller.notice.removeListener(_showNotice);
    _controller.removeListener(_checkWeather);
    _lifecycle.dispose();
    _weatherTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double top = MediaQuery.paddingOf(context).top + widget.topChrome;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(
        padding: EdgeInsets.only(top: top),
        child: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          child: HomeWebView(
            key: const ValueKey<String>('home-web-view'),
            controller: _controller,
            onAsk: _ask,
          ),
        ),
      ),
    );
  }
}
