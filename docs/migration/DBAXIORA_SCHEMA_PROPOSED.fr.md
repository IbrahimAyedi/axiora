# DBAXIORA — schéma relationnel proposé, non appliqué

Date : 7 novembre 2026. À relire avant génération de DDL. Ce dictionnaire sépare les données observées des tables techniques nouvelles nécessaires au backend local.

## Conventions

- `uid` : text, identifiant utilisateur existant conservé ; nouvelles identités locales générées par serveur. Pas de conversion forcée en UUID pour les anciens IDs.
- Les documents imbriqués gardent une PK `(owner_uid, id)`. Références de constat notées `C = (owner_uid, constat_id)`, de scan `S = (owner_uid, scan_id)`. Toute FK composite référence une PK/UNIQUE de mêmes colonnes et types.
- `T` signifie `created_at timestamptz NOT NULL, updated_at timestamptz NOT NULL` ; écritures nouvelles horodatées par serveur. Les événements append-only n'ont que `created_at`. Dates civiles en date ; instants en timestamptz UTC. Import futur : dates absentes/naïves à analyser explicitement, aucun now() pour masquer une inconnue.
- Champs obligatoires : PK/FK d'appartenance, statuts, T, clés d'idempotence de soumission et booléens métier par défaut explicite. Autres champs optionnels tant que brouillon/information inconnue ; les commandes de confirmation imposent la complétude conditionnelle. Un suffixe `?` souligne les FK/attributs intentionnellement nullables.
- Suppression RESTRICT par défaut. Aucun cascade depuis utilisateur, constat ou scan vers preuves/décisions/historique ; suppression des seuls brouillons via commande bornée et réconciliation fichiers. Pas d'unicité globale de plaque/VIN/nom/numéro de police dans les profils sans preuve métier ; l'exclusivité du numéro est portée par l'association assurance-utilisateur.
- Dans les listes ci-dessous, champs sans type explicite : text. Booléens = boolean ; compteurs/version = integer ; montants = numeric(14,2) avec devise explicite. Pas de flottant pour les montants.

## 1. Identité et profils

| Table | Colonnes proposées et clés |
|---|---|
| `users` | `uid PK`, `email`, `email_normalized UNIQUE`, `email_verified_at? timestamptz`, `first_name`, `last_name`, `full_name`, `phone`, `preferred_language`, `role` CHECK user/admin (user par défaut), `account_status` CHECK active/disabled, `auth_version integer`, T. L'absence historique de role se mappe à user ; seul admin est privilégié. |
| `driver_profiles` | `(owner_uid FK users, id) PK`, `full_name, first_name, last_name, license_number, birth_place, national_id, phone_number, address, license_category`, `date_of_birth, license_issue_date, license_expiry_date date`, `document_scan_id?` FK `(owner_uid, document_scan_id)` → scans, `is_primary boolean`, `verification_status`, T. |
| `vehicle_profiles` | `(owner_uid FK users, id) PK`, `insurance_profile_id?` FK de même propriétaire, `plate_number, vin, brand, model, color`, `first_registration_date date`, `document_scan_id?` FK scan même propriétaire, `is_primary boolean`, `verification_status`, T. |
| `insurance_profiles` | `(owner_uid FK users, id) PK`, `contract_number`, `company_name, attestation_number, company_code, insured_full_name, insured_address, contract_type, usage, intermediary_number, class_number`, `start_date, end_date, issue_date date`, `issue_time, issue_place, agency, assistance_name, assistance_phone, assistance_whatsapp, vehicle_make, vehicle_model_or_type, vehicle_serial_number, vehicle_registration, fiscal_power, engine_capacity, remarks`, `document_scan_id?` FK scan même propriétaire, `is_primary boolean`, `verification_status`, T. |
| `user_primary_profiles` | `owner_uid PK/FK users`, `driver_profile_id?, vehicle_profile_id?, insurance_profile_id?`, chacun FK composite même propriétaire, T. Préserve main*ProfileId sans cercle obligatoire à la création utilisateur. |
| `insurance_user_links` | `normalized_number PK`, `owner_uid FK users`, `status` CHECK active/changed, `replaced_by?` FK normalized_number, `changed_by_request_id?` FK insurance_change_requests, `changed_at? timestamptz`, T. Association d'inscription distincte du résultat OCR/profil ; coordonnées actuelles dérivées de users. |
| `insurance_change_requests` | `id PK`, `user_uid FK users`, `old_normalized_number FK insurance_user_links`, `requested_normalized_number` (pas de FK avant création), `user_email_snapshot, user_full_name_snapshot, reason`, `status` CHECK pending/approved/rejected, `reviewed_by? FK users`, `reviewed_at? timestamptz`, `admin_comment`, T. |

`verification_status` CHECK unverified/extracted/confirmed. CHECK dates de début/fin et licence quand toutes deux connues ; pas de contrainte « non expiré aujourd'hui » bloquant l'historique. Normalisation assurance strictement trim + uppercase côté domaine, conserver la valeur d'origine si différente. `contractNumber/insuranceNumber`, `insuredFullName/policyHolderName`, `contractType/policyType` deviennent une seule colonne chacun ; alias exposés seulement dans les adaptateurs.

Indices : UNIQUE partiel `(owner_uid) WHERE is_primary` sur chaque type de profil ; contrôle transactionnel de cohérence avec user_primary_profiles. UNIQUE partiel `(owner_uid) WHERE status='active'` dans insurance_user_links, conformément à l'association de compte courante. Index `(status, created_at, id)` et `(user_uid, created_at DESC)` sur demandes assurance. Une seule demande pending par utilisateur **non imposée** : vérifier d'abord le contrat existant ; aucune unicité inventée.

## 2. Constat et participants

| Table | Colonnes proposées et clés |
|---|---|
| `constats` | `(owner_uid FK users, id) PK`, `reference_number`, `client_request_id?` (NOT NULL/non vide si submitted), `status` CHECK draft/submitted, `approval_status` CHECK none/pending/accepted/rejected/correction, `admin_review_status?` CHECK approved/rejected, `accident_at? timestamptz`, `accident_location, accident_description, notes`, `latitude?, longitude? double precision`, `is_auto_filled boolean`, `submitted_at?, approval_requested_at?, approval_responded_at? timestamptz`, `approval_response?`, `target_insurance_number?`, `version integer >0`, `current_revision integer >=0`, `schema_version integer`, T. |
| `constat_parties` | `C FK constats`, `side` CHECK A/B, PK `(C, side)`, `user_uid? FK users`, `profile_owner_uid? FK users`, `driver_profile_id?, vehicle_profile_id?, insurance_profile_id?` FK composites avec profile_owner_uid, `driver_snapshot, vehicle_snapshot, insurance_snapshot JSONB`, `target_insurance_snapshot? JSONB`, `completed_at?, confirmed_at?, rejected_at?, reconfirmed_at? timestamptz`, `completed_by?, confirmed_by?, rejected_by? FK users`, `rejection_reason`, T. |
| `constat_revisions` | `(C, revision integer) PK`, `C FK constats`, `content JSONB NOT NULL`, `schema_version integer`, `content_sha256 char(64)`, `created_by FK users`, `created_at timestamptz`. Révision immuable contenant le contenu métier complet validé, formulaire et manifeste de preuves ; conservée à chaque soumission/reconfirmation. |
| `constat_corrections` | `(C, id) PK`, `C FK constats`, `cycle integer >0`, `requested_by FK users`, `reason non vide`, `requested_at timestamptz`, `resolved_by? FK users`, `resolved_at? timestamptz`, `base_revision integer`, `resolved_revision? integer`, FK révisions `(C, base_revision/resolved_revision)` ; UNIQUE `(C, cycle)`. |
| `constat_admin_decisions` | `C PK/FK constats`, `revision integer` FK constat_revisions, `decision` CHECK approved/rejected, `comment`, `reviewed_by FK users`, `reviewed_at timestamptz`, `idempotency_record_id FK api_idempotency`. Une seule décision finale, immuable ; commentaire obligatoire pour rejected. |
| `workflow_events` | `id uuid PK`, `C?` FK constats (paire entièrement NULL ou entièrement définie), `insurance_request_id? FK insurance_change_requests`, `actor_uid? FK users` (NULL = événement système identifié), `event_type`, `aggregate_version integer`, `from_state, to_state`, `metadata JSONB` borné sans secret, `created_at timestamptz`. Append-only ; UNIQUE `(owner_uid, constat_id, aggregate_version)` pour transitions de constat. |

Pour A, user_uid = owner_uid ; pour B, user_uid est le destinataire fixé par serveur et différent du propriétaire. Au moins une ligne A et au plus une B ; présence A/états intertables validée par transaction et contraintes différées à définir en DDL. Un profil lié doit appartenir à profile_owner_uid = user_uid ; un snapshot sans compte/profil est permis avant association B. Ne pas exiger un profil B avant sa complétion.

Compléments de colonnes : `constats.extracted_entities JSONB?` conserve la liste hétérogène d'entités extraites, distincte des champs confirmés ; `constat_parties.confirmed_insurance_snapshot JSONB?` conserve explicitement partyAInsuranceSnapshot sans écraser insuranceSnapshot. Ces deux payloads sont bornés/versionnés par le contrat API.

`driverSnapshot/vehicleSnapshot/insuranceSnapshot` → ligne A ; `partyAInsuranceSnapshot` peut différer du profil courant : conserver le snapshot confirmé avec sa provenance dans la révision. Les parties B cible et B confirmée restent distinguées (`target_insurance_snapshot` / `insurance_snapshot`). Les colonnes historiques partyBCompleted/Confirmed/Rejected... se mappent aux auteurs/dates correspondants. `correctionReason` et champs correctionRequested/Resolved sont dérivés du dernier cycle, sans perdre les entrées partyBCorrectionRequests. Le statut Admin courant est une projection contrôlée de constat_admin_decisions, jamais un PATCH libre.

`approved_constats` → **vue** `admin_constat_queue` joignant le maître, B accepté et sa révision confirmée ; inclut provenance et décision éventuelle. API retourne ownerUid/sourceMasterPath et IDs compatibles, sans maintenir une seconde copie modifiable. Les champs mirroredAt/backendSchemaVersion seront conservés dans la provenance de l'import futur si nécessaire, pas inventés lors de cette tâche.

Contraintes et index :

- UNIQUE partiel `(owner_uid, client_request_id)` si non NULL ; pas d'unicité globale imposée sur reference_number avant analyse des données. L'API référence toujours owner/id pour éviter les collisions des IDs imbriqués.
- Coordonnées toutes deux NULL ou présentes, latitude [-90,90], longitude [-180,180], valeurs finies ; accident_at facultatif en brouillon, validé à soumission. Pas de PostGIS initialement ; B-tree temporels suffisent aux vues actuelles.
- Index constats `(owner_uid, created_at DESC, id)`, `(status, approval_status, admin_review_status, submitted_at, owner_uid, id)` ; parties `(user_uid, side, owner_uid, constat_id)` pour la boîte B.
- UNIQUE partiel `(C) WHERE resolved_at IS NULL` dans corrections ; dates résolution/auteur ensemble, résolution après demande. Index workflow_events `(owner_uid, constat_id, created_at, id)` et `(insurance_request_id, created_at)`.
- Chaque FK fréquemment jointe/supprimée reçoit son index côté enfant ; pas d'index redondant avec le préfixe d'une PK existante. La génération DDL explicitera chaque index, y compris reviewed_by, profils/scans et liens assurance.

## 3. Formulaire officiel et circonstances

| Table | Colonnes proposées et clés |
|---|---|
| `official_forms` | `C PK/FK constats`, `schema_version integer`, `has_injuries, has_other_material_damage boolean`, `sketch JSONB` (points x/y/startsStroke validés et bornés), `complementary JSONB`, T. |
| `official_form_parties` | `(C, side) PK/FK constat_parties`, `driver_first_name, driver_last_name, driver_full_name, driver_address, license_number`, `license_issue_date date`, `insured_first_name, insured_last_name, insured_address, insured_phone_number, insured_profession`, `plate_number, brand, vehicle_type_or_model, coming_from, going_to, company_name, insurance_number, agency`, `insurance_valid_from, insurance_valid_to date`, `initial_impact_x?, initial_impact_y? double precision`, `apparent_damage, observations`, `signature JSONB`, `owner_details JSONB`, T. FK C vers official_forms. |
| `circumstances` | `code PK`, `sort_order integer UNIQUE`, `label_fr`. Référentiel des 17 codes officialCircumstanceIds ; pas de seed appliqué. |
| `constat_party_circumstances` | `(C, side, circumstance_code) PK`, `(C, side) FK official_form_parties`, `circumstance_code FK circumstances`. Pas de doublon de case cochée. |
| `constat_witnesses` | `(C, position integer) PK`, `C FK official_forms`, `name, address, phone_number`, `passenger_of` CHECK none/A/B (none par défaut, conforme à Witness.fromJson), position >=0. |

Le formulaire est un document déclaratif, distinct du profil courant : conserver ses valeurs même si un conducteur change ensuite d'adresse. Les signatures/croquis sont des tracés déclaratifs existants ; aucune prétention de signature cryptographique.

`complementary` est JSONB versionné car sous-document imbriqué, rarement filtré : detailedAccidentCircumstances, injuredPeople, otherMaterialDamageDetails, policeIntervened, hasGardeNationaleReport, hasPoliceReport, authorityStation/type/reportNumber, isHabitualDriver/isEmployeeOfInsured, driverDateOfBirth/driverCapacity, usualGarage/tripPurpose/expertiseGarage/expertisePhone/expertiseAvailableAt, isStolenVehicle/isPledgedVehicle/isHeavyVehicle/collidedWithOtherVehicle, creditorOrganization/loadedWeight/otherVehicleRegistration, specialVehicleDetails/specialInsuranceCompany/specialInsurancePolicy, otherDamageOwnerName/address, declarationPlace/date, insuredSignature, habitualDriverDetails/expertiseDetails. Validation stricte de schemaVersion, types, tailles et auteurs côté API. Si ces champs deviennent des critères métier fréquents, les extraire alors en colonnes ; ne pas les perdre au port.

## 4. Scans, fichiers et IA

| Table | Colonnes proposées et clés |
|---|---|
| `document_scans` | `(owner_uid FK users, id) PK`, `scan_type` CHECK insurance/carte_grise/driver_license/vehicle_photo/other, `processing_status` CHECK pending/processing/completed/failed, `upload_status` CHECK local/uploading/uploaded/failed, `source`, `notes, error_code`, `processed_at? timestamptz`, `file_id? FK evidence_files`, `legacy_file_url?, legacy_thumbnail_url?, legacy_cloudinary_public_id?`, T. Ne pas activer les anciennes URLs comme accès public. |
| `evidence_files` | `id uuid PK`, `owner_uid FK users`, `storage_provider` CHECK local/firebase/legacy, `storage_key UNIQUE`, `sha256 char(64)`, `byte_length bigint >0`, `content_type`, `evidence_version integer`, `state` CHECK staging/ready/quarantined, `created_at timestamptz`. UNIQUE `(owner_uid,id)` pour FK composite du scan garantissant l'appartenance. Référence Firebase = provenance d'import ultérieur, jamais accès Firebase déclenché par TASK 1. |
| `constat_scan_links` | `(C, scan_id, purpose) PK`, `C FK constats`, `S FK document_scans` (owner commun), `purpose` CHECK photo/supporting_document, `position integer >=0`, `linked_revision integer`, `created_at timestamptz`. UNIQUE `(C,purpose,position)`, FK révision. Le brouillon non soumis utilise révision 0 créée avec le constat. |
| `scan_profile_links` | `S PK/FK document_scans`, `driver_profile_id?, vehicle_profile_id?, insurance_profile_id?` FK composites de même propriétaire ; exactement un non NULL. Remplace relatedProfileType/relatedProfileId sans FK polymorphe non vérifiable. |
| `ai_analyses` | `id uuid PK`, `S FK document_scans`, `kind` CHECK document/damage, `request_id?`, `status` CHECK pending/processing/completed/failed, `engine, model_name?, model_version?, contract_version`, `confidence?, quality_score? numeric`, `processing_ms? integer >=0`, `raw_text? text`, `extracted_fields JSONB`, `field_confidence JSONB`, `warnings JSONB`, `result JSONB`, `error_code`, `started_at?, completed_at? timestamptz`, `created_at timestamptz`. |

Scan → fichier : FK `(owner_uid,file_id)` vers evidence_files pour empêcher la référence au fichier d'autrui. Index `(owner_uid, created_at DESC, id)` sur scans, `(owner_uid,scan_id,created_at DESC)` sur analyses, `(status,created_at)` pour analyses en cours et `(state,created_at)` sur fichiers à réconcilier ; `(owner_uid,scan_id)` sur liens de constats. Confiances selon le contrat stocké (fraction 0..1 ou pourcentage explicitement identifié), ne pas convertir silencieusement.

Les snapshots de preuve sont générés depuis ces tables et gelés dans constat_revisions ; SHA-256/longueur/MIME sont vérifiés par serveur. Le contrôle de 20 photos et 8 MiB/photo porte sur le manifeste et les fichiers, pas seulement sur JSON. Métadonnées dommage : confidence, damageDetected, imagesCount/detectedImagesCount/totalDetections, results/détections/classes/bounding boxes/panel/severity/reviewRequired, costEstimation/options/montants/devise/source/warnings et analysisStatus. Garder la réponse filtrée/versionnée dans result, sans liens éphémères ni chemins locaux. Les réponses actuelles peuvent omettre model_version ou request_id : NULL signifie inconnu, aucune provenance inventée. Les analyses historiques/estimations ne deviennent pas automatiquement des décisions humaines.

`localFilePath`, cache d'images et état réseau du téléphone restent locaux. Les trois documents de profil fixes sont conservés comme pointeurs principaux ; l'IA peut enregistrer plusieurs tentatives par scan sans écraser le profil confirmé. Les originaux existent indépendamment du succès de l'IA.

## 5. Notifications et infrastructure nouvelle

| Table | Colonnes proposées et clés |
|---|---|
| `notifications` | `(recipient_uid FK users, id) PK`, `type, title, body`, `C?` FK constats, `insurance_request_id?` FK demandes, `event_id? FK workflow_events`, `cycle? integer`, `read_at? timestamptz`, `created_at timestamptz`. UNIQUE `(recipient_uid,event_id)` quand événement présent. |
| `auth_credentials` | `user_uid PK/FK users`, `password_hash` encodé Argon2id, `password_changed_at timestamptz`. Jamais mot de passe brut. |
| `auth_sessions` | `id uuid PK`, `user_uid FK users`, `refresh_hash UNIQUE`, `family_id uuid`, `replaced_by? FK auth_sessions`, `expires_at, created_at timestamptz`, `revoked_at?, mfa_verified_at?, auth_time? timestamptz`, `auth_version integer`. Rotation et révocation famille à réutilisation. |
| `auth_action_tokens` | `id uuid PK`, `user_uid FK users`, `purpose` CHECK verify_email/reset_password, `token_hash UNIQUE`, `expires_at, created_at timestamptz`, `consumed_at? timestamptz`. |
| `admin_mfa_factors` | `id uuid PK`, `user_uid FK users`, `secret_ciphertext bytea`, `key_version`, `confirmed_at?, revoked_at? timestamptz`, `last_accepted_step? bigint`, `created_at timestamptz`. Clé de chiffrement hors DB/source. |
| `admin_mfa_recovery_codes` | `(factor_id FK admin_mfa_factors, id uuid) PK`, `code_hash`, `used_at? timestamptz`, `created_at timestamptz`. Utilisation atomique unique ; codes bruts jamais stockés. |
| `api_idempotency` | `id uuid PK`, `actor_uid FK users`, `operation, request_key`, `request_sha256 char(64)`, `C? FK constats`, `response_status integer`, `response_body JSONB` sans secret, `created_at timestamptz`, `expires_at? timestamptz`, UNIQUE `(actor_uid,operation,request_key)`. Résultat de soumission conservé autant que le dossier ; pas de TTL court permettant un doublon tardif. |
| `outbox_events` | `id uuid PK`, `deduplication_key UNIQUE`, `event_type`, `payload JSONB` sans token, `status` CHECK pending/processing/completed/failed, `attempts integer >=0`, `available_at timestamptz`, `lease_until?, completed_at? timestamptz`, `last_error_code`, `created_at timestamptz`. Worker récupère les leases expirés et déduplique les effets. |

Index notifications `(recipient_uid,created_at DESC,id)` et partiel `(recipient_uid,created_at DESC) WHERE read_at IS NULL`. Marquage de lecture exclusivement destinataire ; ID existant préservé, nouveaux événements de correction identifiés par cycle pour résoudre le défaut unread connu. C'est une amélioration proposée à valider. Index sessions `(user_uid,expires_at)` et `(family_id)`, tokens `(expires_at)`, outbox partiel `(available_at,id) WHERE status IN ('pending','failed')`, plus `(lease_until) WHERE status='processing'`. Pas de table SQL obligatoire pour les brouillons Hive non synchronisés : le serveur connaît les constats draft, le téléphone garde sa machine de récupération.

## 6. Transitions et invariants obligatoires

| État source → cible | Acteur et préconditions |
|---|---|
| création → draft/none | A authentifié ; owner/id/clientRequestId contrôlés, aucune décision/confirmation fournie par client. Supporter l'équivalent de création submitted existant en passant par le service de soumission validé. |
| draft/none → submitted/none | A ; contenu/formulaire validés, révision figée, références de preuves durables. Le défaut de résolution B ne doit pas perdre une soumission déjà enregistrée. |
| submitted/none → submitted/pending | Système ; association assurance active, B existe et diffère de A ; affectation B + notification atomiques. Sinon conserver none et rendre la cause visible/réessayable. |
| submitted/pending → accepted | B assigné uniquement ; complétude/confirmation selon contrat courant, confirmed_by = B ; confirmer la révision exacte et rendre le dossier visible Admin dans le même commit. |
| submitted/pending → rejected | B assigné ; motif non vide, auteur/date ; pas de file Admin. Pas de réouverture libre. |
| submitted/pending → correction | B assigné ; motif, nouveau cycle immuable, une seule demande ouverte. Alias historique correction_requested lu et normalisé, pas second état actif. |
| submitted/correction → même état | A propriétaire ; édition des seuls champs A/communs autorisés, preuves liées à ce cycle ; données et confirmation B protégées. |
| submitted/correction → submitted/pending | A ; résolution du cycle ouvert, nouvelle révision confirmée A, remise à zéro contrôlée des marqueurs B obsolètes, nouvelle notification par cycle. |
| submitted/accepted + Admin NULL → approved/rejected | Administrateur rôle exact + MFA fraîche ; B confirmé, révision conforme ; décision/audit/notifications A et B dans une transaction. Rejected impose commentaire. |
| final → même décision | Replay identique seulement ; aucune deuxième décision et aucun doublon notification. Décision contraire = conflit. |
| demande assurance pending → approved/rejected | Admin + MFA ; vérifier ancien propriétaire/numéro et collision nouvelle association ; mutation utilisateur/profil/associations/demande/notification atomique. |

Le statut principal reste submitted après acceptation/rejet B ou décision Admin. Les champs auteur/horodatage doivent être cohérents et non fournis librement par le client. Des CHECK protègent les valeurs et cohérences d'une ligne ; les invariants multiligne relèvent du service transactionnel et de contraintes différées ciblées. Ne pas prétendre qu'une simple liste d'enums garantit le workflow. Aucun parcours de correction demandé par Admin ajouté : il n'est pas implémenté aujourd'hui.

## 7. Propriété et autorisation

- DB : axiora_owner NOLOGIN possède les objets ; axiora_app n'est ni propriétaire ni migrateur. CONNECT, USAGE du schéma métier puis privilèges précis par table/opération ; aucune création d'objets, extension, TRUNCATE, rôle ou base. Aucun accès SQL depuis Flutter/Angular.
- API : identité issue de la session validée, jamais d'un owner_uid fourni sans contrôle. A lit son historique/profils/scans ; B lit le constat qui lui est assigné et ses preuves référencées, sans accéder à tout le compte A. Les règles actuelles permettent à Admin+TOTP de lire les maîtres ; conserver ce besoin de lecture, tout en exigeant l'acceptation B pour revue/décision/preuves Admin selon le contrat evidence actuel.
- Le rôle admin et les états de workflow ne sont pas modifiables par un endpoint de profil. Les champs A/B/communs sont contrôlés par commande et état ; le backend génère timestamps/notifications et métadonnées de preuve.
- Credentials, facteurs MFA et sessions : aucune route générique de lecture. Journaux/audits append-only ; runtime sans UPDATE/DELETE de l'historique et des décisions. Révocation de session et déclassement admin pris en compte côté serveur.
- RLS n'est pas utilisée comme substitut aux contrôles de domaine. Une défense RLS additionnelle nécessiterait un contexte transactionnel correctement réinitialisé pour le pool et des tests propres ; pas de politique improvisée ici. Le rôle runtime reste une identité de serveur de confiance.
- JSONB limité aux snapshots/révisions immuables, réponses IA hétérogènes, dessins et déclaration complémentaire, payloads techniques bornés. Pas de JSONB pour PK/FK/statut/ACL/numéro assurance. Pas de GIN général initial ; ajouter seulement sur requêtes justifiées. [Types JSON PostgreSQL](https://www.postgresql.org/docs/18/datatype-json.html).

## Validation avant toute application ultérieure

Relire le dictionnaire et générer ensuite des migrations versionnées, hors exécution automatique. Sur une base de test jetable séparée et données synthétiques : vérifier contraintes composite propriétaire, course de double soumission, collision d'assurance, replay même/autre corps, mauvais acteur/absence MFA, lecture preuves outsider, crash stockage→commit, retry outbox, cycles de correction, snapshots figés, changement de session et restauration DB+fichiers. Rien de cela n'a été exécuté dans TASK 1.
