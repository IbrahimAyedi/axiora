import 'package:flutter/material.dart';

import '../../app/theme/app_tokens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/router/route_names.dart';
import '../providers/app_session_provider.dart';
import '../services/local_backend.dart';
import 'app_page_scaffold.dart';
import 'empty_state.dart';

class LocalBackendBanner extends ConsumerWidget {
  const LocalBackendBanner({super.key, required this.child, this.navigatorKey});
  final Widget child;
  final GlobalKey<NavigatorState>? navigatorKey;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = ref.watch(localBackendNoticeProvider);
    final conflict = ref.watch(localSyncConflictProvider);
    if (notice == null) return child;
    return Material(
      child: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Container(
              color: Theme.of(context).colorScheme.errorContainer,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      notice,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                  if (ref.watch(localAuthProvider) != null)
                    // MaterialApp.builder places this banner above the Navigator's
                    // Overlay. Label the button without creating a Tooltip there.
                    MergeSemantics(
                      child: Semantics(
                        label: 'Réessayer la sauvegarde',
                        child: IconButton(
                          icon: const Icon(Icons.sync),
                          onPressed: () => ref
                              .read(appSessionProvider.notifier)
                              .retryLocalBackendSave(),
                        ),
                      ),
                    ),
                  if (conflict != null &&
                      conflict.owner == ref.watch(localAuthProvider)?['uid'])
                    TextButton(
                      onPressed: () {
                        final navigatorContext = navigatorKey?.currentContext;
                        if (navigatorContext == null) return;
                        final baseline = conflict.kind == 'constat'
                            ? conflict.baseline
                            : profilePayload(conflict.kind, conflict.baseline);
                        final remote = conflict.kind == 'constat'
                            ? conflict.remote
                            : profilePayload(conflict.kind, conflict.remote);
                        final keys =
                            {
                                  ...baseline.keys,
                                  ...remote.keys,
                                  ...conflict.local.keys,
                                }
                                .where(
                                  (key) =>
                                      !const DeepCollectionEqualityForJson()
                                          .equals(baseline[key], remote[key]),
                                )
                                .toList();
                        showDialog<void>(
                          context: navigatorContext,
                          animationStyle: AppMotion.overlay(navigatorContext),
                          builder: (context) => AlertDialog(
                            title: const Text('Comparer les versions'),
                            content: SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Votre saisie est conservée. Comparez les changements enregistrés avant de reprendre le brouillon. En cas de désaccord, conservez votre saisie et faites confirmer les corrections par l’autre utilisateur. Aucun remplacement automatique.',
                                  ),
                                  for (final key in keys)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 12),
                                      child: Text(
                                        '$key\nRéférence : ${baseline[key] ?? "—"}\nVotre saisie : ${(conflict.local.containsKey(key) ? conflict.local[key] : baseline[key]) ?? "—"}\nEnregistré : ${remote[key] ?? "—"}',
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('Conserver ma saisie'),
                              ),
                            ],
                          ),
                        );
                      },
                      child: const Text('Comparer'),
                    ),
                ],
              ),
            ),
          ),
          // Keep the Navigator's route semantics from hiding the banner action.
          Expanded(child: Semantics(container: true, child: child)),
        ],
      ),
    );
  }
}

class LocalBackendUnavailable extends StatelessWidget {
  const LocalBackendUnavailable({super.key});
  @override
  Widget build(BuildContext context) => AppPageScaffold(
    title: 'Action indisponible',
    backFallback: RouteNames.homePath,
    body: EmptyState(
      isError: true,
      icon: Icons.cloud_off_outlined,
      message: 'Service indisponible',
      subtitle: 'Cette action est indisponible dans cet environnement.',
      actionLabel: 'Retour à l’accueil',
      onAction: () => context.go(RouteNames.homePath),
    ),
  );
}

class LocalBackendProfiles extends ConsumerStatefulWidget {
  const LocalBackendProfiles({super.key});
  @override
  ConsumerState<LocalBackendProfiles> createState() =>
      _LocalBackendProfilesState();
}

class _LocalBackendProfilesState extends ConsumerState<LocalBackendProfiles> {
  final profiles = <String, Json>{};
  String? message;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    Future<void>.microtask(load);
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await action();
    } on LocalBackendException catch (error) {
      if (mounted) setState(() => message = error.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() => run(() async {
    final backend = ref.read(localBackendProvider);
    final primary = (await backend.read('/profiles/primary'))['primary'] as Map;
    for (final kind in ['driver', 'vehicle', 'insurance']) {
      final id = primary[kind]['id'];
      if (id != null) {
        final resource = await backend.read(
          '/profiles/$kind/${Uri.encodeComponent(id as String)}',
        );
        profiles[kind] = resource['profile'] as Json;
      } else {
        profiles.remove(kind);
      }
    }
  });
  Future<void> edit(String kind, {bool create = false}) async {
    final field = {
      'driver': 'fullName',
      'vehicle': 'plateNumber',
      'insurance': 'companyName',
    }[kind]!;
    final label = {
      'driver': 'Nom complet',
      'vehicle': 'Immatriculation',
      'insurance': 'Compagnie',
    }[kind]!;
    final current = create ? null : profiles[kind];
    if (busy) return;
    final controller = TextEditingController(
      text: current?[field] as String? ?? '',
    );
    final value = await showDialog<String>(
      context: context,
      animationStyle: AppMotion.overlay(context),
      builder: (context) => AlertDialog(
        title: Text(create ? 'Créer un profil' : 'Modifier le profil'),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(labelText: label),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
    // Dialog animations may still own the controller during this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    if (value == null || !mounted) return;
    await run(() async {
      final backend = ref.read(localBackendProvider);
      final result = create
          ? await backend.createProfile(
              kind,
              '${kind}_${DateTime.now().microsecondsSinceEpoch}',
              {field: value},
            )
          : await backend.update(
              '/profiles/$kind/${Uri.encodeComponent(current!['id'] as String)}',
              {field: value},
            );
      profiles[kind] = result['profile'] as Json;
      message = 'Profil enregistré. Aucun snapshot de constat modifié.';
      await ref.read(appSessionProvider.notifier).refreshLocalBackend();
    });
  }

  Future<void> select(String kind, String? id) => run(() async {
    final backend = ref.read(localBackendProvider);
    await backend.read('/profiles/primary');
    await backend.update('/profiles/primary', {kind: id});
    await ref.read(appSessionProvider.notifier).refreshLocalBackend();
    message = 'Sélection enregistrée pour les prochains brouillons.';
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Profils PostgreSQL'),
      actions: [
        IconButton(
          onPressed: busy ? null : load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (busy) const LinearProgressIndicator(),
        if (message != null) Text(message!),
        for (final kind in ['driver', 'vehicle', 'insurance'])
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    {
                      'driver': 'Conducteur',
                      'vehicle': 'Véhicule',
                      'insurance': 'Assurance',
                    }[kind]!,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text(
                    profiles[kind]?[{
                              'driver': 'fullName',
                              'vehicle': 'plateNumber',
                              'insurance': 'companyName',
                            }[kind]]
                            as String? ??
                        'Aucun profil principal',
                  ),
                  if (profiles[kind] != null) ...[
                    Text(
                      'Statut du profil : ${profiles[kind]!['verificationStatus']}',
                    ),
                    TextButton(
                      onPressed: busy ? null : () => edit(kind),
                      child: const Text('Modifier'),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => select(kind, profiles[kind]!['id'] as String),
                      child: const Text('Choisir comme principal'),
                    ),
                    TextButton(
                      onPressed: busy ? null : () => select(kind, null),
                      child: const Text('Retirer la sélection principale'),
                    ),
                  ],
                  TextButton(
                    onPressed: busy ? null : () => edit(kind, create: true),
                    child: const Text('Créer un profil'),
                  ),
                ],
              ),
            ),
          ),
        const Text(
          'Cette première connexion affiche les profils principaux. Aucun profil de remplacement n’est choisi automatiquement.',
        ),
        TextButton(
          onPressed: busy
              ? null
              : () async {
                  await ref.read(appSessionProvider.notifier).signOut();
                  if (context.mounted) context.go(RouteNames.loginPath);
                },
          child: const Text('Se déconnecter'),
        ),
      ],
    ),
  );
}

class LocalBackendHistory extends ConsumerWidget {
  const LocalBackendHistory({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(appSessionProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Brouillons PostgreSQL'),
        actions: [
          IconButton(
            onPressed: () =>
                ref.read(appSessionProvider.notifier).refreshLocalBackend(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        children: [
          for (final draft in session.constats)
            ListTile(
              title: Text(draft.referenceNumber),
              subtitle: Text(draft.accidentLocation ?? 'Brouillon'),
              onTap: () async {
                try {
                  await ref
                      .read(appSessionProvider.notifier)
                      .openLocalBackendDraft(draft);
                  if (context.mounted) {
                    context.push(RouteNames.accidentInfoPath);
                  }
                } on LocalBackendException catch (error) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text(error.message)));
                  }
                }
              },
            ),
        ],
      ),
    );
  }
}
