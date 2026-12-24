// End-to-end harness for the HTML Home (docs/HOME_HTML.md, CHAT-362).
//
// Runs the real HomePage, HomeController, loopback server, sandbox wrapper
// and native WebView, with no account: the "server" is a JSON file and the
// key is a fixed test key (real AES-256-GCM envelopes). Taps come from
// outside (xdotool) into the real page.
//
//   flutter build linux --profile --no-pub --target tool/home_e2e.dart
//   scripts/home_e2e.sh            (Xvfb, taps, restarts, PNGs)
//
// Env: HOME_E2E_DIR (state folder, required), HOME_E2E_SCRIPT=1 (after 8 s
// a model edit changes the design; after 12 s Home goes off stage for 1.5 s,
// like a tab switch).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/render/home_templates.dart';
import 'package:chuk_chat/features/home/services/home_controller.dart';
import 'package:chuk_chat/features/home/services/home_store.dart';
import 'package:chuk_chat/features/home/widgets/home_page.dart';
import 'package:chuk_chat/shared/theme/constants.dart';

final List<int> _key = List<int>.generate(32, (int i) => (i * 13 + 5) % 256);

/// A remote that keeps its rows in a JSON file, so a restart reads them.
class _FileRemote extends MemoryHomeRemote {
  _FileRemote(this.file) {
    if (!file.existsSync()) return;
    final Map<String, dynamic> raw = jsonDecode(file.readAsStringSync());
    raw.forEach((String uid, dynamic versions) {
      for (final MapEntry<String, dynamic> e
          in (versions as Map<String, dynamic>).entries) {
        rows.putIfAbsent(uid, () => {})[int.parse(e.key)] = HomeRow(
          version: int.parse(e.key),
          ciphertext: e.value as String,
        );
      }
    });
  }

  final File file;

  void _save() => file.writeAsStringSync(
    jsonEncode(<String, dynamic>{
      for (final MapEntry<String, Map<int, HomeRow>> u in rows.entries)
        u.key: <String, String>{
          for (final MapEntry<int, HomeRow> r in u.value.entries)
            '${r.key}': r.value.ciphertext,
        },
    }),
  );

  @override
  Future<bool> insert(String uid, int version, String ciphertext) async {
    final bool ok = await super.insert(uid, version, ciphertext);
    _save();
    return ok;
  }

  @override
  Future<void> update(String uid, int version, String ciphertext) async {
    await super.update(uid, version, ciphertext);
    _save();
  }

  @override
  Future<void> prune(String uid, int keepFrom) async {
    await super.prune(uid, keepFrom);
    _save();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final String dir = Platform.environment['HOME_E2E_DIR'] ?? '';
  if (dir.isEmpty) {
    stderr.writeln('HOME_E2E_DIR is required');
    exit(2);
  }
  final File kvFile = File('$dir/kv.json');
  final Map<String, String> kv = kvFile.existsSync()
      ? Map<String, String>.from(jsonDecode(kvFile.readAsStringSync()))
      : <String, String>{};
  final _FileRemote remote = _FileRemote(File('$dir/remote.json'));
  final HomeController controller = HomeController(
    remote: remote,
    cipher: HomeCipher(
      seal: (String j) =>
          sealChatPayload(json: j, keyBytes: _key, keyVersion: 1),
      open: (String s) => openEnvelopeText(s, _key),
      ready: () async => true,
    ),
    userId: () => 'e2e-user',
    readKv: (String k) async => kv[k],
    writeKv: (String k, String v) async {
      kv[k] = v;
      kvFile.writeAsStringSync(jsonEncode(kv));
    },
  );
  await controller.ready();
  await controller.refresh();
  if (controller.document.widget('pushups') == null) {
    final HomeWidget t = homeTemplate(
      kind: 'tracker',
      id: 'pushups',
      title: 'Push-ups',
      size: HomeSize.half,
      state: <String, dynamic>{
        'goal': 100,
        'unit': 'reps',
        'steps': <int>[1, 10, 25],
        'entries': <Object>[],
      },
    );
    final HomeWidget list = homeTemplate(
      kind: 'checklist',
      id: 'today',
      title: 'Today',
      size: HomeSize.half,
      state: <String, dynamic>{
        'items': <Map<String, dynamic>>[
          <String, dynamic>{'id': 'a', 'text': 'Stretch', 'done': false},
          <String, dynamic>{'id': 'b', 'text': 'Water', 'done': true},
        ],
      },
    );
    await controller.applyOps(<Map<String, dynamic>>[
      for (final HomeWidget w in <HomeWidget>[t, list])
        <String, dynamic>{'op': 'set_widget', ...w.toJson()}..remove('source'),
    ]);
  }
  // The built-in weather (§9), full and half, with data of this minute: the
  // harness has no server to load it from.
  if (controller.document.widget('weather') == null) {
    await controller.applyOps(<Map<String, dynamic>>[
      for (final (String id, String size) in <(String, String)>[
        ('weather', 'full'),
        ('weather-2', 'half'),
      ])
        <String, dynamic>{
          'op': 'set_widget',
          'id': id,
          'builtin': 'weather',
          'location': 'Kiel, Germany',
          'size': size,
          'index': 0,
        },
    ]);
  }
  final DateTime now = DateTime.now();
  for (final String id in <String>['weather', 'weather-2']) {
    controller.setWidgetState(id, <String, dynamic>{
      'location': 'Kiel, Germany',
      'weather_for': 'Kiel, Germany',
      'fetched_at': now.toUtc().toIso8601String(),
      'weather': <String, dynamic>{
        'location': 'Kiel',
        'current': <String, dynamic>{'time': '13:00', 'temp': 8, 'code': 2},
        'hourly': <Map<String, dynamic>>[
          for (int i = 0; i < 9; i++)
            <String, dynamic>{
              'time': '${'${(13 + i * 3) % 24}'.padLeft(2, '0')}:00',
              'temp': 8 - i % 5,
              'code': <int>[2, 63, 65, 3, 1, 0, 0, 73, 2][i],
            },
        ],
      },
    });
  }
  void report() {
    final HomeWidget? w = controller.document.widget('pushups');
    final List<Object?> entries = (w?.state['entries'] as List?) ?? <Object?>[];
    final num sum = entries.fold<num>(
      0,
      (num a, Object? e) => a + ((e as Map)['value'] as num),
    );
    final String line = jsonEncode(<String, dynamic>{
      'version': controller.version,
      'entries': entries.length,
      'sum': sum,
      'pending': controller.pendingCount,
      'design': controller.document.css.isNotEmpty,
    });
    stdout.writeln('CHUK_HOME_STATE $line');
    File('$dir/state.json').writeAsStringSync(line);
  }

  controller.addListener(report);
  report();

  final ValueNotifier<bool> shown = ValueNotifier<bool>(true);
  if (Platform.environment['HOME_E2E_SCRIPT'] == '1') {
    Timer(const Duration(seconds: 8), () async {
      await controller.applyOps(<Map<String, dynamic>>[
        <String, dynamic>{
          'op': 'set_page',
          'css': '.w{border:2px solid var(--accent)}',
        },
      ]);
      stdout.writeln('CHUK_HOME_EVENT model-edit');
    });
    Timer(const Duration(seconds: 12), () {
      shown.value = false;
      stdout.writeln('CHUK_HOME_EVENT hidden');
      Timer(const Duration(milliseconds: 1500), () {
        shown.value = true;
        stdout.writeln('CHUK_HOME_EVENT shown');
      });
    });
  }

  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(
        accent: const Color(0xff7aa2ff),
        iconFg: const Color(0xffe6e6e6),
        bg: const Color(0xff141414),
        brightness: Brightness.dark,
      ),
      home: Scaffold(
        body: ValueListenableBuilder<bool>(
          valueListenable: shown,
          builder: (BuildContext context, bool on, _) => Stack(
            children: <Widget>[
              const Positioned.fill(
                child: Center(child: Text('Chats (other tab)')),
              ),
              Positioned.fill(
                child: Offstage(
                  offstage: !on,
                  child: TickerMode(
                    enabled: on,
                    child: HomePage(
                      controller: controller,
                      followHost: false,
                      topChrome: 0,
                      onAsk: (String p) =>
                          stdout.writeln('CHUK_HOME_ASK ${jsonEncode(p)}'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
