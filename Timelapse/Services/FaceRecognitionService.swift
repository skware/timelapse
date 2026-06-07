//
//  FaceRecognitionService.swift
//  Timelapse
//
//  Matching d'identité : similarité cosinus entre l'embedding d'un visage
//  candidat et le prototype d'une personne (moyenne L2-normalisée des
//  embeddings de ses références). Remplace le SVM pos/neg du pipeline Python.
//

import Foundation
import CoreGraphics
import CoreImage

/// Identité d'une personne pour le matching : prototype (moyenne L2-normalisée
/// des références) + embeddings individuels des références.
///
/// Le score d'un candidat = max(cosinus au prototype, meilleur cosinus à une
/// référence individuelle) : le prototype lisse le bruit quand les références
/// se ressemblent, le max par référence reconnaît chaque « époque » du visage
/// quand elles diffèrent (enfant/adulte, avant/après barbe…).
nonisolated struct PersonIdentity: Sendable, Equatable {
    let prototype: [Float]
    let referenceEmbeddings: [[Float]]

    func score(for embedding: [Float]) -> Float {
        var best = EmbeddingCodec.cosineSimilarity(embedding, prototype)
        for reference in referenceEmbeddings {
            best = max(best, EmbeddingCodec.cosineSimilarity(embedding, reference))
        }
        return best
    }
}

extension Person {
    /// Identité de matching depuis les données persistées (sans recalcul) —
    /// nil tant que le prototype n'a pas été construit.
    var identity: PersonIdentity? {
        guard let prototypeData = prototypeEmbedding else { return nil }
        return PersonIdentity(
            prototype: EmbeddingCodec.decode(prototypeData),
            referenceEmbeddings: references.compactMap { $0.embedding.map(EmbeddingCodec.decode) }
        )
    }
}

/// Calcule les embeddings manquants des photos de référence d'une personne
/// et tient à jour son prototype. Lecture/écriture SwiftData sur le MainActor,
/// calcul lourd (décodage, Vision, CoreML) hors main.
@MainActor
enum PersonPrototypeBuilder {

    /// Résultat d'analyse d'une photo de référence.
    nonisolated struct ReferenceAnalysis: Sendable {
        let embedding: [Float]
        let geometry: ReferenceFaceGeometry
    }

    /// Retourne le prototype (décodé) de la personne, en recalculant ce qui manque.
    /// nil si aucune référence n'a de visage exploitable.
    @discardableResult
    static func updatePrototype(for person: Person) async -> [Float]? {
        // embedding nil = jamais analysée (ou sans visage) ; embedding présent
        // mais géométrie absente/incomplète (bouche) = version antérieure → migrer.
        for reference in person.references
        where reference.embedding == nil
            || reference.faceGeometryData == nil
            || reference.faceGeometry?.mouthCenter == nil
            || reference.faceGeometry?.yawDegrees == nil {
            guard let imageData = reference.imageData else { continue }
            if let analysis = await analyzeReference(imageData: imageData) {
                reference.embedding = EmbeddingCodec.encode(analysis.embedding)
                reference.faceGeometry = analysis.geometry
            }
        }
        let embeddings = person.references.compactMap { ref in
            ref.embedding.map(EmbeddingCodec.decode)
        }
        guard let prototype = EmbeddingCodec.prototype(of: embeddings) else {
            person.prototypeEmbedding = nil
            return nil
        }
        person.prototypeEmbedding = EmbeddingCodec.encode(prototype)
        return prototype
    }

    /// Identité complète (prototype + références), en recalculant ce qui manque.
    static func identity(for person: Person) async -> PersonIdentity? {
        guard await updatePrototype(for: person) != nil else { return nil }
        return person.identity
    }

    /// Détecte le plus grand visage de l'image, calcule son embedding
    /// (équivalent extract_embeddings avec allow_single_face_per_photo=True)
    /// et sa géométrie normalisée (pour visualisation).
    /// `@concurrent` : s'exécute sur l'executor global, jamais sur le main.
    @concurrent
    nonisolated static func analyzeReference(imageData: Data) async -> ReferenceAnalysis? {
        guard let cgImage = ImageProcessing.cgImage(from: imageData),
              let faces = try? FaceDetectionService.detectFaces(in: cgImage),
              let largest = faces.max(by: {
                  $0.boundingBox.width * $0.boundingBox.height
                      < $1.boundingBox.width * $1.boundingBox.height
              }),
              let embedding = try? await FaceEmbeddingService.shared.embedding(
                  for: largest,
                  in: CIImage(cgImage: cgImage)
              )
        else { return nil }

        let geometry = largest.normalizedGeometry(
            imageWidth: CGFloat(cgImage.width),
            imageHeight: CGFloat(cgImage.height)
        )
        return ReferenceAnalysis(embedding: embedding, geometry: geometry)
    }

    /// Embedding seul (tests, prototypes ad hoc).
    nonisolated static func computeEmbedding(imageData: Data) async -> [Float]? {
        await analyzeReference(imageData: imageData)?.embedding
    }
}
