import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:chuk_chat/features/chat/streaming/stream_error_notice.dart';

void main() {
  group('userFacingStreamError', () {
    test(
      'keeps a curated Agents transport message instead of the generic one',
      () {
        // The host's own run error is what the reader needs to see; the
        // generic "broke off" sentence used to replace it (streamFailure).
        expect(
          userFacingStreamError(
            'Your credits are used up on this host.',
            code: 'stream_failure',
            messageIsUserFacing: true,
          ),
          'Your credits are used up on this host.',
        );
        // A curated connection notice stays too, not the generic sentence.
        const String notice = 'The question is queued and sends itself later.';
        expect(
          userFacingStreamError(
            notice,
            code: 'connection_lost',
            messageIsUserFacing: true,
          ),
          notice,
        );
      },
    );

    test('strips an Error: prefix from a curated message', () {
      expect(
        userFacingStreamError(
          'Error: The host is offline.',
          code: 'stream_failure',
          messageIsUserFacing: true,
        ),
        'The host is offline.',
      );
    });

    test(
      'falls back to the generic sentence when the curated message is empty',
      () {
        expect(
          userFacingStreamError(
            '',
            code: 'stream_failure',
            messageIsUserFacing: true,
          ),
          'The answer broke off before it finished. Tap Retry to ask again.',
        );
      },
    );

    test('raw client-loop failures still get the generic sentence', () {
      expect(
        userFacingStreamError(
          'Error: Bad state: Stream is closed',
          code: 'stream_failure',
        ),
        'The answer broke off before it finished. Tap Retry to ask again.',
      );
    });
  });

  group('stripStreamErrorNotice', () {
    test('drops the connection notice on its own', () {
      expect(stripStreamErrorNotice(kConnectionErrorNotice), '');
    });

    test('drops the notice glued in front of a real answer', () {
      const String body =
          '$kConnectionErrorNotice**Step 5 Preview:**\n\n- 600B';
      expect(stripStreamErrorNotice(body), '**Step 5 Preview:**\n\n- 600B');
    });

    test('drops the notice twice over, as a second failure leaves it', () {
      const String body =
          '$kConnectionErrorNotice\n\n$kConnectionErrorNotice\n\nreal answer';
      expect(stripStreamErrorNotice(body), 'real answer');
    });

    test('drops the notice in the wrapped form desktop stores', () {
      expect(stripStreamErrorNotice('Error: $kConnectionErrorNotice'), '');
      expect(
        stripStreamErrorNotice(
          'half an answer\n\nError: $kConnectionErrorNotice',
        ),
        'half an answer',
      );
    });

    test('keeps an answer that only talks about an error', () {
      const String body = 'The server returned an error and that is fine.';
      expect(stripStreamErrorNotice(body), body);
    });

    test('leaves a generic Error: line alone', () {
      // An answer may legitimately end on one, and rewriting it would change
      // what the model said.
      const String body = 'half an answer\n\nError: invalid syntax';
      expect(stripStreamErrorNotice(body), body);
    });
  });

  group('stripStreamErrorNoticeFromBlocksJson', () {
    test('removes a text block that only held the notice', () {
      final String blocks = jsonEncode(<Map<String, dynamic>>[
        {'type': 'text', 'text': kConnectionErrorNotice},
        {'type': 'reasoning', 'text': 'thinking'},
        {'type': 'text', 'text': 'the answer'},
      ]);
      final String? out = stripStreamErrorNoticeFromBlocksJson(blocks);
      final List<dynamic> decoded = jsonDecode(out!) as List<dynamic>;
      expect(decoded.length, 2);
      expect((decoded.first as Map)['type'], 'reasoning');
      expect((decoded.last as Map)['text'], 'the answer');
    });

    test('returns null when nothing survives', () {
      final String blocks = jsonEncode(<Map<String, dynamic>>[
        {'type': 'text', 'text': kConnectionErrorNotice},
      ]);
      expect(stripStreamErrorNoticeFromBlocksJson(blocks), isNull);
    });

    test('leaves other payloads alone', () {
      expect(stripStreamErrorNoticeFromBlocksJson(null), isNull);
      expect(stripStreamErrorNoticeFromBlocksJson('not json'), 'not json');
    });
  });

  group('withoutTurnNote', () {
    const String note =
        'This model is unavailable right now because of an upstream problem.';

    test('a retry keeps the note once, not once per failure', () {
      const String stored = 'Looking it up.\n\n$note\n\n$note';
      expect(withoutTurnNote(stored, note), 'Looking it up.');
      expect(withoutTurnNote(note, note), isEmpty);
    });

    test('other text stays as written', () {
      const String text = 'First.\n\nSecond.';
      expect(withoutTurnNote(text, note), text);
      expect(withoutTurnNote(text, ''), text);
    });
  });
}
