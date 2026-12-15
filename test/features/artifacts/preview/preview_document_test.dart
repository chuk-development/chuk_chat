import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/preview/preview_document.dart';

void main() {
  test('HTML documents and fragments keep their exact source', () {
    const html = '\n<!DOCTYPE html><html lang="de"><p>Grüße!</p></html>\n';
    expect(isHtmlReply(html), isTrue);
    expect(isHtmlReply('<div class="card">Hello</div>'), isTrue);
    expect(previewDocument('', html), html);
    expect(previewDocument('HTM', html), html);
    expect(previewDocument('html', '<img alt="Hi">'), '<img alt="Hi">');
  });

  test('prose, incomplete replies and chat protocol remain Markdown', () {
    for (final text in <String>[
      'Text with <em>markup</em>',
      '<div>example</div> inside a sentence',
      '<html><body>',
      '<https://example.test>',
      '<map>{"type":"markers"}</map>',
      '<chart>data</chart>',
      '<image>image</image>',
      '<email>message</email>',
    ]) {
      expect(isHtmlReply(text), isFalse, reason: text);
      expect(previewDocument('', text), isNull, reason: text);
    }
    for (final language in ['text', 'dart', 'escaped-html', 'json']) {
      expect(previewDocument(language, '<h1>Hi</h1>'), isNull);
    }
    expect(previewDocument('js', '  '), isNull);
  });

  test('JavaScript runs as text in a local document with visible output', () {
    const js = '''console.log("</script><p>Hallo</p>");''';
    final html = previewDocument('JS', js) ?? '';
    expect(html, equals(previewDocument('javascript', js)));
    expect(html, contains('id="app"'));
    expect(html, contains('console[method] = write'));
    expect(html, contains(r'\u003c/script>\u003cp>Hallo\u003c/p>'));
    expect('</script>'.allMatches(html), hasLength(1));
  });

  test('CSS applies to a sample page and literal closing tags stay text', () {
    final html =
        previewDocument('css', 'h1{content:"</style></script>"}') ?? '';
    expect(html, contains('<h1'));
    expect(html, contains('class="card"'));
    expect(html, contains(r'\u003c/style>\u003c/script>'));
    expect('</script>'.allMatches(html), hasLength(1));
    expect('</style>'.allMatches(html), hasLength(1));
  });
}
