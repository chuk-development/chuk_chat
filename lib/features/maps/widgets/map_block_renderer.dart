// lib/features/maps/widgets/map_block_renderer.dart
//
// Parses and renders <map> blocks embedded in AI message text.
// The AI writes JSON inside <map>...</map> tags as part of its response.

import 'dart:math';

import 'package:flutter/material.dart';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/features/maps/screens/fullscreen_map_page.dart';
import 'package:chuk_chat/core/data/input_validator.dart';
import 'package:chuk_chat/core/errors/user_error.dart';
import 'package:chuk_chat/features/maps/widgets/route_map_widget.dart';
import 'package:chuk_chat/core/data/json_helpers.dart';
import 'package:chuk_chat/features/maps/map_features.dart';
import 'package:chuk_chat/features/maps/map_geometry.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/features/maps/widgets/map_features_block.dart';
import 'package:chuk_chat/features/maps/widgets/map_tiles.dart';

/// Regex to find <map> blocks in message content.
final RegExp mapBlockRegex = RegExp(r'<map>([\s\S]*?)</map>', multiLine: true);

/// Returns true if [content] contains at least one <map> block.
bool hasMapBlocks(String content) => content.contains('<map>');

/// A segment of message content — either plain text or a map block.
class MapContentSegment {
  final bool isMap;
  final String content;

  const MapContentSegment._(this.isMap, this.content);
  factory MapContentSegment.text(String text) =>
      MapContentSegment._(false, text);
  factory MapContentSegment.map(String json) => MapContentSegment._(true, json);
}

/// Renders a single <map> JSON block as a Flutter widget.
class MapBlockWidget extends StatelessWidget {
  final String jsonString;

  const MapBlockWidget({super.key, required this.jsonString});

  @override
  Widget build(BuildContext context) {
    try {
      final parsed = tryParseLenientJson(jsonString);
      if (parsed is! Map<String, dynamic>) {
        throw FormatException(
          'Expected JSON object, got ${parsed.runtimeType}',
        );
      }
      final data = parsed;
      // Lines, areas and named roads (closures, roadworks, detours).
      if (isFeaturesMap(data)) return MapFeaturesBlock(data: data);
      if (data['type'] == 'route') return _RouteMapBlock(data: data);
      final places = data['type'] == 'places';
      final raw = data[places ? 'places' : 'markers'];
      if (raw is! List) return const SizedBox.shrink();
      final items = _filterValidCoordItems(raw);
      if (items.isEmpty) return const SizedBox.shrink();
      return _PointMapBlock(
        title: _text(data['title']),
        items: items,
        showPlaces: places,
      );
    } catch (e, st) {
      logUserError(e, st, 'map block');
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.errorContainer
              .withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          // Never the parser's text on screen (CHAT-434).
          'This map could not be drawn. The map data in the answer is '
          'broken.',
          style: TextStyle(
            fontSize: 11,
            color: Theme.of(context).colorScheme.error,
          ),
        ),
      );
    }
  }
}

// ──────────────────────────────────────────────────────────
// Shared helpers
// ──────────────────────────────────────────────────────────

String? _text(Object? value) =>
    value is String || value is num ? value.toString() : null;

double? _number(Object? value) {
  final n = value is num
      ? value.toDouble()
      : double.tryParse(_text(value) ?? '');
  return n != null && n.isFinite ? n : null;
}

LatLng? _point(Map<String, dynamic> item) {
  final lat = _number(item['lat']);
  final lon = _number(item['lon']);
  if (lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180) {
    return null;
  }
  return LatLng(lat, lon);
}

/// Drops repeated places / markers from one block. A multi-pass answer often
/// lists the same restaurant twice — once per tool round — which put the same
/// pin and the same card on screen twice.
///
/// Two entries are the same when they carry the same name (case-insensitive)
/// AND sit at the same coordinates to five decimals (~1 m); when neither is
/// named, the coordinates alone decide. So a chain's two branches with one
/// name stay separate — merging them by name would drop a marker — while the
/// same place returned twice at one spot folds into one. The first entry wins
/// and the later copy only fills fields the first one is missing, so a
/// duplicate that carries the phone number is not thrown away.
List<Map<String, dynamic>> _filterValidCoordItems(List<dynamic> items) {
  final byKey = <(String, String, String), Map<String, dynamic>>{};
  for (final item in items.whereType<Map<String, dynamic>>()) {
    final point = _point(item);
    if (point == null) continue;
    final name = _text(item['name']) ?? _text(item['label']) ?? '';
    final key = (
      name.trim().toLowerCase(),
      point.latitude.toStringAsFixed(5),
      point.longitude.toStringAsFixed(5),
    );
    // Normalize once for the preview and the full-screen details page.
    final entry = byKey.putIfAbsent(
      key,
      () => {'lat': point.latitude, 'lon': point.longitude},
    );
    item.forEach((field, value) {
      final present = entry[field];
      if (present != null &&
          (present is! String || present.trim().isNotEmpty)) {
        return;
      }
      final normalized = switch (field) {
        'rating' => _number(value),
        'review_count' => _number(value)?.toInt(),
        'name' ||
        'label' ||
        'phone' ||
        'website' ||
        'opening_hours' ||
        'address' ||
        'cuisine' ||
        'price_range' ||
        'description' => _text(value),
        _ => value,
      };
      if (normalized != null) entry[field] = normalized;
    });
  }
  return byKey.values.toList();
}

@visibleForTesting
List<Map<String, dynamic>> debugFilterAndDedupeCoordItems(
  List<dynamic>? items,
) => _filterValidCoordItems(items ?? const []);

double _mapPreviewHeight(BuildContext context) {
  final h = MediaQuery.of(context).size.height;
  if (h < 600) return 180;
  if (h < 800) return 220;
  return 260;
}

double _calculateZoom(List<double> lats, List<double> lons) {
  if (lats.length <= 1) return 14;
  final latSpan = lats.reduce(max) - lats.reduce(min);
  final lonSpan = lons.reduce(max) - lons.reduce(min);
  final maxSpan = max(latSpan, lonSpan);

  if (maxSpan < 0.005) return 16;
  if (maxSpan < 0.01) return 15;
  if (maxSpan < 0.02) return 14;
  if (maxSpan < 0.05) return 13;
  if (maxSpan < 0.1) return 12;
  if (maxSpan < 0.3) return 11;
  if (maxSpan < 0.5) return 10;
  if (maxSpan < 1.0) return 9;
  return 8;
}

double _calculateRouteZoom(
  double fromLat,
  double fromLon,
  double toLat,
  double toLon,
) {
  final latSpan = (fromLat - toLat).abs();
  final lonSpan = (fromLon - toLon).abs();
  final spanMax = max(latSpan, lonSpan);

  if (spanMax < 0.003) return 14;
  if (spanMax < 0.008) return 13;
  if (spanMax < 0.02) return 12;
  if (spanMax < 0.05) return 11;
  if (spanMax < 0.1) return 10;
  if (spanMax < 0.3) return 9;
  if (spanMax < 0.5) return 8;
  if (spanMax < 1.0) return 7;
  if (spanMax < 2.0) return 6;
  return 5;
}

MapOptions _buildMapOptions({
  required LatLng center,
  required double zoom,
  List<LatLng>? fitPoints,
}) {
  if (fitPoints != null && hasPointSpread(fitPoints)) {
    return MapOptions(
      maxZoom: kMapMaxZoom,
      initialCameraFit: CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(fitPoints),
        padding: const EdgeInsets.all(44),
      ),
    );
  }
  return MapOptions(
    maxZoom: kMapMaxZoom,
    initialCenter: center,
    initialZoom: zoom,
  );
}

void _openFullscreenMap(
  BuildContext context, {
  required LatLng center,
  required double zoom,
  String? title,
  List<Map<String, dynamic>>? places,
  List<Map<String, dynamic>>? markers,
  List<LatLng>? fitPoints,
  double? routeFromLat,
  double? routeFromLon,
  double? routeToLat,
  double? routeToLon,
  String? routeFromLabel,
  String? routeToLabel,
  int? initialSelectedPlaceIndex,
}) {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (ctx) => FullscreenMapPage(
        center: center,
        zoom: zoom,
        title: title ?? 'Map',
        places: places,
        markers: markers,
        fitPoints: fitPoints,
        routeFromLat: routeFromLat,
        routeFromLon: routeFromLon,
        routeToLat: routeToLat,
        routeToLon: routeToLon,
        routeFromLabel: routeFromLabel,
        routeToLabel: routeToLabel,
        initialSelectedPlaceIndex: initialSelectedPlaceIndex,
      ),
    ),
  );
}

Widget _buildMapPreview(
  BuildContext context, {
  required LatLng center,
  required double zoom,
  required List<Widget> mapChildren,
  required List<LatLng> fitPoints,
  required VoidCallback onTap,
}) {
  final height = _mapPreviewHeight(context);
  return GestureDetector(
    onTap: onTap,
    child: SizedBox(
      height: height,
      child: Stack(
        children: [
          AbsorbPointer(
            child: FlutterMap(
              options: _buildMapOptions(
                center: center,
                zoom: zoom,
                fitPoints: fitPoints,
              ),
              children: mapChildren,
            ),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon(Icons.touch_app, color: Colors.white70, size: 16),
                  SizedBox(width: 4),
                  Text(
                    'Tap to explore',
                    style: TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

// ──────────────────────────────────────────────────────────
// Place cards and plain markers use the same camera and preview.
// ──────────────────────────────────────────────────────────

class _PointMapBlock extends StatelessWidget {
  const _PointMapBlock({
    required this.items,
    required this.showPlaces,
    this.title,
  });
  final List<Map<String, dynamic>> items;
  final bool showPlaces;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final points = [
      for (final item in items)
        LatLng(item['lat'] as double, item['lon'] as double),
    ];
    final lats = points.map((p) => p.latitude).toList();
    final lons = points.map((p) => p.longitude).toList();
    final center = LatLng(
      lats.reduce((a, b) => a + b) / points.length,
      lons.reduce((a, b) => a + b) / points.length,
    );
    final zoom = _calculateZoom(lats, lons);
    final mapLayers = <Widget>[
      buildBaseTileLayer(),
      MarkerLayer(
        markers: showPlaces ? _placeMarkers(points) : _markers(points),
      ),
    ];

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant
              .withValues(alpha: 0.3),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title case final title?)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
          _buildMapPreview(
            context,
            center: center,
            zoom: zoom,
            mapChildren: mapLayers,
            fitPoints: points,
            onTap: () => _openFullscreenMap(
              context,
              center: center,
              zoom: zoom,
              title: title,
              places: showPlaces ? items : null,
              markers: showPlaces ? null : items,
              fitPoints: points,
            ),
          ),
          if (showPlaces) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
              child: Text(
                '${items.length} results',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            ...List.generate(
              min(10, items.length),
              (i) => _PlaceCard(
                place: items[i],
                number: i + 1,
                onShowOnMap: () {
                  _openFullscreenMap(
                    context,
                    center: points[i],
                    zoom: zoom < 15 ? 15 : zoom,
                    title: title,
                    places: items,
                    fitPoints: points,
                    initialSelectedPlaceIndex: i,
                  );
                },
              ),
            ),
            if (items.length > 10)
              Padding(
                padding: const EdgeInsets.all(10),
                child: Text(
                  '... and ${items.length - 10} more',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }

  List<Marker> _markers(List<LatLng> points) {
    return List.generate(points.length, (i) {
      final label = items[i]['label'] as String? ?? '';
      return Marker(
        point: points[i],
        width: 140,
        height: 48,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (label.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  label,
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            const AppIcon(Icons.location_on, color: Colors.redAccent, size: 26),
          ],
        ),
      );
    });
  }

  List<Marker> _placeMarkers(List<LatLng> points) {
    return List.generate(points.length, (i) {
      final name = items[i]['name'] as String? ?? '';
      return Marker(
        point: points[i],
        width: 150,
        height: 52,
        alignment: Alignment.bottomCenter,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (name.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: Colors.redAccent.shade700,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.5),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black54,
                    blurRadius: 3,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Text(
                '${i + 1}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}

// ──────────────────────────────────────────────────────────
// Place card (used by places map)
// ──────────────────────────────────────────────────────────

class _PlaceCard extends StatelessWidget {
  final Map<String, dynamic> place;
  final int number;
  final VoidCallback? onShowOnMap;

  const _PlaceCard({
    required this.place,
    required this.number,
    this.onShowOnMap,
  });

  @override
  Widget build(BuildContext context) {
    final name = place['name'] as String? ?? 'Unknown';
    final cuisine = place['cuisine'] as String?;
    final phone = place['phone'] as String?;
    final website = place['website'] as String?;
    final hours = place['opening_hours'] as String?;
    final address = place['address'] as String?;
    final rating = place['rating'] as double?;
    final reviewCount = place['review_count'] as int?;
    final priceRange = place['price_range'] as String?;
    final description = place['description'] as String?;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onShowOnMap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant
                  .withValues(alpha: 0.3),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: Colors.redAccent.shade700,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '$number',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      name,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                  if (onShowOnMap != null)
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: onShowOnMap,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: AppIcon(
                            Icons.map,
                            size: 22,
                            color: Colors.blue.shade300,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (rating != null || cuisine != null || priceRange != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: [
                      if (rating != null) ...[
                        _buildStarRating(rating),
                        const SizedBox(width: 4),
                        Text(
                          rating.toStringAsFixed(1),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.amber.shade300,
                          ),
                        ),
                        if (reviewCount != null) ...[
                          const SizedBox(width: 3),
                          Text(
                            '($reviewCount)',
                            style: TextStyle(
                              fontSize: 11,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (cuisine != null || priceRange != null)
                          const SizedBox(width: 8),
                      ],
                      if (priceRange != null) ...[
                        Text(
                          priceRange,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Colors.green.shade300,
                          ),
                        ),
                        if (cuisine != null) const SizedBox(width: 8),
                      ],
                      if (cuisine != null)
                        Flexible(
                          child: Text(
                            cuisine,
                            style: TextStyle(
                              color: Colors.orange.shade200,
                              fontSize: 12,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ),
              if (address != null)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    address,
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              if (description != null && description.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    description,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.3,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              if (phone != null || hours != null || website != null)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Wrap(
                    spacing: 10,
                    children: [
                      if (phone != null)
                        () {
                          // AI-controlled input — validate before launching.
                          final uri = InputValidator.safeTelUri(phone);
                          return _buildInfoChip(
                            Icons.phone,
                            phone,
                            onTap: uri == null ? null : () => launchUrl(uri),
                          );
                        }(),
                      if (hours != null)
                        _buildInfoChip(Icons.access_time, hours),
                      if (website != null)
                        () {
                          // AI-controlled input — validate before launching.
                          final uri = InputValidator.safeHttpUri(website);
                          return _buildInfoChip(
                            Icons.language,
                            'Website',
                            onTap: uri == null ? null : () => launchUrl(uri),
                          );
                        }(),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInfoChip(IconData icon, String label, {VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(icon, size: 12, color: Colors.white54),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: onTap != null ? Colors.blue.shade300 : Colors.white54,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  static Widget _buildStarRating(double rating, {double size = 14}) {
    final clamped = rating.clamp(0.0, 5.0);
    final fullStars = clamped.floor();
    final hasHalf = (clamped - fullStars) >= 0.3;
    final emptyStars = 5 - fullStars - (hasHalf ? 1 : 0);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < fullStars; i++)
          AppIcon(Icons.star, size: size, color: Colors.amber.shade400),
        if (hasHalf)
          AppIcon(Icons.star_half, size: size, color: Colors.amber.shade400),
        for (int i = 0; i < emptyStars; i++)
          AppIcon(Icons.star_border, size: size, color: Colors.amber.shade700),
      ],
    );
  }
}

// ──────────────────────────────────────────────────────────
// Route map
// ──────────────────────────────────────────────────────────

class _RouteMapBlock extends StatelessWidget {
  final Map<String, dynamic> data;

  const _RouteMapBlock({required this.data});

  @override
  Widget build(BuildContext context) {
    final from = data['from'];
    final to = data['to'];
    if (from is! Map<String, dynamic> || to is! Map<String, dynamic>) {
      return const SizedBox.shrink();
    }
    final start = _point(from);
    final end = _point(to);
    if (start == null || end == null) return const SizedBox.shrink();

    final distKm = _text(data['distance_km']) ?? '?';
    final durMin = _text(data['duration_min']) ?? '?';
    final rawSteps = data['steps'];
    final steps = rawSteps is List
        ? rawSteps.whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    final fromLat = start.latitude;
    final fromLon = start.longitude;
    final toLat = end.latitude;
    final toLon = end.longitude;
    final fromLabel = _text(from['label']) ?? 'Start';
    final toLabel = _text(to['label']) ?? 'Destination';

    final centerLat = (fromLat + toLat) / 2;
    final centerLon = (fromLon + toLon) / 2;
    final routeZoom = _calculateRouteZoom(fromLat, fromLon, toLat, toLon);
    final routeTitle = '$fromLabel → $toLabel';
    final mapHeight = _mapPreviewHeight(context);

    return RouteMapWidget(
      key: ValueKey((start, end)),
      fromLat: fromLat,
      fromLon: fromLon,
      toLat: toLat,
      toLon: toLon,
      fromLabel: fromLabel,
      toLabel: toLabel,
      distKm: distKm,
      durMin: durMin,
      routeTitle: routeTitle,
      centerLat: centerLat,
      centerLon: centerLon,
      zoom: routeZoom,
      steps: steps,
      mapHeight: mapHeight,
      onTapFullscreen: () {
        final fitPoints = [LatLng(fromLat, fromLon), LatLng(toLat, toLon)];
        _openFullscreenMap(
          context,
          center: LatLng(centerLat, centerLon),
          zoom: routeZoom,
          title: routeTitle,
          fitPoints: fitPoints,
          routeFromLat: fromLat,
          routeFromLon: fromLon,
          routeToLat: toLat,
          routeToLon: toLon,
          routeFromLabel: fromLabel,
          routeToLabel: toLabel,
        );
      },
    );
  }
}
