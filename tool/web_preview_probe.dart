// Headless probe for the Linux web preview (CHAT-296): keyboard focus between
// Flutter and the embedded WebKit view, and the compact toolbar.
// Build: flutter build linux --release --no-pub --target tool/web_preview_probe.dart
// Run:   scripts/web_preview_probe.sh (private Xvfb, never the desktop).
// After the probe, rebuild lib/main.dart before installing a normal app.
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/chat/widgets/desktop_chat_shortcuts.dart';
import 'package:chuk_chat/features/artifacts/preview/site_preview_io.dart';

void main() {
  // PROBE_URL opens that page at start, as an agent request does.
  final url = Platform.environment['PROBE_URL'];
  final composer = TextEditingController();
  final focus = FocusNode();
  PreviewActions.bindDraft((chat, reference, {selector}) {
    if (chat != 'probe' || selector != '#q') return false;
    stdout.writeln('CHUK_PROBE_PICKED');
    composer.clear();
    focus.requestFocus();
    return true;
  });
  composer.addListener(() {
    stdout.writeln('CHUK_PROBE_COMPOSER ${composer.text}');
  });
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: DesktopChatShortcuts(
        onNewChat: () {
          stdout.writeln('CHUK_PROBE_NEW_CHAT');
          composer.clear();
          focus.requestFocus();
        },
        onSearch: () => stdout.writeln('CHUK_PROBE_SEARCH'),
        onToggleSidebar: () => stdout.writeln('CHUK_PROBE_SIDEBAR'),
        child: Scaffold(
          body: Row(
            children: [
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: TextField(
                      controller: composer,
                      focusNode: focus,
                      decoration: const InputDecoration(
                        hintText: 'Ask me anything',
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 900,
                child: SitePreview(
                  chatId: 'probe',
                  request: url == null ? null : PreviewOpen(Uri.parse(url)),
                  onClose: () {},
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
