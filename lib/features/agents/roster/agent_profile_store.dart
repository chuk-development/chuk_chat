/// The display profile of an agent: its picture, its accent colour, its role
/// line and its standing brief, as the user set them in this app.
///
/// ## Why this is a store of its own
///
/// The roster ([AgentRosterSource]) is deliberately not persisted: the durable
/// roster lives on the host, and the wire carries only ids and NAMES
/// (`agent_create` / `agent_rename` / `agent_list`, see docs/WIRE_CONTRACT.md).
/// A picture, a colour, a role line and a brief have no wire frame, so the host
/// can neither store nor return them. They are display data this app owns, and
/// this store is where they live — one JSON blob in `SharedPreferences`, keyed
/// by agent id.
///
/// So: editing an agent's NAME goes through the roster and reaches the host;
/// everything in here stays on this device until a frame exists for it. The
/// profile page says as much next to the fields it writes.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

// The picture is copied into the app's own support directory. Both imports are
// conditional so a web build still compiles: on web the stubs report "no file
// system" and [setPhotoFromFile] returns null.
import 'package:chuk_chat/core/platform/io_helper.dart';
import 'package:chuk_chat/core/files/path_provider_stub.dart'
    if (dart.library.io) 'package:path_provider/path_provider.dart';

/// One agent's display profile. Every field is optional: an agent with no
/// entry renders exactly as it did before this store existed.
/// The silhouette an agent's face is cut from. `expressive` is the automatic
/// one: it derives a shape from the agent id, which is what an agent gets
/// until the user picks. The rest are the shapes of the expressive family,
/// named so the user can choose one on purpose.
///
/// Values are persisted by name, and an unknown name reads back as null (=
/// automatic), so an older build simply falls back instead of breaking.
enum AgentAvatarShape {
  round,
  oval,
  roundedSquare,
  square,
  expressive,
  cookie,
  clover,
  flower,
  diamond,
  gem,
  triangle,
  burst,
}

@immutable
class AgentProfile {
  const AgentProfile({
    this.photoPath,
    this.colorValue,
    this.role,
    this.brief,
    this.shape,
    this.round,
  });

  /// The avatar figure: true is the round figure, null or false the square
  /// cube (the default).
  final bool? round;

  /// Null keeps the original stable expressive silhouette.
  final AgentAvatarShape? shape;

  /// Absolute path of the picture copied into the app's support directory.
  /// Null means "use the generated blob face".
  final String? photoPath;

  /// ARGB value of the accent the user picked for this agent. Null means
  /// "derive the colour from the agent id", which is what the roster did before.
  final int? colorValue;

  /// A short role line ("researcher", "release manager"). Display only.
  final String? role;

  /// The standing job the user wrote for this agent. Display only until the
  /// host serves a brief.
  final String? brief;

  /// The role line to show, over the agent's [own] one. A stored value wins;
  /// a stored empty value means the user cleared it on purpose, so nothing
  /// shows. Without a stored value the agent's own line shows.
  String? roleOver(String? own) => _textOver(role, own);

  /// The brief to show, by the same rule as [roleOver].
  String? briefOver(String? own) => _textOver(brief, own);

  /// The value to store for an edited text field over the agent's [own]
  /// value: the text, an empty text when the user cleared a line the agent
  /// has (so the clear sticks), or null when there is nothing to override.
  static String? storedText(String edited, String? own) {
    final String text = edited.trim();
    if (text.isNotEmpty) return text;
    final String? base = own?.trim();
    return (base == null || base.isEmpty) ? null : '';
  }

  static String? _textOver(String? stored, String? own) {
    if (stored != null) {
      final String text = stored.trim();
      return text.isEmpty ? null : text;
    }
    final String? base = own?.trim();
    return (base == null || base.isEmpty) ? null : base;
  }

  bool get isEmpty =>
      photoPath == null &&
      colorValue == null &&
      role == null &&
      brief == null &&
      shape == null &&
      round == null;

  /// Merges the given fields. A `clear*` flag wins over a value, so an emptied
  /// text field really removes what was stored instead of merging the old value
  /// back in.
  AgentProfile copyWith({
    String? photoPath,
    int? colorValue,
    String? role,
    String? brief,
    AgentAvatarShape? shape,
    bool? round,
    bool clearPhoto = false,
    bool clearColor = false,
    bool clearRole = false,
    bool clearBrief = false,
    bool clearShape = false,
  }) => AgentProfile(
    round: round == null ? this.round : (round ? true : null),
    photoPath: clearPhoto ? null : (photoPath ?? this.photoPath),
    colorValue: clearColor ? null : (colorValue ?? this.colorValue),
    role: clearRole ? null : (role ?? this.role),
    brief: clearBrief ? null : (brief ?? this.brief),
    shape: clearShape ? null : (shape ?? this.shape),
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (photoPath != null) 'photo': photoPath,
    if (colorValue != null) 'color': colorValue,
    if (role != null) 'role': role,
    if (brief != null) 'brief': brief,
    if (shape != null) 'shape': shape!.name,
    if (round == true) 'round': true,
  };

  static AgentProfile fromJson(Map<String, dynamic> json) => AgentProfile(
    photoPath: json['photo'] as String?,
    colorValue: json['color'] is int
        ? json['color'] as int
        : int.tryParse('${json['color']}'),
    role: json['role'] as String?,
    brief: json['brief'] as String?,
    shape: _readShape(json['shape']),
    round: json['round'] == true ? true : null,
  );

  static AgentAvatarShape? _readShape(Object? value) {
    for (final shape in AgentAvatarShape.values) {
      if (shape.name == value) return shape;
    }
    return null;
  }
}

class AgentProfileStore extends ChangeNotifier {
  AgentProfileStore();

  static final AgentProfileStore instance = AgentProfileStore();

  static const String _prefsKey = 'cowork_agent_profiles_v1';

  final Map<String, AgentProfile> _profiles = <String, AgentProfile>{};
  bool _loaded = false;

  bool get loaded => _loaded;

  /// The stored profile for [agentId], or an empty one. Never null, so callers
  /// read `profileOf(id).role` without a null dance.
  AgentProfile profileOf(String agentId) =>
      _profiles[agentId] ?? const AgentProfile();

  /// Reads the store from disk. Safe to call more than once.
  Future<void> load() async {
    if (_loaded) return;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final dynamic decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final MapEntry<dynamic, dynamic> entry in decoded.entries) {
            final dynamic value = entry.value;
            if (value is Map) {
              _profiles['${entry.key}'] = AgentProfile.fromJson(
                Map<String, dynamic>.from(value),
              );
            }
          }
        }
      }
    } catch (error) {
      debugPrint('⚠️ [AgentProfileStore] load failed: $error');
    }
    _loaded = true;
    notifyListeners();
  }

  /// Writes one or more fields of [agentId]'s profile and persists the store.
  Future<void> update(
    String agentId, {
    String? photoPath,
    int? colorValue,
    String? role,
    String? brief,
    AgentAvatarShape? shape,
    bool? round,
    bool clearPhoto = false,
    bool clearColor = false,
    bool clearRole = false,
    bool clearBrief = false,
    bool clearShape = false,
  }) async {
    final AgentProfile next = profileOf(agentId).copyWith(
      round: round,
      photoPath: photoPath,
      colorValue: colorValue,
      role: role,
      brief: brief,
      shape: shape,
      clearPhoto: clearPhoto,
      clearColor: clearColor,
      clearRole: clearRole,
      clearBrief: clearBrief,
      clearShape: clearShape,
    );
    if (next.isEmpty) {
      _profiles.remove(agentId);
    } else {
      _profiles[agentId] = next;
    }
    notifyListeners();
    await _persist();
  }

  /// Forgets everything stored for [agentId] — called when the agent is
  /// deleted, so a later agent with the same id cannot inherit a stale face.
  Future<void> forget(String agentId) async {
    if (_profiles.remove(agentId) == null) return;
    notifyListeners();
    await _persist();
  }

  /// Copies [sourcePath] into the app's support directory and stores it as
  /// [agentId]'s picture. Returns the stored path, or null when the copy fails
  /// (a web build has no file system for this).
  Future<String?> setPhotoFromFile(String agentId, String sourcePath) async {
    if (kIsWeb) return null;
    try {
      // Read + write rather than File.copy: the web stub has no copy, and this
      // path is the same on every platform that does have a file system.
      final Uint8List bytes = await File(sourcePath).readAsBytes();
      final String ext = p.extension(sourcePath).isEmpty
          ? '.png'
          : p.extension(sourcePath);
      return await setPhotoFromBytes(agentId, bytes, ext);
    } catch (error) {
      debugPrint('⚠️ [AgentProfileStore] setPhotoFromFile failed: $error');
      return null;
    }
  }

  /// Writes [bytes] into the app's support directory and stores them as
  /// [agentId]'s picture ([ext] like `.png`). The agent's own
  /// `set_appearance` lands here (CHAT-303, `agent_appearance`). Returns the
  /// stored path, or null when the write fails or there is no file system.
  Future<String?> setPhotoFromBytes(
    String agentId,
    Uint8List bytes,
    String ext,
  ) async {
    if (kIsWeb) return null;
    try {
      final Directory dir = await getApplicationSupportDirectory();
      final Directory faces = Directory(p.join(dir.path, 'agent_faces'));
      if (!faces.existsSync()) await faces.create(recursive: true);
      final String safeId = agentId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final String target = p.join(
        faces.path,
        '$safeId-${DateTime.now().millisecondsSinceEpoch}$ext',
      );
      await File(target).writeAsBytes(bytes, flush: true);
      // Drop the previous picture so the directory does not grow forever.
      await _deletePhotoFile(profileOf(agentId).photoPath, keep: target);
      await update(agentId, photoPath: target);
      return target;
    } catch (error) {
      if (kDebugMode) {
        debugPrint('⚠️ [AgentProfileStore] setPhotoFromBytes failed: $error');
      }
      return null;
    }
  }

  /// Removes [agentId]'s picture (file and entry): the figure shows again.
  Future<void> clearPhoto(String agentId) async {
    final String? old = profileOf(agentId).photoPath;
    if (old == null) return;
    await _deletePhotoFile(old);
    await update(agentId, clearPhoto: true);
  }

  Future<void> _deletePhotoFile(String? path, {String? keep}) async {
    if (kIsWeb || path == null || path == keep) return;
    try {
      final File file = File(path);
      if (file.existsSync()) await file.delete();
    } catch (_) {
      // A picture we cannot delete is not worth failing the update over.
    }
  }

  Future<void> _persist() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      if (_profiles.isEmpty) {
        await prefs.remove(_prefsKey);
        return;
      }
      final Map<String, dynamic> out = <String, dynamic>{
        for (final MapEntry<String, AgentProfile> e in _profiles.entries)
          e.key: e.value.toJson(),
      };
      await prefs.setString(_prefsKey, jsonEncode(out));
    } catch (error) {
      debugPrint('⚠️ [AgentProfileStore] persist failed: $error');
    }
  }
}
