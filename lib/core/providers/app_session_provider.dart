import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/constat/canonical_business_status.dart';
import '../domain/constat/legacy_to_canonical_mapper.dart';
import '../models/ocr_result.dart';
import '../models/models.dart';
import '../models/insurance_scan_origin.dart';
import '../utils/ocr_date_parser.dart';
import '../utils/keyed_single_flight.dart';

import '../services/constat_submission_service.dart';
import '../services/constat_recovery_service.dart';
import '../services/constat_evidence_service.dart';
import '../services/local_draft_service.dart';
import '../../features/constat/domain/models/reconstruction_geometry.dart';
import '../../features/constat/domain/models/reconstruction_scene.dart';
import '../services/local_backend.dart';
import '../services/insurance_constat_snapshot_mapper.dart';
import '../services/insurance_summary_mapper.dart';
import '../services/auth_session_recovery_service.dart';

final appSessionAuthProvider = Provider<FirebaseAuth>(
  (ref) => FirebaseAuth.instance,
);
final appSessionFirestoreProvider = Provider<FirebaseFirestore>(
  (ref) => FirebaseFirestore.instance,
);

final firebaseAuthUserProvider = StreamProvider<User?>(
  (ref) => ref.watch(appSessionAuthProvider).authStateChanges(),
);

final appSessionProvider =
    NotifierProvider<AppSessionNotifier, AppSessionState>(
      AppSessionNotifier.new,
    );

class AppSessionNotifier extends Notifier<AppSessionState> {
  // Legacy recovery records cannot prove consent. Only this session's explicit
  // confirmation of the exact draft authorizes a retry without Signature.
  String? _confirmedSubmissionSnapshot;

  Future<void> _draftPersistenceTail = Future<void>.value();
  Future<void> _remoteDraftPersistenceTail = Future<void>.value();
  Future<DraftDiscardResult>? _localDiscard;
  int _localDiscardRevision = 0;

  @override
  AppSessionState build() {
    _confirmedSubmissionSnapshot = null;
    if (LocalBackendConfig.enabled) {
      final user = ref.watch(localAuthProvider);
      final now = DateTime.now();
      final uid = user?['uid'] as String? ?? '';
      final generation = _hydrationGen.begin(uid);
      ref.onDispose(() => _hydrationGen.begin(null));
      if (uid.isNotEmpty) {
        Future<void>(() => _hydrateLocalBackend(uid, generation));
      }
      return AppSessionState(
        currentUser: UserProfile(
          id: uid,
          email: user?['email'] as String? ?? '',
          preferredLanguage: 'fr',
          isEmailVerified: false,
          createdAt: now,
          updatedAt: now,
        ),
        scans: const [],
        constats: const [],
        localProfilesStatus: LocalProfilesStatus.loading,
        localDossiersStatus: LocalDossiersStatus.loading,
      );
    }
    final authState = ref.watch(firebaseAuthUserProvider);
    final now = DateTime.now();
    final authUser = authState.hasValue
        ? authState.asData?.value
        : ref.read(appSessionAuthProvider).currentUser;
    final generation = _hydrationGen.begin(authUser?.uid);
    ref.onDispose(() => _hydrationGen.begin(null));

    final initialUser = UserProfile(
      id: authUser?.uid ?? '',
      email: authUser?.email ?? '',
      fullName: authUser?.displayName,
      phoneNumber: authUser?.phoneNumber,
      preferredLanguage: 'fr',
      isEmailVerified: authUser?.emailVerified ?? false,
      createdAt: now,
      updatedAt: now,
    );

    final initialState = AppSessionState(
      currentUser: initialUser,
      scans: const <DocumentScan>[],
      constats: const <Constat>[],
    );

    if (authUser != null) {
      Future<void>(() async {
        if (!_isHydrationCurrent(authUser.uid, generation)) {
          return;
        }
        await _hydrateCurrentUserFromFirestore(authUser.uid, generation);
        if (!_isHydrationCurrent(authUser.uid, generation)) {
          return;
        }
        await _loadConstatsFromFirestore(authUser.uid, generation);
        if (!_isHydrationCurrent(authUser.uid, generation)) {
          return;
        }
        await _loadScansFromFirestore(authUser.uid, generation);
        if (!_isHydrationCurrent(authUser.uid, generation)) {
          return;
        }
        await _recoverLocalDraft(authUser.uid);
      });
    }

    return initialState;
  }

  Future<void> _hydrateLocalBackend(String uid, int generation) async {
    final discardRevision = _localDiscardRevision;
    final drafts = ref.read(localDraftServiceProvider);
    final local = await drafts.loadDraft(uid);
    if (!_isHydrationCurrent(uid, generation) ||
        discardRevision != _localDiscardRevision) {
      return;
    }
    if (local.draft != null && state.activeConstat == null) {
      state = state.copyWith(
        activeConstat: local.draft!.constat,
        constats: _upsertConstat(local.draft!.constat),
        scans: [
          ...local.draft!.scans,
          ...state.scans.where(
            (scan) => !local.draft!.scans.any((saved) => saved.id == scan.id),
          ),
        ],
      );
    } else if (local.draft == null &&
        local.status != LocalDraftLoadStatus.none) {
      ref.read(localBackendNoticeProvider.notifier).state =
          'Cache local illisible : conservé, création bloquée.';
    }
    try {
      await refreshLocalProfiles();
    } on LocalBackendException catch (error) {
      if (!_isHydrationCurrent(uid, generation)) return;
      if (state.localProfilesStatus == LocalProfilesStatus.loading) {
        state = state.copyWith(
          localProfilesStatus: LocalProfilesStatus.unavailable,
        );
      }
      ref.read(localBackendNoticeProvider.notifier).state = error.message;
    }
    if (!_isHydrationCurrent(uid, generation)) return;
    await _refreshLocalDossiers(uid, generation, discardRevision);
  }

  Future<void> _refreshLocalDossiers(
    String uid,
    int generation,
    int discardRevision,
  ) async {
    try {
      final remote = await ref.read(localBackendProvider).listDrafts();
      if (!_isHydrationCurrent(uid, generation) ||
          discardRevision != _localDiscardRevision) {
        return;
      }
      final merged = {for (final c in remote) c.id: c};
      final active = state.activeConstat;
      if (active != null && active.status == ConstatStatus.draft) {
        if (!merged.containsKey(active.id)) {
          try {
            await ref
                .read(localBackendProvider)
                .getDraft(active.id, remember: false);
          } on LocalBackendException catch (error) {
            if (error.status != 404 && error.status != 410) rethrow;
            if (!_isHydrationCurrent(uid, generation) ||
                discardRevision != _localDiscardRevision ||
                state.activeConstat?.id != active.id) {
              return;
            }
            // A missing resource may be an unreconciled local draft. Only
            // the server's explicit discarded status permits cache cleanup.
            if (error.status == 410) {
              await _clearDiscardedDraft(active, generation);
              if (_isHydrationCurrent(uid, generation) &&
                  state.activeConstat?.id != active.id) {
                state = state.copyWith(
                  constats: merged.values.toList(),
                  localDossiersStatus: LocalDossiersStatus.ready,
                );
              }
              return;
            }
          }
        }
        if (!_isHydrationCurrent(uid, generation) ||
            discardRevision != _localDiscardRevision ||
            state.activeConstat?.id != active.id) {
          return;
        }
        merged[active.id] = active;
      }
      state = state.copyWith(
        constats: merged.values.toList(),
        localDossiersStatus: LocalDossiersStatus.ready,
      );
    } on LocalBackendException catch (error) {
      if (_isHydrationCurrent(uid, generation)) {
        state = state.copyWith(
          localDossiersStatus: LocalDossiersStatus.unavailable,
        );
        ref.read(localBackendNoticeProvider.notifier).state = error.message;
      }
    }
  }

  Future<void> refreshLocalBackend() async {
    if (state.currentUser.id.isEmpty) return;
    await _hydrateLocalBackend(state.currentUser.id, _hydrationGen.current);
  }

  Future<void> refreshLocalDossiers() async {
    final uid = state.currentUser.id;
    if (uid.isEmpty || !LocalBackendConfig.enabled) return;
    await _refreshLocalDossiers(
      uid,
      _hydrationGen.current,
      _localDiscardRevision,
    );
  }

  Future<void> refreshLocalProfiles() async {
    if (!LocalBackendConfig.enabled) {
      return;
    }
    final uid = state.currentUser.id;
    final generation = _hydrationGen.current;
    final primary = await ref
        .read(localBackendProvider)
        .read('/profiles/primary');
    if (!_isHydrationCurrent(uid, generation)) {
      throw const LocalBackendException('La session a changé.');
    }
    final selections = primary['primary'] as Map;
    final d = selections['driver']['profile'] as Map?;
    final v = selections['vehicle']['profile'] as Map?;
    final i = selections['insurance']['profile'] as Map?;
    state = state.copyWith(
      localProfilesStatus: LocalProfilesStatus.ready,
      currentUser: state.currentUser.copyWith(
        mainDriverProfileId: selections['driver']['id'],
        mainVehicleProfileId: selections['vehicle']['id'],
        mainInsuranceProfileId: selections['insurance']['id'],
      ),
      driverProfiles: d == null
          ? []
          : [DriverProfile.fromJson(Map<String, dynamic>.from(d))],
      vehicleProfiles: v == null
          ? []
          : [VehicleProfile.fromJson(Map<String, dynamic>.from(v))],
      insuranceProfiles: i == null
          ? []
          : [InsuranceProfile.fromJson(Map<String, dynamic>.from(i))],
    );
  }

  Future<void> openLocalBackendDraft(Constat draft) async {
    final active = state.activeConstat;
    const keepLocal = LocalBackendException(
      'Reprenez le brouillon local actif. Aucun remplacement automatique.',
    );
    if (draft.userId != state.currentUser.id ||
        draft.status != ConstatStatus.draft) {
      throw const LocalBackendException('Constat historique en lecture seule.');
    }
    if (active != null && active.status == ConstatStatus.draft) {
      if (active.id != draft.id) throw keepLocal;
      return;
    }
    final local = ref
        .read(localDraftServiceProvider)
        .inspectDraft(draft.userId);
    final saved = local.draft;
    if (saved != null) {
      if (saved.constat.id != draft.id) throw keepLocal;
      state = state.copyWith(
        activeConstat: saved.constat,
        constats: _upsertConstat(saved.constat),
        scans: [
          ...saved.scans,
          ...state.scans.where(
            (scan) => !saved.scans.any((item) => item.id == scan.id),
          ),
        ],
      );
      return;
    }
    if (local.status != LocalDraftLoadStatus.none) throw keepLocal;
    await _persistEditableDraftLocally(draft);
    state = state.copyWith(activeConstat: draft);
  }

  Future<void> retryLocalBackendSave() async {
    final draft = state.activeConstat;
    if (draft != null) {
      await _saveLocalBackendDraft(draft);
    }
  }

  Future<Constat> _synchronizeLocalCapture(Constat proposed) async {
    final backend = ref.read(localBackendProvider);
    final journal = backend.journal('/constats/${proposed.id}');
    if (journal == null) {
      throw const LocalBackendException('Version serveur requise.');
    }
    var canonical = decodeDraft(
      requireLocalJson(requireLocalJson(journal['resource'])['constat']),
      proposed.userId,
    );
    var recaptured = false;
    for (final kind in ['driver', 'vehicle', 'insurance']) {
      final wanted = switch (kind) {
        'driver' => proposed.driverSnapshot,
        'vehicle' => proposed.vehicleSnapshot,
        _ => proposed.insuranceSnapshot,
      };
      final prior = switch (kind) {
        'driver' => canonical.driverSnapshot,
        'vehicle' => canonical.vehicleSnapshot,
        _ => canonical.insuranceSnapshot,
      };
      if (wanted == null) {
        continue;
      }
      if (prior != null &&
          wanted['id'] == prior['id'] &&
          const DeepCollectionEqualityForJson().equals(
            profilePayload(kind, wanted),
            profilePayload(kind, prior),
          )) {
        continue;
      }
      if (wanted['verificationStatus'] != 'confirmed') {
        throw const LocalBackendException(
          'Confirmez le profil avant recapture.',
        );
      }
      final profileId = wanted['id'];
      if (profileId is! String || profileId.isEmpty) {
        throw const LocalBackendException('Identité du profil invalide.');
      }
      final permitScanId = kind == 'driver'
          ? wanted['driverDocumentScanId']
          : null;
      await backend.saveConfirmedProfile(
        kind,
        profileId,
        wanted,
        scanId: permitScanId is String && permitScanId.isNotEmpty
            ? permitScanId
            : null,
      );
      canonical = await backend.recapture(proposed.id, kind);
      recaptured = true;
    }
    if (recaptured) {
      _confirmedSubmissionSnapshot = null;
    }
    final normalized = proposed.copyWith(
      driverProfileId: canonical.driverProfileId,
      vehicleProfileId: canonical.vehicleProfileId,
      insuranceProfileId: canonical.insuranceProfileId,
      driverSnapshot: canonical.driverSnapshot,
      vehicleSnapshot: canonical.vehicleSnapshot,
      insuranceSnapshot: canonical.insuranceSnapshot,
      partyAInsuranceSnapshot: canonical.partyAInsuranceSnapshot,
      partyBTargetInsuranceSnapshot: canonical.partyBTargetInsuranceSnapshot,
      isAutoFilled: canonical.isAutoFilled,
      officialForm: recaptured
          ? proposed.officialForm.copyWith(
              partyA: proposed.officialForm.partyA.copyWith(
                signature: const [],
              ),
            )
          : proposed.officialForm,
    );
    if (!recaptured &&
        _confirmedSubmissionSnapshot == jsonEncode(proposed.toJson())) {
      _confirmedSubmissionSnapshot = jsonEncode(normalized.toJson());
    }
    return jsonEncode(normalized.toJson()) == jsonEncode(proposed.toJson())
        ? proposed
        : normalized;
  }

  Future<void> _saveLocalBackendDraft(Constat draft) async {
    // Durable local write comes first. Serialize network writes and retain the
    // original ETag on failure; never fetch-and-overwrite after a 412.
    state = state.copyWith(
      activeConstat: draft,
      constats: _upsertConstat(draft),
    );
    await _persistEditableDraftLocally(draft);
    final backend = ref.read(localBackendProvider);
    final saveGeneration = _hydrationGen.current;
    final saveUid = draft.userId;
    _remoteDraftPersistenceTail = _remoteDraftPersistenceTail
        .catchError((_) {})
        .then((_) async {
          try {
            if (!_hydrationGen.isCurrent(
              uid: saveUid,
              generation: saveGeneration,
            )) {
              return;
            }
            final synchronized = await _synchronizeLocalCapture(draft);
            if (!_hydrationGen.isCurrent(
              uid: saveUid,
              generation: saveGeneration,
            )) {
              return;
            }
            await backend.saveDraft(synchronized);
            if (identical(state.activeConstat, draft)) {
              state = state.copyWith(
                activeConstat: synchronized,
                constats: _upsertConstat(synchronized),
              );
              await _persistEditableDraftLocally(synchronized);
            }
            if (state.currentUser.id == draft.userId) {
              ref.read(localBackendNoticeProvider.notifier).state = null;
              ref.read(localSyncConflictProvider.notifier).state = null;
            }
          } on LocalBackendException catch (error) {
            if (state.currentUser.id == draft.userId) {
              if (error is LocalSyncConflict) {
                ref.read(localSyncConflictProvider.notifier).state = error;
              }
              ref.read(localBackendNoticeProvider.notifier).state =
                  error.message;
            }
          }
        });
    await _remoteDraftPersistenceTail;
  }

  bool _isHydrationCurrent(String uid, int generation) =>
      _hydrationGen.isCurrent(uid: uid, generation: generation) &&
      state.currentUser.id == uid;

  Future<void> _hydrateCurrentUserFromFirestore(
    String uid,
    int generation,
  ) async {
    final authUser = ref.read(appSessionAuthProvider).currentUser;
    if (authUser == null || authUser.uid != uid) {
      return;
    }

    final currentUser = state.currentUser;

    try {
      final userRef = ref
          .read(appSessionFirestoreProvider)
          .collection('users')
          .doc(uid);
      final snapshot = await userRef.get();

      if (!_isHydrationCurrent(uid, generation)) {
        return;
      }

      if (!snapshot.exists) {
        state = state.copyWith(
          currentUser: currentUser.copyWith(
            id: authUser.uid,
            email: authUser.email ?? currentUser.email,
            fullName: authUser.displayName ?? currentUser.fullName,
            phoneNumber: authUser.phoneNumber ?? currentUser.phoneNumber,
            isEmailVerified: authUser.emailVerified,
            updatedAt: currentUser.updatedAt,
          ),
        );
        return;
      }

      final profileSnapshots = await Future.wait([
        userRef.collection('profile').doc('insurance').get(),
        userRef.collection('profile').doc('vehicle').get(),
        userRef.collection('profile').doc('driver').get(),
      ]);
      if (!_isHydrationCurrent(uid, generation)) {
        return;
      }

      final data = snapshot.data()!;
      final firstName = _stringOrNull(data['firstName']);
      final lastName = _stringOrNull(data['lastName']);
      final firestoreEmail = _stringOrNull(data['email']);
      final phone = _stringOrNull(data['phone']);
      final insuranceNumber = _stringOrNull(data['insuranceNumber']);
      final insuranceId = _stringOrNull(data['insuranceId']);
      final contractNumber = _stringOrNull(data['contractNumber']);
      final agencyCode = _stringOrNull(data['agencyCode']);
      final role = _stringOrNull(data['role']);

      final fullName = [
        firstName,
        lastName,
      ].whereType<String>().where((value) => value.isNotEmpty).join(' ');

      InsuranceProfile? insuranceProfile;
      if (insuranceId != null || contractNumber != null || agencyCode != null) {
        insuranceProfile = InsuranceProfile(
          id: insuranceId ?? 'insurance_$uid',
          userId: uid,
          insuranceNumber: contractNumber ?? '',
          companyName: agencyCode ?? '',
          isPrimary: true,
          verificationStatus: ProfileVerificationStatus.unverified,
          createdAt: currentUser.createdAt,
          updatedAt: currentUser.updatedAt,
        );
      }
      final insuranceData = profileSnapshots[0].data();
      if (insuranceData != null) {
        final hydrated = InsuranceProfile.fromJson(insuranceData);
        if (hydrated.userId == uid) insuranceProfile = hydrated;
      }
      VehicleProfile? vehicleProfile;
      final vehicleData = profileSnapshots[1].data();
      if (vehicleData != null) {
        final hydrated = VehicleProfile.fromJson(vehicleData);
        if (hydrated.userId == uid) vehicleProfile = hydrated;
      }
      DriverProfile? driverProfile;
      final driverData = profileSnapshots[2].data();
      if (driverData != null) {
        final hydrated = DriverProfile.fromJson(driverData);
        if (hydrated.userId == uid) driverProfile = hydrated;
      }

      state = state.copyWith(
        currentUser: currentUser.copyWith(
          id: uid,
          email: firestoreEmail ?? authUser.email ?? currentUser.email,
          fullName: fullName.isEmpty ? null : fullName,
          phoneNumber: phone,
          insuranceNumber: insuranceNumber,
          isEmailVerified: authUser.emailVerified,
          mainInsuranceProfileId: insuranceProfile?.id,
          mainVehicleProfileId: vehicleProfile?.id,
          mainDriverProfileId: driverProfile?.id,
          updatedAt: currentUser.updatedAt,
          role: role,
        ),
        insuranceProfiles: insuranceProfile == null
            ? const <InsuranceProfile>[]
            : <InsuranceProfile>[insuranceProfile],
        vehicleProfiles: vehicleProfile == null
            ? const <VehicleProfile>[]
            : <VehicleProfile>[vehicleProfile],
        driverProfiles: driverProfile == null
            ? const <DriverProfile>[]
            : <DriverProfile>[driverProfile],
      );
    } catch (_) {
      if (!_isHydrationCurrent(uid, generation)) {
        return;
      }
      state = state.copyWith(
        currentUser: currentUser.copyWith(
          id: uid,
          email: authUser.email ?? currentUser.email,
          fullName: authUser.displayName ?? currentUser.fullName,
          phoneNumber: authUser.phoneNumber ?? currentUser.phoneNumber,
          isEmailVerified: authUser.emailVerified,
          updatedAt: currentUser.updatedAt,
        ),
      );
    }
  }

  Future<void> _loadConstatsFromFirestore(String userId, int generation) async {
    try {
      final snapshot = await ref
          .read(appSessionFirestoreProvider)
          .collection('users')
          .doc(userId)
          .collection('constats')
          .orderBy('createdAt', descending: true)
          .get();

      if (!_isHydrationCurrent(userId, generation)) {
        return;
      }

      if (snapshot.docs.isEmpty) {
        return;
      }

      final loadedConstats = snapshot.docs
          .map((doc) {
            try {
              return Constat.fromJson(doc.data());
            } catch (e) {
              debugPrint('Error parsing constat ${doc.id}: $e');
              return null;
            }
          })
          .whereType<Constat>()
          .toList();

      if (loadedConstats.isEmpty) {
        return;
      }

      // Merge loaded constats into state
      final mergedConstats = <String, Constat>{};

      // Add existing in-memory constats first
      for (final constat in state.constats) {
        mergedConstats[constat.id] = constat;
      }

      // Add/overwrite with Firestore constats
      for (final constat in loadedConstats) {
        mergedConstats[constat.id] = constat;
      }

      final sortedConstats = mergedConstats.values.toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

      // Find active draft (most recent draft constat)
      final activeDraft = sortedConstats
          .where((c) => c.status == ConstatStatus.draft)
          .firstOrNull;

      state = state.copyWith(
        constats: List<Constat>.unmodifiable(sortedConstats),
        activeConstat: activeDraft,
      );

      debugPrint('Loaded ${loadedConstats.length} constats from Firestore');
    } catch (e) {
      debugPrint('Error loading constats from Firestore: $e');
      // Don't crash - keep local state
    }
  }

  Future<void> _saveConstatToFirestore(Constat constat) async {
    try {
      final userId = constat.userId;
      if (userId.isEmpty) {
        debugPrint('Cannot save constat: userId is empty');
        return;
      }

      if (constat.status == ConstatStatus.draft) {
        await ref.read(constatRemotePersistenceProvider).saveConstat(constat);
      } else {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(userId)
            .collection('constats')
            .doc(constat.id)
            .set(
              constat.toJson(includeReconstruction: false)
                ..remove('photoScansSnapshot'),
              SetOptions(merge: true),
            );
      }

      debugPrint('Saved constat ${constat.id} to Firestore');
    } catch (e) {
      debugPrint('Error saving constat to Firestore: $e');
      // Don't crash - local state is already updated
    }
  }

  Future<void> _loadScansFromFirestore(String userId, int generation) async {
    try {
      final snapshot = await ref
          .read(appSessionFirestoreProvider)
          .collection('users')
          .doc(userId)
          .collection('scans')
          .orderBy('createdAt', descending: true)
          .get();

      if (!_isHydrationCurrent(userId, generation)) {
        return;
      }

      if (snapshot.docs.isEmpty) {
        return;
      }

      final loadedScans = snapshot.docs
          .map((doc) {
            try {
              return DocumentScan.fromJson(doc.data());
            } catch (e) {
              debugPrint('Error parsing scan ${doc.id}: $e');
              return null;
            }
          })
          .whereType<DocumentScan>()
          .toList();

      if (loadedScans.isEmpty) {
        return;
      }

      // Merge loaded scans into state
      final mergedScans = <String, DocumentScan>{};

      // Add existing in-memory scans first
      for (final scan in state.scans) {
        mergedScans[scan.id] = scan;
      }

      // Add/overwrite with Firestore scans
      for (final scan in loadedScans) {
        mergedScans[scan.id] = scan;
      }

      final sortedScans = mergedScans.values.toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

      state = state.copyWith(
        scans: List<DocumentScan>.unmodifiable(sortedScans),
      );

      debugPrint('Loaded ${loadedScans.length} scans from Firestore');
    } catch (e) {
      debugPrint('Error loading scans from Firestore: $e');
      // Don't crash - keep local state
    }
  }

  String? _stringOrNull(Object? value) {
    if (value is! String) {
      return null;
    }
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  void syncCurrentUserProfile({
    required String firstName,
    required String lastName,
    required String phone,
  }) {
    final fullName = [
      firstName.trim(),
      lastName.trim(),
    ].where((value) => value.isNotEmpty).join(' ');

    state = state.copyWith(
      currentUser: state.currentUser.copyWith(
        fullName: fullName.isEmpty ? state.currentUser.fullName : fullName,
        phoneNumber: phone.trim().isEmpty
            ? state.currentUser.phoneNumber
            : phone.trim(),
        updatedAt: DateTime.now(),
      ),
    );
  }

  DocumentScan startVehicleScan() {
    final now = DateTime.now();
    final scan = DocumentScan(
      id: _id('scan'),
      userId: state.currentUser.id,
      scanType: DocumentScanType.vehiclePhoto,
      status: DocumentScanStatus.pending,
      source: 'camera',
      notes: 'Vehicle capture started from the scan center.',
      createdAt: now,
      updatedAt: now,
    );

    state = state.copyWith(activeScan: scan, scans: _upsertScan(scan));

    return scan;
  }

  DocumentScan startCarteGriseScan({String source = 'camera'}) {
    final now = DateTime.now();
    final scan = DocumentScan(
      id: _id('scan'),
      userId: state.currentUser.id,
      scanType: DocumentScanType.carteGrise,
      status: DocumentScanStatus.pending,
      source: source,
      notes: 'Carte grise capture started from the document scan flow.',
      createdAt: now,
      updatedAt: now,
    );

    state = state.copyWith(activeScan: scan, scans: _upsertScan(scan));

    return scan;
  }

  void markActiveScanProcessing() {
    final activeScan = state.activeScan;
    if (activeScan == null) {
      return;
    }

    final updatedScan = activeScan.copyWith(
      status: DocumentScanStatus.processing,
      notes: 'OCR and validation are running on the captured document.',
      updatedAt: DateTime.now(),
    );

    state = state.copyWith(
      activeScan: updatedScan,
      scans: _upsertScan(updatedScan),
    );
  }

  void rejectActiveDocumentScan(String errorMessage) {
    final activeScan = state.activeScan;
    if (activeScan == null) {
      return;
    }
    final now = DateTime.now();
    final failedScan = activeScan.copyWith(
      status: DocumentScanStatus.failed,
      ocrRawText: null,
      extractedData: null,
      confidenceScore: null,
      qualityScore: null,
      ocrWarnings: const [],
      fieldConfidence: const {},
      ocrEngine: null,
      processingMs: null,
      relatedProfileId: null,
      relatedProfileType: null,
      notes: errorMessage,
      errorMessage: errorMessage,
      processedAt: now,
      updatedAt: now,
    );
    state = state.copyWith(
      activeScan: failedScan,
      scans: _upsertScan(failedScan),
    );
  }

  void completeActiveScan() {
    final activeScan = state.activeScan;
    if (activeScan == null) {
      return;
    }

    final now = DateTime.now();
    final extractedData = <String, dynamic>{
      'plateNumber': '123 TUN 456',
      'brand': 'Peugeot',
      'model': '208',
      'vin': 'VF3XXXXXXXXXXXX',
      'ownerName': 'Mohamed Ben Ali',
      'insuranceCompany': 'STAR Assurances',
      'insuranceNumber': 'INS-2026-0001',
      'policyType': 'Auto',
      'driverFullName': state.currentUser.fullName ?? 'Mohamed Ben Ali',
      'driverLicenseNumber': 'DL-123456',
      'driverPhoneNumber': state.currentUser.phoneNumber,
      'qualityLabel': 'Vehicle detected',
      'qualityScore': 0.82,
      'summary':
          'Plate text recognized successfully. Vehicle details were extracted into reusable profiles.',
    };

    final insuranceProfile = _buildInsuranceProfile(
      scanId: activeScan.id,
      extractedData: extractedData,
      now: now,
    );
    final vehicleProfile = _buildVehicleProfile(
      scanId: activeScan.id,
      insuranceProfileId: insuranceProfile.id,
      extractedData: extractedData,
      now: now,
    );
    final driverProfile = _buildDriverProfile(
      scanId: activeScan.id,
      extractedData: extractedData,
      now: now,
    );

    final completedScan = activeScan.copyWith(
      status: DocumentScanStatus.completed,
      ocrRawText: extractedData['plateNumber'] as String?,
      extractedData: extractedData,
      confidenceScore: 0.89,
      qualityScore: extractedData['qualityScore'] as double,
      relatedProfileId: vehicleProfile.id,
      relatedProfileType: ProfileType.vehicle,
      notes: extractedData['summary'] as String?,
      processedAt: now,
      updatedAt: now,
    );

    state = state.copyWith(
      currentUser: state.currentUser.copyWith(
        mainInsuranceProfileId: insuranceProfile.id,
        mainVehicleProfileId: vehicleProfile.id,
        mainDriverProfileId: driverProfile.id,
        updatedAt: now,
      ),
      activeScan: completedScan,
      insuranceProfiles: _upsertInsuranceProfile(insuranceProfile),
      vehicleProfiles: _upsertVehicleProfile(vehicleProfile),
      driverProfiles: _upsertDriverProfile(driverProfile),
      scans: _upsertScan(completedScan),
    );
  }

  void completeCarteGriseScan({
    required String plateNumber,
    required String ownerName,
    required String brand,
    required String model,
    required String vin,
    double confidence = 0.0,
    Set<String> uncertainFields = const {},
    String? manufacturerType,
    String? registrationDate,
    String? debugRawText,
    String? debugCleanedText,
  }) {
    final activeScan = state.activeScan;
    if (activeScan == null ||
        activeScan.scanType != DocumentScanType.carteGrise) {
      return;
    }

    final now = DateTime.now();
    final confidenceLevel = confidence >= 0.70
        ? 'good'
        : confidence >= 0.40
        ? 'medium'
        : 'weak';
    final qualityLabel = confidence >= 0.70
        ? 'Document recognized'
        : confidence >= 0.40
        ? 'Partial recognition'
        : 'Low confidence';
    final extractedData = <String, dynamic>{
      'plateNumber': plateNumber,
      'ownerName': ownerName,
      'brand': brand,
      'model': model,
      'vin': vin,
      'registrationDate': registrationDate,
      'manufacturerType': ?manufacturerType,
      'qualityLabel': qualityLabel,
      'qualityScore': confidence,
      'confidenceLevel': confidenceLevel,
      'uncertainFields': uncertainFields.toList(),
      'summary':
          'Carte grise data was extracted and attached to the vehicle profile flow.',
      if (kDebugMode && debugRawText != null) '_debug_raw_ocr': debugRawText,
      if (kDebugMode && debugCleanedText != null)
        '_debug_cleaned_ocr': debugCleanedText,
    };

    final completedScan = activeScan.copyWith(
      status: DocumentScanStatus.completed,
      ocrRawText: plateNumber,
      extractedData: extractedData,
      confidenceScore: confidence,
      qualityScore: confidence,
      notes: extractedData['summary'] as String?,
      processedAt: now,
      updatedAt: now,
    );

    state = state.copyWith(
      activeScan: completedScan,
      scans: _upsertScan(completedScan),
    );
  }

  // ---------------------------------------------------------------------------
  // Permis (driver license) scan completion
  // ---------------------------------------------------------------------------

  DocumentScan startPermisScan({String source = 'camera'}) {
    final now = DateTime.now();
    final scan = DocumentScan(
      id: _id('scan'),
      userId: state.currentUser.id,
      scanType: DocumentScanType.driverLicense,
      status: DocumentScanStatus.pending,
      source: source,
      notes: 'Permis capture started from the document scan flow.',
      createdAt: now,
      updatedAt: now,
    );
    state = state.copyWith(activeScan: scan, scans: _upsertScan(scan));
    return scan;
  }

  void completePermisScan(DriverLicenseData data) {
    final activeScan = state.activeScan;
    if (activeScan == null ||
        activeScan.scanType != DocumentScanType.driverLicense) {
      return;
    }
    final now = DateTime.now();
    final scan = activeScan.copyWith(
      status: DocumentScanStatus.completed,
      extractedData: {
        'fullName': data.displayName,
        'firstName': data.firstName,
        'lastName': data.lastName,
        'licenseNumber': data.licenseNumber,
        'nationalId': data.nationalId,
        'dateOfBirth': data.dateOfBirth,
        'birthPlace': data.birthPlace,
        'issueDate': data.issueDate,
        'expiryDate': data.expiryDate,
        'category': data.category,
        'qualityScore': data.confidence,
        'confidenceLevel': data.confidenceLevel.name,
        'uncertainFields': data.uncertainFields.toList(),
      },
      confidenceScore: data.confidence,
      qualityScore: data.confidence,
      processedAt: now,
      updatedAt: now,
    );
    state = state.copyWith(activeScan: scan, scans: _upsertScan(scan));
  }

  // ---------------------------------------------------------------------------
  // Assurance (insurance) scan completion
  // ---------------------------------------------------------------------------

  DocumentScan startAssuranceScan({String source = 'camera'}) {
    final now = DateTime.now();
    final scan = DocumentScan(
      id: _id('scan'),
      userId: state.currentUser.id,
      scanType: DocumentScanType.insurance,
      status: DocumentScanStatus.pending,
      source: source,
      notes: 'Assurance capture started from the document scan flow.',
      createdAt: now,
      updatedAt: now,
    );
    state = state.copyWith(activeScan: scan, scans: _upsertScan(scan));
    return scan;
  }

  void completeAssuranceScan(
    Map<String, dynamic> fields, {
    double confidence = 0.0,
    List<String>? warnings,
    Map<String, double>? fieldConfidence,
    String? engine,
    int? processingMs,
    bool reviewOnly = false,
  }) {
    final activeScan = state.activeScan;
    if (activeScan == null ||
        activeScan.scanType != DocumentScanType.insurance) {
      return;
    }

    final now = DateTime.now();
    final confidenceLevel = confidence >= 0.70
        ? 'good'
        : confidence >= 0.40
        ? 'medium'
        : 'weak';
    final qualityLabel = confidence >= 0.70
        ? 'Insurance document recognized'
        : confidence >= 0.40
        ? 'Partial recognition'
        : 'Low confidence';

    final insuranceNumber =
        fields['contractNumber']?.toString() ??
        fields['insuranceNumber']?.toString() ??
        '';
    final companyName = fields['companyName']?.toString() ?? '';
    final policyHolderName = fields['policyHolderName']?.toString() ?? '';
    final policyType = fields['policyType']?.toString() ?? '';
    final extractedData = <String, dynamic>{
      ...fields,
      'qualityLabel': qualityLabel,
      'qualityScore': confidence,
      'confidenceLevel': confidenceLevel,
      'warnings': ?warnings,
      'fieldConfidence': ?fieldConfidence,
      'engine': ?engine,
      'processingMs': ?processingMs,
      'summary': 'Insurance attestation data extracted from assurance scan.',
    };
    final completedScan = activeScan.copyWith(
      status: DocumentScanStatus.completed,
      ocrRawText: insuranceNumber,
      extractedData: extractedData,
      confidenceScore: confidence,
      qualityScore: confidence,
      fieldConfidence: fieldConfidence ?? const {},
      ocrWarnings: warnings ?? const [],
      ocrEngine: engine,
      processingMs: processingMs,
      notes: extractedData['summary'] as String?,
      processedAt: now,
      updatedAt: now,
    );
    if (reviewOnly) {
      state = state.copyWith(
        activeScan: completedScan,
        scans: _upsertScan(completedScan),
      );
      return;
    }

    final existing = state.mainInsuranceProfile;
    final insuranceProfile =
        (existing ??
                InsuranceProfile(
                  id: _id('insurance'),
                  userId: state.currentUser.id,
                  insuranceNumber: insuranceNumber,
                  companyName: companyName,
                  isPrimary: true,
                  verificationStatus: ProfileVerificationStatus.extracted,
                  createdAt: now,
                  updatedAt: now,
                ))
            .copyWith(
              insuranceNumber: insuranceNumber.isEmpty
                  ? existing?.insuranceNumber ?? ''
                  : insuranceNumber,
              companyName: companyName.isEmpty
                  ? existing?.companyName ?? ''
                  : companyName,
              policyHolderName: policyHolderName.isEmpty
                  ? null
                  : policyHolderName,
              policyType: policyType.isEmpty ? null : policyType,
              documentScanId: activeScan.id,
              isPrimary: true,
              verificationStatus: ProfileVerificationStatus.extracted,
              updatedAt: now,
            );

    final linkedScan = completedScan.copyWith(
      relatedProfileId: insuranceProfile.id,
      relatedProfileType: ProfileType.insurance,
    );

    state = state.copyWith(
      currentUser: state.currentUser.copyWith(
        mainInsuranceProfileId: insuranceProfile.id,
        updatedAt: now,
      ),
      activeScan: linkedScan,
      insuranceProfiles: _upsertInsuranceProfile(insuranceProfile),
      scans: _upsertScan(linkedScan),
    );
  }

  Future<void> saveConfirmedInsuranceProfile(InsuranceProfile profile) async {
    final now = DateTime.now();
    final updatedProfile = profile.copyWith(
      verificationStatus: ProfileVerificationStatus.confirmed,
      updatedAt: now,
    );
    final activeScan = state.activeScan;
    final completedScan =
        activeScan != null &&
            activeScan.userId == updatedProfile.userId &&
            activeScan.scanType == DocumentScanType.insurance
        ? activeScan.copyWith(
            status: DocumentScanStatus.completed,
            relatedProfileId: updatedProfile.id,
            relatedProfileType: ProfileType.insurance,
            processedAt: activeScan.processedAt ?? now,
            updatedAt: now,
          )
        : null;
    await _persistProfileAndScan(
      userId: updatedProfile.userId,
      profileDocument: 'insurance',
      profileData: updatedProfile.toJson(),
      scan: completedScan,
    );
    state = state.copyWith(
      insuranceProfiles: _upsertInsuranceProfile(updatedProfile),
      activeScan: completedScan ?? state.activeScan,
      scans: completedScan == null ? state.scans : _upsertScan(completedScan),
      currentUser: state.currentUser.copyWith(
        mainInsuranceProfileId: updatedProfile.id,
        updatedAt: now,
      ),
    );
  }

  Future<void> saveConfirmedDriverProfile({bool attachToDraft = true}) async {
    final profile = state.mainDriverProfile;
    if (profile == null) {
      throw StateError('No driver profile to persist.');
    }
    final now = DateTime.now();
    final updatedProfile = profile.copyWith(
      verificationStatus: ProfileVerificationStatus.confirmed,
      updatedAt: now,
    );
    final activeScan = state.activeScan;
    final completedScan =
        activeScan != null &&
            activeScan.userId == profile.userId &&
            activeScan.scanType == DocumentScanType.driverLicense
        ? activeScan.copyWith(
            status: DocumentScanStatus.completed,
            relatedProfileId: profile.id,
            relatedProfileType: ProfileType.driver,
            processedAt: activeScan.processedAt ?? now,
            updatedAt: now,
          )
        : null;
    await _persistProfileAndScan(
      userId: profile.userId,
      profileDocument: 'driver',
      profileData: updatedProfile.toJson(),
      scan: completedScan,
    );
    state = state.copyWith(
      currentUser: state.currentUser.copyWith(
        mainDriverProfileId: updatedProfile.id,
        updatedAt: now,
      ),
      driverProfiles: _upsertDriverProfile(updatedProfile),
      activeScan: completedScan ?? state.activeScan,
      scans: completedScan == null ? state.scans : _upsertScan(completedScan),
    );
    if (attachToDraft) updateDriverStep();
  }

  Future<void> saveConfirmedVehicleProfile() async {
    final profile = state.mainVehicleProfile;
    if (profile == null) {
      throw StateError('No vehicle profile to persist.');
    }
    final now = DateTime.now();
    final updatedProfile = profile.copyWith(
      verificationStatus: ProfileVerificationStatus.confirmed,
      updatedAt: now,
    );
    final activeScan = state.activeScan;
    final completedScan =
        activeScan != null &&
            activeScan.userId == profile.userId &&
            activeScan.scanType == DocumentScanType.carteGrise
        ? activeScan.copyWith(
            status: DocumentScanStatus.completed,
            relatedProfileId: profile.id,
            relatedProfileType: ProfileType.vehicle,
            processedAt: activeScan.processedAt ?? now,
            updatedAt: now,
          )
        : null;
    await _persistProfileAndScan(
      userId: profile.userId,
      profileDocument: 'vehicle',
      profileData: updatedProfile.toJson(),
      scan: completedScan,
    );
    state = state.copyWith(
      currentUser: state.currentUser.copyWith(
        mainVehicleProfileId: updatedProfile.id,
        updatedAt: now,
      ),
      vehicleProfiles: _upsertVehicleProfile(updatedProfile),
      activeScan: completedScan ?? state.activeScan,
      scans: completedScan == null ? state.scans : _upsertScan(completedScan),
    );
    updateVehicleStep();
  }

  Future<void> _persistProfileAndScan({
    required String userId,
    required String profileDocument,
    required Map<String, dynamic> profileData,
    DocumentScan? scan,
  }) async {
    if (userId.isEmpty || userId != state.currentUser.id) {
      throw StateError(
        'Profile owner does not match the authenticated session.',
      );
    }
    if (LocalBackendConfig.enabled) {
      await ref
          .read(localBackendProvider)
          .saveConfirmedProfile(
            profileDocument,
            profileData['id'] as String,
            profileData,
            scanId: scan?.id,
            ownerName: scan?.scanType == DocumentScanType.carteGrise
                ? profileData['ownerName'] as String?
                : null,
          );
      return;
    }
    final firestore = ref.read(appSessionFirestoreProvider);
    final userRef = firestore.collection('users').doc(userId);
    final batch = firestore.batch();
    batch.set(
      userRef.collection('profile').doc(profileDocument),
      profileData,
      SetOptions(merge: true),
    );
    if (scan != null) {
      batch.set(
        userRef.collection('scans').doc(scan.id),
        scan.toJson(),
        SetOptions(merge: true),
      );
    }
    await batch.commit();
  }

  void clearTemporaryInsuranceScan() {
    if (state.activeScan?.scanType == DocumentScanType.insurance) {
      state = state.copyWith(activeScan: null);
    }
  }

  Future<void> saveConfirmedConstatPartyAInsurance(InsuranceProfile profile) {
    final draft = state.activeConstat;
    if (draft == null) {
      return Future<void>.value();
    }
    return _setActiveConstat(
      InsuranceConstatSnapshotMapper.applyConfirmed(
        draft: draft,
        origin: InsuranceScanOrigin.constatPartyA,
        insurance: profile,
        now: DateTime.now(),
      ),
    );
  }

  Future<void> saveConfirmedConstatPartyBInsurance(InsuranceProfile profile) {
    final draft = state.activeConstat;
    if (draft == null) {
      return Future<void>.value();
    }
    return _setActiveConstat(
      InsuranceConstatSnapshotMapper.applyConfirmed(
        draft: draft,
        origin: InsuranceScanOrigin.constatPartyB,
        insurance: profile,
        now: DateTime.now(),
      ),
    );
  }

  void failAssuranceScan(String errorMessage) {
    rejectActiveDocumentScan(errorMessage);
  }

  bool hasResumableLocalDraft() {
    return state.recovery.status == ConstatRecoveryStatus.editableDraft ||
        state.recovery.status == ConstatRecoveryStatus.failedSubmission;
  }

  void restoreLocalDraft() {
    final draft = state.recovery.draft;
    final recoveryStatus = state.recovery.status;
    final uid = state.currentUser.id.trim();
    if (draft == null ||
        uid.isEmpty ||
        draft.userId != uid ||
        (recoveryStatus != ConstatRecoveryStatus.editableDraft &&
            recoveryStatus != ConstatRecoveryStatus.failedSubmission)) {
      return;
    }

    final linkedScanIds = <String>{
      ...draft.photoScanIds,
      ...draft.supportingDocumentScanIds,
    };
    final existingCurrentUserScans = state.scans
        .where((scan) => scan.userId == uid)
        .toList();
    final recoveredDraftScans = state.recovery.scans
        .where((scan) => scan.userId == uid && linkedScanIds.contains(scan.id))
        .toList();

    state = state.copyWith(
      activeConstat: draft,
      constats: _upsertConstat(draft),
      scans: mergeRecoveredScans(
        existing: existingCurrentUserScans,
        recovered: recoveredDraftScans,
      ),
    );
  }

  void updateMainInsuranceProfileInState(InsuranceProfile profile) {
    state = state.copyWith(
      insuranceProfiles: _upsertInsuranceProfile(profile),
      currentUser: state.currentUser.copyWith(
        mainInsuranceProfileId: profile.id,
      ),
    );
  }

  Future<void> signOut() async {
    if (LocalBackendConfig.enabled) {
      await _remoteDraftPersistenceTail.catchError((_) {});
      try {
        await ref.read(localBackendProvider).logout();
      } on LocalBackendException catch (error) {
        ref.read(localBackendNoticeProvider.notifier).state = error.message;
      } finally {
        ref.read(localAuthProvider.notifier).state = null;
      }
      return;
    }
    await signOutFirebaseSession();
    // Auth listener handles the rest
  }

  void completeActiveScanDemo() {
    final activeScan = state.activeScan;
    if (activeScan == null) {
      return;
    }

    final completedScan = activeScan.copyWith(
      status: DocumentScanStatus.completed,
      updatedAt: DateTime.now(),
    );
    state = state.copyWith(
      activeScan: completedScan,
      scans: _upsertScan(completedScan),
    );
  }

  void updateCarteGriseDraft({
    required String plateNumber,
    required String brand,
    required String manufacturerType,
    required String vin,
    String? model,
    DateTime? firstRegistrationDate,
    String? ownerName,
  }) {
    final activeScan = state.activeScan;
    final now = DateTime.now();
    final extractedData = <String, dynamic>{
      ...?activeScan?.extractedData,
      'plateNumber': plateNumber,
      'brand': brand,
      'manufacturerType': manufacturerType,
      'vin': vin,
      'qualityLabel':
          activeScan?.extractedData?['qualityLabel'] as String? ??
          'Document recognized',
      'summary':
          activeScan?.extractedData?['summary'] as String? ??
          'Carte grise data was extracted and attached to the vehicle profile flow.',
    };

    if (activeScan != null) {
      final updatedScan = activeScan.copyWith(
        ocrRawText: plateNumber,
        extractedData: extractedData,
        updatedAt: now,
      );

      state = state.copyWith(
        activeScan: updatedScan,
        scans: _upsertScan(updatedScan),
      );
    }

    final existingVehicle =
        state.mainVehicleProfile ??
        (activeScan?.scanType == DocumentScanType.carteGrise
            ? VehicleProfile(
                id: _id('vehicle'),
                userId: state.currentUser.id,
                plateNumber: plateNumber,
                isPrimary: true,
                verificationStatus: ProfileVerificationStatus.extracted,
                createdAt: now,
                updatedAt: now,
              )
            : null);
    if (existingVehicle != null) {
      final updatedVehicle = existingVehicle.copyWith(
        plateNumber: plateNumber,
        brand: brand,
        vin: vin,
        ownerName: ownerName ?? existingVehicle.ownerName,
        model: model?.isNotEmpty == true ? model : existingVehicle.model,
        firstRegistrationDate:
            firstRegistrationDate ?? existingVehicle.firstRegistrationDate,
        registrationDocumentScanId:
            activeScan?.id ?? existingVehicle.registrationDocumentScanId,
        verificationStatus: ProfileVerificationStatus.extracted,
        updatedAt: now,
      );

      state = state.copyWith(
        currentUser: state.currentUser.copyWith(
          mainVehicleProfileId: updatedVehicle.id,
          updatedAt: now,
        ),
        vehicleProfiles: _upsertVehicleProfile(updatedVehicle),
      );
    }
  }

  Future<void> startDraftConstat() async {
    if (LocalBackendConfig.enabled) {
      if (state.activeConstat?.status == ConstatStatus.draft) {
        return;
      }
      try {
        final backend = ref.read(localBackendProvider);
        final local = await ref
            .read(localDraftServiceProvider)
            .loadDraft(state.currentUser.id);
        if (local.status != LocalDraftLoadStatus.none) {
          throw const LocalBackendException(
            'Un brouillon local doit être repris avant toute création.',
          );
        }
        final draft = await backend.createDraft();
        await _persistEditableDraftLocally(draft);
        state = state.copyWith(
          activeConstat: draft,
          constats: _upsertConstat(draft),
        );
        ref.read(localBackendNoticeProvider.notifier).state = null;
      } on LocalBackendException catch (error) {
        ref.read(localBackendNoticeProvider.notifier).state = error.message;
      }
      return;
    }
    final now = DateTime.now();
    final current = state.activeConstat;

    if (current != null && current.status == ConstatStatus.draft) {
      return;
    }

    final draft = Constat(
      id: _id('constat'),
      userId: state.currentUser.id,
      referenceNumber: _constatReference(now),
      status: ConstatStatus.draft,
      driverProfileId: state.mainDriverProfile?.id,
      vehicleProfileId: state.mainVehicleProfile?.id,
      insuranceProfileId: state.mainInsuranceProfile?.id,
      driverSnapshot: state.mainDriverProfile?.toJson(),
      vehicleSnapshot: state.mainVehicleProfile?.toJson(),
      insuranceSnapshot: state.mainInsuranceProfile?.toJson(),
      photoScanIds: state.activeScan == null
          ? const <String>[]
          : <String>[state.activeScan!.id],
      supportingDocumentScanIds: state.activeScan == null
          ? const <String>[]
          : <String>[state.activeScan!.id],
      isAutoFilled:
          state.mainDriverProfile != null ||
          state.mainVehicleProfile != null ||
          state.mainInsuranceProfile != null,
      createdAt: now,
      updatedAt: now,
    );

    state = state.copyWith(
      activeConstat: draft,
      constats: _upsertConstat(draft),
    );

    await _persistEditableDraftLocally(draft);
    _queueConstatFirestoreSave(draft);
  }

  Future<void> saveAccidentDetails({
    required DateTime? dateTime,
    required String location,
    double? latitude,
    double? longitude,
    required String description,
    required String notes,
    required List<Map<String, dynamic>>? extractedEntities,
    OfficialConstatForm? officialForm,
  }) {
    final draft = state.activeConstat;
    if (draft == null) {
      return Future<void>.value();
    }

    final updated = draft.copyWith(
      accidentDateTime: dateTime,
      accidentLocation: location.isEmpty ? null : location,
      accidentLatitude: latitude ?? draft.accidentLatitude,
      accidentLongitude: longitude ?? draft.accidentLongitude,
      accidentDescription: description.isEmpty ? null : description,
      notes: notes.isEmpty ? null : notes,
      extractedEntities: extractedEntities,
      officialForm: officialForm ?? draft.officialForm,
      updatedAt: DateTime.now(),
    );

    return _setActiveConstat(updated);
  }

  Future<void> saveAccidentLocation({
    required String location,
    required double latitude,
    required double longitude,
  }) {
    final draft = state.activeConstat;
    if (draft == null) {
      return Future<void>.value();
    }
    return _setActiveConstat(
      draft.copyWith(
        accidentLocation: location.trim().isEmpty ? null : location.trim(),
        accidentLatitude: latitude,
        accidentLongitude: longitude,
        updatedAt: DateTime.now(),
      ),
    );
  }

  void updateAccidentStep() {
    final draft = state.activeConstat;
    if (draft == null) {
      return;
    }

    final updated = draft.copyWith(
      accidentDateTime: DateTime.now().subtract(const Duration(minutes: 45)),
      accidentLocation: 'Tunis - City Center',
      accidentDescription:
          'Low-speed urban collision recorded as a draft from the guided flow.',
      notes:
          'Weather was clear and traffic was moderate at the time of the incident.',
      updatedAt: DateTime.now(),
    );

    _setActiveConstat(updated);
  }

  void updateDriverStep() {
    final draft = state.activeConstat;
    if (draft == null) {
      return;
    }

    final updated = draft.copyWith(
      driverProfileId: state.mainDriverProfile?.id,
      driverSnapshot: state.mainDriverProfile?.toJson(),
      isAutoFilled: state.mainDriverProfile != null || draft.isAutoFilled,
      updatedAt: DateTime.now(),
    );

    _setActiveConstat(updated);
  }

  Future<void> saveConstatDriverDraft({
    required String fullName,
    required String licenseNumber,
    required String nationalId,
    String? officialAddress,
    bool updateOfficialName = false,
    String? phoneNumber,
    String? firstName,
    String? lastName,
    String? dateOfBirth,
    String? birthPlace,
    String? issueDate,
    String? expiryDate,
    String? category,
    bool reviewedPermit = false,
  }) {
    final now = DateTime.now();
    final draft = state.activeConstat;
    final snapshot = draft?.driverSnapshot;
    final savedAddress = snapshot?['address'];
    final existing =
        snapshot != null &&
            snapshot['driverDocumentScanId'] is String &&
            snapshot['id'] is String &&
            snapshot['userId'] == state.currentUser.id
        ? DriverProfile.fromJson(snapshot)
        : state.mainDriverProfile;
    final driverProfile =
        (existing ??
                DriverProfile(
                  id: _id('driver'),
                  userId: state.currentUser.id,
                  fullName: fullName,
                  isPrimary: true,
                  verificationStatus: ProfileVerificationStatus.confirmed,
                  createdAt: now,
                  updatedAt: now,
                ))
            .copyWith(
              fullName: fullName,
              firstName: firstName ?? existing?.firstName,
              lastName: lastName ?? existing?.lastName,
              birthPlace: birthPlace ?? existing?.birthPlace,
              licenseNumber: licenseNumber.isEmpty ? null : licenseNumber,
              nationalId: nationalId.isEmpty ? null : nationalId,
              dateOfBirth: dateOfBirth == null
                  ? existing?.dateOfBirth
                  : OcrDateParser.tryParse(dateOfBirth),
              licenseIssueDate: issueDate == null
                  ? existing?.licenseIssueDate
                  : OcrDateParser.tryParse(issueDate),
              licenseExpiryDate: expiryDate == null
                  ? existing?.licenseExpiryDate
                  : OcrDateParser.tryParse(expiryDate),
              licenseCategory: category ?? existing?.licenseCategory,
              address: savedAddress is String && savedAddress.trim().isNotEmpty
                  ? savedAddress
                  : existing?.address,
              phoneNumber: phoneNumber?.trim().isNotEmpty == true
                  ? phoneNumber
                  : existing?.phoneNumber,
              driverDocumentScanId: reviewedPermit
                  ? state.activeScan?.id ?? existing?.driverDocumentScanId
                  : existing?.driverDocumentScanId,
              isPrimary: true,
              verificationStatus: ProfileVerificationStatus.confirmed,
              updatedAt: now,
            );

    final activeScan = state.activeScan;
    final reviewedScan =
        activeScan != null &&
            activeScan.scanType == DocumentScanType.driverLicense &&
            (reviewedPermit || activeScan.id == existing?.driverDocumentScanId)
        ? activeScan.copyWith(
            relatedProfileId: driverProfile.id,
            relatedProfileType: ProfileType.driver,
            extractedData: {
              ...?activeScan.extractedData,
              'fullName': fullName,
              'firstName': ?firstName,
              'lastName': ?lastName,
              'licenseNumber': licenseNumber,
              'nationalId': nationalId,
              'dateOfBirth': ?dateOfBirth,
              'birthPlace': ?birthPlace,
              'issueDate': ?issueDate,
              'expiryDate': ?expiryDate,
              'category': ?category,
            },
            updatedAt: now,
          )
        : null;
    final nextState = state.copyWith(
      currentUser: state.currentUser.copyWith(
        mainDriverProfileId: driverProfile.id,
        updatedAt: now,
      ),
      driverProfiles: _upsertDriverProfile(driverProfile),
      activeScan: reviewedScan ?? state.activeScan,
      scans: reviewedScan == null ? state.scans : _upsertScan(reviewedScan),
    );

    state = nextState;
    if (draft == null) {
      return Future<void>.value();
    }
    final driverSnapshot = driverProfile.toJson();
    final hasReviewedName =
        reviewedPermit ||
        (existing?.driverDocumentScanId != null &&
            existing?.fullName == fullName);
    final enteredName = !updateOfficialName && officialAddress == null
        ? null
        : const OfficialPartyForm().mergeConfirmedSources(
            driver: {'fullName': fullName},
          );
    final officialPartyA = draft.officialForm.partyA
        .mergeConfirmedSources(driver: driverSnapshot)
        .copyWith(
          driverAddress: officialAddress,
          driverFullName: hasReviewedName
              ? fullName
              : enteredName?.driverFullName,
          driverFirstName: hasReviewedName
              ? driverProfile.firstName ?? ''
              : enteredName?.driverFirstName,
          driverLastName: hasReviewedName
              ? driverProfile.lastName ?? ''
              : enteredName?.driverLastName,
          licenseIssueDate: reviewedPermit
              ? driverProfile.licenseIssueDate
              : driverProfile.licenseIssueDate ??
                    draft.officialForm.partyA.licenseIssueDate,
          licenseNumber: licenseNumber,
        );
    return _setActiveConstat(
      draft.copyWith(
        driverProfileId: driverProfile.id,
        driverSnapshot: driverSnapshot,
        officialForm: draft.officialForm.copyWith(partyA: officialPartyA),
        isAutoFilled: true,
        updatedAt: now,
      ),
    );
  }

  void updateVehicleStep() {
    final draft = state.activeConstat;
    if (draft == null) {
      return;
    }

    final updated = draft.copyWith(
      vehicleProfileId: state.mainVehicleProfile?.id,
      insuranceProfileId: state.mainInsuranceProfile?.id,
      vehicleSnapshot: state.mainVehicleProfile?.toJson(),
      insuranceSnapshot: state.mainInsuranceProfile?.toJson(),
      isAutoFilled:
          state.mainVehicleProfile != null ||
          state.mainInsuranceProfile != null ||
          draft.isAutoFilled,
      updatedAt: DateTime.now(),
    );

    _setActiveConstat(updated);
  }

  Future<void> saveConstatVehicleDraft({
    required String plateNumber,
    required String brand,
    required String manufacturerType,
    required String vin,
  }) {
    final now = DateTime.now();
    final draft = state.activeConstat;
    final previousSnapshot = draft?.vehicleSnapshot;
    final existing =
        state.mainVehicleProfile ??
        (previousSnapshot != null &&
                previousSnapshot['userId'] == state.currentUser.id &&
                previousSnapshot['id'] == draft?.vehicleProfileId &&
                draft?.vehicleProfileId != null
            ? VehicleProfile.fromJson(previousSnapshot)
            : null);
    final vehicleProfile =
        (existing ??
                VehicleProfile(
                  id: _id('vehicle'),
                  userId: state.currentUser.id,
                  plateNumber: plateNumber,
                  isPrimary: true,
                  verificationStatus: ProfileVerificationStatus.confirmed,
                  createdAt: now,
                  updatedAt: now,
                ))
            .copyWith(
              plateNumber: plateNumber,
              brand: brand.isEmpty ? null : brand,
              vin: vin.isEmpty ? null : vin,
              isPrimary: true,
              verificationStatus: ProfileVerificationStatus.confirmed,
              updatedAt: now,
            );

    final nextState = state.copyWith(
      currentUser: state.currentUser.copyWith(
        mainVehicleProfileId: vehicleProfile.id,
        updatedAt: now,
      ),
      vehicleProfiles: _upsertVehicleProfile(vehicleProfile),
    );

    state = nextState;
    if (draft == null) {
      return Future<void>.value();
    }
    final vehicleSnapshot = vehicleProfile.toJson();
    final officialPartyA = draft.officialForm.partyA
        .mergeConfirmedSources(vehicle: vehicleSnapshot)
        .copyWith(
          plateNumber: plateNumber,
          brand: brand,
          vehicleTypeOrModel: manufacturerType,
        );
    return _setActiveConstat(
      draft.copyWith(
        vehicleProfileId: vehicleProfile.id,
        vehicleSnapshot: vehicleSnapshot,
        officialForm: draft.officialForm.copyWith(partyA: officialPartyA),
        isAutoFilled: true,
        updatedAt: now,
      ),
    );
  }

  Future<void> saveConstatInsuranceDraft({
    required String insuranceNumber,
    required String companyName,
    required String policyHolderName,
    required String policyType,
    String? insuredAddress,
    String? insuredPhoneNumber,
    String? startDate,
    String? endDate,
    String partyBInsuranceNumber = '',
    String partyBCompanyName = '',
    String partyBPolicyHolderName = '',
    String partyBPolicyType = '',
    String? partyBInsuredAddress,
    String? partyBStartDate,
    String? partyBEndDate,
  }) {
    final now = DateTime.now();
    final draft = state.activeConstat;
    final snapshot = draft?.partyAInsuranceSnapshot ?? draft?.insuranceSnapshot;
    final captured = snapshot == null
        ? null
        : InsuranceProfile.fromJson(snapshot);
    final existing =
        captured != null &&
            captured.id.isNotEmpty &&
            captured.userId == state.currentUser.id &&
            captured.contractNumber == insuranceNumber.trim()
        ? captured
        : state.mainInsuranceProfile;
    final effectiveInsuredAddress = insuredAddress ?? existing?.insuredAddress;
    final effectiveStartDate = startDate == null
        ? existing?.startDate
        : OcrDateParser.tryParse(startDate);
    final effectiveEndDate = endDate == null
        ? existing?.endDate
        : OcrDateParser.tryParse(endDate);
    final insuranceProfile =
        (existing ??
                InsuranceProfile(
                  id: _id('insurance'),
                  userId: state.currentUser.id,
                  insuranceNumber: insuranceNumber,
                  companyName: companyName,
                  isPrimary: true,
                  verificationStatus: ProfileVerificationStatus.confirmed,
                  createdAt: now,
                  updatedAt: now,
                ))
            .copyWith(
              insuranceNumber: insuranceNumber,
              companyName: companyName,
              policyHolderName: policyHolderName.isEmpty
                  ? null
                  : policyHolderName,
              insuredAddress: effectiveInsuredAddress,
              startDate: effectiveStartDate,
              endDate: effectiveEndDate,
              policyType: policyType.isEmpty ? null : policyType,
              vehicleSerialNumber:
                  existing?.contractNumber == insuranceNumber.trim()
                  ? existing?.vehicleSerialNumber
                  : null,
              isPrimary: true,
              verificationStatus: ProfileVerificationStatus.confirmed,
              updatedAt: now,
            );

    final nextState = state.copyWith(
      currentUser: state.currentUser.copyWith(
        mainInsuranceProfileId: insuranceProfile.id,
        updatedAt: now,
      ),
      insuranceProfiles: _upsertInsuranceProfile(insuranceProfile),
    );

    state = nextState;

    // Patch active constat with separate Party A / Party B snapshots
    if (draft != null) {
      final insuranceSnapshot = insuranceProfile.toJson();
      final partyASnap = <String, dynamic>{
        ...?draft.partyAInsuranceSnapshot,
        ...insuranceSnapshot,
        'insuranceNumber': insuranceNumber,
        'companyName': companyName,
        'policyHolderName': policyHolderName.isEmpty ? null : policyHolderName,
        'policyType': policyType.isEmpty ? null : policyType,
      };

      final trimmedPartyB = partyBInsuranceNumber.trim();
      final parsedPartyBStartDate = OcrDateParser.tryParse(partyBStartDate);
      final parsedPartyBEndDate = OcrDateParser.tryParse(partyBEndDate);
      final hasPartyB =
          trimmedPartyB.isNotEmpty ||
          partyBCompanyName.trim().isNotEmpty ||
          partyBPolicyHolderName.trim().isNotEmpty ||
          (partyBInsuredAddress?.trim().isNotEmpty ?? false) ||
          (partyBStartDate?.trim().isNotEmpty ?? false) ||
          (partyBEndDate?.trim().isNotEmpty ?? false) ||
          partyBPolicyType.trim().isNotEmpty;
      final partyBSnap = !hasPartyB
          ? null
          : <String, dynamic>{
              ...?draft.partyBTargetInsuranceSnapshot,
              'insuranceNumber': trimmedPartyB,
              'contractNumber': trimmedPartyB,
              'companyName': partyBCompanyName.isEmpty
                  ? null
                  : partyBCompanyName,
              'policyHolderName': partyBPolicyHolderName.isEmpty
                  ? null
                  : partyBPolicyHolderName,
              'policyType': partyBPolicyType.isEmpty ? null : partyBPolicyType,
              if (partyBInsuredAddress != null)
                'insuredAddress': partyBInsuredAddress.trim().isEmpty
                    ? null
                    : partyBInsuredAddress.trim(),
              if (partyBStartDate != null)
                'startDate': parsedPartyBStartDate?.toIso8601String(),
              if (partyBEndDate != null)
                'endDate': parsedPartyBEndDate?.toIso8601String(),
            };

      final insuredName = policyHolderName.trim().isEmpty
          ? null
          : const OfficialPartyForm().mergeConfirmedSources(
              insurance: {'insuredFullName': policyHolderName},
            );
      final officialPartyA = draft.officialForm.partyA
          .mergeConfirmedSources(
            insurance: insuranceSnapshot,
            confirmedInsuredPhoneNumber: state.currentUser.phoneNumber,
          )
          .copyWith(
            insuredAddress: effectiveInsuredAddress ?? '',
            insuredPhoneNumber: insuredPhoneNumber,
            insuredFirstName: insuredName?.insuredFirstName,
            insuredLastName: insuredName?.insuredLastName,
            companyName: companyName.trim(),
            insuranceNumber: insuranceNumber.trim(),
            insuranceValidFrom: effectiveStartDate,
            insuranceValidTo: effectiveEndDate,
          );
      final mergedOfficialPartyB = partyBSnap == null
          ? draft.officialForm.partyB
          : draft.officialForm.partyB.mergeConfirmedSources(
              insurance: partyBSnap,
            );
      final officialPartyB = mergedOfficialPartyB.copyWith(
        insuredAddress: partyBInsuredAddress == null
            ? mergedOfficialPartyB.insuredAddress
            : partyBInsuredAddress.trim(),
        companyName: partyBCompanyName.trim(),
        insuranceNumber: trimmedPartyB,
        insuranceValidFrom: partyBStartDate == null
            ? mergedOfficialPartyB.insuranceValidFrom
            : parsedPartyBStartDate,
        insuranceValidTo: partyBEndDate == null
            ? mergedOfficialPartyB.insuranceValidTo
            : parsedPartyBEndDate,
      );
      final updated = draft.copyWith(
        insuranceProfileId: insuranceProfile.id,
        insuranceSnapshot: insuranceSnapshot,
        partyAInsuranceSnapshot: partyASnap,
        partyBTargetInsuranceSnapshot: partyBSnap,
        officialForm: draft.officialForm.copyWith(
          partyA: officialPartyA,
          partyB: officialPartyB,
        ),
        isAutoFilled: true,
        updatedAt: DateTime.now(),
      );
      return _setActiveConstat(updated);
    }
    return Future<void>.value();
  }

  void updateDamageStep() {
    final draft = state.activeConstat;
    if (draft == null) {
      return;
    }

    final photoIds = <String>[
      ...draft.photoScanIds,
      if (state.activeScan != null &&
          !draft.photoScanIds.contains(state.activeScan!.id))
        state.activeScan!.id,
    ];

    final updated = draft.copyWith(
      photoScanIds: photoIds,
      supportingDocumentScanIds: _mergeUnique(
        draft.supportingDocumentScanIds,
        photoIds,
      ),
      notes: _composeDamageNote(draft.notes, ''),
      updatedAt: DateTime.now(),
    );

    _setActiveConstat(updated);
  }

  Future<void> _evidenceCaptureTail = Future<void>.value();

  Future<DocumentScan> recordDamagePhotoEvidence({
    required String label,
    required String source,
    required String localFilePath,
    required String? annotatedImageUrl,
    required bool damageDetected,
    required Map<String, dynamic> extractedData,
    required String scanNote,
    required String evidenceNote,
    double? confidenceScore,
    String? scanId,
    String? expectedOwnerUid,
    String? expectedConstatId,
    bool publishOriginal = false,
  }) async {
    final captureUid = state.currentUser.id;
    final captureConstatId = state.activeConstat?.id;
    final captureCorrectionId = activeCorrectionRequestId;
    final previousCapture = _evidenceCaptureTail;
    final completion = Completer<void>();
    _evidenceCaptureTail = completion.future;
    await previousCapture;
    try {
      final draft = state.activeConstat;
      final uid = state.currentUser.id;
      if (draft == null ||
          draft.status != ConstatStatus.draft ||
          uid != captureUid ||
          draft.id != captureConstatId ||
          draft.userId != uid ||
          uid.isEmpty ||
          (state.correctionSessionConstat != null &&
              (captureCorrectionId == null ||
                  activeCorrectionRequestId != captureCorrectionId ||
                  !_hasCanonicalStatus(
                    state.correctionSessionConstat!,
                    CanonicalBusinessStatus.correctionRequestedByPartyB,
                  ))) ||
          (expectedOwnerUid != null && expectedOwnerUid != uid) ||
          (expectedConstatId != null && expectedConstatId != draft.id)) {
        throw StateError('Photo capture session changed');
      }
      final id = scanId ?? _id('damage_photo');
      final generation = _hydrationGen.current;
      bool current() =>
          state.currentUser.id == uid &&
          state.activeConstat?.id == draft.id &&
          state.activeConstat?.status == ConstatStatus.draft &&
          activeCorrectionRequestId == captureCorrectionId &&
          (captureCorrectionId != null ||
              state.correctionSessionConstat == null) &&
          _hydrationGen.current == generation;
      final previous = state.scans
          .where((item) => item.id == id && item.userId == uid)
          .firstOrNull;
      if (scanId != null &&
          (previous == null || !draft.photoScanIds.contains(id))) {
        throw StateError('Photo no longer belongs to this draft');
      }
      if (LocalBackendConfig.enabled &&
          previous?.evidence != null &&
          previous?.localFilePath != localFilePath) {
        throw StateError(
          'Une preuve publiee est immutable. Ajoutez une nouvelle photo avec un nouvel identifiant.',
        );
      }
      final drafts = ref.read(localDraftServiceProvider);
      final cacheKey = captureCorrectionId == null
          ? uid
          : _correctionDraftKey(draft, captureCorrectionId);
      final durablePath = previous?.evidence != null
          ? localFilePath
          : await drafts.files.preserve(
              userId: cacheKey,
              constatId: draft.id,
              scanId: id,
              sourcePath: localFilePath,
            );
      if (!current()) {
        throw StateError('Photo capture session changed');
      }
      final now = DateTime.now();
      final scan = DocumentScan(
        id: id,
        userId: uid,
        scanType: DocumentScanType.vehiclePhoto,
        status: DocumentScanStatus.completed,
        source: source,
        localFilePath: durablePath,
        evidence: previous?.evidence,
        uploadStatus: previous?.uploadStatus ?? DocumentUploadStatus.local,
        extractedData: <String, dynamic>{
          'label': label,
          'damageDetected': damageDetected,
          ...extractedData,
          'annotatedImageUrl': ?annotatedImageUrl,
        },
        confidenceScore: confidenceScore,
        qualityScore: confidenceScore,
        notes: scanNote,
        processedAt: now,
        createdAt: previous?.createdAt ?? now,
        updatedAt: now,
      );

      final currentDraft = state.activeConstat!;
      final photoIds = _mergeUnique(currentDraft.photoScanIds, <String>[
        scan.id,
      ]);
      final supportingIds = _mergeUnique(
        currentDraft.supportingDocumentScanIds,
        <String>[scan.id],
      );

      final updated = currentDraft.copyWith(
        photoScanIds: photoIds,
        supportingDocumentScanIds: supportingIds,
        notes: _composeDamageNote(currentDraft.notes, evidenceNote),
        updatedAt: now,
      );

      final scans = _upsertScan(scan);
      await drafts.saveDraft(
        userId: cacheKey,
        constat: updated,
        scans: scans
            .where(
              (s) =>
                  s.userId == uid &&
                  (updated.photoScanIds.contains(s.id) ||
                      updated.supportingDocumentScanIds.contains(s.id)),
            )
            .toList(),
        clientRequestId: drafts.getDraft(cacheKey)?.constat.id == updated.id
            ? drafts.getDraft(cacheKey)?.clientRequestId
            : updated.id,
      );
      if (!current()) {
        throw StateError('Photo capture session changed');
      }
      state = state.copyWith(activeScan: scan, scans: scans);
      if (captureCorrectionId == null) {
        await _setActiveConstat(updated);
        if (LocalBackendConfig.enabled &&
            publishOriginal &&
            previous?.evidence == null) {
          if (!current()) throw StateError('Photo capture session changed');
          final uploaded = await ref
              .read(constatEvidenceServiceProvider)
              .upload(
                constatId: updated.id,
                scan: scan,
                position: photoIds.indexOf(scan.id),
              );
          if (!current()) throw StateError('Photo capture session changed');
          state = state.copyWith(
            activeScan: uploaded,
            scans: _upsertScan(uploaded),
          );
          await _persistEditableDraftLocally(state.activeConstat!);
          return uploaded;
        }
      } else {
        state = state.copyWith(activeConstat: updated);
      }
      return scan;
    } finally {
      completion.complete();
    }
  }

  Future<void> saveDamageDraft({required String evidenceNote}) async {
    final draft = state.activeConstat;
    if (draft == null) {
      return;
    }

    final updated = draft.copyWith(
      notes: _composeDamageNote(draft.notes, evidenceNote),
      updatedAt: DateTime.now(),
    );

    await _setActiveConstat(updated);
  }

  Future<void> saveReconstructionDraft({
    required String ownerUid,
    required String constatId,
    required ReconstructionScene scene,
    bool validate = false,
  }) {
    final draft = state.activeConstat;
    if (ownerUid.isEmpty ||
        ownerUid != state.currentUser.id ||
        draft == null ||
        draft.userId != ownerUid ||
        draft.id != constatId ||
        draft.status != ConstatStatus.draft) {
      throw StateError('La session du brouillon a changé.');
    }

    var form = draft.officialForm;
    final localScene = ReconstructionScene(
      elements: scene.elements,
      impactA: scene.impactA,
      validated: validate,
    );
    if (validate) {
      final error = localScene.validationError(
        withThirdParty: form.hasThirdParty,
      );
      if (error != null) throw StateError(error);
      final sketch = officialSketch(localScene);
      if (sketch.length > maxOfficialSketchPoints) {
        throw StateError(
          'La scène est trop détaillée. Retirez quelques éléments.',
        );
      }
      form = form.copyWith(
        sketch: sketch,
        partyA: form.partyA.copyWith(
          initialImpact: officialImpactPoint(localScene.impactA!),
          signature: const [],
        ),
      );
    }
    _confirmedSubmissionSnapshot = null;
    return _setActiveConstat(
      draft.copyWith(
        officialForm: form.copyWith(reconstruction: localScene),
        updatedAt: DateTime.now(),
      ),
      synchronize: validate,
    );
  }

  Future<void> saveOfficialForm(OfficialConstatForm form) {
    final draft = state.activeConstat;
    if (draft == null) {
      return Future<void>.value();
    }
    final partyA = form.partyA.mergeConfirmedSources(
      driver: draft.driverSnapshot,
      vehicle: draft.vehicleSnapshot,
      insurance: draft.partyAInsuranceSnapshot ?? draft.insuranceSnapshot,
      confirmedInsuredPhoneNumber: state.currentUser.phoneNumber,
    );
    return _setActiveConstat(
      draft.copyWith(
        officialForm: form.copyWith(partyA: partyA),
        updatedAt: DateTime.now(),
      ),
    );
  }

  void saveSignatureDraft({
    required String signerName,
    required bool confirmed,
    List<FormPoint> signature = const [],
  }) {
    final draft = state.activeConstat;
    if (draft == null) {
      return;
    }

    final confirmationNote = confirmed
        ? 'Confirmed by ${signerName.isEmpty ? state.currentUser.fullName ?? 'current user' : signerName}.'
        : 'Confirmation pending.';
    final previousNotes = draft.notes ?? 'Draft prepared for submission.';

    final updated = draft.copyWith(
      officialForm: draft.officialForm.copyWith(
        partyA: draft.officialForm.partyA.copyWith(signature: signature),
      ),
      notes: previousNotes.endsWith(confirmationNote)
          ? previousNotes
          : '$previousNotes $confirmationNote',
      updatedAt: DateTime.now(),
    );

    _confirmedSubmissionSnapshot = confirmed && signerName.trim().isNotEmpty
        ? jsonEncode(updated.toJson())
        : null;
    _setActiveConstat(updated);
  }

  /// Fetch a constat owned by [ownerUid] into isolated review state so that
  /// [getConstatById] can resolve it without adding it to normal history.
  ///
  /// Safe to call repeatedly — skips the Firestore fetch if the constat is
  /// already in state.
  ///
  /// Requires Firestore rule on users/{ownerUid}/constats/{constatId}:
  ///   allow read: if request.auth.uid == resource.data.approvalRequestedToUid;
  Future<void> loadCrossUserConstatIntoState(
    String ownerUid,
    String constatId,
  ) async {
    final uid = state.currentUser.id;
    final gen = _hydrationGen.current;
    if (uid.isEmpty || ownerUid.isEmpty || ownerUid == uid) {
      return;
    }

    if (LocalBackendConfig.enabled) {
      final raw = await ref
          .read(localBackendProvider)
          .partyView(ownerUid, constatId);
      if (!_hydrationGen.isCurrent(uid: uid, generation: gen)) {
        return;
      }
      final constat = decodeDraft(raw, ownerUid);
      if (constat.id != constatId || constat.approvalRequestedToUid != uid) {
        return;
      }
      state = state.copyWith(
        crossUserReviewConstat: constat,
        crossUserReviewOwnerUid: ownerUid,
      );
      return;
    }

    debugPrint('[CrossUser] Fetching users/$ownerUid/constats/$constatId ...');

    try {
      final doc = await ref
          .read(appSessionFirestoreProvider)
          .collection('users')
          .doc(ownerUid)
          .collection('constats')
          .doc(constatId)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 10));

      if (!_hydrationGen.isCurrent(uid: uid, generation: gen)) {
        debugPrint(
          '[CrossUser] Account switch detected, aborting cross-user load.',
        );
        return;
      }

      if (!doc.exists) {
        debugPrint(
          '[CrossUser] Constat $constatId not found under owner $ownerUid',
        );
        return;
      }

      final constat = Constat.fromJson(doc.data()!);
      if (constat.id != constatId ||
          constat.userId != ownerUid ||
          constat.approvalRequestedToUid != uid) {
        debugPrint(
          '[CrossUser] Rejected mismatched or unauthorized constat $constatId',
        );
        return;
      }
      state = state.copyWith(
        crossUserReviewConstat: constat,
        crossUserReviewOwnerUid: ownerUid,
      );
      debugPrint(
        '[CrossUser] Loaded constat $constatId (owner $ownerUid) into isolated review state',
      );
    } catch (e) {
      debugPrint('[CrossUser] Error loading constat $constatId: $e');
      rethrow;
    }
  }

  void clearCrossUserReviewState() {
    state = state.copyWith(
      crossUserReviewConstat: null,
      crossUserReviewOwnerUid: null,
    );
  }

  void cancelCorrectionSession() {
    final hadPausedDraft = state.pausedDraftConstat != null;
    state = state.copyWith(
      correctionSessionConstat: null,
      activeConstat: state.pausedDraftConstat,
      scans: hadPausedDraft ? state.pausedDraftScans : state.scans,
      pausedDraftConstat: null,
      pausedDraftScans: const [],
    );
  }

  void startCorrectionSession(Constat constat) {
    _confirmedSubmissionSnapshot = null;
    final requestId = inspectCorrectionHistory(
      constat.partyBCorrectionRequests?.map((r) => r.toJson()).toList() ??
          const [],
    ).activeRequestId;
    final cached = requestId == null
        ? null
        : ref
              .read(localDraftServiceProvider)
              .getDraft(_correctionDraftKey(constat, requestId));
    final recovered =
        cached?.constat.id == constat.id &&
            cached?.constat.userId == constat.userId
        ? cached
        : null;
    state = state.copyWith(
      correctionSessionConstat: constat,
      activeConstat: (recovered?.constat ?? constat).copyWith(
        status: ConstatStatus.draft,
        officialForm: (recovered?.constat ?? constat).officialForm.copyWith(
          partyA: (recovered?.constat ?? constat).officialForm.partyA.copyWith(
            signature: const [],
          ),
        ),
        partyBCorrectionRequests: constat.partyBCorrectionRequests,
      ),
      pausedDraftConstat: state.activeConstat,
      pausedDraftScans: state.scans,
      scans: recovered?.scans ?? state.scans,
    );
  }

  /// Refresh workflow decisions without replacing an editable local draft.
  Future<void> refreshOwnedConstatForReview(String constatId) async {
    final uid = state.currentUser.id;
    final generation = _hydrationGen.current;
    if (uid.isEmpty) {
      return;
    }
    final active = state.activeConstat;
    if (active?.id == constatId &&
        active?.userId == uid &&
        active?.status == ConstatStatus.draft) {
      return;
    }
    if (state.constats.any(
      (c) =>
          c.id == constatId &&
          c.userId == uid &&
          c.status == ConstatStatus.draft,
    )) {
      return;
    }
    return _reviewRefreshFlight.run('$uid/$generation/$constatId', () async {
      final result = await ref
          .read(constatRemotePersistenceProvider)
          .lookupConstat(ownerUid: uid, constatId: constatId)
          .timeout(const Duration(seconds: 10));
      if (!_isHydrationCurrent(uid, generation)) {
        return;
      }
      final remote = result.constat;
      if (remote == null ||
          remote.id != constatId ||
          remote.userId != uid ||
          result.state != RemoteConstatState.submitted) {
        return;
      }
      final currentActive = state.activeConstat;
      state = state.copyWith(
        constats: _upsertConstat(remote),
        activeConstat:
            currentActive?.id == constatId &&
                currentActive?.userId == uid &&
                currentActive?.status == ConstatStatus.submitted &&
                state.correctionSessionConstat?.id != constatId
            ? remote
            : currentActive,
      );
    });
  }

  String _correctionDraftKey(Constat constat, String requestId) =>
      'correction:${constat.userId}:${constat.id}:$requestId';

  Future<bool> _prepareCorrectionEvidence(
    Constat active,
    Constat session,
    String requestId,
    bool Function() current,
  ) async {
    final drafts = ref.read(localDraftServiceProvider);
    final cacheKey = _correctionDraftKey(active, requestId);
    final scans = state.scans
        .where(
          (s) =>
              s.userId == active.userId &&
              (active.photoScanIds.contains(s.id) ||
                  active.supportingDocumentScanIds.contains(s.id)),
        )
        .toList();
    for (final id in active.photoScanIds) {
      if (!current()) {
        return false;
      }
      final index = scans.indexWhere((s) => s.id == id);
      // Legacy originals stay readable as before; only locally captured photos
      // and new links require upload. Recovery retains their local paths.
      if (index == -1 || scans[index].localFilePath == null) {
        if (!session.photoScanIds.contains(id)) {
          return false;
        }
        continue;
      }
      if (scans[index].evidence?.constatId == active.id) {
        continue;
      }
      final uploaded = await ref
          .read(constatEvidenceServiceProvider)
          .upload(
            constatId: active.id,
            scan: scans[index],
            correctionRequestId: requestId,
            position: active.photoScanIds.indexOf(id),
          );
      scans[index] = uploaded;
      await drafts.saveDraft(
        userId: cacheKey,
        constat: active,
        scans: scans,
        clientRequestId: requestId,
        syncStatus: LocalDraftSyncStatus.uploading,
      );
      if (!current()) {
        return false;
      }
      state = state.copyWith(scans: _upsertScan(uploaded));
    }
    if (current()) {
      final snapshots = <String, Map<String, dynamic>>{
        for (final scan
            in active.photoScansSnapshot ?? <Map<String, dynamic>>[])
          if (scan['id'] is String) scan['id'] as String: scan,
        for (final scan in scans)
          if (scan.evidence?.constatId == active.id)
            scan.id: scan.copyWith(localFilePath: null).toJson(),
      };
      state = state.copyWith(
        activeConstat: state.activeConstat!.copyWith(
          photoScansSnapshot: active.photoScanIds
              .where(snapshots.containsKey)
              .map((id) => snapshots[id]!)
              .toList(),
        ),
      );
    }
    return current();
  }

  Future<ConstatSubmitResult> submitCorrectionSession() async {
    final active = state.activeConstat;
    final session = state.correctionSessionConstat;
    final currentUid = state.currentUser.id.trim();
    if (active == null || session == null || active.id != session.id) {
      return ConstatSubmitResult.invalidDraft;
    }
    if (currentUid.isEmpty ||
        active.userId != currentUid ||
        session.userId != currentUid ||
        session.status != ConstatStatus.submitted ||
        !_hasCanonicalStatus(
          session,
          CanonicalBusinessStatus.correctionRequestedByPartyB,
        ) ||
        activeCorrectionRequestId == null) {
      return ConstatSubmitResult.invalidDraft;
    }

    final requestId = activeCorrectionRequestId!;
    final generation = _hydrationGen.current;
    bool current() =>
        state.currentUser.id == currentUid &&
        _hydrationGen.current == generation &&
        state.activeConstat?.id == active.id &&
        activeCorrectionRequestId == requestId;
    return _submissionFlight.run(
      '$currentUid/${active.id}/$requestId/correction',
      () async {
        try {
          final remote = ref.read(constatRemotePersistenceProvider);

          if (LocalBackendConfig.enabled) {
            final approvedPayload = jsonEncode(draftPayload(active));
            final approvedPhotos = jsonEncode(active.photoScanIds);
            if (!_canSubmitConfirmedDraft(active)) {
              return ConstatSubmitResult.signatureRequired;
            }
            if (!await _prepareCorrectionEvidence(
              active,
              session,
              requestId,
              current,
            )) {
              return ConstatSubmitResult.uploadFailed;
            }
            if (!current()) {
              return ConstatSubmitResult.sessionChanged;
            }
            if (jsonEncode(draftPayload(state.activeConstat!)) !=
                    approvedPayload ||
                jsonEncode(state.activeConstat!.photoScanIds) !=
                    approvedPhotos) {
              return ConstatSubmitResult.signatureRequired;
            }
            await ref
                .read(localBackendProvider)
                .prepareCorrection(state.activeConstat!, requestId);
            _confirmedSubmissionSnapshot = jsonEncode(
              state.activeConstat!.toJson(),
            );
            return ConstatSubmitResult.success;
          }

          // Targeted update of Party A / shared fields, avoiding Party B metadata
          final patches = <String, dynamic>{
            'accidentDateTime': active.accidentDateTime?.toIso8601String(),
            'accidentLocation': active.accidentLocation,
            'accidentLatitude': active.accidentLatitude,
            'accidentLongitude': active.accidentLongitude,
            'accidentDescription': active.accidentDescription,
            'notes': active.notes,
            'driverProfileId': active.driverProfileId,
            'vehicleProfileId': active.vehicleProfileId,
            'insuranceProfileId': active.insuranceProfileId,
            'driverSnapshot': active.driverSnapshot,
            'vehicleSnapshot': active.vehicleSnapshot,
            'insuranceSnapshot': active.insuranceSnapshot,
            'photoScanIds': active.photoScanIds,
            'supportingDocumentScanIds': active.supportingDocumentScanIds,
            'updatedAt': DateTime.now().toIso8601String(),
            'partyAInsuranceSnapshot': active.partyAInsuranceSnapshot,
            'partyBTargetInsuranceSnapshot':
                active.partyBTargetInsuranceSnapshot,
          };

          await remote.patchConstatFields(
            ownerUid: active.userId,
            constatId: active.id,
            patches: patches,
          );

          if (!current()) {
            return ConstatSubmitResult.sessionChanged;
          }
          try {
            if (!await _prepareCorrectionEvidence(
              active,
              session,
              requestId,
              current,
            )) {
              return ConstatSubmitResult.uploadFailed;
            }
          } catch (_) {
            return ConstatSubmitResult.uploadFailed;
          }

          return ConstatSubmitResult.success;
        } catch (e) {
          debugPrint('submitCorrectionSession failed: $e');
          return ConstatSubmitResult.remoteSaveFailed;
        }
      },
    );
  }

  String? get activeCorrectionRequestId {
    final requests = state.correctionSessionConstat?.partyBCorrectionRequests;
    return inspectCorrectionHistory(
      requests?.map((request) => request.toJson()).toList() ?? const [],
    ).activeRequestId;
  }

  CorrectionHistoryInspection get correctionHistoryInspection {
    final requests = state.correctionSessionConstat?.partyBCorrectionRequests;
    return inspectCorrectionHistory(
      requests?.map((request) => request.toJson()).toList() ?? const [],
    );
  }

  Future<CorrectionSessionCompletion> completeCorrectionSession(
    String expectedRequestId,
  ) async {
    if (expectedRequestId.isEmpty ||
        activeCorrectionRequestId != expectedRequestId) {
      return const CorrectionSessionCompletion(
        submitResult: ConstatSubmitResult.invalidDraft,
        reconfirmed: false,
      );
    }

    final submitResult = await submitCorrectionSession();
    if (submitResult != ConstatSubmitResult.success) {
      return CorrectionSessionCompletion(
        submitResult: submitResult,
        reconfirmed: false,
      );
    }

    final reconfirmed = await reconfirmAfterPartyBCorrection(expectedRequestId);
    return CorrectionSessionCompletion(
      submitResult: submitResult,
      reconfirmed: reconfirmed,
    );
  }

  Future<bool> reconfirmAfterPartyBCorrection(String expectedRequestId) async {
    final session = state.correctionSessionConstat;
    final active = state.activeConstat;
    final currentUid = state.currentUser.id.trim();
    if (session == null ||
        active == null ||
        active.id != session.id ||
        currentUid.isEmpty ||
        session.userId != currentUid ||
        session.status != ConstatStatus.submitted ||
        !_hasCanonicalStatus(
          session,
          CanonicalBusinessStatus.correctionRequestedByPartyB,
        ) ||
        activeCorrectionRequestId != expectedRequestId) {
      return false;
    }

    final constatId = session.id;
    final generation = _hydrationGen.current;
    return _partyBFlight.run('${constatId}_reconfirm', () async {
      try {
        final requests = session.partyBCorrectionRequests;
        final historyInspection = correctionHistoryInspection;
        if (requests == null ||
            requests.isEmpty ||
            !historyInspection.isConsistent ||
            historyInspection.activeRequestId != expectedRequestId ||
            requests.last.id != expectedRequestId) {
          return false;
        }

        if (LocalBackendConfig.enabled) {
          if (!_canSubmitConfirmedDraft(active)) {
            return false;
          }
          await ref
              .read(localBackendProvider)
              .prepareCorrection(active, expectedRequestId);
        }
        final now = DateTime.now();
        final remote = ref.read(constatRemotePersistenceProvider);
        await remote.resolveActiveCorrectionRequest(
          ownerUid: session.userId,
          constatId: session.id,
          actorUid: currentUid,
          requestId: expectedRequestId,
          expectedState: CanonicalBusinessStatus.correctionRequestedByPartyB,
          targetState: CanonicalBusinessStatus.waitingPartyB,
          additionalPatches: {
            'approvalStatus': 'pending',
            'approvalRequestedAt': now.toIso8601String(),
            'partyAReconfirmedAt': now.toIso8601String(),
            'updatedAt': now.toIso8601String(),
            'partyBRejectionReason': null,
            'partyBRejectedAt': null,
            'partyBRejectedByUid': null,
            'partyBConfirmedAt': null,
            'partyBConfirmedByUid': null,
            'correctionReason': null,
          },
        );

        if (state.currentUser.id != currentUid ||
            _hydrationGen.current != generation ||
            activeCorrectionRequestId != expectedRequestId) {
          return false;
        }
        // Remove only this correction's cache, after server confirmation.
        // The ordinary paused draft has a different key and directory.
        try {
          final drafts = ref.read(localDraftServiceProvider);
          final cacheKey = _correctionDraftKey(session, expectedRequestId);
          if (drafts.hasDraft(cacheKey)) {
            await drafts.clearDraft(cacheKey);
          }
        } catch (_) {
          // A cleanup failure retains confirmed bytes for a later retry.
        }
        if (state.currentUser.id != currentUid ||
            _hydrationGen.current != generation ||
            activeCorrectionRequestId != expectedRequestId) {
          return false;
        }

        final resolvedRequests = <PartyBCorrectionRequest>[
          ...requests.take(requests.length - 1),
          requests.last.copyWith(resolvedAt: now, resolvedByUid: currentUid),
        ];
        final canonical = LocalBackendConfig.enabled
            ? decodeDraft(
                (ref
                            .read(localBackendProvider)
                            .journal('/constats/${active.id}')!['resource']
                        as Map)['constat']
                    as Json,
                currentUid,
              )
            : active;
        final reconfirmedConstat = canonical.copyWith(
          status: ConstatStatus.submitted,
          approvalStatus: 'pending',
          approvalRequestedAt: now,
          partyAReconfirmedAt: now,
          updatedAt: now,
          partyBRejectionReason: null,
          partyBRejectedAt: null,
          partyBRejectedByUid: null,
          partyBConfirmedAt: null,
          partyBConfirmedByUid: null,
          correctionReason: null,
          partyBCorrectionRequests: resolvedRequests,
        );
        final hadPausedDraft = state.pausedDraftConstat != null;
        state = state.copyWith(
          constats: _upsertConstat(reconfirmedConstat),
          correctionSessionConstat: null,
          activeConstat: state.pausedDraftConstat,
          scans: hadPausedDraft ? state.pausedDraftScans : state.scans,
          pausedDraftConstat: null,
          pausedDraftScans: const [],
        );

        await _createReconfirmNotification(
          constatId: constatId,
          targetUid: session.approvalRequestedToUid ?? '',
          ownerUid: session.userId,
        );

        return true;
      } catch (e) {
        return false;
      }
    });
  }

  Future<bool> confirmByPartyB(String constatId) async {
    final currentUserId = state.currentUser.id;
    return _partyBFlight.run('${constatId}_respond', () async {
      try {
        final constat = state.crossUserReviewConstat;
        if (constat == null || constat.id != constatId) {
          return false;
        }
        if (constat.approvalRequestedToUid != currentUserId) {
          return false;
        }

        if (!isPartyBInfoComplete(constat)) {
          return false;
        }

        final remote = ref.read(constatRemotePersistenceProvider);
        await remote.executePartyBTransition(
          ownerUid: constat.userId,
          constatId: constatId,
          actorUid: currentUserId,
          expectedState: CanonicalBusinessStatus.waitingPartyB,
          targetState: CanonicalBusinessStatus.waitingAdmin,
          patches: {
            'approvalStatus': 'accepted',
            'approvalResponse': 'accepted',
            'approvalRespondedAt': DateTime.now().toIso8601String(),
            'updatedAt': DateTime.now().toIso8601String(),
            'partyBConfirmedAt': DateTime.now().toIso8601String(),
            'partyBConfirmedByUid': currentUserId,
          },
        );

        await _createResponseNotification(
          constatId: constatId,
          ownerUid: constat.userId,
          accepted: true,
        );

        return true;
      } catch (e) {
        return false;
      }
    });
  }

  Future<bool> rejectByPartyB(String constatId, String reason) async {
    final currentUserId = state.currentUser.id;
    return _partyBFlight.run('${constatId}_respond', () async {
      try {
        final constat = state.crossUserReviewConstat;
        if (constat == null ||
            constat.id != constatId ||
            reason.trim().isEmpty) {
          return false;
        }
        if (constat.approvalRequestedToUid != currentUserId) {
          return false;
        }

        final remote = ref.read(constatRemotePersistenceProvider);
        await remote.executePartyBTransition(
          ownerUid: constat.userId,
          constatId: constatId,
          actorUid: currentUserId,
          expectedState: CanonicalBusinessStatus.waitingPartyB,
          targetState: CanonicalBusinessStatus.rejectedByPartyB,
          patches: {
            'approvalStatus': 'rejected',
            'approvalResponse': 'rejected',
            'approvalRespondedAt': DateTime.now().toIso8601String(),
            'updatedAt': DateTime.now().toIso8601String(),
            'partyBRejectedAt': DateTime.now().toIso8601String(),
            'partyBRejectedByUid': currentUserId,
            'partyBRejectionReason': reason.trim(),
          },
        );

        await _createResponseNotification(
          constatId: constatId,
          ownerUid: constat.userId,
          accepted: false,
        );

        return true;
      } catch (e) {
        return false;
      }
    });
  }

  Future<bool> requestCorrectionByPartyB(
    String constatId,
    String reason,
  ) async {
    final currentUserId = state.currentUser.id;
    return _partyBFlight.run('${constatId}_correction', () async {
      try {
        final constat = state.crossUserReviewConstat;
        if (constat == null ||
            constat.id != constatId ||
            reason.trim().isEmpty) {
          return false;
        }
        if (constat.approvalRequestedToUid != currentUserId) {
          return false;
        }

        final newRequest = {
          'id': DateTime.now().millisecondsSinceEpoch.toString(),
          'requestedAt': DateTime.now().toIso8601String(),
          'requestedByUid': currentUserId,
          'reason': reason.trim(),
        };

        final remote = ref.read(constatRemotePersistenceProvider);
        await remote.executePartyBTransition(
          ownerUid: constat.userId,
          constatId: constatId,
          actorUid: currentUserId,
          expectedState: CanonicalBusinessStatus.waitingPartyB,
          targetState: CanonicalBusinessStatus.correctionRequestedByPartyB,
          patches: {
            'approvalStatus':
                LegacyToCanonicalMapper.partyBCorrectionWriteValue,
            'correctionReason': reason.trim(),
            'updatedAt': DateTime.now().toIso8601String(),
          },
          newCorrectionRequest: newRequest,
        );

        await _createCorrectionNotification(
          constatId: constatId,
          ownerUid: constat.userId,
        );

        return true;
      } catch (e) {
        return false;
      }
    });
  }

  Future<void> _createCorrectionNotification({
    required String constatId,
    required String ownerUid,
  }) async {
    if (LocalBackendConfig.enabled) {
      return;
    } // Fastify persists the notification in its transaction.
    if (ownerUid.isEmpty || constatId.isEmpty) {
      return;
    }
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(ownerUid)
          .collection('notifications')
          .doc('notif_correction_$constatId')
          .set({
            'id': 'notif_correction_$constatId',
            'userId': ownerUid,
            'type': 'constat_response',
            'title': 'Correction Requested',
            'body': 'The other party has requested corrections to the constat.',
            'constatId': constatId,
            'ownerUid': ownerUid,
            'read': false,
            'createdAt': DateTime.now().toIso8601String(),
          }, SetOptions(merge: true));
    } catch (e) {
      // Notification delivery is best-effort.
    }
  }

  Future<void> _createReconfirmNotification({
    required String constatId,
    required String targetUid,
    required String ownerUid,
  }) async {
    if (LocalBackendConfig.enabled) {
      return;
    } // Fastify persists the notification in its transaction.
    if (targetUid.isEmpty || constatId.isEmpty) {
      return;
    }
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(targetUid)
          .collection('notifications')
          .doc('notif_reconfirm_$constatId')
          .set({
            'id': 'notif_reconfirm_$constatId',
            'userId': targetUid,
            'type': 'constat_request',
            'title': 'Constat Corrected',
            'body': 'The constat has been corrected. Please review it again.',
            'constatId': constatId,
            'ownerUid': ownerUid,
            'read': false,
            'createdAt': DateTime.now().toIso8601String(),
          }, SetOptions(merge: true));
    } catch (e) {
      // Notification delivery is best-effort.
    }
  }

  /// Write an accept/reject response notification to Party A's notifications
  /// subcollection so they know User B has responded.
  ///
  /// Path: users/{ownerUid}/notifications/notif_response_{constatId}
  ///
  /// Uses a deterministic document ID so retries are idempotent (first write =
  /// Firestore `create`; subsequent attempts = `update`, denied — safe to
  /// ignore via the permission-denied catch below).
  ///
  /// Requires: match /users/{userId}/notifications/{notifId} {
  ///             allow create: if request.auth != null;  ← already in rules
  ///           }
  Future<void> _createResponseNotification({
    required String constatId,
    required String ownerUid,
    required bool accepted,
  }) async {
    if (LocalBackendConfig.enabled) {
      return;
    } // Fastify persists the notification in its transaction.
    if (ownerUid.isEmpty || constatId.isEmpty) {
      debugPrint('[NotifResponse] Skipping — ownerUid or constatId is empty');
      return;
    }

    final notificationId = 'notif_response_$constatId';
    final title = accepted ? 'Constat accepted' : 'Constat rejected';
    final body = accepted
        ? 'The other party has accepted your constat.'
        : 'The other party has rejected your constat.';

    debugPrint(
      '[NotifResponse] Writing users/$ownerUid/notifications/$notificationId '
      '(constatId=$constatId accepted=$accepted)',
    );

    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(ownerUid)
          .collection('notifications')
          .doc(notificationId)
          .set({
            'id': notificationId,
            'userId': ownerUid,
            'type': 'constat_response',
            'title': title,
            'body': body,
            'constatId': constatId,
            'ownerUid': ownerUid,
            'read': false,
            'createdAt': DateTime.now().toIso8601String(),
          }, SetOptions(merge: true));

      debugPrint(
        '[NotifResponse] SUCCESS — $notificationId written for owner $ownerUid '
        '(constat=$constatId accepted=$accepted)',
      );
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') {
        debugPrint(
          '[NotifResponse] PERMISSION_DENIED — $notificationId for $ownerUid. '
          'Check Firestore rules: allow create, update must be set for '
          'users/{userId}/notifications/{notifId}.',
        );
      } else {
        debugPrint(
          '[NotifResponse] ERROR — FirebaseException: ${e.code} ${e.message}',
        );
      }
    } catch (e) {
      debugPrint('[NotifResponse] ERROR — $e');
    }
  }

  /// Check if Party B information is complete
  bool isPartyBInfoComplete(Constat constat) {
    if (constat.partyBDriverSnapshot == null ||
        constat.partyBVehicleSnapshot == null ||
        constat.partyBInsuranceSnapshot == null) {
      return false;
    }

    // Check driver info
    final driverFullName = constat.partyBDriverSnapshot?['fullName'] as String?;
    final driverLicenseNumber =
        constat.partyBDriverSnapshot?['licenseNumber'] as String?;
    if (driverFullName == null ||
        driverFullName.isEmpty ||
        driverLicenseNumber == null ||
        driverLicenseNumber.isEmpty) {
      return false;
    }

    // Check vehicle info
    final vehiclePlateNumber =
        constat.partyBVehicleSnapshot?['plateNumber'] as String?;
    final vehicleBrand = constat.partyBVehicleSnapshot?['brand'] as String?;
    if (vehiclePlateNumber == null ||
        vehiclePlateNumber.isEmpty ||
        vehicleBrand == null ||
        vehicleBrand.isEmpty) {
      return false;
    }

    // Check insurance info
    final insuranceNumber =
        constat.partyBInsuranceSnapshot?['insuranceNumber'] as String?;
    final companyName =
        constat.partyBInsuranceSnapshot?['companyName'] as String?;
    if (insuranceNumber == null ||
        insuranceNumber.isEmpty ||
        companyName == null ||
        companyName.isEmpty) {
      return false;
    }

    return true;
  }

  /// Save Party B driver information
  Future<bool> savePartyBDriverInfo({
    required String constatId,
    required String fullName,
    required String licenseNumber,
    required String nationalId,
    required String phoneNumber,
    List<FormPoint> signature = const [],
    OfficialPartyForm? officialParty,
  }) async {
    final uid = state.currentUser.id;
    return _partyBFlight.run('$uid::$constatId', () async {
      try {
        final constat = _editablePartyBReview(constatId, uid);
        if (constat == null) {
          return false;
        }

        final driverSnapshot = <String, dynamic>{
          'fullName': fullName,
          'licenseNumber': licenseNumber,
          'nationalId': nationalId.isEmpty ? null : nationalId,
          'phoneNumber': phoneNumber,
          'signature': signature.map((point) => point.toJson()).toList(),
          if (officialParty != null) 'officialParty': officialParty.toJson(),
        };

        final now = DateTime.now();
        final remote = ref.read(constatRemotePersistenceProvider);
        await remote.patchConstatFields(
          ownerUid: constat.userId,
          constatId: constatId,
          patches: {
            'partyBDriverSnapshot': driverSnapshot,
            'updatedAt': now.toIso8601String(),
          },
        );
        state = state.copyWith(
          crossUserReviewConstat: constat.copyWith(
            partyBDriverSnapshot: driverSnapshot,
            officialForm: officialParty == null
                ? constat.officialForm
                : constat.officialForm.copyWith(partyB: officialParty),
            updatedAt: now,
          ),
        );
        return true;
      } catch (e) {
        return false;
      }
    });
  }

  /// Save Party B vehicle information
  Future<bool> savePartyBVehicleInfo({
    required String constatId,
    required String brand,
    required String model,
    required String plateNumber,
    required String vin,
  }) async {
    final uid = state.currentUser.id;
    return _partyBFlight.run('$uid::$constatId', () async {
      try {
        final constat = _editablePartyBReview(constatId, uid);
        if (constat == null) {
          return false;
        }

        final vehicleSnapshot = <String, dynamic>{
          'brand': brand,
          'model': model,
          'plateNumber': plateNumber,
          'vin': vin,
        };

        final now = DateTime.now();
        final remote = ref.read(constatRemotePersistenceProvider);
        await remote.patchConstatFields(
          ownerUid: constat.userId,
          constatId: constatId,
          patches: {
            'partyBVehicleSnapshot': vehicleSnapshot,
            'updatedAt': now.toIso8601String(),
          },
        );
        state = state.copyWith(
          crossUserReviewConstat: constat.copyWith(
            partyBVehicleSnapshot: vehicleSnapshot,
            updatedAt: now,
          ),
        );
        return true;
      } catch (e) {
        return false;
      }
    });
  }

  /// Save Party B insurance information and mark completion
  Future<bool> savePartyBInsuranceInfo({
    required String constatId,
    required String companyName,
    required String insuranceNumber,
    required String policyHolderName,
    required String policyType,
  }) async {
    final uid = state.currentUser.id;
    return _partyBFlight.run('$uid::$constatId', () async {
      try {
        final constat = _editablePartyBReview(constatId, uid);
        if (constat == null) {
          return false;
        }

        final insuranceSnapshot = <String, dynamic>{
          'companyName': companyName,
          'insuranceNumber': insuranceNumber,
          'policyHolderName': policyHolderName,
          'policyType': policyType,
        };

        final now = DateTime.now();
        final remote = ref.read(constatRemotePersistenceProvider);
        await remote.patchConstatFields(
          ownerUid: constat.userId,
          constatId: constatId,
          patches: {
            'partyBInsuranceSnapshot': insuranceSnapshot,
            'partyBCompletedAt': now.toIso8601String(),
            'partyBCompletedByUid': uid,
            'updatedAt': now.toIso8601String(),
          },
        );
        state = state.copyWith(
          crossUserReviewConstat: constat.copyWith(
            partyBInsuranceSnapshot: insuranceSnapshot,
            partyBCompletedAt: now,
            partyBCompletedByUid: uid,
            updatedAt: now,
          ),
        );
        return true;
      } catch (e) {
        return false;
      }
    });
  }

  Future<void> _setActiveConstat(Constat constat, {bool synchronize = true}) {
    if (LocalBackendConfig.enabled) {
      if (state.correctionSessionConstat?.id == constat.id &&
          activeCorrectionRequestId != null) {
        state = state.copyWith(activeConstat: constat);
        return ref
            .read(localDraftServiceProvider)
            .saveDraft(
              userId: _correctionDraftKey(constat, activeCorrectionRequestId!),
              constat: constat,
              scans: state.scans,
            );
      }
      if (synchronize) return _saveLocalBackendDraft(constat);
    }
    state = state.copyWith(
      activeConstat: constat,
      constats: _upsertConstat(constat),
    );

    final localSave = _persistEditableDraftLocally(constat);
    if (synchronize) _queueConstatFirestoreSave(constat);
    return localSave;
  }

  void _queueConstatFirestoreSave(Constat constat) {
    _remoteDraftPersistenceTail = _remoteDraftPersistenceTail
        .catchError((_) {})
        .then((_) => _saveConstatToFirestore(constat));
  }

  Future<void> _persistEditableDraftLocally(Constat constat) {
    if (constat.status != ConstatStatus.draft ||
        constat.userId.isEmpty ||
        constat.userId != state.currentUser.id) {
      return Future<void>.value();
    }
    final linkedIds = <String>{
      ...constat.photoScanIds,
      ...constat.supportingDocumentScanIds,
      if (constat.driverSnapshot?['driverDocumentScanId'] case final String id)
        id,
    };
    final scans = state.scans
        .where(
          (scan) =>
              scan.userId == constat.userId && linkedIds.contains(scan.id),
        )
        .toList();
    final drafts = ref.read(localDraftServiceProvider);
    final previous = drafts.getDraft(constat.userId);
    final clientRequestId = previous?.constat.id == constat.id
        ? previous?.clientRequestId
        : constat.id;
    final completion = Completer<void>();
    _draftPersistenceTail = _draftPersistenceTail.catchError((_) {}).then((
      _,
    ) async {
      try {
        await drafts.saveDraft(
          userId: constat.userId,
          constat: constat,
          scans: scans,
          clientRequestId: clientRequestId,
        );
        completion.complete();
      } catch (error, stackTrace) {
        completion.completeError(error, stackTrace);
      }
    });
    return completion.future;
  }

  List<DocumentScan> _upsertScan(DocumentScan scan) {
    final scans = [...state.scans];
    final index = scans.indexWhere((item) => item.id == scan.id);
    if (index == -1) {
      scans.insert(0, scan);
    } else {
      scans[index] = scan;
    }
    return List<DocumentScan>.unmodifiable(scans);
  }

  List<InsuranceProfile> _upsertInsuranceProfile(InsuranceProfile profile) {
    final profiles = [...state.insuranceProfiles];
    final index = profiles.indexWhere((item) => item.id == profile.id);
    if (index == -1) {
      profiles.insert(0, profile);
    } else {
      profiles[index] = profile;
    }
    return List<InsuranceProfile>.unmodifiable(profiles);
  }

  List<VehicleProfile> _upsertVehicleProfile(VehicleProfile profile) {
    final profiles = [...state.vehicleProfiles];
    final index = profiles.indexWhere((item) => item.id == profile.id);
    if (index == -1) {
      profiles.insert(0, profile);
    } else {
      profiles[index] = profile;
    }
    return List<VehicleProfile>.unmodifiable(profiles);
  }

  List<DriverProfile> _upsertDriverProfile(DriverProfile profile) {
    final profiles = [...state.driverProfiles];
    final index = profiles.indexWhere((item) => item.id == profile.id);
    if (index == -1) {
      profiles.insert(0, profile);
    } else {
      profiles[index] = profile;
    }
    return List<DriverProfile>.unmodifiable(profiles);
  }

  List<Constat> _upsertConstat(Constat constat) {
    final constats = [...state.constats];
    final index = constats.indexWhere((item) => item.id == constat.id);
    if (index == -1) {
      constats.insert(0, constat);
    } else {
      constats[index] = constat;
    }
    return List<Constat>.unmodifiable(constats);
  }

  List<String> _mergeUnique(List<String> current, Iterable<String> additions) {
    return List<String>.unmodifiable(<String>{
      ...current,
      ...additions.where((value) => value.isNotEmpty),
    });
  }

  String _composeDamageNote(String? currentNote, String evidenceNote) {
    final baseNote = _damageBaseNote(currentNote);
    final trimmedEvidence = evidenceNote.trim();

    if (trimmedEvidence.isEmpty) {
      return '$baseNote Visual evidence linked from recent scans.';
    }

    return '$baseNote Evidence note:\n$trimmedEvidence';
  }

  String _damageBaseNote(String? currentNote) {
    var note = currentNote?.trim();
    if (note == null || note.isEmpty) {
      return 'Incident drafted from mobile flow.';
    }

    final evidenceIndex = note.indexOf('Evidence note:');
    if (evidenceIndex != -1) {
      note = note.substring(0, evidenceIndex).trim();
    }

    note = note
        .replaceFirst(
          RegExp(r'\s*Visual evidence linked from recent scans\.\s*$'),
          '',
        )
        .trim();

    return note.isEmpty ? 'Incident drafted from mobile flow.' : note;
  }

  InsuranceProfile _buildInsuranceProfile({
    required String scanId,
    required Map<String, dynamic> extractedData,
    required DateTime now,
  }) {
    final existing = state.mainInsuranceProfile;

    return (existing ??
            InsuranceProfile(
              id: _id('insurance'),
              userId: state.currentUser.id,
              insuranceNumber:
                  extractedData['insuranceNumber'] as String? ?? '',
              companyName: extractedData['insuranceCompany'] as String? ?? '',
              isPrimary: true,
              verificationStatus: ProfileVerificationStatus.extracted,
              createdAt: now,
              updatedAt: now,
            ))
        .copyWith(
          insuranceNumber: extractedData['insuranceNumber'] as String?,
          companyName: extractedData['insuranceCompany'] as String?,
          policyHolderName: extractedData['ownerName'] as String?,
          policyType: extractedData['policyType'] as String?,
          documentScanId: scanId,
          isPrimary: true,
          verificationStatus: ProfileVerificationStatus.extracted,
          updatedAt: now,
        );
  }

  VehicleProfile _buildVehicleProfile({
    required String scanId,
    required String insuranceProfileId,
    required Map<String, dynamic> extractedData,
    required DateTime now,
  }) {
    final existing = state.mainVehicleProfile;

    return (existing ??
            VehicleProfile(
              id: _id('vehicle'),
              userId: state.currentUser.id,
              plateNumber: extractedData['plateNumber'] as String? ?? '',
              isPrimary: true,
              verificationStatus: ProfileVerificationStatus.extracted,
              createdAt: now,
              updatedAt: now,
            ))
        .copyWith(
          insuranceProfileId: insuranceProfileId,
          plateNumber: extractedData['plateNumber'] as String?,
          vin: extractedData['vin'] as String?,
          brand: extractedData['brand'] as String?,
          model: extractedData['model'] as String?,
          registrationDocumentScanId: scanId,
          isPrimary: true,
          verificationStatus: ProfileVerificationStatus.extracted,
          updatedAt: now,
        );
  }

  DriverProfile _buildDriverProfile({
    required String scanId,
    required Map<String, dynamic> extractedData,
    required DateTime now,
  }) {
    final existing = state.mainDriverProfile;

    return (existing ??
            DriverProfile(
              id: _id('driver'),
              userId: state.currentUser.id,
              fullName: extractedData['driverFullName'] as String? ?? '',
              isPrimary: true,
              verificationStatus: ProfileVerificationStatus.extracted,
              createdAt: now,
              updatedAt: now,
            ))
        .copyWith(
          fullName: extractedData['driverFullName'] as String?,
          licenseNumber: extractedData['driverLicenseNumber'] as String?,
          driverDocumentScanId: scanId,
          phoneNumber: extractedData['driverPhoneNumber'] as String?,
          isPrimary: true,
          verificationStatus: ProfileVerificationStatus.extracted,
          updatedAt: now,
        );
  }

  String _id(String prefix) {
    return '${prefix}_${DateTime.now().microsecondsSinceEpoch}';
  }

  Constat? getConstatById(String id) {
    final currentUid = state.currentUser.id.trim();
    final correctionSession = state.correctionSessionConstat;
    final active = state.activeConstat;
    if (correctionSession?.id == id &&
        active?.id == id &&
        currentUid.isNotEmpty &&
        correctionSession?.userId == currentUid &&
        active?.userId == currentUid) {
      return active;
    }
    if (active?.id == id &&
        currentUid.isNotEmpty &&
        active?.userId == currentUid) {
      return active;
    }

    final crossUser = state.crossUserReviewConstat;
    if (crossUser?.id == id &&
        currentUid.isNotEmpty &&
        crossUser?.userId == state.crossUserReviewOwnerUid &&
        crossUser?.userId != currentUid &&
        crossUser?.approvalRequestedToUid == currentUid) {
      return crossUser;
    }

    try {
      return state.constats.firstWhere(
        (constat) => constat.id == id && constat.userId == currentUid,
      );
    } catch (_) {
      return null;
    }
  }

  final _submissionFlight = KeyedSingleFlight<ConstatSubmitResult>();
  final _reviewRefreshFlight = KeyedSingleFlight<void>();
  final _partyBFlight = KeyedSingleFlight<bool>();
  final _hydrationGen = AuthHydrationGeneration();

  Constat? _editablePartyBReview(String constatId, String uid) {
    final authenticatedUid = uid.trim();
    final constat = state.crossUserReviewConstat;
    if (authenticatedUid.isEmpty ||
        constat == null ||
        constat.id != constatId ||
        constat.userId == authenticatedUid ||
        constat.approvalRequestedToUid != authenticatedUid ||
        constat.status != ConstatStatus.submitted ||
        !_hasCanonicalStatus(constat, CanonicalBusinessStatus.waitingPartyB)) {
      return null;
    }
    return constat;
  }

  bool _hasCanonicalStatus(Constat constat, CanonicalBusinessStatus expected) {
    try {
      return LegacyToCanonicalMapper.mapStatus(
            legacyStatus: constat.status,
            legacyApprovalStatus: constat.approvalStatus,
            legacyAdminReviewStatus: constat.adminReviewStatus,
          ) ==
          expected;
    } on LegacyMappingException {
      return false;
    }
  }

  @visibleForTesting
  Future<void> recoverLocalDraftForTesting(String uid) {
    return _recoverLocalDraft(uid);
  }

  Future<void> _recoverLocalDraft(String uid) async {
    if (uid.trim().isEmpty || state.currentUser.id.trim() != uid) {
      return;
    }
    final gen = _hydrationGen.begin(uid);

    state = state.copyWith(
      recovery: const ConstatRecoveryState(
        status: ConstatRecoveryStatus.checking,
      ),
    );

    final drafts = ref.read(localDraftServiceProvider);
    final remote = ref.read(constatRemotePersistenceProvider);

    final local = await drafts.loadDraft(uid);
    if (local.draft == null) {
      if (_hydrationGen.isCurrent(uid: uid, generation: gen) &&
          state.currentUser.id.trim() == uid) {
        state = state.copyWith(
          recovery: const ConstatRecoveryState(
            status: ConstatRecoveryStatus.none,
          ),
        );
      }
      return;
    }

    RemoteConstatLookupResult? remoteResult;
    try {
      remoteResult = await remote
          .lookupConstat(ownerUid: uid, constatId: local.draft!.constat.id)
          .timeout(const Duration(seconds: 10));
    } on FirebaseException catch (error) {
      debugPrint(
        '[ConstatRecovery] Remote lookup failed: '
        'code=${error.code}, message=${error.message}',
      );
    } catch (error) {
      debugPrint(
        '[ConstatRecovery] Remote lookup failed: ${error.runtimeType}',
      );
    }

    final decision = decideConstatRecovery(
      local: local.draft!,
      remote: remoteResult,
    );
    debugPrint(
      '[ConstatRecovery] Verification result: '
      'localStatus=${local.draft!.syncStatus.name}, '
      'lastError=${local.draft!.lastErrorCode?.name}, '
      'linkedPhotos=${local.draft!.constat.photoScanIds.length}, '
      'recoveredScans=${local.draft!.scans.length}, '
      'remoteState=${remoteResult?.state.name}, decision=${decision.name}',
    );

    if (!_hydrationGen.isCurrent(uid: uid, generation: gen) ||
        state.currentUser.id.trim() != uid) {
      return;
    }

    final recoveryStatus = switch (decision) {
      ConstatRecoveryDecision.resumeLocal =>
        ConstatRecoveryStatus.editableDraft,
      ConstatRecoveryDecision.useRemoteDraft =>
        ConstatRecoveryStatus.editableDraft,
      ConstatRecoveryDecision.retrySubmission =>
        ConstatRecoveryStatus.failedSubmission,
      ConstatRecoveryDecision.remoteSubmitted =>
        ConstatRecoveryStatus.recoveredSubmitted,
      ConstatRecoveryDecision.cleanupRemoteSuccess =>
        ConstatRecoveryStatus.cleanupPending,
      ConstatRecoveryDecision.completeDiscard =>
        ConstatRecoveryStatus.discardPending,
      ConstatRecoveryDecision.retryDiscard =>
        ConstatRecoveryStatus.discardPending,
      ConstatRecoveryDecision.inconsistent =>
        ConstatRecoveryStatus.inconsistent,
      ConstatRecoveryDecision.remoteUnavailable =>
        ConstatRecoveryStatus.verificationUnavailable,
    };

    final recoveredDraft = decision == ConstatRecoveryDecision.useRemoteDraft
        ? remoteResult?.constat
        : local.draft?.constat;

    state = state.copyWith(
      recovery: ConstatRecoveryState(
        status: recoveryStatus,
        draft: recoveredDraft,
        scans: local.draft?.scans ?? const [],
        clientRequestId: local.draft?.clientRequestId,
        remoteSubmitted: remoteResult?.constat,
      ),
    );
  }

  // ignore: unused_element
  void _mergeRecoveredScans(List<DocumentScan> recoveredScans) {
    final Map<String, DocumentScan> merged = {};
    for (final scan in recoveredScans) {
      merged[scan.id] = scan;
    }
    for (final scan in state.scans) {
      merged[scan.id] = scan;
    }
    state = state.copyWith(scans: merged.values.toList());
  }

  bool _canSubmitConfirmedDraft(Constat draft) {
    final insuranceNumber = InsuranceSummaryMapper.contractNumber(
      draft.partyAInsuranceSnapshot ?? draft.insuranceSnapshot,
    );
    return draft.status == ConstatStatus.draft &&
        draft.userId == state.currentUser.id &&
        insuranceNumber.isNotEmpty &&
        draft.officialForm
            .validationErrors(
              accidentDateTime: draft.accidentDateTime,
              location: draft.accidentLocation,
            )
            .isEmpty &&
        _confirmedSubmissionSnapshot == jsonEncode(draft.toJson());
  }

  Future<ConstatSubmitResult> submitConstat({
    VoidCallback? onUploading,
    VoidCallback? onSubmitting,
    ValueChanged<String>? onPartyBAssociationFailure,
  }) async {
    final active = state.activeConstat;
    if (active == null || active.status != ConstatStatus.draft) {
      return ConstatSubmitResult.invalidDraft;
    }

    return _submissionFlight.run('${active.userId}/${active.id}', () async {
      await _draftPersistenceTail;
      if (LocalBackendConfig.enabled) {
        await _remoteDraftPersistenceTail;
      }
      final draft = state.activeConstat;
      if (draft == null ||
          draft.id != active.id ||
          draft.status != ConstatStatus.draft) {
        return ConstatSubmitResult.invalidDraft;
      }

      if (!_canSubmitConfirmedDraft(draft)) {
        return ConstatSubmitResult.signatureRequired;
      }

      await _draftPersistenceTail;
      if (LocalBackendConfig.enabled) {
        await _remoteDraftPersistenceTail;
      }
      if (!identical(state.activeConstat, draft) ||
          state.currentUser.id != draft.userId) {
        return ConstatSubmitResult.sessionChanged;
      }

      final drafts = ref.read(localDraftServiceProvider);
      final remote = ref.read(constatRemotePersistenceProvider);
      final service = ConstatSubmissionService(remote: remote, drafts: drafts);
      final local = drafts.getDraft(draft.userId);
      final requestId = local?.constat.id == draft.id
          ? local!.clientRequestId
          : draft.id;

      final generation = _hydrationGen.current;
      bool current() =>
          state.currentUser.id == draft.userId &&
          _hydrationGen.current == generation &&
          state.activeConstat?.id == draft.id &&
          state.activeConstat?.status == ConstatStatus.draft;
      final scans = state.scans
          .where(
            (s) =>
                draft.photoScanIds.contains(s.id) ||
                draft.supportingDocumentScanIds.contains(s.id),
          )
          .toList();

      final submittedConstat = draft.copyWith(status: ConstatStatus.submitted);

      final result = await service.submit(
        draft: draft,
        submitted: submittedConstat,
        currentScans: () => scans,
        prepare: () => _prepareConstatEvidence(
          draft,
          scans,
          current,
          requestId,
          onUploading: onUploading,
        ),
        onSubmitting: onSubmitting,
        onPartyBAssociationFailure: onPartyBAssociationFailure,
        clientRequestId: requestId,
        isSubmissionStillCurrent: current,
        onRemoteConfirmed: (confirmed) {
          if (current()) {
            final withPhotos = confirmed.copyWith(
              photoScansSnapshot: scans
                  .where((s) => draft.photoScanIds.contains(s.id))
                  .map((s) => s.copyWith(localFilePath: null).toJson())
                  .toList(),
            );
            state = state.copyWith(
              activeConstat: withPhotos,
              constats: _upsertConstat(withPhotos),
            );
          }
        },
      );

      if (state.currentUser.id == draft.userId &&
          _hydrationGen.current == generation &&
          state.recovery.draft?.id == draft.id) {
        if (result == ConstatSubmissionPersistenceResult.success ||
            result == ConstatSubmissionPersistenceResult.alreadySubmitted) {
          state = state.copyWith(recovery: const ConstatRecoveryState());
        } else if (result ==
            ConstatSubmissionPersistenceResult.localCleanupFailed) {
          await _recoverLocalDraft(draft.userId);
        }
      }

      return switch (result) {
        ConstatSubmissionPersistenceResult.success =>
          ConstatSubmitResult.success,
        ConstatSubmissionPersistenceResult.alreadySubmitted =>
          ConstatSubmitResult.success,
        ConstatSubmissionPersistenceResult.invalidOwner =>
          ConstatSubmitResult.invalidOwner,
        ConstatSubmissionPersistenceResult.localDraftSaveFailed =>
          ConstatSubmitResult.localDraftSaveFailed,
        ConstatSubmissionPersistenceResult.preparationFailed =>
          ConstatSubmitResult.uploadFailed,
        ConstatSubmissionPersistenceResult.missingLinkedScan =>
          ConstatSubmitResult.missingLinkedScan,
        ConstatSubmissionPersistenceResult.sessionChanged =>
          ConstatSubmitResult.sessionChanged,
        ConstatSubmissionPersistenceResult.remoteCheckFailed =>
          ConstatSubmitResult.remoteSaveFailed,
        ConstatSubmissionPersistenceResult.remoteSaveFailed =>
          ConstatSubmitResult.remoteSaveFailed,
        ConstatSubmissionPersistenceResult.partyBAssociationFailed =>
          ConstatSubmitResult.partyBAssociationFailed,
        ConstatSubmissionPersistenceResult.localCleanupFailed =>
          ConstatSubmitResult.successLocalCleanupPending,
      };
    });
  }

  Future<bool> _prepareConstatEvidence(
    Constat draft,
    List<DocumentScan> scans,
    bool Function() current,
    String requestId, {
    VoidCallback? onUploading,
  }) async {
    if (!current()) {
      return false;
    }
    final remote = ref.read(constatRemotePersistenceProvider);
    if (LocalBackendConfig.enabled || draft.photoScanIds.isNotEmpty) {
      // Persist the canonical scan IDs before the backend accepts evidence.
      await remote.saveConstat(draft);
    }
    if (draft.photoScanIds.isEmpty) {
      return true;
    }
    final drafts = ref.read(localDraftServiceProvider);
    final evidence = ref.read(constatEvidenceServiceProvider);
    if (scans.any(
      (scan) =>
          draft.photoScanIds.contains(scan.id) &&
          scan.evidence?.constatId != draft.id,
    )) {
      onUploading?.call();
    }
    for (final id in draft.photoScanIds) {
      if (!current()) {
        return false;
      }
      final index = scans.indexWhere(
        (s) => s.id == id && s.userId == draft.userId,
      );
      if (index == -1) {
        return false;
      }
      if (scans[index].evidence?.constatId == draft.id) {
        continue;
      }
      final uploaded = await evidence.upload(
        constatId: draft.id,
        scan: scans[index],
        position: draft.photoScanIds.indexOf(id),
      );
      scans[index] = uploaded;
      // Save each confirmed upload before another network operation; a restart
      // can reuse its stable scan ID and immutable backend object.
      await drafts.saveDraft(
        userId: draft.userId,
        constat: draft,
        scans: scans,
        syncStatus: LocalDraftSyncStatus.uploading,
        clientRequestId: requestId,
      );
      if (!current()) {
        return false;
      }
      state = state.copyWith(scans: _upsertScan(uploaded));
    }
    return current();
  }

  Future<void> retryRecoveryCheck() async {
    final status = state.recovery.status;
    if (status == ConstatRecoveryStatus.verificationUnavailable ||
        status == ConstatRecoveryStatus.inconsistent) {
      await _recoverLocalDraft(state.currentUser.id);
    }
  }

  final _recoveryMaintenanceFlight = KeyedSingleFlight<void>();

  Future<void> retryRecoveryMaintenance() {
    final draft = state.recovery.draft;
    if (draft == null) {
      return Future<void>.value();
    }
    return _recoveryMaintenanceFlight.run(
      '${draft.userId}/${draft.id}',
      _retryRecoveryMaintenance,
    );
  }

  Future<void> _retryRecoveryMaintenance() async {
    final recovery = state.recovery;
    final draft = recovery.draft;
    final uid = state.currentUser.id;
    if (draft == null ||
        uid.isEmpty ||
        draft.userId != uid ||
        (recovery.status != ConstatRecoveryStatus.cleanupPending &&
            recovery.status != ConstatRecoveryStatus.discardPending)) {
      return;
    }

    final generation = _hydrationGen.current;
    bool current() =>
        state.currentUser.id == uid &&
        _hydrationGen.current == generation &&
        identical(state.recovery, recovery);
    final service = ConstatDraftDiscardService(
      remote: ref.read(constatRemotePersistenceProvider),
      drafts: ref.read(localDraftServiceProvider),
    );
    final requestId = recovery.clientRequestId ?? draft.id;
    final result = recovery.status == ConstatRecoveryStatus.cleanupPending
        ? await service.retryCleanup(
            currentUid: uid,
            constatId: draft.id,
            isCurrent: current,
          )
        : await service.discard(
            currentUid: uid,
            draft: draft,
            scans: recovery.scans,
            clientRequestId: requestId,
            isCurrent: current,
          );
    if (!current()) {
      return;
    }
    final submitted = result.remoteSubmitted;
    if (result.result == DraftDiscardResult.success ||
        (result.result == DraftDiscardResult.cleanupFailed &&
            submitted != null)) {
      state = state.copyWith(
        constats: submitted != null
            ? _upsertConstat(submitted)
            : state.constats.where((item) => item.id != draft.id).toList(),
        activeConstat: state.activeConstat?.id == draft.id
            ? submitted
            : state.activeConstat,
        recovery: result.result == DraftDiscardResult.success
            ? const ConstatRecoveryState()
            : ConstatRecoveryState(
                status: ConstatRecoveryStatus.cleanupPending,
                draft: submitted,
                scans: recovery.scans,
                clientRequestId: requestId,
                remoteSubmitted: submitted,
              ),
      );
    }
  }

  Future<ConstatSubmitResult> retryRecoveredSubmission() async {
    final recovery = state.recovery;
    final draft = recovery.draft;
    if (draft != null && draft.userId != state.currentUser.id) {
      return ConstatSubmitResult.invalidOwner;
    }
    if (recovery.status != ConstatRecoveryStatus.failedSubmission ||
        draft == null ||
        draft.status != ConstatStatus.draft) {
      return ConstatSubmitResult.recoveryUnavailable;
    }

    final active = state.activeConstat;
    if (active != null) {
      if (active.id != draft.id || active.status != ConstatStatus.draft) {
        return ConstatSubmitResult.recoveryUnavailable;
      }
      if (jsonEncode(active.toJson()) != jsonEncode(draft.toJson())) {
        return ConstatSubmitResult.signatureRequired;
      }
    } else {
      restoreLocalDraft();
    }

    if (!_canSubmitConfirmedDraft(draft)) {
      return ConstatSubmitResult.signatureRequired;
    }

    return submitConstat();
  }

  Future<void> discardUnreadableRecovery() async {
    state = state.copyWith(
      recovery: const ConstatRecoveryState(status: ConstatRecoveryStatus.none),
    );
  }

  Future<void> dismissRecoveryNotice() async {
    state = state.copyWith(
      recovery: const ConstatRecoveryState(status: ConstatRecoveryStatus.none),
    );
  }

  Future<DraftDiscardResult> discardActiveDraft({String? expectedId}) async {
    final draft = state.activeConstat;
    if (draft == null || draft.status != ConstatStatus.draft) {
      return DraftDiscardResult.nothingToDiscard;
    }
    if (expectedId != null && draft.id != expectedId) {
      return DraftDiscardResult.remoteUnavailable;
    }
    if (LocalBackendConfig.enabled) {
      if (draft.userId != state.currentUser.id) {
        return DraftDiscardResult.invalidOwner;
      }
      final pending = _localDiscard;
      if (pending != null) return pending;
      final operation = _discardLocalBackendDraft(draft);
      _localDiscard = operation;
      try {
        return await operation;
      } finally {
        _localDiscard = null;
      }
    }

    final drafts = ref.read(localDraftServiceProvider);
    final remote = ref.read(constatRemotePersistenceProvider);
    final service = ConstatDraftDiscardService(remote: remote, drafts: drafts);

    final result = await service.discard(
      currentUid: state.currentUser.id,
      draft: draft,
      scans: state.scans
          .where(
            (s) =>
                draft.photoScanIds.contains(s.id) ||
                draft.supportingDocumentScanIds.contains(s.id),
          )
          .toList(),
      clientRequestId: draft.id,
    );

    if (result.result == DraftDiscardResult.success ||
        result.result == DraftDiscardResult.nothingToDiscard) {
      final updatedConstats = state.constats
          .where((c) => c.id != draft.id)
          .toList();
      state = state.copyWith(constats: updatedConstats, activeConstat: null);
    }

    return result.result;
  }

  Future<DraftDiscardResult> _discardLocalBackendDraft(Constat draft) async {
    final uid = draft.userId;
    final generation = _hydrationGen.current;
    final backend = ref.read(localBackendProvider);
    await _draftPersistenceTail;
    await _remoteDraftPersistenceTail;
    if (!_isHydrationCurrent(uid, generation) ||
        state.activeConstat?.id != draft.id) {
      return DraftDiscardResult.remoteUnavailable;
    }
    try {
      await backend.discardDraft(draft);
    } on LocalBackendException {
      return DraftDiscardResult.remoteUnavailable;
    }
    return _clearDiscardedDraft(draft, generation);
  }

  Future<DraftDiscardResult> _clearDiscardedDraft(
    Constat draft,
    int generation,
  ) async {
    final uid = draft.userId;
    final backend = ref.read(localBackendProvider);
    final drafts = ref.read(localDraftServiceProvider);
    final journalKey = 'sync:$uid:/constats/${draft.id}';
    try {
      if (drafts.getDraft(uid)?.constat.id == draft.id) {
        await drafts.clearDraft(uid);
      }
      await backend.store.delete(journalKey);
    } catch (_) {
      return DraftDiscardResult.cleanupFailed;
    }
    _localDiscardRevision++;
    if (_isHydrationCurrent(uid, generation)) {
      state = state.copyWith(
        constats: state.constats.where((item) => item.id != draft.id).toList(),
        activeConstat: state.activeConstat?.id == draft.id
            ? null
            : state.activeConstat,
        pausedDraftConstat: state.pausedDraftConstat?.id == draft.id
            ? null
            : state.pausedDraftConstat,
      );
      ref.read(localBackendNoticeProvider.notifier).state = null;
    }
    return DraftDiscardResult.success;
  }

  String _constatReference(DateTime dateTime) {
    final year = dateTime.year.toString().padLeft(4, '0');
    final month = dateTime.month.toString().padLeft(2, '0');
    final day = dateTime.day.toString().padLeft(2, '0');
    final suffix = dateTime.millisecond.toString().padLeft(3, '0');
    return 'CS-$year$month$day-$suffix';
  }
}

enum ConstatSubmitResult {
  signatureRequired,
  uploadFailed,
  missingLinkedScan,
  recoveryUnavailable,
  missingInsurance,
  invalidDraft,
  invalidOwner,
  sessionChanged,
  localDraftSaveFailed,
  remoteSaveFailed,
  partyBAssociationFailed,
  successSessionChanged,
  successLocalCleanupPending,
  success,
}

@immutable
class CorrectionSessionCompletion {
  const CorrectionSessionCompletion({
    required this.submitResult,
    required this.reconfirmed,
  });

  final ConstatSubmitResult submitResult;
  final bool reconfirmed;

  bool get isSuccess =>
      submitResult == ConstatSubmitResult.success && reconfirmed;
}

enum ConstatRecoveryStatus {
  checking,
  editableDraft,
  failedSubmission,
  cleanupPending,
  verificationUnavailable,
  corrupt,
  unsupportedVersion,
  inconsistent,
  discardPending,
  recoveredSubmitted,
  none,
}

class ConstatRecoveryState {
  const ConstatRecoveryState({
    this.status = ConstatRecoveryStatus.none,
    this.draft,
    this.scans = const [],
    this.clientRequestId,
    this.remoteSubmitted,
  });

  final ConstatRecoveryStatus status;
  final Constat? draft;
  final List<DocumentScan> scans;
  final String? clientRequestId;
  final Constat? remoteSubmitted;
}

enum LocalProfilesStatus { loading, ready, unavailable }

enum LocalDossiersStatus { loading, ready, unavailable }

class AppSessionState {
  const AppSessionState({
    required this.currentUser,
    this.localProfilesStatus = LocalProfilesStatus.ready,
    this.localDossiersStatus = LocalDossiersStatus.ready,
    this.insuranceProfiles = const <InsuranceProfile>[],
    this.vehicleProfiles = const <VehicleProfile>[],
    this.driverProfiles = const <DriverProfile>[],
    this.scans = const <DocumentScan>[],
    this.constats = const <Constat>[],
    this.activeScan,
    this.activeConstat,
    this.recovery = const ConstatRecoveryState(),
    this.crossUserReviewConstat,
    this.crossUserReviewOwnerUid,
    this.correctionSessionConstat,
    this.pausedDraftConstat,
    this.pausedDraftScans = const [],
  });

  final UserProfile currentUser;
  final LocalProfilesStatus localProfilesStatus;
  final LocalDossiersStatus localDossiersStatus;
  String? get displayName {
    final driver = mainDriverProfile;
    final selectedDriverName = [
      driver?.firstName,
      driver?.fullName,
    ].whereType<String>();
    for (final candidate in [currentUser.fullName, ...selectedDriverName]) {
      final value = candidate?.trim();
      if (value != null &&
          value.isNotEmpty &&
          value.toLowerCase() != 'utilisateur') {
        return value;
      }
    }
    return null;
  }

  final List<InsuranceProfile> insuranceProfiles;
  final List<VehicleProfile> vehicleProfiles;
  final List<DriverProfile> driverProfiles;
  final List<DocumentScan> scans;
  final List<Constat> constats;
  final DocumentScan? activeScan;
  final Constat? activeConstat;
  final ConstatRecoveryState recovery;
  final Constat? crossUserReviewConstat;
  final String? crossUserReviewOwnerUid;
  final Constat? correctionSessionConstat;
  final Constat? pausedDraftConstat;
  final List<DocumentScan> pausedDraftScans;

  InsuranceProfile? get mainInsuranceProfile {
    final profileId = currentUser.mainInsuranceProfileId;
    if (profileId == null) {
      return null;
    }
    return insuranceProfiles
        .where((profile) => profile.id == profileId)
        .firstOrNull;
  }

  VehicleProfile? get mainVehicleProfile {
    final profileId = currentUser.mainVehicleProfileId;
    if (profileId == null) {
      return null;
    }
    return vehicleProfiles
        .where((profile) => profile.id == profileId)
        .firstOrNull;
  }

  DriverProfile? get mainDriverProfile {
    final profileId = currentUser.mainDriverProfileId;
    if (profileId == null) {
      return null;
    }
    return driverProfiles
        .where((profile) => profile.id == profileId)
        .firstOrNull;
  }

  List<HistoryItem> get historyItems {
    final items = [
      ...scans.map(HistoryItem.fromDocumentScan),
      ...constats.map(HistoryItem.fromConstat),
    ];

    items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return List<HistoryItem>.unmodifiable(items);
  }

  static const Object unset = Object();

  AppSessionState copyWith({
    UserProfile? currentUser,
    LocalProfilesStatus? localProfilesStatus,
    LocalDossiersStatus? localDossiersStatus,
    List<InsuranceProfile>? insuranceProfiles,
    List<VehicleProfile>? vehicleProfiles,
    List<DriverProfile>? driverProfiles,
    List<DocumentScan>? scans,
    List<Constat>? constats,
    Object? activeScan = unset,
    Object? activeConstat = unset,
    ConstatRecoveryState? recovery,
    Object? crossUserReviewConstat = unset,
    Object? crossUserReviewOwnerUid = unset,
    Object? correctionSessionConstat = unset,
    Object? pausedDraftConstat = unset,
    List<DocumentScan>? pausedDraftScans,
  }) {
    return AppSessionState(
      currentUser: currentUser ?? this.currentUser,
      localProfilesStatus: localProfilesStatus ?? this.localProfilesStatus,
      localDossiersStatus: localDossiersStatus ?? this.localDossiersStatus,
      insuranceProfiles: insuranceProfiles ?? this.insuranceProfiles,
      vehicleProfiles: vehicleProfiles ?? this.vehicleProfiles,
      driverProfiles: driverProfiles ?? this.driverProfiles,
      scans: scans ?? this.scans,
      constats: constats ?? this.constats,
      activeScan: identical(activeScan, unset)
          ? this.activeScan
          : activeScan as DocumentScan?,
      activeConstat: identical(activeConstat, unset)
          ? this.activeConstat
          : activeConstat as Constat?,
      recovery: recovery ?? this.recovery,
      crossUserReviewConstat: identical(crossUserReviewConstat, unset)
          ? this.crossUserReviewConstat
          : crossUserReviewConstat as Constat?,
      crossUserReviewOwnerUid: identical(crossUserReviewOwnerUid, unset)
          ? this.crossUserReviewOwnerUid
          : crossUserReviewOwnerUid as String?,
      correctionSessionConstat: identical(correctionSessionConstat, unset)
          ? this.correctionSessionConstat
          : correctionSessionConstat as Constat?,
      pausedDraftConstat: identical(pausedDraftConstat, unset)
          ? this.pausedDraftConstat
          : pausedDraftConstat as Constat?,
      pausedDraftScans: pausedDraftScans ?? this.pausedDraftScans,
    );
  }
}
