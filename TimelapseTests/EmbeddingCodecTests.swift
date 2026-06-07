//
//  EmbeddingCodecTests.swift
//  TimelapseTests
//

import Testing
import Foundation
@testable import Timelapse

struct EmbeddingCodecTests {

    @Test func roundTrip() {
        let vector: [Float] = (0..<512).map { Float($0) * 0.001 - 0.25 }
        let decoded = EmbeddingCodec.decode(EmbeddingCodec.encode(vector))
        #expect(decoded == vector)
    }

    @Test func l2Normalization() {
        let normalized = EmbeddingCodec.l2Normalized([3, 4])
        #expect(abs(normalized[0] - 0.6) < 1e-6)
        #expect(abs(normalized[1] - 0.8) < 1e-6)
        // Vecteur nul : inchangé, pas de NaN
        #expect(EmbeddingCodec.l2Normalized([0, 0]) == [0, 0])
    }

    @Test func cosineSimilarity() {
        #expect(abs(EmbeddingCodec.cosineSimilarity([1, 0], [1, 0]) - 1) < 1e-6)
        #expect(abs(EmbeddingCodec.cosineSimilarity([1, 0], [0, 1])) < 1e-6)
        #expect(abs(EmbeddingCodec.cosineSimilarity([1, 0], [-1, 0]) + 1) < 1e-6)
        // Tailles incompatibles → 0
        #expect(EmbeddingCodec.cosineSimilarity([1, 0], [1]) == 0)
    }

    @Test func prototypeIsNormalizedMean() {
        let proto = EmbeddingCodec.prototype(of: [[1, 0], [0, 1]])
        let expected: Float = 1 / Float(2).squareRoot()
        #expect(proto != nil)
        #expect(abs(proto![0] - expected) < 1e-6)
        #expect(abs(proto![1] - expected) < 1e-6)
        #expect(EmbeddingCodec.prototype(of: []) == nil)
    }

    /// Identité bimodale (ex. photos enfant ET adulte) : le score multi-
    /// références reconnaît chaque « époque » là où le prototype moyen seul
    /// serait médiocre partout.
    @Test func identityScoreTakesBestOfPrototypeAndReferences() {
        // Deux références orthogonales (visage très différent selon l'époque)
        let childhood: [Float] = [1, 0]
        let adulthood: [Float] = [0, 1]
        let identity = PersonIdentity(
            prototype: EmbeddingCodec.prototype(of: [childhood, adulthood])!,
            referenceEmbeddings: [childhood, adulthood]
        )

        // Candidat identique à l'époque "adulte" : prototype seul ≈ 0.707,
        // le max par référence doit donner 1.0
        let candidate: [Float] = [0, 1]
        #expect(abs(identity.score(for: candidate) - 1.0) < 1e-6)

        // Un imposteur éloigné des deux époques reste bas
        let impostor = EmbeddingCodec.l2Normalized([-1, -1])
        #expect(identity.score(for: impostor) < 0)

        // Sans références (prototype seul), on retombe sur le cosinus simple
        let prototypeOnly = PersonIdentity(prototype: childhood, referenceEmbeddings: [])
        #expect(abs(prototypeOnly.score(for: [1, 0]) - 1.0) < 1e-6)
    }
}
