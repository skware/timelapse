//
//  FaceProcessingPipeline.swift
//  Timelapse
//
//  Phase de scan du montage : pour chaque photo source, détecte les visages,
//  calcule leurs embeddings, et matche contre le prototype de la personne.
//  Équivalent de la boucle principale de face_montage.py.
//
//  Traitement séquentiel (une image ≤ 2048 px en RAM à la fois) — Vision et
//  CoreML parallélisent déjà en interne.
//

import Foundation
import CoreImage
import Photos

/// Fournit le CGImage (.up, borné) d'une photo source par localIdentifier.
/// Production : PhotoKit ; tests : fixtures du bundle.
typealias SourceImageProvider = @Sendable (String) async -> CGImage?

/// Détection de visages d'une photo source. Production : Vision ;
/// tests : positions d'yeux de vérité terrain (Vision est non-déterministe
/// sur simulateur). L'identifiant permet aux tests de router par photo.
typealias FaceDetector = @Sendable (_ identifier: String, _ image: CGImage) throws -> [DetectedFace]

/// Provider PhotoKit standard.
nonisolated enum PhotoKitImageProvider {
    static func make(identifiers: [String], maxPixelSize: CGFloat) -> SourceImageProvider {
        let assets = ImageLoader.fetchAssets(localIdentifiers: identifiers)
        return { identifier in
            guard let asset = assets[identifier] else { return nil }
            return try? await ImageLoader.loadCGImage(asset: asset, maxPixelSize: maxPixelSize)
        }
    }
}

actor FaceProcessingPipeline {
    static let shared = FaceProcessingPipeline()

    /// Côté long maximal des images chargées pour l'analyse ET le rendu
    /// (les yeux étant stockés normalisés, les deux phases sont cohérentes).
    static let maxPixelSize: CGFloat = 2048

    struct ScanResult: Sendable {
        var matched: [MatchedPhoto] = []
        var skipped: [SkippedPhoto] = []
    }

    /// Scanne les photos sources et retourne celles où la personne est reconnue.
    func scan(
        sources: [SourcePhoto],
        prototype: [Float],
        threshold: Float,
        imageProvider: SourceImageProvider? = nil,
        faceDetector: FaceDetector? = nil,
        progress: @MainActor @Sendable @escaping (Int, Int) -> Void
    ) async -> ScanResult {
        let provider = imageProvider ?? PhotoKitImageProvider.make(
            identifiers: sources.map(\.id), maxPixelSize: Self.maxPixelSize
        )
        let detector: FaceDetector = faceDetector ?? { _, image in
            try FaceDetectionService.detectFaces(in: image)
        }
        var result = ScanResult()

        for (index, source) in sources.enumerated() {
            await progress(index, sources.count)

            guard let cgImage = await provider(source.id) else {
                result.skipped.append(SkippedPhoto(id: source.id, reason: .loadFailed))
                continue
            }

            let faces = (try? detector(source.id, cgImage)) ?? []
            guard !faces.isEmpty else {
                result.skipped.append(SkippedPhoto(id: source.id, reason: .noFaceDetected))
                continue
            }

            let ciImage = CIImage(cgImage: cgImage)
            var candidates: [(face: DetectedFace, embedding: [Float])] = []
            for face in faces {
                if let embedding = try? await FaceEmbeddingService.shared.embedding(for: face, in: ciImage) {
                    candidates.append((face, embedding))
                }
            }

            guard let best = FaceRecognitionService.bestMatch(candidates: candidates, prototype: prototype) else {
                result.skipped.append(SkippedPhoto(id: source.id, reason: .noFaceDetected))
                continue
            }

            if best.score >= threshold {
                let width = CGFloat(cgImage.width)
                let height = CGFloat(cgImage.height)
                result.matched.append(MatchedPhoto(
                    source: source,
                    subjectLeftEye: CGPoint(
                        x: best.face.subjectLeftEye.x / width,
                        y: best.face.subjectLeftEye.y / height
                    ),
                    subjectRightEye: CGPoint(
                        x: best.face.subjectRightEye.x / width,
                        y: best.face.subjectRightEye.y / height
                    ),
                    score: best.score
                ))
            } else {
                result.skipped.append(SkippedPhoto(id: source.id, reason: .noMatch(bestScore: best.score)))
            }
        }

        await progress(sources.count, sources.count)
        return result
    }
}
