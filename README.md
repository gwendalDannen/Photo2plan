# Photo2plan

Application macOS qui transforme des **photos ou une vidéo d'un bateau** en **plan naval exploitable** (sections, lignes d'eau, longitudinales, tableau de cotes, DXF).

## Pipeline

```
Photos/Vidéo ──▶ Photogrammétrie (RealityKit Object Capture) ──▶ Mesh USDZ
                     │
                     ▼
              Nettoyage mesh (MeshKit) ──▶ Mesh watertight débruité
                     │
                     ▼
        Extraction des courbes (HullGeometry) ──▶ Sections / waterlines / buttocks
                     │
                     ▼
              Lissage multi-sections (Fairing) ──▶ Plan « fair »
                     │
                     ▼
              Export (Export) ──▶ DXF · CSV (tableau de cotes) · OBJ
```

## Structure

| Module | Rôle |
|---|---|
| `Capture` | Import vidéo, extraction d'images clés nettes et variées (netteté de Laplace + détection de doublons) |
| `Photogrammetry` | Wrapper `PhotogrammetrySession` (RealityKit Object Capture) + import USDZ → `TriangleMesh` |
| `MeshKit` | Composantes connexes, débruitage bilatéral (préserve les arêtes vives), remplissage de trous |
| `HullGeometry` | Maillage, intersection mesh/plan, extraction des courbes navales (stations, lignes d'eau, longitudinales) |
| `Fairing` | Douglas-Peucker, ré-échantillonnage, lissage de Laplace, lissage multi-sections (cohérence entre stations) |
| `Export` | DXF ASCII (LWPOLYLINE, une couche par famille), tableau de cotes CSV |
| `BoatLibrary` | Fiches bateaux, travaux, recherche, persistance des médias et paquets portables HTML/JSON/ZIP |
| `BoatLibraryUI` | Vues et store partagés de la bibliothèque, sans dépendance à la photogrammétrie |
| `PhototoplanApp` | Application complète : pipeline, RealityView 3D, plans et bibliothèque |
| `BaseDeBateauxApp` | Cible technique conservée pour **Le Port**, application autonome limitée à la bibliothèque, aux travaux et aux exports |

## Application autonome sans photogrammétrie

Le projet produit deux applications qui partagent le même code de bibliothèque :

- **Photo2plan** : application complète avec capture, photogrammétrie, maillage et plans ;
- **Le Port** : application autonome qui ouvre directement les fiches, les travaux, les devis, les photos et les exports, sans initialiser ni lier les modules de capture ou de photogrammétrie.

Par défaut, les deux applications utilisent le même dossier de données dans `Application Support/Phototoplan/BoatLibrary`. Elles partagent aussi l'emplacement personnalisé choisi dans le panneau **Emplacement de la base** : une fiche créée dans l'une est donc disponible dans l'autre.

```bash
swift run Photo2plan      # application complète
swift run LePort          # Le Port — bibliothèque seule
```

Pour produire les bundles macOS signés pour usage local :

```bash
scripts/build-app.sh                 # Photo2plan.app complet
scripts/build-le-port.sh             # Le Port.app autonome
```

Le script autonome compile uniquement la cible technique `BaseDeBateauxApp`, `BoatLibraryUI` et `BoatLibrary`. Il ne compile ni `Capture`, ni `Photogrammetry`, ni `RealityKit`. Le nom visible est **Le Port** ; la cible, l'identifiant de bundle et les chemins historiques sont conservés pour compatibilité.

## Le Port

L'entrée **Le Port** dans la barre latérale ouvre une bibliothèque locale indépendante du pipeline de photogrammétrie :

- créer et modifier une fiche avec nom, type, constructeur, année, longueur, localisation, description et tags ;
- créer un onglet par travail avec date, titre et description des interventions exécutées ;
- trier les travaux du plus récent au plus ancien, ou inverser l'ordre chronologique ;
- attacher plusieurs photos, devis et documents à chaque travail, avec import multiple et légendes ;
- importer plusieurs photos, vidéos, modèles 3D (USDZ, OBJ, STL, etc.), plans (PDF, DXF, etc.) ou autres fichiers ;
- choisir la détection automatique du type ou forcer une famille lors de l'import ;
- créer, renommer et supprimer des dossiers de classement dans chaque fiche, déplacer les médias vers un dossier ou vers « Sans dossier » sans perdre les fichiers ;
- retrouver les médias avec des onglets Photos/Vidéos/Modèles 3D/Plans/Autres, une recherche locale, plusieurs tris et les affichages Icônes, Liste ou Galerie ;
- lors de l'enregistrement ou du rattachement d'un projet Photo2plan, classer automatiquement les fichiers dans « Photos — Photogrammétrie », « Vidéos — Photogrammétrie », « Modèles 3D — Photogrammétrie », « Plans — Photogrammétrie » et « Documents — Photogrammétrie » ;
- rechercher dans les fiches, travaux, tags, descriptions, dossiers, légendes et noms de fichiers, sans tenir compte de la casse ou des accents ;
- filtrer les bateaux par famille de média, afficher les vignettes photo et ouvrir chaque fichier avec son application macOS.

Par défaut, les fichiers importés sont **copiés** (les originaux ne sont pas modifiés) dans `~/Library/Application Support/Phototoplan/BoatLibrary/Media` — chemin historique conservé pour retrouver les bibliothèques existantes. Les fichiers d'un travail sont isolés dans `Media/<bateau>/Works/<travail>/`. Les dossiers de classement sont des métadonnées de la fiche : déplacer un média ne déplace pas sa copie interne et ne touche jamais à l'original ; les dossiers sont matérialisés dans les exports. L'index `boats.json` se trouve dans le même dossier. La bibliothèque fonctionne sans compte ni service réseau et les copies sont supprimées avec la fiche, le travail ou le média après confirmation.

### Choisir l'emplacement de la base

Cliquez sur **Emplacement de la base** en bas de la bibliothèque, puis sur **Choisir un dossier…**. Après confirmation, l'application :

1. copie `boats.json` et tout le dossier `Media`, y compris les fichiers des travaux, dans `<dossier choisi>/BaseDeBateaux` (nom technique historique) ;
2. valide le JSON et la présence de chaque média dans la copie ;
3. bascule sur cette copie et mémorise le chemin dans le signet partagé `Application Support/Phototoplan/BoatLibraryLocation.bookmark`.

L'ancien emplacement est conservé comme sauvegarde. Une destination non vide est refusée pour ne rien écraser, et un média manquant annule la bascule. La copie est asynchrone ; les imports, exports et modifications sont bloqués pendant l'opération. Ce réglage est commun à **Photo2plan** et **Le Port** ; évitez de modifier les mêmes fiches dans les deux applications simultanément.

### Exporter et partager une fiche

Le menu **Exporter** d'un bateau propose deux formats équivalents :

- **Archive ZIP…** pour transférer facilement une fiche et ses gros médias ;
- **Dossier autonome…** pour créer directement un dossier `.phototoplan`.

Chaque paquet contient `index.html`, `boat.json`, `LISEZMOI.txt`, le dossier `media/` et le dossier `works/` avec les photos, devis et documents de chaque travail. Les dossiers de classement des médias généraux sont conservés dans `media/`, dans le manifeste JSON et dans les sections de la page HTML. Un média manquant fait échouer l'export au lieu de produire un paquet incomplet. Le format version 2 ajoute les travaux tout en restant capable de lire les paquets version 1 ; les dossiers sont des métadonnées facultatives et les anciennes fiches restent lisibles.

**Sans Photo2plan**, le destinataire décompresse le ZIP si nécessaire puis ouvre `index.html` dans son navigateur. La page fonctionne hors ligne et présente toutes les informations, les travaux triés par date avec leurs descriptions et fichiers, les photos, les vidéos et les liens vers les modèles 3D et plans. Ces derniers restent à ouvrir avec un logiciel compatible avec leur format.

**Avec Photo2plan ou Le Port**, le destinataire clique sur **Importer une fiche…** dans la bibliothèque et sélectionne le ZIP, le dossier `.phototoplan` ou le dossier brut d'un projet Photo2plan contenant `projet.json`. Toutes les données et les médias sont réimportés sous un nouvel identifiant de fiche : aucun bateau existant n'est écrasé. Dans un projet brut, les photos, vidéos, modèles 3D, plans/cotes et documents sont automatiquement rangés dans leurs dossiers « Photogrammétrie ». Les chemins dangereux et les liens symboliques des archives et projets sont refusés.

## Prérequis

- macOS 15+
- Xcode 15+ (outils Swift 5.9)
- Apple Silicon recommandé : Object Capture en qualité `.full` l'exige pour de meilleurs résultats

## Compilation

```bash
swift build
swift test
swift run Photo2plan
swift run LePort
```

Pour obtenir un vrai bundle `.app` (icône, Info.plist, distribution), ouvrez `Package.swift` dans Xcode : `File > Open…`, puis ajoutez une cible macOS au projet.

## État actuel (squelette fonctionnel)

- ✅ Pipeline complet câblé de bout en bout
- ✅ Photogrammétrie via `PhotogrammetrySession` (photos importées ou images clés de vidéo) avec 4 niveaux de précision : Brouillon, Réduite, Standard, Complète
- ✅ Extraction d'images clés paramétrable : cadence (automatique ou 0,5–4 images/seconde) et nombre maximum d'images (20–600, 240 par défaut)
- ✅ Nettoyage mesh : composantes connexes + débruitage bilatéral + bouchage de trous
- ✅ Extraction des courbes navales par intersection mesh/plan
- ✅ Lissage multi-sections (base commune + lissage le long des stations)
- ✅ Exports DXF, CSV et OBJ + enregistrement du dossier de projet complet (images, USDZ, OBJ, DXF, CSV, métadonnées JSON)
- ✅ UI complète : sidebar avec avancement par étape, aperçu 3D du maillage (RealityView + MeshResource dynamique), plans 2D avec zoom/pan et légende, comparaison avant/après lissage, sélecteur de qualité photogrammétrie
- ✅ Le Port — base de données locale : fiches descriptives, médias typés, import asynchrone, recherche et filtres
- ✅ Chantiers datés par onglet : descriptions, tri chronologique réversible et multiples photos, devis et documents
- ✅ Export/réimport de fiches complètes avec travaux en dossier `.phototoplan` ou ZIP, avec page HTML autonome hors ligne
- ✅ Application **Le Port** autonome sans capture, photogrammétrie, maillage ou RealityKit, partageant les mêmes données
- ✅ Choix persistant de l'emplacement de la base avec copie validée, sauvegarde de l'ancien dossier et signet partagé
- ⏳ À venir : découpe interactive du mesh, PDF à l'échelle 1:1, développement de tôle, validation manuelle du repère naval (étrave/tableau arrière)

## Notes de conception

- **RealityKit Object Capture** : la session tourne dans une `Task` dédiée et publie ses événements via `AsyncStream` ; le modèle USDZ est converti en `TriangleMesh` via ModelIO.
- **Repère naval** : X = longueur (étrave → tableau arrière), Y = largeur, Z = hauteur.
- **Échelle** : Object Capture ne connaît pas l'échelle réelle ; une étape de calibration (longueur du bateau saisie par l'utilisateur) sera ajoutée pour produire des cotes en mètres.
- **Surfaces réfléchissantes** : les coques vernies génèrent des artefacts ; privilégier jour couvert ou mat diffuse.
