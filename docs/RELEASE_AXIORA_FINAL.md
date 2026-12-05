# Livraison AXIORA du 5 décembre 2026

Le dépôt contient l’application Flutter à la racine. Les composants actifs se trouvent dans les répertoires suivants.

| Composant | Répertoire |
| --- | --- |
| Flutter | Racine du dépôt |
| API Fastify | [backend](../backend/README.md) |
| Document AI et OCR | [document_ai](../document_ai/README.md) |
| Damage AI et estimation | [damage_ai](../damage_ai/README.md) |
| Administration Angular sur Fastify | [axiora-admin-main/axiora-admin-frontend](../axiora-admin-main/axiora-admin-frontend/README.md) |

Le dossier historique `backend-ai` provient de la branche `main`. Le service utilisé pour cette version est `damage_ai`.

## Installation et démarrage

- Créer les fichiers `.env` locaux à partir des exemples de chaque composant et fournir les valeurs propres à l’environnement. Les services Python utilisent chacun leur environnement virtuel. Le backend utilise les rôles PostgreSQL décrits dans son README. Les fichiers SQL de `docs/migration/sql` sont fournis en tant que sources.
- Pour Android, placer le fichier client Firebase de l’environnement voulu dans `android/app/google-services.json`. Le modèle `android/app/google-services.local.example.json` indique le format attendu. Les identifiants du SDK client dans Flutter et Angular sont des identifiants publics Firebase. Les clés de compte de service restent locales.
- Placer les deux poids PanelPilot autorisés dans `damage_ai/models`. Le README de Damage AI indique la révision amont, les sommes SHA-256 et les restrictions d’utilisation. Les exemples de photos soumis aux conditions de redistribution amont restent locaux.
- Depuis `backend`, compiler avec `npm run build` puis utiliser `npm start` dans l’environnement préparé. Pour Angular, utiliser `npx ng build --configuration fastify` ou `npx ng serve --configuration fastify` depuis le dossier frontend.
- Depuis la racine, utiliser le démarrage Flutter habituel pour l’environnement préparé. `Start-Axiora.ps1` et `RUN_AXIORA_PFA.ps1` correspondent aux chemins du dépôt. Le guide [PFA](PFA_LAUNCHER.md) décrit les prérequis du scénario émulateur. Les scripts d’intégration et de démo font l’objet d’une exécution séparée sur leur environnement isolé.

Pour compiler Flutter depuis un nouveau checkout, copier l’exemple de la racine vers un fichier local nommé .env. Flutter intègre ce fichier à ses ressources. N’y mettre que des paramètres destinés à l’application cliente. Les secrets Cloudflare, SerpAPI et PostgreSQL se configurent dans les fichiers locaux des services concernés.

Les comptes de test PFA documentés ici utilisent des adresses synthétiques réservées aux émulateurs. Les anciens imports, jetons et journaux du Demo restent dans l’environnement local.
