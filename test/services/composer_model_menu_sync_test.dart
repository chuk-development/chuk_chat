// The composer's model menu must follow the model screen at once.
//
// Bug (2026-11-03): a model enabled in the settings (provider set to Auto)
// was missing from the composer's menu. The menu list was only rebuilt when
// the model screen was opened from the composer itself, so after a change
// through the settings it stayed stale until some unrelated action. The
// refresh event that every provider change fires now rebuilds it.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/model_selection/model_selection_events.dart';
import 'package:chuk_chat/features/chat/controllers/chat_model_selection_mixin.dart';
import 'package:chuk_chat/features/chat/controllers/model_provider_resolution_mixin.dart';
import 'package:chuk_chat/features/chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_cache_service.dart';
import 'package:chuk_chat/features/settings/services/user_preferences_service.dart';
import 'package:chuk_chat/features/model_selection/widgets/model_selection_dropdown.dart'
    show kAutoCheapestProviderSlug;

import '../support/kv_cache_test_env.dart';

const String _flash = 'deepseek/deepseek-v4.1-flash-1017';
const String _glm = 'z-ai/glm-5.3-flash';

class _Composer extends StatefulWidget {
  const _Composer({super.key});
  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer>
    with ModelProviderResolutionMixin, ChatModelSelectionMixin {
  int menuRebuilds = 0;

  @override
  String? get activeChatId => null;

  @override
  Future<void> refreshPickedModels() async => menuRebuilds++;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Same mixin, with the real [applyPickedModels] reachable.
class _RealMenu extends StatefulWidget {
  const _RealMenu({super.key});
  @override
  State<_RealMenu> createState() => _RealMenuState();
}

class _RealMenuState extends State<_RealMenu>
    with ModelProviderResolutionMixin, ChatModelSelectionMixin {
  @override
  String? get activeChatId => null;

  // Reads Supabase; the menu content is what is under test here.
  @override
  Future<void> refreshPickedModels() async {}

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// The catalogue the menu takes names from. Real disk IO, so call it inside
/// `tester.runAsync`.
Future<void> _seedCatalogue() =>
    ModelCacheService.saveAvailableModels(<Map<String, dynamic>>[
      <String, dynamic>{'id': _flash, 'name': 'DeepSeek: V4.1 Flash 1017'},
      <String, dynamic>{
        'id': 'z-ai/glm-5.3-flash',
        'name': 'Z.ai: GLM 5.3 Flash',
      },
    ]);

void main() {
  late Directory kv;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ChatModelSelectionService.instance.clearMemoryForTesting();
    kv = await useTempKvCache();
    ModelCacheService.debugClearMemo();
  });

  tearDown(() async => disposeTempKvCache(kv));

  testWidgets('a provider change rebuilds the composer menu', (tester) async {
    final key = GlobalKey<_ComposerState>();
    await tester.pumpWidget(MaterialApp(home: _Composer(key: key)));
    expect(key.currentState!.menuRebuilds, 0);

    // What the model screen does after the reader picks Auto.
    await UserPreferencesService.refreshModelSelections();
    await tester.pump();
    await tester.pump();

    expect(key.currentState!.menuRebuilds, 1);
  });

  testWidgets('a disposed composer stops listening', (tester) async {
    final key = GlobalKey<_ComposerState>();
    await tester.pumpWidget(MaterialApp(home: _Composer(key: key)));
    final state = key.currentState!;
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));

    ModelSelectionEventBus().notifyRefresh();
    await tester.pump();
    expect(state.menuRebuilds, 0);
  });

  testWidgets('a model pinned to Auto is in the menu, with its name', (
    tester,
  ) async {
    await tester.runAsync(() => _seedCatalogue());
    final key = GlobalKey<_RealMenuState>();
    await tester.pumpWidget(MaterialApp(home: _RealMenu(key: key)));

    await tester.runAsync(
      () => key.currentState!.applyPickedModels(<String, String>{
        _flash: kAutoCheapestProviderSlug,
      }),
    );
    await tester.pump();

    final picked = key.currentState!.pickedModels;
    final flash = picked.where((m) => m.id == _flash);
    expect(flash, hasLength(1));
    expect(flash.single.name, 'DeepSeek: V4.1 Flash 1017');
  });

  testWidgets('an unpinned model leaves the menu', (tester) async {
    await tester.runAsync(() => _seedCatalogue());
    final key = GlobalKey<_RealMenuState>();
    await tester.pumpWidget(MaterialApp(home: _RealMenu(key: key)));

    await tester.runAsync(
      () => key.currentState!.applyPickedModels(<String, String>{_glm: ''}),
    );
    await tester.pump();

    // Not Standard's model: that one always stays reachable.
    expect(key.currentState!.pickedModels.any((m) => m.id == _glm), isFalse);
  });

  // CHAT-360: the menu showed "DeepSeek V4.1 Flash 1017" and "Deepseek v4.1
  // Flash". The second was a pin on the retired `deepseek/deepseek-v4.1-flash`,
  // which the catalogue no longer lists (its successor 1017 `replaces` it), so
  // the menu printed the slug as a name next to the real model.
  testWidgets('a pin on a retired id collapses into its successor', (
    tester,
  ) async {
    await tester.runAsync(
      () => ModelCacheService.saveAvailableModels(<Map<String, dynamic>>[
        <String, dynamic>{
          'id': _flash,
          'name': 'DeepSeek: V4.1 Flash 1017',
          'replaces': <String>['deepseek/deepseek-v4.1-flash'],
        },
        <String, dynamic>{'id': _glm, 'name': 'Z.ai: GLM 5.3 Flash'},
        <String, dynamic>{
          'id': 'qwen/qwen3.8-27b',
          'name': 'Qwen: Qwen3.8 27B',
        },
      ]),
    );
    final key = GlobalKey<_RealMenuState>();
    await tester.pumpWidget(MaterialApp(home: _RealMenu(key: key)));

    await tester.runAsync(
      () => key.currentState!.applyPickedModels(<String, String>{
        _flash: 'relace/fp4',
        'deepseek/deepseek-v4.1-flash': 'runanywhere/serverless',
        'gone/never-served': 'some/provider',
      }),
    );
    await tester.pump();

    final state = key.currentState!;
    final ids = state.pickedModels.map((m) => m.id).toList();
    expect(ids.where((id) => id == _flash), hasLength(1));
    expect(ids, isNot(contains('deepseek/deepseek-v4.1-flash')));
    // A pin on a model the catalogue does not serve at all is not a row.
    expect(ids, isNot(contains('gone/never-served')));
    // The successor keeps its own provider, not the retired id's.
    expect(
      state.pickedModels.firstWhere((m) => m.id == _flash).providerSlug,
      'relace/fp4',
    );
    // Everything else the catalogue serves is offered below.
    expect(state.otherModels.map((m) => m.id), contains('qwen/qwen3.8-27b'));
    expect(state.otherModels.map((m) => m.id), isNot(contains(_flash)));
    // A saved selection of the retired id marks the successor's row.
    expect(state.menuModelId('deepseek/deepseek-v4.1-flash'), _flash);
  });

  testWidgets('a pin on only the retired id lists the successor once', (
    tester,
  ) async {
    await tester.runAsync(
      () => ModelCacheService.saveAvailableModels(<Map<String, dynamic>>[
        <String, dynamic>{
          'id': _flash,
          'name': 'DeepSeek: V4.1 Flash 1017',
          'replaces': <String>['deepseek/deepseek-v4.1-flash'],
        },
      ]),
    );
    final key = GlobalKey<_RealMenuState>();
    await tester.pumpWidget(MaterialApp(home: _RealMenu(key: key)));
    await tester.runAsync(
      () => key.currentState!.applyPickedModels(<String, String>{
        'deepseek/deepseek-v4.1-flash': 'runanywhere/serverless',
      }),
    );
    await tester.pump();

    final flash = key.currentState!.pickedModels.where((m) => m.id == _flash);
    expect(flash, hasLength(1));
    expect(flash.single.name, 'DeepSeek: V4.1 Flash 1017');
    expect(flash.single.providerSlug, isEmpty);
  });

  // CHAT-360 follow-up: a pinned model stays under "Your models" even when
  // Standard runs the same model; the old menu listed it there too.
  testWidgets('a pin on the model Standard runs stays a picked row', (
    tester,
  ) async {
    const standardModel = 'deepseek/deepseek-v4.1-flash-1214';
    await tester.runAsync(
      () => ModelCacheService.saveAvailableModels(<Map<String, dynamic>>[
        <String, dynamic>{'id': _flash, 'name': 'DeepSeek: V4.1 Flash 1017'},
        <String, dynamic>{
          'id': standardModel,
          'name': 'DeepSeek: V4.1 Flash 1214',
        },
        <String, dynamic>{'id': _glm, 'name': 'Z.ai: GLM 5.3 Flash'},
      ]),
    );
    final key = GlobalKey<_RealMenuState>();
    await tester.pumpWidget(MaterialApp(home: _RealMenu(key: key)));
    await tester.runAsync(
      () => key.currentState!.applyPickedModels(<String, String>{
        _flash: 'runanywhere/serverless',
        standardModel: 'cloudflare',
        _glm: 'fireworks/serverless',
      }),
    );
    await tester.pump();

    final state = key.currentState!;
    expect(state.pickedModels.map((m) => m.id), <String>[
      _flash,
      standardModel,
      _glm,
    ]);
    expect(state.otherModels, isEmpty);
  });
}
