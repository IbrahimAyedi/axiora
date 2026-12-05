import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/services/constat_submission_service.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';
import 'package:smart_constat/features/history/presentation/screens/constat_detail_screen.dart';

import 'session_hydration_test.dart' show TestAuth, TestUser, TestFirestore,
    TestDocument, EmptyDrafts, UnusedRemote, flush;

Constat record({String approval = 'pending', String? admin,
  ConstatStatus status = ConstatStatus.submitted, String note = 'cached',
  String owner = 'a'}) => Constat(
  id: 'case', userId: owner, referenceNumber: 'AUDIT-SYNTHETIC', status: status,
  approvalStatus: approval, adminReviewStatus: admin, notes: note,
  approvalRequestedToUid: 'b', photoScanIds: const [], supportingDocumentScanIds: const [],
  isAutoFilled: false, createdAt: DateTime(2026), updatedAt: DateTime(2026),
);

class ReviewNotifier extends AppSessionNotifier {
  void seed(Constat cached, {Constat? active, ConstatRecoveryState? recovery,
      Constat? correction, Constat? paused}) {
    state = state.copyWith(constats: [cached], activeConstat: active,
      recovery: recovery, correctionSessionConstat: correction, pausedDraftConstat: paused);
  }
}

class ReviewRemote extends UnusedRemote {
  int reads = 0;
  Future<RemoteConstatLookupResult> Function() respond =
      () async => RemoteConstatLookupResult.found(record(approval: 'correction', note: 'remote'));
  @override
  Future<RemoteConstatLookupResult> lookupConstat({required String ownerUid, required String constatId}) {
    reads++;
    return respond();
  }
}

class RecoveryDrafts extends EmptyDrafts {
  LocalConstatDraft? saved;
  @override
  LocalConstatDraft? getDraft(String userId) => saved;
  // Any unexpected persistence/cleanup call fails through noSuchMethod.
}

class Harness {
  Harness(this.container, this.auth, this.db, this.remote, this.drafts);
  final ProviderContainer container;
  final TestAuth auth;
  final TestFirestore db;
  final ReviewRemote remote;
  final RecoveryDrafts drafts;
  ReviewNotifier get notifier => container.read(appSessionProvider.notifier) as ReviewNotifier;
  AppSessionState get state => container.read(appSessionProvider);
}

Future<Harness> harness() async {
  final auth = TestAuth()..currentUser = TestUser('a');
  final db = TestFirestore();
  final remote = ReviewRemote();
  final drafts = RecoveryDrafts();
  final container = ProviderContainer(overrides: [
    appSessionProvider.overrideWith(ReviewNotifier.new),
    appSessionAuthProvider.overrideWithValue(auth),
    appSessionFirestoreProvider.overrideWithValue(db),
    constatRemotePersistenceProvider.overrideWithValue(remote),
    localDraftServiceProvider.overrideWithValue(drafts),
  ]);
  addTearDown(container.dispose);
  addTearDown(auth.changes.close);
  container.listen(appSessionProvider, (_, _) {}, fireImmediately: true);
  await flush();
  final result = Harness(container, auth, db, remote, drafts);
  result.notifier.seed(record());
  return result;
}

void main() {
  test('Party B correction replaces a cached submitted record', () async {
    final h = await harness();
    await h.notifier.refreshOwnedConstatForReview('case');
    expect(h.notifier.getConstatById('case')!.approvalStatus, 'correction');
    expect(h.remote.reads, 1);
  });

  test('admin decision also replaces the active submitted cache', () async {
    final h = await harness();
    h.notifier.seed(record(approval: 'accepted'), active: record(approval: 'accepted'));
    h.remote.respond = () async => RemoteConstatLookupResult.found(record(approval: 'accepted', admin: 'approved'));
    await h.notifier.refreshOwnedConstatForReview('case');
    expect(h.notifier.getConstatById('case')!.adminReviewStatus, 'approved');
  });

  test('unsent local draft is retained without a remote read', () async {
    final h = await harness();
    final draft = record(status: ConstatStatus.draft, note: 'unsent local edit');
    h.notifier.seed(draft, active: draft);
    await h.notifier.refreshOwnedConstatForReview('case');
    expect(h.notifier.getConstatById('case'), same(draft));
    expect(h.remote.reads, 0);
  });

  for (final status in [LocalDraftSyncStatus.pending, LocalDraftSyncStatus.failed]) {
    test('$status recovery ledger and local edits remain intact', () async {
      final h = await harness();
      final draft = record(status: ConstatStatus.draft, note: 'recoverable edit');
      final saved = LocalConstatDraft(constat: draft, scans: const [], savedAt: DateTime(2026),
        clientRequestId: 'stable-request', syncStatus: status, retryCount: 2);
      h.drafts.saved = saved;
      final recovery = ConstatRecoveryState(status: ConstatRecoveryStatus.failedSubmission,
        draft: draft, clientRequestId: 'stable-request');
      h.notifier.seed(draft, active: draft, recovery: recovery);
      await h.notifier.refreshOwnedConstatForReview('case');
      expect(h.drafts.saved, same(saved));
      expect(h.state.recovery, same(recovery));
      expect(h.state.activeConstat, same(draft));
      expect(h.remote.reads, 0);
    });
  }

  test('correction edits and paused draft stay isolated during refresh', () async {
    final h = await harness();
    final correction = record(approval: 'correction');
    final edited = correction.copyWith(status: ConstatStatus.draft, notes: 'correction edit');
    final paused = record(status: ConstatStatus.draft).copyWith(id: 'paused');
    h.notifier.seed(correction, active: edited, correction: correction, paused: paused);
    await h.notifier.refreshOwnedConstatForReview('case');
    expect(h.state.activeConstat, same(edited));
    expect(h.state.correctionSessionConstat, same(correction));
    expect(h.state.pausedDraftConstat, same(paused));
    expect(h.notifier.getConstatById('case'), same(edited));
  });

  for (final target in ['b', null, 'a-b-a']) {
    test('delayed review cannot inject data after switch to $target', () async {
      final h = await harness();
      final response = Completer<RemoteConstatLookupResult>();
      h.remote.respond = () => response.future;
      final pending = h.notifier.refreshOwnedConstatForReview('case');
      h.auth.change(target == 'a-b-a' ? 'b' : target);
      await flush();
      if (target == 'a-b-a') {
        h.auth.change('a');
        await flush();
      }
      response.complete(RemoteConstatLookupResult.found(record()));
      await pending;
      expect(h.state.currentUser.id, target == 'a-b-a' ? 'a' : target ?? '');
      expect(h.state.constats, isEmpty);
    });
  }

  test('failed refresh preserves cached data and recovery and can retry', () async {
    final h = await harness();
    final before = h.state;
    h.remote.respond = () async => throw StateError('synthetic offline');
    await expectLater(h.notifier.refreshOwnedConstatForReview('case'), throwsStateError);
    expect(h.state, same(before));
    h.remote.respond = () async => RemoteConstatLookupResult.found(record(approval: 'accepted'));
    await h.notifier.refreshOwnedConstatForReview('case');
    expect(h.notifier.getConstatById('case')!.approvalStatus, 'accepted');
  });

  test('concurrent review entry shares one read; later entry refreshes again', () async {
    final h = await harness();
    final response = Completer<RemoteConstatLookupResult>();
    h.remote.respond = () => response.future;
    final first = h.notifier.refreshOwnedConstatForReview('case');
    final second = h.notifier.refreshOwnedConstatForReview('case');
    expect(h.remote.reads, 1);
    response.complete(RemoteConstatLookupResult.found(record(approval: 'accepted')));
    await Future.wait([first, second]);
    await h.notifier.refreshOwnedConstatForReview('case');
    expect(h.remote.reads, 2);
    expect(h.state.constats, hasLength(1));
  });

  test('Party B reopening a cached review obtains corrected server data', () async {
    final h = await harness();
    h.auth.change('b');
    await flush();
    final first = Completer<Object>()..complete(TestDocument(record(approval: 'correction').toJson()));
    h.db.pending['users/a/constats/case'] = first;
    await h.notifier.loadCrossUserConstatIntoState('a', 'case');
    final second = Completer<Object>()..complete(TestDocument(record(approval: 'pending', note: 'corrected').toJson()));
    h.db.pending['users/a/constats/case'] = second;
    await h.notifier.loadCrossUserConstatIntoState('a', 'case');
    expect(h.notifier.getConstatById('case')!.notes, 'corrected');
    expect(h.state.constats, isEmpty);
    expect(h.state.activeConstat, isNull);
  });

  testWidgets('notification review entry refreshes once and rebuilds do not refetch', (tester) async {
    final h = (await tester.runAsync(harness))!;
    final router = GoRouter(routes: [GoRoute(path: '/', builder: (_, _) =>
      const ConstatDetailScreen(constatId: 'case', ownerUid: 'a'))]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: h.container,
      child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();
    expect(h.notifier.getConstatById('case')!.approvalStatus, 'correction');
    expect(h.remote.reads, 1);
    await tester.pump();
    expect(h.remote.reads, 1);
    expect(tester.takeException(), isNull);
  });
}
