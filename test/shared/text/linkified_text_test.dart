import 'package:chuk_chat/shared/text/linkified_text.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('splitLinks', () {
    test('a bare address is one link', () {
      final parts = splitLinks('https://www.instagram.com/reels/DgNUvRHN0Zc/');
      expect(parts, hasLength(1));
      expect(parts.single.isLink, isTrue);
      expect(
        parts.single.uri.toString(),
        'https://www.instagram.com/reels/DgNUvRHN0Zc/',
      );
    });

    test('text around an address stays plain, sentence dot is not in it', () {
      final parts = splitLinks('look at https://a.com/x. ok');
      expect(parts.map((p) => p.text).toList(), [
        'look at ',
        'https://a.com/x',
        '. ok',
      ]);
      expect(parts[1].isLink, isTrue);
    });

    test('a closing bracket without its opening one is not in the link', () {
      final parts = splitLinks('(see https://a.com/x)');
      expect(parts[1].text, 'https://a.com/x');
      final wiki = splitLinks('https://en.wikipedia.org/wiki/A_(b)');
      expect(wiki.single.text, 'https://en.wikipedia.org/wiki/A_(b)');
    });

    test('www. gets https', () {
      final parts = splitLinks('go to www.chuk.chat now');
      expect(parts[1].uri.toString(), 'https://www.chuk.chat');
    });

    test('no address, no link', () {
      final parts = splitLinks('plain text, a.b and http:// alone');
      expect(parts.where((p) => p.isLink), isEmpty);
    });
  });

  testWidgets('a tap on the address opens it', (tester) async {
    Uri? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinkifiedText(
            text: 'https://a.com/x',
            style: const TextStyle(fontSize: 14),
            onOpen: (uri) => opened = uri,
          ),
        ),
      ),
    );
    final RichText rich = tester.widget<RichText>(find.byType(RichText).first);
    TapGestureRecognizer? tap;
    rich.text.visitChildren((span) {
      if (span is TextSpan && span.recognizer is TapGestureRecognizer) {
        tap = span.recognizer! as TapGestureRecognizer;
        return false;
      }
      return true;
    });
    tap!.onTap!();
    expect(opened.toString(), 'https://a.com/x');
  });
}
