// Parsers of the official exports (CHAT-267). Fixtures are written from the
// documented shapes in docs/agents/IMPORT_FROM_OTHER_ASSISTANTS.md.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/services/assistant_transfer/export_parsers.dart';
import 'package:chuk_chat/services/assistant_transfer/json_array_stream.dart';
import 'package:chuk_chat/services/assistant_transfer/transfer_models.dart';

/// A ChatGPT conversation with an edited turn: the old branch (`n2old`) must
/// not show; `current_node` points at the new branch. Plus hidden system
/// and tool rows, a multimodal part and the custom instructions.
Map<String, dynamic> chatGptConversation() => <String, dynamic>{
  'id': 'c1',
  'conversation_id': 'c1',
  'title': 'Trip planning',
  'create_time': 1748818512.68,
  'update_time': 1748818600.0,
  'current_node': 'n4',
  'mapping': <String, dynamic>{
    'client-created-root': <String, dynamic>{
      'id': 'client-created-root',
      'message': null,
      'parent': null,
      'children': <String>['n0'],
    },
    'n0': <String, dynamic>{
      'id': 'n0',
      'parent': 'client-created-root',
      'children': <String>['n1'],
      'message': <String, dynamic>{
        'id': 'n0',
        'author': <String, dynamic>{'role': 'user'},
        'create_time': 1748818500.0,
        'content': <String, dynamic>{
          'content_type': 'user_editable_context',
          'user_profile':
              'The user provided the following information about themselves. '
              'This user profile is shown to you in all conversations they have '
              '-- this means it is not relevant to 99% of requests.\n'
              'I live in Kiel and work as a developer.',
          'user_instructions':
              'The user provided the additional info about how they would like '
              'you to respond:\nAnswer briefly, in German.',
        },
        'metadata': <String, dynamic>{
          'is_visually_hidden_from_conversation': true,
        },
      },
    },
    'n1': <String, dynamic>{
      'id': 'n1',
      'parent': 'n0',
      'children': <String>['n2old', 'n2'],
      'message': <String, dynamic>{
        'id': 'n1',
        'author': <String, dynamic>{'role': 'system'},
        'content': <String, dynamic>{
          'content_type': 'text',
          'parts': <String>[''],
        },
        'weight': 0.0,
      },
    },
    'n2old': <String, dynamic>{
      'id': 'n2old',
      'parent': 'n1',
      'children': <String>[],
      'message': <String, dynamic>{
        'id': 'n2old',
        'author': <String, dynamic>{'role': 'user'},
        'create_time': 1748818512.0,
        'content': <String, dynamic>{
          'content_type': 'text',
          'parts': <String>['Plan a trip to Rome'],
        },
        'weight': 1.0,
      },
    },
    'n2': <String, dynamic>{
      'id': 'n2',
      'parent': 'n1',
      'children': <String>['n3'],
      'message': <String, dynamic>{
        'id': 'n2',
        'author': <String, dynamic>{'role': 'user'},
        'create_time': 1748818520.0,
        'content': <String, dynamic>{
          'content_type': 'multimodal_text',
          'parts': <Object>[
            <String, dynamic>{
              'content_type': 'image_asset_pointer',
              'asset_pointer': 'file-service://file-abc',
            },
            'Plan a trip to Lisbon with my two kids',
          ],
        },
        'weight': 1.0,
        'recipient': 'all',
      },
    },
    'n3': <String, dynamic>{
      'id': 'n3',
      'parent': 'n2',
      'children': <String>['n4'],
      'message': <String, dynamic>{
        'id': 'n3',
        'author': <String, dynamic>{'role': 'assistant'},
        'content': <String, dynamic>{
          'content_type': 'code',
          'language': 'unknown',
          'text': 'search("lisbon")',
        },
        'recipient': 'browser',
      },
    },
    'n4': <String, dynamic>{
      'id': 'n4',
      'parent': 'n3',
      'children': <String>[],
      'message': <String, dynamic>{
        'id': 'n4',
        'author': <String, dynamic>{'role': 'assistant'},
        'create_time': 1748818530.0,
        'content': <String, dynamic>{
          'content_type': 'text',
          'parts': <String>['Here is a plan for Lisbon.'],
        },
        'weight': 1.0,
        'recipient': 'all',
        'metadata': <String, dynamic>{'model_slug': 'gpt-4o'},
      },
    },
  },
};

void main() {
  group('ChatGPT', () {
    test('keeps only the current branch and the visible turns', () {
      final List<ChatGptContext> contexts = <ChatGptContext>[];
      final ImportedConversation c = parseChatGptConversation(
        chatGptConversation(),
        onContext: contexts.add,
      )!;
      expect(c.title, 'Trip planning');
      expect(c.id, 'c1');
      expect(c.created!.isUtc, isTrue);
      expect(c.messages.map((ImportedMessage m) => m.text).toList(), <String>[
        'Plan a trip to Lisbon with my two kids',
        'Here is a plan for Lisbon.',
      ]);
      expect(c.messages.first.fromUser, isTrue);
      expect(c.messages.last.fromUser, isFalse);
    });

    test('reads the custom instructions without the fixed preamble', () {
      final List<ChatGptContext> contexts = <ChatGptContext>[];
      parseChatGptConversation(chatGptConversation(), onContext: contexts.add);
      expect(contexts, hasLength(1));
      expect(
        contexts.single.profile,
        'I live in Kiel and work as a developer.',
      );
      expect(contexts.single.instructions, 'Answer briefly, in German.');
    });

    test('falls back to the newest leaf without current_node', () {
      final Map<String, dynamic> conv = chatGptConversation()
        ..remove('current_node');
      final ImportedConversation c = parseChatGptConversation(conv)!;
      expect(c.messages.last.text, 'Here is a plan for Lisbon.');
    });

    test('accumulator keeps the custom instructions and the user lines', () {
      final ExportAccumulator acc = ExportAccumulator(
        source: AssistantSource.chatgpt,
      );
      acc.addConversation(
        parseChatGptConversation(
          chatGptConversation(),
          onContext: acc.addContext,
        )!,
      );
      final ParsedExport p = acc.finish();
      expect(p.conversationCount, 1);
      expect(p.profile, contains('Kiel'));
      expect(p.instructions, contains('German'));
      expect(p.userLines.single.text, contains('Lisbon'));
      expect(p.archive, isEmpty);
    });
  });

  group('Claude', () {
    Map<String, dynamic> conv() => <String, dynamic>{
      'uuid': 'u1',
      'name': 'Hello',
      'created_at': '2026-01-15T10:30:00.000Z',
      'updated_at': '2026-01-15T10:31:00.000Z',
      'account': <String, dynamic>{'uuid': 'a1'},
      'chat_messages': <Map<String, dynamic>>[
        <String, dynamic>{
          'uuid': 'm1',
          'text': 'I am a vegetarian, suggest dinner',
          'sender': 'human',
          'created_at': '2026-01-15T10:30:00.000Z',
          'content': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'text',
              'text': 'I am a vegetarian, suggest dinner',
            },
          ],
        },
        <String, dynamic>{
          'uuid': 'm2',
          'text': '',
          'sender': 'assistant',
          'created_at': '2026-01-15T10:30:05.000Z',
          'content': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'thinking', 'thinking': 'secret plan'},
            <String, dynamic>{
              'type': 'tool_use',
              'id': 't1',
              'name': 'search',
              'input': <String, dynamic>{},
            },
            <String, dynamic>{'type': 'text', 'text': 'Try a risotto.'},
          ],
        },
        <String, dynamic>{
          'uuid': 'm3',
          'text': '',
          'sender': 'human',
          'content': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'tool_result',
              'name': 'search',
              'content': <Object>[],
            },
          ],
        },
      ],
    };

    test('drops thinking, tools and tool-result-only turns', () {
      final ImportedConversation c = parseClaudeConversation(conv())!;
      expect(c.title, 'Hello');
      expect(c.messages, hasLength(2));
      expect(c.messages[0].fromUser, isTrue);
      expect(c.messages[1].text, 'Try a risotto.');
      expect(c.messages[1].text, isNot(contains('secret')));
    });

    test('memories.json text is split into entries', () {
      final List<ImportItem> items = parseClaudeMemories(<String, dynamic>{
        'conversations_memory':
            '## Work\n- The user is a developer.\n- The user lives in Kiel.',
        'project_memories': <String, dynamic>{'p1': 'Builds a chat app.'},
        'uuid': 'should-not-appear',
        'created_at': '2026-01-01',
      });
      expect(items.map((ImportItem i) => i.text), <String>[
        'The user is a developer.',
        'The user lives in Kiel.',
        'Builds a chat app.',
      ]);
      expect(
        items.every((ImportItem i) => i.origin == ImportOrigin.exportMemory),
        isTrue,
      );
    });

    test('memory files with a profile path become profile items', () {
      final List<ImportItem> items = parseClaudeMemories(<Object>[
        <String, dynamic>{
          'path': '/profile.md',
          'content': '- Name: Alex\n- Speaks German',
        },
      ]);
      expect(items.map((ImportItem i) => i.kind).toSet(), <ImportItemKind>{
        ImportItemKind.profile,
      });
    });

    test('projects.json instructions become project items', () {
      final List<ImportItem> items = parseClaudeProjects(<Object>[
        <String, dynamic>{
          'uuid': 'p',
          'name': 'Thesis',
          'prompt_template': 'Help me write my thesis on solar power.',
          'docs': <Object>[],
        },
        <String, dynamic>{'name': 'Empty', 'prompt_template': ''},
      ]);
      expect(items.single.kind, ImportItemKind.project);
      expect(items.single.text, contains('Thesis'));
    });
  });

  group('Grok', () {
    test('reads MongoDB dates and all sender spellings', () {
      final ImportedConversation c = parseGrokConversation(<String, dynamic>{
        'conversation': <String, dynamic>{
          'id': 'g1',
          'title': 'Sample Chat',
          'create_time': <String, dynamic>{
            r'$date': <String, dynamic>{r'$numberLong': '1712000000000'},
          },
        },
        'responses': <Object>[
          <String, dynamic>{
            'response': <String, dynamic>{
              'sender': 'ASSISTANT',
              'message': 'Hi!',
              'create_time': <String, dynamic>{
                r'$date': <String, dynamic>{r'$numberLong': '1712000010000'},
              },
            },
          },
          <String, dynamic>{
            'response': <String, dynamic>{
              'sender': 'human',
              'message': 'Hello',
              'create_time': <String, dynamic>{
                r'$date': '2024-04-01T19:33:21.000Z',
              },
            },
          },
          <String, dynamic>{
            'response': <String, dynamic>{'sender': 'grok', 'message': 'Again'},
          },
        ],
      })!;
      expect(c.title, 'Sample Chat');
      expect(c.created, DateTime.utc(2024, 4, 1, 19, 33, 20));
      expect(c.messages.first.text, 'Hello');
      expect(c.messages.first.fromUser, isTrue);
      expect(
        c.messages.where((ImportedMessage m) => !m.fromUser),
        hasLength(2),
      );
    });
  });

  group('Gemini', () {
    test('strips the localized prefix and the HTML', () {
      final t = parseGeminiActivity(<String, dynamic>{
        'header': 'Gemini Apps',
        'title': 'Eingegebener Prompt: Wie heiße ich?',
        'time': '2025-06-07T14:52:31.927Z',
        'products': <String>['Gemini Apps'],
        'safeHtmlItem': <Object>[
          <String, dynamic>{
            'html': '<p>Short answer: reliability &amp; order</p><ul><li>one</li></ul>',
          },
        ],
      })!;
      expect(t.prompt.text, 'Wie heiße ich?');
      expect(t.answer!.text, contains('reliability & order'));
      expect(t.answer!.text, contains('- one'));
    });

    test('a non-prompt entry is skipped', () {
      expect(
        parseGeminiActivity(<String, dynamic>{
          'header': 'Gemini Apps',
          'title': 'Used Gemini Apps',
          'time': '2025-06-07T14:52:31.927Z',
        }),
        isNull,
      );
    });

    test('turns are grouped into chats by time gaps', () {
      final ExportAccumulator acc = ExportAccumulator(
        source: AssistantSource.gemini,
        includeArchive: true,
        now: DateTime.utc(2026, 12, 11),
      );
      for (final String time in <String>[
        '2025-06-07T10:00:00Z',
        '2025-06-07T10:05:00Z',
        '2025-06-08T09:00:00Z',
      ]) {
        acc.addGeminiTurn(
          parseGeminiActivity(<String, dynamic>{
            'header': 'Gemini Apps',
            'title': 'Prompted question at $time',
            'time': time,
          })!,
        );
      }
      final ParsedExport p = acc.finish();
      expect(p.conversationCount, 2);
      expect(p.archive, hasLength(2));
      expect(p.archive.first.markdown, contains('Imported from Gemini'));
      expect(p.userLines, hasLength(3));
    });

    test('chats are counted without the archive too', () {
      final ExportAccumulator acc = ExportAccumulator(
        source: AssistantSource.gemini,
      );
      for (final String time in <String>[
        '2025-06-07T10:00:00Z',
        '2025-06-09T10:05:00Z',
      ]) {
        acc.addGeminiTurn(
          parseGeminiActivity(<String, dynamic>{
            'header': 'Gemini Apps',
            'title': 'Prompted hello $time',
            'time': time,
          })!,
        );
      }
      expect(acc.finish().conversationCount, 2);
    });
  });

  group('DeepSeek', () {
    test('keeps REQUEST and RESPONSE fragments', () {
      final ImportedConversation c = parseDeepSeekConversation(
        <String, dynamic>{
          'id': 'd1',
          'title': 'Rust',
          'inserted_at': '2025-03-01T10:00:00Z',
          'mapping': <String, dynamic>{
            'root': <String, dynamic>{
              'id': 'root',
              'parent': null,
              'children': <String>['1'],
              'message': null,
            },
            '1': <String, dynamic>{
              'id': '1',
              'parent': 'root',
              'children': <String>[],
              'message': <String, dynamic>{
                'inserted_at': '2025-03-01T10:00:01Z',
                'fragments': <Object>[
                  <String, dynamic>{
                    'type': 'REQUEST',
                    'content': 'I code in Rust',
                  },
                  <String, dynamic>{'type': 'THINK', 'content': 'hmm'},
                  <String, dynamic>{'type': 'RESPONSE', 'content': 'Nice.'},
                ],
              },
            },
          },
        },
      )!;
      expect(c.messages.map((ImportedMessage m) => m.text), <String>[
        'I code in Rust',
        'Nice.',
      ]);
    });
  });

  test('detection picks the parser from the element shape', () {
    expect(detectElementSource(chatGptConversation()), AssistantSource.chatgpt);
    expect(
      detectElementSource(<String, dynamic>{'chat_messages': <Object>[]}),
      AssistantSource.claude,
    );
    expect(
      detectElementSource(<String, dynamic>{
        'conversation': <String, dynamic>{},
        'responses': <Object>[],
      }),
      AssistantSource.grok,
    );
    expect(
      detectElementSource(<String, dynamic>{
        'header': 'Gemini Apps',
        'title': 'Prompted x',
        'time': '2025-01-01T00:00:00Z',
      }),
      AssistantSource.gemini,
    );
    expect(detectElementSource('x'), isNull);
  });

  test('parseExportTime reads every shape', () {
    expect(parseExportTime(1748818512.5)!.year, 2025);
    expect(parseExportTime(1712000000000)!.year, 2024);
    expect(parseExportTime('2026-01-15T10:30:00.000Z')!.month, 1);
    expect(
      parseExportTime(<String, dynamic>{
        r'$date': <String, dynamic>{r'$numberLong': '1712000000000'},
      }),
      DateTime.utc(2024, 4, 1, 19, 33, 20),
    );
    expect(parseExportTime(null), isNull);
    expect(parseExportTime('not a date'), isNull);
  });

  test('user lines are capped, newest first, long ones cut', () {
    final ExportAccumulator acc = ExportAccumulator(
      source: AssistantSource.claude,
      caps: const ImportCaps(maxUserChars: 50, maxUserLineChars: 20),
    );
    for (int i = 0; i < 10; i++) {
      acc.addConversation(
        ImportedConversation(
          id: 'c$i',
          title: 't',
          messages: <ImportedMessage>[
            ImportedMessage(
              fromUser: true,
              text: 'message number $i and a lot of extra text',
              at: DateTime.utc(2025, 1, 1 + i),
            ),
          ],
        ),
      );
    }
    final ParsedExport p = acc.finish();
    expect(p.userChars, lessThanOrEqualTo(50));
    expect(p.userLines.first.text, startsWith('message number 9'));
    expect(p.userLines.first.text.length, 21); // 20 + the ellipsis
  });

  group('JSON array stream', () {
    final String array = jsonEncode(<Object>[
      <String, dynamic>{
        'a': '[not] {an} "end"',
        'b': <int>[1, 2],
      },
      42,
      <String, dynamic>{'c': r'back\slash \" quote'},
      <Object>['nested', <String, dynamic>{}],
    ]);

    Future<List<Object?>> run(String text, int chunk, {String? key}) async {
      final List<String> parts = <String>[
        for (int i = 0; i < text.length; i += chunk)
          text.substring(i, i + chunk > text.length ? text.length : i + chunk),
      ];
      return jsonArrayElements(
        Stream<String>.fromIterable(parts),
        arrayKey: key,
      ).toList();
    }

    test('splits a top-level array at any chunk size', () async {
      for (final int size in <int>[1, 2, 3, 7, 1000]) {
        final List<Object?> out = await run(array, size);
        expect(out, hasLength(3), reason: 'chunk $size');
        expect((out[0]! as Map)['a'], '[not] {an} "end"');
        expect((out[1]! as Map)['c'], r'back\slash \" quote');
        expect(out[2], <Object>['nested', <String, dynamic>{}]);
      }
    });

    test('reads the array under a key of a top object', () async {
      final String text = jsonEncode(<String, dynamic>{
        'meta': <String, dynamic>{
          'conversations': <int>[9],
        },
        'other': <Object>[
          <String, dynamic>{'x': 1},
        ],
        'conversations': <Object>[
          <String, dynamic>{'id': 1},
          <String, dynamic>{'id': 2},
        ],
      });
      for (final int size in <int>[1, 5, 4096]) {
        final List<Object?> out = await run(text, size, key: 'conversations');
        expect(out.map((Object? o) => (o! as Map)['id']), <int>[1, 2]);
      }
    });

    test('an oversized element is skipped, the rest still read', () async {
      final JsonArrayStats stats = JsonArrayStats();
      final List<Object?> out = await jsonArrayElements(
        Stream<String>.value(
          jsonEncode(<Object>[
            <String, dynamic>{'big': 'x' * 200},
            <String, dynamic>{'small': 1},
          ]),
        ),
        stats: stats,
        maxElementChars: 100,
      ).toList();
      expect(out, <Object>[
        <String, dynamic>{'small': 1},
      ]);
      expect(stats.skipped, 1);
    });

    test('bytes with a BOM decode', () async {
      final List<int> bytes = <int>[
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode('[{"ü":"ö"}]'),
      ];
      final List<Object?> out = await jsonArrayElementsFromBytes(
        Stream<List<int>>.fromIterable(<List<int>>[
          bytes.sublist(0, 2),
          bytes.sublist(2),
        ]),
      ).toList();
      expect(out, <Object>[
        <String, dynamic>{'ü': 'ö'},
      ]);
    });
  });
}
