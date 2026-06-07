# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Timelapse est une app iOS SwiftUI (iPhone + iPad, bundle `com.timelapseapp.Timelapse`, cible iOS 26.5) qui reproduit l'effet « face montage » de photomosaic (repo de référence : `../photomosaic-master`) : on définit une **Personne** (nom + photos de référence), on sélectionne des photos sources, l'app reconnaît le visage de la personne dans chaque photo, aligne les visages (yeux à position fixe) et exporte un montage MP4 ou GIF (vitesse/ordre/cadrage réglables). UI en français, thème sombre forcé (`preferredColorScheme(.dark)`, accent orange).

Pas de SwiftPM/CocoaPods — tout passe par `Timelapse.xcodeproj` (scheme `Timelapse`). Le projet utilise des **groupes synchronisés** (`PBXFileSystemSynchronizedRootGroup`) : tout fichier créé sous `Timelapse/`, `TimelapseTests/` ou `TimelapseUITests/` est automatiquement inclus dans la cible correspondante. Info.plist est généré (`GENERATE_INFOPLIST_FILE`) : les permissions s'ajoutent via `INFOPLIST_KEY_*` dans le pbxproj.

## Commands

Depuis la racine du repo (`iOS/`), simulateur disponible ex. « iPhone 17 Pro » :

```sh
# Build
xcodebuild -project Timelapse.xcodeproj -scheme Timelapse \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build

# Tous les tests
xcodebuild -project Timelapse.xcodeproj -scheme Timelapse \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test -only-testing:TimelapseTests

# Un seul test (Swift Testing)
xcodebuild ... test -only-testing:TimelapseTests/FaceAlignmentTests/horizontalEyesLandAtTargets

# Reconversion du modèle CoreML (si besoin)
git clone --depth 1 https://github.com/otroshi/edgeface /tmp/edgeface
cd scripts && python3 -m venv .venv && .venv/bin/pip install torch coremltools timm
.venv/bin/python convert_edgeface.py   # → Timelapse/Resources/EdgeFace.mlpackage
```

## Architecture

Pipeline (porté de `photomosaic-master/face_montage.py` + `emosaic/faces.py`) :

1. **Détection** : `Services/FaceDetectionService.swift` — Vision (`VNDetectFaceLandmarksRequest`). Centres d'yeux = pupilles (repli : centroïde des régions), validés par plausibilité géométrique vs bounding box, avec retry ×3 (landmarks non-déterministes sur simulateur). Convention : coordonnées **pixels top-left**, yeux étiquetés anatomiquement (`subjectLeftEye` = à droite à l'écran).
2. **Alignement** : `Services/FaceAlignment.swift` — portage exact de `generate_aligned_face` (cv2.getRotationMatrix2D + offset imutils) en `CGAffineTransform`, warp Core Image (conjugué par des flips Y car CI est y-up). Test pivot : `FaceAlignmentTests` (les yeux doivent atterrir aux positions cibles).
3. **Reconnaissance** : `Services/FaceEmbeddingService.swift` (EdgeFace-XS CoreML, crop aligné 112×112 yeux à x 0.34/0.66 y 0.46 = template ArcFace, embedding 512D, moyenné sur 5 jitters) + `Services/FaceRecognitionService.swift` (cosinus vs prototype = moyenne L2-normalisée des refs ; seuil par défaut 0.45, marges mesurées : même personne ≈ 0.98, autre ≈ 0.10).
4. **Pipeline** : `Pipeline/FaceProcessingPipeline.swift` (actor, séquentiel, images ≤ 2048 px) ; seams injectables `SourceImageProvider`/`FaceDetector` (prod = PhotoKit/Vision, tests = fixtures/vérité terrain). L'analyse (détection + embeddings de TOUS les visages) se fait **à l'import** des sources et est persistée dans le TimeFace (`SourceFaceAnalysis`) ; le matching (`FaceProcessingPipeline.match`, pur) se recalcule au vol contre le prototype courant — la génération n'a plus que l'alignement/encodage à faire. `Pipeline/MontageBuilderViewModel.swift` (@Observable, phases, photos écartées avec raison).
5. **Export** : `Services/MontageExporter.swift` — MP4 (AVAssetWriter) et GIF (ImageIO, plafonné à 600 px), encodage en streaming, frames de preview 240 px.
6. **Persistance** : SwiftData (`Models/Person.swift`, `ReferenceFace.swift`) — refs stockées en JPEG ≤ 1280 px (`.externalStorage`), embeddings en `Data` via `Services/EmbeddingCodec.swift`. Prototype invalidé (`prototypeEmbedding = nil`) à chaque modification des refs.
7. **Photothèque** : sources via `PHPickerViewController` wrappé (`Views/Montage/SourcePhotoPickerView.swift`) avec `PHPickerConfiguration(photoLibrary: .shared())` pour obtenir `assetIdentifier` → `PHAsset.creationDate` (tri chronologique). Refs via `PhotosPicker`/Transferable (pas besoin de date).

Build settings notables : **Swift 6 strict** (`SWIFT_VERSION = 6.0`), `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` (tout type non annoté est MainActor — marquer `nonisolated` les services/structs de calcul, `@concurrent` les funcs lourdes) et `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY` (importer explicitement chaque module utilisé, ex. `import SwiftData` pour `.modelContainer`). Pièges Swift 6 rencontrés : le code CoreML généré (`EdgeFace`) hérite de l'isolation MainActor → utiliser `MLModel` directement dans les actors ; trailing closures + paramètres par défaut cassent l'inférence (`failed to produce diagnostic`) → typer la closure explicitement ; pas de fonction locale `async` capturant des objets non-Sendable (AVAssetWriter…) → la rendre synchrone et sortir les `await`.

## Pièges simulateur (tous gérés dans le code, ne pas « corriger »)

- **Vision** : `VNDetectFaceLandmarksRequest` échoue (« Could not create inference context ») → CPU forcé via `FaceDetectionService.configureComputeDevice` (`#if targetEnvironment(simulator)`).
- **Landmarks dégradés ET non-déterministes** sur simulateur (modèles CPU de repli) : d'où plausibilité + retry + pupilles. Sur appareil, les landmarks sont précis. Les tests qui dépendent de la précision Vision sont enveloppés dans `withKnownIssue(isIntermittent: true)` sur simulateur.
- **CoreML** : EdgeFace sort des **zéros** avec `computeUnits = .all` sur simulateur → `.cpuOnly` sous `#if targetEnvironment(simulator)` dans `FaceEmbeddingService`.
- `simctl privacy grant photos` ne fonctionne pas sur les runtimes récents (photolibraryd) — c'est pour ça que les tests E2E injectent images et détection au lieu de PhotoKit.

## Tests

`TimelapseTests/` utilise **Swift Testing** (`@Test`, `#expect`), pas XCTest. Fixtures : 7 images Caltech Faces dans `TimelapseTests/Fixtures/` (0001–0021 = personne A, 0022+ = personne B). `PipelineEndToEndTests` est hermétique et déterministe : yeux de vérité terrain pré-calculés par MTCNN (recalculables via facenet-pytorch dans `scripts/.venv`), exports copiés vers `/tmp/timelapse_e2e.{mp4,gif}` pour inspection visuelle. La validation finale de la qualité d'alignement se fait **sur appareil réel**.
