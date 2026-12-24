// lib/features/home/services/home_weather.dart
//
// The data of the built-in weather widget (docs/HOME_HTML.md §9).
//
// The widget's state holds only the place and the last weather of it:
//   {"location": "Kiel, Germany", "weather": {<card map>},
//    "weather_for": "Kiel, Germany", "fetched_at": "<UTC ISO time>"}
//
// The app, never the page, loads the weather: when Home opens and the data
// is older than [kHomeWeatherMaxAge]. A failed load keeps the old data and
// waits for the next opening (or the next hour): no retry loop.

import 'dart:async';

import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/core/network/api_config_service.dart';
import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/services/home_controller.dart';
import 'package:chuk_chat/features/tools/handlers/weather_tools.dart';

/// Older data is loaded again when Home opens.
const Duration kHomeWeatherMaxAge = Duration(minutes: 60);

/// The weather of a place as the `<weather>` card map, or null.
typedef HomeWeatherFetch = Future<Map<String, dynamic>?> Function(
  String location,
);

/// The place of a weather widget's [state], or ''.
String homeWeatherPlace(Map<String, dynamic> state) {
  final Object? v = state['location'];
  return v is String ? v.trim() : '';
}

/// The stored weather, or null when there is none for the current place.
Map<String, dynamic>? homeWeatherData(Map<String, dynamic> state) {
  final Object? data = state['weather'];
  if (data is! Map || state['weather_for'] != homeWeatherPlace(state)) {
    return null;
  }
  return Map<String, dynamic>.from(data);
}

/// When the stored weather was loaded.
DateTime? homeWeatherFetchedAt(Map<String, dynamic> state) {
  final Object? at = state['fetched_at'];
  return at is String ? DateTime.tryParse(at)?.toUtc() : null;
}

/// Whether the weather in [state] has to be loaded (again).
bool homeWeatherIsStale(Map<String, dynamic> state, DateTime now) {
  if (homeWeatherPlace(state).isEmpty) return false;
  final DateTime? at = homeWeatherFetchedAt(state);
  if (at == null || homeWeatherData(state) == null) return true;
  // The absolute age: a time from a device with a wrong clock ends too.
  return now.toUtc().difference(at).abs() >= kHomeWeatherMaxAge;
}

/// The same authenticated call as the `weather` tool.
Future<Map<String, dynamic>?> _fetchFromServer(String location) {
  final String? token = SupabaseService.isInitialized
      ? SupabaseService.auth.currentSession?.accessToken
      : null;
  if (token == null) return Future<Map<String, dynamic>?>.value();
  return fetchWeatherCard(
    serverHttpUrl: ApiConfigService.apiBaseUrl,
    serverHeaders: <String, String>{'Authorization': 'Bearer $token'},
    location: location,
  );
}

class HomeWeatherRefresher {
  HomeWeatherRefresher(
    this._controller, {
    HomeWeatherFetch? fetch,
    DateTime Function()? clock,
  }) : _fetch = fetch ?? _fetchFromServer,
       _clock = clock ?? DateTime.now;

  /// The one refresher of [controller], so two callers never load twice.
  static HomeWeatherRefresher of(HomeController controller) =>
      _shared[controller] ??= HomeWeatherRefresher(controller);
  static final Expando<HomeWeatherRefresher> _shared =
      Expando<HomeWeatherRefresher>();

  final HomeController _controller;
  final HomeWeatherFetch _fetch;
  final DateTime Function() _clock;

  /// The last try per place, and the places being loaded now.
  final Map<String, DateTime> _tried = <String, DateTime>{};
  final Set<String> _running = <String>{};

  /// Loads what is stale. [opening] allows one new try per place even when
  /// the last one failed less than an hour ago. Never throws.
  Future<void> refresh({bool opening = false}) async {
    final DateTime now = _clock();
    final Set<String> places = <String>{
      for (final HomeWidget w in _controller.document.widgets)
        if (w.isWeather && homeWeatherIsStale(w.state, now))
          homeWeatherPlace(w.state),
    };
    await Future.wait(<Future<void>>[
      for (final String place in places)
        if (opening || _mayTry(place, now)) _load(place, now),
    ]);
  }

  bool _mayTry(String place, DateTime now) {
    final DateTime? last = _tried[place];
    return last == null || now.difference(last) >= kHomeWeatherMaxAge;
  }

  Future<void> _load(String place, DateTime now) async {
    if (!_running.add(place)) return;
    _tried[place] = now;
    try {
      final Map<String, dynamic>? data = await _fetch(place);
      if (data == null) return;
      final String at = _clock().toUtc().toIso8601String();
      // The document may have changed while the call ran.
      for (final HomeWidget w in _controller.document.widgets) {
        if (!w.isWeather || homeWeatherPlace(w.state) != place) continue;
        _controller.setWidgetState(w.id, <String, dynamic>{
          'location': place,
          'weather': data,
          'weather_for': place,
          'fetched_at': at,
        });
      }
    } catch (_) {
      // Offline: the old weather stays, with its time.
    } finally {
      _running.remove(place);
    }
  }
}

/// Puts the weather of [location] on Home (the "Add to Home" button of the
/// weather page). Returns false when it is there already. Throws
/// [HomeValidationError] or [HomeRemoteError] when it cannot be stored.
Future<bool> addWeatherToHome(
  String location, {
  HomeSize size = HomeSize.full,
  HomeController? controller,
  HomeWeatherRefresher? refresher,
}) async {
  final HomeController home = controller ?? HomeController.instance;
  final String place = location.trim();
  await home.refresh();
  final Set<String> ids = <String>{};
  for (final HomeWidget w in home.document.widgets) {
    ids.add(w.id);
    if (w.isWeather &&
        homeWeatherPlace(w.state).toLowerCase() == place.toLowerCase()) {
      return false;
    }
  }
  String id = 'weather';
  for (int n = 2; ids.contains(id); n++) {
    id = 'weather-$n';
  }
  await home.applyOps(<Map<String, dynamic>>[
    <String, dynamic>{
      'op': 'set_widget',
      'builtin': 'weather',
      'id': id,
      'location': place,
      'size': size.name,
    },
  ]);
  unawaited((refresher ?? HomeWeatherRefresher.of(home)).refresh());
  return true;
}
