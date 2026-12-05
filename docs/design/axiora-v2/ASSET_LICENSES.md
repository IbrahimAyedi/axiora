# Assets AXIORA V2

| Asset et chemin sous `smart_constat/` | Origine et auteur | Licence et attribution | Taille et transformation | Utilisation |
|---|---|---|---|---|
| `assets/images/axiora-automotive.webp` | Illustration originale générée avec ImageGen intégré pour AXIORA V2 | Conditions du service OpenAI. Aucun élément de marque ou filigrane incorporé | 29 544 octets. Redimensionnement à 1 000 × 563 et encodage WebP qualité 86 | Accueil, connexion, inscription |
| `assets/fonts/Inter-Regular.ttf`, `Inter-Medium.ttf`, `Inter-SemiBold.ttf`, `Inter-Bold.ttf` | Inter 4.1, Rasmus Andersson et contributeurs | SIL OFL 1.1. Texte embarqué dans `Inter-OFL.txt` | 411 640, 417 300, 419 744 et 420 428 octets. Fichiers TTF du paquet officiel extraits sans modification | Famille principale |
| `assets/fonts/NotoSansArabic-Regular.ttf` | Noto Sans Arabic 2.013, The Noto Project Authors | SIL OFL 1.1. Texte embarqué dans `NotoSansArabic-OFL.txt` | 234 892 octets. TTF hinted officiel extrait sans modification | Police de secours pour les valeurs arabes |
| `assets/images/logo.png` | Logo AXIORA préexistant | Asset du projet. Provenance initiale externe non documentée dans le workspace | 1 355 142 octets. Fichier intact, décodage à taille réduite dans les widgets | Splash, connexion et inscription |
| `assets/images/bg_auth_axiora.jpeg`, `bg_auth_dark.jpg`, `bg_splash_axiora.jpeg` | Fonds hérités | Assets préexistants. Provenance initiale externe non documentée dans le workspace | 113 274, 139 601 et 233 261 octets. Fichiers intacts | Premier fond utilisé dans la vérification e-mail. Les deux autres restent dans le bundle existant |
| `fonts/MaterialIcons-Regular.otf` dans le bundle Flutter | Google Material Design Icons, fourni par le SDK Flutter | Apache 2.0 | 1 645 184 octets bruts dans l’APK debug. Fichier fourni par le SDK | Iconographie native |

Sources des nouveaux assets et de l’iconographie. [Inter 4.1](https://github.com/rsms/inter/releases/tag/v4.1) · [Noto Sans Arabic 2.013](https://github.com/notofonts/arabic/releases/tag/NotoSansArabic-v2.013) · [Licence Material Icons](https://github.com/google/material-design-icons/blob/master/LICENSE) · [Conditions de service OpenAI](https://openai.com/policies/terms-of-use/)

## Prompt ImageGen intégré

> Use case: product-mockup. Original photographic mobile app hero asset only. Wide landscape composition, an unbranded elegant silver metallic automotive grand touring concept seen front three-quarter from low angle, in a midnight navy studio with restrained blue light tracing the silhouette and a faint floor reflection. The complete vehicle sits in the lower half, mostly centered slightly right; clean deep midnight navy upper background fades gracefully into #0B1226. Refined European insurance editorial photography, physically realistic, no cyberpunk, no human, no text, no license plate, no logo, no watermark, no UI.

Les captures de recette peuvent afficher ce même WebP comme fichier de test visuel. Les coordonnées, le score synthétique et les montants de la fixture restent dans le test Flutter. Les références externes d’animation servent à l’étude des formats. Le bundle contient zéro animation Rive ou Lottie et zéro modèle GLB.
