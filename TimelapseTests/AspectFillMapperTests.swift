//
//  AspectFillMapperTests.swift
//  TimelapseTests
//

import Testing
import Foundation
import CoreGraphics
@testable import Timelapse

struct AspectFillMapperTests {

    /// Image paysage 200×100 dans un conteneur carré 100×100 :
    /// échelle = 1 (remplit la hauteur), débord horizontal de 50 de chaque côté.
    @Test func landscapeImageInSquareContainer() {
        let frame = AspectFillMapper.imageFrame(
            imageSize: CGSize(width: 200, height: 100),
            containerSize: CGSize(width: 100, height: 100)
        )
        #expect(frame == CGRect(x: -50, y: 0, width: 200, height: 100))

        // Le centre normalisé (0.5, 0.5) tombe au centre du conteneur
        let center = AspectFillMapper.mapRect(
            CGRect(x: 0.5, y: 0.5, width: 0, height: 0),
            imageSize: CGSize(width: 200, height: 100),
            containerSize: CGSize(width: 100, height: 100)
        )
        #expect(center.origin == CGPoint(x: 50, y: 50))
    }

    /// Image portrait 100×200 dans 100×100 : débord vertical.
    @Test func portraitImageInSquareContainer() {
        let frame = AspectFillMapper.imageFrame(
            imageSize: CGSize(width: 100, height: 200),
            containerSize: CGSize(width: 100, height: 100)
        )
        #expect(frame == CGRect(x: 0, y: -50, width: 100, height: 200))
    }

    /// Rectangle normalisé mappé avec échelle ×2.
    @Test func rectMappingScales() {
        // image 100×50 dans conteneur 100×100 → échelle 2, frame (-50, 0, 200, 100)
        let mapped = AspectFillMapper.mapRect(
            CGRect(x: 0.25, y: 0.2, width: 0.5, height: 0.4),
            imageSize: CGSize(width: 100, height: 50),
            containerSize: CGSize(width: 100, height: 100)
        )
        #expect(mapped == CGRect(x: 0, y: 20, width: 100, height: 40))
    }

    @Test func degenerateImageSizeIsSafe() {
        let frame = AspectFillMapper.imageFrame(imageSize: .zero, containerSize: CGSize(width: 100, height: 100))
        #expect(frame == .zero)
    }

    /// Round-trip Codable de la géométrie persistée (avec bouche).
    @Test func referenceFaceGeometryRoundTrip() throws {
        let geometry = ReferenceFaceGeometry(
            boundingBox: CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.5),
            subjectLeftEye: CGPoint(x: 0.6, y: 0.35),
            subjectRightEye: CGPoint(x: 0.4, y: 0.36),
            mouthCenter: CGPoint(x: 0.5, y: 0.55),
            mouthSize: CGSize(width: 0.12, height: 0.05)
        )
        let data = try JSONEncoder().encode(geometry)
        let decoded = try JSONDecoder().decode(ReferenceFaceGeometry.self, from: data)
        #expect(decoded == geometry)

        // Les anciennes données (sans bouche) restent décodables
        let legacy = Data("""
        {"boundingBox":[[0.3,0.2],[0.4,0.5]],"subjectLeftEye":[0.6,0.35],"subjectRightEye":[0.4,0.36]}
        """.utf8)
        let decodedLegacy = try JSONDecoder().decode(ReferenceFaceGeometry.self, from: legacy)
        #expect(decodedLegacy.mouthCenter == nil)
    }

    /// Inclinaison : photo droite → 0°, yeux décalés verticalement → angle
    /// attendu, corrigé du ratio d'image.
    @Test func tiltDegreesComputation() {
        let level = ReferenceFaceGeometry(
            boundingBox: .zero,
            subjectLeftEye: CGPoint(x: 0.6, y: 0.4),
            subjectRightEye: CGPoint(x: 0.4, y: 0.4)
        )
        #expect(abs(level.tiltDegrees(imageAspectRatio: 1.5)) < 1e-9)

        // Image carrée : dx = 0.2, dy = 0.2 → 45°
        let tilted = ReferenceFaceGeometry(
            boundingBox: .zero,
            subjectLeftEye: CGPoint(x: 0.6, y: 0.6),
            subjectRightEye: CGPoint(x: 0.4, y: 0.4)
        )
        #expect(abs(tilted.tiltDegrees(imageAspectRatio: 1) - 45) < 1e-9)

        // Image 2:1 : dx réel = 0.2×2 = 0.4, dy = 0.2 → atan(0.5) ≈ 26.57°
        #expect(abs(tilted.tiltDegrees(imageAspectRatio: 2) - 26.565) < 0.01)
    }

    /// Orientation gauche/droite dérivée du yaw.
    @Test func faceOrientationFromYaw() {
        func geometry(yaw: Double?) -> ReferenceFaceGeometry {
            ReferenceFaceGeometry(
                boundingBox: .zero,
                subjectLeftEye: .zero, subjectRightEye: .zero,
                yawDegrees: yaw
            )
        }
        #expect(geometry(yaw: nil).orientation == nil)        // anciennes analyses
        #expect(geometry(yaw: 0).orientation == .frontal)
        #expect(geometry(yaw: -8).orientation == .frontal)
        #expect(geometry(yaw: 25).orientation == .threeQuarterLeft)
        #expect(geometry(yaw: -30).orientation == .threeQuarterRight)
        #expect(geometry(yaw: 70).orientation == .profileLeft)
        #expect(geometry(yaw: -85).orientation == .profileRight)
    }
}
