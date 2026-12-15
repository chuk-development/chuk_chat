// One `/v1/models_info` request for the whole app (CHAT-246).
//
// The startup prefetch, the composer's model menu and the model page all
// fetch through `ModelPrefetchService.fetchCatalogue`: concurrent callers
// share one request, the stored ETag / Last-Modified go back as
// If-None-Match / If-Modified-Since, a 304 is served from the cache, and a
// 200 is stored as received (memo set, no re-encode).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_cache_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_prefetch_service.dart';

import '../support/kv_cache_test_env.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final List<http.Request> requests = <http.Request>[];
  late Future<http.Response> Function(http.Request) respond;

  final String body = jsonEncode(<Map<String, dynamic>>[
    <String, dynamic>{'id': 'lab/one', 'name': 'One'},
    <String, dynamic>{'id': 'lab/two', 'name': 'Two'},
  ]);

  setUp(() async {
    tempDir = await useTempKvCache();
    ModelCacheService.debugClearMemo();
    ModelCacheService.debugResetRevalidation();
    requests.clear();
    respond = (http.Request r) async =>
        http.Response(body, 200, headers: <String, String>{'etag': '"v1"'});
    ModelPrefetchService.debugClientFactory = () => MockClient((r) async {
      requests.add(r);
      return respond(r);
    });
  });

  tearDown(() async {
    ModelPrefetchService.debugClientFactory = http.Client.new;
    ModelCacheService.debugResetRevalidation();
    await disposeTempKvCache(tempDir);
  });

  test('three concurrent callers share one request', () async {
    final Completer<void> gate = Completer<void>();
    final previous = respond;
    respond = (http.Request r) async {
      await gate.future;
      return previous(r);
    };
    final calls = <Future<CatalogueFetchResult>>[
      ModelPrefetchService.fetchCatalogue(accessToken: 't'),
      ModelPrefetchService.fetchCatalogue(accessToken: 't'),
      ModelPrefetchService.fetchCatalogue(accessToken: 't'),
    ];
    gate.complete();
    final results = await Future.wait(calls);
    expect(requests, hasLength(1));
    for (final r in results) {
      expect(r.statusCode, 200);
      expect(r.models!.map((m) => m['id']), <String>['lab/one', 'lab/two']);
    }
    // Each caller has its own maps.
    results[0].models![0]['id'] = 'changed';
    expect(results[1].models![0]['id'], 'lab/one');
  });

  test('a 200 is stored as received and becomes the memo', () async {
    await ModelPrefetchService.fetchCatalogue(accessToken: 't');
    expect(await LocalChatCacheService.kvGet('cached_models_v2'), body);
    expect(ModelCacheService.peekAvailableModels()!.length, 2);
    expect(await ModelCacheService.isCacheValid(), isTrue);
  });

  test('the stored ETag goes back; a 304 is served from the cache', () async {
    await ModelPrefetchService.fetchCatalogue(accessToken: 't');
    respond = (http.Request r) async => http.Response('', 304);
    await LocalChatCacheService.kvSet('cached_models_timestamp_v2', '0');
    expect(await ModelCacheService.isCacheValid(), isFalse);

    final result = await ModelPrefetchService.fetchCatalogue(accessToken: 't');
    expect(requests.last.headers['If-None-Match'], '"v1"');
    expect(result.statusCode, 304);
    expect(result.models!.map((m) => m['id']), <String>['lab/one', 'lab/two']);
    expect(await ModelCacheService.isCacheValid(), isTrue);
  });

  test('no validators stored: an unconditional request', () async {
    respond = (http.Request r) async => http.Response(body, 200);
    await ModelPrefetchService.fetchCatalogue(accessToken: 't');
    await ModelPrefetchService.fetchCatalogue(accessToken: 't');
    expect(requests.last.headers.containsKey('If-None-Match'), isFalse);
    expect(requests.last.headers.containsKey('If-Modified-Since'), isFalse);
  });

  test('an error status is reported, not stored', () async {
    respond = (http.Request r) async => http.Response('down', 503);
    final result = await ModelPrefetchService.fetchCatalogue(accessToken: 't');
    expect(result.statusCode, 503);
    expect(result.ok, isFalse);
    expect(result.body, 'down');
    expect(await LocalChatCacheService.kvGet('cached_models_v2'), isNull);
  });

  test('a large catalogue decodes in an isolate to the same list', () async {
    final String big = jsonEncode(<Map<String, dynamic>>[
      for (int i = 0; i < 1000; i++)
        <String, dynamic>{'id': 'lab/m$i', 'name': 'Model $i' * 4},
    ]);
    expect(big.length, greaterThan(ModelCacheService.isolateDecodeThreshold));
    final decoded = await ModelCacheService.decodeCatalogue(big);
    expect(decoded, hasLength(1000));
    expect(decoded[999]['id'], 'lab/m999');
  });
}
