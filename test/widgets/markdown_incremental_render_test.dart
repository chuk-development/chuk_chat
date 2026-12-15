// The incremental render of a growing answer (CHAT-228) must draw exactly
// what a render of the whole text draws, at every step of a stream and at
// the end. Each test streams a tricky text into one widget and, at each
// step, mounts a fresh widget with the same text (a fresh mount always
// renders the whole text) next to it, then compares the two render trees:
// types, sizes, offsets, constraints and every text span with its style.
// The only allowed difference is the RepaintBoundary that the incremental
// render puts around each block; the dump skips it.

import 'dart:math';

import 'package:chuk_chat/features/tools/parsing/tool_parser.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/streaming_answer_fixture.dart';

final RegExp _hash = RegExp(r'#[0-9a-f]{5}');

/// The render tree under [root] as text, without hash codes, layers, dirty
/// flags and the incremental render's repaint boundaries.
String _dump(RenderObject root) {
  final StringBuffer out = StringBuffer();
  void visit(RenderObject r, int depth, [Offset? at]) {
    final ParentData? pd = r.parentData;
    final Offset? offset = at ?? (pd is BoxParentData ? pd.offset : null);
    if (r is RenderRepaintBoundary) {
      // The boundary's child sits where the boundary sits.
      r.visitChildren((RenderObject c) => visit(c, depth, offset));
      return;
    }
    out.write('  ' * depth);
    out.write(r.runtimeType);
    if (r is RenderBox && r.hasSize) out.write(' size=${r.size}');
    if (offset != null) out.write(' at=$offset');
    if (r is RenderParagraph) {
      out.write(' text=${r.text.toStringDeep().replaceAll(_hash, '')}');
      out.write(' align=${r.textAlign}');
    }
    for (final DiagnosticsNode p in r.toDiagnosticsNode().getProperties()) {
      final String name = p.name ?? '';
      if (name == 'creator' ||
          name == 'layer' ||
          name == 'parentData' ||
          name == 'semantics node' ||
          name == 'isSemanticBoundary' ||
          name == 'isBlockingSemanticsOfPreviouslyPaintedNodes' ||
          name == 'needsCompositing' ||
          name == 'size') {
        continue;
      }
      out.write(' $name=${p.toDescription().replaceAll(_hash, '')}');
    }
    out.writeln();
    r.visitChildren((RenderObject c) => visit(c, depth + 1));
  }

  visit(root, 0);
  return out.toString();
}

/// The prefixes a stream shows, with uneven steps that cut lines, fences
/// and markers anywhere.
List<String> _prefixes(String text, Random r, {int maxStep = 12}) {
  final List<String> out = <String>[];
  int end = 0;
  while (end < text.length) {
    end = min(text.length, end + 1 + r.nextInt(maxStep));
    out.add(text.substring(0, end));
  }
  return out;
}

const Key _liveKey = ValueKey<String>('live');

Future<void> _streamMarkdown(
  WidgetTester tester,
  String text, {
  int seed = 1,
  int maxStep = 12,
  int every = 1,
  List<String>? texts,
}) async {
  final ValueNotifier<String> live = ValueNotifier<String>('');
  final ValueNotifier<int> refGen = ValueNotifier<int>(0);
  Widget md(String t, {Key? key}) => MarkdownMessage(
    key: key,
    text: t,
    textColor: Colors.black,
    backgroundColor: Colors.white,
    wrapWithSelectionArea: false,
    onFollowUp: (_) {},
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(
            children: <Widget>[
              SizedBox(
                width: 640,
                child: ValueListenableBuilder<String>(
                  valueListenable: live,
                  builder: (_, String t, _) => md(t, key: _liveKey),
                ),
              ),
              SizedBox(
                width: 640,
                child: ValueListenableBuilder<int>(
                  valueListenable: refGen,
                  // A new key each time: a fresh mount renders whole.
                  builder: (_, int gen, _) =>
                      md(live.value, key: ValueKey<int>(gen)),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  final List<String> steps =
      texts ?? _prefixes(text, Random(seed), maxStep: maxStep);
  for (int i = 0; i < steps.length; i++) {
    live.value = steps[i];
    final bool check = i % every == 0 || i == steps.length - 1;
    if (check) refGen.value++;
    await tester.pump();
    if (!check) continue;
    // Let the code blocks' debounced highlight land in both widgets: an
    // updated block and a fresh one differ until then, with or without the
    // incremental render.
    await tester.pump(const Duration(milliseconds: 120));
    final String got = _dump(tester.renderObject(find.byKey(_liveKey)));
    final String want = _dump(
      tester.renderObject(find.byKey(ValueKey<int>(refGen.value))),
    );
    if (got != want) {
      fail(
        'Step $i differs.\n--- text ---\n${steps[i]}\n--- incremental ---\n'
        '$got\n--- whole ---\n$want',
      );
    }
  }
  expect(tester.takeException(), isNull);
}

const Map<String, String> _fixtures = <String, String>{
  'paragraphs, headings, unclosed bold':
      '# Title\n\nFirst paragraph with **bold that never closes\n\n'
      'Second paragraph *em* and `code`.\n\n## Sub\n\nThird.\n\n'
      'Setext heading\n===\n\nAfter **open bold\nline two\n\nEnd ** stray.\n',
  'code fences open mid-stream': '''
Intro text.

```dart
void main() {

  print('blank line above');

}
```

After code.

````markdown
```
inner fence
```

Para inside four-tick fence
````

Outside again.

~~~
tilde fence

with blank
~~~

Done.

```python
unclosed fence

until the end
''',
  'tables being built': '''
Before table.

| Name | Value |
|---|---:|
| a | 1 |
| b | 2 |

Between.

Name | Plain
--- | ---
x | y

After **table**.

| Only | Header |
''',
  'nested and loose lists': '''
Intro.

- one
- two
  - nested a
  - nested b
    1. deep
- three

Para after list.

1. first

2. second (loose)

3. third
   continued line

Text.

* star item
+ plus item

7) seven
8) eight

- item with code:

  ```bash
  npm i
  ```

- next item

Final para.
''',
  'answer blocks and alerts': '''
Intro.

::: steps
1. Create the store
2. Add a value

3. Read the count
:::

Middle text.

::: timeline
- 2020: start
::: scale 1-10
- a: 5
::

> [!NOTE]
> A note.
> Second line.

> [!WARNING] Careful
> body

::: unknownthing Lead text
body of unknown

more
:::

::: Wichtig: keep this
:::

After blocks.

::: steps
1. Unclosed block

2. still inside
''',
  'quotes, html, hr, latex': '''
> quote line
> second

> another quote

---

<div>
html block
</div>

Para.

<!-- comment

still comment -->

After comment.

Inline math \$x^2\$ and block:

\$\$
a = b
\$\$

***

Ending <b>bold html</b>.
''',
  'phones, links and fences': '''
Call +41 61 317 40 00 now.

Code ``` inline ``` and `+41 61 317 40 01` in code.

```
+41 61 317 40 02 in fence

+41 61 317 40 03 still fence
```

Link [site](https://example.com) and https://example.org/x and +49 30 1234567.

Text with `` ` `` and ``` then

Para +44 20 7946 0958 after.
''',
  'reference definitions': '''
See [the docs][docs] and [^1].

More text.

[docs]: https://example.com/docs "Docs"

Footnote use[^note].

[^note]: The note text.

After.
''',
  'details block': '''
Intro.

<details>
<summary>More</summary>

Hidden **text**.

</details>

After details.

Para.
''',
  'cuts the parser must refuse': '''
- a
- b

- c joins the list above (loose)

1. one

2. two
   still two

5. new start?

> quote one

> quote two

```
unclosed fence

```
closed by that line

| a | b |
|---|---|
| 1 | 2 |

| c | d |
|---|---|

~~~
x

~~~

  indented line after blank

    indented code

    more code

Text
- list right after text

* star

+ plus

- [ ] task
- [x] done

1) paren

2) paren two

Last.
''',
  'cards and ask blocks': '''
Here are options.

::: cards
title: First
url: https://example.com/1
text: About the first

title: Second
text: About the second
:::

Then text.

::: ask
What next?
Option one
Option two
:::

Bye.
''',
};

void main() {
  setUp(() {
    MarkdownMessage.debugDisableIncremental = false;
    MarkdownMessage.clearCaches();
  });

  for (final MapEntry<String, String> f in _fixtures.entries) {
    testWidgets('stream equals whole render: ${f.key}', (tester) async {
      await _streamMarkdown(tester, f.value);
      await _streamMarkdown(tester, f.value, seed: 2, maxStep: 40);
    }, semanticsEnabled: false);
  }

  testWidgets('CRLF text equals whole render', (tester) async {
    await _streamMarkdown(
      tester,
      _fixtures['nested and loose lists']!.replaceAll('\n', '\r\n'),
    );
  }, semanticsEnabled: false);

  testWidgets('long answer equals whole render', (tester) async {
    await _streamMarkdown(
      tester,
      longAnswer(bytes: 9000),
      maxStep: 40,
      every: 7,
    );
  }, semanticsEnabled: false);

  testWidgets('random markdown soup equals whole render', (tester) async {
    const List<String> pieces = <String>[
      'Word ',
      '**bold ',
      '`code` ',
      '\n',
      '\n\n',
      '- item\n',
      '  - sub\n',
      '1. one\n',
      '> quote\n',
      '```\n',
      '```js\n',
      '~~~\n',
      '| a | b |\n|---|---|\n| 1 | 2 |\n',
      '::: steps\n',
      ':::\n',
      '> [!TIP]\n',
      '# Head\n',
      '<div>\n',
      '+41 61 317 40 00 ',
      '[x](https://x.y) ',
      '    indented\n',
      '***\n',
      'Text\n===\n',
      '<!--\n',
      '-->\n',
    ];
    final Random r = Random(228);
    for (int doc = 0; doc < 6; doc++) {
      final StringBuffer sb = StringBuffer();
      while (sb.length < 900) {
        sb.write(pieces[r.nextInt(pieces.length)]);
      }
      await _streamMarkdown(tester, sb.toString(), seed: doc, maxStep: 20);
    }
  }, semanticsEnabled: false);

  testWidgets('a text that shrinks or is replaced mid-stream', (tester) async {
    // A strip can take back the end of the shown text (a dangling `<`, a
    // half `<tool_call`); a new turn replaces it.
    final String a = _fixtures['nested and loose lists']!;
    final String b = _fixtures['answer blocks and alerts']!;
    final Random r = Random(9);
    final List<String> texts = <String>[];
    for (final String p in _prefixes(a, r, maxStep: 20)) {
      texts.add(p);
      if (r.nextInt(6) == 0) {
        texts.add(p.substring(0, max(0, p.length - 1 - r.nextInt(30))));
      }
    }
    texts.addAll(_prefixes(b, r, maxStep: 25));
    texts.add('');
    texts.addAll(_prefixes(a, r, maxStep: 40));
    await _streamMarkdown(tester, '', texts: texts);
  }, semanticsEnabled: false);

  testWidgets('the incremental path is really taken', (tester) async {
    MarkdownMessage.debugIncrementalUpdates = 0;
    await _streamMarkdown(tester, longAnswer(bytes: 3000), maxStep: 40);
    expect(MarkdownMessage.debugIncrementalUpdates, greaterThan(50));
  }, semanticsEnabled: false);

  group('MessageBubble', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    Future<void> streamBubble(
      WidgetTester tester,
      String raw, {
      int seed = 3,
      int maxStep = 30,
    }) async {
      final ValueNotifier<(String, bool)> live = ValueNotifier<(String, bool)>((
        '',
        true,
      ));
      final ValueNotifier<int> refGen = ValueNotifier<int>(0);
      Widget bubble((String, bool) v, Key key) => MessageBubble(
        key: key,
        message: v.$1,
        isUser: false,
        messageId: 'm',
        isStreamingMessage: v.$2,
        useSharedSelectionArea: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SelectionArea(
              child: SingleChildScrollView(
                child: Column(
                  children: <Widget>[
                    SizedBox(
                      width: 700,
                      child: ValueListenableBuilder<(String, bool)>(
                        valueListenable: live,
                        builder: (_, v, _) => bubble(v, _liveKey),
                      ),
                    ),
                    SizedBox(
                      width: 700,
                      child: ValueListenableBuilder<int>(
                        valueListenable: refGen,
                        builder: (_, int gen, _) =>
                            bubble(live.value, ValueKey<int>(gen)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final List<String> steps = _prefixes(raw, Random(seed), maxStep: maxStep);
      for (int i = 0; i <= steps.length; i++) {
        final bool done = i == steps.length;
        final String content = done ? raw : steps[i];
        // What the send logic hands the bubble (desktop_send_logic onUpdate).
        final String display = hasToolCallStartMarker(content)
            ? ''
            : stripToolCallBlocksForDisplay(content);
        live.value = (display, !done);
        refGen.value++;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        final String got = _dump(tester.renderObject(find.byKey(_liveKey)));
        final String want = _dump(
          tester.renderObject(find.byKey(ValueKey<int>(refGen.value))),
        );
        if (got != want) {
          fail(
            'Step $i differs.\n--- text ---\n$display\n--- incremental ---\n'
            '$got\n--- whole ---\n$want',
          );
        }
      }
      expect(tester.takeException(), isNull);
    }

    testWidgets('answer with chart, map and code', (tester) async {
      await streamBubble(tester, '''
Here is the data.

```dart
final List<int> xs = <int>[1, 2];
```

<chart>{"type":"bar","title":"Sales","labels":["a","b"],"datasets":[{"label":"x","data":[1,2]}]}</chart>

Text between **charts**.

<map>{"type":"markers","markers":[{"lat":54.3,"lon":10.1,"label":"Kiel"}]}</map>

- list after map
- second

Done +41 61 317 40 00.
''');
    }, semanticsEnabled: false);

    testWidgets('tool call arriving mid-stream', (tester) async {
      await streamBubble(tester, '''
Let me check that for you.

Some **prose** with List<int> in it.

<tool_call>{"name": "web_search", "arguments": {"query": "kiel weather"}}</tool_call>
''');
    }, semanticsEnabled: false);

    testWidgets('openui fence and half fence lines', (tester) async {
      await streamBubble(tester, '''
Intro text.

```js
const a = 1;
```

Pick one:

```openui-lang
root = Card([t])
t = TextContent("Inside the view")
```

Outro text.
''', maxStep: 6);
    }, semanticsEnabled: false);

    testWidgets('long answer', (tester) async {
      await streamBubble(tester, longAnswer(bytes: 6000), maxStep: 60);
    }, semanticsEnabled: false);
  });
}
