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
}
