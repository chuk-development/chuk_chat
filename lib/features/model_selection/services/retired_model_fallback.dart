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

/// The writes that bring a reader's pins (model id → provider slug) in line
/// with [catalog], without ever unpinning a model the reader picked.
///
/// - A pin on a retired id is cleared, and its successor stays (or becomes)
///   pinned: its own pin when the catalog still serves that provider,
///   otherwise the retired pin's provider when the successor serves it,
///   otherwise [autoSlug].
/// - A pin whose provider the catalog no longer lists for that model is
///   moved to [autoSlug], not removed: the model stays in the reader's list
///   (CHAT-360, a vanished provider once wiped the `…-1017` pin).
/// - A model the catalog does not carry at all, or carries without any
///   provider, is left alone: that is no evidence the pin is wrong.
///
/// Only ids that are retired are ever in `clear`; a successor's own row is
/// only ever re-saved.
({Map<String, String> save, List<String> clear}) planPinRepairs(
  List<Map<String, dynamic>> catalog,
  Map<String, String> prefs, {
  required String autoSlug,
}) {
  final Map<String, Set<String>> served = <String, Set<String>>{
    for (final Map<String, dynamic> entry in catalog)
      if (entry['id'] case final String id)
        id: <String>{
          if (entry['providers'] case final List<dynamic> providers)
            for (final Object? p in providers)
              if (p is Map && p['slug'] is String) p['slug'] as String,
        },
  };
  final Map<String, String> successors = retiredModelSuccessors(catalog);

  bool valid(String id, String slug) =>
      slug == autoSlug || (served[id]?.contains(slug) ?? false);

  final Map<String, String> save = <String, String>{};
  final List<String> clear = <String>[];
  // Successor → providers its retired ids were pinned to, in prefs order.
  final Map<String, List<String>> inherited = <String, List<String>>{};

  prefs.forEach((String id, String rawSlug) {
    final String slug = rawSlug.trim();
    if (slug.isEmpty) return;
    final String current = currentModelId(id, successors);
    if (current != id && !served.containsKey(id)) {
      clear.add(id);
      inherited.putIfAbsent(current, () => <String>[]).add(slug);
    } else if ((served[id]?.isNotEmpty ?? false) && !valid(id, slug)) {
      // An entry without providers (a partial catalog) proves nothing.
      save[id] = autoSlug;
    }
  });

  inherited.forEach((String successor, List<String> slugs) {
    final String own = (prefs[successor] ?? '').trim();
    if (own.isNotEmpty && valid(successor, own)) return;
    save[successor] = slugs.firstWhere(
      (String slug) => valid(successor, slug),
      orElse: () => autoSlug,
    );
  });

  return (save: save, clear: clear);
}
