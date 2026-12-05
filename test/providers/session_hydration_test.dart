import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/providers/notifications_provider.dart';
import 'package:smart_constat/core/services/constat_submission_service.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';
import 'package:smart_constat/core/services/auth_session_recovery_service.dart';

Future<void> flush() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  for (final failure in [false, true]) {
    test(
      'old notification ${failure ? 'failure' : 'response'} cannot cross accounts',
      () async {
        final auth = TestAuth()..currentUser = TestUser('a');
        final db = TestFirestore();
        final pending = Completer<Object>();
        db.pending['users/a/notifications'] = pending;
        final container = ProviderContainer(
          overrides: [
            appSessionAuthProvider.overrideWithValue(auth),
            appSessionFirestoreProvider.overrideWithValue(db),
          ],
        );
        addTearDown(container.dispose);
        addTearDown(auth.changes.close);
        container.listen(
          notificationsProvider,
          (_, _) {},
          fireImmediately: true,
        );
        await flush();
        auth.change('b');
        await flush();
        if (failure) {
          pending.completeError(StateError('synthetic failure'));
        } else {
          pending.complete(
            TestQuerySnapshot([
              TestQueryDocument({
                'id': 'private-notification',
                'userId': 'a',
                'body': 'Old account body',
              }),
            ]),
          );
        }
        await flush();
        final state = container.read(notificationsProvider);
        expect(state.notifications, isEmpty);
        expect(state.error, isNull);
      },
    );
  }

  for (final stage in ['profile', 'constats', 'scans']) {
    for (final returnToSameAccount in [false, true]) {
      test(
        'delayed $stage cannot cross ${returnToSameAccount ? 'A-B-A' : 'A-B'} sessions',
        () async {
          final auth = TestAuth()..currentUser = TestUser('a');
          final db = TestFirestore();
          final path = stage == 'profile' ? 'users/a' : 'users/a/$stage';
          final pending = Completer<Object>();
          db.pending[path] = pending;
          final container = ProviderContainer(
            overrides: [
              appSessionAuthProvider.overrideWithValue(auth),
              appSessionFirestoreProvider.overrideWithValue(db),
              localDraftServiceProvider.overrideWithValue(EmptyDrafts()),
              constatRemotePersistenceProvider.overrideWithValue(
                UnusedRemote(),
              ),
            ],
          );
          addTearDown(container.dispose);
          addTearDown(auth.changes.close);
          container.read(appSessionProvider);
          await flush();
          expect(db.requested, contains(path));
          db.pending.remove(path);
          auth.change('b');
          await flush();
          if (returnToSameAccount) {
            auth.change('a');
            await flush();
          }
          final expectedUid = returnToSameAccount ? 'a' : 'b';
          pending.complete(
            stage == 'profile'
                ? TestDocument({'role': 'admin', 'firstName': 'Old session'})
                : TestQuerySnapshot([
                    TestQueryDocument(
                      stage == 'constats'
                          ? {
                              'id': 'old-constat',
                              'userId': 'a',
                              'status': 'draft',
                              'referenceNumber': 'old',
                              'createdAt': '2026-01-01T00:00:00.000',
                              'updatedAt': '2026-01-01T00:00:00.000',
                            }
                          : {
                              'id': 'old-scan',
                              'userId': 'a',
                              'scanType': 'vehicle_photo',
                              'status': 'completed',
                              'createdAt': '2026-01-01T00:00:00.000',
                              'updatedAt': '2026-01-01T00:00:00.000',
                            },
                    ),
                  ]),
          );
          await flush();
          final state = container.read(appSessionProvider);
          expect(state.currentUser.id, expectedUid);
          expect(state.currentUser.role, isNot('admin'));
          expect(state.constats, isEmpty);
          expect(state.scans, isEmpty);
        },
      );
    }
  }

  test('failed profile read cannot restore the signed-out user', () async {
    final auth = TestAuth()..currentUser = TestUser('a');
    final db = TestFirestore();
    final pending = Completer<Object>();
    db.pending['users/a'] = pending;
    final container = ProviderContainer(
      overrides: [
        appSessionAuthProvider.overrideWithValue(auth),
        appSessionFirestoreProvider.overrideWithValue(db),
        localDraftServiceProvider.overrideWithValue(EmptyDrafts()),
        constatRemotePersistenceProvider.overrideWithValue(UnusedRemote()),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(auth.changes.close);
    container.read(appSessionProvider);
    await flush();
    auth.change(null);
    await flush();
    pending.completeError(StateError('synthetic offline failure'));
    await flush();
    expect(container.read(appSessionProvider).currentUser.id, isEmpty);
    expect(db.requested, isNot(contains('users/a/constats')));
  });

  test(
    'terminal recovery signs out and auth listeners clear user state',
    () async {
      final auth = TestAuth()..currentUser = TestUser('a');
      final db = TestFirestore();
      final container = ProviderContainer(
        overrides: [
          appSessionAuthProvider.overrideWithValue(auth),
          appSessionFirestoreProvider.overrideWithValue(db),
          localDraftServiceProvider.overrideWithValue(EmptyDrafts()),
          constatRemotePersistenceProvider.overrideWithValue(UnusedRemote()),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(auth.changes.close);
      container.read(appSessionProvider);
      await flush();
      expect(container.read(appSessionProvider).currentUser.id, 'a');

      final recovery = AuthSessionRecoveryCoordinator(
        signOut: () async => auth.change(null),
      );
      await recovery.invalidateTerminalSession();
      await flush();

      expect(auth.currentUser, isNull);
      expect(container.read(appSessionProvider).currentUser.id, isEmpty);
    },
  );
}

class TestAuth implements FirebaseAuth {
  @override
  User? currentUser;
  final changes = StreamController<User?>.broadcast();
  void change(String? uid) {
    currentUser = uid == null ? null : TestUser(uid);
    changes.add(currentUser);
  }

  @override
  Stream<User?> authStateChanges() => changes.stream;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TestUser implements User {
  TestUser(this.uid);
  @override
  final String uid;
  @override
  String? get email => '$uid@example.test';
  @override
  String? get displayName => null;
  @override
  String? get phoneNumber => null;
  @override
  bool get emailVerified => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TestFirestore implements FirebaseFirestore {
  final pending = <String, Completer<Object>>{};
  final requested = <String>[];
  Future<Object> read(String path, Object fallback) {
    requested.add(path);
    return pending[path]?.future ?? Future.value(fallback);
  }

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      TestCollection(this, path);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// Test-only Firebase I/O doubles; never supplied to the production SDK.
// ignore: subtype_of_sealed_class
class TestCollection implements CollectionReference<Map<String, dynamic>> {
  TestCollection(this.db, this.path);
  final TestFirestore db;
  @override
  final String path;
  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) =>
      TestReference(db, '${this.path}/$path');
  @override
  Query<Map<String, dynamic>> orderBy(
    Object field, {
    bool descending = false,
  }) => this;
  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([
    GetOptions? options,
  ]) async =>
      await db.read(path, TestQuerySnapshot([]))
          as QuerySnapshot<Map<String, dynamic>>;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class TestReference implements DocumentReference<Map<String, dynamic>> {
  TestReference(this.db, this.path);
  final TestFirestore db;
  @override
  final String path;
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      TestCollection(db, '${this.path}/$path');
  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([
    GetOptions? options,
  ]) async =>
      await db.read(path, TestDocument(null))
          as DocumentSnapshot<Map<String, dynamic>>;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class TestDocument implements DocumentSnapshot<Map<String, dynamic>> {
  TestDocument(this.value);
  final Map<String, dynamic>? value;
  @override
  bool get exists => value != null;
  @override
  Map<String, dynamic>? data() => value;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class TestQueryDocument extends TestDocument
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  TestQueryDocument(Map<String, dynamic> super.value);
  @override
  String get id => value!['id'] as String;
  @override
  Map<String, dynamic> data() => value!;
}

class TestQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  TestQuerySnapshot(this.docs);
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class EmptyDrafts implements LocalDraftService {
  @override
  Future<LocalDraftLoadResult> loadDraft(String userId) async =>
      const LocalDraftLoadResult.none();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class UnusedRemote implements ConstatRemotePersistence {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
