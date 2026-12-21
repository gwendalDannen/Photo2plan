<p align="center">
  <img src="Resources/Logo/photo2plan-logo.png" alt="Photo2plan" width="440"/>
</p>

<h1 align="center">Photo2plan</h1>

<p align="center">
  <strong>De la vidéo d'un bateau à son plan de formes.</strong><br/>
  Photogrammétrie, tracé naval et plan de formes sur macOS —<br/>
  accompagnés du <strong>Port</strong>, le carnet de bord et la médiathèque des bateaux.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-15%2B-0A84FF" alt="macOS 15+"/>
  <img src="https://img.shields.io/badge/Swift-5.9-F05138" alt="Swift 5.9"/>
  <img src="https://img.shields.io/badge/RealityKit-Object_Capture-34C759" alt="RealityKit Object Capture"/>
  <img src="https://img.shields.io/badge/Export-DXF_·_CSV_·_OBJ_·_PDF-8E8E93" alt="Exports"/>
</p>

---

## ⛵ L'idée

Filmer une coque, et récupérer un **plan de formes exploitable** : couples, lignes d'eau,
longitudinales et diagonales, lissés et cotés, prêts à être exportés en DXF pour un CAO/DAO
ou en PDF pour le tracé.

**Photo2plan** enchaîne la capture, la reconstruction 3D et le tracé naval dans une seule
application macOS native (SwiftUI + SceneKit + RealityKit). **Le Port** range ensuite les
bateaux, leurs chantiers et leurs médias dans une bibliothèque locale, consultable et
partageable hors ligne.

## ✨ Fonctionnalités

### Photo2plan — du pixel au plan

- **Capture** : import de photos ou d'une vidéo, extraction d'images clés nettes et variées
  (cadence et nombre d'images réglables).
- **Photogrammétrie** : reconstruction 3D par *RealityKit Object Capture*, 4 niveaux de
  qualité, du brouillon à la qualité complète.
- **Maillage** : nettoyage (composantes connexes, débruitage qui préserve les arêtes vives,
  bouchage de trous), navigation 3D façon Rhino et **manipulateur (gizmo)** pour poser le
  repère naval (origine + droites).
- **Courbes navales** : extraction par intersection mesh/plan des **sections (couples)**,
  **lignes d'eau**, **longitudinales** et **diagonales** — chaque famille réglable de 0 à N.
- **Lissage « fair »** : lissage multi-sections à combinaison convexe (jamais de dépassement),
  lissage courbe par courbe et **moyennage** anti-bruit.
- **Plan de formes** : profil, demi-largeur et plan de couples à la même échelle, **diagonales
  à 45°** sur le plan de couples, option **demi-coque**, grille, cartouche et cotes.
- **Exports** : **DXF** (une couche par famille), **CSV** (tableau de cotes), **OBJ**, et
  **PDF** de la planche mise en page.

### Le Port — le carnet de bord

- **Fiches bateaux** : nom, type, constructeur, année, longueur, localisation, description, tags.
- **Chantiers datés** : un onglet par intervention, tri chronologique, photos, devis et documents.
- **Médiathèque** : photos, vidéos, modèles 3D (USDZ, OBJ, STL…), plans (PDF, DXF…) et documents,
  classés en dossiers, avec recherche plein texte (insensible à la casse et aux accents).
- **Partage hors ligne** : export d'une fiche en **ZIP** ou dossier `.phototoplan` avec une page
  `index.html` autonome, et ré-import sans écraser l'existant.
- **100 % local** : aucune compte, aucun service réseau ; emplacement de la base au choix.

## 🔁 Pipeline

```
Photos / Vidéo ──▶ Images clés (Capture) ──▶ Object Capture (Photogrammetry) ──▶ Maillage USDZ
                        │
                        ▼
                 Nettoyage (MeshKit) ──▶ Maillage sain
                        │
                        ▼
        Courbes navales (HullGeometry) ──▶ Sections · Lignes d'eau · Longitudinales · Diagonales
                        │
                        ▼
             Lissage & moyennage (Fairing) ──▶ Plan « fair »
                        │
                        ▼
                 Export (Export) ──▶ DXF · CSV · OBJ · PDF
```

## 🚀 Installation

**Prérequis** : macOS 15+, Xcode 15+ (Swift 5.9). Apple Silicon recommandé pour Object Capture
en qualité maximale.

```bash
git clone https://github.com/gwendalDannen/Phototoplan.git
cd Phototoplan
swift build          # compiler
swift test           # lancer les tests
swift run Photo2plan # l'application complète
swift run LePort     # Le Port (bibliothèque seule, sans photogrammétrie)
```

Pour générer les bundles `.app` signés pour usage local :

```bash
scripts/build-app.sh        # Photo2plan.app
scripts/build-le-port.sh    # Le Port.app
```

## 🗂️ Structure

| Module | Rôle |
|---|---|
| `Capture` | Import vidéo/photo et extraction d'images clés |
| `Photogrammetry` | `PhotogrammetrySession` (Object Capture) et import USDZ → maillage |
| `MeshKit` | Composantes connexes, débruitage bilatéral, remplissage de trous |
| `HullGeometry` | Maillage, intersection mesh/plan, extraction des courbes navales, gizmo |
| `Fairing` | Ré-échantillonnage, lissage convexe multi-sections, moyennage |
| `Export` | DXF, tableau de cotes CSV, planche PDF |
| `BoatLibrary` / `BoatLibraryUI` | Fiches, travaux, médias, recherche et vues de la bibliothèque |
| `PhototoplanApp` | Application complète **Photo2plan** |
| `BaseDeBateauxApp` | Application autonome **Le Port** (cible technique historique) |

## 🤝 Contribuer

Les contributions sont bienvenues. Le code est organisé en modules Swift Package indépendants
(`HullGeometry`, `Fairing`, `MeshKit`…), chacun couvert par des tests — `swift test` doit rester
vert avant toutepull request.

## 📄 Licence

Projet personnel de **Gwendal Dannen**. Les conditions de réutilisation seront précisées dans un
fichier `LICENSE`.

---

<p align="center">
  Fait avec ❤️ et beaucoup de courbes — <em>Photo2plan</em> & <em>Le Port</em>
</p>
