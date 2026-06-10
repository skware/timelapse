//
//  FaceDetectionService.swift
//  Timelapse
//
//  Détection de visages + centres d'yeux via Vision.
//  Toutes les sorties sont en PIXELS, repère TOP-LEFT (y vers le bas),
//  prêtes pour FaceAlignment (convention OpenCV du pipeline Python).
//
//  L'image fournie doit être orientée .up (voir ImageLoader).
//

import Vision
import CoreGraphics
import CoreML

/// Visage détecté. Les yeux sont étiquetés anatomiquement à partir de leur
/// position à l'écran (œil au plus petit x = œil DROIT du sujet) — robuste
/// quelle que soit la convention de Vision, pour des visages inclinés < 90°.
nonisolated struct DetectedFace: Sendable {
    /// Boîte englobante, pixels top-left.
    let boundingBox: CGRect
    /// Œil gauche anatomique (à droite à l'écran), pixels top-left.
    let subjectLeftEye: CGPoint
    /// Œil droit anatomique (à gauche à l'écran), pixels top-left.
    let subjectRightEye: CGPoint
    /// Bouche (centre + étendue), pixels top-left — nil si indisponible.
    var mouthCenter: CGPoint?
    var mouthSize: CGSize?
    /// Yaw Vision en degrés (0 = de face, positif = vers la gauche de l'image).
    var yawDegrees: Double?
    /// Qualité de capture Vision (0–1) : netteté, exposition, occlusion et
    /// pose agrégées — comparable entre photos d'une même personne.
    var captureQuality: Float?

    var eyesCenter: CGPoint {
        CGPoint(x: (subjectLeftEye.x + subjectRightEye.x) / 2,
                y: (subjectLeftEye.y + subjectRightEye.y) / 2)
    }

    /// Géométrie normalisée par les dimensions de l'image analysée.
    func normalizedGeometry(imageWidth: CGFloat, imageHeight: CGFloat) -> ReferenceFaceGeometry {
        ReferenceFaceGeometry(
            boundingBox: CGRect(
                x: boundingBox.minX / imageWidth,
                y: boundingBox.minY / imageHeight,
                width: boundingBox.width / imageWidth,
                height: boundingBox.height / imageHeight
            ),
            subjectLeftEye: CGPoint(x: subjectLeftEye.x / imageWidth,
                                    y: subjectLeftEye.y / imageHeight),
            subjectRightEye: CGPoint(x: subjectRightEye.x / imageWidth,
                                     y: subjectRightEye.y / imageHeight),
            mouthCenter: mouthCenter.map { CGPoint(x: $0.x / imageWidth, y: $0.y / imageHeight) },
            mouthSize: mouthSize.map { CGSize(width: $0.width / imageWidth, height: $0.height / imageHeight) },
            yawDegrees: yawDegrees,
            captureQuality: captureQuality
        )
    }
}

nonisolated enum FaceDetectionService {

    /// Détecte tous les visages avec leurs centres d'yeux.
    /// `image` doit être orientée .up.
    /// Les landmarks peuvent être non-déterministes et aberrants (simulateur
    /// surtout) : on retente jusqu'à 3 fois tant que des visages détectés
    /// n'ont pas de paire d'yeux plausible. Sur appareil, une seule passe.
    static func detectFaces(in image: CGImage) throws -> [DetectedFace] {
        let imageSize = CGSize(width: image.width, height: image.height)
        var best: [DetectedFace] = []
        var bestObservations: [VNFaceObservation] = []

        for _ in 0..<3 {
            let request = VNDetectFaceLandmarksRequest()
            configureComputeDevice(of: request)
            let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
            try handler.perform([request])

            let observations = request.results ?? []
            let plausible = observations.compactMap { observation in
                face(from: observation, imageSize: imageSize).map { (observation, $0) }
            }
            if plausible.count > best.count {
                best = plausible.map(\.1)
                bestObservations = plausible.map(\.0)
            }
            if best.count == observations.count { break }  // tous plausibles
        }

        // Qualité de capture (netteté/exposition/occlusion/pose agrégées,
        // 0–1) sur les visages retenus. Enrichissement optionnel : un échec
        // de cette requête n'invalide pas la détection.
        if !bestObservations.isEmpty {
            let qualityRequest = VNDetectFaceCaptureQualityRequest()
            configureComputeDevice(of: qualityRequest)
            qualityRequest.inputFaceObservations = bestObservations
            let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
            try? handler.perform([qualityRequest])
            for (index, observation) in (qualityRequest.results ?? []).enumerated()
            where index < best.count {
                best[index].captureQuality = observation.faceCaptureQuality
            }
        }
        return best
    }

    /// Sur simulateur, le GPU virtuel fait échouer Vision
    /// ("Could not create inference context") → forcer le CPU.
    static func configureComputeDevice(of request: VNRequest) {
        #if targetEnvironment(simulator)
        let cpu = MLComputeDevice.allComputeDevices.first { device in
            if case .cpu = device { return true }
            return false
        }
        if let cpu {
            request.setComputeDevice(cpu, for: .main)
            request.setComputeDevice(cpu, for: .postProcessing)
        }
        #endif
    }

    /// Convertit une observation Vision en DetectedFace (pixels top-left).
    /// Centres d'yeux : pupilles d'abord (plus précises), repli sur le
    /// centroïde des régions leftEye/rightEye (équivalent mean(axis=0) dlib).
    /// Chaque source est validée géométriquement contre la bounding box —
    /// les landmarks Vision peuvent être aberrants (surtout sur simulateur).
    static func face(from observation: VNFaceObservation, imageSize: CGSize) -> DetectedFace? {
        guard let landmarks = observation.landmarks else { return nil }
        let box = boundingBoxTopLeft(observation.boundingBox, imageSize: imageSize)

        func eyeCenter(_ region: VNFaceLandmarkRegion2D?) -> CGPoint? {
            // pointsInImage : pixels, repère Vision (origine en bas à gauche)
            guard let points = region?.pointsInImage(imageSize: imageSize), !points.isEmpty else {
                return nil
            }
            return centroidTopLeft(of: points, imageHeight: imageSize.height)
        }

        // Pupilles puis régions, première paire géométriquement plausible
        let sources: [(VNFaceLandmarkRegion2D?, VNFaceLandmarkRegion2D?)] = [
            (landmarks.leftPupil, landmarks.rightPupil),
            (landmarks.leftEye, landmarks.rightEye),
        ]
        for (left, right) in sources {
            guard let eyeA = eyeCenter(left), let eyeB = eyeCenter(right),
                  isPlausibleEyePair(eyeA, eyeB, in: box) else { continue }

            // Étiquetage anatomique par position écran (cf. doc du type).
            let viewerLeft = eyeA.x <= eyeB.x ? eyeA : eyeB
            let viewerRight = eyeA.x <= eyeB.x ? eyeB : eyeA

            // Bouche : centre + étendue des lèvres extérieures (si plausible)
            var mouthCenter: CGPoint?
            var mouthSize: CGSize?
            if let points = landmarks.outerLips?.pointsInImage(imageSize: imageSize), !points.isEmpty {
                let xs = points.map(\.x)
                let ys = points.map { imageSize.height - $0.y }  // top-left
                let center = CGPoint(x: xs.reduce(0, +) / CGFloat(points.count),
                                     y: ys.reduce(0, +) / CGFloat(points.count))
                let size = CGSize(width: (xs.max()! - xs.min()!), height: (ys.max()! - ys.min()!))
                let expanded = box.insetBy(dx: -box.width * 0.15, dy: -box.height * 0.15)
                if expanded.contains(center), size.width <= box.width {
                    mouthCenter = center
                    mouthSize = size
                }
            }

            return DetectedFace(
                boundingBox: box,
                subjectLeftEye: viewerRight,
                subjectRightEye: viewerLeft,
                mouthCenter: mouthCenter,
                mouthSize: mouthSize,
                yawDegrees: observation.yaw.map { $0.doubleValue * 180 / .pi }
            )
        }
        return nil
    }

    /// Une paire d'yeux est plausible si la distance inter-yeux est une
    /// fraction raisonnable de la largeur du visage et si les deux yeux
    /// sont dans (ou très près de) la bounding box.
    static func isPlausibleEyePair(_ eyeA: CGPoint, _ eyeB: CGPoint, in box: CGRect) -> Bool {
        guard box.width > 0 else { return false }
        let distance = hypot(eyeA.x - eyeB.x, eyeA.y - eyeB.y)
        guard distance >= box.width * 0.18, distance <= box.width * 0.8 else { return false }
        let expanded = box.insetBy(dx: -box.width * 0.15, dy: -box.height * 0.15)
        return expanded.contains(eyeA) && expanded.contains(eyeB)
    }

    /// Centroïde d'une région de points (équivalent du mean(axis=0) dlib),
    /// converti du repère Vision (y-up) vers top-left (y-down).
    static func centroidTopLeft(of points: [CGPoint], imageHeight: CGFloat) -> CGPoint {
        let sumX = points.reduce(0) { $0 + $1.x }
        let sumY = points.reduce(0) { $0 + $1.y }
        let count = CGFloat(points.count)
        return CGPoint(x: sumX / count, y: imageHeight - sumY / count)
    }

    /// Bounding box Vision (normalisée, origine bas-gauche) → pixels top-left.
    static func boundingBoxTopLeft(_ normalized: CGRect, imageSize: CGSize) -> CGRect {
        CGRect(
            x: normalized.origin.x * imageSize.width,
            y: (1 - normalized.origin.y - normalized.height) * imageSize.height,
            width: normalized.width * imageSize.width,
            height: normalized.height * imageSize.height
        )
    }
}
