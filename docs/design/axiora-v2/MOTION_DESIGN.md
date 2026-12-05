# Motion Design AXIORA V2

| Surface | Déclencheur réel | Mouvement |
|---|---|---|
| Splash | Premier rendu puis résultat de session | Apparition du logo et changement d’état sans attente programmée |
| Accueil | Montage du hero | Opacité et décalage vertical de 8 px du visuel automobile |
| Connexion et inscription | Requête d’authentification réellement en cours | Indicateur dans l’action principale |
| Boutons | Interaction tactile, clavier ou souris | Feedback Material et transition de 150 ms |
| Stepper | Entrée sur l’étape courante | Apparition du segment actif. La position et le libellé restent explicites |
| OCR | Requête protégée par le garde existant | Balayage cyan indéterminé. Arrêt au retrait de la vue |
| Damage AI | Analyse ou envoi réel de la preuve | Balayage cyan et apparition du résultat reçu |
| Estimation | Montant recommandé disponible ou mis à jour | Apparition de la valeur exacte |
| Reconstitution | Sélection de l’objet dans l’éditeur | Contour bleu sur la sélection et outils à portée |
| Capture de signature | Ouverture par A ou B | Transition de route Material et surface de tracé dédiée |
| Succès et invitation | Retour positif du serveur | Apparition de la coche ou du code dans le dialogue privé |
| Détail et notifications | Événements présents ou première notification non lue | Révélation courte du suivi ou du nouvel élément |

Les durées centralisées sont 150 ms pour les micro-interactions, 240 ms pour la transition d’état, 360 ms pour l’entrée et 1 400 ms par trajet du faisceau. Les courbes de sortie utilisent `easeOutCubic`. Le balayage s’isole dans un `RepaintBoundary` et son contrôleur est libéré avec la vue. Les parcours restent interactifs pendant les animations de présentation.

`AppMotion` tient compte de `disableAnimations` et de `accessibleNavigation`. Les apparitions deviennent immédiates et le faisceau de traitement reste fixe. Les libellés de statut restent accessibles. Les contrôles Material du framework conservent leur navigation native.

Les capacités Flutter natives couvrent le besoin. Flutter Animate fournit des chaînes d’effets, Lottie exploite des animations JSON, Rive ajoute un moteur et Model Viewer dépend d’une vue Web pour GLB. La solution livrée utilise un WebP, des transitions Flutter et des animations à portée locale. [Flutter Animate](https://pub.dev/packages/flutter_animate) · [Lottie](https://pub.dev/packages/lottie) · [Rive](https://pub.dev/packages/rive) · [Model Viewer](https://pub.dev/packages/model_viewer_plus)
