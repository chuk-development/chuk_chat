// lib/services/app_initialization_service.dart
// Handles application initialization, service setup, and user session startup

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:chuk_chat/utils/startup_trace.dart';
import 'package:chuk_chat/services/artifact_storage_service.dart';
import 'package:chuk_chat/services/chat_payload_migration_service.dart';
import 'package:chuk_chat/services/chat_storage_service.dart';
import 'package:chuk_chat/services/local_chat_cache_service.dart';
import 'package:chuk_chat/services/chat_sync_service.dart';
import 'package:chuk_chat/services/diagnostics_log_service.dart';
import 'package:chuk_chat/services/encryption_service.dart';
import 'package:chuk_chat/services/workspace_storage_service.dart';
import 'package:chuk_chat/services/settings_sync_service.dart';
import 'package:chuk_chat/services/model_capabilities_service.dart';
import 'package:chuk_chat/services/multiplex_session.dart';
import 'package:chuk_chat/services/streaming_foreground_service.dart';
import 'package:chuk_chat/services/supabase_service.dart';

/// Callback for initialization events
/// Service for managing app initialization and user session startup
class AppInitializationService {
  AppInitializationService._();

  static final AppInitializationService _instance =
      AppInitializationService._();
  static AppInitializationService get instance => _instance;

  bool _isInitializing = false;
  bool _isSupabaseReady = false;
  bool get _isLinuxDesktop =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  static const Duration _linuxDeferredKeySyncDelay = Duration(seconds: 3);
  static const Duration _linuxInitialKeyPreloadDelay = Duration(seconds: 2);

  /// Wait before the encrypted_meta sweep, so it does not compete with the
  /// first sidebar render and chat sync.
  static const Duration _metadataSweepDelay = Duration(seconds: 8);

  /// User whose rows the encrypted_meta sweep already ran for this session.
  String? _metadataSweepUserId;



  /// Initialize core services (call from main())
  Future<void> initializeCoreServices() async {
    if (_isInitializing) return;
    _isInitializing = true;
    final stopwatch = Stopwatch()..start();

    unawaited(
      DiagnosticsLogService.info('startup', 'Initializing core services'),
    );

    try {
      // Initialize foreground service (non-blocking, platform-specific)
      unawaited(StreamingForegroundService.initialize());

      // Initialize Supabase (blocking - required for app to function)
      await SupabaseService.initialize();
      _isSupabaseReady = true;

      // Hydrate model capabilities from the on-disk cache early, so returning
      // users never hit the cold-start race where a vision model shows no image
      // upload. Reading the cache is offline-safe and fast; a fresh install
      // just gets an empty map until the first models fetch.
      unawaited(ModelCapabilitiesService.initialize());

      // If already logged in, pre-load encryption key.
      // Full session init (chat loading, sync, model prefetch) is handled
      // by SessionManagerService once it receives the auth state event.
      if (SupabaseService.auth.currentSession != null) {
        if (_isLinuxDesktop) {
          // Linux secure storage can briefly stall startup. Keep this deferred
          // so first interaction is not blocked.
          unawaited(
            Future<void>.delayed(_linuxInitialKeyPreloadDelay, () async {
              if (SupabaseService.auth.currentSession == null) return;
              await _preloadEncryptionKey();
            }),
          );
        } else {
          unawaited(_preloadEncryptionKey());
        }
      }

      unawaited(
        DiagnosticsLogService.timing(
          'startup',
          'initialize_core_services',
          stopwatch.elapsedMilliseconds,
          data: {'supabase_ready': _isSupabaseReady},
        ),
      );
    } catch (error) {
      unawaited(
        DiagnosticsLogService.error(
          'startup',
          'Core service initialization failed',
          error: error,
        ),
      );
      if (kDebugMode) {
        debugPrint('❌ [AppInit] Service initialization failed: $error');
      }
      rethrow;
    } finally {
      _isInitializing = false;
    }
  }

  Future<void> _preloadEncryptionKey() async {
    try {
      await EncryptionService.tryLoadKey().catchError((
        error,
        stackTrace,
      ) async {
        if (kDebugMode) {
          debugPrint('⚠️ [AppInit] Initial encryption key load failed: $error');
        }
        await EncryptionService.clearKey();
        return false;
      });
    } catch (e) {
      // Non-critical - will be loaded on demand
    }
  }

  /// Initialize user session after authentication
  /// Call this when user signs in or when app starts with existing session
  Future<void> initializeUserSession(User user) async {
    final stopwatch = Stopwatch()..start();

    unawaited(
      DiagnosticsLogService.info(
        'startup',
        'Initializing user session',
        data: {'user_id_len': user.id.length},
      ),
    );

    if (kDebugMode) {
      debugPrint('🚀 [AppInit] Starting user session init for ${user.id}...');
    }

    // Open the chat socket now (the Supabase token is already available and
    // doesn't need the encryption key) so the TLS + auth handshake overlaps
    // with sidebar/key/sync work instead of blocking the first send.
    unawaited(MultiplexSession.prewarm());
    StartupTrace.mark('session_init_start');

    try {
      // The one-time rewrite of the chats to payload v3 runs before any
      // chat is loaded; the maintenance screen shows while it runs. Returns
      // at once when there is nothing to do.
      await ChatMaintenanceController.instance.ensureReady(user.id);
      StartupTrace.mark('maintenance_ready');
      if (SupabaseService.auth.currentUser?.id != user.id) return;

      // Load cached sidebar data first so startup UI is responsive even if
      // secure storage takes time on Linux.
      await _loadUserData(stopwatch, startSync: false);
      StartupTrace.mark('user_data_loaded');

      if (_isLinuxDesktop) {
        final hasKey = EncryptionService.hasKey;
        _startSyncAfterSidebarLoad(stopwatch, keyReady: hasKey);
        if (hasKey) {
          unawaited(ChatSyncService.syncNow());
        } else {
          // Keep key probing away from first interactions; Linux secure storage
          // can stall the GTK main thread even with async Dart code.
          unawaited(_startSyncWhenKeyReady(stopwatch));
        }
        return;
      }

      if (EncryptionService.hasKey) {
        _startSyncAfterKey(stopwatch);
        return;
      }

      // Ensure encryption key is loaded before starting network sync.
      final hasKey = await EncryptionService.tryLoadKey();
      if (kDebugMode) {
        debugPrint(
          '🔑 [AppInit] Encryption key loaded in ${stopwatch.elapsedMilliseconds}ms',
        );
      }

      if (hasKey) {
        _startSyncAfterKey(stopwatch);
      } else {
        unawaited(
          DiagnosticsLogService.warning(
            'startup',
            'Encryption key unavailable during user session init',
          ),
        );
        if (kDebugMode) {
          debugPrint('⚠️ [AppInit] Encryption key not available');
        }
        ChatSyncService.stop();
      }
    } catch (error, stackTrace) {
      unawaited(
        DiagnosticsLogService.error(
          'startup',
          'User session initialization failed',
          error: error,
          stackTrace: stackTrace,
        ),
      );
      if (kDebugMode) {
        debugPrint('❌ [AppInit] User session init failed: $error');
        debugPrint('$stackTrace');
      }
      ChatSyncService.stop();
    }
  }

  Future<void> _startSyncWhenKeyReady(Stopwatch stopwatch) async {
    final retryDelays = <Duration>[
      _linuxDeferredKeySyncDelay,
      const Duration(seconds: 70),
    ];

    for (var attempt = 0; attempt < retryDelays.length; attempt++) {
      await Future<void>.delayed(retryDelays[attempt]);
      if (SupabaseService.auth.currentUser == null) return;

      if (EncryptionService.hasKey) {
        _onLinuxKeyReady(stopwatch);
        return;
      }

      final hasKey = await _tryLoadKeyWithTimeout(
        const Duration(milliseconds: 1200),
      );
      if (hasKey) {
        _onLinuxKeyReady(stopwatch);
        return;
      }
    }

    unawaited(
      DiagnosticsLogService.warning(
        'startup',
        'Deferred key loading failed on Linux; continuing with cache-only mode',
      ),
    );
  }

  Future<bool> _tryLoadKeyWithTimeout(Duration timeout) async {
    if (EncryptionService.hasKey) return true;

    try {
      return await EncryptionService.tryLoadKey().timeout(
        timeout,
        onTimeout: () => false,
      );
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadUserData(
    Stopwatch stopwatch, {
    required bool startSync,
  }) async {
    // Load chats from cache first (fast)
    try {
      await ChatStorageService.loadSavedChatsForSidebar();
      if (kDebugMode) {
        debugPrint(
          '📦 [AppInit] Sidebar chats loaded in ${stopwatch.elapsedMilliseconds}ms',
        );
      }

      if (startSync) {
        _startSyncAfterKey(stopwatch);
      }
    } catch (error, stackTrace) {
      unawaited(
        DiagnosticsLogService.error(
          'startup',
          'Loading user data failed',
          error: error,
          stackTrace: stackTrace,
        ),
      );
      if (kDebugMode) {
        debugPrint('⚠️ [AppInit] Chat loading failed: $error');
        debugPrint('$stackTrace');
      }
    }

    // Migrate old chat cache from SharedPreferences/JSON to SQLite
    // in background (shrinks SharedPreferences from ~21 MB to ~50 KB).
    final migrationUser = SupabaseService.auth.currentUser;
    if (migrationUser != null) {
      unawaited(
        LocalChatCacheService.ensureMigrated(migrationUser.id).catchError((e) {
          if (kDebugMode) {
            debugPrint('⚠️ [AppInit] Cache migration failed: $e');
          }
        }),
      );
    }

    // Load projects in parallel
    unawaited(
      WorkspaceStorageService.loadProjects().catchError((error) {
        if (kDebugMode) {
          debugPrint('⚠️ [AppInit] Workspace loading failed: $error');
        }
      }),
    );

    // Keep cross-device settings synced in background, but avoid competing
    // with startup rendering and chat hydration. With an empty chat cache
    // (fresh sign-in on this device) the theme and the rest of the settings
    // are still the defaults, so they come at once instead of switching
    // under the user ten seconds later.
    final Duration settingsDelay = ChatStorageService.savedChats.isEmpty
        ? Duration.zero
        : const Duration(seconds: 10);
    unawaited(
      Future<void>.delayed(settingsDelay, () async {
        await SettingsSyncService.syncAllFromSupabase(forceRefresh: false);
      }).catchError((error) {
        if (kDebugMode) {
          debugPrint('⚠️ [AppInit] Settings sync failed: $error');
        }
      }),
    );
  }

  void _startSyncAfterKey(Stopwatch stopwatch) {
    // Start sync after cache and encryption key are ready. An empty cache
    // (fresh sign-in on this device) syncs at once: the user is waiting.
    ChatSyncService.start(immediate: ChatStorageService.savedChats.isEmpty);
    _afterKeyReady();

    // Delay preload to keep startup/input smooth, then run in background.
    _startDeferredPreload();

    unawaited(
      DiagnosticsLogService.timing(
        'startup',
        'load_sidebar_and_start_sync',
        stopwatch.elapsedMilliseconds,
        data: {
          'sidebar_chat_count': ChatStorageService.savedChats.length,
          'key_ready': true,
        },
      ),
    );
  }

  void _startSyncAfterSidebarLoad(
    Stopwatch stopwatch, {
    required bool keyReady,
  }) {
    // Start sync timer immediately after sidebar cache is ready on Linux.
    ChatSyncService.start(immediate: ChatStorageService.savedChats.isEmpty);
    if (keyReady) _afterKeyReady();
    _startDeferredPreload();

    unawaited(
      DiagnosticsLogService.timing(
        'startup',
        'load_sidebar_and_start_sync',
        stopwatch.elapsedMilliseconds,
        data: {
          'sidebar_chat_count': ChatStorageService.savedChats.length,
          'key_ready': keyReady,
        },
      ),
    );
  }

  void _onLinuxKeyReady(Stopwatch stopwatch) {
    unawaited(
      DiagnosticsLogService.timing(
        'startup',
        'encryption_key_ready_for_sync',
        stopwatch.elapsedMilliseconds,
      ),
    );
    // Trigger a sync cycle now that encryption/decryption is available.
    unawaited(ChatSyncService.syncNow());
    _afterKeyReady();
  }

  /// Work that needs the encryption key. The startup project load runs
  /// before the key on purpose; if it met sealed rows it waits and loads
  /// again here.
  void _afterKeyReady() {
    unawaited(WorkspaceStorageService.reloadIfWaitingForKey());
    _startMetadataSweep();
  }

  /// Seals this user's legacy project, project file and artifact rows into
  /// `encrypted_meta` (see `lib/services/encrypted_meta.dart`). Only the app
  /// holds the key, so an updated app seals the rows an older build left in
  /// plaintext. Once per user and session; costs a few empty queries once
  /// nothing is left. Needs the key, so it starts only after the key loaded.
  void _startMetadataSweep() {
    final userId = SupabaseService.auth.currentUser?.id;
    if (userId == null || _metadataSweepUserId == userId) return;
    _metadataSweepUserId = userId;
    unawaited(
      Future<void>.delayed(_metadataSweepDelay, () async {
        if (SupabaseService.auth.currentUser?.id != userId) return;
        // Both sweeps never throw; they log their own failures.
        final projects = await WorkspaceStorageService.resealLegacyRows();
        if (SupabaseService.auth.currentUser?.id != userId) return;
        final artifacts = await ArtifactStorageService.resealLegacyRows();
        if (projects + artifacts == 0) return;
        unawaited(
          DiagnosticsLogService.info(
            'startup',
            'Sealed legacy row metadata',
            data: {'projects_and_files': projects, 'artifacts': artifacts},
          ),
        );
      }),
    );
  }

  void _startDeferredPreload() {
    // No automatic preload at startup. Individual chats load instantly from
    // plaintext cache when tapped (cache-first loadFullChat). Full preload
    // only runs on-demand when the user triggers search or export.
    if (kDebugMode) {
      debugPrint('⏭️ [AppInit] Preload is on-demand only (search/export)');
    }
  }

  /// Wait for Supabase to be initialized
  /// Returns true if ready, false if timeout
  Future<bool> waitForSupabase({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (_isSupabaseReady) return true;

    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      try {
        // Try to access auth - if it doesn't throw, we're initialized
        SupabaseService.auth;
        _isSupabaseReady = true;
        return true;
      } catch (_) {
        await Future.delayed(const Duration(milliseconds: 100));
      }
    }

    return false;
  }

  // `resetServices()` used to live here as the logout hook that dropped the
  // per-user static caches. It was deleted, not wired up: nothing had called it
  // for as long as the history shows, so it protected nothing while reading
  // like a safety net. Wiring it could not have been the fix either — sign-out
  // happens from six places, and `chat_ui_mobile` calls
  // `SupabaseService.signOut()` directly, bypassing `AuthService` (and any hook
  // in it) entirely. The caches it named now invalidate themselves by comparing
  // the active user id on every access; `AuthService.signOut()` already owns
  // the rest of the teardown (socket, encryption key).
}
