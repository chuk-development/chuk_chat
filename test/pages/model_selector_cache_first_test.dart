// The model page draws the stored catalogue in its first frame (CHAT-246).
//
// It used to show a spinner until its own `/v1/models_info` request came
// back. With the catalogue and the provider picks in memory the list is
// there in frame one, and the refresh runs behind it; a failed refresh
// leaves the list on screen.

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/model_selection/screens/model_selector_page.dart';
import 'package:chuk_chat/features/model_selection/services/model_cache_service.dart';
import 'package:chuk_chat/features/settings/services/user_preferences_service.dart';

Map<String, dynamic> _model(String id, String name) => <String, dynamic>{
  'id': id,
  'name': name,
  'description': 'A model for the test.',
  'providers': <Map<String, dynamic>>[
    <String, dynamic>{
      'slug': 'prov/$id',
      'name': 'Provider of $name',
      'pricing': <String, dynamic>{
        'prompt': 0.000001,
        'completion': 0.000002,
        'request': 0.0,
      },
    },
  ],
};

void main() {
  tearDown(() {
    ModelCacheService.debugClearMemo();
    UserPreferencesService.debugSeedProviderPreferences(<String, String>{});
  });

  testWidgets('the cached catalogue is on screen in the first frame', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    ModelCacheService.debugSeedMemo(<Map<String, dynamic>>[
      _model('lab/alpha', 'Alpha Model'),
      _model('lab/beta', 'Beta Model'),
    ]);
    UserPreferencesService.debugSeedProviderPreferences(<String, String>{
      'lab/alpha': 'prov/lab/alpha',
    });

    Widget app(Widget home) => MaterialApp(
      localizationsDelegates: const <LocalizationsDelegate<Object>>[
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );
    // The app is up with its translations loaded, as when the page opens.
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pump();

    // One frame of the page.
    await tester.pumpWidget(app(const ModelSelectorPage()));

    // Frame one: no spinner, the rows are there.
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('Alpha Model'), findsWidgets);
    expect(find.textContaining('Beta Model'), findsWidgets);

    // The refresh behind it cannot reach a server here; the list stays.
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('Alpha Model'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
