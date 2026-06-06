//
//  FaceRecognitionIntegrationTests.swift
//  TimelapseTests
//
//  Intégration détection + embedding + matching sur images réelles
//  (dataset Caltech Faces : 0001–0021 = personne A, 0022+ = personne B).
//  Valide la chaîne complète et calibre le seuil par défaut.
//

import Testing
import Foundation
import CoreGraphics
@testable import Timelapse

private final class BundleToken {}

struct FaceRecognitionIntegrationTests {

    private func fixtureData(_ name: String) throws -> Data {
        let bundle = Bundle(for: BundleToken.self)
        let url = try #require(bundle.url(forResource: name, withExtension: "jpg"))
        return try Data(contentsOf: url)
    }

    /// Embedding du plus grand visage d'une fixture (même chemin que l'app).
    private func embedding(_ name: String) async throws -> [Float] {
        let data = try fixtureData(name)
        // Même pré-traitement que l'import de références (orientation, ≤1280px)
        let jpeg = try #require(ImageProcessing.downscaledJPEG(from: data, maxPixelSize: 1280))
        return try #require(await PersonPrototypeBuilder.computeEmbedding(imageData: jpeg))
    }

    /// Sur simulateur, les landmarks Vision sont dégradés et non-déterministes
    /// (modèles CPU de repli) → assertions en withKnownIssue intermittent.
    /// Sur appareil, le test est strict.
    @Test func samePersonMatchesAndOtherPersonIsRejected() async throws {
        try await withSimulatorTolerance {
            // Personne A : prototype depuis 3 références
            let references = try await [
                embedding("image_0001"),
                embedding("image_0002"),
                embedding("image_0004"),
            ]
            let prototype = try #require(EmbeddingCodec.prototype(of: references))

            // Sources : 2 photos de A (dont une en extérieur), 2 photos de B
            let sameA1 = EmbeddingCodec.cosineSimilarity(try await embedding("image_0005"), prototype)
            let sameA2 = EmbeddingCodec.cosineSimilarity(try await embedding("image_0019"), prototype)
            let otherB1 = EmbeddingCodec.cosineSimilarity(try await embedding("image_0022"), prototype)
            let otherB2 = EmbeddingCodec.cosineSimilarity(try await embedding("image_0023"), prototype)

            let threshold = MontageSettings().matchThreshold

            #expect(sameA1 >= threshold, "personne A (0005) devrait matcher — score \(sameA1)")
            #expect(sameA2 >= threshold, "personne A (0019) devrait matcher — score \(sameA2)")
            #expect(otherB1 < threshold, "personne B (0022) devrait être écartée — score \(otherB1)")
            #expect(otherB2 < threshold, "personne B (0023) devrait être écartée — score \(otherB2)")
        }
    }

    @Test func detectionFindsSingleFaceWithEyes() async throws {
        try await withSimulatorTolerance {
            let data = try self.fixtureData("image_0001")
            let jpeg = try #require(ImageProcessing.downscaledJPEG(from: data, maxPixelSize: 1280))
            let cgImage = try #require(ImageProcessing.cgImage(from: jpeg))
            let faces = try FaceDetectionService.detectFaces(in: cgImage)

            #expect(faces.count == 1)
            let face = try #require(faces.first)
            // Convention anatomique : œil gauche du sujet à droite à l'écran
            #expect(face.subjectLeftEye.x > face.subjectRightEye.x)
            // Les yeux sont dans la boîte du visage (marge de plausibilité)
            let box = face.boundingBox.insetBy(dx: -face.boundingBox.width * 0.15,
                                               dy: -face.boundingBox.height * 0.15)
            #expect(box.contains(face.subjectLeftEye))
            #expect(box.contains(face.subjectRightEye))
        }
    }

    /// Strict sur appareil ; tolère les échecs intermittents sur simulateur.
    private func withSimulatorTolerance(_ body: @escaping () async throws -> Void) async throws {
        #if targetEnvironment(simulator)
        await withKnownIssue("landmarks Vision dégradés/non-déterministes sur simulateur", isIntermittent: true) {
            try await body()
        }
        #else
        try await body()
        #endif
    }
}
