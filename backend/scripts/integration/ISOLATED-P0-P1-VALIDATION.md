# Validation PostgreSQL jetable autorisée

La cible autorisée et créée est exclusivement `127.0.0.1:55441/axiora_disposable_it`, dans `.local/disposable/cluster`. Identité, credentials DPAPI et preuves sont dans `.local/disposable`. Les cibles 5432, 55439 et 55440 restent interdites en écriture à cette campagne. Les anciens lanceurs SQL de 55439 restent bloqués.

Le provisioner exige répertoire absent, port libre, ancêtres sans ReparsePoint et identités protégées distinctes. Il refuse la cible déjà créée : aucun reset, teardown ou réinitialisation. Credentials propres générés localement, transmis à initdb par pipe mémoire Windows, conservés uniquement sous DPAPI avec ACL privée. Le cluster reste disponible pour inspection.

V001–V007 sont contrôlées par SHA-256 et inchangées. Le bootstrap neuf adapte en mémoire uniquement le verrou base/port de V007 ; le manifeste conserve les hashes original et exécuté. Aucun script historique n'est rejoué sur une base existante.

Depuis backend, les commandes dédiées sont :

```text
node scripts/integration/apply-disposable-v008.mjs --execute-disposable-v008
node scripts/integration/disposable-real.mjs --execute-disposable-real
node scripts/integration/disposable-certificate.mjs --verify-disposable
```

Elles vérifient chemin physique, system_identifier, marqueur, base, port, version et rôles. Le runner utilise Fastify inject, les vrais services/Auth et PostgreSQL avec axiora_app/axiora_auth, sans listener HTTP ni fixtures historiques. Chaque campagne crée de nouveaux comptes @axiora.invalid et un dossier Evidence propre au runId. Une erreur SQL ne permet ensuite que ROLLBACK sur la connexion concernée.

V008 : transaction, timeouts, historique/checksums, contrôle avant DDL, refus de table divergente, journalisation et refus de seconde application. ACL, FK, checks et immutabilité vérifiés sur le serveur réel. Le certificat relit les structures et confirme que tous les utilisateurs AXIORA de la cible sont synthétiques.

Les sql-results-*.json portent realPostgreSQL:true. Dernier résultat certifié : 20 scénarios PASS. Les échecs initiaux et fonctions de faute conditionnelles aux constats synthétiques sont conservés pour inspection. Aucun nettoyage automatique.

Evidence publie et vérifie sans remplacement avant ready/COMMIT. Aucun upload ne supprime de fichier final. Un rollback peut laisser un orphelin adopté seulement avec les mêmes octets. Un vrai processus interrompu avant enregistrement SQL teste la récupération. Les temporaires sont nettoyés en finally hors arrêt brutal. Sous Windows, Node ne fournit pas de flush portable des répertoires : aucune garantie absolue contre perte d'alimentation. Les originaux publiés sont immuables ; une autre image exige un nouveau scanId.

Correction A : endpoint atomique, nouvelle signature, ETag, nouvelle révision immutable, recapture issue de profils confirmés figée par id/timestamp, résolution du bon cycle, nouveau consentement B et notification transactionnelle. Rejeu persistant et journal Hive durable. Les tests Flutter utilisent un transport simulé, distinct de la campagne PostgreSQL.

Full Manual Test, déploiement sur 55440, Firebase, sauvegardes, comptes réels et Admin MFA/TOTP restent hors campagne. Une autorisation distincte est nécessaire pour préparer l'environnement manuel.
