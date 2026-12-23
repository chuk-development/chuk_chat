// lib/features/office/widgets/office_web_view_web.dart
//
// The web build of the app does not embed Office: there the editor is its
// own site. The screen shows a short note.

import 'package:flutter/widgets.dart';

import 'package:chuk_chat/features/office/services/office_host_controller.dart';
import 'package:chuk_chat/features/office/widgets/office_unavailable.dart';

class OfficeWebView extends StatelessWidget {
  const OfficeWebView({super.key, required this.controller});

  final OfficeHostController controller;

  @override
  Widget build(BuildContext context) =>
      const OfficeUnavailable(reason: OfficeUnavailableReason.web);
}
