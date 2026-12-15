import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/chat/screens/chat_ui_desktop.dart';
import 'package:chuk_chat/app/shell/root_wrapper_desktop.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_desktop.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/widgets/desktop_chat_shortcuts.dart';
import 'package:chuk_chat/shared/layout/kept_tabs.dart';
import 'package:chuk_chat/features/settings/widgets/shortcuts_dialog.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_chrome.dart';

import '../../../perf/chat_desktop_perf_fixture.dart';
import '../../../perf/perf_support.dart';
import '../../../support/shell_config.dart';
import '../../../support/test_app.dart';

Widget _editor() {
  final focus = FocusNode();
  final controller = TextEditingController();
  addTearDown(focus.dispose);
  addTearDown(controller.dispose);
  return EditableText(
    controller: controller,
    focusNode: focus,
    maxLines: null,
    style: const TextStyle(fontSize: 16),
    cursorColor: const Color(0xff000000),
    backgroundCursorColor: const Color(0xffffffff),
  );
}

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  final modifier = defaultTargetPlatform == TargetPlatform.macOS
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(modifier);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump();
}

void main() {
  testWidgets('a chat opens search, folds it, then starts a new chat', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    silenceUnrelatedPlugins(tester);
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    seedDesktopPerfChat([ChatMessage(role: 'user', text: 'Previous question')]);
    ChatStorageService.selectedChatId = desktopPerfChatId;
    addTearDown(() {
      ChatStorageService.selectedChatId = null;
      removeDesktopPerfChat();
    });
    await tester.pumpWidget(
      testApp(RootWrapperDesktop(config: testShellConfig())),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final chat = tester.state<ChukChatUIDesktopState>(
      find.byType(ChukChatUIDesktop),
    );
    expect(chat.debugActiveChatId, desktopPerfChatId);
    expect(chat.debugMessages, isNotEmpty);

    chat.composerFocusNode.requestFocus();
    await tester.pump();
    await _press(tester, LogicalKeyboardKey.keyK);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    final search = tester.widget<SbSearchField>(find.byType(SbSearchField));
    expect(search.focusNode.hasFocus, isTrue);
    await _press(tester, LogicalKeyboardKey.keyB);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SidebarDesktop), findsNothing);
    expect(chat.composerFocusNode.hasFocus, isTrue);

    await _press(tester, LogicalKeyboardKey.keyN, shift: true);
    expect(chat.debugActiveChatId, desktopPerfChatId);
    await _press(tester, LogicalKeyboardKey.keyN);
    await tester.pump(Duration.zero);
    expect(chat.debugActiveChatId, isNull);
    expect(ChatStorageService.selectedChatId, isNull);
    expect(chat.debugMessages, isEmpty);
    expect(chat.composerFocusNode.hasFocus, isTrue);
    await releaseIdleTimers(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  for (final platform in [
    TargetPlatform.linux,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  ]) {
    testWidgets('multiline input on ${platform.name} handles navigation once', (
      tester,
    ) async {
      final commands = <String>[];
      await tester.pumpWidget(
        testApp(
          DesktopChatShortcuts(
            onNewChat: () => commands.add('new'),
            onToggleSidebar: () => commands.add('sidebar'),
            onSearch: () => commands.add('search'),
            child: _editor(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'Draft\nline two');
      await _press(tester, LogicalKeyboardKey.keyN);
      await _press(tester, LogicalKeyboardKey.keyB);
      await _press(tester, LogicalKeyboardKey.keyK);
      expect(commands, ['new', 'sidebar', 'search']);
      expect(find.text('Draft\nline two'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('hidden chat, focused editor and modal keep their own commands', (
    tester,
  ) async {
    int commands = 0;
    int bold = 0;
    Widget shell(int active) => testApp(
      KeptTabs(
        index: active,
        children: [
          DesktopChatShortcuts(
            onNewChat: () => commands++,
            onSearch: () => commands++,
            onToggleSidebar: () => commands++,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(
                  LogicalKeyboardKey.keyB,
                  control: true,
                ): () =>
                    bold++,
              },
              child: _editor(),
            ),
          ),
          const SizedBox.expand(),
        ],
      ),
    );
    await tester.pumpWidget(shell(1));
    await tester.pumpAndSettle();
    expect(
      find.byType(DesktopChatShortcuts, skipOffstage: false),
      findsOneWidget,
    );
    await _press(tester, LogicalKeyboardKey.keyN);
    expect(commands, 0);
    await tester.pumpWidget(shell(0));
    await tester.showKeyboard(find.byType(EditableText));
    await tester.pump();
    await _press(tester, LogicalKeyboardKey.keyB);
    expect(bold, 1);
    expect(commands, 0);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(commands, 1);
    await _press(tester, LogicalKeyboardKey.slash);
    await tester.pumpAndSettle();
    expect(find.byType(ShortcutsDialog), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.keyN);
    expect(commands, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
