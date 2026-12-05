import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/local_backend.dart';

final postgresProfileRepositoryProvider = Provider<PostgresProfileRepository>(
  (ref) => PostgresProfileRepository(ref.watch(localBackendProvider)),
);

/// Each open form owns its read version. Another screen's GET must not silently
/// replace its If-Match baseline in the shared transport journal.
class EditableProfile {
  const EditableProfile({
    required this.kind,
    required this.id,
    required this.owner,
    required this.data,
    required this.selectionTag,
    this.etag,
    this.selectionPending = false,
  });
  final String kind, id, owner, selectionTag;
  final Json data;
  final String? etag;
  final bool selectionPending;
}

class ProfileSelectionException extends LocalBackendException {
  const ProfileSelectionException(this.saved)
    : super(
        'Profil enregistré, mais sélection principale non confirmée. '
        'Vos champs sont conservés. Rouvrez le formulaire pour vérifier la sélection.',
      );
  final EditableProfile saved;
}

class PostgresProfileRepository {
  PostgresProfileRepository(this.backend);
  final LocalBackend backend;

  void _owner(String owner) {
    if (owner.isEmpty || backend.owner != owner) {
      throw const LocalBackendException(
        'La session a changé. Enregistrement refusé.',
      );
    }
  }

  String _tag(String? tag) {
    if (tag == null || !RegExp(r'^"[^"\r\n]+"$').hasMatch(tag)) {
      throw const LocalBackendException(
        'ETag fort manquant. Enregistrement refusé.',
      );
    }
    return tag;
  }

  Future<EditableProfile> loadPrimary(String kind) async {
    profileFields(kind);
    final owner = backend.owner ?? '';
    _owner(owner);
    final selection = await backend.request('GET', '/profiles/primary');
    _owner(owner);
    final selectionTag = _tag(selection.headers.value('etag'));
    final entry = (selection.data!['primary'] as Map)[kind] as Map;
    final id = entry['id'] as String?;
    if (id == null) {
      final random = Random.secure();
      final newId = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      return EditableProfile(
        kind: kind,
        id: 'profile_$newId',
        owner: owner,
        data: const {},
        selectionTag: selectionTag,
      );
    }
    final response = await backend.request(
      'GET',
      '/profiles/$kind/${Uri.encodeComponent(id)}',
    );
    _owner(owner);
    final data = Map<String, dynamic>.from(response.data!['profile'] as Map);
    if (data['id'] != id || data['userId'] != owner) {
      throw const LocalBackendException('Identité du profil incorrecte.');
    }
    return EditableProfile(
      kind: kind,
      id: id,
      owner: owner,
      data: data,
      selectionTag: selectionTag,
      etag: _tag(response.headers.value('etag')),
    );
  }

  Future<EditableProfile> save(EditableProfile form, Json values) async {
    _owner(form.owner);
    if (form.selectionPending) throw ProfileSelectionException(form);
    final allowed = profileFields(form.kind);
    if (values.keys.any((key) => !allowed.contains(key))) {
      throw const LocalBackendException(
        'Champ non pris en charge : aucune écriture effectuée.',
      );
    }
    final payload = profilePayload(form.kind, values);
    final changes = <String, dynamic>{
      for (final entry in payload.entries)
        if (form.etag == null ||
            entry.value !=
                (civilDates.contains(entry.key)
                    ? civilDate(form.data[entry.key])
                    : form.data[entry.key]))
          entry.key: entry.value,
    };
    if (changes.isEmpty) return form;
    final path = '/profiles/${form.kind}/${Uri.encodeComponent(form.id)}';
    final result = await backend.request(
      form.etag == null ? 'PUT' : 'PATCH',
      path,
      body: changes,
      create: form.etag == null,
      match: form.etag,
    );
    _owner(form.owner);
    final saved = EditableProfile(
      kind: form.kind,
      id: form.id,
      owner: form.owner,
      data: Map<String, dynamic>.from(result.data!['profile'] as Map),
      selectionTag: form.selectionTag,
      etag: _tag(result.headers.value('etag')),
    );
    if (saved.data['id'] != form.id || saved.data['userId'] != form.owner) {
      throw const LocalBackendException(
        'Identité du profil incorrecte après enregistrement.',
      );
    }
    await backend.rememberResponse(path, result);
    if (form.etag == null) {
      // Selecting a newly created profile is part of the user's explicit Save.
      // Never select a different existing profile or retry a failed creation.
      try {
        await backend.request(
          'PATCH',
          '/profiles/primary',
          body: {form.kind: form.id},
          match: form.selectionTag,
        );
        _owner(form.owner);
        // isPrimary participates in the profile ETag. Our own selection changed
        // it: obtain that version, without adopting unseen edits to form fields.
        final selected = await backend.request('GET', path);
        _owner(form.owner);
        final selectedData = Map<String, dynamic>.from(
          selected.data!['profile'] as Map,
        );
        if (selectedData['id'] != form.id ||
            selectedData['userId'] != form.owner ||
            selectedData['isPrimary'] != true ||
            payload.entries.any(
              (entry) =>
                  entry.value !=
                  (civilDates.contains(entry.key)
                      ? civilDate(selectedData[entry.key])
                      : selectedData[entry.key]),
            )) {
          throw const LocalBackendException(
            'Le profil a changé après sa création.',
          );
        }
        await backend.rememberResponse(path, selected);
        return EditableProfile(
          kind: form.kind,
          id: form.id,
          owner: form.owner,
          data: selectedData,
          selectionTag: form.selectionTag,
          etag: _tag(selected.headers.value('etag')),
        );
      } on LocalBackendException {
        throw ProfileSelectionException(
          EditableProfile(
            kind: saved.kind,
            id: saved.id,
            owner: saved.owner,
            data: saved.data,
            etag: saved.etag,
            selectionTag: saved.selectionTag,
            selectionPending: true,
          ),
        );
      }
    }
    return saved;
  }

  Future<EditableProfile> confirm(EditableProfile form) async {
    _owner(form.owner);
    if (form.selectionPending || form.etag == null) {
      throw const LocalBackendException(
        'Enregistrez d’abord le profil principal.',
      );
    }
    if (form.data['verificationStatus'] == 'confirmed') return form;
    final path = '/profiles/${form.kind}/${Uri.encodeComponent(form.id)}';
    final response = await backend.request(
      'POST',
      '$path/confirm',
      body: const {},
      match: form.etag,
    );
    _owner(form.owner);
    final profile = Map<String, dynamic>.from(response.data!['profile'] as Map);
    if (profile['id'] != form.id ||
        profile['userId'] != form.owner ||
        profile['verificationStatus'] != 'confirmed') {
      throw const LocalBackendException('Confirmation du profil indisponible.');
    }
    return EditableProfile(
      kind: form.kind,
      id: form.id,
      owner: form.owner,
      data: profile,
      selectionTag: form.selectionTag,
      etag: _tag(response.headers.value('etag')),
    );
  }
}
