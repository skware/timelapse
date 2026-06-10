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

    /// Analyse les photos sources (détection + embeddings de TOUS les visages,
    /// géométries normalisées) — fait une seule fois, à l'import. Le matching
    /// se fait ensuite via `match` sans recharger ni re-détecter.
    func analyzeSources(
        _ sources: [SourcePhoto],
        imageProvider: SourceImageProvider? = nil,
        faceDetector: FaceDetector? = nil,
        progress: @MainActor @Sendable @escaping (Int, Int) -> Void = { _, _ in }
    ) async -> [String: SourceFaceAnalysis] {
        let provider = imageProvider ?? PhotoKitImageProvider.make(
            identifiers: sources.map(\.id), maxPixelSize: Self.maxPixelSize
        )
        let detector: FaceDetector = faceDetector ?? { _, image in
            try FaceDetectionService.detectFaces(in: image)
        }

        var analyses: [String: SourceFaceAnalysis] = [:]
        for (index, source) in sources.enumerated() {
            await progress(index, sources.count)

            // analyse absente du dictionnaire = chargement impossible
            guard let cgImage = await provider(source.id) else { continue }

            let detected = (try? detector(source.id, cgImage)) ?? []
            let ciImage = CIImage(cgImage: cgImage)
            let width = CGFloat(cgImage.width)
            let height = CGFloat(cgImage.height)

            var faces: [AnalyzedFace] = []
            for face in detected {
                guard let embedding = try? await FaceEmbeddingService.shared.embedding(for: face, in: ciImage) else {
                    continue
                }
                let geometry = face.normalizedGeometry(imageWidth: width, imageHeight: height)
                faces.append(AnalyzedFace(geometry: geometry, embedding: EmbeddingCodec.encode(embedding)))
            }
            analyses[source.id] = SourceFaceAnalysis(faces: faces, aspectRatio: width / height)
        }
        await progress(sources.count, sources.count)
        return analyses
    }

    /// Matching pur (aucun chargement ni inférence) : confronte les analyses
    /// à l'identité de la personne et trie les photos en gardées/écartées.
    nonisolated static func match(
        sources: [SourcePhoto],
        identity: PersonIdentity,
        threshold: Float,
        minCentering: Double = 0
    ) -> ScanResult {
        var result = ScanResult()
        for source in sources {
            guard let analysis = source.analysis else {
                result.skipped.append(SkippedPhoto(id: source.id, reason: .loadFailed))
                continue
            }
            guard !analysis.faces.isEmpty else {
                result.skipped.append(SkippedPhoto(id: source.id, reason: .noFaceDetected))
                continue
            }
            guard let best = source.bestMatch(identity: identity) else {
                result.skipped.append(SkippedPhoto(id: source.id, reason: .noFaceDetected))
                continue
            }
            let isForced = source.forceInclude == true
            if !isForced && best.score < threshold {
                result.skipped.append(SkippedPhoto(id: source.id, reason: .noMatch(bestScore: best.score)))
            } else if !isForced && best.face.geometry.centeringScore < minCentering {
                result.skipped.append(SkippedPhoto(
                    id: source.id,
                    reason: .offCenter(score: best.face.geometry.centeringScore)
                ))
            } else {
                result.matched.append(MatchedPhoto(
                    source: source,
                    subjectLeftEye: best.face.geometry.subjectLeftEye,
                    subjectRightEye: best.face.geometry.subjectRightEye,
                    mouthCenter: best.face.geometry.mouthCenter,
                    score: best.score
                ))
            }
        }
        return result
    }
}
