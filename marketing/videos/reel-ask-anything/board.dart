import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../reel-time/app.dart';

const kTextSize = 22.0;

void main() {
  final tall = Platform.environment['FORMAT'] == 'tall';
  final out = tall ? const Size(1080, 1920) : const Size(1920, 1080);
  // Where the sentence stands: left ink edge and baseline, and its scale.
  final anchor = tall ? const Offset(90, 1010) : const Offset(330, 566);
  final zoom = tall ? 3.0 : 4.0;
  const desktop = Size(900, 506.25);
  final phone = tall ? const Size(360, 640) : const Size(412, 640);
  const world = Size(3000, 3000), at = Offset(1100, 1100);

  testWidgets('plates', (tester) async {
    debugDisableShadows = false;
    tester.view.physicalSize = world;
    tester.view.devicePixelRatio = 1;
    final previous = FlutterError.onError;
    final errors = <String>{};
    FlutterError.onError = (d) =>
        errors.add(d.exceptionAsString().split('\n').first);
    final dir = Directory('_scratch/ask/app')..createSync(recursive: true);
    final model = ScriptedModel();
    var asked = false;
    model.onRequest = () => asked = true;
    final key = GlobalKey();
    Future<void> io([int ms = 4]) =>
        tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));

    Future<void> shoot(Rect r, double k, String name) async {
      await tester.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        // ignore: invalid_use_of_protected_member
        final image = await (box.debugLayer! as OffsetLayer).toImage(
          r,
          pixelRatio: k,
        );
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('${dir.path}/$name.png')
            .writeAsBytesSync(png!.buffer.asUint8List());
        image.dispose();
      });
    }

    Future<void> mount(
      String layout,
      String preset,
      Brightness b, {
      Size? size,
      double top = 20,
    }) async {
      // 'narrow' is the phone layout in a Linux window: no status bar, no
      // round corners.
      final isPhone = layout != 'desktop', narrow = layout == 'narrow';
      debugDefaultTargetPlatformOverride = isPhone && !narrow
          ? TargetPlatform.android
          : TargetPlatform.linux;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
      forgetChat();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(
            key: key,
            child: SizedBox.fromSize(
              size: world,
              child: Stack(
                children: [
                  Positioned(
                    left: at.dx,
                    top: at.dy,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        isPhone && !narrow ? 28 : 0,
                      ),
                      child: RealApp(
                        key: UniqueKey(),
                        size: size ?? (isPhone ? phone : desktop),
                        phone: isPhone,
                        top: narrow
                            ? 6
                            : isPhone
                            ? top
                            : 0,
                        theme: appTheme(preset, b),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      for (var k = 0; k < 70; k++) {
        stayOnline();
        await io(k < 24 ? 16 : 1);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(composerField());
      await tester.pump(const Duration(milliseconds: 350));
    }

    /// The camera that puts the composer's first letter on [anchor].
    Rect camera() {
      final field = tester.renderObject(
        find.descendant(
          of: composerField(),
          matching: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_Editable',
          ),
        ),
      ) as RenderEditable;
      final base = field.getDryBaseline(
        field.constraints,
        TextBaseline.alphabetic,
      )!;
      final p = field.localToGlobal(Offset(0, base));
      return (p - anchor / zoom) & (out / zoom);
    }

    Future<void> rest() async {
      for (var k = 0; k < 30; k++) {
        stayOnline();
        await io(3);
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    /// Types, sends and answers through the app, to the finished state.
    Future<void> ask(String question, String answer) async {
      asked = false;
      await tester.enterText(composerField(), question);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(sendButton());
      for (var k = 0; k < 300 && !asked; k++) {
        await io(6);
        await tester.pump(const Duration(milliseconds: 1));
      }
      if (!asked) throw StateError('the app never asked the model');
      holdTurnClock(tester, 2.2);
      await tester.pump(const Duration(milliseconds: 500));
      model.say(answer);
      await tester.pump(const Duration(milliseconds: 300));
      holdTurnClock(tester, 2.2);
      await tester.pump(const Duration(milliseconds: 100));
      model.done();
      await rest();
    }

    final finished = Completer<void>();
    runZonedGuarded(() async {
      try {
        await prepareApp(tester);
        model.install();
        AppThemeService.instance.setChatFontSize(kTextSize);
        const dark = Brightness.dark, light = Brightness.light;
        const window = Size(1200, 675);
        final all = Platform.environment['ONLY'] != 'chats';
        if (all) {
          await mount('desktop', 'Plane', dark);
          await shoot(camera(), zoom, 'empty');
        }
        for (final (n, layout, preset, b, q) in [
          ('boss', 'desktop', 'Plane', dark, 'Can my boss read this?'),
          ('q1', 'phone', 'Cappuccino', light, 'Am I drinking too much?'),
          ('q2', 'desktop', 'Nord', dark, 'How do I tell him it’s over?'),
          ('q3', 'desktop', 'Plane', light, 'Can we afford a baby?'),
        ]) {
          if (!all) continue;
          await mount(layout, preset, b);
          await tester.enterText(composerField(), q);
          await tester.pump(const Duration(milliseconds: 300));
          await shoot(camera(), zoom, n);
        }
        const q = 'Can we afford a baby?';
        const a =
            'Yes, if you start now.\n\n'
            '- Put **€280** aside each month\n'
            '- Parental pay covers about **65 %** of one salary\n'
            '- Plan **14 months**, not 12';
        for (final layout in ['desktop', 'phone']) {
          await mount(
            layout,
            'Plane',
            dark,
            size: layout == 'phone' ? phone : window,
          );
          await ask(q, a);
          await shoot(
            at & (layout == 'phone' ? phone : window),
            4,
            'chat_$layout',
          );
        }
        await mount('desktop', 'Plane', dark, size: window);
        await ask(
          'Send Mrs Weber her invoice.',
          '<email>{"to":"weber@example.com","subject":"Your invoice 2026-031",'
              '"body":"Dear Mrs Weber,\\n\\nhere is the invoice for the kitchen shelf.'
              ' Total: €488.00, payable within 14 days.\\n\\nKind regards\\nJan Brandt"}</email>',
        );
        await shoot(at & window, 3.2, 'email');
      } catch (e, s) {
        print('FAILED $e\n$s');
      } finally {
        if (!finished.isCompleted) finished.complete();
      }
    }, (e, _) => errors.add('zone: ${e.toString().split('\n').first}'));
    await finished.future;
    if (errors.isNotEmpty) print('ERRORS\n  ${errors.join('\n  ')}');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 90));
    FlutterError.onError = previous;
    debugDefaultTargetPlatformOverride = null;
    debugDisableShadows = true;
  }, timeout: Timeout.none);
}
