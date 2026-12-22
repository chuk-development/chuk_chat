// The copy-paste prompt and its answer parser, and the distil step
// (CHAT-267).
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/assistant/transfer/import_distiller.dart';
import 'package:chuk_chat/features/assistant/transfer/memory_prompt.dart';
import 'package:chuk_chat/features/assistant/transfer/transfer_models.dart';

void main() {
  group('prompt', () {
    test('names each assistant\'s own memory and the fixed format', () {
      expect(
        memoryDumpPrompt(AssistantSource.chatgpt),
        contains('saved memories'),
      );
      expect(memoryDumpPrompt(AssistantSource.gemini), contains('Saved info'));
      for (final AssistantSource s in AssistantSource.values) {
        final String p = memoryDumpPrompt(s);
        expect(p, contains('KIND | DATE | TEXT'));
        expect(p, contains('ONE code block'));
      }
    });
  });

  group('answer parser', () {
    test('reads the fixed format inside a code block', () {
      const String answer = '''Sure! Here is everything:

```
INSTRUCTION | | Always answer in German.
PROFILE | 2025-03-02 | The user lives in Kiel.
PREFERENCE | 2025/04/01 | The user likes hiking.
PROJECT | | The user builds a chat app called chuk.
FACT | 3.5.2024 | The user has two kids.
KIND | DATE | TEXT
```

That is the complete set.''';
      final PromptAnswerParse p = parsePromptAnswer(answer);
      expect(p.items.map((ImportItem i) => i.kind), <ImportItemKind>[
        ImportItemKind.instruction,
        ImportItemKind.profile,
        ImportItemKind.preference,
        ImportItemKind.project,
        ImportItemKind.fact,
      ]);
      expect(p.items[0].text, 'Always answer in German.');
      expect(p.items[0].date, isNull);
      expect(p.items[1].date, '2025-03-02');
      expect(p.items[2].date, '2025-04-01');
      expect(p.items[4].date, '2024-05-03');
      expect(
        p.items.every((ImportItem i) => i.origin == ImportOrigin.answer),
        isTrue,
      );
    });

    test('reads Anthropic\'s [date] - content format as facts', () {
      const String answer = '''```
[2025-01-10] - Prefers short answers
[unknown] - Works at a bakery
```''';
      final PromptAnswerParse p = parsePromptAnswer(answer);
      expect(p.items.map((ImportItem i) => i.text), <String>[
        'Prefers short answers',
        'Works at a bakery',
      ]);
      expect(p.items.first.date, '2025-01-10');
      expect(p.items.last.date, isNull);
    });

    test('reads tags, colons and bullets without a code block', () {
      const String answer = '''Here is what I know:
- [PROFILE] Name is Alex
- Instruction: Use metric units
* Likes jazz
1. Has a dog named Bo''';
      final PromptAnswerParse p = parsePromptAnswer(answer);
      expect(
        p.items.map((ImportItem i) => (i.kind, i.text)),
        <(ImportItemKind, String)>[
          (ImportItemKind.profile, 'Name is Alex'),
          (ImportItemKind.instruction, 'Use metric units'),
          (ImportItemKind.fact, 'Likes jazz'),
          (ImportItemKind.fact, 'Has a dog named Bo'),
        ],
      );
      expect(p.ignoredLines, 1); // the lead-in line
    });

    test('plain lines are taken when nothing else matches', () {
      final PromptAnswerParse p = parsePromptAnswer(
        'Here is what I remember:\nThe user is a nurse in Hamburg.\n'
        'The user prefers tea over coffee.\nThis is the complete set.',
      );
      expect(p.items.map((ImportItem i) => i.text), <String>[
        'The user is a nurse in Hamburg.',
        'The user prefers tea over coffee.',
      ]);
    });

    test('duplicates go, a markdown table row is read', () {
      final PromptAnswerParse p = parsePromptAnswer(
        '| KIND | DATE | TEXT |\n|---|---|---|\n'
        '| FACT | | The user likes tea. |\n| FACT | | the user likes TEA. |',
      );
      expect(p.items, hasLength(1));
      expect(p.items.single.text, 'The user likes tea.');
    });

    test('an empty answer gives nothing', () {
      expect(parsePromptAnswer('').items, isEmpty);
      expect(parsePromptAnswer('Sorry, I have no memory.').items, hasLength(1));
    });
  });

  group('distil', () {
    final List<UserLine> lines = <UserLine>[
      for (int i = 0; i < 30; i++)
        UserLine('message $i ${'x' * 90}', DateTime.utc(2025, 1, 1 + i % 28)),
    ];

    test('chunks stay under the cap and the chunk size', () {
      const DistillPlan plan = DistillPlan(maxChars: 1000, chunkChars: 400);
      final List<String> chunks = plan.chunks(lines);
      expect(chunks.length, greaterThan(1));
      expect(plan.sentChars(lines), lessThanOrEqualTo(1000));
      for (final String c in chunks) {
        expect(c.startsWith('['), isTrue); // JSON array: data, not prose
      }
    });

    test('a newest line over the cap is cut, not the end of it all', () {
      const DistillPlan plan = DistillPlan(maxChars: 1000, chunkChars: 400);
      final List<UserLine> long = <UserLine>[
        UserLine('a' * 5000, DateTime.utc(2025)),
        ...lines,
      ];
      expect(plan.sentChars(long), 1000);
      final List<String> chunks = plan.chunks(long);
      expect(chunks, hasLength(3));
      for (final String c in chunks) {
        expect(c.length, lessThanOrEqualTo(404));
      }
    });

    test('a later line that does not fit is skipped, shorter ones go', () {
      const DistillPlan plan = DistillPlan(maxChars: 100, chunkChars: 100);
      final String sent = plan.chunks(<UserLine>[
        const UserLine('the first line', null),
        UserLine('b' * 200, null),
        const UserLine('the last line', null),
      ]).single;
      expect(sent, contains('the first line'));
      expect(sent, contains('the last line'));
      expect(sent, isNot(contains('bbb')));
    });

    test('calls the model per chunk, merges and de-duplicates', () async {
      int calls = 0;
      final List<(int, int)> progress = <(int, int)>[];
      final List<ImportItem> items = await distillUserLines(
        lines,
        plan: const DistillPlan(maxChars: 1000, chunkChars: 400),
        onProgress: (int d, int t) => progress.add((d, t)),
        call: (String system, String user) async {
          calls++;
          expect(system, kDistillSystemPrompt);
          return calls == 1
              ? 'PROFILE | 2025-01-02 | The user lives in Kiel.\n'
                    'FACT | | The user likes tea.'
              : calls == 2
              ? 'FACT | | The user likes tea.'
              : 'NONE';
        },
      );
      expect(calls, greaterThanOrEqualTo(3));
      expect(items.map((ImportItem i) => i.text), <String>[
        'The user lives in Kiel.',
        'The user likes tea.',
      ]);
      expect(
        items.every((ImportItem i) => i.origin == ImportOrigin.distilled),
        isTrue,
      );
      expect(progress.last.$1, progress.last.$2);
    });

    test('stops when cancelled', () async {
      int calls = 0;
      bool stop = false;
      await distillUserLines(
        lines,
        plan: const DistillPlan(maxChars: 3000, chunkChars: 400),
        cancelled: () => stop,
        call: (String s, String u) async {
          calls++;
          stop = true;
          return 'NONE';
        },
      );
      expect(calls, 1);
    });
  });
}
