// A mode whose saved model the server retired moves to the successor named
// in the catalog's `replaces` list, or to the mode default, instead of
// sending a request the server refuses.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/chat/services/chat_mode_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_cache_service.dart';
import 'package:chuk_chat/features/model_selection/services/retired_model_fallback.dart';

import '../../../support/kv_cache_test_env.dart';

void main() {
  group('replacementForRetiredModel', () {
    final catalog = <Map<String, dynamic>>[
      {
        'id': 'moonshotai/kimi-k3',
        'replaces': ['moonshotai/kimi-k2.5', 'moonshotai/kimi-k2.6'],
      },
      {'id': 'z-ai/glm-5.3-flash'},
    ];

    test('a model still served stays', () {
      expect(
        replacementForRetiredModel(
          'moonshotai/kimi-k3',
          catalog,
          fallbackModelId: 'z-ai/glm-5.3-flash',
        ),
        isNull,
      );
    });

    test('a retired model moves to the successor that replaces it', () {
      expect(
        replacementForRetiredModel(
          'MoonshotAI/Kimi-K2.5',
          catalog,
          fallbackModelId: 'z-ai/glm-5.3-flash',
        ),
        'moonshotai/kimi-k3',
      );
    });

    test('a gone model with no successor moves to the fallback', () {
      expect(
        replacementForRetiredModel(
          'old/unknown',
          catalog,
          fallbackModelId: 'z-ai/glm-5.3-flash',
        ),
        'z-ai/glm-5.3-flash',
      );
    });

    test('no catalog means no evidence: keep the model', () {
      expect(
        replacementForRetiredModel(
          'old/unknown',
          const <Map<String, dynamic>>[],
          fallbackModelId: 'z-ai/glm-5.3-flash',
        ),
        isNull,
      );
    });
  });

  group('ChatModeService.loadConfig', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late Directory tempDir;

    setUp(() async {
      tempDir = await useTempKvCache();
      ModelCacheService.debugClearMemo();
      ModelCacheService.debugResetRevalidation();
    });

    tearDown(() async {
      ModelCacheService.debugResetRevalidation();
      await disposeTempKvCache(tempDir);
    });

    Future<void> storeCustom(String modelId, String provider) async {
      SharedPreferences.setMockInitialValues({
        'chat_mode_config_v1_custom': jsonEncode({
          'model': modelId,
          'provider': provider,
          'reasoning': 'none',
        }),
      });
    }

    test('moves a retired model to its successor and clears the pin', () async {
      await ModelCacheService.saveAvailableModels([
        {
          'id': 'moonshotai/kimi-k3',
          'replaces': ['moonshotai/kimi-k2.5'],
        },
        {'id': 'z-ai/glm-5.3-flash'},
      ]);
      await storeCustom('moonshotai/kimi-k2.5', 'old-provider/fp8');

      final config = await ChatModeService.loadConfig(ChatMode.custom);
      expect(config.modelId, 'moonshotai/kimi-k3');
      expect(config.providerSlug, '');

      // Stored, so the move happens once.
      ModelCacheService.debugClearMemo();
      final again = await ChatModeService.loadConfig(ChatMode.custom);
      expect(again.modelId, 'moonshotai/kimi-k3');
    });

    test('a gone model with no successor gets the mode default', () async {
      await ModelCacheService.saveAvailableModels([
        {'id': 'z-ai/glm-5.3-flash'},
      ]);
      await storeCustom('old/unknown', 'old-provider/fp8');

      final config = await ChatModeService.loadConfig(ChatMode.custom);
      expect(config.modelId, ChatModeService.defaultModelId);
      expect(config.providerSlug, ChatModeService.defaultProviderSlug);
    });

    test('a served model is left alone', () async {
      await ModelCacheService.saveAvailableModels([
        {'id': 'moonshotai/kimi-k3'},
      ]);
      await storeCustom('moonshotai/kimi-k3', 'some/provider');

      final config = await ChatModeService.loadConfig(ChatMode.custom);
      expect(config.modelId, 'moonshotai/kimi-k3');
      expect(config.providerSlug, 'some/provider');
    });
  });

  group('currentModelId (CHAT-360)', () {
    final catalog = <Map<String, dynamic>>[
      {
        'id': 'deepseek/deepseek-v4.1-flash-1017',
        'replaces': [
          'deepseek/deepseek-v4.1-flash',
          'DeepSeek/DeepSeek-V4-Flash',
        ],
      },
      {'id': 'z-ai/glm-5.3-flash'},
    ];

    test('a retired id becomes the model that serves it, by id', () {
      final successors = retiredModelSuccessors(catalog);
      expect(
        currentModelId('deepseek/deepseek-v4.1-flash', successors),
        'deepseek/deepseek-v4.1-flash-1017',
      );
      expect(
        currentModelId('deepseek/deepseek-v4-flash', successors),
        'deepseek/deepseek-v4.1-flash-1017',
      );
    });

    test('a served or unknown id stays itself, with no default', () {
      final successors = retiredModelSuccessors(catalog);
      expect(
        currentModelId('z-ai/glm-5.3-flash', successors),
        'z-ai/glm-5.3-flash',
      );
      expect(currentModelId('old/unknown', successors), 'old/unknown');
      expect(retiredModelSuccessors(const []), isEmpty);
    });
  });

  group('planPinRepairs', () {
    const auto = '__auto__';
    const flash = 'deepseek/deepseek-v4.1-flash-1017';
    const retired = 'deepseek/deepseek-v4.1-flash';
    Map<String, dynamic> model(
      String id,
      List<String> slugs, {
      List? replaces,
    }) => <String, dynamic>{
      'id': id,
      'providers': [
        for (final s in slugs) {'slug': s},
      ],
      'replaces': ?replaces,
    };
    final catalog = <Map<String, dynamic>>[
      model(flash, ['relace', 'runanywhere/serverless'], replaces: [retired]),
      model('z-ai/glm-5.3-flash', ['fireworks/serverless']),
      model('partial/no-providers', []),
    ];

    // The owner's account, 2026-12-21 02:51 UTC: the successor's own pin
    // (relace/fp4) was gone from the catalog, the retired pin's provider was
    // not. The old code deleted both rows and the model fell out of the menu.
    test('never clears the successor; a gone provider moves, not vanishes', () {
      final plan = planPinRepairs(catalog, {
        flash: 'relace/fp4',
        retired: 'runanywhere/serverless',
        'z-ai/glm-5.3-flash': 'fireworks/serverless',
      }, autoSlug: auto);
      expect(plan.clear, [retired]);
      expect(plan.save, {flash: 'runanywhere/serverless'});
    });

    test('a successor with a valid own pin keeps it', () {
      final plan = planPinRepairs(catalog, {
        flash: 'relace',
        retired: 'runanywhere/serverless',
      }, autoSlug: auto);
      expect(plan.clear, [retired]);
      expect(plan.save, isEmpty);
    });

    test('a retired pin alone pins the successor, to Auto if not served', () {
      expect(
        planPinRepairs(catalog, {retired: 'gone/x'}, autoSlug: auto).save,
        {flash: auto},
      );
      expect(
        planPinRepairs(catalog, {retired: 'relace'}, autoSlug: auto).save,
        {flash: 'relace'},
      );
    });

    test('a gone provider goes to Auto; Auto, unknown and unpinned stay', () {
      final plan = planPinRepairs(catalog, {
        'z-ai/glm-5.3-flash': 'gone/provider',
        flash: auto,
        'not/in-catalog': 'x',
        'partial/no-providers': 'y',
        'unpinned/model': '',
      }, autoSlug: auto);
      expect(plan.clear, isEmpty);
      expect(plan.save, {'z-ai/glm-5.3-flash': auto});
    });

    test('an empty catalog changes nothing', () {
      final plan = planPinRepairs(const [], {
        flash: 'x',
        retired: 'y',
      }, autoSlug: auto);
      expect(plan.save, isEmpty);
      expect(plan.clear, isEmpty);
    });
  });
}
