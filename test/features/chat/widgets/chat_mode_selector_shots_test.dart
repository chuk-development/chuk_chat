// CHAT-360: the composer's model menu on a phone (a drop-up above the
// composer box) and on a desktop (the popup at the pill), dark and light.
//
// Every run checks that the menu lays out without overflow at both sizes.
// `MODEL_MENU_SHOTS=<dir>` also writes one PNG per case, to look at:
//
//   MODEL_MENU_SHOTS=_scratch/model-menu \
//     flutter test test/features/chat/widgets/chat_mode_selector_shots_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/composer/chat_composer_box.dart';
import 'package:chuk_chat/features/chat/services/chat_mode_service.dart';
import 'package:chuk_chat/features/chat/widgets/chat_mode_selector.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';

Future<void> _loadFonts() async {
  final File f = File('assets/fonts/Inter-wght.ttf');
  if (!f.existsSync()) return;
  final FontLoader loader = FontLoader(
    'Inter',
  )..addFont(Future<ByteData>.value(ByteData.sublistView(f.readAsBytesSync())));
  await loader.load();
}

ThemeData _theme(Brightness brightness) {
  final ThemePreset plane = kThemePresets.first;
  final ThemeVariant v = brightness == Brightness.dark
      ? plane.dark
      : plane.light;
  return buildAppTheme(
    accent: v.accent,
    iconFg: v.iconFg,
    bg: v.bg,
    brightness: brightness,
    contrast: v.contrast,
    palette: v.palette,
    // InkSparkle needs a shader the test backend does not have.
  ).copyWith(splashFactory: InkRipple.splashFactory);
}

const List<ChatModelChoice> _picked = <ChatModelChoice>[
  ChatModelChoice(
    id: 'deepseek/deepseek-v4.1-flash-1017',
    name: 'DeepSeek: DeepSeek V4.1 Flash 1017',
    providerSlug: 'fireworks/serverless',
  ),
  ChatModelChoice(
    id: 'deepseek/deepseek-v4.1-flash-1214',
    name: 'DeepSeek: DeepSeek V4.1 Flash 1214',
    providerSlug: 'cloudflare',
  ),
  ChatModelChoice(
    id: 'z-ai/glm-5.3-flash',
    name: 'Z.ai: GLM 5.3 Flash',
    providerSlug: 'fireworks/serverless',
  ),
];

const List<ChatModelChoice> _others = <ChatModelChoice>[
  ChatModelChoice(id: 'amazon/ergo-1.0', name: 'Amazon Ergo'),
  ChatModelChoice(id: 'google/gemma-4-31b-it', name: 'Google: Gemma 4 31B'),
  ChatModelChoice(
    id: 'inclusionai/ling-3.2-air',
    name: 'inclusionAI: Ling 3.2 Air',
  ),
  ChatModelChoice(id: 'meta/muse-spark-open', name: 'Meta: Muse Spark Open'),
  ChatModelChoice(
    id: 'meta-llama/llama-4-maverick',
    name: 'Meta: Llama 4 Maverick',
  ),
  ChatModelChoice(id: 'minimax/minimax-m3', name: 'MiniMax: MiniMax M3'),
  ChatModelChoice(
    id: 'mistralai/mistral-5-flash',
    name: 'Mistral: Mistral 5 Flash',
  ),
  ChatModelChoice(id: 'moonshotai/kimi-k3', name: 'MoonshotAI: Kimi K3'),
  ChatModelChoice(
    id: 'nvidia/nemotron-3.5-super-vl',
    name: 'NVIDIA: Nemotron 3.5 Super VL',
  ),
  ChatModelChoice(id: 'openai/gpt-oss-120b', name: 'OpenAI: gpt-oss-120b'),
  ChatModelChoice(id: 'qwen/qwen3.8-27b', name: 'Qwen: Qwen3.8 27B'),
  ChatModelChoice(
    id: 'reflection/beam-1.0-501b-a23b',
    name: 'Reflection: Beam 1.0 501B A23B',
  ),
  ChatModelChoice(id: 'stepfun/step-5', name: 'StepFun: Step 5'),
  ChatModelChoice(id: 'tencent/hy4', name: 'Tencent: Hy4'),
  ChatModelChoice(
    id: 'thinkingmachines/inkling-2-mini',
    name: 'Thinking Machines: Inkling 2 Mini',
  ),
  ChatModelChoice(id: 'xiaomi/mimo-v2.6-pro', name: 'Xiaomi: MiMo-V2.6-Pro'),
  ChatModelChoice(id: 'z-ai/glm-5.4', name: 'Z.ai: GLM 5.4'),
];

Future<void> _shoot(WidgetTester tester, String name) async {
  final String? dir = Platform.environment['MODEL_MENU_SHOTS'];
  if (dir == null) return;
  final RenderRepaintBoundary boundary = tester.renderObject(
    find.byKey(const ValueKey<String>('shot')),
  ) as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final ui.Image image = await boundary.toImage(pixelRatio: 2);
    final ByteData? bytes = await image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    if (bytes == null) return;
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
  });
}

/// SVGs decode off the test clock; let them land, then settle.
Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 300)),
  );
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester, {
  required Size size,
  required Brightness brightness,
  required ChatMode mode,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final bool phone = size.width < 600;
  final GlobalKey frame = GlobalKey();
  final Widget selector = ChatModeSelector(
    mode: mode,
    height: phone ? 40 : 36,
    showLabel: !phone,
    menuAbove: phone ? frame : null,
    onModeChanged: (_) {},
    onModelSelected: (_) {},
    onModelWithEffort: (_, _) {},
    onReasoningEffortChanged: (_) {},
    onOpenModelScreen: () {},
    selectedModelId: mode == ChatMode.custom
        ? 'z-ai/glm-5.3-flash'
        : 'deepseek/deepseek-v4.1-flash-1214',
    modelLabel: mode == ChatMode.custom
        ? 'Z.ai: GLM 5.3 Flash'
        : 'DeepSeek: DeepSeek V4.1 Flash 1214',
    standardDetail: 'DeepSeek V4.1 Flash',
    reasoningEffort: 'low',
    reasoningLevels: const <String>['none', 'low', 'high'],
    pickedModels: _picked,
    otherModels: _others,
  );
  // On the phone the pill sits in the composer box, as in the app, so the
  // shot shows that the menu clears the box.
  final Widget body = phone
      ? Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            child: ChatComposerFrame(
              key: frame,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(8, 8, 8, 14),
                      child: Text('Ask me anything'),
                    ),
                    Row(
                      children: [
                        const SizedBox.square(
                          dimension: 40,
                          child: Icon(Icons.add_rounded),
                        ),
                        const SizedBox(width: 6),
                        selector,
                        const Spacer(),
                        const SizedBox.square(
                          dimension: 40,
                          child: Icon(Icons.mic_none_rounded),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        )
      : Align(alignment: const Alignment(0, 0.2), child: selector);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey<String>('shot'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _theme(brightness),
        home: Scaffold(body: body),
      ),
    ),
  );
  await _settle(tester);
  await tester.tap(find.byType(ChatModeSelector));
  await _settle(tester);
}

void main() {
  setUpAll(_loadFonts);

  for (final Brightness brightness in Brightness.values) {
    final String tone = brightness == Brightness.dark ? 'dark' : 'light';
    for (final (String form, Size size) in const <(String, Size)>[
      ('phone', Size(412, 892)),
      ('desktop', Size(1400, 900)),
    ]) {
      for (final ChatMode mode in ChatMode.values) {
        testWidgets('$form $tone ${mode.name}: the menu lays out cleanly', (
          tester,
        ) async {
          // The desktop under a pointer: Linux, no touch rows.
          if (form == 'desktop') {
            debugDefaultTargetPlatformOverride = TargetPlatform.linux;
          }
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          await _open(tester, size: size, brightness: brightness, mode: mode);
          expect(tester.takeException(), isNull);
          expect(find.text('Your models'), findsOneWidget);
          expect(find.text('All models'), findsOneWidget);
          if (form == 'phone') {
            // The whole menu clears the composer box.
            expect(
              tester.getRect(find.text('Manage models')).bottom,
              lessThan(tester.getRect(find.byType(ChatComposerFrame)).top),
            );
          }
          await _shoot(tester, '${form}_${tone}_${mode.name}');
        });
      }
    }
  }
}
