// Draws every picture of the real app that the film needs, above output size.
//
//   FORMAT=wide|tall ./ft.sh plates.dart          all of it
//   FORMAT=tall ONLY=chat,email ./ft.sh plates.dart
//
// type_<id>_<n>.png  a sentence typed into the real composer, n letters. The
//                    camera puts its first letter on the same pixel each time.
// type_<id>_off.png  the whole sentence, caret off.
// chat_<layout>_<n>  the same answer arriving on the computer and the phone.
// email_<n>          the invoice card; "press" has the finger on Send.
//
// Output: _scratch/ask/app/<fmt>, and views.json with the places film.html
// needs (all in output pixels of the picture).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/email_draft_card.dart';

import '../reel-time/app.dart';

const kTextSize = 22.0;
const kOver = 1.25; // drawn larger than the film, for the slow push
const window = Size(1200, 675);
const kQuestion = 'Can we afford a baby?';
const kAnswer =
    'Yes, if you start now.\n\n'
    '- Put **€280** aside each month\n'
    '- Parental pay covers about **65 %** of one salary\n'
    '- Plan **14 months**, not 12';
const kInvoice = 'Send Mrs Weber her invoice.';
const kMail =
    '<email>{"to":"weber@example.com","subject":"Your invoice 2026-031",'
    '"body":"Dear Mrs Weber,\\n\\nhere is the invoice for the kitchen shelf.'
    ' Total: €488.00, payable within 14 days.\\n\\nKind regards\\nJan Brandt"}</email>';

/// id, layout, theme pack, light or dark, sentence, letters per picture (0: only the end).
/// Each question is typed in one look and held in the next.
const kTyped = <(String, String, String, Brightness, String, int)>[
  ('boss', 'desktop', 'Plane', Brightness.dark, 'Can my boss read this?', 1),
  ('q1_a', 'desktop', 'Gruvbox', Brightness.dark, 'Am I drinking too much?', 3),
  (
    'q1_b',
    'phone',
    'Cappuccino',
    Brightness.light,
    'Am I drinking too much?',
    0,
  ),
  (
    'q2_a',
    'phone',
    'GitHub',
    Brightness.light,
    'How do I tell him it’s over?',
    3,
  ),
  (
    'q2_b',
    'desktop',
    'Nord',
    Brightness.dark,
    'How do I tell him it’s over?',
    0,
  ),
  ('q3_a', 'phone', 'Tokyo Night', Brightness.dark, kQuestion, 3),
  ('q3_b', 'desktop', 'Plane', Brightness.light, kQuestion, 0),
  ('inv', 'desktop', 'Plane', Brightness.dark, kInvoice, 2),
];

void main() {
  final tall = Platform.environment['FORMAT'] == 'tall';
  final only = Platform.environment['ONLY'];
  final out = tall ? const Size(1080, 1920) : const Size(1920, 1080);
  // Where the sentence stands: left ink edge and baseline, and its scale.
  final anchor = tall ? const Offset(84, 960) : const Offset(240, 560);
  final zoom = tall ? 3.9 : 4.8;
  const desktop = Size(900, 506.25);
  const phone = Size(360, 640);
  const world = Size(3000, 3000), at = Offset(1100, 1100);

  testWidgets('plates', (tester) async {
    debugDisableShadows = false;
    tester.view.physicalSize = world;
    tester.view.devicePixelRatio = 1;
    final previous = FlutterError.onError;
    final errors = <String>{};
    FlutterError.onError = (d) =>
        errors.add(d.exceptionAsString().split('\n').first);
    final dir = Directory('_scratch/ask/app/${tall ? 'tall' : 'wide'}')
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

    final views = <String, Object>{};
    Map<String, double> place(Rect r, Rect view, double k) => {
      'x': (r.left - view.left) * k,
      'y': (r.top - view.top) * k,
      'w': r.width * k,
      'h': r.height * k,
    };

    final finished = Completer<void>();
    runZonedGuarded(() async {
      try {
        await prepareApp(tester);
        model.install();
        AppThemeService.instance.setChatFontSize(kTextSize);
        const dark = Brightness.dark;
        bool wanted(String id) =>
            only == null || only.split(',').contains(id.split('_').first);
        for (final (id, layout, preset, b, text, step) in kTyped) {
          if (!wanted(id)) continue;
          await mount(layout, preset, b);
          final counts = [
            if (step > 0)
              for (var n = 0; n < text.length; n += step) n,
            text.length,
          ];
          for (final n in counts) {
            await tester.enterText(composerField(), text.substring(0, n));
            await tester.pump(const Duration(milliseconds: 60));
            await tester.pump(const Duration(milliseconds: 160));
            await shoot(camera(), zoom * kOver, 'type_${id}_$n');
          }
          await tester.pump(const Duration(milliseconds: 500));
          await shoot(camera(), zoom * kOver, 'type_${id}_off');
        }

        for (final layout in ['desktop', 'phone']) {
          if (!wanted('chat')) break;
          final size = layout == 'phone' ? const Size(360, 640) : window;
          await mount(layout, 'Plane', dark, size: size);
          asked = false;
          await tester.enterText(composerField(), kQuestion);
          await tester.pump(const Duration(milliseconds: 60));
          await tester.tap(sendButton());
          for (var k = 0; k < 300 && !asked; k++) {
            await io(6);
            await tester.pump(const Duration(milliseconds: 1));
          }
          if (!asked) throw StateError('the app never asked the model');
          await tester.pump(const Duration(milliseconds: 500));
          final words = RegExp(r'(\*\*[^*]+\*\*\S*|\S+)\s*')
              .allMatches(kAnswer)
              .toList();
          final k = layout == 'phone' ? (tall ? 4.0 : 4.0) : (tall ? 2.6 : 4.0);
          holdTurnClock(tester, 1);
          await tester.pump(const Duration(milliseconds: 34));
          await shoot(at & size, k, 'chat_${layout}_0');
          for (var n = 1; n <= words.length; n++) {
            stayOnline();
            model.say(words[n - 1][0]!);
            holdTurnClock(tester, 1 + n / 12);
            await io(3);
            await tester.pump(const Duration(milliseconds: 34));
            await tester.pump(const Duration(milliseconds: 34));
            await shoot(at & size, k, 'chat_${layout}_$n');
          }
          model.done();
          await rest();
          await shoot(at & size, k, 'chat_${layout}_end');
          views['chat_words'] = words.length;
        }

        if (wanted('email')) {
          final size = tall ? const Size(360, 640) : window;
          await mount(tall ? 'phone' : 'desktop', 'Plane', dark, size: size);
          await ask(kInvoice, kMail);
          const k = 4.0;
          final view = at & size;
          await shoot(view, k, 'email_0');
          final send = find.widgetWithText(FilledButton, 'Send').last;
          views['send'] = place(tester.getRect(send), view, k);
          final card = find.byType(EmailDraftCard).last;
          views['card'] = place(tester.getRect(card), view, k);
          final g = await tester.startGesture(tester.getCenter(send));
          await tester.pump(const Duration(milliseconds: 120));
          await tester.pump(const Duration(milliseconds: 120));
          await shoot(view, k, 'email_press');
          await g.cancel();
          await tester.pump(const Duration(milliseconds: 400));
        }
        if (views.isNotEmpty) {
          final f = File('${dir.path}/views.json');
          final old = f.existsSync()
              ? jsonDecode(f.readAsStringSync()) as Map<String, dynamic>
              : <String, dynamic>{};
          f.writeAsStringSync(jsonEncode({...old, ...views}));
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
