# Inventaire des écrans AXIORA V4009

Les chemins sont relatifs à `smart_constat/`. L’inventaire couvre 45 surfaces, y compris les entrées profil qui réutilisent les fichiers du constat. Le routeur GoRouter et les tests de navigation constituent la référence. Les cinq vues admin Flutter sont distinctes du Dashboard Angular.

| Écran | Fichier | Route ou présentation | Fonctionnalités | Problème UI | Refonte proposée | Priorité |
|---|---|---|---|---|---|---|
| Splash | `lib/features/splash/presentation/screens/splash_screen.dart` | `/` | Restauration et redirection | Fond bitmap plein écran | Halo et identité navy | P1 |
| Connexion | `lib/features/auth/presentation/screens/login_screen.dart` | `/login` | Session et erreurs | Image derrière tout le formulaire | Bandeau automobile et formulaire clair | P1 |
| Inscription | `lib/features/auth/presentation/screens/register_screen.dart` | `/register` | Saisie, validations et étapes | Volume du décor | Bandeau automobile et formulaire clair | P1 |
| Vérification e-mail | `lib/features/auth/presentation/screens/email_verification_screen.dart` | `/email-verification` | Vérification selon environnement | Style secondaire | Composants de thème | P3 |
| Accueil | `lib/features/home/presentation/screens/home_screen.dart` | `/home` | Déclaration, brouillon, services, notifications, vue admin Flutter | Actions et compteurs dispersés | Hero navy, action directe, grille, dernier dossier réel | P1 |
| Profil | `lib/features/profile/presentation/screens/profile_screen.dart` | `/profile` | Identité, profils, déconnexion et mode local alternatif | Sections hétérogènes | Sections hiérarchisées | P1 |
| Conducteur profil | `lib/features/constat/presentation/screens/driver_info_screen.dart` | `/profile/driver` | Édition conducteur et scan | Formulaire long | Sections et champs communs | P2 |
| Véhicule profil | `lib/features/constat/presentation/screens/vehicle_info_screen.dart` | `/profile/vehicle` | Édition véhicule, extra manufacturerType | Formulaire long | Sections et champs communs | P2 |
| Assurance profil | `lib/features/profile/presentation/screens/insurance_profile_screen.dart` | `/profile/insurance` | Profils, contrat, attestation | Hiérarchie du contrat | Carte premium et données de provenance | P1 |
| Changement assurance | `lib/features/profile/presentation/screens/insurance_change_request_screen.dart` | `/profile/insurance-change-request` | Demande et suivi | Hiérarchie formulaire | Composants de thème | P3 |
| Documents | `lib/features/scan/presentation/screens/scan_screen.dart` | `/scan` | Sélection des types et analyse | Points d’entrée hétérogènes | Tuiles cohérentes | P2 |
| Diagnostic OCR | `lib/features/scan/presentation/screens/ocr_test_screen.dart` | `/ocr-test` | Outil OCR existant | Vue technique | Composants de thème | P3 |
| Scan carte grise | `lib/features/carte_grise/presentation/screens/scan_carte_grise_screen.dart` | `/scan-carte-grise` | Caméra, galerie, consentement | Traitement et prévisualisation | Cadre et état de scan partagés | P1 |
| Résultat carte grise | `lib/features/carte_grise/presentation/screens/carte_grise_result_screen.dart` | `/carte-grise-result` | Correction et existingFields | Origine des valeurs | Sections et métadonnées | P1 |
| Scan permis | `lib/features/permis/presentation/screens/scan_permis_screen.dart` | `/scan-permis` | Caméra, galerie, consentement | Traitement et prévisualisation | Cadre et état de scan partagés | P1 |
| Résultat permis | `lib/features/permis/presentation/screens/permis_result_screen.dart` | `/permis-result` | Correction selon extra valide | Origine des valeurs | Sections et métadonnées | P1 |
| Scan assurance | `lib/features/assurance/presentation/screens/scan_assurance_screen.dart` | `/scan-assurance` | Caméra, galerie, origin et existingFields | Traitement et prévisualisation | Cadre et état de scan partagés | P1 |
| Résultat assurance | `lib/features/assurance/presentation/screens/assurance_result_screen.dart` | `/assurance-result` | Correction, origin et existingFields | Origine des valeurs | Sections et métadonnées | P1 |
| Aperçu OCR générique | `lib/features/scan/presentation/screens/preview_screen.dart` | `/preview` | Aperçu et retraitement | Style secondaire | Composants de thème | P3 |
| Traitement OCR générique | `lib/features/scan/presentation/screens/processing_screen.dart` | `/processing` | Traitement existant | Indicateur générique | État de traitement partagé | P3 |
| Résultat OCR générique | `lib/features/scan/presentation/screens/result_screen.dart` | `/result` | Résultat et édition existante | Style secondaire | Composants de thème | P3 |
| Historique | `lib/features/history/presentation/screens/history_screen.dart` | `/history` | Dossiers, filtres, reprise, variante locale | Lecture des statuts | Cartes de dossier et statuts | P1 |
| Notifications | `lib/features/notifications/presentation/screens/notifications_screen.dart` | `/notifications` | Lecture, rafraîchissement, rejoindre | Distinction lues/non lues | Boîte et catégories | P1 |
| Paramètres | `lib/features/settings/presentation/screens/settings_screen.dart` | `/settings` | Réglages existants | Style secondaire | Composants de thème | P3 |
| À propos | `lib/features/about/presentation/screens/about_screen.dart` | `/about` | Informations et liens | Style secondaire | Composants de thème | P3 |
| Introduction | `lib/features/constat/presentation/screens/constat_intro_screen.dart` | `/constat` | Étape 1 et récupération | Progression uniforme | Stepper compact | P1 |
| Accident | `lib/features/constat/presentation/screens/accident_info_screen.dart` | `/constat/accident-info` | Étape 2, date, lieu et circonstances | Formulaire long | Stepper et sections | P1 |
| Conducteur | `lib/features/constat/presentation/screens/driver_info_screen.dart` | `/constat/driver-info` | Étape 3, instantané et OCR | Formulaire long | Stepper et sections | P1 |
| Véhicule | `lib/features/constat/presentation/screens/vehicle_info_screen.dart` | `/constat/vehicle-info` | Étape 4, instantané, OCR, extra manufacturerType | Formulaire long | Stepper et sections | P1 |
| Assurance A/B | `lib/features/constat/presentation/screens/insurance_info_screen.dart` | `/constat/insurance-info` | Étape 5, deux parties | Cartes et saisies longues | Repères A/B et sections | P1 |
| Photos et dégâts | `lib/features/constat/presentation/screens/photos_damage_screen.dart` | `/constat/photos-damage` | Étape 6, import, preuves, analyse, estimation | Photos et résultats dispersés | Galerie et inspection | P1 |
| Reconstitution | `lib/features/constat/presentation/screens/accident_reconstruction_screen.dart` | `/constat/reconstitution` | Étape 7, éditeur et paramètre `retour=verification` | Densité de la barre d’outils | Surface et outils hiérarchisés | P1 |
| Vérification | `lib/features/constat/presentation/screens/constat_review_screen.dart` | `/constat/review` | Étape 8, synthèse, corrections | Densité des sections | Synthèse structurée | P1 |
| Signature A | `lib/features/constat/presentation/screens/constat_signature_screen.dart` | `/constat/signature` | Étape 9, aperçu et soumission | Séparation des priorités | Confirmation lisible et feedback réel | P1 |
| Capture A/B | `lib/features/constat/presentation/screens/signature_capture_screen.dart` | `MaterialPageRoute interne` | Tracé normalisé, annuler, effacer, valider | Repères visuels | Surface de capture dédiée | P1 |
| Succès | `lib/features/constat/presentation/screens/constat_success_screen.dart` | `/constat/success` | Confirmation et dossier | Feedback de soumission | Confirmation et statut serveur | P1 |
| Détail et invitation A | `lib/features/history/presentation/screens/constat_detail_screen.dart` | `/history/constat/:id` | ownerUid facultatif, décision, invitation privée | Suivi et actions denses | Statuts et événements datés disponibles | P1 |
| Complément et signature B | `lib/features/history/presentation/screens/party_b_info_screen.dart` | `/history/constat/:id/party-b-info` | ownerUid facultatif, données et signature B | Étapes denses | Sections et capture partagée | P1 |
| Formulaire officiel hérité | `lib/features/constat/presentation/screens/official_form_screen.dart` | `Aucune route enregistrée` | Widget couvert par les tests historiques | Étapes héritées | Composants partagés | P3 |
| Admin Flutter | `lib/features/admin/presentation/screens/admin_dashboard_screen.dart` | `/admin` | Tableau de bord mobile | Style secondaire | Composants de thème | P3 |
| Dossier admin Flutter | `lib/features/admin/presentation/screens/admin_constat_detail_screen.dart` | `/admin/constat/:id` | Consultation et décisions | Style secondaire | Composants de thème | P3 |
| Utilisateurs admin Flutter | `lib/features/admin/presentation/screens/admin_users_screen.dart` | `/admin/users` | Administration existante | Style secondaire | Composants de thème | P3 |
| Rapports approuvés Flutter | `lib/features/admin/presentation/screens/admin_approved_reports_screen.dart` | `/admin/approved-reports` | Consultation existante | Style secondaire | Composants de thème | P3 |
| Demandes assurance Flutter | `lib/features/admin/presentation/screens/admin_insurance_requests_screen.dart` | `/admin/insurance-requests` | Demandes existantes | Style secondaire | Composants de thème | P3 |
| Transport local indisponible | `lib/app/router/app_router.dart` | `/local-unavailable` | Écran de garde local | État technique | Composants de thème | P3 |

## État initial

- Les thèmes et la typographie résident dans `lib/app/theme`. Les briques génériques résident dans `lib/core/widgets`. Le routeur, les gardes, les providers Riverpod et les services locaux assurent l’orchestration existante.
- Les neuf étapes se retrouvent dans les écrans du constat. Le widget de formulaire officiel hérité conserve ses propres tests. La capture de signature est ouverte par A et B avec `initialPoints`.
- Les formulaires combinent `Form`, validateurs et contrôleurs. Les traitements documentaires, la récupération et la soumission possèdent des états asynchrones distincts. Les tests couvrent également les sessions et transports simulés.
- Le dépôt Flutter contient de nombreuses modifications suivies et non suivies. Les sources et assets initiaux ainsi que l’APK 4009 sont archivés dans le dossier horodaté de livraison.
- Assets initiaux, quatre images sous `assets/images/`. La famille Inter était référencée dans le thème. Aucun fichier de fonte Inter n’était déclaré dans le manifeste. Les planches demandées sont absentes du workspace.
