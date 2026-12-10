// A long, realistic assistant answer and the chunks a stream delivers it in.
// Shared by the streaming render benchmark (test/bench/) and the incremental
// render tests (CHAT-228).

import 'dart:math';

/// One section of a long answer: headings, prose with inline marks, a phone
/// number, nested lists, a table, a code block with generics (so the text has
/// `<` and the tool-call strip takes its full path), an alert, a `::: steps`
/// block and a block quote.
String _section(int n, Random r) {
  final String lang = n.isEven ? 'dart' : 'typescript';
  return '''
## ${n + 1}. Section about caching layer $n

The **cache** keeps each *parsed* block in memory, so a `rebuild` only touches
the tail. See [the docs](https://example.com/docs/$n) or call +41 61 317 40 ${10 + n}
if it breaks. Values like `List<int>` and a < b stay text. ${'Lorem ipsum dolor sit amet, consectetur adipiscing elit. ' * (2 + r.nextInt(3))}

- First point with `inline code` and **bold**
- Second point
  - nested point one
  - nested point two
- Third point, a longer one that wraps over the edge of the bubble on a phone

1. Open the file
2. Change the value
3. Save

| Name | Value | Note |
|---|---:|---|
| alpha | ${r.nextInt(999)} | first row |
| beta | ${r.nextInt(999)} | second row |
| gamma | ${r.nextInt(999)} | third row |

```$lang
class Store$n<T> {
  final Map<String, List<T>> _items = <String, List<T>>{};

  void add(String key, T value) {
    _items.putIfAbsent(key, () => <T>[]).add(value);
  }

  int get count => _items.values.fold<int>(0, (a, b) => a + b.length);
}
```

> [!NOTE]
> The store is not thread safe. Section $n.

::: steps
1. Create the store
2. Add a value
3. Read the count
:::

> A plain quote with *emphasis* for section $n.

''';
}

/// About [bytes] characters of answer markdown, the same for a seed.
String longAnswer({int bytes = 32 * 1024, int seed = 228}) {
  final Random r = Random(seed);
  final StringBuffer sb = StringBuffer('# Caching guide\n\nShort intro.\n\n');
  int n = 0;
  while (sb.length < bytes) {
    sb.write(_section(n++, r));
  }
  return sb.toString();
}

/// The prefixes a stream shows: each update appends 8 to 40 characters,
/// about what one 33 ms UI flush carries at 60 tokens/s.
List<String> streamPrefixes(String text, {int seed = 7}) {
  final Random r = Random(seed);
  final List<String> out = <String>[];
  int end = 0;
  while (end < text.length) {
    end = min(text.length, end + 8 + r.nextInt(33));
    out.add(text.substring(0, end));
  }
  return out;
}
