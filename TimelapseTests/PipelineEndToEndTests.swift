//
//  PipelineEndToEndTests.swift
//  TimelapseTests
//
//  Bout en bout déterministe : prototype → scan (reconnaissance) → tri
//  chronologique → export MP4 et GIF. Les images viennent du bundle de test ;
//  les positions d'yeux sont une vérité terrain pré-calculée (MTCNN, voir
//  scripts/) car Vision est non-déterministe sur simulateur. La détection
//  Vision elle-même est couverte par FaceRecognitionIntegrationTests (souple
//  sur simulateur) et par la validation sur appareil.
//
//  Dataset Caltech Faces : 0001–0021 = personne A, 0022+ = personne B.
//

import Testing
import Foundation
import CoreGraphics
import CoreImage
import AVFoundation
@testable import Timelapse

private final class E2EToken {}

/// Yeux de vérité terrain (pixels top-left, images 896×592 du bundle),
/// au format (viewerLeft, viewerRight, boundingBox).
private let groundTruth: [String: DetectedFace] = {
    func face(_ vl: (CGFloat, CGFloat), _ vr: (CGFloat, CGFloat), _ box: (CGFloat, CGFloat, CGFloat, CGFloat)) -> DetectedFace {
        DetectedFace(
            boundingBox: CGRect(x: box.0, y: box.1, width: box.2 - box.0, height: box.3 - box.1),
            subjectLeftEye: CGPoint(x: vr.0, y: vr.1),   // anatomique gauche = viewer droite
            subjectRightEye: CGPoint(x: vl.0, y: vl.1)
        )
    }
    return [
        "image_0001": face((554.56, 282.35), (676.04, 281.22), (478.96, 144.86, 749.87, 501.16)),
        "image_0002": face((286.87, 295.78), (403.75, 296.80), (230.86, 172.49, 475.84, 502.31)),
        "image_0004": face((285.85, 320.57), (396.32, 320.29), (216.80, 195.01, 464.12, 517.24)),
        "image_0005": face((525.85, 297.38), (640.07, 294.92), (459.77, 173.21, 708.62, 496.59)),
        "image_0019": face((518.09, 269.81), (638.10, 271.58), (457.62, 140.39, 711.51, 477.48)),
        "image_0022": face((250.35, 276.23), (362.79, 281.59), (181.38, 146.60, 423.98, 454.28)),
        "image_0023": face((395.12, 273.56), (506.84, 277.75), (321.66, 143.10, 566.69, 457.65)),
    ]
}()

struct PipelineEndToEndTests {

    private static let referenceNames = ["image_0001", "image_0002", "image_0004"]
    // Sources : 2 photos de A (acceptées) + 2 de B (écartées)
    private static let sourceNames = ["image_0005", "image_0019", "image_0022", "image_0023"]

    private func fixtureCGImage(_ name: String) throws -> CGImage {
        let bundle = Bundle(for: E2EToken.self)
        let url = try #require(bundle.url(forResource: name, withExtension: "jpg"))
        let data = try Data(contentsOf: url)
        let jpeg = try #require(ImageProcessing.downscaledJPEG(from: data, maxPixelSize: 1280))
        return try #require(ImageProcessing.cgImage(from: jpeg))
    }

    @Test func scanSortAndExportMontage() async throws {
        // Prototype personne A (embeddings sur yeux de vérité terrain)
        var references: [[Float]] = []
        for name in Self.referenceNames {
            let image = try fixtureCGImage(name)
            let face = try #require(groundTruth[name])
            references.append(try await FaceEmbeddingService.shared.embedding(
                for: face, in: CIImage(cgImage: image)
            ))
        }
        let prototype = try #require(EmbeddingCodec.prototype(of: references))
        let identity = PersonIdentity(prototype: prototype, referenceEmbeddings: references)

        // Sources avec dates synthétiques décroissantes (teste le tri chronologique)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let sources = Self.sourceNames.enumerated().map { index, name in
            SourcePhoto(
                id: name,
                creationDate: baseDate.addingTimeInterval(TimeInterval(-index) * 86_400),
                selectionIndex: index
            )
        }

        var loadedImages: [String: CGImage] = [:]
        for name in Self.sourceNames {
            loadedImages[name] = try fixtureCGImage(name)
        }
        let images = loadedImages  // capture immuable (Swift 6 : pas de var capturée en concurrence)
        let provider: SourceImageProvider = { identifier in images[identifier] }
        let detector: FaceDetector = { identifier, _ in
            groundTruth[identifier].map { [$0] } ?? []
        }

        // Analyse (faite à l'import dans l'app) puis matching pur
        let settings = MontageSettings()
        let analyses = await FaceProcessingPipeline.shared.analyzeSources(
            sources,
            imageProvider: provider,
            faceDetector: detector
        )
        let analyzedSources = sources.map { source in
            var source = source
            source.analysis = analyses[source.id]
            return source
        }
        // Chaque photo a exactement 1 visage analysé
        #expect(analyzedSources.allSatisfy { $0.analysis?.faces.count == 1 })

        let scan = FaceProcessingPipeline.match(
            sources: analyzedSources,
            identity: identity,
            threshold: settings.matchThreshold
        )

        let report = "matched: \(scan.matched.map { "\($0.id)=\($0.score)" })\n"
            + "skipped: \(scan.skipped.map { "\($0.id): \($0.reason.label)" })"
        try? report.write(toFile: "/tmp/timelapse_e2e_scores.txt", atomically: true, encoding: .utf8)

        #expect(scan.matched.count == 2, "les 2 photos de A devraient matcher — \(report)")
        #expect(scan.skipped.count == 2, "les 2 photos de B devraient être écartées — \(report)")
        #expect(Set(scan.matched.map(\.id)) == ["image_0005", "image_0019"])
        for skipped in scan.skipped {
            if case .noMatch = skipped.reason {} else {
                Issue.record("raison d'écartement inattendue pour \(skipped.id): \(skipped.reason.label)")
            }
        }

        // Tri chronologique : les dates synthétiques sont inversées par rapport
        // à l'ordre de sélection → l'ordre doit s'inverser
        let ordered = MontageBuilderViewModel.ordered(scan.matched, order: .chronological)
        #expect(ordered.map(\.id) == ["image_0019", "image_0005"])
        let asSelected = MontageBuilderViewModel.ordered(scan.matched, order: .selection)
        #expect(asSelected.map(\.id) == ["image_0005", "image_0019"])

        // Export MP4
        var mp4Settings = settings
        mp4Settings.format = .mp4
        mp4Settings.fps = 2
        let mp4 = try await MontageExporter.shared.export(
            frames: ordered, settings: mp4Settings, imageProvider: provider
        ) { _, _ in }
        let mp4Size = try #require(
            try FileManager.default.attributesOfItem(atPath: mp4.url.path)[.size] as? Int
        )
        #expect(mp4Size > 5_000, "MP4 trop petit (\(mp4Size) octets)")
        #expect(mp4.previewFrames.count == ordered.count)

        // Export GIF
        var gifSettings = settings
        gifSettings.format = .gif
        gifSettings.fps = 2
        let gif = try await MontageExporter.shared.export(
            frames: ordered, settings: gifSettings, imageProvider: provider
        ) { _, _ in }
        let gifSize = try #require(
            try FileManager.default.attributesOfItem(atPath: gif.url.path)[.size] as? Int
        )
        #expect(gifSize > 5_000, "GIF trop petit (\(gifSize) octets)")

        // Export MP4 avec fondu enchaîné : même durée, frames intermédiaires
        var fadeSettings = mp4Settings
        fadeSettings.crossfade = true
        let faded = try await MontageExporter.shared.export(
            frames: ordered, settings: fadeSettings, imageProvider: provider
        ) { _, _ in }
        let asset = AVURLAsset(url: faded.url)
        let duration = try await asset.load(.duration).seconds
        let expected = Double(ordered.count) / fadeSettings.fps
        #expect(abs(duration - expected) < 0.05, "durée \(duration) ≠ \(expected)")
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let videoFPS = try await Double(track.load(.nominalFrameRate))
        #expect(videoFPS > fadeSettings.fps * 2, "fps vidéo \(videoFPS) — frames de fondu absentes")

        // Copies pour inspection visuelle manuelle
        try? FileManager.default.removeItem(atPath: "/tmp/timelapse_e2e.mp4")
        try? FileManager.default.removeItem(atPath: "/tmp/timelapse_e2e.gif")
        try? FileManager.default.removeItem(atPath: "/tmp/timelapse_e2e_fade.mp4")
        try? FileManager.default.copyItem(atPath: mp4.url.path, toPath: "/tmp/timelapse_e2e.mp4")
        try? FileManager.default.copyItem(atPath: gif.url.path, toPath: "/tmp/timelapse_e2e.gif")
        try? FileManager.default.copyItem(atPath: faded.url.path, toPath: "/tmp/timelapse_e2e_fade.mp4")
    }
}
