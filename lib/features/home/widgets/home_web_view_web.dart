// lib/features/home/widgets/home_web_view_web.dart
//
// The web build has no loopback server: Home shows the plain fallback list
// (docs/HOME_HTML.md §6).

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/home/services/home_controller.dart';
import 'package:chuk_chat/features/home/widgets/home_fallback_view.dart';

class HomeWebView extends StatelessWidget {
  const HomeWebView({super.key, required this.controller, this.onAsk});

  final HomeController controller;
  final ValueChanged<String>? onAsk;

  @override
  Widget build(BuildContext context) =>
      HomeFallbackView(controller: controller);
}
