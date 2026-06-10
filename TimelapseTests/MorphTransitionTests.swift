//
//  MorphTransitionTests.swift
//  TimelapseTests
//

import Testing
import CoreGraphics
@testable import Timelapse

struct MorphTransitionTests {

    /// Le solveur affine envoie exactement les 3 correspondances.
    @Test func affineMappingIsExactOnThreePoints() throws {
        let from = [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100), CGPoint(x: 200, y: 250)]
        let to = [CGPoint(x: 110, y: 95), CGPoint(x: 290, y: 105), CGPoint(x: 205, y: 280)]
        let transform = try #require(MorphTransition.affineTransform(from: from, to: to))

        for (source, target) in zip(from, to) {
            let mapped = source.applying(transform)
            #expect(abs(mapped.x - target.x) < 1e-6)
            #expect(abs(mapped.y - target.y) < 1e-6)
        }
    }

    /// Points identiques → identité ; points colinéaires → nil.
    @Test func degenerateCases() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1)]
        let identity = MorphTransition.affineTransform(from: points, to: points)
        #expect(identity?.isIdentity == true)

        let collinear = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 2, y: 2)]
        #expect(MorphTransition.affineTransform(from: collinear, to: points) == nil)
    }

    /// Morphing type : yeux fixes, bouche qui descend → la matrice ne bouge
    /// pas les yeux et déplace la bouche.
    @Test func eyesStayFixedDuringMorph() throws {
        let eyeLeft = CGPoint(x: 460, y: 336)
        let eyeRight = CGPoint(x: 340, y: 336)
        let mouthA = CGPoint(x: 400, y: 470)
        let mouthB = CGPoint(x: 405, y: 495)

        let transform = try #require(MorphTransition.affineTransform(
            from: [eyeLeft, eyeRight, mouthA],
            to: [eyeLeft, eyeRight, mouthB]
        ))

        let halfway = MorphTransition.lerp(.identity, transform, t: 0.5)
        // les yeux restent en place à mi-chemin
        for eye in [eyeLeft, eyeRight] {
            let mapped = eye.applying(halfway)
            #expect(abs(mapped.x - eye.x) < 1e-6)
            #expect(abs(mapped.y - eye.y) < 1e-6)
        }
        // la bouche est à mi-chemin entre A et B
        let mouthHalf = mouthA.applying(halfway)
        #expect(abs(mouthHalf.x - (mouthA.x + mouthB.x) / 2) < 1e-6)
        #expect(abs(mouthHalf.y - (mouthA.y + mouthB.y) / 2) < 1e-6)
    }

    @Test func lerpEndpoints() {
        let transform = CGAffineTransform(a: 1.1, b: 0.05, c: -0.02, d: 0.95, tx: 12, ty: -7)
        #expect(MorphTransition.lerp(.identity, transform, t: 0) == .identity)
        #expect(MorphTransition.lerp(.identity, transform, t: 1) == transform)
    }
}
