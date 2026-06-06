//
//  EmbeddingCodec.swift
//  Timelapse
//
//  Sérialisation [Float] <-> Data pour stocker les embeddings en SwiftData,
//  + opérations vectorielles de base (normalisation L2, cosinus).
//

import Foundation
import Accelerate

nonisolated enum EmbeddingCodec {

    static func encode(_ values: [Float]) -> Data {
        values.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    static func decode(_ data: Data) -> [Float] {
        let count = data.count / MemoryLayout<Float>.stride
        var result = [Float](repeating: 0, count: count)
        _ = result.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return result
    }

    /// Normalisation L2. Retourne le vecteur inchangé si sa norme est ~0.
    static func l2Normalized(_ vector: [Float]) -> [Float] {
        let norm = sqrt(vDSP.sumOfSquares(vector))
        guard norm > 1e-10 else { return vector }
        return vDSP.divide(vector, norm)
    }

    /// Similarité cosinus (= produit scalaire si les vecteurs sont L2-normalisés).
    static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        let dot = vDSP.dot(a, b)
        let normA = sqrt(vDSP.sumOfSquares(a))
        let normB = sqrt(vDSP.sumOfSquares(b))
        guard normA > 1e-10, normB > 1e-10 else { return 0 }
        return dot / (normA * normB)
    }

    /// Moyenne L2-normalisée d'un ensemble d'embeddings (prototype d'identité).
    static func prototype(of embeddings: [[Float]]) -> [Float]? {
        guard let first = embeddings.first else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        for embedding in embeddings where embedding.count == first.count {
            vDSP.add(sum, embedding, result: &sum)
        }
        return l2Normalized(sum)
    }
}
