// Computer tools of a normal chat (docs/agents/BOX_FOR_CHATS.md): the gate,
// the relay client (round trip, offline, link lost), the runner (file card,
// attachments into in/), the tool sync and the Typst switch.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/tools/models/client_tool.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/agents/services/agents_cloud_box_api.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/tools/computer/computer_availability.dart';
import 'package:chuk_chat/features/tools/computer/computer_tool_client.dart';
import 'package:chuk_chat/features/tools/computer/computer_tools.dart';
import 'package:chuk_chat/features/settings/services/computer_in_chats_setting.dart';
import 'package:chuk_chat/features/tools/services/tool_executor.dart';

class _FakeController implements AgentsRelayController {
  final ValueNotifier<AgentsRelayState> _state =
      ValueNotifier<AgentsRelayState>(
        const AgentsRelayState(phase: AgentsRelayPhase.paired),
      );

  @override
  ValueListenable<AgentsRelayState> get state => _state;

  void drop() =>
      _state.value = const AgentsRelayState(phase: AgentsRelayPhase.closed);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A computer in memory: answers each frame through [answer].
class _Box {
  _Box(this.answer);
  final Map<String, dynamic>? Function(Map<String, dynamic> frame) answer;
  final StreamController<Map<String, dynamic>> results =
      StreamController<Map<String, dynamic>>.broadcast(sync: true);
  final List<Map<String, dynamic>> frames = <Map<String, dynamic>>[];
  final _FakeController controller = _FakeController();
  bool up = true;

  ComputerToolClient client({Duration linkWait = Duration.zero}) {
    ComputerToolClient.sendOverride = (controller, frame) async {
      frames.add(frame);
      final Map<String, dynamic>? reply = answer(frame);
      if (reply != null) {
        scheduleMicrotask(
          () => results.add(<String, dynamic>{
            'type': 'chat_tool_result',
            'call_id': frame['call_id'],
            ...reply,
          }),
        );
      }
    };
    return ComputerToolClient(
      lookup: (_) => up ? controller : null,
      results: results.stream,
      linkWait: linkWait,
      target: () async =>
          const ComputerTarget(hostId: 'box', kind: AgentsHostKind.cloud),
      wake: (_) {},
    );
  }
}

ComputerAvailabilityInput _input({
  bool agents = true,
  List<({String hostId, AgentsHostKind kind})> pairings =
      const <({String hostId, AgentsHostKind kind})>[],
  ComputerInChatsChoice choice = ComputerInChatsChoice.defaults,
  AgentsCloudBoxState? box,
  Set<String> fenced = const <String>{},
}) => ComputerAvailabilityInput(
  agentsBuild: agents,
  pairings: pairings,
  choice: choice,
  boxState: box,
  fencedPcs: fenced,
);

const ({String hostId, AgentsHostKind kind}) _cloud = (
  hostId: 'box',
  kind: AgentsHostKind.cloud,
);
const ({String hostId, AgentsHostKind kind}) _pc = (
  hostId: 'pc',
  kind: AgentsHostKind.pc,
);

void main() {
  tearDown(() => ComputerToolClient.sendOverride = null);

  group('gate', () {
    test('a booked cloud box is used by default', () {
      expect(
        ComputerAvailability.decide(_input(pairings: [_pc, _cloud])),
        const ComputerTarget(hostId: 'box', kind: AgentsHostKind.cloud),
      );
    });

    test('an unknown box state keeps the tools (stable list)', () {
      expect(
        ComputerAvailability.decide(_input(pairings: [_cloud])),
        isNotNull,
      );
    });

    test('a box that is setting up, suspended or gone gives no tools', () {
      for (final AgentsCloudBoxState s in <AgentsCloudBoxState>[
        AgentsCloudBoxState.settingUp,
        AgentsCloudBoxState.suspended,
        AgentsCloudBoxState.none,
      ]) {
        expect(
          ComputerAvailability.decide(_input(pairings: [_cloud], box: s)),
          isNull,
        );
      }
    });

    test('the setting off gives no tools', () {
      expect(
        ComputerAvailability.decide(
          _input(
            pairings: [_cloud],
            choice: const ComputerInChatsChoice(cloud: false, pc: false),
          ),
        ),
        isNull,
      );
    });

    test('a PC needs the opt-in AND a bubblewrap report', () {
      expect(ComputerAvailability.decide(_input(pairings: [_pc])), isNull);
      expect(
        ComputerAvailability.decide(
          _input(
            pairings: [_pc],
            choice: const ComputerInChatsChoice(cloud: true, pc: true),
          ),
        ),
        isNull,
      );
      expect(
        ComputerAvailability.decide(
          _input(
            pairings: [_pc],
            choice: const ComputerInChatsChoice(cloud: true, pc: true),
            fenced: {'pc'},
          ),
        ),
        const ComputerTarget(hostId: 'pc', kind: AgentsHostKind.pc),
      );
    });

    test('the plain build never offers the tools', () {
      expect(
        ComputerAvailability.decide(_input(agents: false, pairings: [_cloud])),
        isNull,
      );
    });
  });

  group('client', () {
    test('a round trip sends chat_tool and returns the result', () async {
      final _Box box = _Box(
        (f) => <String, dynamic>{'ok': true, 'exit_code': 0, 'stdout': 'hi'},
      );
      final ComputerCallResult r = await box.client().call(
        tool: 'run',
        chatId: 'chat',
        args: <String, dynamic>{'command': 'echo hi'},
      );
      expect(r.ok, isTrue);
      expect(r.data['stdout'], 'hi');
      expect(box.frames.single['type'], 'chat_tool');
      expect(box.frames.single['chat_id'], 'chat');
      expect(box.frames.single['tool'], 'run');
    });

    test('no link within the wait is a clear offline error', () async {
      final _Box box = _Box((f) => null)..up = false;
      final ComputerCallResult r = await box.client().call(
        tool: 'run',
        chatId: 'chat',
      );
      expect(r.ok, isFalse);
      expect(r.offline, isTrue);
      expect(r.error, ComputerToolClient.offlineMessage);
      expect(box.frames, isEmpty);
    });

    test('the link closing mid-call ends the wait at once', () async {
      final _Box box = _Box((f) => null);
      final ComputerToolClient client = box.client();
      final Future<ComputerCallResult> pending = client.call(
        tool: 'run',
        chatId: 'chat',
        timeout: const Duration(minutes: 5),
      );
      await Future<void>.delayed(Duration.zero);
      box.controller.drop();
      final ComputerCallResult r = await pending;
      expect(r.offline, isTrue);
    });

    test('no answer in time is an error, not a hang', () async {
      final _Box box = _Box((f) => null);
      final ComputerCallResult r = await box.client().call(
        tool: 'run',
        chatId: 'chat',
        timeout: const Duration(milliseconds: 50),
      );
      expect(r.ok, isFalse);
      expect(r.error, contains('did not answer'));
    });
  });

  group('runner', () {
    test(
      'writes and edits share one tool but send distinct chat frames',
      () async {
        final _Box box = _Box(
          (_) => <String, dynamic>{'ok': true, 'path': 'src/f', 'size': 3},
        );
        final runner = ComputerToolRunner(
          client: box.client(),
          attachments: (_) async => const <ComputerAttachment>[],
        );
        const full = <String, dynamic>{'path': 'src/f', 'content': ''};
        const edit = <String, dynamic>{
          'path': 'src/f',
          'old_str': '  Grüße\r\n',
          'new_str': '',
        };
        final written = await runner.execute(
          'computer_write_file',
          full,
          chatId: 'a',
        );
        expect(written.isError, isFalse);
        expect(written.text, startsWith('Wrote src/f'));
        expect(box.frames.single['tool'], 'write_file');
        expect(box.frames.single['args'], full);

        final edited = await runner.execute(
          'computer_write_file',
          <String, dynamic>{...edit, 'chat_id': 'other'},
          chatId: 'a',
        );
        expect(edited.isError, isFalse);
        expect(edited.text, startsWith('Edited src/f'));
        expect(box.frames.last['tool'], 'edit_file');
        expect(box.frames.last['chat_id'], 'a');
        expect(box.frames.last['args'], edit);
      },
    );

    test(
      'a rejected edit on an older host never retries a full write',
      () async {
        final _Box box = _Box(
          (_) => <String, dynamic>{
            'ok': false,
            'error': "unknown chat tool 'edit_file'",
          },
        );
        final runner = ComputerToolRunner(
          client: box.client(),
          attachments: (_) async => const <ComputerAttachment>[],
        );
        final rejected = await runner.execute(
          'computer_write_file',
          <String, dynamic>{'path': 'f', 'old_str': 'a', 'new_str': 'b'},
          chatId: 'a',
        );
        expect(rejected.isError, isTrue);
        expect(rejected.text, contains('edit_file'));
        expect(box.frames.single['tool'], 'edit_file');
      },
    );

    test('invalid or ambiguous writes never reach the host', () async {
      final _Box box = _Box((_) => <String, dynamic>{'ok': true});
      int attachmentsRead = 0;
      final runner = ComputerToolRunner(
        client: box.client(),
        attachments: (_) async {
          attachmentsRead++;
          return const <ComputerAttachment>[];
        },
      );
      for (final fields in <Map<String, dynamic>>[
        {},
        {'old_str': 'a'},
        {'new_str': 'b'},
        {'old_str': '', 'new_str': 'b'},
        {'old_str': 'a', 'new_str': null},
        {'old_str': 'a', 'new_str': 'b', 'content': ''},
        {'old_str': 'a', 'new_str': 'b', 'data': 'Yg=='},
        {'content': '', 'new_str': null},
        {'path': ' ', 'content': 'text'},
      ]) {
        final rejected = await runner.execute(
          'computer_write_file',
          <String, dynamic>{'path': 'f', ...fields},
          chatId: 'a',
        );
        expect(rejected.isError, isTrue);
      }
      expect(attachmentsRead, 0);
      expect(runner.chatUsedComputer('a'), isFalse);
      expect(box.frames, isEmpty);
    });

    test('computer_run formats output and lists new files', () async {
      final _Box box = _Box(
        (f) => <String, dynamic>{
          'ok': true,
          'exit_code': 0,
          'stdout': 'done',
          'stderr': '',
          'out_files': [
            {'path': 'out/plot.png', 'size': 2048},
          ],
        },
      );
      final ComputerToolRunner runner = ComputerToolRunner(
        client: box.client(),
        attachments: (_) async => const <ComputerAttachment>[],
      );
      final ComputerToolOutcome o = await runner.execute(
        'computer_run',
        <String, dynamic>{'command': 'python3 plot.py'},
        chatId: 'chat',
      );
      expect(o.isError, isFalse);
      expect(o.text, contains('exit code: 0'));
      expect(o.text, contains('out/plot.png'));
      expect(box.frames.single['args']['timeout_s'], 120);
    });

    test('computer_send_files stores the file and makes a file card', () async {
      final _Box box = _Box(
        (f) => <String, dynamic>{
          'ok': true,
          'files': [
            {
              'name': 'results.zip',
              'mime_type': 'application/zip',
              'size': 3,
              'data': base64Encode(<int>[1, 2, 3]),
            },
          ],
        },
      );
      final List<Uint8List> stored = <Uint8List>[];
      final ComputerToolRunner runner = ComputerToolRunner(
        client: box.client(),
        upload: (bytes) async {
          stored.add(bytes);
          return 'user/x.enc';
        },
        attachments: (_) async => const <ComputerAttachment>[],
      );
      final ComputerToolOutcome o = await runner.execute(
        'computer_send_files',
        <String, dynamic>{
          'paths': ['out/a', 'out/b'],
          'zip_name': 'results',
        },
        chatId: 'chat',
      );
      expect(o.isError, isFalse);
      expect(stored.single, <int>[1, 2, 3]);
      final SandboxArtifactPayload file = o.file!;
      expect(file.storagePath, 'user/x.enc');
      expect(file.filename, 'results.zip');
      expect(file.origin, SandboxArtifactPayload.originComputer);
      expect(box.frames.single['tool'], 'get_files');
    });

    test('offline is an error result the model can go on from', () async {
      final _Box box = _Box((f) => null)..up = false;
      final ComputerToolRunner runner = ComputerToolRunner(
        client: box.client(),
        attachments: (_) async => const <ComputerAttachment>[],
      );
      final ComputerToolOutcome o = await runner.execute(
        'computer_run',
        <String, dynamic>{'command': 'ls'},
        chatId: 'chat',
      );
      expect(o.isError, isTrue);
      expect(o.text, contains('not reachable'));
      expect(o.file, isNull);
    });

    test(
      'attachments go to in/ once, in chunks, again after a new folder',
      () async {
        bool fresh = false;
        final _Box box = _Box((f) {
          if (f['tool'] == 'put_file') {
            return <String, dynamic>{
              'ok': true,
              'path': 'in/${f['args']['name']}',
            };
          }
          return <String, dynamic>{
            'ok': true,
            'exit_code': 0,
            if (fresh) 'folder_was_new': true,
          };
        });
        final Uint8List big = Uint8List(300 * 1024);
        final ComputerToolRunner runner = ComputerToolRunner(
          client: box.client(),
          attachments: (_) async => <ComputerAttachment>[
            ComputerAttachment(
              key: 'k1',
              name: 'data.bin',
              load: () async => big,
            ),
          ],
        );
        final ComputerToolOutcome first = await runner.execute(
          'computer_run',
          <String, dynamic>{'command': 'ls in'},
          chatId: 'chat',
        );
        expect(first.text, contains('in/data.bin'));
        final List<Map<String, dynamic>> puts = box.frames
            .where((f) => f['tool'] == 'put_file')
            .toList();
        expect(puts.map((f) => f['args']['offset']), <int>[0, 256 * 1024]);

        box.frames.clear();
        await runner.execute('computer_run', <String, dynamic>{
          'command': 'ls',
        }, chatId: 'chat');
        expect(box.frames.where((f) => f['tool'] == 'put_file'), isEmpty);

        fresh = true;
        final ComputerToolOutcome third = await runner.execute(
          'computer_run',
          <String, dynamic>{'command': 'ls'},
          chatId: 'chat',
        );
        expect(third.text, contains('folder on the computer was new'));
        fresh = false;
        box.frames.clear();
        await runner.execute('computer_run', <String, dynamic>{
          'command': 'ls',
        }, chatId: 'chat');
        expect(box.frames.where((f) => f['tool'] == 'put_file'), isNotEmpty);
      },
    );
  });

  group('tool sync', () {
    test('the existing write tool advertises both modes on paired hosts', () {
      for (final kind in [AgentsHostKind.pc, AgentsHostKind.cloud]) {
        final tools = computerToolDefinitions(kind);
        expect(tools.map((tool) => tool.name), kComputerToolNames);
        final write = tools.singleWhere(
          (tool) => tool.name == 'computer_write_file',
        );
        expect(write.parameters['required'], ['path']);
        expect(write.parameters['properties'], contains('content'));
        expect(write.parameters['properties'], contains('old_str'));
        expect(write.parameters['properties'], contains('new_str'));
      }
    });

    test('tools come and go with the target; same kind keeps them', () {
      final ToolExecutor executor = ToolExecutor();
      syncComputerTools(
        executor,
        useCurrent: false,
        target: const ComputerTarget(hostId: 'box', kind: AgentsHostKind.cloud),
      );
      final List<ClientTool> first = executor.allRegisteredTools
          .where((t) => t.type == ToolType.computer)
          .toList();
      expect(first.map((t) => t.name), kComputerToolNames);
      syncComputerTools(
        executor,
        useCurrent: false,
        target: const ComputerTarget(hostId: 'box', kind: AgentsHostKind.cloud),
      );
      final ClientTool again = executor.allRegisteredTools.firstWhere(
        (t) => t.name == 'computer_run',
      );
      expect(identical(again, first.first), isTrue);
      syncComputerTools(executor, useCurrent: false, target: null);
      expect(
        executor.allRegisteredTools.where((t) => t.type == ToolType.computer),
        isEmpty,
      );
    });
  });

  group('typst', () {
    test('only documents with chat files or packages want the computer', () {
      expect(typstWantsComputer('= Hi', chatUsedComputer: false), isFalse);
      expect(
        typstWantsComputer('#image("out/plot.png")', chatUsedComputer: false),
        isTrue,
      );
      expect(
        typstWantsComputer(
          '#import "@preview/cetz:0.3.0"',
          chatUsedComputer: false,
        ),
        isTrue,
      );
      expect(typstWantsComputer('= Hi', chatUsedComputer: true), isTrue);
    });

    test('no computer means the server compiles', () async {
      ComputerAvailability.instance.resetForTest();
      expect(
        await compileTypstOnComputer(source: '#image("a.png")', chatId: 'c'),
        isNull,
      );
    });
  });

  group('uniqueAttachmentName', () {
    test('two pasted screenshots get two files', () {
      final Set<String> used = <String>{};
      expect(
        uniqueAttachmentName('clipboard_image.png', used),
        'clipboard_image.png',
      );
      expect(
        uniqueAttachmentName('clipboard_image.png', used),
        'clipboard_image-2.png',
      );
      expect(
        uniqueAttachmentName('Clipboard_Image.png', used),
        'Clipboard_Image-3.png',
      );
    });

    test('a name without an extension gets a plain suffix', () {
      expect(uniqueAttachmentName('notes', <String>{'notes'}), 'notes-2');
      expect(uniqueAttachmentName('.bashrc', <String>{'.bashrc'}), '.bashrc-2');
    });
  });
}
