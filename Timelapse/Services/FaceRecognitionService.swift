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

nonisolated enum FaceRecognitionService {

    /// Parmi les visages candidats d'une photo, retourne celui qui ressemble
    /// le plus au prototype (meilleur score), ou nil si aucun candidat.
    /// Le seuil d'acceptation est appliqué par l'appelant (réglable).
    static func bestMatch(
        candidates: [(face: DetectedFace, embedding: [Float])],
        prototype: [Float]
    ) -> (face: DetectedFace, score: Float)? {
        candidates
            .map { (face: $0.face, score: EmbeddingCodec.cosineSimilarity($0.embedding, prototype)) }
            .max { $0.score < $1.score }
    }
}

/// Calcule les embeddings manquants des photos de référence d'une personne
/// et tient à jour son prototype. Lecture/écriture SwiftData sur le MainActor,
/// calcul lourd (décodage, Vision, CoreML) hors main.
@MainActor
enum PersonPrototypeBuilder {

    /// Retourne le prototype (décodé) de la personne, en recalculant ce qui manque.
    /// nil si aucune référence n'a de visage exploitable.
    @discardableResult
    static func updatePrototype(for person: Person) async -> [Float]? {
        for reference in person.references where reference.embedding == nil {
            guard let imageData = reference.imageData else { continue }
            if let embedding = await computeEmbedding(imageData: imageData) {
                reference.embedding = EmbeddingCodec.encode(embedding)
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

    /// Détecte le plus grand visage de l'image et calcule son embedding
    /// (équivalent extract_embeddings avec allow_single_face_per_photo=True).
    /// `@concurrent` : s'exécute sur l'executor global, jamais sur le main.
    @concurrent
    nonisolated static func computeEmbedding(imageData: Data) async -> [Float]? {
        guard let cgImage = ImageProcessing.cgImage(from: imageData),
              let faces = try? FaceDetectionService.detectFaces(in: cgImage),
              let largest = faces.max(by: {
                  $0.boundingBox.width * $0.boundingBox.height
                      < $1.boundingBox.width * $1.boundingBox.height
              })
        else { return nil }
        return try? await FaceEmbeddingService.shared.embedding(
            for: largest,
            in: CIImage(cgImage: cgImage)
        )
    }
}
