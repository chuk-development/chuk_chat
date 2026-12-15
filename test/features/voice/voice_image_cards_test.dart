import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/core/network/api_config_base.dart' show getApiBaseUrl;
import 'package:chuk_chat/features/voice/voice_call_models.dart';
import 'package:chuk_chat/features/voice/voice_image_cards.dart';

void main() {
  test('resolveVoiceImageUrl keeps http(s) and drops other schemes', () {
    expect(
      resolveVoiceImageUrl('https://cdn.example/a.png'),
      'https://cdn.example/a.png',
    );
    expect(resolveVoiceImageUrl('http://cdn.example/a.png'), isNotNull);
    expect(resolveVoiceImageUrl('data:image/png;base64,xx'), isNull);
    expect(resolveVoiceImageUrl(''), isNull);
    expect(resolveVoiceImageUrl(null), isNull);
  });

  test('resolveVoiceImageUrl prefixes a relative API path', () {
    final String? url = resolveVoiceImageUrl(
      '/v1/ai/image/file/UXC0ebVtrwOHaho7xlV5H433jcJeY-sSbSoSWqqsnY4',
    );
    expect(url, isNotNull);
    expect(url, startsWith(getApiBaseUrl()));
    expect(
      url,
      contains('/v1/ai/image/file/UXC0ebVtrwOHaho7xlV5H433jcJeY-sSbSoSWqqsnY4'),
    );
  });

  test('IMAGE tool result becomes a finished image card', () {
    final String toolCalls = jsonEncode(<Map<String, Object>>[
      <String, Object>{
        'id': 'call-1',
        'name': 'generate_image',
        'status': 'completed',
        'arguments': <String, String>{'prompt': 'a cat', 'model': 'flux'},
        'result':
            'IMAGE:${jsonEncode(<String, String>{'url': '/v1/ai/image/file/cat'})}',
      },
    ]);
    final cards = voiceCardsFromChatMessage(<String, String>{
      'text': 'Hier ist deine Katze.',
      'toolCalls': toolCalls,
    });
    expect(cards, hasLength(1));
    expect(cards.single.kind, 'image');
    expect(cards.single.id, 'call-1');
    expect(cards.single.text('url'), contains('/v1/ai/image/file/cat'));
    expect(cards.single.data['generating'], isNot(true));
  });

  test('a running generate_image is the loading card', () {
    final String toolCalls = jsonEncode(<Map<String, Object>>[
      <String, Object>{
        'id': 'pending-1',
        'name': 'generate_image',
        'status': 'running',
        'arguments': <String, String>{'prompt': 'a cat'},
      },
    ]);
    final cards = voiceCardsFromToolCallsJson(toolCalls);
    expect(cards, hasLength(1));
    expect(cards.single.data['generating'], true);
    expect(cards.single.text('url'), isNull);
  });

  test('an <image> block in the answer becomes a card', () {
    const String text =
        'Hab dir das Porträt geöffnet.\n'
        '<image>\n'
        '{"url":"https://upload.wikimedia.org/mozart.jpg","caption":"Mozart","source":"Barbara Krafft"}\n'
        '</image>';
    final cards = voiceCardsFromImageBlocks(text);
    expect(cards, hasLength(1));
    expect(cards.single.text('url'), 'https://upload.wikimedia.org/mozart.jpg');
    expect(cards.single.title, 'Mozart');
    expect(cards.single.source, 'Barbara Krafft');
  });

  test('imageUrlFromToolResult ignores a non-image result', () {
    expect(imageUrlFromToolResult('ok'), isNull);
    expect(imageUrlFromToolResult('IMAGE:not-json'), isNull);
  });

  group('files a task sent (sandboxArtifact)', () {
    String blocks(List<SandboxArtifactPayload> files) => jsonEncode(<Object>[
      <String, Object>{'type': 'text', 'text': 'Here.'},
      for (final SandboxArtifactPayload f in files)
        ContentBlock.sandboxArtifact(f).toJson(),
    ]);

    test('a host PNG is an image card, a zip a file card', () {
      final cards = voiceCardsFromChatMessage(<String, String>{
        'text': 'Here.',
        'contentBlocks': blocks(const <SandboxArtifactPayload>[
          SandboxArtifactPayload(
            storagePath: '/blobs/hall.enc',
            filename: 'hall.png',
            mime: 'image/png',
            sizeBytes: 5000,
          ),
          SandboxArtifactPayload(
            storagePath: '/blobs/all.enc',
            filename: 'hall.zip',
            mime: 'application/zip',
            sizeBytes: 9000,
          ),
        ]),
      });
      expect(cards.map((c) => c.kind), <String>['image', 'file']);
      expect(cards.first.text(kVoiceCardStoragePath), '/blobs/hall.enc');
      expect(cards.first.title, 'hall.png');
      expect(voiceCardHasPicture(cards.first), isTrue);
      expect(voiceCardHasPicture(cards.last), isFalse);
      expect(cards.last.data['sizeBytes'], 9000);
    });

    test('an SVG stays a file, and a block without bytes is skipped', () {
      final cards = voiceCardsFromArtifacts(const <SandboxArtifactPayload>[
        SandboxArtifactPayload(
          storagePath: 'a',
          filename: 'plan.svg',
          mime: 'image/svg+xml',
          sizeBytes: 1,
        ),
        SandboxArtifactPayload(
          storagePath: '',
          filename: 'lost.png',
          mime: 'image/png',
          sizeBytes: 1,
        ),
        SandboxArtifactPayload(
          storagePath: 'a',
          filename: 'plan.svg',
          mime: 'image/svg+xml',
          sizeBytes: 1,
        ),
      ]);
      expect(cards, hasLength(1));
      expect(cards.single.kind, kVoiceFileCardKind);
    });

    test('broken contentBlocks JSON gives no cards', () {
      expect(voiceCardsFromContentBlocksJson('not json'), isEmpty);
      expect(voiceCardsFromContentBlocksJson('{"a":1}'), isEmpty);
      expect(voiceCardsFromContentBlocksJson(null), isEmpty);
    });

    test('voiceShownLines names pictures and files, not other cards', () {
      final at = DateTime.utc(2026);
      final lines = voiceShownLines(<VoiceCard>[
        ...voiceCardsFromArtifacts(const <SandboxArtifactPayload>[
          SandboxArtifactPayload(
            storagePath: 'p',
            filename: 'hall.png',
            mime: 'image/png',
            sizeBytes: 10,
          ),
          SandboxArtifactPayload(
            storagePath: 'z',
            filename: 'hall.zip',
            mime: 'application/zip',
            sizeBytes: 20,
          ),
        ], at: at),
        VoiceCard(id: 'w', kind: 'weather', title: 'Kiel', at: at),
        VoiceCard(
          id: 'g',
          kind: 'image',
          title: 'Generating image',
          at: at,
          data: const <String, dynamic>{'generating': true},
        ),
      ]);
      expect(lines, <String>[
        'SHOWN:{"kind":"image","name":"hall.png","size":10}',
        'SHOWN:{"kind":"file","name":"hall.zip","size":20}',
      ]);
    });
  });
}
