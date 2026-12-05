# Design System AXIORA V2

AXIORA associe un accueil et des surfaces de capture Midnight Navy à des parcours de saisie Light Clean. Les décisions, les résultats et les données de dossier restent lisibles en dehors du décor automobile.

| Groupe | Tokens | Usage |
|---|---|---|
| Fonds premium | Midnight Navy `#0B1226`, Deep Navy `#080F20`, Deep Blue `#0F2E6E` | Accueil, identité, assurance et inspection |
| Action | Electric Blue `#2563EB`, Bright Blue `#0052FF` | Actions et accent graphique |
| IA | Cyan `#06D6F0`, violet `#8B5CF6` | Cadres et accents sur fond sombre |
| Clair | Cloud White `#F5F7FB`, blanc `#FFFFFF`, bordure `#E2E8F0` | Formulaires, contenu et séparation |
| Texte | `#0F172A`, `#64748B`, variante renforcée `#53647C` | Titres et texte secondaire |
| Texte sombre | `#F8FAFC`, `#A8B8D0` | Texte sur surfaces premium |
| Statut | `#15803D`, `#B45309`, `#DC2626` | Succès, attente et erreur avec libellé et icône |
| Parties | A `#2563EB`, B `#EA580C` | Identification avec lettres A et B |

Inter 4.1 est embarquée en 400, 500, 600 et 700. Noto Sans Arabic 2.013 est embarquée comme police de secours. L’échelle des titres utilise 32/40, 28/36, 24/32, 20/28 et 18/24. Le texte courant utilise 16/24 ou 14/20 et la légende 12/16.

`AppSpacing` centralise les marges usuelles. `AppRadius` définit 12 pour les champs, 14 pour les actions, 16 ou 20 pour les surfaces, 24 pour le hero et un rayon plein pour les badges. Les contrôles communs visent 48 px logiques. Les champs utilisent `AppTextInput` ou les widgets Material 3 thémés, avec label persistant et validation existante.

`SectionCard` structure les groupes de données. `AppBadge` accepte une icône explicite. `AppPageScaffold` concentre la navigation haute, le défilement et la progression du constat. `AutomotiveArtwork` sert la seule illustration automobile embarquée. `AxioraReveal` applique l’entrée brève aux contenus décoratifs et aux confirmations.

Les thèmes restent sous `lib/app/theme/`. Les composants partagés résident dans `lib/core/widgets/`. Les variantes métier et les libellés s’appuient sur les valeurs et les états réels. Les contrastes de base sont testés automatiquement.
