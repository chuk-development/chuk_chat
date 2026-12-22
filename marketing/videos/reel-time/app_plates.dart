// Draws every picture of the real app that the film needs, at output size.
//
//   FORMAT=wide|tall ./ft.sh app_plates.dart
//
// 1. "prompt": one sentence typed into the real composer, in fourteen real
//    looks (desktop and phone layout, the app's own theme packs, light and
//    dark). The camera puts the first letter and the baseline of the field on
//    the same output pixel every time, so the sentence stands still while the
//    app around it changes.
// 2. "answer": the last look, sent and answered, one picture per film frame.
// 3. "ask": three more answers, on the baseline and left edge of the first.
// 4. "window", "corner": the top right of that window, as large as the close button.
//
// Pictures are transparent outside the app. Output: _scratch/time/work/<fmt>.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app.dart';

const kPrompt = 'Help me say no to overtime.';
const kAnswer = "I can't stay late tonight.\n\nI'll pick this up tomorrow.";

/// First frame of each look. The cuts sit on attacks of the track.
const kLooks = <(int, String, String, Brightness)>[
  (222, 'desktop', 'Plane', Brightness.dark),
  (227, 'phone', 'Cappuccino', Brightness.light),
  (231, 'desktop', 'Nord', Brightness.dark),
  (236, 'phone', 'GitHub', Brightness.light),
  (240, 'desktop', 'Clawed', Brightness.dark),
  (245, 'phone', 'Dracula', Brightness.dark),
  (249, 'desktop', 'Solarized', Brightness.light),
  (254, 'phone', 'Aya', Brightness.dark),
  (259, 'desktop', 'Monokai', Brightness.dark),
  (263, 'phone', 'Gruvbox', Brightness.light),
  (268, 'desktop', 'Plane', Brightness.light),
  (277, 'phone', 'Tokyo Night', Brightness.dark),
  (284, 'desktop', 'Plane', Brightness.dark),
];
const kTextSize = 22.0;
const kCloseTop = -12.0; // over the window's top: same colour
const kSend = 295, kHold = 376;

/// Three more uses, a glance each, in three more looks.
const kAsks = <(int, String, Brightness, String, String)>[
  (
    376,
    'Cappuccino',
    Brightness.light,
    'Dinner in ten minutes?',
    'Eggs, spinach, toast.',
  ),
  (397, 'GitHub', Brightness.dark, 'Gift for Dad, under 30?', 'A bird feeder.'),
  (
    411,
    'Gruvbox',
    Brightness.light,
    'Help me quit my gym.',
    "Here's your letter.",
  ),
];

/// Letters on screen at a film frame: the full stop lands on 268.
int typedAt(int f) =>
    ((f - 221) / 47 * kPrompt.length).ceil().clamp(1, kPrompt.length);

void main() {
  final tall = Platform.environment['FORMAT'] == 'tall';
  final only = Platform.environment['ONLY'];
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
    final dir = Directory('_scratch/time/work/${tall ? 'tall' : 'wide'}')
      ..createSync(recursive: true);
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

    /// Where the first letter of an answer stands: left edge and baseline.
    Offset ink(String line) {
      final e = find
          .byWidgetPredicate(
            (w) =>
                w is RichText &&
                w.text.toPlainText().replaceAll('\u2019', "'").trim() == line,
          )
          .evaluate()
          .last;
      final p = e.renderObject! as RenderParagraph;
      return p.localToGlobal(
        Offset(0, p.getDryBaseline(p.constraints, TextBaseline.alphabetic)!),
      );
    }

    /// The baseline of the overtime answer, however much of it is there.
    /// The status line above it goes when the turn ends; the camera follows.
    double answerLine() {
      final first = kAnswer.split('\n').first;
      final line = find
          .byWidgetPredicate((w) {
            if (w is! RichText) return false;
            final t = w.text.toPlainText().replaceAll('\u2019', "'").trim();
            return t.isNotEmpty && first.startsWith(t);
          })
          .evaluate()
          .last;
      return ink(
        (line.widget as RichText).text
            .toPlainText()
            .replaceAll('\u2019', "'")
            .trim(),
      ).dy;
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
        // One of the app's text size steps, so the answer reads in a film.
        AppThemeService.instance.setChatFontSize(kTextSize);
        for (final (i, base) in kLooks.indexed) {
          // The tall film ends on the phone layout, the wide one on the
          // desktop. So the two swap places.
          final look = !tall
              ? base
              : (
                  base.$1,
                  base.$2 == 'phone' ? 'desktop' : 'phone',
                  base.$3,
                  base.$4,
                );
          final last = i == kLooks.length - 1;
          if (only != null && !only.split(',').contains('$i')) continue;
          await mount(look.$2, look.$3, look.$4);
          final end = last ? kSend : kLooks[i + 1].$1;
          var shown = -1;
          for (var f = look.$1; f < end; f++) {
            if (typedAt(f) == shown) continue;
            shown = typedAt(f);
            await tester.enterText(
              composerField(),
              kPrompt.substring(0, shown),
            );
            await tester.pump(const Duration(milliseconds: 60));
            await tester.pump(const Duration(milliseconds: 160));
            await shoot(camera(), zoom, 'prompt_$f');
          }
          final c = camera();
          print('LOOK $i $look camera ${c.shift(-at)}');
          if (!last) continue;

          // Send, and let the answer arrive on the attacks.
          final full = at & (tall ? phone : desktop);
          final near = c;
          await tester.tap(sendButton());
          for (var k = 0; k < 300 && !asked; k++) {
            await io(6);
            await tester.pump(const Duration(milliseconds: 1));
          }
          if (!asked) throw StateError('the app never asked the model');
          final words = RegExp(r'\S+\s*').allMatches(kAnswer).toList();
          // Line one from 305, line two from 319, all of it by 336.
          const hits = [305, 307, 309, 312, 315, 319, 323, 328, 332, 336];
          var said = 0;
          var turn = 0.0;
          for (var f = kSend; f < kHold; f++) {
            stayOnline();
            while (said < words.length && hits[said] <= f) {
              model.say(words[said][0]!);
              said++;
            }
            if (f == 338) model.done();
            if (f < 338) holdTurnClock(tester, turn += 1 / 30);
            await io(3);
            await tester.pump(const Duration(microseconds: 33333));
            // The camera backs off the line to the whole window, and stops.
            final p = const Cubic(
              .1,
              .8,
              .15,
              1,
            ).transform(((f - kSend) / 10).clamp(0.0, 1.0));
            final w = near.width * math.pow(full.width / near.width, p);
            final q = near.width == full.width
                ? p
                : (w - near.width) / (full.width - near.width);
            final target = Rect.fromCenter(
              center: full.center,
              width: full.width,
              height: full.width * out.height / out.width,
            );
            final o = Offset.lerp(near.center, target.center, q)!;
            // Wide: with the first word, cut in to the answer and stay.
            final close = !tall && f >= hits.first;
            final view = close
                ? Rect.fromLTWH(
                    at.dx + 56,
                    answerLine() - 118 + kCloseTop,
                    424,
                    238.5,
                  )
                : Rect.fromCenter(
                    center: o,
                    width: w,
                    height: w * out.height / out.width,
                  );
            await shoot(view, out.width / view.width, 'answer_$f');
          }
          await rest();
          final first = kAnswer.split('\n').first;
          final closeView = Rect.fromLTWH(56, kCloseTop, 424, 238.5).shift(at);
          final k = tall ? out.width / full.width : out.width / 424;
          final mark =
              (ink(first) - (tall ? full.topLeft : closeView.topLeft)) * k;
          print('MARK $mark');
          if (!tall) {
            await shoot(full, 4, 'window');
            await shoot(
              Rect.fromLTWH(full.right - 220, full.top, 220, 160),
              9,
              'corner',
            );
          }

          final askSize = tall ? phone : const Size(396, 640);
          for (final a in kAsks) {
            await mount('phone', a.$2, a.$3, size: askSize);
            await ask(a.$4, a.$5);
            if (tall) {
              // One line less in the bubble: start lower by that much, so
              // the screen stays whole and the baseline still agrees.
              final lift = (at + mark / k - ink(a.$5)).dy;
              await mount('phone', a.$2, a.$3, size: askSize, top: 20 + lift);
              await ask(a.$4, a.$5);
            }
            final view = (ink(a.$5) - mark / k) & (out / k);
            print('ASK ${a.$2} view ${view.shift(-at)}');
            await shoot(view, k, 'ask_${a.$1}');
          }

          if (!tall) continue;
          // The same chat in a narrow window on the desktop.
          await mount('narrow', look.$3, look.$4);
          await ask(kPrompt, kAnswer);
          await shoot(at & phone, 4, 'window');
          await shoot(
            Rect.fromLTWH(at.dx + phone.width - 220, at.dy, 220, 160),
            9,
            'corner',
          );
        }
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
