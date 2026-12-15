// Benchmark: the model catalogue (`/v1/models_info`) on the UI isolate
// (CHAT-246, audit item 9).
//
// Before CHAT-246 the startup prefetch, the composer's model menu (5-8 s
// later, even with a fresh cache) and the model page (on every open) each
// sent their own request, each ran `jsonDecode` on ~220 KB on the UI
// isolate, and each store ran `jsonEncode` on it again. Now one request is
// shared, decoded in a background isolate, stored as received, and the
// menu skips a fresh cache.
//
// The file name has no `_test` suffix on purpose: `dart tool/fast_test.dart`
// must not run it. Run it with:
//
//   flutter test test/bench/model_catalogue_bench.dart
//
// The payload is the real catalogue when `_scratch/chat246/models_info.json`
// exists (fetch it with curl), else a synthetic one of the same size.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chuk_chat/features/model_selection/services/model_cache_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_prefetch_service.dart';

import '../support/kv_cache_test_env.dart';

String _payload() {
  final File real = File('_scratch/chat246/models_info.json');
  if (real.existsSync()) return real.readAsStringSync();
  return jsonEncode(<Map<String, dynamic>>[
    for (int i = 0; i < 26; i++)
      <String, dynamic>{
        'id': 'lab/model-$i',
        'name': 'Lab: Model $i',
        'description': 'x' * 400,
        'providers': <Map<String, dynamic>>[
          for (int p = 0; p < 12; p++)
            <String, dynamic>{
              'slug': 'prov$p',
              'name': 'Provider $p',
              'pricing': <String, double>{'prompt': 1e-6, 'completion': 2e-6},
              'pricing_listed': <String, double>{'prompt': 1e-6},
              'speed': <String, double>{'throughput': 100, 'latency_ms': 700},
            },
        ],
      },
  ]);
}

double _median(List<double> xs) =>
    (List<double>.of(xs)..sort())[xs.length ~/ 2];

/// Wall time of [body], and how long this isolate was blocked meanwhile
/// (a timer chain notes every gap over 50 us).
Future<({double wall, double busy, double maxBlock})> _probe(
  Future<void> Function() body,
) async {
  final Stopwatch sw = Stopwatch()..start();
  bool running = true;
  int last = 0;
  int busy = 0;
  int maxBlock = 0;
  void tick() {
    final int now = sw.elapsedMicroseconds;
    final int gap = now - last;
    last = now;
    if (gap > 50) busy += gap;
    if (gap > maxBlock) maxBlock = gap;
    if (running) Timer.run(tick);
  }

  last = sw.elapsedMicroseconds;
  Timer.run(tick);
  await Future<void>.delayed(const Duration(milliseconds: 2));
  busy = 0;
  maxBlock = 0;
  final int t0 = sw.elapsedMicroseconds;
  await body();
  final int wall = sw.elapsedMicroseconds - t0;
  running = false;
  await Future<void>.delayed(const Duration(milliseconds: 1));
  return (
    wall: wall / 1000.0,
    busy: busy / 1000.0,
    maxBlock: maxBlock / 1000.0,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('catalogue: UI-isolate cost and requests', () async {
    final String body = _payload();
    final Uint8List bytes = Uint8List.fromList(utf8.encode(body));
    final Directory dir = await useTempKvCache();
    addTearDown(() => disposeTempKvCache(dir));

    // 1. Decode: old (jsonDecode here) vs new (decodeCatalogue).
    final List<double> oldBusy = <double>[];
    final List<double> oldMax = <double>[];
    final List<double> newMax = <double>[];
    final List<double> newBusy = <double>[];
    final List<double> newWall = <double>[];
    for (int i = 0; i < 15; i++) {
      final o = await _probe(() async {
        // response.body (UTF-8 decode) + json.decode, as before.
        final dynamic d = jsonDecode(utf8.decode(bytes));
        (d as List)
            .whereType<Map<String, dynamic>>()
            .map((Map<String, dynamic> e) => Map<String, dynamic>.from(e))
            .toList();
      });
      oldBusy.add(o.busy);
      oldMax.add(o.maxBlock);
      final r = await _probe(
        () => ModelCacheService.decodeCatalogueBytes(bytes),
      );
      newBusy.add(r.busy);
      newMax.add(r.maxBlock);
      newWall.add(r.wall);
    }

    // 2. Store: old (jsonEncode here + write) vs new (raw body).
    final List<Map<String, dynamic>> models =
        await ModelCacheService.decodeCatalogue(body);
    final List<double> encodeMs = <double>[];
    for (int i = 0; i < 15; i++) {
      final Stopwatch w = Stopwatch()..start();
      jsonEncode(models);
      encodeMs.add(w.elapsedMicroseconds / 1000.0);
    }

    // 3. Requests: prefetch, the model menu and the model page at once,
    // then the menu's deferred check 5-8 s later, then a page open with an
    // unchanged catalogue (an ETag server answers 304).
    int requests = 0;
    int sent = 0;
    const String etag = '"abc"';
    ModelPrefetchService.debugClientFactory = () =>
        MockClient((http.Request r) async {
          requests++;
          if (r.headers['If-None-Match'] == etag) {
            return http.Response('', 304);
          }
          sent += bytes.length;
          return http.Response.bytes(
            bytes,
            200,
            headers: <String, String>{
              'content-type': 'application/json',
              'etag': etag,
            },
          );
        });
    addTearDown(
      () => ModelPrefetchService.debugClientFactory = http.Client.new,
    );
    ModelCacheService.debugClearMemo();
    await Future.wait(<Future<void>>[
      ModelPrefetchService.fetchCatalogue(accessToken: 't'),
      ModelPrefetchService.fetchCatalogue(accessToken: 't'),
      ModelPrefetchService.fetchCatalogue(accessToken: 't'),
    ]);
    final int coldRequests = requests;
    final bool menuSkips = await ModelCacheService.isCacheValid();
    final int coldBytes = sent;
    await ModelPrefetchService.fetchCatalogue(accessToken: 't');
    final int reopenBytes = sent - coldBytes;

    // ignore: avoid_print
    print(
      '[catalogue] payload ${body.length} B (${models.length} models)\n'
      '[catalogue] decode, longest UI-isolate stall: old utf8+jsonDecode '
      '${_median(oldMax).toStringAsFixed(2)} ms -> new '
      '${_median(newMax).toStringAsFixed(2)} ms; stalls > 50 us summed '
      '${_median(oldBusy).toStringAsFixed(2)} -> '
      '${_median(newBusy).toStringAsFixed(2)} ms (shared GC, CPU); '
      'isolate wall ${_median(newWall).toStringAsFixed(2)} ms\n'
      '[catalogue] store, UI isolate: old jsonEncode '
      '${_median(encodeMs).toStringAsFixed(2)} ms -> new 0 (raw body kept)\n'
      '[catalogue] cold start: 3 callers at once -> $coldRequests request, '
      '$coldBytes B; menu deferred fetch skipped: $menuSkips '
      '(old: 3 requests, ${3 * body.length} B)\n'
      '[catalogue] page re-open with unchanged catalogue and ETag: '
      '$reopenBytes B body (304)',
    );
    expect(coldRequests, 1);
    expect(menuSkips, isTrue);
    expect(reopenBytes, 0);
    expect(kDebugMode || kProfileMode || kReleaseMode, isTrue);
  });
}
