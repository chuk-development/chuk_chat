import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'package:chuk_chat/core/network/http_status_error.dart';
import 'package:chuk_chat/core/network/browser_user_agent.dart';

typedef RouteGeometry = ({
  List<LatLng> points,
  double? distanceMeters,
  double? durationSeconds,
});

/// Shared by the route tool, the preview and the full-screen map.
/// OSRM and GeoJSON both put longitude first.
abstract final class MapRouteService {
  static Uri routeUri(
    LatLng from,
    LatLng to, {
    String profile = 'driving',
    bool steps = false,
  }) {
    final query = steps
        ? 'overview=false&steps=true&alternatives=false'
        : 'overview=full&geometries=geojson';
    return Uri.parse(
      'https://router.project-osrm.org/route/v1/$profile/'
      '${from.longitude},${from.latitude};${to.longitude},${to.latitude}?$query',
    );
  }

  static Future<RouteGeometry> geometry(LatLng from, LatLng to) async {
    final response = await http
        .get(
          routeUri(from, to),
          headers: const {
            'Accept': 'application/json',
            'User-Agent': kBrowserUserAgent,
          },
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw HttpStatusError(response.statusCode, where: 'route lookup');
    }
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data case {'routes': [final Map route, ...]}) {
      if (route['geometry'] case {'coordinates': final List coords}) {
        final points = <LatLng>[
          for (final c in coords)
            if (c case [num lon, num lat, ...]
                when lon.abs() <= 180 && lat.abs() <= 90)
              LatLng(lat.toDouble(), lon.toDouble()),
        ];
        if (points.length >= 2) {
          return (
            points: points,
            distanceMeters: _measurement(route['distance']),
            durationSeconds: _measurement(route['duration']),
          );
        }
      }
    }
    throw const FormatException('Route geometry missing');
  }

  static double? _measurement(Object? value) =>
      value is num && value.isFinite && value >= 0 ? value.toDouble() : null;
}
