import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:chuk_chat/features/chat/storage/agents_chat_storage_bootstrap.dart';
import 'package:chuk_chat/features/chat/storage/agents_chat_store.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';

void main() {
  // These tests model the Agents build: Agents threads take the Agents
  // store and queue (ChatOrigin). Tests run with FEATURE_AGENTS off.
  ChatOrigin.agentsEnabled = true;
  late StreamController<AuthState> auth;
  late List<String> log;
  String? user;

  setUp(() async {
    await AgentsChatStorageBootstrap.reset();
    AgentsChatStore.cloudWriteInterval = Duration.zero;
    AgentsChatStore.cloudWriteIntervalLarge = Duration.zero;
    auth = StreamController<AuthState>.broadcast();
    log = <String>[];
    user = null;
    AgentsChatStorageBootstrap.authStream = auth.stream;
    AgentsChatStorageBootstrap.currentUserId = () => user;
    AgentsChatStorageBootstrap.onSignedInHook = () async => log.add('in');
    AgentsChatStorageBootstrap.onSignedOutHook = () async => log.add('out');
    AgentsChatStorageBootstrap.flushHook = () async {};
  });

  tearDown(() async {
    await AgentsChatStorageBootstrap.reset();
    await auth.close();
  });

  Future<void> pump() => Future<void>.delayed(Duration.zero);

  test('a session that already exists at start boots the storage', () async {
    user = 'u1';
    AgentsChatStorageBootstrap.start();
    await pump();
    expect(log, ['in']);
    expect(AgentsChatStorageBootstrap.activeUserId, 'u1');
  });

  test('sign-in boots once; a repeat for the same user is a no-op', () async {
    AgentsChatStorageBootstrap.start();
    user = 'u1';
    auth.add(const AuthState(AuthChangeEvent.signedIn, null));
    await pump();
    auth.add(const AuthState(AuthChangeEvent.initialSession, null));
    auth.add(const AuthState(AuthChangeEvent.tokenRefreshed, null));
    await pump();
    expect(log, ['in']);
  });

  test('sign-out stops the storage, and a new user boots it again', () async {
    AgentsChatStorageBootstrap.start();
    user = 'u1';
    auth.add(const AuthState(AuthChangeEvent.signedIn, null));
    await pump();
    user = null;
    auth.add(const AuthState(AuthChangeEvent.signedOut, null));
    await pump();
    expect(log, ['in', 'out']);
    expect(AgentsChatStorageBootstrap.activeUserId, isNull);

    user = 'u2';
    auth.add(const AuthState(AuthChangeEvent.signedIn, null));
    await pump();
    expect(log, ['in', 'out', 'in']);
    expect(AgentsChatStorageBootstrap.activeUserId, 'u2');
  });

  test('a different user signing in tears the first one down first', () async {
    AgentsChatStorageBootstrap.start();
    user = 'u1';
    auth.add(const AuthState(AuthChangeEvent.signedIn, null));
    await pump();
    user = 'u2';
    auth.add(const AuthState(AuthChangeEvent.signedIn, null));
    await pump();
    expect(log, ['in', 'out', 'in']);
  });

  test('start is idempotent and stop unsubscribes', () async {
    AgentsChatStorageBootstrap.start();
    AgentsChatStorageBootstrap.start();
    await AgentsChatStorageBootstrap.stop();
    user = 'u1';
    auth.add(const AuthState(AuthChangeEvent.signedIn, null));
    await pump();
    expect(log, isEmpty);
  });

  testWidgets(
    'sign-in flushes immediately and at each interval until sign-out',
    (tester) async {
      var flushes = 0;
      user = 'u1';
      AgentsChatStorageBootstrap.flushHook = () async => flushes++;
      // Use the binding's clock. A busy runner can coalesce real timer ticks.
      final interval = AgentsChatStorageBootstrap.flushInterval;
      AgentsChatStorageBootstrap.start();
      await tester.pump();
      expect(flushes, 1);
      await tester.pump(interval);
      expect(flushes, 2);
      await tester.pump(interval);
      expect(flushes, 3);

      user = null;
      auth.add(const AuthState(AuthChangeEvent.signedOut, null));
      await tester.pump();
      await tester.pump(interval * 3);
      expect(flushes, 3);
    },
  );
}
