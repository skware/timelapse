//
//  VisionCoordinateTests.swift
//  TimelapseTests
//
//  Conversion repère Vision (normalisé, origine bas-gauche) → pixels top-left.
//

import Testing
import CoreGraphics
@testable import Timelapse

struct VisionCoordinateTests {

    @Test func boundingBoxConversion() {
        // Boîte Vision : x=0.25, y=0.5 (depuis le BAS), w=0.5, h=0.25
        // Image 800×600 → top-left : x=200, y = (1 − 0.5 − 0.25)·600 = 150
        let converted = FaceDetectionService.boundingBoxTopLeft(
            CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25),
            imageSize: CGSize(width: 800, height: 600)
        )
        #expect(converted == CGRect(x: 200, y: 150, width: 400, height: 150))
    }

    @Test func centroidFlipsY() {
        // Points en repère Vision pixels (y-up), image de hauteur 600
        let points = [CGPoint(x: 100, y: 400), CGPoint(x: 120, y: 420), CGPoint(x: 110, y: 410)]
        let centroid = FaceDetectionService.centroidTopLeft(of: points, imageHeight: 600)
        #expect(abs(centroid.x - 110) < 1e-9)
        // moyenne y-up = 410 → top-left = 600 − 410 = 190
        #expect(abs(centroid.y - 190) < 1e-9)
    }
}
