// lib/features/model_selection/services/retired_model_fallback.dart
//
// A saved model the server no longer serves. The server retires old models
// in one table (api_server `model_info/retired_models.py`) and tags each
// successor in `/v1/models_info` with `replaces: [<retired ids>]`. The app
// reads that tag here, so a mode that still points at a retired model moves
// to its successor instead of sending a request the server would refuse.

/// The model to use instead of [modelId], or null when [modelId] can stay.
///
/// - [catalog] empty (not loaded yet, offline first start): null. With no
///   catalog there is no evidence that the model is gone.
/// - [modelId] in [catalog]: null.
/// - A catalog entry lists [modelId] in `replaces`: that entry's id.
/// - Otherwise: [fallbackModelId], the mode's default.
String? replacementForRetiredModel(
  String modelId,
  List<Map<String, dynamic>> catalog, {
  required String fallbackModelId,
}) {
  final String wanted = modelId.trim().toLowerCase();
  if (wanted.isEmpty || catalog.isEmpty) return null;
  String? successor;
  for (final Map<String, dynamic> entry in catalog) {
    final Object? id = entry['id'];
    if (id is! String) continue;
    if (id.toLowerCase() == wanted) return null;
    final Object? replaces = entry['replaces'];
    if (successor == null &&
        replaces is List &&
        replaces.any((r) => r is String && r.toLowerCase() == wanted)) {
      successor = id;
    }
  }
  return successor ?? fallbackModelId;
}

/// Retired id (lower case) → the catalog model that serves it now, read
/// from every entry's `replaces` tag. Empty when [catalog] is.
Map<String, String> retiredModelSuccessors(List<Map<String, dynamic>> catalog) {
  final Map<String, String> successors = <String, String>{};
  for (final Map<String, dynamic> entry in catalog) {
    final Object? id = entry['id'];
    final Object? replaces = entry['replaces'];
    if (id is! String || replaces is! List) continue;
    for (final Object? retired in replaces) {
      if (retired is String && retired.trim().isNotEmpty) {
        successors.putIfAbsent(retired.trim().toLowerCase(), () => id);
      }
    }
  }
  return successors;
}

/// [modelId] as the catalog knows it today: its successor when it is
/// retired, else [modelId] unchanged. Unlike [replacementForRetiredModel]
/// this never falls back to a default; an id nobody replaced stays itself.
String currentModelId(String modelId, Map<String, String> successors) =>
    successors[modelId.trim().toLowerCase()] ?? modelId;
