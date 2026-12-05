import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_session_provider.dart';
import '../../../core/providers/notifications_provider.dart';
import '../../../core/services/local_backend.dart';
import '../data/postgres_profile_repository.dart';

/// Shared binding for the existing full forms; no Firebase fallback or draft
/// Constat mutation. Server-owned verification/selection metadata is never sent.
mixin ProfileEditorBinding<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  EditableProfile? profileDocument;
  bool profileLoading = true;
  bool profileSaving = false;
  String? profileError;

  Future<void> loadEditableProfile(
    String kind,
    void Function(Json) fill,
  ) async {
    try {
      final document = await ref
          .read(postgresProfileRepositoryProvider)
          .loadPrimary(kind);
      if (!mounted) {
        return;
      }
      fill(document.data);
      setState(() {
        profileDocument = document;
        profileLoading = false;
      });
    } on LocalBackendException catch (error) {
      if (mounted) {
        setState(() {
          profileLoading = false;
          profileError = error.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          profileLoading = false;
          profileError = 'Profil indisponible. Aucun recours à Firebase.';
        });
      }
    }
  }

  Future<bool> saveEditableProfile(Json values) async {
    if (profileSaving || profileDocument == null) return false;
    setState(() {
      profileSaving = true;
      profileError = null;
    });
    try {
      final saved = await ref
          .read(postgresProfileRepositoryProvider)
          .save(profileDocument!, values);
      if (!mounted) return false;
      profileDocument = saved;
      if (LocalBackendConfig.isE2E) {
        final confirmed = await ref
            .read(postgresProfileRepositoryProvider)
            .confirm(saved);
        if (!mounted) return false;
        profileDocument = confirmed;
        ref.invalidate(notificationsProvider);
      }
      final session = ref.read(appSessionProvider.notifier);
      await session.refreshLocalProfiles();
      if (LocalBackendConfig.isE2E) await session.refreshLocalDossiers();
      if (!mounted) return false;
      setState(() => profileSaving = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Profil enregistré.')));
      return true;
    } on ProfileSelectionException catch (error) {
      if (mounted) {
        setState(() {
          profileDocument = error.saved;
          profileError = error.message;
          profileSaving = false;
        });
      }
    } on LocalBackendException catch (error) {
      if (mounted) {
        setState(() {
          profileError =
              profileDocument?.kind == 'insurance' && error.status == 409
              ? 'Enregistrement du profil assurance refusé. Vérifiez les informations saisies. Vos champs sont conservés.'
              : error.message;
          profileSaving = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          profileError = 'Enregistrement non confirmé. Champs conservés.';
          profileSaving = false;
        });
      }
    }
    return false;
  }

  Widget profileStatus() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        LocalBackendConfig.isE2E
            ? 'Vérifiez les informations avant de les confirmer. Le rapprochement d’un constat nécessite aussi une validation indépendante du contrat.'
            : 'Enregistrement du profil principal à votre demande.',
      ),
      if (profileError != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            profileError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
    ],
  );
}
