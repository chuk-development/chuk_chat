// Reading real export files (ZIP or bare JSON) from disk, the Sidekick export
// round trip, and the relay frames (CHAT-267).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/services/assistant_transfer/export_reader_io.dart';
import 'package:chuk_chat/services/assistant_transfer/sidekick_export_format.dart';
import 'package:chuk_chat/services/assistant_transfer/sidekick_memory_transfer.dart';
import 'package:chuk_chat/services/assistant_transfer/transfer_models.dart';

import 'export_parsers_test.dart' show chatGptConversation;

late Directory _dir;

String _write(String name, List<int> bytes) {
  final File f = File('${_dir.path}/$name')..writeAsBytesSync(bytes);
  return f.path;
}

List<int> _zip(Map<String, Object> files, {bool store = false}) {
  final Archive a = Archive();
  files.forEach((String name, Object content) {
    final List<int> bytes = content is String
        ? utf8.encode(content)
        : utf8.encode(jsonEncode(content));
    final ArchiveFile f = ArchiveFile.bytes(name, bytes);
    if (store) f.compression = CompressionType.none;
    a.addFile(f);
  });
  return ZipEncoder().encodeBytes(a);
}

Map<String, dynamic> _claudeConv(String id, String text) => <String, dynamic>{
  'uuid': id,
  'name': 'Chat $id',
  'created_at': '2026-01-15T10:30:00.000Z',
  'chat_messages': <Object>[
    <String, dynamic>{
      'uuid': '$id-1',
      'text': text,
      'sender': 'human',
      'created_at': '2026-01-15T10:30:00.000Z',
      'content': <Object>[
        <String, dynamic>{'type': 'text', 'text': text},
      ],
    },
    <String, dynamic>{
      'uuid': '$id-2',
      'text': 'ok',
      'sender': 'assistant',
      'content': <Object>[
        <String, dynamic>{'type': 'text', 'text': 'ok'},
      ],
    },
  ],
};

void main() {
  setUpAll(() {
    // Inside the build folder of the repo, not the system temp folder.
    _dir = Directory(
      'build/test_tmp/chat267_${DateTime.now().microsecondsSinceEpoch}',
    )..createSync(recursive: true);
  });
  tearDownAll(() {
    if (_dir.existsSync()) _dir.deleteSync(recursive: true);
  });

  test('ChatGPT ZIP with split conversation files', () async {
    final Map<String, dynamic> second = chatGptConversation()
      ..['id'] = 'c2'
      ..['conversation_id'] = 'c2'
      ..['title'] = 'Second';
    final String path = _write(
      'chatgpt.zip',
      _zip(<String, Object>{
        'conversations-000.json': <Object>[chatGptConversation()],
        'conversations-001.json': <Object>[second],
        'user.json': <String, dynamic>{'id': 'user-x'},
        'chat.html': '<html></html>',
      }),
    );
    final ParsedExport p = await parseExportFile(path, includeArchive: true);
    expect(p.source, AssistantSource.chatgpt);
    expect(p.conversationCount, 2);
    expect(p.profile, contains('Kiel'));
    expect(p.instructions, contains('German'));
    expect(p.archive.map((ArchivedChat c) => c.title), <String>[
      'Trip planning',
      'Second',
    ]);
    expect(p.archive.first.markdown, contains('Imported from ChatGPT'));
    // The same message twice is one user line.
    expect(p.userLines, hasLength(1));
  });

  test(
    'Claude ZIP (stored, not deflated) with memories and projects',
    () async {
      final String path = _write(
        'claude.zip',
        _zip(<String, Object>{
          'conversations.json': <Object>[
            _claudeConv('a', 'I am vegan'),
            _claudeConv('b', 'I run marathons'),
          ],
          'users.json': <Object>[],
          'memories.json': <String, dynamic>{
            'conversations_memory': '- The user is vegan.\n- The user runs.',
          },
          'projects.json': <Object>[
            <String, dynamic>{
              'name': 'Thesis',
              'prompt_template': 'Be strict.',
            },
          ],
        }, store: true),
      );
      // The user picked "ChatGPT": the file decides.
      final ParsedExport p = await parseExportFile(
        path,
        expected: AssistantSource.chatgpt,
      );
      expect(p.source, AssistantSource.claude);
      expect(p.conversationCount, 2);
      expect(p.userLines, hasLength(2));
      expect(p.memoryItems.map((ImportItem i) => i.text), <String>[
        'The user is vegan.',
        'The user runs.',
        'Project "Thesis": Be strict.',
      ]);
      expect(p.archive, isEmpty);
    },
  );

  test('Takeout ZIP with Gemini activity in a localized folder', () async {
    final String path = _write(
      'takeout.zip',
      _zip(<String, Object>{
        'Takeout/Meine Aktivitäten/Gemini Apps/MyActivity.json': <Object>[
          <String, dynamic>{
            'header': 'Gemini Apps',
            'title': 'Eingegebener Prompt: Ich wohne in Kiel',
            'time': '2025-06-07T14:52:31.927Z',
            'safeHtmlItem': <Object>[
              <String, dynamic>{'html': '<p>Gut.</p>'},
            ],
          },
        ],
        'Takeout/archive_browser.html': '<html></html>',
      }),
    );
    final ParsedExport p = await parseExportFile(path);
    expect(p.source, AssistantSource.gemini);
    expect(p.userLines.single.text, 'Ich wohne in Kiel');
  });

  test('bare Grok JSON file', () async {
    final String path = _write(
      'prod-grok-backend.json',
      utf8.encode(
        jsonEncode(<String, dynamic>{
          'conversations': <Object>[
            <String, dynamic>{
              'conversation': <String, dynamic>{'id': 'g', 'title': 'T'},
              'responses': <Object>[
                <String, dynamic>{
                  'response': <String, dynamic>{
                    'sender': 'user',
                    'message': 'I play chess every day',
                  },
                },
              ],
            },
          ],
        }),
      ),
    );
    final ParsedExport p = await parseExportFile(path);
    expect(p.source, AssistantSource.grok);
    expect(p.userLines.single.text, 'I play chess every day');
  });

  test('a broken conversation is skipped with a warning', () async {
    final String path = _write(
      'broken.zip',
      _zip(<String, Object>{
        'conversations.json':
            '[${jsonEncode(_claudeConv('a', 'hello there'))}, {"chat_messages": [}]',
      }),
    );
    final ParsedExport p = await parseExportFile(path);
    expect(p.conversationCount, 1);
    expect(p.warnings.join(), contains('skipped'));
  });

  test('a ZIP with no chats says so', () async {
    final String path = _write(
      'empty.zip',
      _zip(<String, Object>{'readme.txt': 'hi'}),
    );
    final ParsedExport p = await parseExportFile(path);
    expect(p.isEmpty, isTrue);
    expect(p.warnings.join(), contains('No chats'));
  });

  test('the background isolate gives the same result', () async {
    final String path = _write(
      'claude2.zip',
      _zip(<String, Object>{
        'conversations.json': <Object>[_claudeConv('a', 'I am vegan')],
      }),
    );
    final ParsedExport p = await parseExportFileInBackground(path);
    expect(p.userLines.single.text, 'I am vegan');
  });

  group('Sidekick export', () {
    const SidekickExport export = SidekickExport(
      id: 'local:Mila:1:2',
      name: 'Mila',
      persona: 'You are Mila.',
      profile: 'The user lives in Kiel.',
      instructions: 'Answer briefly.',
      memories: <SidekickMemoryNote>[
        SidekickMemoryNote(
          text: 'The user likes tea.',
          date: '2026-11-02',
          source: 'user',
        ),
      ],
      chats: <SidekickExportChat>[
        SidekickExportChat(
          id: 't1',
          title: 'Tea talk',
          messages: <Map<String, String>>[
            <String, String>{'role': 'user', 'text': 'I drink green tea'},
            <String, String>{'role': 'assistant', 'text': 'Nice.'},
          ],
        ),
      ],
    );

    test('ZIP round trip keeps every field and the files', () {
      final Uint8List zip = buildSidekickExportZip(export);
      final Archive a = ZipDecoder().decodeBytes(zip);
      expect(a.files.map((ArchiveFile f) => f.name), <String>[
        'sidekick.json',
        'load_prompt.txt',
        'README.txt',
        'chats/001-tea-talk.md',
      ]);
      final SidekickExport back = readSidekickExportZip(zip)!;
      expect(back.name, 'Mila');
      expect(back.persona, 'You are Mila.');
      expect(back.profile, export.profile);
      expect(back.instructions, export.instructions);
      expect(back.memories.single.text, 'The user likes tea.');
      expect(back.memories.single.date, '2026-11-02');
      expect(back.chats.single.messages.first['text'], 'I drink green tea');
      final Map<String, dynamic> json = jsonDecode(
        utf8.decode(a.findFile('sidekick.json')!.readBytes()!),
      ) as Map<String, dynamic>;
      expect(json['format'], 'chuk-sidekick-export');
      expect(json['version'], 1);
    });

    test('the load prompt carries every entry', () {
      final String prompt = sidekickLoadPrompt(export);
      expect(prompt, contains('"Mila"'));
      expect(prompt, contains('## About me\nThe user lives in Kiel.'));
      expect(prompt, contains('## How I want answers\nAnswer briefly.'));
      expect(prompt, contains('- [2026-11-02] The user likes tea.'));
    });

    test('a newer format version is refused', () {
      expect(
        SidekickExport.fromJson(<String, dynamic>{
          'format': 'chuk-sidekick-export',
          'version': 99,
        }),
        isNull,
      );
      expect(
        SidekickExport.fromJson(<String, dynamic>{'format': 'other'}),
        isNull,
      );
    });

    test('imports back through the file reader, chats as archive', () async {
      final String path = _write(
        'sidekick.zip',
        buildSidekickExportZip(export),
      );
      final ParsedExport p = await parseExportFile(path, includeArchive: true);
      expect(p.source, AssistantSource.sidekick);
      expect(p.profile, 'The user lives in Kiel.');
      expect(p.instructions, 'Answer briefly.');
      expect(p.memoryItems.single.text, 'The user likes tea.');
      expect(
        p.archive.single.markdown,
        contains('Imported from Sidekick export'),
      );
      expect(p.userLines.single.text, 'I drink green tea');
    });
  });

  group('relay frames', () {
    SidekickMemoryTransfer transfer(
      List<Map<String, dynamic>> sent,
      Map<String, dynamic> Function(Map<String, dynamic> frame) answer, {
      Set<String> caps = const <String>{'memory_transfer'},
    }) {
      late SidekickMemoryTransfer t;
      t = SidekickMemoryTransfer(
        capabilities: ValueNotifier<Set<String>>(caps),
        timeout: const Duration(seconds: 2),
        send: (Map<String, dynamic> frame) async {
          sent.add(frame);
          scheduleMicrotask(
            () => t.handleFrame(<String, dynamic>{
              'type': 'memory_transfer',
              'transfer_id': frame['transfer_id'],
              ...answer(frame),
            }),
          );
        },
      );
      return t;
    }

    test('import: memory in the first frame, archive in batches', () async {
      final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[];
      final SidekickMemoryTransfer t = transfer(
        sent,
        (Map<String, dynamic> f) => <String, dynamic>{
          'ok': true,
          'notes_added': (f['notes'] as List?)?.length ?? 0,
          'archive_files': (f['archive'] as List?)?.length ?? 0,
          if (f['profile'] != null) 'sections': <String>['profile'],
        },
      );
      final List<ArchivedChat> archive = <ArchivedChat>[
        for (int i = 0; i < 5; i++)
          ArchivedChat(id: 'c$i', title: 't$i', markdown: 'x' * 150000),
      ];
      final MemoryImportOutcome o = await t.importReviewed(
        agentId: 'a1',
        source: AssistantSource.claude,
        profile: 'The user lives in Kiel.',
        notes: <String>['n1', 'n2'],
        archive: archive,
      );
      expect(sent.length, greaterThan(1));
      expect(sent.first['type'], 'memory_import');
      expect(sent.first['source'], 'claude');
      expect(sent.first['notes'], <String>['n1', 'n2']);
      expect(
        sent.skip(1).every((Map<String, dynamic> f) => f['notes'] == null),
        isTrue,
      );
      expect(sent.last['archive_part'], sent.length);
      for (final Map<String, dynamic> f in sent) {
        expect(frameJsonLength(f), lessThan(600 * 1024));
      }
      expect(o.notesAdded, 2);
      expect(o.archiveFiles, 5);
      expect(o.sections, <String>['profile']);
    });

    test('a refusal surfaces the host\'s reason', () async {
      final SidekickMemoryTransfer t = transfer(
        <Map<String, dynamic>>[],
        (_) => <String, dynamic>{
          'ok': false,
          'error': 'Profile would be 2000 characters',
        },
      );
      expect(
        () => t.importReviewed(
          agentId: 'a1',
          source: AssistantSource.chatgpt,
          notes: <String>['x'],
        ),
        throwsA(
          isA<MemoryTransferException>().having(
            (MemoryTransferException e) => e.message,
            'message',
            contains('2000'),
          ),
        ),
      );
    });

    test('export reads the answer into the export model', () async {
      final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[];
      final SidekickMemoryTransfer t = transfer(
        sent,
        (_) => <String, dynamic>{
          'ok': true,
          'persona': 'You are Mila.',
          'profile': 'Kiel',
          'instructions': 'Short.',
          'notes': <Object>[
            <String, dynamic>{'text': 'Likes tea', 'source': 'import'},
            <String, dynamic>{'text': ''},
          ],
        },
      );
      final SidekickExport e = await t.exportMemory(
        agentId: 'a1',
        name: 'Mila',
      );
      expect(sent.single['type'], 'memory_export');
      expect(sent.single['agent_id'], 'a1');
      expect(e.persona, 'You are Mila.');
      expect(e.memories.single.text, 'Likes tea');
    });

    test('an old host without the capability gets no frame', () async {
      final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[];
      final SidekickMemoryTransfer t = transfer(
        sent,
        (_) => <String, dynamic>{'ok': true},
        caps: const <String>{},
      );
      await expectLater(
        t.exportMemory(agentId: 'a1', name: 'x'),
        throwsA(isA<MemoryTransferException>()),
      );
      expect(sent, isEmpty);
    });

    test('batches never split a chat and stay under the limit', () {
      final List<List<ArchivedChat>> b = archiveBatches(<ArchivedChat>[
        for (int i = 0; i < 10; i++)
          ArchivedChat(id: '$i', title: 't', markdown: 'y' * 100),
      ], maxChars: 400);
      expect(b.expand((List<ArchivedChat> x) => x), hasLength(10));
      expect(b.length, greaterThan(2));
    });
  });
}
