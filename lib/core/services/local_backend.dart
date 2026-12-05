import '../network/authenticated_image_cache.dart';
import 'dart:convert';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';
import '../models/models.dart';

abstract final class LocalBackendConfig {
  static const enabled = bool.fromEnvironment('USE_LOCAL_BACKEND');
  static const aiEnabled = bool.fromEnvironment('USE_FASTIFY_AI');
  static const environment = String.fromEnvironment(
    'LOCAL_BACKEND_ENV',
    defaultValue: 'isolated-dev',
  );
  static const isE2E = environment == 'flutter-e2e';
  static const httpPort = isE2E ? 3302 : 3301;
  static const databasePort = isE2E ? 55440 : 55439;
  static const database = isE2E ? 'axiora_flutter_e2e' : 'axiora_constats_it';
  static const baseUrl = String.fromEnvironment(
    'LOCAL_BACKEND_URL',
    defaultValue: isE2E ? 'http://127.0.0.1:3302' : 'http://127.0.0.1:3301',
  );
  static const boxName = isE2E
      ? 'constat_drafts_postgres_flutter_e2e'
      : 'constat_drafts_postgres_isolated_dev';
  static void validate() {
    if (!enabled) {
      return;
    }
    if (const bool.fromEnvironment('USE_FIREBASE_EMULATORS')) {
      throw StateError('Choose one DEV backend explicitly.');
    }
    final uri = Uri.parse(baseUrl);
    if (!{'isolated-dev', 'flutter-e2e'}.contains(environment) ||
        !kDebugMode ||
        uri.scheme != 'http' ||
        !{'127.0.0.1', '10.0.2.2'}.contains(uri.host) ||
        uri.port != httpPort ||
        uri.path.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      throw StateError(
        'Local backend requires debug and the selected isolated DEV port.',
      );
    }
  }
}

typedef Json = Map<String, dynamic>;
final localAuthProvider = StateProvider<Json?>((ref) => null);
final localBackendNoticeProvider = StateProvider<String?>((ref) => null);
final localSyncConflictProvider = StateProvider<LocalSyncConflict?>(
  (ref) => null,
);
final localBackendProvider = Provider<LocalBackend>(
  (ref) => LocalBackend(
    Dio(
      BaseOptions(
        baseUrl: LocalBackendConfig.baseUrl,
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 10),
        followRedirects: false,
      ),
    ),
    Hive.box<String>(LocalBackendConfig.boxName),
  ),
);

// Safe public messages only: Dio errors contain request bodies and credentials.
class LocalBackendException implements Exception {
  const LocalBackendException(this.message, [this.status]);
  final String message;
  final int? status;
  @override
  String toString() => message;
}

class LocalBackendPartyBAssociationException extends LocalBackendException {
  const LocalBackendPartyBAssociationException([
    String message =
        'Vérifiez le numéro de contrat de la partie B dans Assurance.',
  ]) : super(message, 409);
}

class LocalSyncConflict extends LocalBackendException {
  const LocalSyncConflict({
    required this.owner,
    required this.kind,
    required this.baseline,
    required this.local,
    required this.remote,
  }) : super(
         'Conflit : saisie locale conservée. Comparez les versions avant de réessayer.',
         412,
       );
  final String owner, kind;
  final Json baseline, local, remote;
}

Json requireLocalJson(Object? value) {
  if (value is Json) return value;
  if (value is Map && value.keys.every((key) => key is String)) {
    return Map<String, dynamic>.from(value);
  }
  throw _invalidSyncFormat;
}

const _invalidSyncFormat = LocalBackendException(
  'Format de synchronisation invalide. Données locales conservées.',
);

class LocalBackend {
  LocalBackend(this.http, this.store);
  final Dio http;
  final Box<String> store;
  String? _token;
  String get aiSession =>
      _token ?? (throw const LocalBackendException('Session requise.', 401));
  String? owner;
  Future<void> _profileSaveTail = Future<void>.value();
  String key(String path) => 'sync:${owner ?? ''}:$path';
  Json? journal(String path) {
    final raw = store.get(key(path));
    if (raw == null) return null;
    try {
      return requireLocalJson(jsonDecode(raw));
    } on FormatException {
      throw const LocalBackendException(
        'Journal de synchronisation illisible.',
      );
    }
  }

  Future<void> verifyTarget() async {
    try {
      final r = await http.get<Json>('/dev/target');
      if (r.data?['mode'] != LocalBackendConfig.environment ||
          r.data?['database'] != LocalBackendConfig.database ||
          r.data?['databasePort'] != LocalBackendConfig.databasePort ||
          r.data?['httpPort'] != LocalBackendConfig.httpPort) {
        throw const LocalBackendException(
          'Cible DEV non isolée : connexion refusée.',
        );
      }
    } on DioException {
      throw const LocalBackendException('Backend DEV isolé inaccessible.');
    }
  }

  Future<Response<Json>> request(
    String method,
    String path, {
    Json? body,
    String? match,
    bool create = false,
    Future<void> Function()? beforeSend,
  }) async {
    final requestOwner = owner, requestToken = _token;
    await verifyTarget();
    if (owner != requestOwner || _token != requestToken) {
      throw const LocalBackendException('Session modifiee avant envoi.');
    }
    if (beforeSend != null) await beforeSend();
    if (owner != requestOwner || _token != requestToken) {
      throw const LocalBackendException('Session modifiee avant envoi.');
    }
    try {
      final response = await http.request<Json>(
        path,
        data: body,
        options: Options(
          method: method,
          headers: {
            if (_token != null) 'authorization': 'Bearer $_token',
            'if-match': ?match,
            if (create) 'if-none-match': '*',
          },
        ),
      );
      if (owner != requestOwner || _token != requestToken) {
        throw const LocalBackendException(
          'Session modifiee pendant la requete.',
        );
      }
      return response;
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (kDebugMode && status == 412) {
        final operation = switch (path) {
          '/profiles/primary' => 'profils principaux',
          _ when path.startsWith('/profiles/driver/') => 'profil conducteur',
          _ when path.endsWith('/recapture') => 'recapture du brouillon',
          _ when path.startsWith('/constats/') => 'constat',
          _ => 'autre ressource',
        };
        debugPrint('Synchronisation locale : HTTP 412, $method $operation');
      }
      if (method == 'POST' &&
          path.endsWith('/submit') &&
          status == 409 &&
          error.response?.data is Map &&
          error.response?.data['error'] ==
              'Party B could not be securely associated') {
        throw LocalBackendPartyBAssociationException(switch (error
            .response
            ?.data['code']) {
          'PARTY_B_CONTRACT_IS_OWNED_BY_A' =>
            'Le contrat de la partie B doit être différent de votre contrat.',
          'PARTY_B_CONTRACT_AMBIGUOUS' =>
            'Le contrat de la partie B nécessite une vérification administrative.',
          'PARTY_B_ACCOUNT_INACTIVE' =>
            'Le compte lié au contrat est indisponible. Vérifiez les informations avec la partie B.',
          'PARTY_B_CONTRACT_CONFLICT' =>
            'Le contrat de la partie B est contradictoire. Vérifiez les informations dans Assurance.',
          _ => 'Vérifiez le numéro de contrat de la partie B dans Assurance.',
        });
      }
      throw LocalBackendException(switch (status) {
        401 => 'Session locale invalide ou expirée. Reconnectez-vous.',
        412 =>
          'Conflit : modifications locales conservées. Aucun remplacement automatique.',
        404 => 'Ressource indisponible pour cette session.',
        429 => 'Trop de tentatives. Patientez avant de réessayer.',
        _ => 'Synchronisation non confirmée. Données locales conservées.',
      }, status);
    }
  }

  Future<Json> login(String email, String password) async {
    AuthenticatedImageCache.clear();
    _token = null;
    owner = null;
    final r = await request(
      'POST',
      '/auth/login',
      body: {'email': email, 'password': password},
    );
    final data = r.data!;
    _token = data['token'] as String;
    final user = Map<String, dynamic>.from(data['user'] as Map);
    owner = user['uid'] as String;
    return user; // Token remains in memory, never in Hive or logs.
  }

  Future<void> register(String email, String password) async {
    if (!LocalBackendConfig.enabled || !LocalBackendConfig.isE2E) {
      throw const LocalBackendException(
        'Inscription indisponible dans ce mode local.',
      );
    }
    LocalBackendConfig.validate();
    if (http.options.baseUrl != LocalBackendConfig.baseUrl) {
      throw const LocalBackendException(
        'Cible E2E incorrecte : inscription refusée.',
      );
    }
    try {
      final response = await request(
        'POST',
        '/auth/register',
        body: {'email': email.trim(), 'password': password},
      );
      if (response.statusCode != 202) {
        throw const LocalBackendException(
          'Demande non confirmée. Essayez de vous connecter séparément.',
        );
      }
      // An acknowledgement proves neither creation nor ownership. No session or cache write.
    } on LocalBackendException catch (error) {
      throw LocalBackendException(switch (error.status) {
        400 =>
          'Demande invalide. Vérifiez l’email et le mot de passe (12 à 128 caractères).',
        429 => 'Trop de tentatives. Patientez avant de réessayer.',
        _ =>
          'Demande non confirmée. Essayez de vous connecter séparément ou réessayez plus tard.',
      }, error.status);
    }
  }

  Future<void> logout() async {
    try {
      await request('POST', '/auth/logout');
    } finally {
      AuthenticatedImageCache.clear();
      _token = null;
      owner = null;
    }
  }

  Future<Json> read(String path, {bool remember = true}) async {
    final r = await request('GET', path);
    if (remember) {
      await rememberResponse(path, r);
    }
    return r.data!;
  }

  Future<void> rememberResponse(String path, Response<Json> r) async {
    final tag = r.headers.value('etag');
    if (tag == null || tag.startsWith('W/')) {
      throw const LocalBackendException('ETag fort manquant.');
    }
    await store.put(key(path), jsonEncode({'etag': tag, 'resource': r.data}));
  }

  Future<Json> update(String path, Json payload) async {
    final current = journal(path);
    if (current == null) {
      throw const LocalBackendException('Lecture préalable nécessaire.');
    }

    final r = await request(
      'PATCH',
      path,
      body: payload,
      match: current['etag'] as String,
    );
    await rememberResponse(path, r);
    return r.data!;
  }

  Future<Json> uploadEvidence({
    required String constatId,
    required String scanId,
    String? correctionRequestId,
    required String scanType,
    required String purpose,
    required int position,
    required String contentType,
    required String base64,
  }) async {
    final path = '/constats/$constatId';
    final baseline = correctionRequestId == null ? journal(path) : null;
    final response = await request(
      'POST',
      '/constats/$constatId/evidence',
      body: {
        'scanId': scanId,
        'correctionRequestId': ?correctionRequestId,
        'scanType': scanType,
        'purpose': purpose,
        'position': position,
        'contentType': contentType,
        'base64': base64,
      },
    );
    if (baseline != null) {
      await _refreshDraftAfterOwnWrite(
        path,
        baseline,
        uploadedScan: {
          'id': scanId,
          'scanType': scanType,
          'purpose': purpose,
          'evidence': response.data!['evidence'],
        },
      );
    }
    return response.data!;
  }

  Future<void> _refreshDraftAfterOwnWrite(
    String path,
    Json baseline, {
    List<Json>? signature,
    Json? uploadedScan,
    Json? damagePrediction,
  }) async {
    final response = await request('GET', path);
    final previous = (baseline['resource'] as Json)['constat'] as Json;
    final current = response.data!['constat'] as Json;
    Json comparable(Json raw) => {...raw}
      ..remove('version')
      ..remove('updated_at');
    if (uploadedScan != null && current['media'] is List) {
      const equal = DeepCollectionEqualityForJson();
      final oldMedia = (previous['media'] as List?) ?? const [];
      final media = current['media'] as List;
      final changed = media
          .where((s) => s is Map && s['id'] == uploadedScan['id'])
          .toList();
      final rest = media
          .where((s) => s is Map && s['id'] != uploadedScan['id'])
          .toList();
      final expectedRest = oldMedia
          .where((s) => s is Map && s['id'] != uploadedScan['id'])
          .toList();
      if (changed.length != 1 ||
          !equal.equals(rest, expectedRest) ||
          !uploadedScan.entries.every(
            (e) => equal.equals((changed.single as Map)[e.key], e.value),
          )) {
        throw const LocalBackendException(
          'Preuves modifiees pendant la sauvegarde.',
          412,
        );
      }
      if (damagePrediction != null) {
        final oldScan = oldMedia
            .whereType<Map>()
            .where((row) => row['id'] == uploadedScan['id'])
            .singleOrNull;
        final newScan = changed.single as Map;
        if (oldScan == null ||
            !equal.equals(
              Map.of(oldScan)..remove('extractedData'),
              Map.of(newScan)..remove('extractedData'),
            ) ||
            !equal.equals(
              (newScan['extractedData'] as Map?)?['prediction'],
              damagePrediction,
            )) {
          throw const LocalBackendException(
            'Analyse de la preuve non confirmée.',
            412,
          );
        }
      }
      previous['media'] = media;
    }
    final originalForm = previous['official_form'] as Json;
    final originalParty = originalForm['party_a'] as Json;
    Json expected(Object? points) => {
      ...comparable(previous),
      'official_form': {
        ...originalForm,
        'party_a': {...originalParty, 'signature': points},
      },
    };
    const equality = DeepCollectionEqualityForJson();
    final actual = comparable(current);
    final matches = signature == null
        ? equality.equals(actual, expected(const [])) ||
              equality.equals(actual, expected(originalParty['signature']))
        : equality.equals(actual, expected(signature));
    if (journal(path)?['etag'] != baseline['etag'] || !matches) {
      throw const LocalBackendException(
        'Le constat a changé pendant la sauvegarde. Brouillon conservé.',
        412,
      );
    }
    await rememberResponse(path, response);
  }

  Future<void> confirmPersistedDamage({
    required String constatId,
    required String scanId,
    required Json baseline,
    required Json prediction,
  }) => _refreshDraftAfterOwnWrite(
    '/constats/$constatId',
    baseline,
    uploadedScan: {'id': scanId},
    damagePrediction: prediction,
  );

  Future<Response<List<int>>> readEvidence({
    required String constatId,
    required String scanId,
    String? ownerUid,
  }) async {
    final token = _token;
    final requestOwner = owner;
    if (token == null || requestOwner == null) {
      throw const LocalBackendException('Session requise.', 401);
    }
    await verifyTarget();
    if (_token != token || owner != requestOwner) {
      throw const LocalBackendException('La session a changé.');
    }
    try {
      final response = await http.get<List<int>>(
        '/constats/$constatId/evidence/$scanId',
        queryParameters: {'ownerUid': ?ownerUid},
        options: Options(
          responseType: ResponseType.bytes,
          headers: {'authorization': 'Bearer $token'},
        ),
      );
      if (_token != token || owner != requestOwner) {
        throw const LocalBackendException('La session a changé.');
      }
      return response;
    } on DioException catch (error) {
      throw LocalBackendException(
        error.response?.statusCode == 404
            ? 'Preuve indisponible pour cette session.'
            : 'Lecture de la preuve non confirmée.',
        error.response?.statusCode,
      );
    }
  }

  Future<Json> createProfile(String kind, String id, Json business) async {
    profileFields(kind); // Closed kind validation before interpolation.
    final path = '/profiles/$kind/${Uri.encodeComponent(id)}';
    final r = await request(
      'PUT',
      path,
      body: profilePayload(kind, business),
      create: true,
    );
    await rememberResponse(path, r);
    return r.data!;
  }

  Future<Constat> createDraft() async {
    // No automatic retry: POST /constats has no idempotency contract yet.
    final pendingKey = key('pending-creation');
    if (store.containsKey(pendingKey)) {
      throw const LocalBackendException(
        'Création précédente non réconciliée. Consultez les brouillons avant de réessayer.',
      );
    }
    final r = await request(
      'POST',
      '/constats',
      body: {},
      beforeSend: () async {
        if (store.containsKey(pendingKey)) {
          throw const LocalBackendException(
            'Creation en cours de reconciliation.',
          );
        }
        await store.put(pendingKey, 'pending');
      },
    );
    final draft = decodeDraft(requireLocalJson(r.data?['constat']), owner!);
    await rememberResponse('/constats/${draft.id}', r);
    await store.delete(pendingKey);
    return draft;
  }

  Future<void> discardDraft(Constat draft) async {
    if (draft.userId != owner || draft.status != ConstatStatus.draft) {
      throw const LocalBackendException('Brouillon non supprimable.');
    }
    final path = '/constats/${Uri.encodeComponent(draft.id)}';
    final response = await request('DELETE', path);
    if (response.statusCode != 204) {
      throw const LocalBackendException('Suppression non confirmée.');
    }
  }

  Future<Constat> getDraft(String id, {bool remember = true}) async =>
      decodeDraft(
        requireLocalJson(
          (await read('/constats/$id', remember: remember))['constat'],
        ),
        owner!,
      );
  Future<List<Constat>> listDrafts() async {
    final result = <Constat>[];
    var offset = 0;
    while (true) {
      final page = await request('GET', '/constats?limit=100&offset=$offset');
      final rows = page.data?['constats'];
      if (rows is! List) {
        throw const LocalBackendException(
          'La liste des constats est indisponible.',
        );
      }
      for (final row in rows) {
        final summary = requireLocalJson(row);
        final receivedFrom = summary['party_b_owner_uid'];
        if (receivedFrom is String && receivedFrom.isNotEmpty) {
          result.add(decodeDraft(summary, receivedFrom));
          continue;
        }
        // Preserve a pending local baseline: a GET must never adopt a newer ETag.
        final id = summary['id'] as String;
        try {
          result.add(
            await getDraft(id, remember: journal('/constats/$id') == null),
          );
        } on LocalBackendException catch (error) {
          if (error.status != 410 && error.status != 404) rethrow;
        }
      }
      if (rows.length < 100) break;
      offset += rows.length;
    }
    return result;
  }

  Future<void> saveDraft(Constat draft) async {
    if (draft.userId != owner || draft.status != ConstatStatus.draft) {
      throw const LocalBackendException('Brouillon non modifiable.');
    }
    final path = '/constats/${draft.id}';
    final baseline = journal(path);
    if (baseline == null) {
      throw const LocalBackendException(
        'Version initiale manquante. Données locales conservées.',
      );
    }
    final old = decodeDraft(
      requireLocalJson(requireLocalJson(baseline['resource'])['constat']),
      owner!,
    );
    final unsupported = [
      'driverProfileId',
      'vehicleProfileId',
      'insuranceProfileId',
      'driverSnapshot',
      'vehicleSnapshot',
      'insuranceSnapshot',
      'partyAInsuranceSnapshot',
      'partyBDriverSnapshot',
      'partyBVehicleSnapshot',
      'partyBInsuranceSnapshot',
      'partyBTargetInsuranceSnapshot',
      'isAutoFilled',
    ];
    final proposed = draft.toJson();
    final original = old.toJson();
    if (unsupported.any(
          (key) => !const DeepCollectionEqualityForJson().equals(
            proposed[key],
            original[key],
          ),
        ) ||
        !const DeepCollectionEqualityForJson().equals(
          draft.officialForm.partyA.owner,
          old.officialForm.partyA.owner,
        ) ||
        !const DeepCollectionEqualityForJson().equals(
          draft.officialForm.partyB.owner,
          old.officialForm.partyB.owner,
        )) {
      throw const LocalBackendException(
        'Ces champs ne sont pas synchronisables en mode local. Donn?es locales conserv?es.',
      );
    }
    final delta = difference(draftPayload(draft), draftPayload(old));
    if (delta.isNotEmpty) {
      try {
        await update(path, delta);
      } on LocalBackendException catch (error) {
        if (error.status != 412) rethrow;
        try {
          final remote = await request('GET', path);
          throw LocalSyncConflict(
            owner: owner!,
            kind: 'constat',
            baseline: draftPayload(old),
            local: draftPayload(draft),
            remote: draftPayload(
              decodeDraft(requireLocalJson(remote.data?['constat']), owner!),
            ),
          );
        } on LocalSyncConflict {
          rethrow;
        } on LocalBackendException {
          // Comparison does not advance the failed baseline, even offline.
        }
        rethrow;
      }
    }
  }

  Future<Json> saveConfirmedProfile(
    String kind,
    String id,
    Json model, {
    String? scanId,
    String? ownerName,
  }) {
    final actor = owner;
    final payload = requireLocalJson(jsonDecode(jsonEncode(model)));
    final operation = _profileSaveTail.then((_) async {
      if (owner != actor) {
        throw const LocalBackendException('Session modifiée avant sauvegarde.');
      }
      try {
        return await _saveConfirmedProfile(
          kind,
          id,
          payload,
          scanId: scanId,
          ownerName: ownerName,
        );
      } on LocalBackendException catch (error) {
        if (error.status != 412 || error is LocalSyncConflict) rethrow;
        final path = '/profiles/$kind/${Uri.encodeComponent(id)}';
        final baseline = journal(path);
        if (baseline != null && owner == actor) {
          try {
            final remote = await request('GET', path);
            // Comparison only: retain the failed If-Match baseline in Hive.
            throw LocalSyncConflict(
              owner: actor!,
              kind: kind,
              baseline: requireLocalJson(
                requireLocalJson(baseline['resource'])['profile'],
              ),
              local: profilePayload(kind, payload),
              remote: requireLocalJson(remote.data?['profile']),
            );
          } on LocalSyncConflict {
            rethrow;
          } on LocalBackendException {
            // An unavailable comparison must not lose the original conflict.
          }
        }
        rethrow;
      }
    });
    _profileSaveTail = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  Future<Json> _saveConfirmedProfile(
    String kind,
    String id,
    Json model, {
    String? scanId,
    String? ownerName,
  }) async {
    final path = '/profiles/$kind/${Uri.encodeComponent(id)}';
    final business = profilePayload(kind, model)
      ..removeWhere((key, _) => key.endsWith('ScanId'));
    if (journal(path) == null) {
      try {
        await read(path);
      } on LocalBackendException catch (error) {
        if (error.status != 404) rethrow;
      }
    }
    // Selection changes isPrimary, which participates in the strong profile
    // ETag. Repair legacy journals only when every other field still matches.
    // A GET alone must never authorize overwriting another editor's changes.
    final baseline = journal(path);
    if (baseline != null) {
      final fresh = await request('GET', path);
      Json content(Object? resource) =>
          {...requireLocalJson(requireLocalJson(resource)['profile'])}
            ..remove('isPrimary');
      if (!const DeepCollectionEqualityForJson().equals(
        content(baseline['resource']),
        content(fresh.data),
      )) {
        throw LocalSyncConflict(
          owner: owner!,
          kind: kind,
          baseline: content(baseline['resource']),
          local: business,
          remote: content(fresh.data),
        );
      }
      await rememberResponse(path, fresh);
    }
    if (journal(path) == null) {
      await createProfile(kind, id, business);
    } else {
      await update(path, business);
    }
    final r = await request(
      'POST',
      '$path/confirm',
      body: {'scanId': ?scanId, 'ownerName': ?ownerName},
      match: journal(path)!['etag'] as String,
    );
    await rememberResponse(path, r);
    await read('/profiles/primary');
    await update('/profiles/primary', {kind: id});
    final selected = await request('GET', path);
    final expected = {
      ...requireLocalJson(r.data!['profile']),
      'isPrimary': true,
    };
    if (!const DeepCollectionEqualityForJson().equals(
      expected,
      selected.data?['profile'],
    )) {
      throw LocalSyncConflict(
        owner: owner!,
        kind: kind,
        baseline: expected,
        local: business,
        remote: requireLocalJson(selected.data?['profile']),
      );
    }
    await rememberResponse(path, selected);
    return selected.data!;
  }

  Future<Constat> recapture(String id, String kind) async {
    final path = '/constats/$id';
    final baseline = journal(path);
    if (baseline == null) {
      throw const LocalBackendException(
        'Lecture du constat requise avant recapture.',
      );
    }
    final r = await request(
      'POST',
      '$path/recapture',
      body: {'kind': kind},
      match: baseline['etag'] as String,
    );
    await rememberResponse(path, r);
    return decodeDraft(requireLocalJson(r.data?['constat']), owner!);
  }

  Future<void> prepareCorrection(Constat draft, String requestId) async {
    if (draft.userId != owner || draft.officialForm.partyA.signature.isEmpty) {
      throw const LocalBackendException('Nouvelle confirmation A requise.');
    }
    final baseline = journal('/constats/${draft.id}');
    if (baseline == null) {
      throw const LocalBackendException('Lecture de correction requise.');
    }
    final original = (baseline['resource'] as Map)['constat'] as Map;
    final payload = draftPayload(draft);
    (payload['official_form'] as Map).remove('party_b');
    final input = {
      'requestId': requestId,
      'baseRevision': original['current_revision'],
      'signature': draft.officialForm.partyA.signature
          .map((p) => p.toJson())
          .toList(),
      'payload': payload,
    };
    final stageKey = 'correction:$owner:${draft.id}:$requestId';
    final old = store.get(stageKey);
    final saved = old == null ? null : jsonDecode(old) as Json;
    if (saved != null && saved['sent'] == true) {
      final prior = Map<String, dynamic>.from(saved['body'] as Map)
        ..remove('idempotencyKey')
        ..remove('recapture');
      if (!const DeepCollectionEqualityForJson().equals(prior, input)) {
        throw const LocalBackendException(
          'Correction precedente a reconcilier avant modification.',
        );
      }
      return;
    }
    final recapture = <Json>[];
    final captures = (original['party_a_profiles'] as Map?) ?? {};
    for (final kind in ['driver', 'vehicle', 'insurance']) {
      final wanted = switch (kind) {
        'driver' => draft.driverSnapshot,
        'vehicle' => draft.vehicleSnapshot,
        _ => draft.insuranceSnapshot,
      };
      final previous = captures['${kind}_snapshot'] as Map?;
      if (wanted == null ||
          (previous != null &&
              wanted['id'] == previous['id'] &&
              const DeepCollectionEqualityForJson().equals(
                profilePayload(kind, wanted),
                profilePayload(kind, Map<String, dynamic>.from(previous)),
              ))) {
        continue;
      }
      if (wanted['verificationStatus'] != 'confirmed') {
        throw const LocalBackendException(
          'Confirmez les nouvelles donnees avant correction.',
        );
      }
      await saveConfirmedProfile(kind, wanted['id'] as String, wanted);
      final primary = journal('/profiles/primary')!['resource'] as Map;
      final selected = primary['primary'][kind]['profile'] as Map;
      recapture.add({
        'kind': kind,
        'id': selected['id'],
        'updatedAt': selected['updatedAt'],
      });
    }
    final operationKey = List.generate(
      32,
      (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await store.put(
      stageKey,
      jsonEncode({
        'etag': baseline['etag'],
        'body': {
          ...input,
          'recapture': recapture,
          'idempotencyKey': operationKey,
        },
        'sent': false,
      }),
    );
    await store.flush();
  }

  Future<void> sendPreparedCorrection(String id, String requestId) async {
    final stageKey = 'correction:$owner:$id:$requestId';
    final encoded = store.get(stageKey);
    if (encoded == null) {
      throw const LocalBackendException('Correction signee non preparee.');
    }
    final saved = jsonDecode(encoded) as Json;
    await store.put(stageKey, jsonEncode({...saved, 'sent': true}));
    await store.flush();
    final r = await request(
      'POST',
      '/constats/$id/correction-resubmit',
      body: Map<String, dynamic>.from(saved['body'] as Map),
      match: saved['etag'] as String,
    );
    await rememberResponse('/constats/$id', r);
    await store.put(
      stageKey,
      jsonEncode({...saved, 'sent': true, 'resolved': true}),
    );
  }

  Future<void> recordConstatSignature({
    String? ownerUid,
    required String constatId,
    required String side,
    required List<Map<String, dynamic>> points,
    required int revision,
  }) async {
    final targetOwner = ownerUid ?? owner;
    if (targetOwner == null) {
      throw const LocalBackendException('Session requise.');
    }
    final path = '/constats/$constatId';
    final baseline = side == 'A' && targetOwner == owner ? journal(path) : null;
    await request(
      'POST',
      '/constats/${Uri.encodeComponent(targetOwner)}/${Uri.encodeComponent(constatId)}/signature',
      body: {'side': side, 'points': points, 'revision': revision},
    );
    if (baseline != null) {
      await _refreshDraftAfterOwnWrite(path, baseline, signature: points);
    }
  }

  Future<Json> submitConstat({
    required String constatId,
    required String idempotencyKey,
    required int expectedVersion,
    required List<Json> signature,
  }) async {
    final response = await request(
      'POST',
      '/constats/$constatId/submit',
      body: {
        'idempotencyKey': idempotencyKey,
        'expectedVersion': expectedVersion,
        'signature': signature,
      },
    );
    return response.data!;
  }

  Future<String> issuePartyBInvitation(String constatId) async {
    final response = await request(
      'POST',
      '/constats/${Uri.encodeComponent(constatId)}/party-b-invitation',
    );
    final invitation = response.data?['invitation'];
    if (invitation is! String) throw _invalidSyncFormat;
    return invitation;
  }

  Future<void> revokePartyBInvitation(String constatId) async {
    await request(
      'DELETE',
      '/constats/${Uri.encodeComponent(constatId)}/party-b-invitation',
    );
  }

  Future<void> claimPartyBInvitation(String invitation) async {
    await request(
      'POST',
      '/constat-invitations/claim',
      body: {'invitation': invitation},
    );
  }

  final Map<String, Future<Json>> _responseFlights = {};
  final Map<String, String> _responseFlightPayloads = {};

  String _partyJournal(String ownerUid, String constatId) =>
      'party-review:$owner:$ownerUid:$constatId';

  Future<Json> partyView(String ownerUid, String constatId) async {
    final actor = owner;
    final raw = (await request(
      'GET',
      '/constats/${Uri.encodeComponent(ownerUid)}/${Uri.encodeComponent(constatId)}/party-view',
    )).data!;
    if (owner != actor) {
      throw const LocalBackendException('Session modifiee.');
    }
    await store.put(_partyJournal(ownerUid, constatId), jsonEncode(raw));
    return raw;
  }

  Future<void> savePartyBSnapshot(
    String ownerUid,
    String constatId,
    String kind,
    Json snapshot,
  ) async {
    final fields = switch (kind) {
      'driver' => {
        'fullName',
        'licenseNumber',
        'nationalId',
        'phoneNumber',
        'signature',
        'initialImpact',
      },
      'vehicle' => {'brand', 'model', 'plateNumber', 'vin'},
      'insurance' => {
        'companyName',
        'insuranceNumber',
        'policyHolderName',
        'policyType',
      },
      _ => throw const LocalBackendException('Donnees B invalides.'),
    };
    final actor = owner;
    if (actor == null || actor == ownerUid) {
      throw const LocalBackendException('Session B requise.');
    }
    final journalKey = _partyJournal(ownerUid, constatId);
    final saved = store.get(journalKey);
    final baseline = saved == null
        ? await partyView(ownerUid, constatId)
        : jsonDecode(saved) as Json;
    final response = await request(
      'PATCH',
      '/constats/${Uri.encodeComponent(ownerUid)}/${Uri.encodeComponent(constatId)}/party-data',
      body: {
        'kind': kind,
        'snapshot': {
          for (final entry in snapshot.entries)
            if (fields.contains(entry.key)) entry.key: entry.value,
          if (kind == 'driver' &&
              snapshot['officialParty'] is Map &&
              (snapshot['officialParty'] as Map)['initialImpact'] is Map)
            'initialImpact':
                (snapshot['officialParty'] as Map)['initialImpact'],
        },
        'revision': baseline['current_revision'],
        'version': baseline['version'],
      },
    );
    if (owner != actor) {
      throw const LocalBackendException('Session modifiee.');
    }
    await store.put(
      journalKey,
      jsonEncode({...baseline, 'version': response.data!['version']}),
    );
  }

  Future<Json> respondToConstat({
    required String ownerUid,
    required String constatId,
    required String decision,
    String? reason,
    String? idempotencyKey,
    Json? confirmation,
  }) async {
    final actor = owner;
    if (actor == null || actor == ownerUid) {
      throw const LocalBackendException('Session B requise.');
    }
    final path = _responsePath(ownerUid, constatId);
    final journalKey = 'response:$actor:$path';
    final fingerprint = jsonEncode([
      decision,
      reason,
      idempotencyKey,
      confirmation,
    ]);
    final previous = _responseFlights[journalKey];
    if (previous != null) {
      if (_responseFlightPayloads[journalKey] != fingerprint) {
        throw const LocalBackendException('Une autre reponse est en cours.');
      }
      return previous;
    }
    final operation = _respondPersisted(
      journalKey,
      actor,
      path,
      decision,
      reason,
      idempotencyKey,
      confirmation,
    );
    _responseFlights[journalKey] = operation;
    _responseFlightPayloads[journalKey] = fingerprint;
    try {
      return await operation;
    } finally {
      if (identical(_responseFlights[journalKey], operation)) {
        _responseFlights.remove(journalKey);
        _responseFlightPayloads.remove(journalKey);
      }
    }
  }

  String _responsePath(String ownerUid, String constatId) =>
      '/constats/${Uri.encodeComponent(ownerUid)}/${Uri.encodeComponent(constatId)}/response';

  Json? pendingPartyBConfirmation(String ownerUid, String constatId) {
    final actor = owner;
    if (actor == null || actor == ownerUid) return null;
    final path = _responsePath(ownerUid, constatId);
    final raw = store.get('response:$actor:$path');
    if (raw == null) return null;
    final journal = requireLocalJson(jsonDecode(raw));
    final payload = requireLocalJson(jsonDecode(journal['payload'] as String));
    final confirmation = payload['confirmation'];
    return confirmation == null ? null : requireLocalJson(confirmation);
  }

  Future<Json> _respondPersisted(
    String journalKey,
    String actor,
    String path,
    String decision,
    String? reason,
    String? requestedKey,
    Json? confirmation,
  ) async {
    final payload = jsonEncode({
      'decision': decision,
      'reason': reason,
      'confirmation': ?confirmation,
    });
    final raw = store.get(journalKey);
    final saved = raw == null ? null : jsonDecode(raw) as Json;
    if (saved != null &&
        (saved['payload'] != payload ||
            (requestedKey != null && saved['key'] != requestedKey))) {
      throw const LocalBackendException(
        'Une reponse reste a reconcilier avec son contenu initial.',
      );
    }
    final operationKey =
        saved?['key'] as String? ??
        requestedKey ??
        List.generate(
          32,
          (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
    if (operationKey.trim().length < 16 || operationKey.length > 256) {
      throw const LocalBackendException('Cle de reponse invalide.');
    }
    await store.put(
      journalKey,
      jsonEncode({'key': operationKey, 'payload': payload}),
    );
    await store
        .flush(); // persist BEFORE sending; retain on HTTP error, timeout or restart.
    if (owner != actor) {
      throw const LocalBackendException('Session modifiee.');
    }
    final Response<Json> response;
    try {
      response = await request(
        'POST',
        path,
        body: {
          'decision': decision,
          'reason': ?reason,
          'idempotencyKey': operationKey,
          'confirmation': ?confirmation,
        },
      );
    } on LocalBackendException catch (error) {
      if (confirmation != null &&
          owner == actor &&
          const {400, 403, 404, 409, 412}.contains(error.status)) {
        await store.delete(journalKey);
      }
      rethrow;
    }
    await store.delete(
      journalKey,
    ); // definitive server result resolves this operation.
    return response.data!;
  }

  Future<List<Json>> listNotifications() async {
    final response = await request('GET', '/notifications');
    final rows = response.data?['notifications'];
    if (rows is! List) {
      throw const LocalBackendException('Notifications invalides.');
    }
    return rows.map((row) => Map<String, dynamic>.from(row as Map)).toList();
  }

  Future<void> markNotificationRead(String id) async {
    await request('PATCH', '/notifications/$id/read');
  }
}

List<String> profileFields(String kind) => switch (kind) {
  'driver' =>
    'fullName licenseNumber firstName lastName birthPlace nationalId dateOfBirth licenseIssueDate licenseExpiryDate licenseCategory driverDocumentScanId phoneNumber address'
        .split(' '),
  'vehicle' =>
    'insuranceProfileId plateNumber vin brand model firstRegistrationDate registrationDocumentScanId color'
        .split(' '),
  'insurance' =>
    'contractNumber attestationNumber companyName companyCode insuredFullName insuredAddress contractType usage intermediaryNumber classNumber startDate endDate issueDate issueTime issuePlace agency assistanceName assistancePhone assistanceWhatsapp vehicleMake vehicleModelOrType vehicleSerialNumber vehicleRegistration fiscalPower engineCapacity remarks documentScanId'
        .split(' '),
  _ => throw const LocalBackendException('Type de profil indisponible.'),
};
const civilDates = {
  'dateOfBirth',
  'licenseIssueDate',
  'licenseExpiryDate',
  'firstRegistrationDate',
  'startDate',
  'endDate',
  'issueDate',
  'insuranceValidFrom',
  'insuranceValidTo',
  'driverDateOfBirth',
  'expertiseAvailableAt',
  'declarationDate',
};
String? civilDate(Object? value) => value?.toString().substring(0, 10);
Json profilePayload(String kind, Json model) {
  final normalized = Map<String, dynamic>.from(model);
  if (kind == 'insurance') {
    for (final pair in [
      ['contractNumber', 'insuranceNumber'],
      ['insuredFullName', 'policyHolderName'],
      ['contractType', 'policyType'],
    ]) {
      if (normalized.containsKey(pair[0]) &&
          normalized.containsKey(pair[1]) &&
          normalized[pair[0]] != normalized[pair[1]]) {
        throw const LocalBackendException(
          'Alias assurance incohérents : enregistrement refusé.',
        );
      }
      if (!normalized.containsKey(pair[0]) && normalized.containsKey(pair[1])) {
        normalized[pair[0]] = normalized[pair[1]];
      }
    }
  }
  return {
    for (final field in profileFields(kind))
      if (normalized.containsKey(field))
        field: civilDates.contains(field)
            ? civilDate(normalized[field])
            : normalized[field],
  };
}

String snake(String value) =>
    value.replaceAllMapped(RegExp('[A-Z]'), (m) => '_${m[0]!.toLowerCase()}');
String camel(String value) =>
    value.replaceAllMapped(RegExp('_([a-z])'), (m) => m[1]!.toUpperCase());
Json difference(Json value, Json old) {
  final result = <String, dynamic>{};
  for (final e in value.entries) {
    if (e.value is Map && old[e.key] is Map) {
      final nested = difference(
        Map<String, dynamic>.from(e.value as Map),
        Map<String, dynamic>.from(old[e.key] as Map),
      );
      if (nested.isNotEmpty) result[e.key] = nested;
    } else if (!const DeepCollectionEqualityForJson().equals(
      e.value,
      old[e.key],
    )) {
      result[e.key] = e.value;
    }
  }
  return result;
}

class DeepCollectionEqualityForJson {
  const DeepCollectionEqualityForJson();
  bool equals(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((k) => b.containsKey(k) && equals(a[k], b[k]));
    }
    if (a is List && b is List) {
      return a.length == b.length &&
          List.generate(a.length, (i) => i).every((i) => equals(a[i], b[i]));
    }
    return a == b;
  }
}

Json partyPayload(Json party) {
  final impact = party['initialImpact'] as Map?;
  return {
    for (final e in party.entries)
      if (!{
        'initialImpact',
        'owner',
        'model',
        'contractNumber',
      }.contains(e.key))
        snake(e.key): civilDates.contains(e.key) ? civilDate(e.value) : e.value,
    'initial_impact_x': impact?['x'],
    'initial_impact_y': impact?['y'],
  };
}

Json draftPayload(Constat draft) {
  final form = draft.officialForm.toJson();
  final complementary = Map<String, dynamic>.from(form['complementary'] as Map);
  for (final key in civilDates) {
    if (complementary.containsKey(key)) {
      complementary[key] = civilDate(complementary[key]);
    }
  }
  return {
    'accident_at': draft.accidentDateTime?.toUtc().toIso8601String(),
    'accident_location': draft.accidentLocation,
    'accident_description': draft.accidentDescription,
    'notes': draft.notes,
    'latitude': draft.accidentLatitude,
    'longitude': draft.accidentLongitude,
    'official_form': {
      'has_injuries': form['hasInjuries'],
      'has_other_material_damage': form['hasOtherMaterialDamage'],
      'sketch': form['sketch'],
      'complementary': complementary,
      'witnesses': [
        for (final w in form['witnesses'] as List)
          {for (final e in (w as Map).entries) snake(e.key as String): e.value},
      ],
      'party_a': partyPayload(form['partyA'] as Json),
      'party_b': partyPayload(form['partyB'] as Json),
    },
  };
}

Constat decodeDraft(Json raw, String owner) {
  try {
    return _decodeDraft(raw, owner);
  } on TypeError {
    throw _invalidSyncFormat;
  }
}

Constat _decodeDraft(Json raw, String owner) {
  Json party(Json p) => {
    for (final e in p.entries)
      if (!{
        'initial_impact_x',
        'initial_impact_y',
        'owner_details',
      }.contains(e.key))
        camel(e.key): e.value,
    'owner': p['owner_details'] ?? {},
    'initialImpact': p['initial_impact_x'] == null
        ? null
        : {'x': p['initial_impact_x'], 'y': p['initial_impact_y']},
  };
  Json object(Object? value) => value == null ? {} : requireLocalJson(value);
  final form = object(raw['official_form']);
  final capture = object(raw['party_a_profiles']);
  final partyB = object(form['party_b']);
  final partyBProfiles = object(raw['party_b_profiles']);
  Iterable<Json> objects(Object? value) {
    if (value == null) return const [];
    if (value is! List) throw _invalidSyncFormat;
    return value.map(requireLocalJson);
  }

  return Constat.fromJson({
    'id': raw['id'],
    'userId': owner,
    'referenceNumber': raw['reference_number'],
    'photoScanIds': [
      for (final scan in objects(raw['media']))
        if (scan['purpose'] == 'photo') scan['id'],
    ],
    'photoScansSnapshot': [for (final scan in objects(raw['media'])) scan],
    'supportingDocumentScanIds': [
      for (final scan in objects(raw['media']))
        if (scan['purpose'] == 'supporting_document') scan['id'],
    ],
    'status': raw['status'],
    'approvalStatus': localApprovalStatus(raw),
    'submittedAt': raw['submitted_at'],
    'approvalRequestedAt': raw['approval_requested_at'],
    'adminReviewStatus': raw['admin_review_status'],
    'clientRequestId': raw['client_request_id'],
    'approvalResponse': raw['approval_response'],
    'approvalRequestedToUid': raw['party_b_uid'],
    if (raw['party_b_uid'] != null)
      'partyBTargetInsuranceSnapshot': {
        'contractNumber': partyB['insurance_number'],
        'companyName': partyB['company_name'],
        'coverageAtAccident': raw['coverage_at_accident'],
      },
    'partyBCorrectionRequests': [
      for (final c in objects(raw['corrections']))
        {
          'id': c['id'],
          'requestedByUid': c['requested_by'],
          'requestedAt': c['requested_at'],
          'reason': c['reason'],
          'resolvedByUid': c['resolved_by'],
          'resolvedAt': c['resolved_at'],
        },
    ],
    'partyBDriverSnapshot': partyBProfiles['driver_snapshot'],
    'partyBVehicleSnapshot': partyBProfiles['vehicle_snapshot'],
    'partyBInsuranceSnapshot': partyBProfiles['insurance_snapshot'],
    'partyBCompletedAt': partyBProfiles['completed_at'],
    'partyBCompletedByUid': partyBProfiles['completed_by'],

    'createdAt': raw['created_at'],
    'updatedAt': raw['updated_at'],
    'accidentDateTime': raw['accident_at'],
    'accidentLocation': raw['accident_location'],
    'accidentDescription': raw['accident_description'],
    'notes': raw['notes'],
    'accidentLatitude': raw['latitude'],
    'accidentLongitude': raw['longitude'],
    'isAutoFilled': raw['is_auto_filled'],
    for (final kind in ['driver', 'vehicle', 'insurance']) ...{
      '${kind}ProfileId': capture['${kind}_profile_id'],
      '${kind}Snapshot': capture['${kind}_snapshot'],
    },
    'officialForm': {
      'schemaVersion': form['schema_version'],
      'hasInjuries': form['has_injuries'],
      'hasOtherMaterialDamage': form['has_other_material_damage'],
      'sketch': form['sketch'],
      'complementary': form['complementary'],
      'witnesses': [
        for (final w in objects(form['witnesses']))
          {for (final e in w.entries) camel(e.key): e.value},
      ],
      'partyA': party(object(form['party_a'])),
      'partyB': party(partyB),
    },
  });
}

String localApprovalStatus(Json raw) =>
    raw['status'] == 'submitted' && raw['approval_status'] == 'none'
    ? Constat.pendingPartyBRegistration
    : raw['approval_status'] as String? ?? 'none';
